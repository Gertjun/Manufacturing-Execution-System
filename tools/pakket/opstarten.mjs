// Batch input GUI – proof of concept op een laptop (fictieve gegevens tenzij je zelf iets invoert).
//
//   node opstarten.mjs                  starten (eerste keer: database aanmaken en testdata laden)
//   node opstarten.mjs --opnieuw        database leegmaken en verse testdata laden, daarna starten
//   node opstarten.mjs --leeg           lege fabriek: alleen configuratie (stappen, velden, accounts), daarna starten
//   node opstarten.mjs --herstel        een back-up terugzetten (je kiest uit een lijst), daarna starten
//   node opstarten.mjs --beheerder      gecontroleerde bootstrap of alleen-lezen hersteldiagnose
//   node opstarten.mjs --geen-browser   browser niet automatisch openen
//
// Met de map postgres\ in dit pakket draait PostgreSQL ingebouwd: niets installeren; afzonderlijke databasewachtwoorden.
// Zonder die map (of met een eigen database in instellingen.json) gebruikt het een geïnstalleerde PostgreSQL.

import { createRequire } from "node:module";
import { chmodSync, cpSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync, appendFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { fileURLToPath, pathToFileURL } from "node:url";
import { basename, dirname, join } from "node:path";
import { networkInterfaces } from "node:os";
import { spawn, spawnSync } from "node:child_process";
import readline from "node:readline/promises";

const MAP = dirname(fileURLToPath(import.meta.url));
const INSTELLINGEN = join(MAP, "instellingen.json");
const DATA = join(MAP, "data");
const PGDATA = join(DATA, "pgdata");
const BACKUPS = join(DATA, "backups");
const BEWAAR_BACKUPS = 5;
/** Punt 162 (D209): daarnaast de nieuwste back-up van elk van de laatste 7 dagen waarop is gestart. */
const DAILY_BACKUPS = 7;
const args = new Set(process.argv.slice(2));
const demoHerstel = args.has("--demo-grants-herstellen");
/** Bevinding 110: na het wisselen van de databasemap, tot de controle na het terugzetten geslaagd is. */
let restoreRollback = null;
const VERSIE = existsSync(join(MAP, "VERSIE")) ? readFileSync(join(MAP, "VERSIE"), "utf8").trim() : "";

const major = Number(process.versions.node.split(".")[0]);
if (major < 20) stop(`Node.js ${process.versions.node} is te oud. Gebruik START.bat, of installeer Node.js 26 LTS (nodejs.org).`);

// Bevinding 1: een half uitgepakt pakket geeft anders pas later een onbegrijpelijke fout.
const contents = join(MAP, "inhoud.txt");
if (existsSync(contents)) {
  const missing = readFileSync(contents, "utf8").split(/\r?\n/).filter((f) => f && !existsSync(join(MAP, f)));
  if (missing.length) stop(`Het pakket is niet volledig uitgepakt: ${missing.length === 1 ? "1 bestand ontbreekt" : `${missing.length} bestanden ontbreken`} (bijvoorbeeld ${missing[0]}).
Pak de zip opnieuw uit naar een lege, korte map, bijvoorbeeld C:\\MES. Meldt Windows dat een pad te lang is, kies dan een kortere map.
Je gegevens staan in de map data en het bestand instellingen.json; laat die staan of kopieer ze mee.`);
}

const require = createRequire(join(MAP, "server", "package.json"));
const pg = require("pg");

function stop(tekst) {
  console.error("\n" + tekst + "\n");
  process.exit(1);
}

if (/onedrive/i.test(MAP)) {
  console.log("\nLet op: deze map staat in OneDrive. Het synchroniseren kan de database verstoren.");
  console.log("Zet de map liever ergens buiten OneDrive, bijvoorbeeld C:\\batch-gui.\n");
}

// ---------- 1. Ingebouwde PostgreSQL ----------
const EXE = process.platform === "win32" ? ".exe" : "";
const PG_BIN = join(MAP, "postgres", "bin");
const heeftIngebouwd = existsSync(join(PG_BIN, `pg_ctl${EXE}`));

function pgTool(naam, toolArgs, stil = false) {
  const r = spawnSync(join(PG_BIN, naam + EXE), toolArgs, { encoding: "utf8", windowsHide: true });
  if (!stil && r.status !== 0) {
    console.error((r.stdout ?? "") + (r.stderr ?? ""));
  }
  return r;
}
const draaitPostgres = () => existsSync(join(PGDATA, "PG_VERSION")) && pgTool("pg_ctl", ["status", "-D", PGDATA], true).status === 0;

function grootteMap(map) {
  let t = 0;
  for (const f of readdirSync(map, { withFileTypes: true })) {
    const p = join(map, f.name);
    t += f.isDirectory() ? grootteMap(p) : statSync(p).size;
  }
  return t;
}

function tijdstempel(d = new Date()) {
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
}

/** Leesbare grootte voor de console: "12,3 MB". */
function formatBytes(bytes) {
  const units = [["GB", 1024 ** 3], ["MB", 1024 ** 2], ["kB", 1024]];
  for (const [unit, size] of units) if (bytes >= size) return `${(bytes / size).toFixed(1).replace(".", ",")} ${unit}`;
  return `${bytes} bytes`;
}
const backupDisplayPath = (name) => join("data", "backups", name);

/** De te bewaren namen: de laatste 5, plus de nieuwste van elke dag van de laatste 7 dagen met een back-up. `names` is nieuwste eerst. */
function backupsToKeep(names) {
  const newestOfDay = new Map();
  for (const name of names) { const day = /^backup_(\d{4}-\d{2}-\d{2})/.exec(name)?.[1]; if (day && !newestOfDay.has(day)) newestOfDay.set(day, name); }
  return new Set([...names.slice(0, BEWAAR_BACKUPS), ...[...newestOfDay.values()].slice(0, DAILY_BACKUPS)]);
}

/** Back-up = kopie van de databasemap terwijl PostgreSQL uit staat. Bewaart de laatste 5 en één per dag van de laatste 7 dagen.
 *  Bevinding 108: eerst naar een tijdelijke map kopiëren en pas na een volledige kopie de echte naam geven,
 *  zodat een onvolledige kopie nooit als back-up telt en oudere goede back-ups pas daarna worden opgeruimd. */
function maakBackup() {
  mkdirSync(BACKUPS, { recursive: true });
  // Resten van een eerder afgebroken kopie zijn nooit een bruikbare back-up.
  for (const leftover of readdirSync(BACKUPS).filter((f) => f.startsWith(".incomplete_"))) rmSync(join(BACKUPS, leftover), { recursive: true, force: true });
  const backupName = () => `backup_${tijdstempel()}${VERSIE ? `_v${VERSIE}` : ""}${demoHerstel ? "_w46_"+randomBytes(8).toString("hex") : ""}`;
  let naam = backupName();
  // Nooit een bestaande back-up aanvullen of overschrijven: bij dezelfde naam (zelfde seconde) even wachten.
  for (let attempt = 0; existsSync(join(BACKUPS, naam)); attempt++) {
    if (attempt > 3) stop(`De back-up is niet gemaakt: ${backupDisplayPath(naam)} bestaat al. Er is niets verwijderd of overschreven.`);
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1100);
    naam = backupName();
  }
  const start = new Date();
  const incomplete = join(BACKUPS, `.incomplete_${naam}`);
  let grootte;
  try {
    cpSync(PGDATA, incomplete, { recursive: true, errorOnExist: true, force: false, filter: (bron) => !/postmaster\.(pid|opts)$/.test(bron) });
    grootte = grootteMap(incomplete);
    renameSync(incomplete, join(BACKUPS, naam));
  } catch (e) {
    rmSync(incomplete, { recursive: true, force: true });
    stop(`De back-up is mislukt: ${e.message}\nEr is geen nieuwe back-up gemaakt en er zijn geen oudere back-ups verwijderd.\nControleer de vrije schijfruimte en de map data\\backups, en start daarna opnieuw.`);
  }
  const lijst = readdirSync(BACKUPS).filter((f) => f.startsWith("backup_")).sort().reverse();
  const keep = backupsToKeep(lijst);
  for (const oud of lijst.filter((name) => !keep.has(name))) rmSync(join(BACKUPS, oud), { recursive: true, force: true });
  // Alleen bevestigen wat zeker is: de kopie is volledig gemaakt. Of hij terug te zetten is, toont pas een hersteltest.
  console.log(`Back-up gemaakt: ${backupDisplayPath(naam)} (${formatBytes(grootte)}).`);
  return { naam, start, grootte };
}

function startPostgres(poort) {
  // Geen uitvoer opvangen: op Windows erft de database die verbinding en houdt hem open,
  // waardoor het wachten nooit zou eindigen. De meldingen staan in data\postgres.log.
  const r = spawnSync(join(PG_BIN, "pg_ctl" + EXE), ["start", "-D", PGDATA, "-l", join(DATA, "postgres.log"), "-w", "-t", "90", "-o", `-p ${poort}`], {
    stdio: "ignore",
    windowsHide: true,
    timeout: 120_000,
  });
  if (r.status !== 0) {
    let log = "";
    try { log = readFileSync(join(DATA, "postgres.log"), "utf8").split(/\r?\n/).slice(-15).join("\n"); } catch {}
    stop(`De ingebouwde database start niet.\n${log}\n\nIs de applicatie misschien al gestart in een ander venster? Of is poort ${poort} bezet (zie "databasepoort" in instellingen.json)?`);
  }
}

let inst = null;
let gestopt = false;
let demoHerstelGestart = false;
function stopPostgres() {
  if (gestopt || !heeftIngebouwd || !inst?.db?.ingebouwd || (demoHerstel && !demoHerstelGestart)) return;
  gestopt = true;
  if (draaitPostgres()) {
    console.log("\nDatabase netjes afsluiten …");
    pgTool("pg_ctl", ["stop", "-D", PGDATA, "-m", "fast", "-w", "-t", "30"], true);
  }
}
for (const sig of ["SIGINT", "SIGTERM", "SIGHUP", "SIGBREAK"]) {
  try {
    process.on(sig, () => { rollbackRestore("afgebroken"); stopPostgres(); process.exit(0); });
  } catch {}
}
// Elke manier van stoppen vóór de bevestigde controle (melding, fout, venster sluiten) zet de oude database terug.
process.on("exit", () => { rollbackRestore("de controle na het terugzetten is niet voltooid"); stopPostgres(); });

/** Bevinding 110: oude database automatisch terug als terugzetten niet tot en met de controle lukt.
 *  Niets wordt verwijderd: de mislukte poging blijft als aparte map staan. Alleen synchrone stappen (ook bij afsluiten). */
function rollbackRestore(reason) {
  const pending = restoreRollback;
  if (!pending) return;
  restoreRollback = null;
  try {
    if (draaitPostgres()) pgTool("pg_ctl", ["stop", "-D", PGDATA, "-m", "fast", "-w", "-t", "30"], true);
    const failed = join(DATA, `pgdata_mislukt_herstel_${tijdstempel()}`);
    renameSync(PGDATA, failed);
    renameSync(pending.preservedPath, PGDATA);
    console.error(`\nHet terugzetten is niet afgerond (${reason}). De database van vóór het terugzetten is automatisch teruggezet; er is niets verwijderd. De mislukte poging staat in ${join("data", basename(failed))}.\n`);
  } catch (e) {
    console.error(`\nHet terugzetten is mislukt en automatisch terugdraaien lukte niet (${e.message}). Er is niets verwijderd: de oorspronkelijke database staat in ${join("data", pending.preservedDir)}. Start niet opnieuw en neem contact op met de beheerder.\n`);
  }
}

// ---------- 2. Instellingen ----------
async function vraagExterneInstellingen() {
  console.log("\nEr zit geen ingebouwde database in dit pakket. Een paar vragen over PostgreSQL op deze laptop (Enter = standaard).\n");
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  const regels = rl[Symbol.asyncIterator]();
  const vraag = async (t, std) => {
    process.stdout.write(`${t}${std ? ` [${std}]` : ""}: `);
    const { value, done } = await regels.next();
    if (done) stop("Invoer afgebroken.");
    return value.trim() || std;
  };
  const db = {
    host: await vraag("PostgreSQL-server", "localhost"),
    port: Number(await vraag("Poort", "5432")),
    user: await vraag("Gebruiker", "postgres"),
    password: await vraag("Wachtwoord (dat je bij de installatie van PostgreSQL koos)", ""),
    database: "batchgui",
  };
  rl.close();
  return db;
}

async function leesInstellingen() {
  if (existsSync(INSTELLINGEN)) return JSON.parse(readFileSync(INSTELLINGEN, "utf8"));
  const db = heeftIngebouwd
    ? { ingebouwd: true, host: "localhost", port: 54329, user: "postgres", password: "", database: "batchgui" }
    : await vraagExterneInstellingen();
  // poort 3000 = applicatie; adres 127.0.0.1 = alleen deze laptop (0.0.0.0 = ook tablets en pc's in het netwerk)
  return { db, poort: 3000, adres: "127.0.0.1", jwtGeheim: randomBytes(32).toString("hex") };
}

if (demoHerstel && (!heeftIngebouwd || !existsSync(INSTELLINGEN))) stop("Demoherstel vereist het bestaande lokale pakket en instellingen.json.");
inst = await leesInstellingen();
const ingebouwd = !!inst.db.ingebouwd;
// Oude instellingen bevatten de beheerlogin in db. Behoud die voor onderhoud,
// maar geef de API een afzonderlijke verbinding.
if (!inst.beheerDb) {
  inst.beheerDb = { ...inst.db };
  inst.db = { ...inst.db, user: "mes_app", password: ingebouwd ? randomBytes(32).toString("hex") : "" };
}
inst.beheerDb = { ...inst.db, ...inst.beheerDb };
if (!ingebouwd && !inst.db.password) {
  // Bewaar de gekozen onderhoudsverbinding; IT richt de beperkte login in.
  if (!existsSync(INSTELLINGEN)) writeFileSync(INSTELLINGEN, JSON.stringify(inst, null, 2), { mode: 0o600 });
  stop("Configureer db met de beperkte MES-login en beheerDb met de afzonderlijke onderhoudslogin in instellingen.json.");
}
if (!["mes_app", "batchgui_app"].includes(inst.db.user) || inst.db.user === inst.beheerDb.user)
  stop("Afzonderlijke beperkte MES-databasegebruiker vereist (D24).");
if (ingebouwd && !heeftIngebouwd) stop("instellingen.json verwacht de ingebouwde database, maar de map postgres ontbreekt in dit pakket.");
if (demoHerstel) {
  if (!ingebouwd || !existsSync(INSTELLINGEN) || !existsSync(join(PGDATA,"PG_VERSION")) ||
      inst.adres !== "127.0.0.1" || [...args].some(a=>a!=="--demo-grants-herstellen" && a!=="--geen-browser") ||
      draaitPostgres())
    stop("Demoherstel vereist een bestaande, gestopte, uitsluitend lokale ingebouwde praktijkdatabase; geen andere startopties.");
  const io = readline.createInterface({input:process.stdin,output:process.stdout});
  let antwoord;
  try { antwoord=await io.question("Uitsluitend fictieve W46-praktijkdata. Bewaar ook de originele pakketmap. Typ FICTIEVE W46 om de drie vaste fixturegrants te controleren/herstellen: "); }
  finally { io.close(); }
  if (antwoord !== "FICTIEVE W46") stop("Demoherstel afgebroken; geen databasewijziging.");
}

// ---------- 3. Ingebouwde database starten (met back-up vooraf) ----------
// D24: nieuwe clusters gebruiken SCRAM. Een oude trust-configuratie wordt
// uitsluitend offline geconverteerd, vóór een netwerklistener wordt geopend.
const HBA = join(PGDATA, "pg_hba.conf");
const veiligeHba = "# MES laptop: uitsluitend lokale SCRAM-authenticatie\nlocal all all scram-sha-256\nhost all all 127.0.0.1/32 scram-sha-256\nhost all all ::1/128 scram-sha-256\n";
function bewaarInstellingen() {
  const tijdelijk = INSTELLINGEN + ".nieuw";
  writeFileSync(tijdelijk, JSON.stringify(inst, null, 2), { mode: 0o600, flag: "wx" });
  renameSync(tijdelijk, INSTELLINGEN);
}
function beveiligCluster() {
  if (readFileSync(HBA, "utf8") === veiligeHba) return;
  if (draaitPostgres()) stop("Stop PostgreSQL vóór het beveiligen van de oude authenticatieconfiguratie.");
  // Single-user modus heeft geen netwerklistener en vereist toegang tot de
  // lokale databasemap. Alleen voor het eigen ingebouwde cluster.
  const sql = "SET password_encryption = 'scram-sha-256';\nALTER ROLE postgres PASSWORD " + pg.escapeLiteral(inst.beheerDb.password) + ";\n";
  const resultaat = spawnSync(join(PG_BIN, "postgres" + EXE), ["--single", "-D", PGDATA, "postgres"], {
    input: sql, encoding: "utf8", windowsHide: true, timeout: 120_000,
  });
  if (resultaat.status !== 0 || /(?:ERROR|FATAL|PANIC):/i.test((resultaat.stdout ?? "") + (resultaat.stderr ?? "")))
    stop("Offline beveiliging van de database mislukt. Er wordt geen netwerklistener gestart; bewaar de gegevens en instellingen.");
  writeFileSync(HBA, veiligeHba);
}
let backupVoorLog = null;
/** Bevinding 110: handmatig herstel (BACKUP TERUGZETTEN.bat). Pas vastleggen en bevestigen na start, controle en registratie. */
let restoreForLog = null;
if (ingebouwd) {
  mkdirSync(DATA, { recursive: true });
  if (inst.beheerDb.user !== "postgres" || inst.db.user !== "mes_app" ||
      inst.db.host !== "localhost" || inst.beheerDb.host !== "localhost" ||
      inst.db.port !== inst.beheerDb.port || inst.db.database !== inst.beheerDb.database)
    stop("Ongeldige verbindingen voor de ingebouwde database; gebruik de eigen lokale postgres- en mes_app-accounts.");
  if (!inst.beheerDb.password) inst.beheerDb.password = randomBytes(32).toString("hex");
  if (!inst.db.password) inst.db.password = randomBytes(32).toString("hex");
  // Wachtwoorden moeten duurzaam bewaard zijn vóór initdb of offline omzetting.
  bewaarInstellingen();
  if (draaitPostgres() && (args.has("--herstel") || readFileSync(HBA, "utf8") !== veiligeHba)) {
    if (pgTool("pg_ctl", ["stop", "-D", PGDATA, "-m", "fast", "-w"], true).status !== 0 || draaitPostgres()) stop("Database kon niet veilig worden gestopt.");
  }
  if (draaitPostgres()) {
    console.log("De database draait nog van de vorige keer; die wordt gebruikt.");
  } else if (!existsSync(join(PGDATA, "PG_VERSION"))) {
    console.log("Eerste keer: database aanmaken …");
    // Kleine WAL-bestanden (1 MB) houden de database en de back-ups klein.
    const wachtwoordbestand = join(DATA, ".initdb-" + randomBytes(12).toString("hex"));
    let r;
    try {
      writeFileSync(wachtwoordbestand, inst.beheerDb.password + "\n", { mode: 0o600, flag: "wx" });
      r = pgTool("initdb", ["-D", PGDATA, "-U", "postgres", "-A", "scram-sha-256", "--pwfile", wachtwoordbestand, "-E", "UTF8", "--no-locale", "--wal-segsize=1"], true);
    } finally { rmSync(wachtwoordbestand, { force: true }); }
    if (r.status !== 0) stop("De database kon niet worden aangemaakt (zie de melding hierboven).");
    // Alleen bereikbaar op deze laptop zelf.
    appendFileSync(join(PGDATA, "postgresql.conf"), "\n# Batch input GUI\nlisten_addresses = 'localhost'\nmax_connections = 30\nmin_wal_size = 4MB\nmax_wal_size = 32MB\n");
    writeFileSync(HBA, veiligeHba);
    startPostgres(inst.db.port);
  } else {
    if (args.has("--herstel")) restoreForLog = await herstel();
    if (restoreForLog) {
      // Bevinding 110: geen start-back-up van een nog ongecontroleerde teruggezette database; die zou een goede
      // oudere back-up kunnen wegroteren. De gekozen back-up blijft zelf ongewijzigd in data/backups staan.
      console.log(`Geen nieuwe start-back-up: de gekozen back-up ${restoreForLog.source} blijft ongewijzigd bewaard.`);
    } else {
      console.log("Back-up maken …");
      backupVoorLog = maakBackup();
    }
    beveiligCluster();
    startPostgres(inst.db.port);
    if (demoHerstel) demoHerstelGestart = true;
  }
}

async function herstel() {
  const lijst = existsSync(BACKUPS) ? readdirSync(BACKUPS).filter((f) => f.startsWith("backup_")).sort().reverse() : [];
  if (!lijst.length) stop("Er zijn nog geen back-ups in data\\backups.");
  console.log("\nBeschikbare back-ups (nieuwste bovenaan):");
  const leesbaar = (b) => {
    const m = /^backup_(\d{4})-(\d{2})-(\d{2})_(\d{2})(\d{2})(\d{2})(?:_v(.+))?$/.exec(b);
    return m ? `${Number(m[3])}-${Number(m[2])}-${m[1]} om ${m[4]}:${m[5]}${m[7] ? `  (versie ${m[7]})` : ""}` : b;
  };
  lijst.forEach((b, i) => console.log(`  ${i + 1}. ${leesbaar(b)}`));
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  process.stdout.write("\nWelk nummer wil je terugzetten? (Enter = afbreken) ");
  const { value } = await rl[Symbol.asyncIterator]().next();
  rl.close();
  const keuze = Number((value ?? "").trim());
  if (!keuze || !lijst[keuze - 1]) stop("Afgebroken; er is niets veranderd.");
  const source = lijst[keuze - 1];
  const startedAt = new Date();
  const stamp = tijdstempel(startedAt);
  // Bevinding 110: eerst volledig kopiëren naar een tijdelijke map; de huidige database blijft tot dan onaangeroerd.
  for (const leftover of readdirSync(DATA).filter((f) => f.startsWith(".restore_incomplete_"))) rmSync(join(DATA, leftover), { recursive: true, force: true });
  const staging = join(DATA, `.restore_incomplete_${stamp}`);
  try {
    cpSync(join(BACKUPS, source), staging, { recursive: true, errorOnExist: true, force: false });
    if (!existsSync(join(staging, "PG_VERSION"))) throw new Error("de back-up bevat geen volledige database");
  } catch (e) {
    rmSync(staging, { recursive: true, force: true });
    stop(`Terugzetten mislukt: ${e.message}.\nEr is niets veranderd; de huidige database is ongewijzigd.`);
  }
  // Pas na een volledige kopie wisselen. Mislukt het wisselen zelf, dan gaat de oude map direct terug.
  const bewaar = join(DATA, `pgdata_voor_herstel_${stamp}`);
  try { renameSync(PGDATA, bewaar); } catch (e) {
    rmSync(staging, { recursive: true, force: true });
    stop(`Terugzetten mislukt: de huidige database kon niet opzij worden gezet (${e.message}).\nEr is niets veranderd. Sluit andere vensters van de applicatie en probeer opnieuw.`);
  }
  try { renameSync(staging, PGDATA); } catch (e) {
    renameSync(bewaar, PGDATA);
    rmSync(staging, { recursive: true, force: true });
    stop(`Terugzetten mislukt: de back-up kon niet worden geplaatst (${e.message}).\nDe huidige database is teruggezet; er is niets veranderd.`);
  }
  if (process.platform !== "win32") chmodSync(PGDATA, 0o700); // PostgreSQL eist een afgeschermde map
  const preservedDir = basename(bewaar);
  restoreRollback = { preservedPath: bewaar, preservedDir };
  // Nog geen succesmelding; die volgt pas na starten, controleren en vastleggen.
  console.log(`Back-up gekopieerd. De database wordt nu gestart en gecontroleerd. De database van daarvoor staat in ${join("data", preservedDir)}; mislukt de controle, dan wordt die automatisch teruggezet.`);
  return { source, startedAt, preservedDir };
}

// ---------- 4. Verbinden ----------
async function verbind(database) {
  const c = new pg.Client({ ...inst.beheerDb, database });
  try {
    await c.connect();
  } catch (e) {
    if (e.code === "28P01") stop("Het wachtwoord voor PostgreSQL klopt niet. Controleer de bij deze database horende instellingen.json; verwijder dit bestand niet.");
    if (e.code === "ECONNREFUSED" || e.code === "ENOTFOUND")
      stop(ingebouwd ? "De ingebouwde database reageert niet. Sluit alle vensters van de applicatie en start opnieuw." : `PostgreSQL is niet bereikbaar op ${inst.db.host}:${inst.db.port}. Is PostgreSQL geïnstalleerd en gestart?`);
    stop(`Verbinden met de database lukt niet: ${e.message}`);
  }
  return c;
}

{
  const c = await verbind("postgres");
  const { rows } = await c.query("SHOW server_version_num");
  if (Number(rows[0].server_version_num) < 140000) stop("PostgreSQL 14 of nieuwer is nodig.");
  const su = await c.query("SELECT rolsuper FROM pg_roles WHERE rolname = current_user");
  if (!su.rows[0]?.rolsuper) stop(`Gebruiker ${inst.beheerDb.user} is geen superuser. Gebruik de gebruiker postgres.`);
  await c.end();
  if (!ingebouwd) bewaarInstellingen();
}

// ---------- 5. Database vullen of bijwerken ----------
function sqlBestand(naam) {
  return readFileSync(join(MAP, "db", naam), "utf8").split(/\r?\n/).filter((r) => !r.startsWith("\\")).join("\n");
}

async function bestaatDatabase() {
  const c = await verbind("postgres");
  const { rowCount } = await c.query("SELECT 1 FROM pg_database WHERE datname = $1", [inst.db.database]);
  await c.end();
  return rowCount > 0;
}

async function bouwDatabase(metTestdata) {
  const naam = inst.db.database;
  const c = await verbind("postgres");
  console.log(`Database ${naam} opnieuw aanmaken …`);
  await c.query(`DROP DATABASE IF EXISTS "${naam}" WITH (FORCE)`);
  await c.query(`CREATE DATABASE "${naam}" ENCODING 'UTF8' TEMPLATE template0`);
  await c.end();

  const d = await verbind(naam);
  console.log("Tabellen en regels laden …");
  await d.query(sqlBestand("schema.sql"));
  if (metTestdata) {
    console.log("Fictieve MES-testdata laden (90 dagen) …");
    // Alleen bij het opnieuw opbouwen van de fictieve database. Historische
    // identiteiten blijven als referentie bestaan, maar kunnen niet meer inloggen.
    const seed = sqlBestand("seed_accounts_demo.sql");
    const begin = "-- BEGIN MES DEMO IDENTITIES (ook gebruikt door Windows-starter)";
    const einde = "-- END MES DEMO IDENTITIES";
    const delen = seed.split(begin);
    const blokken = delen[1]?.split(einde);
    const blok = blokken?.[0];
    await d.query("BEGIN");
    try {
      if (delen.length !== 2 || blokken?.length !== 2 || !blok?.includes("INSERT INTO authorization_grant")) throw new Error("MES-demo-initialisatie ontbreekt");
      await d.query("SET LOCAL session_replication_role = replica");
      await d.query(sqlBestand("testdata.sql"));
      // De testdata eindigt ruim vóór de dag dat hij gemaakt is: alles opschuiven tot nu (#151).
      await d.query(sqlBestand("naar_nu.sql"));
      await d.query("SET LOCAL session_replication_role = origin");
      await d.query("SET LOCAL search_path = fabriek, public");
      await d.query("SELECT set_config('fabriek.gebruiker', 'seed', true)");
      // Alleen de actuele MES-demo-identiteiten kunnen inloggen (D103); het blok activeert ze opnieuw (#151).
      await d.query("UPDATE gebruiker SET actief=false WHERE actief");
      await d.query(blok);
      await d.query("COMMIT");
    } catch (e) {
      await d.query("ROLLBACK");
      await d.end();
      // Alleen de zojuist nieuw opgebouwde fictieve database opruimen.
      const cleanup = await verbind("postgres");
      try { await cleanup.query(`DROP DATABASE IF EXISTS "${naam}" WITH (FORCE)`); }
      finally { await cleanup.end(); }
      throw e;
    }

  } else {
    console.log("Lege fabriek: alleen configuratie (stappen, velden, accounts, operators, pc's) …");
    await d.query(sqlBestand("seed_config.sql"));
  }
  await d.query("ANALYZE");
  await d.end();
  console.log("Database klaar.");
}

const opnieuw = args.has("--opnieuw") || args.has("--leeg");
if (demoHerstel && !(await bestaatDatabase())) stop("Bestaande praktijkdatabase ontbreekt; geen nieuwe database aanmaken.");
if (opnieuw || !(await bestaatDatabase())) await bouwDatabase(!args.has("--leeg"));

// Eenmalige, expliciete eigenaarcorrectie van uitsluitend de W46-demo-fixture.
// Geen reguliere roltoekenning, geen generieke grant-interface en geen migratie.
if (demoHerstel) {
  if (!backupVoorLog) stop("Geen nieuwe offline back-up; demoherstel geweigerd.");
  const d=await verbind(inst.db.database);
  try {
    await d.query("BEGIN ISOLATION LEVEL SERIALIZABLE");
    await d.query("LOCK TABLE fabriek.gebruiker, fabriek.authorization_grant, fabriek.authorization_request IN SHARE ROW EXCLUSIVE MODE");
    const seed=sqlBestand("seed_accounts_demo.sql");
    const blok=seed.split("-- BEGIN MES DEMO IDENTITIES (ook gebruikt door Windows-starter)")[1]?.split("-- END MES DEMO IDENTITIES")[0];
    const identiteiten=blok?.split("INSERT INTO authorization_grant")[0];
    const namen=[...identiteiten.matchAll(/\('((?:mes\.)[^']+)','[^']+'\)/g)].map(m=>m[1]).sort();
    const verwacht=[...blok.split("INSERT INTO authorization_grant")[1].matchAll(/\('((?:mes\.)[^']+)','([^']+)'\)/g)].map(m=>m.slice(1));
    const extra=[["mes.maintenance","resource_catalog_manager"],["mes.maintenance","resource_status_manager"],["mes.security.a","resource_scope_administrator"]];
    const sleutel=([naam,rol])=>naam+":"+rol;
    const extraKeys=new Set(extra.map(sleutel));
    if(namen.length!==21 || new Set(namen).size!==21 || verwacht.length!==26 || extra.some(e=>!verwacht.some(v=>sleutel(v)===sleutel(e)))) throw Error("Onverwachte demo-bootstrap; geen herstel.");
    const {rows:[schema]}=await d.query("SELECT max(nummer) AS n FROM fabriek.schema_versie");
    if(Number(schema.n)!==186) throw Error("Demoherstel uitsluitend op schema 0186 vóór upgrade.");
    const {rows:accounts}=await d.query("SELECT id,gebruikersnaam,NOT gedeeld AND NOT wachtwoord_wijzigen AND wachtwoord_hash=public.crypt('demo',wachtwoord_hash) AS geldig FROM fabriek.gebruiker WHERE actief ORDER BY gebruikersnaam");
    if(JSON.stringify(accounts.map(a=>a.gebruikersnaam).sort())!==JSON.stringify(namen) || accounts.some(a=>!a.geldig)) throw Error("Afwijkende actieve identiteiten; demoherstel geweigerd.");
    const {rows:ref}=await d.query("SELECT id FROM fabriek.product WHERE code='REF-PRD'");
    if(ref.length!==1) throw Error("Referentiedataset ontbreekt.");
    const {rows:grants}=await d.query("SELECT a.id,u.gebruikersnaam,a.role_code,a.area_code,a.product_id,a.equipment_code,a.valid_until,a.revoked_at,a.valid_from<=now() AS begonnen FROM fabriek.authorization_grant a JOIN fabriek.gebruiker u ON u.id=a.user_id WHERE u.actief");
    const keys=new Set();
    for(const g of grants){
      const k=sleutel([g.gebruikersnaam,g.role_code]);
      if(keys.has(k)||!verwacht.some(v=>sleutel(v)===k)||g.area_code!==null||g.product_id!==null||g.equipment_code!==null||g.valid_until!==null||g.revoked_at!==null||!g.begonnen) throw Error("Afwijkende of historische grant; demoherstel geweigerd.");
      keys.add(k);
    }
    if(verwacht.some(v=>!extraKeys.has(sleutel(v))&&!keys.has(sleutel(v)))) throw Error("Basisgrants ontbreken; demoherstel geweigerd.");
    const ontbrekend=extra.filter(v=>!keys.has(sleutel(v)));
    for(const [naam,rol] of ontbrekend){
      const id=accounts.find(a=>a.gebruikersnaam===naam).id;
      const {rowCount}=await d.query("SELECT 1 FROM fabriek.authorization_request WHERE user_id=$1 AND role_code=$2",[id,rol]);
      if(rowCount) throw Error("Eerdere autorisatieaanvraag; gebruik het reguliere securitykanaal.");
      await d.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) VALUES($1,$2)",[id,rol]);
    }
    await d.query("INSERT INTO fabriek.onderhoud_log(soort,gestart_op,gelukt,bestand,versie,melding) VALUES('herstel',$1,true,$2,$3,$4)",[backupVoorLog.start,backupVoorLog.naam,VERSIE||null,"W46-03-A eigenaarcorrectie fictieve fixture: "+(ontbrekend.map(sleutel).join(", ")||"geen ontbrekende grants")]);
    await d.query("COMMIT");
    console.log("W46-demoherstel voltooid: "+ontbrekend.length+" vaste grants toegevoegd. Geen gewone securitygoedkeuring.");
  } catch(e) {
    await d.query("ROLLBACK");
    throw e;
  } finally { await d.end(); }
  stopPostgres();
  process.exit(0);
}

// Bestaande database van een eerdere versie bijwerken (database-updates uit db/migraties).
{
  const r = spawnSync(process.execPath, [join(MAP, "tools", "migreer.mjs"), "--instellingen", INSTELLINGEN], { encoding: "utf8" });
  if (r.status !== 0) stop(`Database bijwerken mislukt:\n${r.stdout}${r.stderr}`);
  // Punt 62: één regel met de uitkomst; de losse stappen staan alleen bij een fout op het scherm.
  for (const x of r.stdout.split(/\r?\n/)) if (/^Database bijgewerkt/.test(x)) console.log(x);
}

// Het migratieprogramma heeft mes_app en de expliciete grants ingericht.
// Alleen bij de eigen ingebouwde PoC-database beheren we het runtimewachtwoord.
if (ingebouwd) {
  const c = await verbind(inst.db.database);
  try {
    await c.query("SET password_encryption = 'scram-sha-256'");
    await c.query("ALTER ROLE " + pg.escapeIdentifier(inst.db.user) + " PASSWORD " + pg.escapeLiteral(inst.db.password));
  } finally { await c.end(); }
}

// Inlogpogingen (sinds 0.22.2) en geweigerde invoer (sinds 0.47.0) ouder dan 90 dagen opruimen.
{
  const c = await verbind(inst.db.database);
  await c.query("SELECT fabriek.ruim_inlogpogingen_op()").catch(() => {});
  await c.query("SELECT fabriek.ruim_weigeringen_op()").catch(() => {});
  await c.end();
}

// Bevinding 110: handmatig herstel vastleggen in de teruggezette database, als soort "herstel" (geen hersteltest).
// Dit gebeurt pas nadat de kopie is beveiligd, gestart, bijgewerkt en verbonden; mislukt een van die stappen,
// dan is het script al gestopt en ontstaat er geen succesregel. Geen persoon als uitvoerder: die is hier niet bekend.
if (restoreForLog) {
  const c = await verbind(inst.db.database);
  let check;
  try {
    ({ rows: [check] } = await c.query("SELECT (SELECT max(nummer) FROM fabriek.schema_versie)::int AS schema_number, (SELECT count(*) FROM fabriek.processtap)::int AS steps"));
  } catch (e) { await c.end(); stop(`De teruggezette database is niet leesbaar: ${e.message}`); }
  if (!check?.schema_number) { await c.end(); stop("De teruggezette database heeft geen schemaversie."); }
  // Controle geslaagd: vanaf hier geldt het terugzetten; de oude database blijft bewaard maar wordt niet meer automatisch teruggezet.
  restoreRollback = null;
  try {
    await c.query(
      "INSERT INTO fabriek.onderhoud_log (soort, gestart_op, gelukt, bestand, versie, melding) VALUES ('herstel', $1, true, $2, $3, $4)",
      [restoreForLog.startedAt, restoreForLog.source, VERSIE || null,
        `Handmatig teruggezet op deze laptop (BACKUP TERUGZETTEN), geen hersteltest. Gestart en gecontroleerd op schemaversie ${check.schema_number}; database van daarvoor bewaard in ${join("data", restoreForLog.preservedDir)}.`],
    );
    console.log(`Back-up teruggezet en gecontroleerd: ${restoreForLog.source} (schemaversie ${check.schema_number}). Vastgelegd in het onderhoudslogboek als handmatig herstel; dit is geen hersteltest.`);
  } catch (e) {
    console.log(`Let op: de back-up ${restoreForLog.source} is teruggezet en gecontroleerd, maar het herstel is niet vastgelegd in het onderhoudslogboek (${e.message}). De database van daarvoor staat in ${join("data", restoreForLog.preservedDir)}.`);
  } finally { await c.end(); }
}

// Punt 61: back-ups waarvan de map is opgeruimd, horen niet meer in de lijst bij Beheer → Server.
if (ingebouwd && existsSync(BACKUPS)) {
  const c = await verbind(inst.db.database);
  await c.query("UPDATE fabriek.onderhoud_log SET removed_at = now() WHERE soort = 'backup' AND removed_at IS NULL AND bestand <> ALL($1)", [readdirSync(BACKUPS)])
    .catch((e) => console.log(`Let op: de lijst met back-ups kon niet worden bijgewerkt (${e.message}).`));
  await c.end();
}

// Back-up van deze start vastleggen, zodat Beheer → Server hem toont.
if (backupVoorLog) {
  const c = await verbind(inst.db.database);
  await c
    .query(
      "INSERT INTO fabriek.onderhoud_log (soort, gestart_op, gelukt, bestand, grootte_bytes, versie, melding) VALUES ('backup', $1, true, $2, $3, $4, 'Kopie van de database bij het starten (laptop)')",
      [backupVoorLog.start, backupVoorLog.naam, backupVoorLog.grootte, VERSIE || null],
    )
    // Bevinding 108: vastleggen afzonderlijk bevestigen; een fout niet verzwijgen, de back-up zelf blijft staan.
    .then(() => console.log("Back-up vastgelegd in het onderhoudslogboek (Beheer → Server)."))
    .catch((e) => console.log(`Let op: de back-up staat in ${backupDisplayPath(backupVoorLog.naam)}, maar kon niet in het onderhoudslogboek worden vastgelegd (${e.message}). Beheer → Server toont hem daarom niet.`));
  await c.end();
}

// Eerste beheerder (lege fabriek) of noodsleutel (--beheerder).
{
  const { maakInvoer, eersteBeheerder, beheerderMenu } = await import(pathToFileURL(join(MAP, "tools", "beheerder.mjs")).href);
  const c = await verbind(inst.db.database);
  const io = maakInvoer();
  try {
    if (args.has("--beheerder")) await beheerderMenu(c, io);
    else await eersteBeheerder(c, io);
  } catch (e) {
    stop(e.message);
  } finally {
    io.sluit();
    await c.end();
  }
}

// ---------- 6. Applicatie starten ----------
process.env.DATABASE_URL =
  `postgres://${encodeURIComponent(inst.db.user)}:${encodeURIComponent(inst.db.password ?? "")}@${inst.db.host}:${inst.db.port}/${inst.db.database}`;
process.env.JWT_GEHEIM = inst.jwtGeheim;
process.env.POORT = String(inst.poort);
process.env.ADRES = inst.adres;
process.env.INVOER_MAP = join(MAP, "web", "invoer");
process.env.PORTAAL_MAP = join(MAP, "web", "portaal");
process.env.LOGNIVEAU ??= "warn";
// Op de laptop: back-up bij elke start, geen maandelijkse hersteltest.
process.env.BATCHGUI_OMGEVING = "laptop";

try {
  await import(pathToFileURL(join(MAP, "server", "dist", "index.js")).href);
} catch (e) {
  if (e.code === "EADDRINUSE") stop(`Poort ${inst.poort} is al in gebruik. Draait de applicatie al in een ander venster? Of kies een andere "poort" in instellingen.json.`);
  throw e;
}

const url = `http://localhost:${inst.poort}/`;
console.log(`\nBatch input GUI ${VERSIE} draait op ${url}`);
if (inst.adres === "0.0.0.0") {
  for (const lijst of Object.values(networkInterfaces()))
    for (const a of lijst ?? []) if (a.family === "IPv4" && !a.internal) console.log(`  vanaf een ander apparaat: http://${a.address}:${inst.poort}/`);
}
{
  const c = await verbind(inst.db.database);
  const { rowCount } = await c.query("SELECT 1 FROM fabriek.demo_account_names(ARRAY['mes.system','mes.operator','mes.planner'])");
  await c.end();
  if (rowCount >= 3) console.log("Fictieve MES-testaccounts: zie het aanmeldscherm en README.md.");
  else console.log("Log in met je persoonlijke account; bevoegdheden worden afzonderlijk toegekend.");
}
console.log("Stoppen: druk Ctrl+C in dit venster (of sluit het venster).\n");

if (!args.has("--geen-browser")) {
  const [cmd, cmdArgs] =
    process.platform === "win32" ? ["cmd", ["/c", "start", "", url]] : process.platform === "darwin" ? ["open", [url]] : ["xdg-open", [url]];
  try {
    spawn(cmd, cmdArgs, { stdio: "ignore", detached: true }).on("error", () => {}).unref();
  } catch {}
}
