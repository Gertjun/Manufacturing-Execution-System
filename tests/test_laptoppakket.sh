#!/bin/sh
# Test van het laptoppakket met ingebouwde PostgreSQL (Linux-variant van het Windows-pakket).
# Draai als gewone gebruiker (PostgreSQL weigert root). Poorten: 3000 (applicatie), 54329 (database).
#   tests/test_laptoppakket.sh [pakketmap]   (standaard bouwt hij er zelf een in een tijdelijke map)
set -e
cd "$(dirname "$0")/.."
# Historische bron voor de W46-03-A upgradeproef. Alleen deze wegwerp-testdatabase.
HIST=$(mktemp -d)
trap 'rm -rf "$HIST"' EXIT
git archive 1594e4a7df73f0e2fd3b0353dee710d09f2ba217 db/schema.sql db/rechten.sql tools/pakket/testdata.sql tools/pakket/naar_nu.sql | tar -x -C "$HIST"
export HIST
P="${1:-}"
if [ -z "$P" ]; then T=$(mktemp -d); tools/maak_laptoppakket.sh "$T/pakket" linux; P="$T/pakket"; fi
cd "$P"; rm -rf data instellingen.json
fout() { echo "FOUT: $1"; cat /tmp/laptoptest.log 2>/dev/null | tail -20; pkill -INT -f "node opstarten.mjs" 2>/dev/null; exit 1; }
start() { node opstarten.mjs --geen-browser "$@" > /tmp/laptoptest.log 2>&1 & for i in $(seq 1 90); do curl -sf localhost:3000/gezondheid >/dev/null && return 0; sleep 1; done; fout "applicatie start niet"; }
stopApp() { pkill -INT -f "node opstarten.mjs"; for i in $(seq 1 30); do pgrep -f "node opstarten.mjs" >/dev/null || break; sleep 1; done; }
pgDraait() { postgres/bin/pg_ctl status -D data/pgdata >/dev/null 2>&1; }

# Bevinding 1: een half uitgepakt pakket start niet en zegt wat te doen; er ontstaat nog geen database.
mv server/dist/index.js /tmp/pakket-index.js
if node opstarten.mjs --geen-browser > /tmp/laptoptest.log 2>&1; then fout "onvolledig pakket gestart"; fi
grep -q "niet volledig uitgepakt: 1 bestand ontbreekt (bijvoorbeeld server/dist/index.js)" /tmp/laptoptest.log || fout "geen duidelijke melding bij onvolledig pakket"
[ ! -e data/pgdata ] || fout "database gemaakt bij onvolledig pakket"
mv /tmp/pakket-index.js server/dist/index.js
start
grep -q "Eerste keer" /tmp/laptoptest.log || fout "eerste start herkent geen nieuwe installatie"
grep -q '"ingebouwd": true' instellingen.json || fout "instellingen zonder ingebouwde database"
# Werkelijke TCP-authenticatie met beide rollen, zonder geheime waarden te loggen.
node --input-type=commonjs <<'JS' || fout "SCRAM/runtime-rollen"
const fs = require("node:fs");
const { Client } = require("./server/node_modules/pg");
const assert = require("node:assert/strict");
const i = JSON.parse(fs.readFileSync("instellingen.json", "utf8"));
(async () => {
  assert.equal(i.db.user, "mes_app");
  assert.equal(i.beheerDb.user, "postgres");
  assert.ok(i.db.password && i.beheerDb.password && i.db.password !== i.beheerDb.password);
  for (const config of [i.db, i.beheerDb]) {
    const c = new Client(config);
    await c.connect();
    try {
      const {rows:[row]} = await c.query("SELECT current_user AS naam, rolsuper FROM pg_roles WHERE rolname=current_user");
      assert.equal(row.naam, config.user);
      assert.equal(row.rolsuper, config.user === "postgres");
    } finally { await c.end(); }
    const verkeerd = new Client({...config, password:"opzettelijk-verkeerd-testwachtwoord"});
    try { await assert.rejects(verkeerd.connect(), {code:"28P01"}); }
    finally { await verkeerd.end(); }
  }
  const beheer = new Client(i.beheerDb);
  await beheer.connect();
  try {
    const {rows} = await beheer.query("SELECT auth_method,error FROM pg_hba_file_rules WHERE type IS NOT NULL");
    assert.ok(rows.length >= 2);
    assert.ok(rows.every(r => r.auth_method === "scram-sha-256" && !r.error));
    const {rows:[r]} = await beheer.query("SELECT count(*)::int AS n FROM pg_stat_activity WHERE usename='mes_app' AND datname=current_database()");
    assert.ok(r.n > 0, "API heeft een echte mes_app-verbinding");
  } finally { await beheer.end(); }
})().catch(e => { console.error(e.message); process.exitCode=1; });
JS

# D103: alle actuele fictieve identiteiten kunnen inloggen; de historische
# accounts blijven alleen als inactieve referenties in de fictieve dataset.
node --input-type=commonjs <<'JS' || fout "MES-demoaccounts en historische identiteiten"
const fs = require("node:fs");
const {Client}=require("./server/node_modules/pg");
const assert=require("node:assert/strict");
const names=["mes.operator","mes.operator.b","mes.operator.c","mes.operator.d","mes.operator.e","mes.operator.f","mes.operator.g","mes.supervisor","mes.supervisor.b","mes.manager","mes.planner","mes.engineer","mes.eng.approver","mes.quality","mes.quality.approver","mes.maintenance","mes.system","mes.security.a","mes.security.b","mes.analyst","mes.display"];
(async()=>{
  const i=JSON.parse(fs.readFileSync("instellingen.json","utf8"));
  const c=new Client(i.beheerDb);
  await c.connect();
  try {
    const {rows}=await c.query("SELECT gebruikersnaam FROM fabriek.gebruiker WHERE actief ORDER BY gebruikersnaam");
    assert.deepEqual(rows.map(r=>r.gebruikersnaam), [...names].sort());
    const {rows:[g]}=await c.query("SELECT count(*)::int AS n FROM fabriek.authorization_grant WHERE revoked_at IS NULL");
    assert.equal(g.n,26); // 23 basisgrants + drie expliciete fictieve middelengrants (W46-03-A)
    const {rows: extra}=await c.query(`SELECT u.gebruikersnaam, a.role_code FROM fabriek.authorization_grant a JOIN fabriek.gebruiker u ON u.id=a.user_id WHERE a.revoked_at IS NULL AND a.role_code IN ('resource_catalog_manager','resource_status_manager','resource_status_reader','resource_scope_administrator','work_release_delegate') ORDER BY u.gebruikersnaam,a.role_code`);
    assert.deepEqual(extra,[{gebruikersnaam:'mes.maintenance',role_code:'resource_catalog_manager'},{gebruikersnaam:'mes.maintenance',role_code:'resource_status_manager'},{gebruikersnaam:'mes.security.a',role_code:'resource_scope_administrator'}]);
    const {rows:[v]}=await c.query("SELECT count(*)::int AS n FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id=o.gebruiker_id WHERE g.actief");
    assert.equal(v.n,11);
  } finally {await c.end();}
  for(const gebruikersnaam of names){
    const r=await fetch("http://localhost:3000/auth/login",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({gebruikersnaam,wachtwoord:"demo"})});
    assert.equal(r.status,200,gebruikersnaam);
  }
  for(const gebruikersnaam of ["operator","operator.a","beheerder1","mes.laptop.system"]){
    const r=await fetch("http://localhost:3000/auth/login",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({gebruikersnaam,wachtwoord:"demo"})});
    assert.equal(r.status,401,gebruikersnaam);
  }
  const r=await fetch("http://localhost:3000/auth/omgeving");
  assert.equal(r.status,200);
  const o=await r.json();
  assert.equal(o.test,true);
  assert.deepEqual(o.testaccounts.map(x=>x.naam).sort(),[...names].sort());
})().catch(e=>{console.error(e.message);process.exitCode=1;});
JS

TOK=$(curl -fsS -X POST localhost:3000/auth/login -H 'content-type: application/json' -d '{"gebruikersnaam":"mes.system","wachtwoord":"demo"}' | node -e 'let s="";process.stdin.on("data",d=>s+=d);process.stdin.on("end",()=>{const t=JSON.parse(s).token;if(!t)process.exit(1);console.log(t)})') || fout "technische MES-testlogin mislukt"
curl -fsS localhost:3000/beheer/server -H "authorization: Bearer $TOK" | grep -q '"postgres":"18' || fout "serverinformatie niet beschikbaar voor technische MES-testidentiteit of verkeerde PostgreSQL-versie"
stopApp
pgDraait && fout "database draait nog na Ctrl+C"

# W46-03-A: simuleer de oorspronkelijke 23-grant fixture zonder andere data
# te wijzigen. Het echte herstel mag uitsluitend de drie extra grants toevoegen.
demoBewijs() {
  node --input-type=commonjs - "$1" <<'JS'
const fs=require("node:fs");
const {Client}=require("./server/node_modules/pg");
const assert=require("node:assert/strict");
const mode=process.argv[2];
const extra=["resource_catalog_manager","resource_status_manager","resource_scope_administrator"];
(async()=>{
 const i=JSON.parse(fs.readFileSync("instellingen.json","utf8"));
 const c=new Client(i.beheerDb); await c.connect();
 try {
  if(mode==="verwijder"){
   const x=await c.query("DELETE FROM fabriek.authorization_grant WHERE role_code=ANY($1)",[extra]);
   assert.equal(x.rowCount,3);
  }
  const {rows:[g]}=await c.query("SELECT count(*)::int AS n FROM fabriek.authorization_grant WHERE role_code=ANY($1)",[extra]);
  assert.equal(g.n,mode==="hersteld"?3:0);
  if(mode==="hersteld"){
   const {rows}=await c.query("SELECT u.gebruikersnaam,a.role_code FROM fabriek.authorization_grant a JOIN fabriek.gebruiker u ON u.id=a.user_id WHERE a.role_code=ANY($1) ORDER BY u.gebruikersnaam,a.role_code",[extra]);
   assert.deepEqual(rows,[{gebruikersnaam:"mes.maintenance",role_code:"resource_catalog_manager"},{gebruikersnaam:"mes.maintenance",role_code:"resource_status_manager"},{gebruikersnaam:"mes.security.a",role_code:"resource_scope_administrator"}]);
   const {rowCount}=await c.query("SELECT 1 FROM fabriek.onderhoud_log WHERE soort='herstel' AND gelukt AND melding LIKE 'W46-03-A eigenaarcorrectie fictieve fixture:%'");
   assert.ok(rowCount>=1);
  }
  if(mode==="voor-upgrade"){
   const {rows:[v]}=await c.query("SELECT max(nummer)::int AS n FROM fabriek.schema_versie");
   assert.equal(v.n,186);
   assert.equal((await c.query("SELECT to_regclass('fabriek.recipe_duplication_origin') AS t")).rows[0].t,null);
  }
  if(mode==="hersteld"){
   const {rows:[v]}=await c.query("SELECT max(nummer)::int AS n FROM fabriek.schema_versie");
   const fs=require("node:fs");
   const latest=Math.max(...fs.readdirSync("db/migraties").filter(n=>/^\d{4}_.+\.sql$/.test(n)).map(n=>Number(n.slice(0,4))));
   assert.equal(v.n,latest);
  }
  const bewijs={};
  const historischeFeiten={
   stapregistratie:["control_recipe_step_id","procedural_element_id"],
   waarde:[],
   control_recipe_revision:[],
   control_recipe_step:["execution_level"],
   control_recipe_execution_link:[],
   work_release_request_item:[],
   batch_besluit:[],
   keuring:[]
  };
  if(mode==="hersteld"){
   const {rows:[r]}=await c.query(`
     SELECT NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie
                         WHERE control_recipe_step_id IS NOT NULL OR procedural_element_id IS NOT NULL)
        AND NOT EXISTS (SELECT 1 FROM fabriek.control_recipe_step WHERE execution_level IS NOT NULL)
        AND NOT EXISTS (SELECT 1 FROM fabriek.lot WHERE direct_product_id IS NOT NULL) AS zonder_backfill
   `);
   assert.equal(r.zonder_backfill,true,"0186-feiten krijgen geen afgeleide identiteit of niveau");
  }
  for(const [t,nieuweKolommen] of Object.entries({
   batch:[],lot:["direct_product_id"],master_recipe:[],master_recipe_version:[],gebruiker:[],operator:[],...historischeFeiten
  })){
   const {rows:[r]}=await c.query(
     "SELECT count(*)::int AS n,md5(string_agg(feit::text,',' ORDER BY feit::text)) AS hash "+
     "FROM (SELECT to_jsonb(x) - $1::text[] AS feit FROM fabriek."+t+" x) feiten",
     [nieuweKolommen]);
   if(Object.hasOwn(historischeFeiten,t)) assert.ok(r.n>0,"Lege fictieve upgradefixture: "+t);
   bewijs[t]=r;
  }
  const {rows:[r]}=await c.query("SELECT count(*)::int AS n,md5(string_agg(to_jsonb(x)::text,',' ORDER BY id)) AS hash FROM fabriek.authorization_grant x WHERE NOT(role_code=ANY($1))",[extra]);
  bewijs.basisgrants=r;
  console.log(JSON.stringify(bewijs));
 }finally{await c.end();}
})().catch(e=>{console.error(e.message);process.exitCode=1;});
JS
}
start
DEMO_VOOR=$(demoBewijs verwijder) || fout "oorspronkelijke demo-grants simuleren"
if printf 'FICTIEVE W46\n' | node opstarten.mjs --demo-grants-herstellen --geen-browser >/tmp/demoherstel.log 2>&1; then fout "herstel op draaiende database toegestaan"; fi
curl -sf localhost:3000/gezondheid >/dev/null || fout "geweigerde herstelpoging heeft de server gestopt"
stopApp
start
[ "$(demoBewijs ontbrekend)" = "$DEMO_VOOR" ] || fout "normale start wijzigt demo-grants of praktijkdata"
stopApp
# Het nieuwe schema mag niet via de oude herstelroute worden gecorrigeerd.
if printf 'FICTIEVE W46\n' | node opstarten.mjs --demo-grants-herstellen --geen-browser >/tmp/demoherstel.log 2>&1; then fout "herstel na upgrade toegestaan"; fi
grep -q "uitsluitend op schema 0186" /tmp/demoherstel.log || fout "onjuiste afwijzingsreden na upgrade"
pgDraait && fout "geweigerd demoherstel laat database draaien"
# Vervang uitsluitend het schema in de geïsoleerde wegwerpdatabase door de
# historische installatie en bijbehorende dataset; geen omgekeerde migraties.
# Het oude schema over het nieuwe laden houdt in één transactie op elk object een slot vast; bij max_connections = 30
# (pakketinstelling) past dat sinds 0282 niet meer in de slottabel ("out of shared memory"). Alleen voor deze
# testopbouw meer sloten; een echte pc bouwt een lege database opnieuw op (DROP DATABASE) en heeft dit niet nodig.
postgres/bin/pg_ctl start -D data/pgdata -l /tmp/laptop-historical-pg.log -w -o "-p 54329 -c max_locks_per_transaction=256" >/dev/null
node --input-type=commonjs <<'JS' || fout "historische 0186-fixture opbouwen"
const fs=require("node:fs");
const path=require("node:path");
const assert=require("node:assert/strict");
const {Client}=require("./server/node_modules/pg");
const i=JSON.parse(fs.readFileSync("instellingen.json","utf8"));
const read=p=>fs.readFileSync(p,"utf8").split(/\r?\n/).filter(r=>!r.startsWith("\\")).join("\n");
(async()=>{
 const c=new Client(i.beheerDb); await c.connect();
 try {
  const historical=process.env.HIST;
  const data=read(path.join(historical,"tools/pakket/testdata.sql"));
  assert.match(data,/^-- Schemaversie: 186$/m);
  await c.query(read(path.join(historical,"db/schema.sql")));
  const seed=read("db/seed_accounts_demo.sql");
  const parts=seed.split("-- BEGIN MES DEMO IDENTITIES (ook gebruikt door Windows-starter)");
  const blocks=parts[1]?.split("-- END MES DEMO IDENTITIES");
  assert.equal(parts.length,2);
  assert.equal(blocks?.length,2);
  await c.query("BEGIN");
  try {
   await c.query("SET LOCAL session_replication_role = replica");
   await c.query(data);
   await c.query(read(path.join(historical,"tools/pakket/naar_nu.sql")));
   await c.query("SET LOCAL session_replication_role = origin");
   await c.query("SET LOCAL search_path = fabriek, public");
   await c.query("SELECT set_config('fabriek.gebruiker', 'seed', true)");
   await c.query("UPDATE gebruiker SET actief=false WHERE actief");
   await c.query(blocks[0]);
   // De oorspronkelijke praktijkfixture mist precies deze drie grants.
   const removed=await c.query("DELETE FROM fabriek.authorization_grant WHERE role_code=ANY($1)",[["resource_catalog_manager","resource_status_manager","resource_scope_administrator"]]);
   assert.equal(removed.rowCount,3);
   const {rows:[g]}=await c.query("SELECT count(*)::int AS n FROM fabriek.authorization_grant WHERE revoked_at IS NULL");
   assert.equal(g.n,23);
   await c.query("COMMIT");
  } catch(e) { await c.query("ROLLBACK"); throw e; }
  await c.query(read(path.join(historical,"db/rechten.sql")));
 } finally { await c.end(); }
})().catch(e=>{console.error(e.message);process.exitCode=1;});
JS
DEMO_VOOR=$(demoBewijs voor-upgrade) || fout "historisch praktijkbewijs ontbreekt"
postgres/bin/pg_ctl stop -D data/pgdata -m fast -w >/dev/null
if printf 'NEE\n' | node opstarten.mjs --demo-grants-herstellen --geen-browser >/tmp/demoherstel.log 2>&1; then fout "herstel zonder bevestiging toegestaan"; fi
pgDraait && fout "geweigerd demoherstel laat database draaien"
printf 'FICTIEVE W46\n' | node opstarten.mjs --demo-grants-herstellen --geen-browser >/tmp/demoherstel.log 2>&1 || { cat /tmp/demoherstel.log; fout "demoherstel mislukt"; }
pgDraait && fout "demoherstel laat database draaien"
grep -q "3 vaste grants toegevoegd" /tmp/demoherstel.log || fout "demoherstel mist drie grants"
# Herhaal de herstelcontrole vóór de normale start, die naar het actuele schema migreert.
printf 'FICTIEVE W46\n' | node opstarten.mjs --demo-grants-herstellen --geen-browser >/tmp/demoherstel.log 2>&1 || fout "herhaalde controle mislukt"
grep -q "0 vaste grants toegevoegd" /tmp/demoherstel.log || fout "demoherstel is niet idempotent"
pgDraait && fout "herhaalde demoherstelcontrole laat database draaien"
start
[ "$(demoBewijs hersteld)" = "$DEMO_VOOR" ] || fout "praktijkdata of bestaande basisgrants gewijzigd bij upgrade"
stopApp


# Simuleer de oude pakketconfiguratie op een kopie van de fictieve database:
# authenticatie en instellingen zijn legacy; schema blijft 0086.
# Leg vóór en na de omzetting alle batch-ID's en nummers vast.
oudeInstellingen() {
  node --input-type=commonjs <<'JS'
const fs=require("node:fs");
const i=JSON.parse(fs.readFileSync("instellingen.json","utf8"));
i.db={...i.db,user:"postgres",password:""};
delete i.beheerDb;
fs.writeFileSync("instellingen.json",JSON.stringify(i,null,2),{mode:0o600});
JS
  printf 'local all all trust\nhost all all 127.0.0.1/32 trust\nhost all all ::1/128 trust\n' > data/pgdata/pg_hba.conf
}
batchBewijs() {
  node --input-type=commonjs <<'JS'
const fs=require("node:fs");
const {Client}=require("./server/node_modules/pg");
const i=JSON.parse(fs.readFileSync("instellingen.json","utf8"));
(async()=>{
  const c=new Client(i.beheerDb ?? i.db);
  await c.connect();
  try {
    const {rows:[r]}=await c.query("SELECT count(*)::int AS n, md5(string_agg(id::text,',' ORDER BY id)) AS bewijs FROM fabriek.batch");
    if(!r.n) throw Error("Geen historische fictieve batches");
    console.log(JSON.stringify(r));
  } finally {await c.end();}
})().catch(e=>{console.error(e.message);process.exitCode=1;});
JS
}
# Start uitsluitend de testdatabase in oude configuratie om het referentiebewijs
# te meten; geen API starten met de oude verbinding.
oudeInstellingen
postgres/bin/pg_ctl start -D data/pgdata -l /tmp/laptop-legacy-pg.log -w -o "-p 54329" >/dev/null
VOOR=$(batchBewijs) || fout "historisch referentiebewijs"
postgres/bin/pg_ctl stop -D data/pgdata -m fast -w >/dev/null
start
NA=$(batchBewijs) || fout "historisch bewijs na omzetting"
[ "$VOOR" = "$NA" ] || fout "batchhistorie gewijzigd bij upgrade"
! grep -Eq '^[[:space:]]*[^#].*[[:space:]]trust([[:space:]]|$)' data/pgdata/pg_hba.conf || fout "trust na upgrade"
stopApp
# De automatisch gemaakte pre-upgradeback-up bevat nog trust. Herstel die
# en controleer dat de omzetting opnieuw plaatsvindt zonder batchverlies.
printf '1\n' | node opstarten.mjs --herstel --geen-browser > /tmp/laptoptest.log 2>&1 &
for i in $(seq 1 90); do curl -sf localhost:3000/gezondheid >/dev/null && break; sleep 1; done
curl -sf localhost:3000/gezondheid >/dev/null || fout "legacy-back-up start niet"
[ "$(batchBewijs)" = "$VOOR" ] || fout "batchhistorie gewijzigd bij legacy-herstel"
! grep -Eq '^[[:space:]]*[^#].*[[:space:]]trust([[:space:]]|$)' data/pgdata/pg_hba.conf || fout "trust na herstel"
stopApp
# Begin de bestaande back-uprotatieproef met een lege lijst van uitsluitend
# fictieve testback-ups; de actuele database blijft behouden.
rm -rf data/backups
# Bevinding 108: rest van een afgebroken kopie telt nooit als back-up en wordt opgeruimd.
mkdir -p data/backups/.incomplete_backup_fictief && echo fictief > data/backups/.incomplete_backup_fictief/PG_VERSION
# Punt 162 (D209): de laatste 5 blijven, plus de nieuwste van elke dag van de laatste 7 dagen met een back-up.
for d in 01 02 03 04 05 06 07 08 09; do mkdir data/backups/backup_2020-01-${d}_080000; done
for m in 0 1 2 3 4 5; do mkdir data/backups/backup_2020-01-09_090${m}00; done

start
KEPT=$(ls data/backups | grep '^backup_2020' | tr '\n' ' ')
[ "$KEPT" = "backup_2020-01-04_080000 backup_2020-01-05_080000 backup_2020-01-06_080000 backup_2020-01-07_080000 backup_2020-01-08_080000 backup_2020-01-09_090200 backup_2020-01-09_090300 backup_2020-01-09_090400 backup_2020-01-09_090500 " ] || fout "verkeerde back-ups bewaard: $KEPT"
rm -rf data/backups/backup_2020-*
grep -q "Back-up maken" /tmp/laptoptest.log || fout "geen back-up bij tweede start"
[ "$(ls data/backups | wc -l)" = "1" ] || fout "back-upmap klopt niet"
[ ! -e data/backups/.incomplete_backup_fictief ] || fout "onvolledige kopie niet opgeruimd"
[ "$(ls -A data/backups | wc -l)" = "1" ] || fout "tijdelijke kopie achtergebleven"
NIEUW=$(ls data/backups)
grep -Eq "^Back-up gemaakt: data/backups/$NIEUW \([0-9]+,[0-9] (kB|MB|GB)\)\.$" /tmp/laptoptest.log || fout "geen bevestiging met naam, locatie en grootte"
grep -q "^Back-up vastgelegd in het onderhoudslogboek" /tmp/laptoptest.log || fout "geen afzonderlijke registratiebevestiging"
TOK=$(curl -fsS -X POST localhost:3000/auth/login -H 'content-type: application/json' -d '{"gebruikersnaam":"mes.system","wachtwoord":"demo"}' | node -e 'let s="";process.stdin.on("data",d=>s+=d);process.stdin.on("end",()=>{const t=JSON.parse(s).token;if(!t)process.exit(1);console.log(t)})') || fout "technische MES-testlogin mislukt"
SERVER=$(curl -fsS localhost:3000/beheer/server -H "authorization: Bearer $TOK")
echo "$SERVER" | grep -q '"waarschuwingen":\[\]' || fout "waarschuwingen na back-up"
# Punt 61 (D209): back-ups waarvan de map weg is, staan niet meer in de lijst.
echo "$SERVER" | NIEUW=$NIEUW node -e 'let s="";process.stdin.on("data",d=>s+=d);process.stdin.on("end",()=>{const b=JSON.parse(s).recent.filter(x=>x.soort==="backup").map(x=>x.bestand);if(b.join()!==process.env.NIEUW){console.error(b);process.exit(1)}})' || fout "opgeruimde back-ups staan nog in de lijst"
echo "$SERVER" | grep -q '"maintenance_regime":"laptop"' || fout "onderhoudsvorm laptop niet gemeld (bevinding 109)"
echo "$SERVER" | grep -q '"laatsteHersteltest":null' || fout "laptop zonder hersteltest toont toch een hersteltest"
pkill -9 -f "node opstarten.mjs"; sleep 1
start
grep -q "draait nog van de vorige keer" /tmp/laptoptest.log || fout "database van harde stop niet hergebruikt"
stopApp

# Bevinding 110: afbreken verandert niets en legt niets vast.
VOOR_AFBREKEN=$(ls -d data/pgdata_voor_herstel_* 2>/dev/null | wc -l)
printf '\n' | node opstarten.mjs --herstel --geen-browser > /tmp/laptoptest.log 2>&1 || true
grep -q "Afgebroken; er is niets veranderd." /tmp/laptoptest.log || fout "afbreken herstel"
[ "$(ls -d data/pgdata_voor_herstel_* 2>/dev/null | wc -l)" = "$VOOR_AFBREKEN" ] || fout "afbreken heeft de database verplaatst"
pgDraait && fout "database gestart na afbreken"
KEUZE=$(ls data/backups | sort -r | head -1)
printf '1\n' | node opstarten.mjs --herstel --geen-browser > /tmp/laptoptest.log 2>&1 &
for i in $(seq 1 90); do curl -sf localhost:3000/gezondheid >/dev/null && break; sleep 1; done
curl -sf localhost:3000/gezondheid >/dev/null || fout "beveiligde back-up start niet"
grep -q "Back-up teruggezet" /tmp/laptoptest.log || fout "terugzetten"
grep -q "^Back-up teruggezet en gecontroleerd: $KEUZE (schemaversie [0-9]*). Vastgelegd in het onderhoudslogboek als handmatig herstel; dit is geen hersteltest.$" /tmp/laptoptest.log || fout "herstel niet bevestigd na registratie"
[ "$(grep -n "Back-up gekopieerd. De database wordt nu gestart" /tmp/laptoptest.log | cut -d: -f1)" -lt "$(grep -n "^Back-up teruggezet en gecontroleerd" /tmp/laptoptest.log | cut -d: -f1)" ] || fout "succes gemeld vóór controle"
KEUZE="$KEUZE" node --input-type=commonjs <<'JS' || fout "herstelregistratie in onderhoudslogboek"
const fs = require("node:fs");
const { Client } = require("./server/node_modules/pg");
const assert = require("node:assert/strict");
const i = JSON.parse(fs.readFileSync("instellingen.json", "utf8"));
(async () => {
  const c = new Client(i.db);
  await c.connect();
  try {
    const { rows: [r] } = await c.query("SELECT soort, gelukt, bestand, melding FROM fabriek.onderhoud_log WHERE soort='herstel' ORDER BY id DESC LIMIT 1");
    assert.equal(r.gelukt, true);
    assert.equal(r.bestand, process.env.KEUZE);
    assert.match(r.melding, /^Handmatig teruggezet op deze laptop .*geen hersteltest/);
    const { rows: [t] } = await c.query("SELECT count(*)::int AS n FROM fabriek.onderhoud_log WHERE soort='hersteltest'");
    assert.equal(t.n, 0, "handmatig herstel is geen hersteltest");
  } finally { await c.end(); }
})().catch(e => { console.error(e.message); process.exit(1); });
JS
stopApp

# Bevinding 110: veilig terugzetten. Fictieve kapotte back-ups krijgen een naam die als nieuwste bovenaan staat.
herstelAantal() { ls -d data/pgdata_voor_herstel_* 2>/dev/null | wc -l; }
# a) Onvolledige back-up: kopie wordt geweigerd vóór het wisselen; er verandert niets.
mkdir -p data/backups/backup_2099-01-01_000000_vtest && echo fictief > data/backups/backup_2099-01-01_000000_vtest/LEESMIJ
VOOR_A=$(herstelAantal)
printf '1\n' | node opstarten.mjs --herstel --geen-browser > /tmp/laptoptest.log 2>&1 && fout "onvolledige back-up niet geweigerd"
grep -q "Terugzetten mislukt: de back-up bevat geen volledige database" /tmp/laptoptest.log || fout "geen duidelijke melding bij onvolledige back-up"
grep -q "Er is niets veranderd" /tmp/laptoptest.log || fout "geen bevestiging dat er niets veranderde"
[ "$(herstelAantal)" = "$VOOR_A" ] || fout "huidige database verplaatst bij onvolledige back-up"
[ -z "$(ls -A data | grep '^\.restore_incomplete_')" ] || fout "tijdelijke herstelkopie achtergebleven"
pgDraait && fout "database draait na geweigerd terugzetten"
rm -rf data/backups/backup_2099-01-01_000000_vtest
# b) Back-up die niet start: na het wisselen faalt de start; de oude database komt automatisch terug.
echo fictief > data/pgdata/mes_test_marker
AANTAL_BACKUPS=$(ls data/backups | wc -l)
cp -r "data/backups/$(ls data/backups | sort -r | head -1)" data/backups/backup_2099-01-01_000000_vtest
rm -f data/backups/backup_2099-01-01_000000_vtest/global/pg_control data/backups/backup_2099-01-01_000000_vtest/mes_test_marker
printf '1\n' | node opstarten.mjs --herstel --geen-browser > /tmp/laptoptest.log 2>&1 && fout "kapotte back-up toch gestart"
grep -q "Back-up gekopieerd" /tmp/laptoptest.log || fout "kapotte back-up niet tot het wisselen gekomen"
grep -q "automatisch teruggezet; er is niets verwijderd" /tmp/laptoptest.log || fout "geen automatisch terugzetten na mislukte start"
! grep -q "Back-up teruggezet en gecontroleerd" /tmp/laptoptest.log || fout "succes gemeld bij mislukte start"
[ -f data/pgdata/mes_test_marker ] || fout "oorspronkelijke database niet terug na mislukte start"
[ "$(ls -d data/pgdata_mislukt_herstel_* 2>/dev/null | wc -l)" = "1" ] || fout "mislukte poging niet apart bewaard"
[ "$(ls data/backups | wc -l)" = "$((AANTAL_BACKUPS + 1))" ] || fout "start-back-up van ongecontroleerde database of back-up weggeroteerd"
pgDraait && fout "database draait na mislukt terugzetten"
rm -rf data/backups/backup_2099-01-01_000000_vtest data/pgdata/mes_test_marker data/pgdata_mislukt_herstel_*
start
[ "$(batchBewijs)" = "$VOOR" ] || fout "batchhistorie gewijzigd na automatisch terugzetten"
stopApp
wacht() { for i in $(seq 1 90); do curl -sf localhost:3000/gezondheid >/dev/null && return 0; sleep 1; done; fout "applicatie start niet"; }
login() { curl -s -o /dev/null -w "%{http_code}" -X POST localhost:3000/auth/login -H 'content-type: application/json' -d "{\"gebruikersnaam\":\"$1\",\"wachtwoord\":\"$2\"}"; }

# Lege fabriek: drie afzonderlijke fictieve beheeridentiteiten.
printf 'Testreferentie\nmes.test.system\nwachtwoord123\nwachtwoord123\nmes.test.security.a\nsecurity123a\nsecurity123a\nmes.test.security.b\nsecurity123b\nsecurity123b\n' | node opstarten.mjs --geen-browser --leeg > /tmp/laptoptest.log 2>&1 &
wacht
grep -q "MES-bootstrap voltooid" /tmp/laptoptest.log || fout "geen gecontroleerde bootstrap"
[ "$(login mes.test.system wachtwoord123)" = "200" ] || fout "system administrator kan niet inloggen"
[ "$(login mes.test.security.a security123a)" = "200" ] || fout "security A kan niet inloggen"
[ "$(login mes.test.security.b security123b)" = "200" ] || fout "security B kan niet inloggen"
[ "$(login beheerder1 demo)" = "401" ] || fout "testaccount bestaat nog in de lege fabriek"
stopApp

# Oude noodsleutel is uitsluitend diagnose; credentials blijven gelijk.
printf 'mes.test.system\n' | node opstarten.mjs --geen-browser --beheerder > /tmp/laptoptest.log 2>&1 &
wacht
grep -q "Oude noodsleutel uitgeschakeld" /tmp/laptoptest.log || fout "oude noodsleutel niet geblokkeerd"
[ "$(login mes.test.system wachtwoord123)" = "200" ] || fout "diagnose heeft bestaand wachtwoord gewijzigd"
[ "$(login mes.test.system nieuwwachtwoord)" = "401" ] || fout "diagnose heeft een nieuw wachtwoord ingesteld"
stopApp
pgDraait && fout "database draait nog aan het eind"
echo "Laptoppakket: controles geslaagd (SCRAM, runtime, eerste start, stoppen, back-up, harde stop, terugzetten, bootstrap, hersteldiagnose)."
