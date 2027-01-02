// Integratietest van de API tegen een echte (test)database.
// LET OP: de database wordt leeggemaakt en opnieuw gevuld met fictieve configuratie.
import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { createHash, randomUUID } from "node:crypto";
import { bouwApp, startpagina, type App } from "../src/app.js";
import { maakPool, controleerRuntimeRechten, type Db } from "../src/db.js";

const DB_URL = process.env.TEST_DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
// De applicatie zelf draait altijd als mes_app (beperkte rechten, zie db/rechten.sql; D24). Zonder die
// verbinding draait de app als eigenaar en gelden eigenaar-only-regels niet (#153): dan niet testen.
const APP_DB_URL = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB_URL || APP_DB_URL === DB_URL) {
  throw new Error("Stel TEST_APP_DATABASE_URL in op de beperkte mes_app-testverbinding, los van TEST_DATABASE_URL (D24, #153)");
}

let app: App;
let beheerDb: Db; // schema laden en testgegevens klaarzetten
let db: Db; // de verbinding van de applicatie

type Antwoord = { status: number; body: any };

async function verzoek(methode: string, pad: string, token?: string, body?: unknown, extraHeaders: Record<string,string> = {}): Promise<Antwoord> {
  const r = await app.inject({
    method: methode as never,
    url: pad,
    headers: { ...extraHeaders, ...(token ? { authorization: `Bearer ${token}` } : {}) },
    payload: body as never,
  });
  return { status: r.statusCode, body: r.body ? JSON.parse(r.body) : null };
}

/** Bestaande (historische) batch zoals de vóór D124/C4 gesloten operatorroute hem maakte; fictieve fixture (D97). */
async function bestaandeBatch(batchnummer: string, id?: string, gebruiker?: string): Promise<void> {
  await beheerDb.query(`INSERT INTO fabriek.batch(id,batchnummer,bron,aangemaakt_door) VALUES (coalesce($1::uuid,gen_random_uuid()),$2,'operator',
    (SELECT o.id FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id=o.gebruiker_id WHERE g.gebruikersnaam=$3))`, [id ?? null, batchnummer, gebruiker ?? null]);
}

async function login(naam: string, pc?: string): Promise<string> {
  const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: naam, wachtwoord: "demo", pc });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  return r.body.token;
}

/** D130/L4 (#147): plannerbatches en lotvoorstellen ontstaan niet meer via de app. Bestaande
 * dagplanning blijft getest met eigenaarfixtures (fictief). */
async function planFixture(aantal: number, dag: string, productId: string | null = null, opmerking: string | null = null): Promise<string[]> {
  const { rows } = await beheerDb.query(
    "SELECT fabriek.plan_batches($1, $2::date, $3, $4, (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'planner1')) AS nr",
    [aantal, dag, productId, opmerking]);
  return rows.map((r) => r.nr as string);
}
/** D191: lots zonder recept ontstaan niet meer via de app. Historische lots bouwen de tests als eigenaar na. */
async function legacyLot(lotnummer: string, batchnummers: string[], reason: string | null = null, ids: { lot?: string; registration?: string } = {}, account = "operator.a") {
  const { rows: [r] } = await beheerDb.query(`SELECT fabriek.maak_lot($1, (SELECT array_agg(id) FROM fabriek.batch WHERE batchnummer = ANY($2::text[])),
    (SELECT id FROM fabriek.pc WHERE naam = 'PC-01'), (SELECT o.id FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = $6), $4, $5, $3) AS id`,
    [lotnummer, batchnummers, reason, ids.lot ?? null, ids.registration ?? null, account]);
  return r.id as string;
}
async function voorstelFixture(batchnummers: string[], opmerking: string | null = null): Promise<number> {
  const { rows: [v] } = await beheerDb.query(
    `SELECT fabriek.bewaar_lot_voorstel(NULL,
       (SELECT array_agg(b.id ORDER BY array_position($1::text[], b.batchnummer)) FROM fabriek.batch b WHERE b.batchnummer = ANY($1::text[])),
       $2, (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'planner1')) AS id`,
    [batchnummers, opmerking]);
  const { rows: [n] } = await beheerDb.query("SELECT nummer FROM fabriek.lot_voorstel WHERE id = $1", [v.id]);
  return n.nummer as number;
}

/** Normale fictieve waarden voor alle velden van een registratie. */
function waardenVoor(reg: any, afwijkend: Record<string, [number | null, number]> = {}) {
  return reg.velden.map((v: any) => {
    const [setting, gemeten] =
      afwijkend[v.code] ??
      (v.soort === "procesparameter"
        ? v.code.endsWith(".1") ? [80, 81] : v.code === "S3.3" ? [5, 5.1] : [800, 805]
        : v.soort === "gewicht" ? [null, reg.niveau === "batch" ? 410 : 1640] : [null, 3.1]);
    return { id: randomUUID(), veldcode: v.code, setting, gemeten };
  });
}

async function doorloop(token: string, nummer: string, soort: "batch" | "lot", van: number, tot: number) {
  for (let k = van; k <= tot; k++) {
    const start = await verzoek("POST", "/registraties", token, {
      stapcode: `PS${k}`,
      ...(soort === "batch" ? { batchnummer: nummer } : { lotnummer: nummer }),
    });
    assert.equal(start.status, 201, `PS${k}: ${JSON.stringify(start.body)}`);
    const w = await verzoek("POST", `/registraties/${start.body.id}/waarden`, token, { waarden: waardenVoor(start.body) });
    assert.equal(w.status, 200, JSON.stringify(w.body));
    const gs = start.body.grondstoffen.filter((g: any) => g.verplicht && !g.gebruik);
    if (gs.length) {
      const r = await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, token, {
        grondstoffen: gs.map((g: any) => ({ id: randomUUID(), code: g.code, partij: `LEV-${g.code}-TEST`, hoeveelheid: 120 })),
      });
      assert.equal(r.status, 200, JSON.stringify(r.body));
    }
    const a = await verzoek("POST", `/registraties/${start.body.id}/afronden`, token);
    assert.equal(a.status, 200, JSON.stringify(a.body));
  }
}

before(async () => {
  beheerDb = maakPool(DB_URL);
  await beheerDb.query(readFileSync(new URL("../../db/schema.sql", import.meta.url), "utf8"));
  await beheerDb.query(readFileSync(new URL("../../db/seed_config.sql", import.meta.url), "utf8"));
  await beheerDb.query(readFileSync(new URL("../../db/seed_accounts_demo.sql", import.meta.url), "utf8"));
  // Alleen fictieve API-regressieaccounts: expliciete actuele MES-grants,
  // geen productie-upgrade of automatische mapping van oude rollen.
  // Technisch beheer krijgt geen engineering- of securityrecht.
  await beheerDb.query(`
    INSERT INTO fabriek.authorization_grant(user_id,role_code)
    SELECT g.id,v.role_code FROM (VALUES
      ('operator.a','operator'),('operator.b','operator'),
      ('operator.c','operator'),('operator.d','operator'),
      ('ploegleider1','shift_supervisor'),('ploegleider2','shift_supervisor'),
      ('kwaliteit1','quality_approver'),
      ('beheerder1','system_administrator'),('analist1','analyst_management'),
      ('planner1','production_planner'),('productiemanager1','manufacturing_manager'),
      ('scherm1','display_integration')
    ) v(naam,role_code)
    JOIN fabriek.gebruiker g ON g.gebruikersnaam=v.naam
    WHERE NOT g.gedeeld
  `);

  await beheerDb.query(readFileSync(new URL("../../db/rechten.sql", import.meta.url), "utf8"));
  // De meeste tests zijn van vóór de keuring (#64): daar meet de operator alles. De keuring heeft een eigen test.
  await beheerDb.query("UPDATE fabriek.veld SET gemeten_door = 'productie' WHERE processtap_id IN (SELECT id FROM fabriek.processtap WHERE soort = 'proces')");
  db = maakPool(APP_DB_URL);
  await controleerRuntimeRechten(db); // de app-verbinding is aantoonbaar de beperkte login (#153)
  app = await bouwApp({ db, jwtGeheim: "test-geheim-dat-lang-genoeg-is-0123456789" });
});

after(async () => {
  if (app) await app.close();
  if (db) await db.end();
  if (beheerDb) await beheerDb.end();
});

/** D185: elke eenheid van een meetveld staat in de (fictieve) eenhedencatalogus. */
async function unitsFor(fields:{eenheid:string|null}[]) {
  for (const symbol of new Set(fields.map(f=>f.eenheid).filter((x):x is string=>!!x)))
    await beheerDb.query(`WITH k AS (INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics)
        SELECT (SELECT id FROM fabriek.quantity_dimension LIMIT 1),'API-D185-'||$1::text,'Fictief','ratio' WHERE NOT EXISTS (SELECT 1 FROM fabriek.measurement_unit WHERE symbol=$1::text) RETURNING id)
      INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) SELECT id,'API-D185-'||$1::text,$1::text,'Fictief' FROM k`,[symbol]);
}

describe("W46-03-A standaard MES-demoautorisaties", () => {
  test("werkelijke demoaccounts zonder tijdelijke grants: middelen en security gescheiden", async () => {
    const matrix = [
      ["mes.maintenance", true, true, false, false],
      ["mes.security.a", false, false, true, false],
      ["mes.security.b", false, false, false, false],
      ["mes.system", false, false, false, true],
      ["mes.operator", false, false, false, false],
      ["mes.planner", false, false, false, false],
    ] as const;
    for (const [name, catalog, status, scope, accounts] of matrix) {
      const token = await login(name);
      const p = await verzoek("GET", "/auth/permissions", token);
      assert.equal(p.status, 200, name);
      assert.equal(p.body.resourceCatalog, catalog, name);
      assert.equal(p.body.resourceStatus, status, name);
      assert.equal(p.body.global.includes("resource.scope.manage"), scope, name);
      assert.equal(p.body.global.includes("account.manage"), accounts, name);
      for (const [path, allowed] of [
        ["/resources/", catalog],
        ["/resources/capabilities", catalog],
        ["/resources/workstations", catalog],
        ["/resources/statuses", status],
        ["/resources/scopes", scope],
        ["/beheer/gebruikers", accounts],
      ] as const) {
        const response = await verzoek("GET", path, token);
        assert.equal(response.status, allowed ? 200 : 403, name + " " + path + " " + JSON.stringify(response.body));
      }
      assert.equal(p.body.global.includes("dispatch.release"), false, name);
      assert.equal(p.body.global.includes("recipe.release"), false, name);
    }
  });
});

describe("D24 effectieve runtime-rechten", () => {
  test("database-eigenaar wordt geweigerd", async () => {
    await assert.rejects(controleerRuntimeRechten(beheerDb), /beperkte MES-databasegebruiker/);
  });
  test("beperkte applicatielogin wordt geaccepteerd", async () => {
    assert.notEqual(APP_DB_URL, DB_URL, "TEST_APP_DATABASE_URL moet een afzonderlijke login zijn");
    await controleerRuntimeRechten(db);
  });
  test("indirecte verhoogde rechten worden geweigerd", async () => {
    await beheerDb.query("GRANT pg_read_all_data TO mes_app");
    try {
      await assert.rejects(controleerRuntimeRechten(db), /beperkte MES-databasegebruiker/);
    } finally {
      await beheerDb.query("REVOKE pg_read_all_data FROM mes_app");
    }
    await controleerRuntimeRechten(db);
  });
  test("CREATE-recht op database wordt geweigerd", async () => {
    const { rows } = await beheerDb.query("SELECT quote_ident(current_database()) AS naam");
    const naam = rows[0].naam;
    await beheerDb.query(`GRANT CREATE ON DATABASE ${naam} TO mes_app`);
    try {
      await assert.rejects(controleerRuntimeRechten(db), /beperkte MES-databasegebruiker/);
    } finally {
      await beheerDb.query(`REVOKE CREATE ON DATABASE ${naam} FROM mes_app`);
    }
    await controleerRuntimeRechten(db);
  });
  test("CREATE-recht in publiek schema wordt geweigerd", async () => {
    await beheerDb.query("GRANT CREATE ON SCHEMA public TO mes_app");
    try {
      await assert.rejects(controleerRuntimeRechten(db), /beperkte MES-databasegebruiker/);
    } finally {
      await beheerDb.query("REVOKE CREATE ON SCHEMA public FROM mes_app");
    }
    await controleerRuntimeRechten(db);
  });
});

describe("inloggen en rollen", () => {
  test("verkeerd wachtwoord geeft 401", async () => {
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "operator", wachtwoord: "fout", pc: "PC-01" });
    assert.equal(r.status, 401);
  });
  test("operator mag zonder pc inloggen (startpagina, D54), maar niet zonder pc invoeren", async () => {
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "operator.b", wachtwoord: "demo" });
    assert.equal(r.status, 200);
    const fout = await verzoek("POST", "/batches", r.body.token, { batchnummer: "B-2026-8031" });
    assert.equal(fout.status, 400);
    assert.match(fout.body.fout, /pc/);
  });
  test("zonder token geen toegang", async () => {
    assert.equal((await verzoek("GET", "/config/stappen")).status, 401);
  });
  test("gedeeld account kan niet inloggen", async () => {
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "operator", wachtwoord: "demo", pc: "PC-01" });
    assert.equal(r.status, 401);
  });
  test("analist mag geen invoer doen", async () => {
    const t = await login("analist1");
    assert.equal((await verzoek("POST", "/batches", t, { batchnummer: "B-2026-0999" })).status, 403);
  });
  test("kwaliteit mag lezen en meten, maar geen batch maken of beheren", async () => {
    const t = await login("kwaliteit1");
    assert.equal((await verzoek("GET", "/analyse/afwijkingen", t)).status, 200);
    assert.equal((await verzoek("POST", "/batches", t, { batchnummer: "B-2026-0998" })).status, 403);
    assert.equal((await verzoek("PATCH", "/beheer/velden/S1.1", t, { naam: "x" })).status, 403);
  });
  test("D101: fabriekbrede overzichten vereisen actuele globale MES-leesrechten", async () => {
    const system = await login("mes.system");
    const security = await login("mes.security.a");
    const reader = await login("mes.analyst");
    const name = "mes.scope.overview";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))", [name]);
    await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT g.id,'analyst_management',p.id FROM fabriek.gebruiker g CROSS JOIN fabriek.product p WHERE g.gebruikersnaam=$1 AND p.code='PRD-A'", [name]);
    const scoped = await login(name);
    for (const path of ["/planning/producten", "/werkvoorraad", "/analyse/samenvatting", "/config/stappen"]) {
      for (const token of [system, security, scoped]) {
        assert.equal((await verzoek("GET", path, token)).status, 403, path);
      }
      assert.equal((await verzoek("GET", path, reader)).status, 200, path);
    }
  });
  test("D101: permissionprojectie is persoonlijk, actueel en scopebewust", async () => {
    assert.equal((await verzoek("GET","/auth/permissions")).status,401);
    const system = await verzoek("GET","/auth/permissions",await login("mes.system"));
    assert.equal(system.status,200,JSON.stringify(system.body));
    assert.ok(system.body.global.includes("account.manage"));
    assert.ok(!system.body.global.includes("process.parameter.manage"));
    assert.equal(system.body.personal,true);
    const display = await verzoek("GET","/auth/permissions",await login("mes.display"));
    assert.equal(display.status,200);
    assert.equal(display.body.personal,false);
    assert.equal(display.body.linkedPerson,false);
    assert.ok(display.body.global.includes("display.downtime.read"));
    assert.ok(!display.body.global.includes("execution.read"));
    const token = await login("mes.scope.overview");
    const scoped = await verzoek("GET","/auth/permissions",token);
    assert.equal(scoped.status,200,JSON.stringify(scoped.body));
    assert.ok(!scoped.body.global.includes("analysis.execution.read"));
    assert.deepEqual(scoped.body.products.filter((p: any)=>p.permission==="analysis.execution.read"),[{permission:"analysis.execution.read",product:"PRD-A"}]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.scope.overview')");
    const revoked = await verzoek("GET","/auth/permissions",token);
    assert.equal(revoked.status,200);
    assert.deepEqual(revoked.body.products,[]);
    assert.deepEqual(revoked.body.global,[]);
  });
  test("D101: inactieve configuratie vereist engineeringbeheer", async () => {
    const op = await login("mes.operator");
    const engineer = await login("mes.engineer");
    assert.equal((await verzoek("GET", "/config/stappen?ookInactief=true", op)).status,403);
    const r = await verzoek("GET", "/config/stappen?ookInactief=true", engineer);
    assert.equal(r.status,200,JSON.stringify(r.body));
  });
  test("D101: werkstationbinding volgt grants en persoonlijke koppeling, niet legacyrol", async () => {
    const name = "mes.pc.scope";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[name]);
    await beheerDb.query("INSERT INTO fabriek.operator(naam,gebruiker_id) SELECT gebruikersnaam,id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[name]);
    const token = await login(name);
    assert.equal((await verzoek("POST","/auth/pc",token,{pc:"PC-01"})).status,403);
    const {rows:[grant]} = await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT g.id,'operator',p.id FROM fabriek.gebruiker g CROSS JOIN fabriek.product p WHERE g.gebruikersnaam=$1 AND p.code='PRD-A' RETURNING id",[name]);
    const bound = await verzoek("POST","/auth/pc",token,{pc:"PC-01"});
    assert.equal(bound.status,200,JSON.stringify(bound.body));
    assert.equal(bound.body.operator.naam,name);
    assert.equal(bound.body.naamKiezen,false);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("POST","/auth/pc",token,{pc:"PC-01"})).status,403);
    for (const account of ["mes.system","mes.security.a","mes.display"]) {
      assert.equal((await verzoek("POST","/auth/pc",await login(account),{pc:"PC-01"})).status,403);
    }
  });
  test("configuratie: 18 processtappen en 3 keuringsstappen, PS16 is de lot-stap", async () => {
    const t = await login("analist1");
    const r = await verzoek("GET", "/config/stappen", t);
    assert.equal(r.body.length, 21);  // 18 processtappen en 3 keuringsstappen (#80)
    assert.equal(r.body.find((s: any) => s.is_lot_stap).code, "PS16");
    assert.deepEqual(r.body[2].velden.map((v: any) => v.code), ["S3.1", "S3.2", "S3.3"]);
  });
});

describe("productie van batch tot lot", () => {
  let op: string;
  let pl: string;

  before(async () => {
    op = await login("operator.c", "PC-01");
    pl = await login("ploegleider1", "PC-02");
  });

  test("batchnummer met verkeerd formaat geeft 400", async () => {
    assert.equal((await verzoek("POST", "/batches", op, { batchnummer: "batch-1" })).status, 400);
  });

  test("ongeplande batch aanmaken is gesloten (D98/D124 C4), ook voor een bestaand nummer", async () => {
    await bestaandeBatch("B-2026-0100");
    assert.equal((await verzoek("POST", "/batches", op, { batchnummer: "B-2026-0100" })).status, 409);
    const nieuw = await verzoek("POST", "/batches", op, { batchnummer: "B-2026-0101" });
    assert.equal(nieuw.status, 409); assert.match(nieuw.body.fout, /gesloten/);
    const { rows: [n] } = await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.batch WHERE batchnummer='B-2026-0101'");
    assert.equal(n.n, 0, "geen omzeiling via de oude API");
  });

  test("databaseregel komt als leesbare melding terug (422)", async () => {
    const r = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: "B-2026-0100" });
    assert.equal(r.status, 422);
    assert.equal(r.body.fout, "Stap PS1 moet eerst afgerond zijn");
  });

  test("zelfde registratie-id opnieuw versturen maakt geen tweede registratie", async () => {
    const id = randomUUID();
    const a = await verzoek("POST", "/registraties", op, { id, stapcode: "PS1", batchnummer: "B-2026-0100" });
    const b = await verzoek("POST", "/registraties", op, { id, stapcode: "PS1", batchnummer: "B-2026-0100" });
    assert.equal(a.status, 201);
    assert.equal(b.status, 200);
    assert.equal(b.body.id, id);
    // Waarden met eigen id ook twee keer versturen.
    const waarden = waardenVoor(a.body, { "S1.1": [80, 86] });
    assert.equal((await verzoek("POST", `/registraties/${id}/waarden`, op, { waarden })).status, 200);
    const nogmaals = await verzoek("POST", `/registraties/${id}/waarden`, op, { waarden });
    assert.equal(nogmaals.status, 200);
    const s11 = nogmaals.body.velden.find((v: any) => v.code === "S1.1");
    assert.equal(s11.waarde.markering, "buiten_tolerantie");
  });

  test("een gestarte stap overnemen: een ander rondt af op een andere pc (#55)", async () => {
    const a = await login("operator.a", "PC-01");
    const b = await login("operator.b", "PC-03");
    await bestaandeBatch("B-2026-0955");
    const start = await verzoek("POST", "/registraties", a, { stapcode: "PS1", batchnummer: "B-2026-0955" });
    assert.equal(start.status, 201);
    // Een tweede start (bijv. uit de wachtrij van een pc die offline was) zegt wie hem startte.
    const dubbel = await verzoek("POST", "/registraties", b, { stapcode: "PS1", batchnummer: "B-2026-0955" });
    assert.equal(dubbel.status, 422);
    assert.match(dubbel.body.fout, /^Stap PS1 staat nog open: gestart door Operator A op PC-01 om .*Open hem bij Bezig/);
    assert.equal((await verzoek("POST", `/registraties/${start.body.id}/waarden`, b, { waarden: waardenVoor(start.body) })).status, 200);
    const gs = start.body.grondstoffen.filter((g: any) => g.verplicht);
    await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, b, {
      grondstoffen: gs.map((g: any) => ({ id: randomUUID(), code: g.code, partij: "LEV-TEST-55", hoeveelheid: 100 })),
    });
    const af = await verzoek("POST", `/registraties/${start.body.id}/afronden`, b);
    assert.equal(af.status, 200, JSON.stringify(af.body));
    assert.equal(af.body.operator, "Operator A");
    assert.equal(af.body.pc, "PC-01");
    assert.equal(af.body.afgerond_door, "Operator B");
    assert.equal(af.body.afgerond_pc, "PC-03");
  });

  test("nainvoeren na papier: ploegleider wel, operator niet (#75)", async () => {
    await bestaandeBatch("B-2026-0956");
    const k = await verzoek("GET", "/nalevering/keuzes", pl);
    assert.equal(k.status, 200);
    assert.equal((await verzoek("GET", "/nalevering/keuzes", op)).status, 403);
    assert.equal((await verzoek("GET", "/nalevering/keuzes", await login("mes.system"))).status, 403);
    assert.equal((await verzoek("GET", "/nalevering/keuzes", await login("mes.supervisor"))).status, 200);
    const pc = k.body.pcs.find((p: any) => p.naam === "PC-04").id;
    const wie = k.body.operators.find((o: any) => o.naam === "Operator D").id;
    const uur = 3600_000;
    const body = {
      stapcode: "PS1", nummer: "B-2026-0956", pc, operator: wie,
      begin: new Date(Date.now() - 3 * uur).toISOString(), eind: new Date(Date.now() - 2 * uur).toISOString(),
      reden: "server en pc uit door stroomstoring",
      waarden: [{ veldcode: "S1.1", setting: 80, gemeten: 81 }, { veldcode: "S1.2", gemeten: 410 }],
      grondstoffen: [{ code: "GS-A", partij: "LEV-PAPIER-75", hoeveelheid: 120 }],
    };
    assert.equal((await verzoek("POST", "/nalevering", op, body)).status, 403);
    for (const id of [null, randomUUID()]) {
      const wrongContract = await verzoek("POST", "/nalevering", pl, { ...body, control_recipe_stap_id: id });
      assert.equal(wrongContract.status, 400, JSON.stringify(wrongContract.body));
    }
    const r = await verzoek("POST", "/nalevering", pl, body);
    assert.equal(r.status, 201, JSON.stringify(r.body));
    assert.equal(r.body.status, "afgerond");
    assert.equal(r.body.operator, "Operator D");
    assert.equal(r.body.pc, "PC-04");
    assert.equal(r.body.nageleverd_door, "ploegleider1");
    assert.equal(r.body.nageleverd_reden, "server en pc uit door stroomstoring");
    assert.equal(new Date(r.body.gestart_op).getTime(), new Date(body.begin).getTime());
    assert.equal(new Date(r.body.afgerond_op).getTime(), new Date(body.eind).getTime());
    // De volgende stap kan niet vóór het einde van PS1 beginnen.
    const te = await verzoek("POST", "/nalevering", pl, { ...body, stapcode: "PS2", begin: new Date(Date.now() - 2.5 * uur).toISOString(), waarden: [], grondstoffen: [] });
    assert.equal(te.status, 422);
    assert.match(te.body.fout, /vóór het einde van de vorige stap/);
  });

  test("ingevuld veld opnieuw invullen: zelfde waarde is goed, een andere wordt een conflict (#85)", async () => {
    const lijst = await verzoek("GET", "/registraties?status=open&stapcode=PS1", op);
    const id = lijst.body[0].id;
    const nu = (await verzoek("GET", `/registraties/${id}`, op)).body.velden.find((v: any) => v.code === "S1.2").waarde.gemeten;
    const zelfde = await verzoek("POST", `/registraties/${id}/waarden`, op, { waarden: [{ veldcode: "S1.2", gemeten: nu }] });
    assert.equal(zelfde.status, 200, JSON.stringify(zelfde.body));
    assert.equal(zelfde.body.conflicten.length, 0);
    const invoer = { waarden: [{ id: randomUUID(), veldcode: "S1.2", gemeten: 400 }] };
    const r = await verzoek("POST", `/registraties/${id}/waarden`, op, invoer);
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.conflicten.length, 1);
    assert.equal(r.body.conflicten[0].code, "S1.2");
    assert.equal(r.body.conflicten[0].nieuw, "400");
    assert.equal(r.body.conflicten[0].wie_kiest, "ploegleider");
    assert.equal(r.body.velden.find((v: any) => v.code === "S1.2").waarde.gemeten, nu, "de eerste waarde blijft staan");
    // Opnieuw versturen uit de wachtrij: geen tweede conflict.
    assert.equal((await verzoek("POST", `/registraties/${id}/waarden`, op, invoer)).body.conflicten.length, 1);
    assert.equal((await verzoek("GET", "/conflicten", op)).status, 403);
    assert.equal((await verzoek("GET", "/conflicten", await login("mes.system"))).status, 403);
    assert.equal((await verzoek("GET", "/conflicten", await login("mes.quality"))).status, 403);
    const qualityConflicts = await verzoek("GET", "/conflicten", await login("mes.quality.approver"));
    assert.equal(qualityConflicts.status, 200);
    assert.ok(!qualityConflicts.body.some((x: any) => x.registratie_id === id), "kwaliteitsbeslisrecht geeft geen productiecorrectierecht");
    const open = await verzoek("GET", "/conflicten", pl);
    assert.equal(open.status, 200);
    const c = open.body.find((x: any) => x.registratie_id === id);
    assert.ok(c && c.stap === "PS1" && c.nummer.startsWith("B-"));
    assert.equal((await verzoek("POST", `/conflicten/${c.id}/oplossen`, op, { keuze: "bestaand", reden: "Eerste invoer gecontroleerd" })).status, 403);
    const opgelost = await verzoek("POST", `/conflicten/${c.id}/oplossen`, pl, { keuze: "bestaand", reden: "Eerste invoer gecontroleerd" });
    assert.equal(opgelost.status, 200, JSON.stringify(opgelost.body));
    assert.equal(opgelost.body.conflicten.length, 0);
    assert.equal(opgelost.body.velden.find((v: any) => v.code === "S1.2").waarde.gemeten, nu);
  });

  test("operator kan niet corrigeren, ploegleider wel", async () => {
    const lijst = await verzoek("GET", "/registraties?status=open&stapcode=PS1", op);
    const id = lijst.body[0].id;
    const pad = `/registraties/${id}/waarden/S1.1/correctie`;
    assert.equal((await verzoek("POST", pad, op, { gemeten: 82, reden: "tikfout" })).status, 403);
    const oud = (await verzoek("GET", `/registraties/${id}`, pl)).body.velden.find((v: any) => v.code === "S1.1").waarde.id;
    const r = await verzoek("POST", pad, pl, { gemeten: 82, reden: "tikfout", vervangt: oud });
    assert.equal(r.status, 201);
    const s11 = r.body.velden.find((v: any) => v.code === "S1.1");
    assert.equal(s11.waarde.gemeten, 82);
    assert.equal(s11.waarde.gecorrigeerd, true);
    assert.equal(s11.waarde.markering, "ok");
    // Een tweede ploegleider die nog de oude waarde zag, overschrijft de correctie niet (#85).
    const laat = await verzoek("POST", pad, pl, { gemeten: 83, reden: "tikfout", vervangt: oud });
    assert.equal(laat.status, 409);
    assert.match(laat.body.fout, /intussen/);
    await verzoek("POST", `/registraties/${id}/grondstoffen`, op, { grondstoffen: [{ code: "GS-A", partij: "LEV-GS-A-TEST" }] });
    assert.equal((await verzoek("POST", `/registraties/${id}/afronden`, op)).status, 200);
    // #180 (D174, 0286): dezelfde afronding nog eens (antwoord kwam niet aan): lukt, en verandert niets.
    const voor = (await beheerDb.query("SELECT status,afgerond_op,afgerond_door,afgerond_pc_id FROM fabriek.stapregistratie WHERE id=$1", [id])).rows[0];
    const nogEens = await verzoek("POST", `/registraties/${id}/afronden`, op, undefined, { "x-batchgui-moment": new Date().toISOString(), "x-batchgui-verzonden": new Date().toISOString() });
    assert.equal(nogEens.status, 200, JSON.stringify(nogEens.body));
    assert.deepEqual((await beheerDb.query("SELECT status,afgerond_op,afgerond_door,afgerond_pc_id FROM fabriek.stapregistratie WHERE id=$1", [id])).rows[0], voor);
    // Een ander kan een afgeronde stap niet nog eens afronden.
    const ander = await verzoek("POST", `/registraties/${id}/afronden`, pl);
    assert.equal(ander.status, 422, JSON.stringify(ander.body));
    assert.match(ander.body.fout, /al afgerond of afgebroken/);
    // G-170-B2 T-V05: alleen zelfde operator én zelfde pc. Zelfde operator op een andere pc, of een andere operator op
    // dezelfde pc: geweigerd.
    const completedPc = (await beheerDb.query("SELECT p.naam FROM fabriek.stapregistratie r JOIN fabriek.pc p ON p.id=r.afgerond_pc_id WHERE r.id=$1", [id])).rows[0].naam;
    assert.equal(completedPc, "PC-01");
    const opElders = await verzoek("POST", `/registraties/${id}/afronden`, await login("operator.c", "PC-02"));
    assert.equal(opElders.status, 422, JSON.stringify(opElders.body));
    assert.match(opElders.body.fout, /al afgerond of afgebroken/);
    const opB = await verzoek("POST", `/registraties/${id}/afronden`, await login("operator.b", "PC-01"));
    assert.equal(opB.status, 422, JSON.stringify(opB.body));
    assert.match(opB.body.fout, /al afgerond of afgebroken/);
  });

  test("vier batches doorlopen PS1-PS15 en worden een lot", async () => {
    await doorloop(op, "B-2026-0100", "batch", 2, 15);
    for (const nr of ["B-2026-0101", "B-2026-0102", "B-2026-0103", "B-2026-0104"]) {
      await bestaandeBatch(nr);
      await doorloop(op, nr, "batch", 1, 15);
    }
    const gereed = await verzoek("GET", "/batches?gereedVoorLot=true", op);
    assert.equal(gereed.body.length, 5);

    // Ploegleider zet B-2026-0104 in beoordeling en keurt af.
    const b1 = await verzoek("POST", "/batches/B-2026-0104/besluiten", pl, { besluit: "in_beoordeling", reden: "kleur wijkt af" });
    assert.equal(b1.status, 201);
    assert.equal(b1.body.status, "in_beoordeling");
    await assert.rejects(legacyLot("L-2026-0001", ["B-2026-0100", "B-2026-0101", "B-2026-0102", "B-2026-0104"]), /B-2026-0104 heeft status in_beoordeling/);
    assert.equal((await verzoek("POST", "/batches/B-2026-0104/besluiten", op, { besluit: "afgekeurd", reden: "x" })).status, 403);
    const plNok = await verzoek("POST", "/batches/B-2026-0104/besluiten", pl, { besluit: "afgekeurd", reden: "x" });
    assert.equal(plNok.status, 403);
    const kw = await login("kwaliteit1");
    const b2 = await verzoek("POST", "/batches/B-2026-0104/besluiten", kw, { besluit: "afgekeurd", reden: "NOK: afvoeren", wachtwoord: "demo" });
    assert.equal(b2.status, 201);
    assert.equal(b2.body.status, "afgekeurd");
    const detail = await verzoek("GET", "/batches/B-2026-0104", op);
    assert.equal(detail.body.besluiten.length, 2);
    assert.equal(detail.body.registraties.length, 15);

    // D191 (0298): een ouder invoerscherm stelt geen lot van 4 losse batches meer samen; het krijgt uitleg.
    const members = ["B-2026-0100", "B-2026-0101", "B-2026-0102", "B-2026-0103"], lotId = randomUUID();
    const body = { id: lotId, registratieId: randomUUID(), lotnummer: "L-2026-0001", batchnummers: members };
    const refused = await verzoek("POST", "/lots", op, body);
    assert.equal(refused.status, 409, JSON.stringify(refused.body));
    assert.match(refused.body.fout, /de planner of de ploegleider deelt batches in een lot in/);
    assert.equal((await beheerDb.query("SELECT 1 FROM fabriek.lot WHERE lotnummer = 'L-2026-0001'")).rows.length, 0);
    await legacyLot("L-2026-0001", members, null, { lot: lotId, registration: body.registratieId }, "operator.c");
    // Was het lot al vastgelegd toen de verbinding wegviel, dan krijgt dezelfde operator zijn lot gewoon terug (D18).
    const replay = await verzoek("POST", "/lots", op, body);
    assert.equal(replay.status, 200, JSON.stringify(replay.body));
    assert.deepEqual(replay.body.lot.batches, members);
    assert.deepEqual([replay.body.registratie.stapcode, replay.body.registratie.status], ["PS16", "open"]);
  });

  test("lot met minder dan 4 batches wordt al door de API geweigerd", async () => {
    const r = await verzoek("POST", "/lots", op, { lotnummer: "L-2026-0002", batchnummers: ["B-2026-0100"] });
    assert.equal(r.status, 400);
  });

  test("lotstappen, herbewerking en lotpaspoort", async () => {
    const lot = await verzoek("GET", "/lots/L-2026-0001", op);
    const ps16 = lot.body.registraties.find((r: any) => r.stapcode === "PS16");
    const ps16detail = await verzoek("GET", `/registraties/${ps16.id}`, op);
    await verzoek("POST", `/registraties/${ps16.id}/waarden`, op, { waarden: waardenVoor(ps16detail.body) });
    assert.equal((await verzoek("POST", `/registraties/${ps16.id}/afronden`, op)).status, 200);
    await doorloop(op, "L-2026-0001", "lot", 17, 17);

    // PS18 met te hoog vochtgehalte.
    const r18 = await verzoek("POST", "/registraties", op, { stapcode: "PS18", lotnummer: "L-2026-0001" });
    await verzoek("POST", `/registraties/${r18.body.id}/waarden`, op, { waarden: waardenVoor(r18.body, { "S18.3": [null, 5.1] }) });
    await verzoek("POST", `/registraties/${r18.body.id}/afronden`, op);

    // Herbewerking naar PS17; daarna PS17 en PS18 opnieuw.
    const zonder = await verzoek("POST", "/lots/L-2026-0001/herbewerking", op, { stapcode: "PS17", reden: "te nat na verpakken" });
    assert.equal(zonder.status, 422, JSON.stringify(zonder.body));
    assert.match(zonder.body.fout, /Vooraf geregistreerde herbewerkingsopdracht vereist/);
    const opdracht = await verzoek("POST", "/herbewerkingen", await login("kwaliteit1"), { nummer: "L-2026-0001", stapcode: "PS17", reden: "te nat na verpakken", wachtwoord: "demo" });
    assert.equal(opdracht.status, 201, JSON.stringify(opdracht.body));
    const herb = await verzoek("POST", "/lots/L-2026-0001/herbewerking", op, { stapcode: "PS17", reden: "te nat na verpakken" });
    assert.equal(herb.status, 201, JSON.stringify(herb.body));
    assert.equal(herb.body.poging, 2);
    const vroeg = await verzoek("POST", "/registraties", op, { stapcode: "PS18", lotnummer: "L-2026-0001" });
    assert.equal(vroeg.status, 422);
    await verzoek("POST", `/registraties/${herb.body.id}/waarden`, op, { waarden: waardenVoor(herb.body) });
    await verzoek("POST", `/registraties/${herb.body.id}/afronden`, op);
    await doorloop(op, "L-2026-0001", "lot", 18, 18);

    const pas = await verzoek("GET", "/lots/L-2026-0001/paspoort", op);
    assert.equal(pas.status, 200);
    assert.equal(pas.body.aantal_afwijkingen, 1); // S18.3 poging 1; S1.1 was gecorrigeerd
    assert.equal(pas.body.regels[0].veld, "S18.3");
    assert.equal(pas.body.regels[0].registration_id, r18.body.id);
    const alleen = await verzoek("GET", "/lots/L-2026-0001/paspoort?alleenAfwijkingen=true", op);
    assert.equal(alleen.body.regels.length, 1);

    // Eén meting met alles eromheen (#56).
    const measurementPath = "/lots/L-2026-0001/meting?nummer=L-2026-0001&stap=PS18&poging=1&veld=S18.3";
    const m18 = await verzoek("GET", measurementPath, op);
    assert.deepEqual(await verzoek("GET", measurementPath + "&registration_id=" + r18.body.id, op), m18);
    assert.equal((await verzoek("GET", measurementPath + "&registration_id=" + ps16.id, op)).status, 404);
    assert.equal(m18.status, 200, JSON.stringify(m18.body));
    assert.equal(m18.body.versies.length, 1);
    assert.equal(m18.body.versies[0].markering, "buiten_grens");
    assert.deepEqual(m18.body.herbewerkingen.map((h: any) => [h.stap, h.reden]), [["PS17", "te nat na verpakken"]]);
    const s11 = pas.body.regels.find((r: any) => r.veld === "S1.1" && r.gecorrigeerd);
    const m11 = await verzoek("GET", `/lots/L-2026-0001/meting?nummer=${s11.batch_of_lot}&stap=PS1&poging=1&veld=S1.1`, op);
    assert.equal(m11.body.versies.length, 2);
    assert.ok(m11.body.versies[1].correctie_reden);
    assert.equal(m11.body.versies.filter((v:any)=>v.is_original).length,1);
    assert.equal(m11.body.versies.filter((v:any)=>v.is_effective).length,1);
    assert.equal(m11.body.versies.find((v:any)=>v.is_effective).gemeten,82);
    // H6-097: original recording and correction are separate, exact registration/field evidence.
    const {rows:[origin]}=await beheerDb.query(`SELECT o.naam AS actor,w.ingevoerd_op AS moment FROM fabriek.waarde w
      JOIN fabriek.veld v ON v.id=w.veld_id JOIN fabriek.operator o ON o.id=w.ingevoerd_door
      WHERE w.stapregistratie_id=$1 AND v.code='S1.1' AND w.vervangt_waarde_id IS NULL`,[s11.registration_id]);
    const {rows:[effective]}=await beheerDb.query(`SELECT g.gebruikersnaam AS actor,w.ingevoerd_op AS moment FROM fabriek.waarde_actueel w
      JOIN fabriek.veld v ON v.id=w.veld_id JOIN fabriek.gebruiker g ON g.id=w.gecorrigeerd_door
      WHERE w.stapregistratie_id=$1 AND v.code='S1.1'`,[s11.registration_id]);
    const bp97=await verzoek("GET",`/batches/${s11.batch_of_lot}/paspoort`,op);
    assert.equal(bp97.status,200);
    const b11=bp97.body.regels.find((r:any)=>r.registration_id===s11.registration_id&&r.veld==="S1.1");
    for(const entry of [s11,m11.body,b11]){
      assert.equal(entry.original_recorded_by,origin.actor);
      assert.equal(new Date(entry.original_recorded_at).toISOString(),origin.moment.toISOString());
      assert.equal(entry.effective_recorded_by,effective.actor);
      assert.equal(new Date(entry.effective_recorded_at).toISOString(),effective.moment.toISOString());
    }
    assert.ok(Array.isArray(m11.body.besluiten));
    assert.equal((await verzoek("GET", `/lots/L-2026-0001/meting?nummer=B-2026-9999&stap=PS1&poging=1&veld=S1.1`, op)).status, 404);

    const herbLijst = await verzoek("GET", "/analyse/herbewerkingen", op);
    assert.equal(herbLijst.body.length, 1);
    assert.equal(herbLijst.body[0].reden, "te nat na verpakken");
    const afw = await verzoek("GET", "/analyse/afwijkingen", op);
    assert.ok(afw.body.some((a: any) => a.veld === "S18.3" && a.lotnummer === "L-2026-0001"));
    const a18=afw.body.find((a:any)=>a.veld==="S18.3"&&a.lotnummer==="L-2026-0001"&&a.poging===1);
    assert.equal(a18.original_recorded_by,m18.body.versies[0].door);
    assert.equal(a18.original_recorded_at,m18.body.versies[0].ingevoerd_op);
    assert.equal(a18.effective_recorded_by,a18.original_recorded_by);
  });

  test("keuring: Kwaliteit meet na het afronden en geeft vrij; daarna pas de volgende stap (#64)", async () => {
    const bh = await login("mes.engineer");
    assert.equal((await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "kwaliteit" })).status, 200);
    const cfg = await verzoek("GET", "/config/stappen", op);
    assert.equal(cfg.body.find((s: any) => s.code === "PS2").velden.find((v: any) => v.code === "S2.2").gemeten_door, "kwaliteit");
    await bestaandeBatch("B-2026-0120");
    await doorloop(op, "B-2026-0120", "batch", 1, 1);
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: "B-2026-0120" });
    assert.equal(start.body.velden.find((v: any) => v.code === "S2.2").gemeten_door, "kwaliteit");
    const fout = await verzoek("POST", `/registraties/${start.body.id}/waarden`, op, { waarden: [{ veldcode: "S2.2", gemeten: 410 }] });
    assert.equal(fout.status, 403);
    assert.equal((await verzoek("POST", `/registraties/${start.body.id}/waarden`, op, { waarden: [{ veldcode: "S2.1", setting: 80, gemeten: 81 }] })).status, 200);
    const af = await verzoek("POST", `/registraties/${start.body.id}/afronden`, op);
    assert.equal(af.status, 200, JSON.stringify(af.body));
    assert.equal(af.body.keuring.status, "open");
    const lijst = await verzoek("GET", "/keuringen?stap=PS2", op);
    const k = lijst.body.find((x: any) => x.nummer === "B-2026-0120");
    assert.equal(k.te_meten, 1);
    assert.ok(!(await verzoek("GET", "/werkvoorraad/PS3", op)).body.wachtend.some((w: any) => w.nummer === "B-2026-0120"));
    const kw = await login("kwaliteit1", "PC-01");
    const vroeg = await verzoek("POST", `/keuringen/${k.id}/besluit`, kw, { besluit: "vrijgegeven", wachtwoord: "demo" });
    assert.equal(vroeg.status, 422);
    assert.match(vroeg.body.fout, /Nog niet gemeten: S2.2/);
    assert.equal((await verzoek("POST", `/keuringen/${k.id}/besluit`, op, { besluit: "vrijgegeven", wachtwoord: "demo" })).status, 403);
    const meet = await verzoek("POST", `/registraties/${start.body.id}/waarden`, kw, { waarden: [{ veldcode: "S2.2", gemeten: 412 }] });
    assert.equal(meet.status, 200, JSON.stringify(meet.body));
    const vrij = await verzoek("POST", `/keuringen/${k.id}/besluit`, kw, { besluit: "vrijgegeven", wachtwoord: "demo" });
    assert.equal(vrij.status, 200, JSON.stringify(vrij.body));
    assert.equal(vrij.body.keuring.status, "vrijgegeven");
    assert.equal(vrij.body.keuring.besloten_door, "kwaliteit1");
    // H6-097: quality recording after production completion must not inherit the starter or completion time.
    const passport=await verzoek("GET","/batches/B-2026-0120/paspoort",kw);
    assert.equal(passport.status,200);
    const measured=passport.body.regels.find((r:any)=>r.registration_id===start.body.id&&r.veld==="S2.2");
    const {rows:[source]}=await beheerDb.query(`SELECT o.naam AS actor,w.ingevoerd_op AS moment FROM fabriek.waarde w
      JOIN fabriek.veld v ON v.id=w.veld_id JOIN fabriek.operator o ON o.id=w.ingevoerd_door
      WHERE w.stapregistratie_id=$1 AND v.code='S2.2' AND w.vervangt_waarde_id IS NULL`,[start.body.id]);
    assert.equal(measured.original_recorded_by,source.actor);
    assert.notEqual(measured.original_recorded_by,measured.operator);
    assert.equal(new Date(measured.original_recorded_at).toISOString(),source.moment.toISOString());
    assert.equal(measured.effective_recorded_by,source.actor);
    assert.equal(measured.gecorrigeerd,false);
    assert.equal((await verzoek("POST", `/keuringen/${k.id}/besluit`, kw, { besluit: "vrijgegeven", wachtwoord: "demo" })).status, 409);
    assert.ok((await verzoek("GET", "/werkvoorraad/PS3", op)).body.wachtend.some((w: any) => w.nummer === "B-2026-0120"));
    await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "productie" });
  });

  test("D192 en D193: tikfout van Kwaliteit met twee personen, en een toelichting bij een afwijking", async () => {
    const bh = await login("mes.engineer"), kw = await login("mes.quality", "PC-01"), ander = await login("mes.quality.approver", "PC-01");
    assert.equal((await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "kwaliteit" })).status, 200);
    await bestaandeBatch("B-2026-0192");
    await doorloop(op, "B-2026-0192", "batch", 1, 1);
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: "B-2026-0192" });
    const reg = `/registraties/${start.body.id}`, veld = (r: any, code = "S2.2") => r.body.velden.find((v: any) => v.code === code);
    const afw = await verzoek("POST", `${reg}/waarden`, op, { waarden: [{ veldcode: "S2.1", setting: 80, gemeten: 99 }] });
    assert.notEqual(veld(afw, "S2.1").waarde.markering, "ok");
    const uitleg = { id: randomUUID(), waarde_id: veld(afw, "S2.1").waarde.id, tekst: "Fictief: koeling viel uit" };
    assert.equal((await verzoek("POST", `${reg}/waarden/S2.1/toelichting`, kw, uitleg)).status, 403, "Kwaliteit licht een meting van Productie niet toe");
    const toegelicht = await verzoek("POST", `${reg}/waarden/S2.1/toelichting`, op, uitleg);
    assert.equal(toegelicht.status, 200, JSON.stringify(toegelicht.body));
    assert.equal((await verzoek("POST", `${reg}/waarden/S2.1/toelichting`, op, uitleg)).status, 200, "opnieuw versturen");
    assert.deepEqual(veld(toegelicht, "S2.1").notes.map((n: any) => [n.note, n.current]), [["Fictief: koeling viel uit", true]]);
    assert.equal(veld(toegelicht, "S2.1").waarde.gemeten, 99);
    assert.equal((await verzoek("POST", `${reg}/afronden`, op)).status, 200);
    const meet = await verzoek("POST", `${reg}/waarden`, kw, { waarden: [{ veldcode: "S2.2", gemeten: 412 }] });
    const melding = { id: randomUUID(), waarde_id: veld(meet).waarde.id, gemeten: 421, reden: "Fictief: cijfers verwisseld" };
    assert.equal((await verzoek("POST", `${reg}/waarden/S2.2/tikfout`, op, melding)).status, 403);
    assert.equal((await verzoek("POST", `${reg}/waarden/S2.1/tikfout`, kw, melding)).status, 404, "waarde hoort bij een ander veld");
    const gemeld = await verzoek("POST", `${reg}/waarden/S2.2/tikfout`, kw, melding);
    assert.equal(gemeld.status, 200, JSON.stringify(gemeld.body));
    assert.equal(veld(gemeld).waarde.gemeten, 412); assert.equal(veld(gemeld).correction.measured, 421); assert.equal(veld(gemeld).correction.requested_by, "mes.quality");
    const k = (await verzoek("GET", "/keuringen?stap=PS2", op)).body.find((x: any) => x.nummer === "B-2026-0192");
    const vroeg = await verzoek("POST", `/keuringen/${k.id}/besluit`, ander, { besluit: "vrijgegeven", wachtwoord: "demo" });
    assert.equal(vroeg.status, 409, JSON.stringify(vroeg.body)); assert.match(vroeg.body.fout, /tikfout open/);
    const besluit = `${reg}/tikfouten/${melding.id}/besluit`;
    assert.equal((await verzoek("POST", besluit, kw, { besluit: "goedkeuren", wachtwoord: "demo" })).status, 403, "melder heeft geen beslisrecht");
    assert.equal((await verzoek("POST", `/registraties/${afw.body.id.replace(/^.{8}/, "00000000")}/tikfouten/${melding.id}/besluit`, ander, { besluit: "goedkeuren", wachtwoord: "demo" })).status, 404);
    assert.match((await verzoek("POST", besluit, ander, { besluit: "goedkeuren", wachtwoord: "fout" })).body.fout, /controleer je wachtwoord/);
    const goed = await verzoek("POST", besluit, ander, { besluit: "goedkeuren", wachtwoord: "demo" });
    assert.equal(goed.status, 200, JSON.stringify(goed.body)); assert.equal(veld(goed).waarde.gemeten, 421); assert.equal(veld(goed).waarde.gecorrigeerd, true); assert.equal(veld(goed).correction, undefined);
    assert.equal((await verzoek("POST", `/keuringen/${k.id}/besluit`, ander, { besluit: "vrijgegeven", wachtwoord: "demo" })).status, 200);
    const laat = await verzoek("POST", `${reg}/waarden/S2.2/tikfout`, kw, { ...melding, id: randomUUID(), waarde_id: veld(goed).waarde.id, gemeten: 430 });
    assert.equal(laat.status, 409); assert.match(laat.body.fout, /al beslist/);
    const rij = (await verzoek("GET", "/analyse/afwijkingen?stapcode=PS2", kw)).body.find((x: any) => x.registration_id === start.body.id && x.veld === "S2.1");
    assert.equal(rij.notes[0].note, "Fictief: koeling viel uit"); assert.equal(rij.inspection.status, "vrijgegeven"); assert.equal(rij.inspection.decided_by, "mes.quality.approver"); assert.equal(rij.correction_open, false);
    const pas = (await verzoek("GET", "/batches/B-2026-0192/paspoort", kw)).body.regels.find((x: any) => x.registration_id === start.body.id && x.veld === "S2.2");
    assert.equal(pas.original_recorded_by === pas.effective_recorded_by, false); assert.equal(pas.gecorrigeerd, true);
    await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "productie" });
  });

  test("#191: een dubbele invoer houdt de vrijgave tegen, en je kiest je eigen tweede waarde niet", async () => {
    const bh = await login("mes.engineer"), ander = await login("mes.quality.approver", "PC-01");
    await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "kwaliteit" });
    await bestaandeBatch("B-2026-0191"); await doorloop(op, "B-2026-0191", "batch", 1, 1);
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: "B-2026-0191" }), reg = `/registraties/${start.body.id}`;
    await verzoek("POST", `${reg}/waarden`, op, { waarden: [{ veldcode: "S2.1", setting: 80, gemeten: 81 }] }); await verzoek("POST", `${reg}/afronden`, op);
    await verzoek("POST", `${reg}/waarden`, ander, { waarden: [{ veldcode: "S2.2", gemeten: 412 }] });
    const dubbel = await verzoek("POST", `${reg}/waarden`, ander, { waarden: [{ veldcode: "S2.2", gemeten: 299 }] });
    const c = dubbel.body.conflicten[0], k = (await verzoek("GET", "/keuringen?stap=PS2", op)).body.find((x: any) => x.nummer === "B-2026-0191");
    const vrij = await verzoek("POST", `/keuringen/${k.id}/besluit`, ander, { besluit: "vrijgegeven", wachtwoord: "demo" });
    assert.equal(vrij.status, 409); assert.match(vrij.body.fout, /dubbele invoer open/);
    assert.equal((await verzoek("POST", `/conflicten/${c.id}/oplossen`, ander, { keuze: "nieuw", reden: "fictief" })).status, 403);
    assert.equal((await verzoek("POST", `/conflicten/${c.id}/oplossen`, ander, { keuze: "bestaand", reden: "fictief" })).status, 200);
    assert.equal((await verzoek("POST", `/keuringen/${k.id}/besluit`, ander, { besluit: "vrijgegeven", wachtwoord: "demo" })).status, 200);
    await verzoek("PATCH", "/beheer/velden/S2.2", bh, { gemeten_door: "productie" });
  });

  test("#183 en #185: herbewerking bij het lot, en de status van de batch bij een open stap", async () => {
    await bestaandeBatch("B-2026-0185");
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS1", batchnummer: "B-2026-0185" });
    assert.equal(start.status, 201, JSON.stringify(start.body)); assert.equal(start.body.subject_status, "in_productie");
    const { rows: [who] } = await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.supervisor'");
    await beheerDb.query("INSERT INTO fabriek.batch_besluit(batch_id,besluit,reden,besloten_door) SELECT id,'in_beoordeling','fictief',$1 FROM fabriek.batch WHERE batchnummer='B-2026-0185'", [who.id]);
    assert.equal((await verzoek("GET", `/registraties/${start.body.id}`, op)).body.subject_status, "in_beoordeling");
    assert.equal((await verzoek("GET", "/werkvoorraad/PS1", op)).body.open.find((r: any) => r.id === start.body.id).subject_status, "in_beoordeling");

    const { rows: [lot] } = await beheerDb.query("INSERT INTO fabriek.lot(lotnummer,status) VALUES ('L-2026-0183','gereed') RETURNING id");
    await beheerDb.query("UPDATE fabriek.lot SET status='gereed' WHERE id=$1", [lot.id]);
    await beheerDb.query("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden) SELECT $1,id,'fictieve controle' FROM fabriek.processtap WHERE code='PS17'", [lot.id]);
    const open = await verzoek("GET", "/lots/L-2026-0183", op);
    assert.equal(open.status, 200, JSON.stringify(open.body)); assert.equal(open.body.status, "gereed");
    assert.equal(open.body.rework.processtap_code, "PS17"); assert.equal(open.body.rework.status, "open");
  });

  test("herbewerking met opdracht: Kwaliteit of productiemanager maakt hem, de operator start hem in de stap (#61)", async () => {
    await bestaandeBatch("B-2026-0110");
    await doorloop(op, "B-2026-0110", "batch", 1, 3);
    const pm = await login("productiemanager1");
    const stappen = await verzoek("GET", "/herbewerkingen/stappen?nummer=B-2026-0110", pm);
    assert.deepEqual(stappen.body.map((x: any) => x.code), ["PS1", "PS2", "PS3"]);
    assert.equal((await verzoek("GET", "/herbewerkingen/stappen?nummer=B-2026-9999", pm)).status, 404);
    assert.equal((await verzoek("POST", "/herbewerkingen", pl, { nummer: "B-2026-0110", stapcode: "PS2", reden: "x", wachtwoord: "demo" })).status, 403);
    const fout = await verzoek("POST", "/herbewerkingen", pm, { nummer: "B-2026-0110", stapcode: "PS5", reden: "x", wachtwoord: "demo" });
    assert.equal(fout.status, 422);
    assert.match(fout.body.fout, /nog niet doorlopen/);
    const h = await verzoek("POST", "/herbewerkingen", pm, { nummer: "B-2026-0110", stapcode: "PS2", reden: "menger te kort", wachtwoord: "demo" });
    assert.equal(h.status, 201, JSON.stringify(h.body));
    assert.equal(h.body.stand, "te_plannen");
    assert.equal(h.body.door, "productiemanager1");
    const wv = await verzoek("GET", "/werkvoorraad/PS2", op);
    assert.equal(wv.body.wachtend.find((w: any) => w.nummer === "B-2026-0110")?.herbewerking, "menger te kort");
    assert.ok(!(await verzoek("GET", "/werkvoorraad/PS4", op)).body.wachtend.some((w: any) => w.nummer === "B-2026-0110"));
    // De operator start gewoon PS2 (zoals ook een ouder invoerscherm doet).
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: "B-2026-0110" });
    assert.equal(start.status, 201, JSON.stringify(start.body));
    assert.equal(start.body.herbewerking_start, true);
    assert.equal(start.body.poging, 2);
    const lijst = await verzoek("GET", "/herbewerkingen?nummer=B-2026-0110", op);
    assert.deepEqual(lijst.body.map((x: any) => x.stand), ["bezig"]);
    const intrek = await verzoek("POST", `/herbewerkingen/${h.body.id}/intrekken`, pm, { reden: "x", wachtwoord: "demo" });
    assert.equal(intrek.status, 422);
    assert.ok((await verzoek("GET", "/herbewerkingen", op)).body.some((x: any) => x.nummer === "B-2026-0110"));
  });
});

describe("beheer", () => {
  test("alleen bevoegde Process Engineer; nieuw veld krijgt de volgende code", async () => {
    const pl = await login("ploegleider1");
    const bh = await login("mes.engineer");
    const nieuw = { stapcode: "PS3", naam: "pH", soort: "overig", grens_min: 6, grens_max: 8 };
    assert.equal((await verzoek("POST", "/beheer/velden", pl, nieuw)).status, 403);
    assert.equal((await verzoek("POST", "/beheer/velden", await login("beheerder1"), nieuw)).status, 403);
    const r = await verzoek("POST", "/beheer/velden", bh, nieuw);
    assert.equal(r.status, 201, JSON.stringify(r.body));
    assert.equal(r.body.code, "S3.4");
  });

  test("veld inactief zetten en daarna nieuw veld: code wordt niet hergebruikt", async () => {
    const bh = await login("mes.engineer");
    assert.equal((await verzoek("PATCH", "/beheer/velden/S3.4", bh, { actief: false })).status, 200);
    const r = await verzoek("POST", "/beheer/velden", bh, { stapcode: "PS3", naam: "Geleidbaarheid", soort: "overig" });
    assert.equal(r.body.code, "S3.5");
    const log = await verzoek("GET", "/beheer/logboek?limiet=5", await login("beheerder1"));
    assert.equal(log.body[0].gewijzigd_door, "mes.engineer");
  });

  test("onbekende eigenschap wijzigen wordt geweigerd", async () => {
    const bh = await login("mes.engineer");
    assert.equal((await verzoek("PATCH", "/beheer/velden/S1.1", bh, { code: "S1.9" })).status, 400);
  });
});

describe("werkvoorraad en apparaat-id's", () => {
  test("eerder aangemaakte batch opnieuw versturen blijft één batch; nieuwe aanmaak gesloten (D124/C4)", async () => {
    const op = await login("operator.c", "PC-03");
    const id = randomUUID();
    await bestaandeBatch("B-2026-0200", id, "operator.c");
    assert.equal((await verzoek("POST", "/batches", op, { id, batchnummer: "B-2026-0200" })).status, 200);
    assert.equal((await verzoek("POST", "/batches", op, { id, batchnummer: "B-2026-0201" })).status, 409);
    assert.equal((await verzoek("POST", "/batches", op, { id: randomUUID(), batchnummer: "B-2026-0202" })).status, 409);
  });
  test("NOK breekt een open stap af", async () => {
    const op = await login("operator.c", "PC-03");
    const pl = await login("ploegleider1");
    const kw = await login("kwaliteit1");
    await bestaandeBatch("B-2026-0300");
    const reg = await verzoek("POST", "/registraties", op, { stapcode: "PS1", batchnummer: "B-2026-0300" });
    await verzoek("POST", "/batches/B-2026-0300/besluiten", pl, { besluit: "in_beoordeling", reden: "twijfel" });
    await verzoek("POST", "/batches/B-2026-0300/besluiten", kw, { besluit: "afgekeurd", reden: "vervuild", wachtwoord: "demo" });
    const na = await verzoek("GET", `/registraties/${reg.body.id}`, op);
    assert.equal(na.status, 200);
    assert.equal(na.body.status, "afgebroken");
    assert.equal(na.body.reden, "Batch afgekeurd: vervuild");
    const afronden = await verzoek("POST", `/registraties/${reg.body.id}/afronden`, op);
    assert.equal(afronden.status, 422);
  });
  test("nieuwe batch staat klaar voor PS1; overzicht heeft alle 21 stappen", async () => {
    const t = await login("analist1");
    const ps1 = await verzoek("GET", "/werkvoorraad/PS1", t);
    assert.ok(ps1.body.wachtend.some((w: any) => w.nummer === "B-2026-0200"));
    const overzicht = await verzoek("GET", "/werkvoorraad", t);
    assert.equal(overzicht.body.length, 21);  // 18 processtappen en 3 keuringsstappen (#80)
    assert.equal(overzicht.body.find((s: any) => s.stapcode === "PS1").wachtend, 1);
  });
});

describe("analyses voor Kwaliteit", () => {
  test("samenvatting, afwijkingen, trend, afkeur, herbewerkingen en lots", async () => {
    const t = await login("kwaliteit1");
    const sam = await verzoek("GET", "/analyse/samenvatting", t);
    assert.equal(sam.status, 200, JSON.stringify(sam.body));
    assert.ok(sam.body.waarden > 0 && sam.body.lots >= 1 && sam.body.per_week.length >= 1);
    const afw = await verzoek("GET", "/analyse/afwijkingen?veld=S18.3", t);
    // D207 (#158): keuze Proces, Product of Alles; samen precies alles.
    const [every, process207, product207] = await Promise.all(["", "&purpose=process", "&purpose=product"].map(async (x) => (await verzoek("GET", `/analyse/afwijkingen?limiet=2000${x}`, t)).body));
    assert.ok(every.length > 0 && process207.every((x: any) => x.purpose === "process") && product207.every((x: any) => x.purpose === "product"));
    assert.equal(process207.length + product207.length, every.length);
    assert.ok(afw.body.length >= 1 && afw.body.every((a: any) => a.veld === "S18.3"));
    const trend = await verzoek("GET", "/analyse/trend?veld=S1.1", t);
    assert.equal(trend.body.veld.tolerantie, 5);
    assert.ok(trend.body.punten.length >= 5);
    assert.equal((await verzoek("GET", "/analyse/trend?veld=S99.9", t)).status, 404);
    const afk = await verzoek("GET", "/analyse/afkeur", t);
    assert.ok(afk.body.some((a: any) => a.batchnummer === "B-2026-0104" && a.in_beoordeling_reden === "kleur wijkt af"));
    const lots = await verzoek("GET", "/lots?zoek=0100", t);
    assert.equal(lots.body[0].lotnummer, "L-2026-0001");
    assert.equal(lots.body[0].herbewerkingen, 1);
    // #93: lots per product; een ander product geeft niets.
    assert.deepEqual((await verzoek("GET", "/lots?zoek=0100&product=BESTAATNIET", t)).body, []);
    if (lots.body[0].product) assert.equal((await verzoek("GET", `/lots?zoek=0100&product=${lots.body[0].product}`, t)).body[0].lotnummer, "L-2026-0001");
    const tb = await verzoek("GET", "/analyse/te-beoordelen", t);
    assert.equal(tb.status, 200);
    const bp = await verzoek("GET", "/batches/B-2026-0100/paspoort", t);
    assert.equal(bp.status, 200);
    assert.equal(bp.body.regels[0].markering, "ok"); // S1.1 werd gecorrigeerd naar binnen tolerantie
    assert.ok(bp.body.regels.length >= 30);
  });
});

describe("analyses voor Productie", () => {
  test("werkvoorraad, doorlooptijden, productie per week en correcties", async () => {
    const t = await login("ploegleider1");
    const wv = await verzoek("GET", "/werkvoorraad", t);
    assert.equal(wv.status, 200, JSON.stringify(wv.body));
    assert.equal(wv.body[0].stapnaam, "Processtap 1");
    const dl = await verzoek("GET", "/analyse/doorlooptijden", t);
    assert.equal(dl.status, 200, JSON.stringify(dl.body));
    const ps2 = dl.body.stappen.find((s: any) => s.stap === "PS2");
    assert.ok(ps2.aantal >= 4 && ps2.bewerking_mediaan >= 0 && ps2.wachten_mediaan >= 0);
    assert.ok(dl.body.per_week.length >= 1 && dl.body.per_week.some((w: any) => w.lots >= 1));
    // #99: wachten op het lot en de totale doorlooptijd per lot; het totaal is minstens zo lang als het lotdeel.
    const metLot = dl.body.per_week.find((w: any) => w.lots >= 1);
    assert.ok(metLot.totaal_uren_mediaan !== null && metLot.wacht_op_lot_uren_mediaan !== null, JSON.stringify(metLot));
    assert.ok(metLot.totaal_uren_mediaan >= metLot.lot_uren_mediaan, JSON.stringify(metLot));
    // D208 (punt 145): dezelfde medianen in hele minuten, op een tiende uur na gelijk aan de oude velden.
    for (const [minutes, hours] of [["lot_minutes", "lot_uren_mediaan"], ["waiting_minutes", "wacht_op_lot_uren_mediaan"], ["total_minutes", "totaal_uren_mediaan"]])
      assert.ok(Number.isInteger(metLot[minutes]) && Math.abs(metLot[minutes] - metLot[hours] * 60) <= 3.5, JSON.stringify([minutes, metLot]));
    const pr = await verzoek("GET", "/analyse/productie", t);
    assert.ok(pr.body.reduce((a: number, w: any) => a + w.batches_gestart, 0) >= 5);
    // #58: per dag, week of maand geeft andere groepen, maar dezelfde totalen; elk begin is een maandag of de eerste van de maand.
    const som = (b: any[], k: string) => b.reduce((a: number, w: any) => a + w[k], 0);
    const sam = await verzoek("GET", "/analyse/samenvatting", t);
    for (const per of ["dag", "maand"]) {
      const x = await verzoek("GET", `/analyse/productie?per=${per}`, t);
      assert.equal(x.status, 200);
      for (const k of ["batches_gestart", "batches_klaar", "lots_gereed", "afgekeurd"]) assert.equal(som(x.body, k), som(pr.body, k), `${per} ${k}`);
      const sx = await verzoek("GET", `/analyse/samenvatting?per=${per}`, t);
      assert.equal(som(sx.body.per_week, "waarden"), som(sam.body.per_week, "waarden"));
    }
    assert.ok(pr.body.every((w: any) => new Date(`${w.week}T12:00:00`).getDay() === 1));
    const maand = await verzoek("GET", "/analyse/productie?per=maand", t);
    assert.ok(maand.body.every((w: any) => w.week.endsWith("-01")));
    assert.equal((await verzoek("GET", "/analyse/productie?per=jaar", t)).status, 400);
    const cor = await verzoek("GET", "/analyse/correcties", t);
    const c = cor.body.find((x: any) => x.batch_of_lot === "B-2026-0100" && x.veld === "S1.1");
    assert.ok(c, JSON.stringify(cor.body));
    assert.equal(c.oud_gemeten, 86);
    assert.equal(c.nieuw_gemeten, 82);
    assert.equal(c.oud_markering, "buiten_tolerantie");
    assert.equal(c.reden, "tikfout");
    assert.equal(c.door, "ploegleider1");
  });
});

describe("Portaal Beheer", () => {
  test("stapnaam, accounts, operators, pc's en logboek", async () => {
    const bh = await login("beheerder1");
    const engineer = await login("mes.engineer");
    const manager = await login("productiemanager1");
    assert.equal((await verzoek("PATCH", "/beheer/stappen/PS3", bh, { naam: "Mengen" })).status, 403);
    const st = await verzoek("PATCH", "/beheer/stappen/PS3", engineer, { naam: "Mengen" });
    assert.equal(st.status, 200, JSON.stringify(st.body));
    assert.equal(st.body.naam, "Mengen");
    assert.equal((await verzoek("PATCH", "/beheer/stappen/PS3", engineer, { volgorde: 1 })).status, 400);

    assert.equal((await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "kwaliteit2", rol: "kwaliteit", wachtwoord: "kort" })).status, 400);
    assert.equal((await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "kwaliteit2", rol: "kwaliteit", wachtwoord: "geheim-123" })).status, 422);
    const nieuw = await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "kwaliteit2", wachtwoord: "geheim-123" });
    assert.equal(nieuw.status, 201, JSON.stringify(nieuw.body));
    assert.equal(nieuw.body.rol, "pending");
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "kwaliteit2", wachtwoord: "geheim-123" })).status, 200);
    assert.equal((await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "kwaliteit2", wachtwoord: "geheim-123" })).status, 409);
    assert.equal((await verzoek("PATCH", "/beheer/gebruikers/kwaliteit2", bh, { actief: false })).status, 200);
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "kwaliteit2", wachtwoord: "geheim-123" })).status, 401);
    const zelf = await verzoek("PATCH", "/beheer/gebruikers/beheerder1", bh, { actief: false });
    assert.equal(zelf.status, 422);
    assert.equal((await verzoek("PATCH", "/beheer/gebruikers/analist1", bh, { wachtwoord: "nieuw-wachtwoord" })).status, 422);
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "analist1", wachtwoord: "demo" })).status, 200);

    assert.equal((await verzoek("POST", "/beheer/operators", bh, { naam: "Operator I" })).status, 403);
    const op = await verzoek("POST", "/beheer/operators", manager, { naam: "Operator I" });
    assert.equal(op.status, 201);
    assert.equal((await verzoek("PATCH", `/beheer/operators/${op.body.id}`, manager, { actief: false })).body.actief, false);

    const pc = await verzoek("POST", "/beheer/pcs", bh, { naam: "pc-21", locatie: "Hal 4" });
    assert.equal(pc.status, 201);
    assert.equal(pc.body.naam, "PC-21");
    const kop = await verzoek("PATCH", "/beheer/pcs/PC-21", bh, { stappen: ["PS1", "PS2"] });
    assert.deepEqual(kop.body.stappen, ["PS1", "PS2"]);
    assert.deepEqual((await verzoek("PATCH", "/beheer/pcs/PC-21", bh, { stappen: ["PS2"] })).body.stappen, ["PS2"]);
    assert.equal((await verzoek("PATCH", "/beheer/pcs/PC-21", bh, { stappen: ["PS99"] })).status, 422);

    const log = await verzoek("GET", "/beheer/logboek?limiet=50", bh);
    assert.ok(log.body.some((l: any) => l.tabel === "processtap" && l.nieuw.naam === "Mengen" && l.gewijzigd_door === "mes.engineer"));
    assert.ok(log.body.some((l: any) => l.tabel === "pc_stap" && l.actie === "DELETE" && l.extra.pc === "PC-21" && l.extra.stap === "PS1"));
    assert.ok(log.body.every((l: any) => !JSON.stringify(l).includes("wachtwoord_hash")));
    const pl = await login("ploegleider1");
    assert.equal((await verzoek("GET", "/beheer/gebruikers", pl)).status, 403);
  });
});

describe("Medewerkers in een ploeg (#87)", () => {
  test("personeelsindeling staat los van technisch accountbeheer (#87, D99)", async () => {
    const bh = await login("beheerder1");
    const manager = await login("productiemanager1");
    const n = await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "operator.z", rol: "operator", wachtwoord: "geheim-123", naam: "Operator Z", ploeg: "d2" });
    assert.equal(n.status, 422, JSON.stringify(n.body));
    const account = await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "operator.z", wachtwoord: "geheim-123" });
    assert.equal(account.status, 201, JSON.stringify(account.body));
    assert.equal(account.body.rol, "pending");
    assert.equal((await verzoek("PATCH", "/beheer/gebruikers/kwaliteit1", bh, { ploeg: "A1" })).status, 422);
    assert.equal((await verzoek("GET", "/beheer/operators", bh)).status, 403);
    const ops = await verzoek("GET", "/beheer/operators", manager);
    assert.equal(ops.status, 200, JSON.stringify(ops.body));
    const c = ops.body.find((o: any) => o.naam === "Operator C");
    assert.equal(c.ploeg, "C1");
    const p = await verzoek("PATCH", `/beheer/operators/${c.id}`, manager, { ploeg: "E2" });
    assert.equal(p.status, 200, JSON.stringify(p.body));
    assert.equal(p.body.ploeg, "E2");
    const z = await verzoek("POST", "/beheer/operators", manager, { naam: "Operator Z", ploeg: "d2" });
    assert.equal(z.status, 201, JSON.stringify(z.body));
    assert.deepEqual([z.body.naam, z.body.account, z.body.ploeg], ["Operator Z", null, "D2"]);
    assert.equal((await verzoek("POST", "/beheer/gebruikers/import", bh, { uitvoeren: true, regels: [] })).status, 404);
  });
});

describe("accounts met een tijdelijk wachtwoord (#76)", () => {
  test("persoonlijk account: daarna eerst een eigen wachtwoord", async () => {
    const bh = await login("beheerder1");
    const nieuw = await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "import.a", wachtwoord: "tijdelijk-a" });
    assert.equal(nieuw.status, 201, JSON.stringify(nieuw.body));

    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "import.a", wachtwoord: "tijdelijk-a" });
    assert.equal(r.status, 200);
    assert.equal(r.body.wachtwoordWijzigen, true);
    const geblokt = await verzoek("GET", "/config/stappen", r.body.token);
    assert.equal(geblokt.status, 403);
    assert.match(geblokt.body.fout, /eigen wachtwoord/);
    assert.equal((await verzoek("POST", "/auth/wachtwoord", r.body.token, { huidig: "tijdelijk-a", nieuw: "tijdelijk-a" })).status, 422);
    assert.equal((await verzoek("POST", "/auth/wachtwoord", r.body.token, { huidig: "verkeerd!", nieuw: "eigen-wachtwoord" })).status, 422);
    const w = await verzoek("POST", "/auth/wachtwoord", r.body.token, { huidig: "tijdelijk-a", nieuw: "eigen-wachtwoord" });
    assert.equal(w.status, 200);
    assert.equal(w.body.operator, null);
    assert.equal((await verzoek("GET", "/config/stappen", w.body.token)).status, 403);
    const opnieuw = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "import.a", wachtwoord: "eigen-wachtwoord" });
    assert.equal(opnieuw.body.wachtwoordWijzigen, undefined);
    // Een reset van een onbevoegd pending-account is opnieuw tijdelijk.
    assert.equal((await verzoek("PATCH", "/beheer/gebruikers/import.a", bh, { wachtwoord: "nieuw-tijdelijk" })).status, 200);
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "import.a", wachtwoord: "nieuw-tijdelijk" })).body.wachtwoordWijzigen, true);
    assert.equal((await verzoek("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "tv.test", rol: "scherm", wachtwoord: "scherm-test" })).status, 422);
  });
});

describe("Pilotfeedback uitgesteld (D99/D101)", () => {
  test("geen legacy-feedbackwrites of inzage via oude rol", async () => {
    const id = randomUUID();
    for (const token of [await login("operator.a"), await login("mes.system")]) {
      assert.equal((await verzoek("POST", "/terugmeldingen", token, { id, tekst: "Test" })).status, 403);
      assert.equal((await verzoek("GET", "/terugmeldingen", token)).status, 403);
      assert.equal((await verzoek("POST", `/terugmeldingen/${id}/afhandelen`, token, {})).status, 403);
    }
    assert.equal((await beheerDb.query("SELECT 1 FROM fabriek.terugmelding WHERE id=$1",[id])).rowCount,0);
  });
});

describe("grenzen per product (D55)", () => {
  test("Process Engineer zet eigen grenzen per product; analyses filteren op product", async () => {
    const beheer = await login("mes.engineer");
    const kw = await login("kwaliteit1");
    assert.equal((await verzoek("PUT", "/beheer/velden/S9.2/producten/PRD-A", kw, { grens_min: 300, grens_max: 500, tolerantie: null })).status, 403);
    const fout = await verzoek("PUT", "/beheer/velden/S9.2/producten/PRD-A", beheer, { grens_min: 500, grens_max: 300, tolerantie: null });
    assert.equal(fout.status, 422);
    assert.match(fout.body.fout, /ondergrens is hoger/);
    const tol = await verzoek("PUT", "/beheer/velden/S9.2/producten/PRD-A", beheer, { grens_min: 300, grens_max: 500, tolerantie: 2 });
    assert.equal(tol.status, 422);
    assert.match(tol.body.fout, /procesparameter/);
    const goed = await verzoek("PUT", "/beheer/velden/S9.2/producten/PRD-A", beheer, { grens_min: 300, grens_max: 500, tolerantie: null });
    assert.equal(goed.status, 200, JSON.stringify(goed.body));
    assert.deepEqual([goed.body.product, goed.body.grens_min, goed.body.grens_max], ["PRD-A", 300, 500]);
    assert.equal((await verzoek("PUT", "/beheer/velden/S9.2/producten/PRD-X", beheer, { grens_min: 1, grens_max: 2, tolerantie: null })).status, 404);
    const cfg = await verzoek("GET", "/config/stappen", kw);
    const s92 = cfg.body.find((s: any) => s.code === "PS9").velden.find((v: any) => v.code === "S9.2");
    assert.deepEqual(s92.per_product.map((x: any) => x.product), ["PRD-A", "PRD-C"]);
    assert.equal((await verzoek("DELETE", "/beheer/velden/S9.2/producten/PRD-A", beheer)).status, 204);
    assert.equal((await verzoek("DELETE", "/beheer/velden/S9.2/producten/PRD-A", beheer)).status, 404);

    const trend = await verzoek("GET", "/analyse/trend?veld=S9.2&product=PRD-C", kw);
    assert.equal(trend.status, 200);
    assert.deepEqual([trend.body.veld.grens_min, trend.body.veld.grens_max, trend.body.veld.grenzen_per_product], [400, 460, true]);
    assert.equal((await verzoek("GET", "/analyse/trend?veld=S9.2", kw)).body.veld.grens_max, 440);
    // #89: elk punt heeft de grenzen waaraan het getoetst is, en zijn product.
    for (const pt of trend.body.punten) assert.ok("grens_max" in pt && pt.product === "PRD-C", JSON.stringify(pt));
    const alle = await verzoek("GET", "/analyse/samenvatting", kw);
    const c = await verzoek("GET", "/analyse/samenvatting?product=PRD-C", kw);
    assert.equal(c.status, 200);
    assert.ok(c.body.waarden <= alle.body.waarden && c.body.batches <= alle.body.batches);
    const rk = await verzoek("GET", "/analyse/regelkaarten", kw);
    assert.equal(rk.body.find((r: any) => r.veld === "S9.2").grenzen_per_product, true);
    assert.equal(rk.body.find((r: any) => r.veld === "S9.2").cpk, null);
    for (const pad of ["afwijkingen", "herbewerkingen", "afkeur", "doorlooptijden", "productie", "correcties", "regelkaarten"]) {
      assert.equal((await verzoek("GET", `/analyse/${pad}?product=PRD-B`, kw)).status, 200, pad);
    }
    assert.equal((await verzoek("GET", "/analyse/regelkaart?veld=S5.1&product=PRD-B", kw)).status, 200);
  });

  test("sjabloon: tweede blad met grenzen per product is de volledige lijst (0.31.0)", async () => {
    const beheer = await login("mes.engineer");
    const s51 = { regel: 3, veld: "S5.1", product: "PRD-B", grens_min: 20, grens_max: 120, tolerantie: 3, tolerantie_soort: "absoluut" };
    const s92 = { regel: 2, veld: "S9.2", product: "prd-c", grens_min: 400, grens_max: 470, tolerantie: null, tolerantie_soort: null };
    const s183 = { regel: 4, veld: "S18.3", product: "PRD-B", grens_min: null, grens_max: 3.5, tolerantie: null, tolerantie_soort: null };
    const proef = await verzoek("POST", "/beheer/velden/import", beheer, { uitvoeren: false, regels: [], grenzen_per_product: [s92, s51] });
    assert.equal(proef.status, 200, JSON.stringify(proef.body));
    assert.equal(proef.body.uitgevoerd, false);
    const per = Object.fromEntries(proef.body.grenzen.regels.map((r: any) => [`${r.veld} ${r.product}`, r]));
    assert.equal(per["S9.2 PRD-C"].actie, "wijzigen");
    assert.deepEqual(per["S9.2 PRD-C"].wijzigingen, ["bovengrens: 460 → 470"]);
    assert.equal(per["S5.1 PRD-B"].actie, "gelijk");
    assert.equal(per["S18.3 PRD-B"].actie, "weghalen");
    assert.equal(proef.body.grenzen.weghalen, 1);
    // Proefronde: niets veranderd.
    const cfg = async () => (await verzoek("GET", "/config/stappen", beheer)).body.flatMap((x: any) => x.velden).filter((v: any) => v.per_product?.length)
      .flatMap((v: any) => v.per_product.map((p: any) => `${v.code} ${p.product} ${p.grens_max}`)).sort();
    assert.deepEqual(await cfg(), ["S18.3 PRD-B 3.5", "S5.1 PRD-B 120", "S9.2 PRD-C 460"]);
    const fout = await verzoek("POST", "/beheer/velden/import", beheer, { uitvoeren: true, regels: [],
      grenzen_per_product: [s51, s183, { ...s92, product: "PRD-X" }, { regel: 5, veld: "S9.2", product: "PRD-A", grens_min: null, grens_max: null, tolerantie: 2, tolerantie_soort: null }] });
    assert.equal(fout.body.uitgevoerd, false);
    assert.equal(fout.body.grenzen.fouten, 2);
    assert.match(fout.body.grenzen.regels.find((r: any) => r.product === "PRD-X").fout, /Onbekend product/);
    assert.match(fout.body.grenzen.regels.find((r: any) => r.product === "PRD-A").fout, /procesparameter/);
    assert.deepEqual(await cfg(), ["S18.3 PRD-B 3.5", "S5.1 PRD-B 120", "S9.2 PRD-C 460"]);
    const echt = await verzoek("POST", "/beheer/velden/import", beheer, { uitvoeren: true, regels: [], grenzen_per_product: [s51, s92, s183] });
    assert.equal(echt.body.uitgevoerd, true);
    assert.deepEqual(await cfg(), ["S18.3 PRD-B 3.5", "S5.1 PRD-B 120", "S9.2 PRD-C 470"]);
    // Zonder tweede blad (ouder sjabloon) blijven de grenzen per product staan.
    const oud = await verzoek("POST", "/beheer/velden/import", beheer, { uitvoeren: true, regels: [] });
    assert.equal(oud.body.grenzen, undefined);
    assert.deepEqual(await cfg(), ["S18.3 PRD-B 3.5", "S5.1 PRD-B 120", "S9.2 PRD-C 470"]);
    await verzoek("POST", "/beheer/velden/import", beheer, { uitvoeren: true, regels: [], grenzen_per_product: [s51, { ...s92, grens_max: 460 }, s183] });
  });
});

describe("documentatie", () => {
  test("OpenAPI-beschrijving bevat alle onderdelen", async () => {
    const r = await app.inject({ method: "GET", url: "/docs/json" });
    const spec = JSON.parse(r.body);
    assert.equal(spec.openapi.startsWith("3."), true);
    for (const pad of ["/auth/login", "/registraties/{id}/waarden", "/lots/{lotnummer}/paspoort", "/beheer/velden"]) {
      assert.ok(spec.paths[pad], `ontbreekt: ${pad}`);
    }
    // #116.3d: personal catalogue-linked recipe routes are documented with their exact methods.
    for (const [pad, methode] of [
      ["/recipes/versions/{id}/requirements/linked-equipment-requirements", "post"],
      ["/recipes/versions/{id}/requirements/linked-equipment-requirements/{recordId}", "patch"],
      ["/recipes/versions/{id}/scaling/linked-equipment-inputs", "post"],
      ["/recipes/versions/{id}/scaling/linked-equipment-inputs/{recordId}", "patch"],
    ]) assert.ok(spec.paths[pad]?.[methode], `ontbreekt: ${methode} ${pad}`);
  });
});

describe("server en onderhoud", () => {
  test("gezondheid meldt versie en database", async () => {
    const r = await verzoek("GET", "/gezondheid");
    assert.equal(r.status, 200);
    assert.equal(r.body.database, "ok");
    assert.match(r.body.versie, /^\d+\.\d+\.\d+$/);
  });
  test("serveroverzicht alleen voor beheerders", async () => {
    assert.equal((await verzoek("GET", "/beheer/server", await login("kwaliteit1"))).status, 403);
  });
  test("zonder back-up staat er een waarschuwing", async () => {
    await beheerDb.query("DELETE FROM fabriek.onderhoud_log");
    const r = await verzoek("GET", "/beheer/server", await login("beheerder1"));
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.schema.nummer, readdirSync(new URL("../../db/migraties/", import.meta.url)).filter((f) => f.endsWith(".sql")).length);
    assert.equal(r.body.laatsteBackup, null);
    assert.ok(r.body.waarschuwingen.some((w: any) => w.niveau === "fout" && /nooit een back-up/.test(w.tekst)));
    // Bevinding 109: de server meldt zijn werkelijke onderhoudsvorm en waarschuwt dat een hersteltest ontbreekt.
    assert.equal(r.body.maintenance_regime, "server");
    assert.ok(r.body.waarschuwingen.some((w: any) => /nog geen hersteltest/.test(w.tekst)));
  });
  test("laptop: onderhoudsvorm laptop, geen hersteltestwaarschuwing en geen verzonnen hersteltest (bevinding 109)", async () => {
    const previous = process.env.BATCHGUI_OMGEVING;
    process.env.BATCHGUI_OMGEVING = "laptop";
    try {
      const r = await verzoek("GET", "/beheer/server", await login("beheerder1"));
      assert.equal(r.status, 200, JSON.stringify(r.body));
      assert.equal(r.body.maintenance_regime, "laptop");
      assert.equal(r.body.laatsteHersteltest, null);
      assert.ok(!r.body.waarschuwingen.some((w: any) => /hersteltest/.test(w.tekst)), JSON.stringify(r.body.waarschuwingen));
      assert.ok(r.body.waarschuwingen.some((w: any) => w.niveau === "let_op" && /nog geen back-up/.test(w.tekst)));
    } finally {
      if (previous === undefined) delete process.env.BATCHGUI_OMGEVING; else process.env.BATCHGUI_OMGEVING = previous;
    }
  });
  test("recente back-up en hersteltest: geen waarschuwingen", async () => {
    await beheerDb.query(`INSERT INTO fabriek.onderhoud_log (soort, gestart_op, klaar_op, gelukt, bestand, grootte_bytes, melding) VALUES
      ('backup', now() - interval '3 hours', now() - interval '3 hours', true, 'oud.dump', 1000, null),
      ('backup', now() - interval '20 minutes', now() - interval '19 minutes', true, 'nieuw.dump', 2000, null),
      ('hersteltest', now() - interval '3 days', now() - interval '3 days', true, 'nieuw.dump', 2000, '10 batches')`);
    const r = await verzoek("GET", "/beheer/server", await login("beheerder1"));
    assert.equal(r.body.laatsteBackup.bestand, "nieuw.dump");
    assert.equal(r.body.laatsteHersteltest.melding, "10 batches");
    assert.deepEqual(r.body.waarschuwingen.filter((w: { tekst: string }) => !/testaccount/.test(w.tekst)), [], "alleen de melding over testaccounts (testdata)");
  });
  test("mislukte back-up geeft een fout", async () => {
    await beheerDb.query("INSERT INTO fabriek.onderhoud_log (soort, gestart_op, gelukt, melding) VALUES ('backup', now(), false, 'schijf vol')");
    const r = await verzoek("GET", "/beheer/server", await login("beheerder1"));
    assert.ok(r.body.waarschuwingen.some((w: any) => /mislukt/.test(w.tekst)));
  });
  test("de applicatie kan geen gegevens verwijderen of het logboek wijzigen", async () => {
    await assert.rejects(db.query("DELETE FROM fabriek.waarde"), /permission denied/);
    await assert.rejects(db.query("DELETE FROM fabriek.onderhoud_log"), /permission denied/);
    await assert.rejects(db.query("INSERT INTO fabriek.onderhoud_log (soort, gestart_op, gelukt) VALUES ('backup', now(), true)"), /permission denied/);
  });
});

describe("Portaal Planning", () => {
  let planner: string;
  let op: string;
  const planningDay = "2020-03-02";
  const nextPlanningDay = "2020-03-03";
  const futureDay = "2099-03-02";

  async function todayFixtureDays(): Promise<string[]> {
    const { rows } = await beheerDb.query(`SELECT (today + offset_days)::text AS day
      FROM (SELECT (statement_timestamp() AT TIME ZONE fabriek.fabriekstijdzone())::date AS today) context
      CROSS JOIN generate_series(0, 1) AS offset_days ORDER BY day`);
    return rows.map(({ day }) => day);
  }
  let gepland: string[] = [];

  before(async () => {
    planner = await login("planner1");
    op = await login("operator.c", "PC-04");
  });

  test("alleen planner en beheerder mogen plannen; iedereen mag kijken", async () => {
    assert.equal((await verzoek("POST", "/planning/batches", op, { dag: planningDay, aantal: 1 })).status, 403);
    assert.equal((await verzoek("POST", "/planning/batches", await login("kwaliteit1"), { dag: planningDay, aantal: 1 })).status, 403);
    // D130/L4 (#147): ook de planner maakt geen nieuwe batches of lotvoorstellen meer; oudere schermen krijgen uitleg.
    const tel = async () => (await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.batch")).rows[0].n as number;
    const voor = await tel();
    const nieuw = await verzoek("POST", "/planning/batches", planner, { dag: planningDay, aantal: 1 });
    assert.equal(nieuw.status, 409, JSON.stringify(nieuw.body));
    assert.match(nieuw.body.fout, /alleen bij de werkuitgifte/);
    assert.equal(await tel(), voor, "geweigerd verzoek maakt geen batch");
    assert.equal((await verzoek("POST", "/planning/producten", op, { code: "X", naam: "x" })).status, 403);
    assert.equal((await verzoek("GET", "/planning/vandaag?stap=PS1", op)).status, 200);
    assert.equal((await verzoek("GET", "/planning/lotvoorstellen", op)).status, 200);
    const prod = await verzoek("GET", "/planning/producten", op);
    assert.equal(prod.body.length, 3);
  });

  test("het systeem nummert door na het hoogste batchnummer van dit jaar", async () => {
    const prod = await verzoek("GET", "/planning/producten", planner);
    gepland = await planFixture(8, planningDay, prod.body[0].id, "test");
    assert.equal(gepland.length, 8);
    const year = gepland[0].slice(2, 6);
    const { rows: [{ previous }] } = await beheerDb.query(
      `SELECT coalesce(max(right(batchnummer, 4)::int), 0) AS previous
       FROM fabriek.batch WHERE batchnummer LIKE $1 AND NOT (batchnummer = ANY($2::text[]))`,
      [`B-${year}-%`, gepland],
    );
    const volg = (nr: string) => Number(nr.slice(-4));
    assert.equal(volg(gepland[0]), previous + 1);
    for (let i = 1; i < 8; i++) assert.equal(volg(gepland[i]), volg(gepland[0]) + i);
    const week = await verzoek("GET", `/planning/week?van=${planningDay}&dagen=2`, planner);
    const dag = week.body.dagen[0].batches.filter((b: any) => b.gepland);
    assert.deepEqual(dag.map((b: any) => b.volgorde), [1, 2, 3, 4, 5, 6, 7, 8]);
    assert.equal(dag[0].product, "PRD-A – Product A standaard");
  });

  test("volgorde verschuiven ruilt twee batches", async () => {
    assert.equal((await verzoek("POST", `/planning/batches/${gepland[1]}/volgorde`, planner, { richting: "eerder" })).status, 204);
    const week = await verzoek("GET", `/planning/week?van=${planningDay}&dagen=1`, planner);
    const dag = week.body.dagen[0].batches.filter((b: any) => b.gepland);
    assert.deepEqual(dag.slice(0, 2).map((b: any) => b.batchnummer), [gepland[1], gepland[0]]);
  });

  test("geplande batch staat klaar voor PS1, niet voor PS2; start zet hem in productie", async () => {
    const ps1 = await verzoek("GET", "/werkvoorraad/PS1", op);
    assert.ok(ps1.body.wachtend.some((w: any) => w.nummer === gepland[0]));
    const ps2 = await verzoek("POST", "/registraties", op, { stapcode: "PS2", batchnummer: gepland[0] });
    assert.equal(ps2.status, 422);
    assert.match(ps2.body.fout, /gepland en nog niet gestart.*PS1/);
    await doorloop(op, gepland[0], "batch", 1, 1);
    const b = await verzoek("GET", `/batches/${gepland[0]}`, op);
    assert.equal(b.body.status, "in_productie");
    // Na de start ligt de dag vast.
    const wijzig = await verzoek("PATCH", `/planning/batches/${gepland[0]}`, planner, { dag: nextPlanningDay });
    assert.equal(wijzig.status, 422);
    // De opmerking mag wel.
    assert.equal((await verzoek("PATCH", `/planning/batches/${gepland[0]}`, planner, { opmerking: "loopt" })).status, 200);
  });

  test("batch op een toekomstige datum staat niet klaar; vervallen kan alleen vóór de start", async () => {
    const [nr] = await planFixture(1, futureDay);
    const ps1 = await verzoek("GET", "/werkvoorraad/PS1", op);
    assert.ok(!ps1.body.wachtend.some((w: any) => w.nummer === nr));
    assert.equal((await verzoek("POST", `/planning/batches/${nr}/vervallen`, planner, { reden: "order geannuleerd" })).status, 204);
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS1", batchnummer: nr });
    assert.equal(start.status, 422);
    assert.equal((await verzoek("POST", `/planning/batches/${gepland[0]}/vervallen`, planner, { reden: "te laat" })).status, 422);
    const week = await verzoek("GET", `/planning/week?van=${futureDay}&dagen=1`, planner);
    const b = week.body.dagen[0].batches.find((x: any) => x.batchnummer === nr);
    assert.equal(b.status, "vervallen");
    assert.equal(b.vervallen_reden, "order geannuleerd");
  });

  test("dagplanning per stap: volgorde, stand en vandaag-lijst", async () => {
    const zet = await verzoek("PUT", "/planning/stappen", planner, {
      dag: planningDay,
      stap: "PS1",
      items: [{ nummer: gepland[2] }, { nummer: gepland[0], opmerking: "eerst" }],
    });
    assert.equal(zet.status, 200, JSON.stringify(zet.body));
    assert.deepEqual(zet.body.map((i: any) => [i.nummer, i.status]), [[gepland[2], "gepland"], [gepland[0], "gedaan"]]);
    const todayDays = await todayFixtureDays();
    const items = [{ nummer: gepland[2] }, { nummer: gepland[0] }];
    try {
      for (const day of todayDays) {
        assert.equal((await verzoek("PUT", "/planning/stappen", planner, { dag: day, stap: "PS1", items })).status, 200);
      }
      const v = await verzoek("GET", "/planning/vandaag?stap=PS1", op);
      assert.equal(v.status, 200);
      assert.deepEqual(v.body.map((i: any) => i.nummer), [gepland[2], gepland[0]]);
    } finally {
      for (const day of todayDays) {
        assert.equal((await verzoek("PUT", "/planning/stappen", planner, { dag: day, stap: "PS1", items: [] })).status, 200);
      }
    }
    // Vervangen, niet toevoegen.
    await verzoek("PUT", "/planning/stappen", planner, { dag: planningDay, stap: "PS1", items: [{ nummer: gepland[3] }] });
    const stappen = await verzoek("GET", `/planning/stappen?dag=${planningDay}`, planner);
    assert.equal(stappen.body.length, 21);  // 18 processtappen en 3 keuringsstappen (#80)
    assert.deepEqual(stappen.body[0].items.map((i: any) => i.nummer), [gepland[3]]);
    // D191: in de lotstap plan je niets apart.
    const fout = await verzoek("PUT", "/planning/stappen", planner, { dag: planningDay, stap: "PS16", items: [{ nummer: gepland[0] }] });
    assert.equal(fout.status, 409); assert.match(fout.body.fout, /Productieorders en werkuitgifte/);
    assert.deepEqual((await verzoek("GET", "/planning/kandidaten?stap=PS16", planner)).body, []);
    const kand = await verzoek("GET", "/planning/kandidaten?stap=PS2", planner);
    assert.equal(kand.body[0].nummer, gepland[0]);
    assert.equal(kand.body[0].klaar, true);
    // Stand van de vorige stap (D52): waarschuwen, niet weigeren.
    const k2 = await verzoek("GET", `/planning/kandidaten?stap=PS2&dag=${planningDay}`, planner);
    const stand = (n: string) => k2.body.find((k: any) => k.nummer === n)?.vorige?.stand;
    assert.equal(stand(gepland[0]), "klaar");
    assert.equal(stand(gepland[3]), "vandaag");
    const ps3 = await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS3", items: [{ nummer: gepland[1] }] });
    assert.equal(ps3.status, 200, "plannen vóór de vorige stap mag (alleen een waarschuwing)");
    assert.equal(ps3.body[0].vorige.stand, "niet_gepland");
    assert.equal(ps3.body[0].vorige.stap, "PS2");
    const route = await verzoek("GET", "/planning/route", planner);
    assert.equal(route.status, 200, JSON.stringify(route.body));
    const rij = route.body.batches.find((b: any) => b.batchnummer === gepland[1]);
    const cel = rij.cellen.find((c: any) => c.stap === "PS3");
    assert.equal(cel.stand, "gepland");
    assert.equal(cel.dag, nextPlanningDay);
    assert.match(cel.waarschuwing, /PS2 is nog niet gepland/);
    assert.equal(rij.cellen.find((c: any) => c.stap === "PS1").waarschuwing, null);
    await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS3", items: [] });
  });

  test("lotvoorstel: gebruikt bij gelijke samenstelling, afwijken alleen met reden", async () => {
    const [a, b, c, d, e, f, g, h] = gepland;
    // D191: lotvoorstellen zijn alleen nog historie; maken, wijzigen en laten vervallen bestaan niet meer.
    for (const [method, path] of [["POST", ""], ["PUT", "/1"], ["POST", "/1/vervallen"]])
      assert.equal((await verzoek(method, "/planning/lotvoorstellen" + path, planner, { batchnummers: [a, b, c, d] })).status, 404, method + path);
    const p1 = { body: { nummer: await voorstelFixture([a, b, c, d]) } };
    // Een batch zit in hoogstens één open voorstel: die regel blijft in de database.
    await assert.rejects(voorstelFixture([d, e, f, g]), /al in een ander open voorstel/);
    const p2 = { body: { nummer: await voorstelFixture([e, f, g, h]) } };

    await doorloop(op, a, "batch", 2, 15);
    for (const nr of [b, c, d, e, f, g, h]) await doorloop(op, nr, "batch", 1, 15);
    const lijst = await verzoek("GET", "/planning/lotvoorstellen", op);
    assert.ok(lijst.body.find((v: any) => v.nummer === p1.body.nummer).batches.every((x: any) => x.klaar_voor_lot));

    await assert.rejects(legacyLot("L-2026-0101", [a, b, c, e]), /wijkt af van lotvoorstel/);
    await legacyLot("L-2026-0101", [a, b, c, e], "batch d nog in de droger");

    // e zat in voorstel 2, dat nu ook is afgeweken; d, f, g en h gaan samen.
    await legacyLot("L-2026-0102", [d, f, g, h], "rest");
    const alle = await verzoek("GET", "/planning/lotvoorstellen?alle=true", planner);
    const v1 = alle.body.find((v: any) => v.nummer === p1.body.nummer);
    const v2 = alle.body.find((v: any) => v.nummer === p2.body.nummer);
    assert.equal(v1.status, "afgeweken");
    assert.equal(v1.afwijking_reden, "batch d nog in de droger");
    assert.equal(v1.lotnummer, "L-2026-0101");
    assert.equal(v2.status, "afgeweken");
  });

  test("lotvoorstel exact gevolgd wordt 'gebruikt'", async () => {
    const nrs = await planFixture(4, planningDay);
    const p = { body: { nummer: await voorstelFixture(nrs) } };
    for (const nr of nrs) await doorloop(op, nr, "batch", 1, 15);
    await legacyLot("L-2026-0103", [...nrs].reverse());
    const alle = await verzoek("GET", "/planning/lotvoorstellen?alle=true", planner);
    assert.equal(alle.body.find((v: any) => v.nummer === p.body.nummer).status, "gebruikt");
  });

  test("route per product (D55): PRD-C slaat PS6 over; alleen Process Engineers wijzigen een route", async () => {
    const engineer = await login("mes.engineer");
    const prod = await verzoek("GET", "/planning/producten", op);
    const c = prod.body.find((p: any) => p.code === "PRD-C");
    assert.deepEqual(c.route, ["PS1", "PS2", "PS3", "TK1", "PS4", "PS5", "PS7", "PS8", "PS9", "TK2", "PS11", "PS10", "PS12", "PS13", "PS15", "PS16", "PS18", "EK"]);
    assert.equal(prod.body.find((p: any) => p.code === "PRD-A").route, null);
    assert.equal((await verzoek("PUT", `/planning/producten/${c.id}/route`, op, { stappen: null })).status, 403);
    assert.equal((await verzoek("PUT", `/planning/producten/${c.id}/route`, planner, { stappen: null })).status, 403);
    const fout = await verzoek("PUT", `/planning/producten/${c.id}/route`, engineer, { stappen: ["PS1", "PS2"] });
    assert.equal(fout.status, 422);
    assert.match(fout.body.fout, /lotstap PS16/);
    const a = prod.body.find((p: any) => p.code === "PRD-A");
    const goed = await verzoek("PUT", `/planning/producten/${a.id}/route`, engineer, { stappen: ["PS1", "PS2", "PS16", "PS18"] });
    assert.equal(goed.status, 200, JSON.stringify(goed.body));
    assert.deepEqual(goed.body.route, ["PS1", "PS2", "PS16", "PS18"]);
    assert.equal((await verzoek("PUT", `/planning/producten/${a.id}/route`, engineer, { stappen: null })).body.route, null);

    // Hier zonder keuringsstappen (die doet Kwaliteit, #80); daarna weer de route uit de instellingen.
    const metKeuring = c.route;
    assert.equal((await verzoek("PUT", `/planning/producten/${c.id}/route`, engineer, { stappen: metKeuring.filter((x: string) => x.startsWith("PS")) })).status, 200);
    const [nr] = await planFixture(1, planningDay, c.id);
    await doorloop(op, nr, "batch", 1, 5);
    const ps6 = await verzoek("POST", "/registraties", op, { stapcode: "PS6", batchnummer: nr });
    assert.equal(ps6.status, 422);
    assert.match(ps6.body.fout, /PS6 hoort niet bij de route van product PRD-C/);
    const w7 = await verzoek("GET", "/werkvoorraad/PS7", op);
    assert.equal(w7.body.wachtend.find((w: any) => w.nummer === nr)?.product, "PRD-C");
    assert.ok(!(await verzoek("GET", "/werkvoorraad/PS6", op)).body.wachtend.some((w: any) => w.nummer === nr));
    assert.ok(!(await verzoek("GET", "/planning/kandidaten?stap=PS6", planner)).body.some((k: any) => k.nummer === nr));
    assert.ok((await verzoek("GET", "/planning/kandidaten?stap=PS7", planner)).body.some((k: any) => k.nummer === nr));
    const route = await verzoek("GET", "/planning/route", planner);
    const cellen = route.body.batches.find((b: any) => b.batchnummer === nr).cellen;
    assert.equal(cellen.find((x: any) => x.stap === "PS6").stand, "niet_in_route");
    assert.equal(cellen.find((x: any) => x.stap === "PS5").stand, "klaar");
    assert.equal((await verzoek("GET", `/batches/${nr}`, op)).body.product, "PRD-C");
    // Planning in een stap buiten de route: de waarschuwing zegt het (D52 blijft: niets geweigerd).
    const plan = await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS6", items: [{ nummer: nr }] });
    assert.equal(plan.status, 200, JSON.stringify(plan.body));
    assert.deepEqual([plan.body[0].vorige.stand, plan.body[0].vorige.stap], ["niet_in_route", "PRD-C"]);
    await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS6", items: [] });
    assert.equal((await verzoek("PUT", `/planning/producten/${c.id}/route`, engineer, { stappen: metKeuring })).status, 200);
  });

  test("capaciteit per stap en product (D55): gemengde producten tellen naar rato", async () => {
    const cap = await verzoek("GET", "/planning/capaciteit", planner);
    // Elke stap uit de route van elk actief product staat erin; zonder capaciteit: nog invullen (#81, D71).
    assert.deepEqual(cap.body.per_stap.filter((c: any) => c.stap === "PS1").map((c: any) => [c.product, c.max_per_dag]), [["PRD-A", 8], ["PRD-B", 3], ["PRD-C", 8]]);
    assert.deepEqual(cap.body.per_stap.filter((c: any) => c.stap === "PS2").map((c: any) => [c.product, c.max_per_dag]), [["PRD-A", null], ["PRD-B", null], ["PRD-C", null]]);
    assert.equal(cap.body.per_stap.some((c: any) => c.product === "PRD-B" && c.stap === "PS12"), false, "PS12 hoort niet bij de route van PRD-B");
    const open = cap.body.nog_invullen;
    assert.equal(open, cap.body.per_stap.filter((c: any) => c.max_per_dag === null).length);
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", op, { product: "PRD-A", max_per_dag: 4 })).status, 403);
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", planner, { product: null, max_per_dag: 4 })).status, 400, "geen regel meer voor alle producten");
    for (const product of ["PRD-A", "PRD-B"]) assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", planner, { product, max_per_dag: 4 })).status, 204);
    assert.equal((await verzoek("GET", "/planning/capaciteit", planner)).body.nog_invullen, open - 2);
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", planner, { product: "PRD-X", max_per_dag: 4 })).status, 404);
    const prod = (await verzoek("GET", "/planning/producten", planner)).body;
    const a = prod.find((p: any) => p.code === "PRD-A").id;
    const b = prod.find((p: any) => p.code === "PRD-B").id;
    const na = await planFixture(2, planningDay, a);
    const nb = await planFixture(1, planningDay, b);
    const plan = await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS2", items: [...na, ...nb].map((nummer: string) => ({ nummer })) });
    assert.equal(plan.status, 200, JSON.stringify(plan.body));
    const stap = async () => (await verzoek("GET", `/planning/stappen?dag=${nextPlanningDay}`, planner)).body.find((s: any) => s.code === "PS2").capaciteit;
    let c = await stap();
    assert.equal(c.procent, 75);  // 3 batches, capaciteit 4
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", planner, { product: "PRD-B", max_per_dag: 1 })).status, 204);
    c = await stap();
    assert.equal(c.procent, 150);  // 2/4 PRD-A + 1/1 PRD-B
    assert.deepEqual(c.regels.map((r: any) => [r.product, r.aantal, r.max]), [["PRD-A", 2, 4], ["PRD-B", 1, 1]]);
    const week = await verzoek("GET", `/planning/week?van=${planningDay}`, planner);
    assert.deepEqual(week.body.dagen.find((d: any) => d.dag === nextPlanningDay).stappen_vol, [{ stap: "PS2", procent: 150, dicht: false }]);
    assert.equal((await verzoek("GET", `/planning/stappen?dag=${nextPlanningDay}`, planner)).body.find((s: any) => s.code === "PS3").capaciteit, null);
    for (const product of ["PRD-B", "PRD-A"]) {
      assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", planner, { product, max_per_dag: null })).status, 204);
    }
    // Weggehaald: weer nog invullen; wat gepland is, staat er nog bij, zonder maximum.
    assert.equal((await verzoek("GET", "/planning/capaciteit", planner)).body.nog_invullen, open);
    c = await stap();
    assert.deepEqual(c.regels.map((r: any) => [r.product, r.aantal, r.max]), [["PRD-A", 2, null], ["PRD-B", 1, null]]);
    assert.equal(c.procent, 0);
    await verzoek("PUT", "/planning/stappen", planner, { dag: nextPlanningDay, stap: "PS2", items: [] });
    assert.equal(await stap(), null);
  });

  test("ongeplande batch blijft mogelijk en is zichtbaar als niet gepland", async () => {
    await bestaandeBatch("B-2026-0900");
    await doorloop(op, "B-2026-0900", "batch", 1, 1);
    const { rows: [{ day }] } = await beheerDb.query(`SELECT
      (gestart_op AT TIME ZONE fabriek.fabriekstijdzone())::date::text AS day
      FROM fabriek.batch WHERE batchnummer = 'B-2026-0900'`);
    const week = await verzoek("GET", `/planning/week?van=${day}&dagen=1`, planner);
    const b = week.body.dagen[0].batches.find((x: any) => x.batchnummer === "B-2026-0900");
    assert.equal(b.gepland, false);
    assert.equal(b.status, "in_productie");
  });
});

describe("Beperkte display-identiteit (D99/D101)", () => {
  test("alleen afzonderlijk stilstandleesrecht, geen uitgebreide schermen", async () => {
    const t = await login("scherm1");
    assert.equal((await verzoek("GET", "/stilstand", t)).status, 200);
    for (const pad of ["/wandscherm", "/wandscherm/kwaliteit", "/analyse/afwijkingen", "/werkvoorraad", "/planning/week?van=2026-11-16", "/batches?gereedVoorLot=true"]) {
      assert.equal((await verzoek("GET", pad, t)).status, 403, pad);
    }
    assert.equal((await verzoek("POST", "/stilstand", t, { stapcode: "PS1", oorzaak: "TEST" })).status, 403);
    await beheerDb.query("UPDATE fabriek.gebruiker SET actief=false WHERE gebruikersnaam='scherm1'");
    try { assert.equal((await verzoek("GET", "/stilstand", t)).status, 401); }
    finally { await beheerDb.query("UPDATE fabriek.gebruiker SET actief=true WHERE gebruikersnaam='scherm1'"); }
  });
});

describe("Grondstoffen", () => {
  test("invoeren, verplicht bij afronden, correctie, terugzoeken en lotpaspoort", async () => {
    const op = await login("operator.c", "PC-05");
    const pl = await login("ploegleider1", "PC-05");
    const cfg = await verzoek("GET", "/config/stappen", op);
    assert.deepEqual(cfg.body.find((s: any) => s.code === "PS1").grondstoffen.map((g: any) => g.code), ["GS-A"]);
    await bestaandeBatch("B-2026-0700");
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS1", batchnummer: "B-2026-0700" });
    assert.equal(start.body.grondstoffen[0].code, "GS-A");
    assert.equal(start.body.grondstoffen[0].gebruik, null);
    await verzoek("POST", `/registraties/${start.body.id}/waarden`, op, { waarden: waardenVoor(start.body) });
    const zonder = await verzoek("POST", `/registraties/${start.body.id}/afronden`, op);
    assert.equal(zonder.status, 422);
    assert.match(zonder.body.fout, /grondstof GS-A/);
    const fout = await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, op, { grondstoffen: [{ code: "GS-B", partij: "X-1" }] });
    assert.equal(fout.status, 422);
    const id = randomUUID();
    const g = await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, op, { grondstoffen: [{ id, code: "GS-A", partij: " LEV-A-9001 ", hoeveelheid: 125.5 }] });
    assert.equal(g.status, 200, JSON.stringify(g.body));
    assert.equal(g.body.grondstoffen[0].gebruik.partij, "LEV-A-9001");
    // Zelfde id opnieuw versturen (offline wachtrij) geeft geen tweede regel.
    assert.equal((await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, op, { grondstoffen: [{ id, code: "GS-A", partij: "LEV-A-9001" }] })).status, 200);
    // Een andere partij voor dezelfde grondstof: conflict, de eerste blijft staan (#85). Afronden wacht op een gemotiveerd besluit.
    const ander = await verzoek("POST", `/registraties/${start.body.id}/grondstoffen`, op, { grondstoffen: [{ code: "GS-A", partij: "ander" }] });
    assert.equal(ander.status, 200, JSON.stringify(ander.body));
    assert.deepEqual(ander.body.conflicten.map((x: any) => [x.soort, x.code, x.bestaand, x.nieuw]), [["grondstof", "GS-A", "LEV-A-9001, 125,5", "ander"]]);
    assert.equal(ander.body.grondstoffen[0].gebruik.partij, "LEV-A-9001");
    const geblokkeerd = await verzoek("POST", `/registraties/${start.body.id}/afronden`, op);
    assert.equal(geblokkeerd.status, 422, JSON.stringify(geblokkeerd.body));
    assert.match(geblokkeerd.body.fout, /Open invoerconflict blokkeert afronding/);
    const besluit = await verzoek("POST", `/conflicten/${ander.body.conflicten[0].id}/oplossen`, pl, { keuze: "bestaand", reden: "Partijnummer gecontroleerd tegen bronregistratie" });
    assert.equal(besluit.status, 200, JSON.stringify(besluit.body));
    assert.equal(besluit.body.conflicten.length, 0);
    assert.equal(besluit.body.grondstoffen[0].gebruik.partij, "LEV-A-9001");
    const afgerond = await verzoek("POST", `/registraties/${start.body.id}/afronden`, op);
    assert.equal(afgerond.status, 200, JSON.stringify(afgerond.body));
    assert.equal((await verzoek("POST", `/registraties/${start.body.id}/grondstoffen/GS-A/correctie`, op, { partij: "LEV-A-9002", reden: "tikfout" })).status, 403);
    const c = await verzoek("POST", `/registraties/${start.body.id}/grondstoffen/GS-A/correctie`, pl, { partij: "LEV-A-9002", reden: "tikfout" });
    assert.equal(c.status, 201, JSON.stringify(c.body));
    assert.equal(c.body.grondstoffen[0].gebruik.partij, "LEV-A-9002");
    assert.equal(c.body.grondstoffen[0].gebruik.hoeveelheid, 125.5);
    assert.equal(c.body.grondstoffen[0].gebruik.gecorrigeerd, true);
    const kw = await login("kwaliteit1");
    const zoek = await verzoek("GET", "/analyse/grondstoffen?partij=a-9002", kw);
    assert.equal(zoek.body.length, 1);
    assert.equal(zoek.body[0].batchnummer, "B-2026-0700");
    assert.equal((await verzoek("GET", "/analyse/grondstoffen?partij=a-9001", kw)).body.length, 0);
    const partijen = await verzoek("GET", "/analyse/partijen", kw);
    assert.ok(partijen.body.some((p: any) => p.partij === "LEV-A-9002" && p.batches === 1));
    // Lotpaspoort van het eerder gemaakte lot heeft de grondstoffen van zijn batches.
    const pas = await verzoek("GET", "/lots/L-2026-0001/paspoort", kw);
    assert.equal(pas.status, 200);
    assert.ok(Array.isArray(pas.body.grondstoffen));
  });

  test("beheer: grondstof toevoegen en aan stappen koppelen", async () => {
    const bh = await login("mes.engineer");
    const n = await verzoek("POST", "/beheer/grondstoffen", bh, { code: "GS-D", naam: "Grondstof D", eenheid: "kg" });
    assert.equal(n.status, 201, JSON.stringify(n.body));
    const k = await verzoek("PATCH", "/beheer/grondstoffen/GS-D", bh, { stappen: [{ stap: "PS5", verplicht: false }, { stap: "PS6", verplicht: true }] });
    assert.deepEqual(k.body.stappen, [{ stap: "PS5", verplicht: false }, { stap: "PS6", verplicht: true }]);
    const k2 = await verzoek("PATCH", "/beheer/grondstoffen/GS-D", bh, { stappen: [{ stap: "PS6", verplicht: false }] });
    assert.deepEqual(k2.body.stappen, [{ stap: "PS6", verplicht: false }]);
    assert.equal((await verzoek("PATCH", "/beheer/grondstoffen/GS-D", bh, { stappen: [{ stap: "PS99", verplicht: false }] })).status, 422);
    assert.equal((await verzoek("PATCH", "/beheer/grondstoffen/GS-D", bh, { actief: false })).body.actief, false);
    assert.equal((await verzoek("GET", "/beheer/grondstoffen", await login("kwaliteit1"))).status, 403);
  });
});

describe("Ploegoverdracht", () => {
  test("huidige ploeg, schrijven (ook opnieuw versturen), vorige ploeg en per dag", async () => {
    const op = await login("operator.c", "PC-02");
    const ploegen = await verzoek("GET", "/overdracht/ploegen", op);
    assert.deepEqual(ploegen.body.map((p: any) => p.code), ["O", "M", "N"]);
    const nu = await verzoek("GET", "/overdracht", op);
    assert.equal(nu.status, 200, JSON.stringify(nu.body));
    assert.equal(nu.body.loopt_nog, true);
    assert.equal(typeof nu.body.cijfers.stappen_afgerond, "number");
    // #98: welke afwijkingen, met hoogstens 50 en evenveel als het cijfer (tot 50).
    assert.ok(Array.isArray(nu.body.afwijkingen));
    assert.equal(nu.body.afwijkingen.length, Math.min(50, nu.body.cijfers.afwijkingen));
    assert.equal((await verzoek("POST", "/overdracht", op, { bijzonderheden: "  " })).status, 400);
    const id = randomUUID();
    const n = await verzoek("POST", "/overdracht", op, { id, bijzonderheden: "Menger 2 hersteld", aandachtspunten: "Filter PS7 vervangen", moment: new Date().toISOString() });
    assert.equal(n.status, 201, JSON.stringify(n.body));
    assert.equal(n.body.door, "Operator C");
    assert.equal(n.body.pc, "PC-02");
    assert.equal(n.body.hal, "Hal 1");
    assert.equal((await verzoek("POST", "/overdracht", op, { id, bijzonderheden: "Menger 2 hersteld" })).status, 200);
    const na = await verzoek("GET", "/overdracht", op);
    assert.equal(na.body.notities.filter((x: any) => x.id === id).length, 1);
    // De volgende ploeg ziet hem als "vorige": vraag de ploeg op aan de hand van dag en code.
    const dag = await verzoek("GET", `/overdracht?dag=${nu.body.dag}&ploeg=${nu.body.ploeg}`, await login("ploegleider2"));
    assert.ok(dag.body.notities.some((x: any) => x.aandachtspunten === "Filter PS7 vervangen"));
    const vorige = await verzoek("GET", "/overdracht?vorige=true", op);
    assert.ok(Date.parse(vorige.body.eind_op) <= Date.parse(nu.body.begin_op));
    const alles = await verzoek("GET", `/overdracht/dag?dag=${nu.body.dag}`, await login("productiemanager1"));
    assert.ok(alles.body.some((p: any) => p.ploeg === nu.body.ploeg));
    // #62: include a planning fixture on the shift's day, including the night shift's previous date.
    const planner = await login("planner1");
    const [plannedNumber] = await planFixture(1, nu.body.dag);
    const assigned = await verzoek("PUT", "/planning/stappen", planner,
      { dag: nu.body.dag, stap: "PS1", items: [{ nummer: plannedNumber }] });
    assert.equal(assigned.status, 200);
    try {
      const plan = await verzoek("GET", `/overdracht/plan?dag=${nu.body.dag}`, planner);
      assert.equal(plan.status, 200);
      const perStap = await verzoek("GET", `/planning/stappen?dag=${nu.body.dag}`, planner);
      assert.equal(perStap.status, 200);
      const items = perStap.body.flatMap((step: any) => step.items);
      assert.ok(items.some((item: any) => item.nummer === plannedNumber));
      assert.equal(plan.body.gepland, items.length);
      assert.equal(plan.body.afgerond, items.filter((item: any) => item.status === "gedaan").length);
      assert.equal(plan.body.bezig, items.filter((item: any) => item.status === "bezig").length);
    } finally {
      assert.equal((await verzoek("PUT", "/planning/stappen", planner,
        { dag: nu.body.dag, stap: "PS1", items: [] })).status, 200);
    }
    // Kwaliteit heeft geen impliciet schrijfrecht.
    assert.equal((await verzoek("POST", "/overdracht", await login("kwaliteit1"), { bijzonderheden: "x" })).status, 403);
  });

  test("Manufacturing Manager past ploegtijden aan", async () => {
    const bh = await login("productiemanager1");
    const r = await verzoek("PATCH", "/overdracht/ploegen/O", bh, { naam: "Vroege ploeg" });
    assert.equal(r.body.naam, "Vroege ploeg");
    assert.equal((await verzoek("PATCH", "/overdracht/ploegen/O", bh, { begint: "25:00" })).status, 400);
    await verzoek("PATCH", "/overdracht/ploegen/O", bh, { naam: "Ochtenddienst" });
    assert.equal((await verzoek("PATCH", "/overdracht/ploegen/O", await login("planner1"), { naam: "x" })).status, 403);
  });

  test("ploegen A–E in twee divisies met rooster; de overdracht noemt de ploegen (#86)", async () => {
    const bh = await login("productiemanager1");
    const r = await verzoek("GET", "/overdracht/rooster?van=2026-01-05&dagen=10", await login("ploegleider1"));
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.deepEqual(r.body.patroon, ["O", "O", "M", "M", "N", "N", "-", "-", "-", "-"]);
    assert.equal(r.body.ploegen.length, 10);
    assert.equal(r.body.dagen.length, 10);
    assert.deepEqual(r.body.dagen[0].diensten.map((d: any) => [d.dienst, d.ploegen]), [["O", ["A1", "A2"]], ["M", ["E1", "E2"]], ["N", ["D1", "D2"]]]);
    assert.ok(r.body.dagen.every((d: any) => d.diensten.every((x: any) => x.ploegen.length === 2)));
    // Divisie 2 een dag later laten beginnen.
    const p = await verzoek("PATCH", "/overdracht/rooster/ploegen/a2", bh, { cyclus_start: "2026-01-06" });
    assert.equal(p.status, 200, JSON.stringify(p.body));
    const r2 = await verzoek("GET", "/overdracht/rooster?van=2026-01-05&dagen=1", bh);
    assert.deepEqual(r2.body.dagen[0].diensten[0].ploegen, ["A1"]);
    await verzoek("PATCH", "/overdracht/rooster/ploegen/A2", bh, { cyclus_start: "2026-01-05" });
    assert.equal((await verzoek("PATCH", "/overdracht/rooster", bh, { patroon: ["O", "X"] })).status, 422);
    assert.equal((await verzoek("PATCH", "/overdracht/rooster", await login("planner1"), { patroon: ["O"] })).status, 403);
    const n = await verzoek("POST", "/overdracht/rooster/ploegen", bh, { letter: "f", divisie: 1, cyclus_start: "2026-01-15" });
    assert.equal(n.status, 201, JSON.stringify(n.body));
    assert.equal(n.body.code, "F1");
    assert.equal((await verzoek("POST", "/overdracht/rooster/ploegen", bh, { letter: "F", divisie: 1, cyclus_start: "2026-01-15" })).status, 409);
    await verzoek("PATCH", "/overdracht/rooster/ploegen/F1", bh, { actief: false });
    // De overdracht van een dienst noemt de ploegen die hem volgens het rooster draaiden.
    const nu = await verzoek("GET", "/overdracht", await login("ploegleider1"));
    assert.equal(nu.status, 200);
    assert.equal(nu.body.ploegen.length, 2);
  });
});

describe("Meldingen", () => {
  test("D206 weekplanning legt uit hoe vol een stap is; blokkades en lots zonder nummer zijn leesbaar voor de planner", async () => {
    const planner = await login("planner1"), today = new Date().toLocaleDateString("sv-SE", { timeZone: "Europe/Amsterdam" });
    const week = await verzoek("GET", `/planning/week?van=${today}&dagen=2`, planner);
    assert.equal(week.status, 200, JSON.stringify(week.body));
    for (const day of week.body.dagen) {
      assert.ok(Array.isArray(day.load));
      for (const x of day.load) assert.equal(day.stappen_vol.some((v: any) => v.stap === x.stap), x.capaciteit.dicht || x.capaciteit.regels.reduce((n: number, r: any) => n + (r.max ? r.aantal / r.max : 0), 0) > 1);
    }
    const steps = await verzoek("GET", `/planning/stappen?dag=${today}`, planner);
    assert.ok(steps.body.every((s: any) => Array.isArray(s.week_starts)));
    assert.equal((await verzoek("GET", "/planning/producten/lotnummering/zonder-nummer", planner)).status, 200);
  });
  test("D205 wachttijd per product en keuring: alleen wie besluit wijzigt, met controle op gelijktijdig wijzigen", async () => {
    const approver = await login("mes.quality.approver"), meter = await login("mes.quality");
    const list = await verzoek("GET", "/keuringen/wachttijden", approver);
    assert.equal(list.status, 200, JSON.stringify(list.body));
    const row = (l: any, step: string) => l.body.find((x: any) => x.product === "PRD-C" && x.step === step);
    assert.deepEqual(["TK1", "TK2", "EK"].map((step) => [row(list, step).wait_minutes, row(list, step).change_no, row(list, step).can_change]), Array(3).fill([60, null, true]));
    const own = await verzoek("GET", "/keuringen/wachttijden", meter);
    assert.equal(row(own, "TK1").can_change, false);
    const path = `/keuringen/wachttijden/${row(list, "TK1").product_id}/${row(list, "TK1").step_id}`;
    assert.equal((await verzoek("PUT", path, meter, { expected_change_no: null, wait_minutes: 30 })).status, 403);
    assert.equal((await verzoek("PUT", path, approver, { expected_change_no: null, wait_minutes: 4 })).status, 400);
    const set = await verzoek("PUT", path, approver, { expected_change_no: null, wait_minutes: 30 });
    assert.deepEqual([set.status, set.body], [200, { wait_minutes: 30, change_no: 0 }]);
    assert.equal((await verzoek("PUT", path, approver, { expected_change_no: null, wait_minutes: 45 })).status, 409);
    const after = await verzoek("GET", "/keuringen/wachttijden", approver);
    assert.deepEqual(["TK1", "TK2"].map((step) => row(after, step).wait_minutes), [30, 60], "andere keuring blijft gelijk");
  });
  test("buiten grens, beoordeling en keurresultaat komen bij de juiste rollen; gelezen per persoon", async () => {
    const op = await login("operator.c", "PC-06");
    const pl = await login("ploegleider2");
    const kw = await login("kwaliteit1");
    const pn = await login("planner1");
    for (const t of [pl, kw, pn]) {
      await verzoek("GET", "/meldingen", t); // D204: bij het openen komen ook de taken erbij die nu klaarstaan
      await verzoek("POST", "/meldingen/alles-gelezen", t);
    }
    assert.equal((await verzoek("GET", "/meldingen", op)).status, 403);
    const meter = await login("mes.quality");
    const own = await verzoek("GET", "/meldingen", meter); // D204: wie meet, krijgt meldingen over metingen
    assert.equal(own.status, 200);
    assert.ok(own.body.meldingen.every((x: any) => ["keuring", "keuring_klaar", "meting_te_laat", "wacht_kwaliteit"].includes(x.soort)));
    for (const name of ["mes.system","mes.security.a"]) {
      const t = await login(name);
      assert.equal((await verzoek("GET", "/meldingen", t)).status, 403);
      assert.equal((await verzoek("POST", "/meldingen/alles-gelezen", t)).status, 403);
    }
    await bestaandeBatch("B-2026-0710");
    const start = await verzoek("POST", "/registraties", op, { stapcode: "PS1", batchnummer: "B-2026-0710" });
    await verzoek("POST", `/registraties/${start.body.id}/waarden`, op, { waarden: waardenVoor(start.body, { "S1.2": [null, 470] }) });
    const kwM = await verzoek("GET", "/meldingen", kw);
    assert.equal(kwM.body.ongelezen, 1, JSON.stringify(kwM.body));
    const m = kwM.body.meldingen[0];
    assert.equal(m.soort, "buiten_grens");
    assert.equal(m.ernst, "kritiek");
    assert.equal(m.batchnummer, "B-2026-0710");
    assert.match(m.tekst, /PS1: S1\.2 Gewicht buiten de grens \(470 kg\)/);
    assert.equal(m.hal, "Hal 1");
    assert.equal((await verzoek("GET", "/meldingen", pn)).body.ongelezen, 0, "planner krijgt geen grenswaarden");
    // Gelezen geldt per persoon.
    assert.equal((await verzoek("POST", `/meldingen/${m.id}/gelezen`, pn)).status, 404, "planner kan een niet-zichtbare melding niet markeren");
    const before = await beheerDb.query("SELECT gebruiker_id FROM fabriek.melding_gelezen WHERE melding_id=$1",[m.id]);
    assert.equal(before.rowCount,0);
    assert.equal((await verzoek("POST", `/meldingen/${m.id}/gelezen`, kw)).status, 204);
    assert.equal((await verzoek("GET", "/meldingen", kw)).body.ongelezen, 0);
    assert.equal((await verzoek("GET", "/meldingen?ongelezen=true", pl)).body.meldingen[0].id, m.id);
    // Besluiten.
    await verzoek("POST", "/batches/B-2026-0710/besluiten", pl, { besluit: "in_beoordeling", reden: "gewicht te hoog" });
    await verzoek("POST", "/batches/B-2026-0710/besluiten", kw, { besluit: "afgekeurd", reden: "te zwaar", wachtwoord: "demo" });
    const pnM = await verzoek("GET", "/meldingen?ongelezen=true", pn);
    assert.deepEqual(pnM.body.meldingen.map((x: any) => x.soort), ["afgekeurd"]);
    assert.match(pnM.body.meldingen[0].tekst, /B-2026-0710 afgekeurd door kwaliteit1: te zwaar/);
    const kwM2 = await verzoek("GET", "/meldingen?ongelezen=true", kw);
    assert.deepEqual(kwM2.body.meldingen.map((x: any) => x.soort), [], "D207: na het besluit is de vraag om te beoordelen weg, en je eigen besluit is geen nieuws");
    assert.equal((await verzoek("GET", "/meldingen", kw)).body.meldingen.some((x: any) => x.id === m.id), false, "D207: een grenswaarde van een afgekeurde batch vraagt niets meer");
    const plM = await verzoek("GET", "/meldingen?ongelezen=true", pl);
    assert.deepEqual(plM.body.meldingen.map((x: any) => x.soort), ["afgekeurd"], "D207: geen melding van je eigen handeling, wel het besluit van een ander");
    const alles = await verzoek("POST", "/meldingen/alles-gelezen", pl);
    assert.equal(alles.body.gelezen, 1);
    assert.equal((await verzoek("GET", "/meldingen", pl)).body.ongelezen, 0);
  });
});

describe("Stilstand", () => {
  test("melden, opnieuw versturen, één tegelijk, beëindigen, melding, wandscherm en analyse", async () => {
    const op = await login("operator.c", "PC-07");
    const oorzaken = await verzoek("GET", "/stilstand/oorzaken", op);
    assert.equal(oorzaken.body[0].categorie, "storing");
    const id = randomUUID();
    const begin = new Date(Date.now() - 25 * 60_000).toISOString();
    const s = await verzoek("POST", "/stilstand", op, { id, stapcode: "PS5", oorzaak: "STOR-MACH", toelichting: "lager maakt herrie", begin_op: begin });
    assert.equal(s.status, 201, JSON.stringify(s.body));
    assert.equal(s.body.operator, "Operator C");
    assert.equal(s.body.hal, "Hal 1");
    assert.ok(s.body.minuten >= 24.9);
    assert.equal((await verzoek("POST", "/stilstand", op, { id, stapcode: "PS5", oorzaak: "STOR-MACH" })).status, 200);
    const dubbel = await verzoek("POST", "/stilstand", op, { stapcode: "PS5", oorzaak: "OMSTEL" });
    assert.equal(dubbel.status, 409);
    assert.match(dubbel.body.fout, /loopt al een stilstand/);
    assert.equal((await verzoek("POST", "/stilstand", op, { stapcode: "PS6", oorzaak: "BESTAATNIET" })).status, 422);
    const pl = await login("ploegleider1");
    const m = await verzoek("GET", "/meldingen?ongelezen=true", pl);
    assert.ok(m.body.meldingen.some((x: any) => x.soort === "storing" && /PS5.*Machinestoring \(lager maakt herrie\)/.test(x.tekst)));
    const wand = await verzoek("GET", "/wandscherm", await login("scherm1"));
    assert.equal(wand.status, 403);
    assert.equal((await verzoek("GET", "/stilstand", await login("scherm1"))).body.length, 1);
    assert.equal((await verzoek("POST", `/stilstand/${id}/einde`, await login("kwaliteit1"), {})).status, 403);
    assert.equal((await verzoek("POST", `/stilstand/${id}/einde`, op, { notitie: "x".repeat(501) })).status, 400, "notitie te lang");
    const e = await verzoek("POST", `/stilstand/${id}/einde`, op, { notitie: "  lager vervangen  " });
    assert.equal(e.status, 200);
    assert.ok(e.body.eind_op);
    assert.equal(e.body.eind_notitie, "lager vervangen", "notitie bij het einde (#31), zonder spaties eromheen");
    assert.equal(e.body.beeindigd_door, "Operator C");
    const opnieuw = await verzoek("POST", `/stilstand/${id}/einde`, op, { notitie: "iets anders" });
    assert.equal(opnieuw.status, 200, "opnieuw versturen is veilig");
    assert.equal(opnieuw.body.eind_notitie, "lager vervangen", "de eerste notitie blijft staan");
    // Een ouder invoerscherm (vóór 0.46.0) stuurt alleen eind_op (D18).
    const oud = await verzoek("POST", "/stilstand", op, { stapcode: "PS6", oorzaak: "OMSTEL" });
    assert.equal(oud.status, 201, JSON.stringify(oud.body));
    const oudEinde = await verzoek("POST", `/stilstand/${oud.body.id}/einde`, op, { eind_op: new Date().toISOString() });
    assert.equal(oudEinde.status, 200);
    assert.equal(oudEinde.body.eind_notitie ?? null, null);
    const a = await verzoek("GET", "/analyse/stilstand", pl);
    const ps5 = a.body.per_stap.find((x: any) => x.stap === "PS5");
    assert.equal(ps5.aantal, 1);
    assert.ok(ps5.storing >= 24.9 && ps5.storing < 26);
    assert.ok(ps5.beschikbaarheid > 0.99 && ps5.beschikbaarheid < 1);
    assert.equal(a.body.per_oorzaak[0].oorzaak, "STOR-MACH");
    assert.equal(a.body.ploeguren_per_dag, 24);
  });

  test("beheer: oorzaak toevoegen en uitzetten", async () => {
    const bh = await login("productiemanager1");
    assert.equal((await verzoek("POST", "/stilstand/oorzaken", bh, { code: "STROOM", naam: "Stroomuitval", categorie: "storing" })).status, 201);
    assert.equal((await verzoek("PATCH", "/stilstand/oorzaken/STROOM", bh, { actief: false })).body.actief, false);
    assert.ok(!(await verzoek("GET", "/stilstand/oorzaken", bh)).body.some((o: any) => o.code === "STROOM"));
    assert.equal((await verzoek("POST", "/stilstand/oorzaken", await login("planner1"), { code: "X", naam: "x", categorie: "overig" })).status, 403);
  });
});

describe("Etiketten", () => {
  test("gegevens voor batch- en lotetiketten, in de gevraagde volgorde", async () => {
    const t = await login("planner1");
    const lot = await verzoek("GET", "/planning/etiketten?nummers=L-2026-0001", t);
    const batch = lot.body[0].batches[0];
    const r = await verzoek("GET", `/planning/etiketten?nummers=L-2026-0001, ${batch.toLowerCase()},B-2026-9999`, t);
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.deepEqual(r.body.map((x: any) => [x.nummer, x.soort]), [["L-2026-0001", "lot"], [batch, "batch"]]);
    assert.equal(r.body[0].batches.length, 4);
    assert.match(r.body[1].dag, /^\d{4}-\d{2}-\d{2}$/);
  });
});

describe("Keuringsstappen en specificaties (#80, D73)", () => {
  test("keuringsstappen en historische specificaties lezen; legacy-writes geblokkeerd (D101)", async () => {
    const kw = await login("kwaliteit1");
    const stappen = (await verzoek("GET", "/config/stappen", kw)).body;
    assert.deepEqual(stappen.filter((s: any) => s.soort === "keuring").map((s: any) => s.code), ["TK1", "TK2", "EK"]);
    const lees = async () => (await verzoek("GET", "/specificaties?product=PRD-C", kw)).body;
    const sp = await lees();
    assert.deepEqual(sp.stappen.map((s: any) => [s.stap, s.geldig?.versie, s.concept]), [["TK1", 1, null], ["TK2", 1, null], ["EK", 1, null]]);
    assert.deepEqual(sp.stappen[2].geldig.regels.map((r: any) => r.veld), ["EK.1", "EK.2", "EK.3"]);
    assert.deepEqual((await verzoek("GET", "/specificaties?product=PRD-A", kw)).body.stappen, [], "PRD-A heeft geen keuringsstappen");
    assert.equal((await verzoek("GET", "/specificaties?product=PRD-X", kw)).status, 404);
    assert.equal((await verzoek("POST", "/specificaties", await login("operator.a"), { product: "PRD-C", stap: "EK" })).status, 403);
    const qa = await login("mes.quality.approver");
    const system = await login("mes.system");
    assert.equal((await verzoek("GET", "/specificaties?product=PRD-C", system)).status, 403);
    const { rows: [existing] } = await beheerDb.query("SELECT x.id FROM fabriek.specificatie x JOIN fabriek.product p ON p.id=x.product_id JOIN fabriek.processtap s ON s.id=x.processtap_id WHERE p.code='PRD-C' AND s.code='EK' AND x.status='vastgesteld'");
    for (const token of [qa, system]) {
      assert.equal((await verzoek("POST", "/specificaties", token, { product: "PRD-C", stap: "EK" })).status, 403);
      assert.equal((await verzoek("PUT", `/specificaties/${existing.id}`, token, { regels: [] })).status, 403);
      assert.equal((await verzoek("POST", `/specificaties/${existing.id}/vaststellen`, token)).status, 403);
      assert.equal((await verzoek("POST", `/specificaties/${existing.id}/weggooien`, token)).status, 403);
    }
    assert.deepEqual(await lees(), sp, "geblokkeerde writes laten specificaties intact");
  });
});

describe("Geen voorspelling van toekomstige keuringen (D96)", () => {
  test("de uitgestelde voorspelling is niet beschikbaar via de API", async () => {
    const r = await verzoek("GET", "/keuringen/verwacht?uren=48", await login("mes.quality"));
    assert.equal(r.status, 404, JSON.stringify(r.body));
  });
});

describe("Uitgebreid kwaliteitswandscherm uitgesteld (D99)", () => {
  test("geen omweg via persoonlijke accountrol", async () => {
    for (const name of ["operator.a","kwaliteit1","mes.system"]) {
      assert.equal((await verzoek("GET", "/wandscherm/kwaliteit", await login(name))).status,403);
    }
  });
});

describe("Capaciteit in kilogram (#90)", () => {
  test("kg per uur, dag of maand; batches per dag uit het gewicht per batch; zonder gewicht nog invullen", async () => {
    const t = await login("planner1");
    const engineer = await login("mes.engineer");
    const lees = async () => (await verzoek("GET", "/planning/capaciteit", t)).body;
    let c = await lees();
    assert.equal(c.uren_per_dag, 24);
    assert.ok(Math.abs(c.dagen_per_maand - 365 / 12) < 1e-9);
    const regel = (b: any, stap: string, prod: string) => b.per_stap.find((x: any) => x.stap === stap && x.product === prod);
    assert.deepEqual([regel(c, "PS2", "PRD-A").kg_per_dag, regel(c, "PS2", "PRD-A").gewicht], [null, 410]);
    // 200 kg per uur × 24 uur = 4800 kg per dag = 11 batches van 410 kg.
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", t, { product: "PRD-A", kg: 200, per: "uur" })).status, 204);
    c = await lees();
    assert.deepEqual([regel(c, "PS2", "PRD-A").kg_per_dag, regel(c, "PS2", "PRD-A").max_per_dag], [4800, 11]);
    // Per maand: 146000 kg / (365/12) = 4800 kg per dag.
    await verzoek("PUT", "/planning/capaciteit/stappen/PS2", t, { product: "PRD-A", kg: 146000, per: "maand" });
    assert.equal(regel(await lees(), "PS2", "PRD-A").kg_per_dag, 4800);
    // Lotstap: een lot weegt 4 batches.
    assert.equal(regel(c, "PS16", "PRD-A").gewicht, 1640);
    // Zonder gewicht per batch: nog invullen.
    const prod = (await verzoek("GET", "/planning/producten", t)).body.find((x: any) => x.code === "PRD-A");
    assert.equal(prod.batchgewicht_kg, 410);
    assert.equal((await verzoek("PATCH", `/planning/producten/${prod.id}`, engineer, { batchgewicht_kg: null })).body.batchgewicht_kg, null);
    c = await lees();
    assert.equal(regel(c, "PS2", "PRD-A").max_per_dag, null);
    assert.ok(c.nog_invullen > 0);
    assert.equal((await verzoek("PATCH", `/planning/producten/${prod.id}`, engineer, { batchgewicht_kg: 410 })).body.batchgewicht_kg, 410);
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", t, { product: "PRD-A", kg: null })).status, 204);
    assert.equal(regel(await lees(), "PS2", "PRD-A").kg_per_dag, null);
    assert.equal((await verzoek("PUT", "/planning/capaciteit/stappen/PS2", t, { product: "PRD-A" })).status, 400);
  });
});

describe("Capaciteit", () => {
  test("starts per product, afwijkende dagen per product en stap (D69), waarschuwing bij te veel", async () => {
    const t = await login("planner1");
    const c = await verzoek("GET", "/planning/capaciteit", t);
    assert.equal(c.status, 200, JSON.stringify(c.body));
    assert.ok(c.body.per_stap.some((r: any) => r.stap === "PS1" && r.product === "PRD-B" && r.max_per_dag === 3));
    assert.deepEqual(c.body.afwijkingen, []);
    assert.equal(c.body.weekdagen, undefined, "de capaciteit per weekdag is vervallen");
    // Een maandag ver in de toekomst, zodat er nog niets op staat. PS1 (eerste stap) kan 8 aan van PRD-A en PRD-C, 3 van PRD-B.
    const dag = "2027-03-01";
    const prdB = (await verzoek("GET", "/planning/producten", t)).body.find((p: any) => p.code === "PRD-B").id;
    // D130/L4: bestaande plannerbatches als eigenaarfixture; de week toont de starts tegen de capaciteit.
    const telPRDB = async (d: string) => (await verzoek("GET", `/planning/week?van=${d}&dagen=1`, t)).body.dagen[0].producten.find((p: any) => p.product === "PRD-B");
    await planFixture(3, dag, prdB);
    assert.deepEqual([(await telPRDB(dag)).aantal, (await telPRDB(dag)).max], [3, 3], "precies vol");
    await planFixture(1, dag, prdB);
    assert.deepEqual([(await telPRDB(dag)).aantal, (await telPRDB(dag)).max], [4, 3], "boven de capaciteit van de eerste stap");
    // Onderhoud aan de lijn van PRD-B: twee dagen geen productie van PRD-B.
    const a = await verzoek("POST", "/planning/capaciteit/afwijkingen", t, { van: dag, tot: "2027-03-02", stap: null, product: "PRD-B", procent: 0, reden: "onderhoud lijn 2" });
    assert.equal(a.status, 201, JSON.stringify(a.body));
    assert.deepEqual({ ...a.body, id: undefined }, { id: undefined, van: dag, tot: "2027-03-02", stap: null, product: "PRD-B", procent: 0, reden: "onderhoud lijn 2" });
    await planFixture(1, "2027-03-02", prdB);
    assert.deepEqual(await telPRDB("2027-03-02"), { product: "PRD-B", naam: "Product B fijn", aantal: 1, max: 0, reden: "onderhoud lijn 2" },
      "deze dag geen productie van PRD-B");
    // Een halve dag voor PS1, alle producten: 8 -> 4 en 3 -> 1.
    assert.equal((await verzoek("POST", "/planning/capaciteit/afwijkingen", t, { van: "2027-03-03", stap: "PS1", product: null, procent: 50, reden: "korte dag" })).status, 201);
    const w = await verzoek("GET", `/planning/week?van=${dag}&dagen=7`, t);
    assert.equal(w.status, 200, JSON.stringify(w.body));
    const prod = (i: number, code: string) => w.body.dagen[i].producten.find((p: any) => p.product === code);
    assert.deepEqual(prod(0, "PRD-B"), { product: "PRD-B", naam: "Product B fijn", aantal: 4, max: 0, reden: "onderhoud lijn 2" });
    assert.deepEqual([prod(0, "PRD-A").aantal, prod(0, "PRD-A").max], [0, 8]);
    assert.deepEqual([prod(2, "PRD-A").max, prod(2, "PRD-B").max, prod(2, "PRD-B").reden], [4, 1, "korte dag"]);
    assert.equal(w.body.dagen[0].bezet, 4);
    assert.deepEqual(w.body.dagen[0].afwijkingen.map((x: any) => x.reden), ["onderhoud lijn 2"]);
    assert.deepEqual(w.body.dagen[2].afwijkingen.map((x: any) => x.reden), ["korte dag"]);
    assert.deepEqual(w.body.dagen[0].stappen_vol, [{ stap: "PS1", procent: 0, dicht: true }]);
    const ruimte = Object.fromEntries(w.body.ruimte.map((r: any) => [r.product, r.aantal]));
    assert.equal(ruimte["PRD-A"], 6 * 8 + 4, "zes dagen 8 en de korte dag 4");
    assert.equal(ruimte["PRD-B"], 4 * 3 + 1, "twee dagen dicht (de volle maandag telt niet negatief), de korte dag 1");
    // Ongeldig: tot vóór van, onbekende stap, geen recht.
    assert.ok([400, 409, 422].includes((await verzoek("POST", "/planning/capaciteit/afwijkingen", t, { van: dag, tot: "2027-02-01", stap: null, product: null, procent: 0, reden: "fout" })).status));
    assert.equal((await verzoek("POST", "/planning/capaciteit/afwijkingen", t, { van: dag, stap: "PS99", product: null, procent: 0, reden: "fout" })).status, 404);
    assert.equal((await verzoek("POST", "/planning/capaciteit/afwijkingen", await login("kwaliteit1"), { van: dag, stap: null, product: null, procent: 0, reden: "x x" })).status, 403);
    // Weghalen: daarna weer de gewone capaciteit.
    assert.equal((await verzoek("POST", `/planning/capaciteit/afwijkingen/${a.body.id}/weghalen`, t)).status, 204);
    assert.equal((await verzoek("POST", `/planning/capaciteit/afwijkingen/${a.body.id}/weghalen`, t)).status, 404);
    const w2 = await verzoek("GET", `/planning/week?van=${dag}&dagen=1`, t);
    assert.deepEqual([w2.body.dagen[0].producten.find((p: any) => p.product === "PRD-B").max, w2.body.dagen[0].afwijkingen.length], [3, 0]);
  });
});

describe("Certificaat per lot", () => {
  test("concept raadplegen, nieuwe uitgifte geblokkeerd (D101)", async () => {
    const kw = await login("kwaliteit1");
    const c = await verzoek("GET", "/certificaten/lots/L-2026-0001", kw);
    assert.equal(c.status, 200, JSON.stringify(c.body));
    const k = c.body.concept;
    assert.deepEqual(k.kenmerken.map((x: any) => x.veld), ["S3.3", "S7.3", "S17.2", "S18.2", "S18.3"]);
    assert.equal(k.kenmerken[0].resultaten.length, 4, "batchkenmerk: één resultaat per batch");
    assert.equal(k.bedrijf.naam, "Voorbeeldfabriek B.V. (fictief)");
    assert.equal(c.body.uitgegeven.length, 0);
    const qa = await login("mes.quality.approver");
    const system = await login("mes.system");
    for (const token of [kw, qa, system]) {
      assert.equal((await verzoek("POST", "/certificaten/lots/L-2026-0001", token)).status, 403);
    }
    assert.equal((await verzoek("GET", "/certificaten/lots/L-2026-0001", system)).status, 403);
    assert.equal((await verzoek("GET", "/certificaten/lots/L-2026-0001", qa)).body.uitgegeven.length, 0);
  });

  test("Historische herdruk vereist actuele lotscope (D101)", async () => {
    const kw = await login("kwaliteit1");
    const concept = await verzoek("GET", "/certificaten/lots/L-2026-0001", kw);
    assert.equal(concept.status,200);
    // Fictieve historische fixture, uitsluitend eigenaar; geen nieuwe API-uitgifte.
    const { rows: [cert] } = await beheerDb.query(`
      INSERT INTO fabriek.certificaat(lot_id,inhoud,uitgegeven_door)
      SELECT l.id,$1::jsonb,g.id FROM fabriek.lot l CROSS JOIN fabriek.gebruiker g
      WHERE l.lotnummer='L-2026-0001' AND g.gebruikersnaam='kwaliteit1' RETURNING nummer
    `, [JSON.stringify(concept.body.concept)]);
    assert.ok(cert);
    const r = await verzoek("GET", `/certificaten/${cert.nummer}`, kw);
    assert.equal(r.status,200,JSON.stringify(r.body));
    assert.deepEqual(r.body.inhoud,concept.body.concept);
    assert.equal((await verzoek("GET", `/certificaten/${cert.nummer}`, await login("mes.system"))).status,404);
    assert.equal((await verzoek("GET", `/certificaten/${cert.nummer}`, await login("mes.security.a"))).status,404);
  });

  test("certificaatinstellingen read-only, bestaande veldconfiguratie zichtbaar", async () => {
    const kw = await login("kwaliteit1");
    const bh = await login("mes.system");
    assert.equal((await verzoek("GET", "/certificaten/instellingen", bh)).status, 403);
    assert.equal((await verzoek("PUT", "/certificaten/instellingen", bh, { bedrijfsnaam: "Testfabriek (fictief)", bedrijfsadres: "Testweg 1", certificaat_verklaring: "Test." })).status, 403);
    assert.equal((await verzoek("GET", "/certificaten/instellingen", kw)).body.bedrijfsnaam, "Voorbeeldfabriek B.V. (fictief)");
    const v = await verzoek("PATCH", "/beheer/velden/S9.2", await login("mes.engineer"), { op_certificaat: true });
    assert.equal(v.status, 200, JSON.stringify(v.body));
    const c = await verzoek("GET", "/certificaten/lots/L-2026-0001", kw);
    assert.ok(c.body.concept.kenmerken.some((x: any) => x.veld === "S9.2"));
    await verzoek("PATCH", "/beheer/velden/S9.2", await login("mes.engineer"), { op_certificaat: false });
    assert.equal((await verzoek("PUT", "/certificaten/instellingen", await login("kwaliteit1"), { bedrijfsnaam: "x", bedrijfsadres: "", certificaat_verklaring: "" })).status, 403);
  });
});

describe("Regelkaarten", () => {
  test("overzicht per veld en één regelkaart", async () => {
    const kw = await login("kwaliteit1");
    const o = await verzoek("GET", "/analyse/regelkaarten", kw);
    assert.equal(o.status, 200, JSON.stringify(o.body));
    assert.ok(o.body.length >= 36);
    const r = await verzoek("GET", "/analyse/regelkaart?veld=S1.1", kw);
    assert.ok(r.body.punten.every((x: any) => x.registration_id), "D207: elk punt weet bij welke registratie het hoort");
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.getekend, "afwijking_van_setting");
    assert.ok(r.body.punten.length > 0);
    const g = await verzoek("GET", "/analyse/regelkaart?veld=S1.2", kw);
    assert.equal(g.body.getekend, "gemeten");
    if (g.body.punten.length > 2) assert.ok(g.body.bovengrens >= g.body.gemiddelde);
    assert.equal((await verzoek("GET", "/analyse/regelkaart?veld=S99.9", kw)).status, 404);
  });

  test("W46-12-A: leesrecht per doel van de meting (D147)", async () => {
    const doelen = async (naam: string, purpose?: string) => {
      const r = await verzoek("GET", `/analyse/regelkaarten${purpose ? `?purpose=${purpose}` : ""}`, await login(naam));
      return r.status === 200 ? [...new Set(r.body.map((x: any) => x.purpose))].sort().join(",") : r.status;
    };
    for (const naam of ["mes.engineer", "kwaliteit1", "mes.manager", "mes.supervisor", "mes.analyst"]) {
      assert.equal(await doelen(naam), "process,product", naam);
      assert.equal(await doelen(naam, "process"), "process", naam);
      assert.equal(await doelen(naam, "product"), "product", naam);
    }
    assert.equal(await doelen("mes.maintenance"), "process");
    assert.equal(await doelen("mes.maintenance", "product"), 403);
    for (const naam of ["mes.operator", "planner1", "mes.system", "mes.security.a"]) assert.equal(await doelen(naam), 403, naam);
    assert.equal((await verzoek("GET", "/analyse/regelkaarten", await login("mes.display"))).status, 403);
    // Indeling uit 0245: een keuringsstap of meting door Kwaliteit is een productmeting.
    const { rows: [pv] } = await beheerDb.query(`SELECT v.code FROM fabriek.veld v JOIN fabriek.processtap s ON s.id = v.processtap_id
      WHERE v.actief AND v.measurement_purpose = 'product' ORDER BY s.volgorde, v.volgnummer LIMIT 1`);
    const mt = await login("mes.maintenance");
    assert.equal((await verzoek("GET", `/analyse/regelkaart?veld=${pv.code}`, mt)).status, 403);
    assert.equal((await verzoek("GET", "/analyse/regelkaart?veld=S1.1", mt)).body.veld.purpose, "process");
    // Productgebonden recht: alleen met een gekozen product van die scope.
    const name = "mes.spc.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))", [name]);
    await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT g.id,'quality_technician',p.id FROM fabriek.gebruiker g CROSS JOIN fabriek.product p WHERE g.gebruikersnaam=$1 AND p.code='PRD-A'", [name]);
    const scoped = await login(name);
    const zonder = await verzoek("GET", "/analyse/regelkaarten", scoped);
    assert.equal(zonder.status, 403);
    assert.match(zonder.body.fout ?? zonder.body.message ?? JSON.stringify(zonder.body), /kies een product/);
    assert.equal((await verzoek("GET", "/analyse/regelkaarten?product=PRD-A", scoped)).status, 200);
    assert.equal((await verzoek("GET", "/analyse/regelkaarten?product=PRD-B", scoped)).status, 403);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1)", [name]);
    // Het doel stel je in bij Beheer; daarna staat de regelkaart bij de andere soort.
    const eng = await login("mes.engineer");
    const w = await verzoek("PATCH", "/beheer/velden/S1.2", eng, { measurement_purpose: "product" });
    assert.equal(w.status, 200, JSON.stringify(w.body));
    assert.equal(w.body.measurement_purpose, "product");
    assert.equal((await verzoek("GET", "/analyse/regelkaart?veld=S1.2", mt)).status, 403);
    assert.equal((await verzoek("PATCH", "/beheer/velden/S1.2", eng, { measurement_purpose: "anders" })).status, 400);
    assert.equal((await verzoek("PATCH", "/beheer/velden/S1.2", eng, { measurement_purpose: "process" })).status, 200);
    const cfg = await verzoek("GET", "/config/stappen", eng);
    const s12 = cfg.body.flatMap((s: any) => s.velden).find((v: any) => v.code === "S1.2");
    assert.equal(s12.measurement_purpose, "process");
    // Nieuw veld: zonder keuze volgt het doel de regel in de database (keuringsstap = product); een keuze geldt direct.
    const createdTk = await verzoek("POST", "/beheer/velden", eng, { stapcode: "TK1", naam: "Fictieve keuring", soort: "overig", gemeten_door: "kwaliteit" });
    assert.equal(createdTk.status, 201, JSON.stringify(createdTk.body));
    assert.equal(createdTk.body.measurement_purpose, "product");
    const createdPs = await verzoek("POST", "/beheer/velden", eng, { stapcode: "PS1", naam: "Fictieve controle", soort: "overig", gemeten_door: "kwaliteit", measurement_purpose: "process" });
    assert.equal(createdPs.status, 201, JSON.stringify(createdPs.body));
    assert.equal(createdPs.body.measurement_purpose, "process");
    const plainField = await verzoek("POST", "/beheer/velden", eng, { stapcode: "PS1", naam: "Gewoon", soort: "overig" });
    assert.equal(plainField.body.measurement_purpose, "process");
    for (const v of [createdTk.body.code, createdPs.body.code, plainField.body.code]) assert.equal((await verzoek("PATCH", `/beheer/velden/${v}`, eng, { actief: false })).status, 200);
    // Sjabloon: kolom Doel (Proces of Product); proefronde toont de wijziging, onbekend doel is een fout.
    const regel = { regel: 2, stapcode: "PS1", code: "S1.2", naam: s12.naam, soort: s12.soort, eenheid: s12.eenheid, verplicht: s12.verplicht,
      tolerantie: s12.tolerantie, tolerantie_soort: s12.tolerantie_soort, grens_min: s12.grens_min, grens_max: s12.grens_max,
      op_certificaat: s12.op_certificaat ?? false, actief: s12.actief };
    const proef = await verzoek("POST", "/beheer/velden/import", eng, { uitvoeren: false, regels: [{ ...regel, measurement_purpose: "Product" }] });
    assert.equal(proef.status, 200, JSON.stringify(proef.body));
    assert.deepEqual(proef.body.regels[0].wijzigingen, ["doel: proces → product"]);
    const fout = await verzoek("POST", "/beheer/velden/import", eng, { uitvoeren: false, regels: [{ ...regel, measurement_purpose: "Anders" }] });
    assert.match(fout.body.regels[0].fout, /Doel "Anders" is onbekend/);
    const withoutColumn = await verzoek("POST", "/beheer/velden/import", eng, { uitvoeren: false, regels: [regel] });
    assert.equal(withoutColumn.body.regels[0].actie, "gelijk", JSON.stringify(withoutColumn.body.regels[0]));
  });
});

describe("Offline wachtrij: moment en operator (D43)", () => {
  async function metKoppen(methode: string, pad: string, token: string, koppen: Record<string, string>, body?: unknown): Promise<Antwoord> {
    const r = await app.inject({ method: methode as never, url: pad, headers: { authorization: `Bearer ${token}`, ...koppen }, payload: body as never });
    return { status: r.statusCode, body: r.body ? JSON.parse(r.body) : null };
  }

  test("start, waarden en afronden krijgen het moment van invoer, gecorrigeerd voor de klok van de pc", async () => {
    const tokenA = await login("operator.d", "PC-01");
    const [opB] = (await beheerDb.query("SELECT id FROM fabriek.operator WHERE naam = 'Operator D'")).rows;
    assert.ok(opB, "Operator D bestaat");
    const nu = Date.now();
    const klok = -60 * 60 * 1000; // klok van de pc loopt een uur achter
    const koppen = (geleden: number) => ({
      "x-batchgui-moment": new Date(nu - geleden + klok).toISOString(),
      "x-batchgui-verzonden": new Date(Date.now() + klok).toISOString(),
      "x-batchgui-operator": opB.id,
    });
    const nr = "B-2026-8001";
    await bestaandeBatch(nr);
    const start = await metKoppen("POST", "/registraties", tokenA, koppen(3 * 3600e3), { id: randomUUID(), stapcode: "PS1", batchnummer: nr });
    assert.equal(start.status, 201, JSON.stringify(start.body));
    assert.equal(start.body.operator, "Operator D", "persoonlijke operator van de wachtrij");
    const verschil = Math.abs(Date.parse(start.body.gestart_op) - (nu - 3 * 3600e3));
    assert.ok(verschil < 60_000, `gestart_op wijkt ${verschil} ms af`);

    const w = await metKoppen("POST", `/registraties/${start.body.id}/waarden`, tokenA, koppen(2 * 3600e3), { waarden: waardenVoor(start.body) });
    assert.equal(w.status, 200, JSON.stringify(w.body));
    const gs = start.body.grondstoffen.filter((g: any) => g.verplicht);
    if (gs.length) {
      const r = await metKoppen("POST", `/registraties/${start.body.id}/grondstoffen`, tokenA, koppen(2 * 3600e3), {
        grondstoffen: gs.map((g: any) => ({ id: randomUUID(), code: g.code, partij: `LEV-${g.code}-TEST` })),
      });
      assert.equal(r.status, 200, JSON.stringify(r.body));
    }
    const af = await metKoppen("POST", `/registraties/${start.body.id}/afronden`, tokenA, koppen(1 * 3600e3));
    assert.equal(af.status, 200, JSON.stringify(af.body));
    assert.ok(Math.abs(Date.parse(af.body.afgerond_op) - (nu - 3600e3)) < 60_000, af.body.afgerond_op);

    const [rij] = (
      await beheerDb.query(
        `SELECT r.gestart_ontvangen_op, (SELECT min(w.ingevoerd_op) FROM fabriek.waarde w WHERE w.stapregistratie_id = r.id) AS waarde_op,
                (SELECT count(*) FROM fabriek.waarde w WHERE w.stapregistratie_id = r.id AND w.ingevoerd_door = $2) AS door_b
           FROM fabriek.stapregistratie r WHERE r.id = $1`,
        [start.body.id, opB.id],
      )
    ).rows;
    assert.ok(Date.now() - Date.parse(rij.gestart_ontvangen_op) < 60_000, "aankomst = nu");
    assert.ok(Math.abs(Date.parse(rij.waarde_op) - (nu - 2 * 3600e3)) < 60_000, "waarde = moment van invoer");
    assert.ok(Number(rij.door_b) > 0, "waarden op naam van Operator D");
  });

  test("zonder koppen (oudere invoerschermen) blijft alles zoals het was", async () => {
    const token = await login("operator.c", "PC-01");
    const nr = "B-2026-8002";
    await bestaandeBatch(nr);
    const start = await verzoek("POST", "/registraties", token, { stapcode: "PS1", batchnummer: nr });
    assert.equal(start.status, 201);
    assert.equal(start.body.operator, "Operator C");
    assert.ok(Math.abs(Date.parse(start.body.gestart_op) - Date.now()) < 60_000);
  });

  test("een ongeldige operatorkop wordt geweigerd", async () => {
    const token = await login("operator.c", "PC-01");
    const nr = "B-2026-8003";
    await bestaandeBatch(nr);
    const start = await metKoppen("POST", "/registraties", token, { "x-batchgui-operator": "geen-uuid" }, { stapcode: "PS1", batchnummer: nr });
    assert.equal(start.status, 403);
  });

  test("startpagina: inloggen zonder pc, dan met /auth/pc naar het invoerscherm (D54)", async () => {
    const zonderPc = await login("operator.a");
    const geen = await verzoek("POST", "/batches", zonderPc, { batchnummer: "B-2026-8030" });
    assert.equal(geen.status, 400, "zonder pc geen invoer");
    const [voorPc] = (await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam = 'operator.a' AND pc = 'PC-10' AND uitkomst = 'gelukt'")).rows;
    const r = await verzoek("POST", "/auth/pc", zonderPc, { pc: "PC-10" });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.operator.naam, "Operator A");
    const payload = (token: string) => JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString());
    const original = payload(zonderPc), bound = payload(r.body.token);
    assert.notEqual(bound.sessionProof, original.sessionProof);
    const context = async (proof: string) => (await beheerDb.query(
      "SELECT s.pc_id,p.naam,s.expires_at FROM fabriek.execution_session s LEFT JOIN fabriek.pc p ON p.id=s.pc_id WHERE s.proof_hash=public.digest($1,'sha256')", [proof])).rows[0];
    const oldContext = await context(original.sessionProof), newContext = await context(bound.sessionProof);
    assert.equal(oldContext.pc_id, null);
    assert.equal(newContext.pc_id, bound.pcId);
    assert.equal(newContext.naam, "PC-10");
    assert.deepEqual(newContext.expires_at, oldContext.expires_at);
    const direct = payload(await login("operator.a","PC-01"));
    assert.equal((await context(direct.sessionProof)).pc_id, direct.pcId);
    const switched = await verzoek("POST","/auth/pc",r.body.token,{pc:"PC-01"});
    assert.equal(switched.status,200);
    const switchedPayload = payload(switched.body.token);
    assert.equal((await context(switchedPayload.sessionProof)).naam,"PC-01");
    assert.equal((await context(bound.sessionProof)).naam,"PC-10");
    assert.deepEqual((await context(switchedPayload.sessionProof)).expires_at,oldContext.expires_at);
    const gesloten = await verzoek("POST", "/batches", r.body.token, { batchnummer: "B-2026-8030" });
    assert.equal(gesloten.status, 409, "invoer bereikt de server (pc gebonden); aanmaak zelf gesloten"); assert.match(gesloten.body.fout, /gesloten/);
    const [p] = (await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam = 'operator.a' AND pc = 'PC-10' AND uitkomst = 'gelukt'")).rows;
    assert.equal(p.n, voorPc.n, "werkstationbinding is geen wachtwoordlogin");
    assert.equal((await verzoek("POST", "/auth/pc", zonderPc, { pc: "PC-99" })).status, 400);
    // Kwaliteit mag ook (de lab-pc, #64), met een eigen naam voor de metingen; een planner niet.
    const kwPc = await verzoek("POST", "/auth/pc", await login("kwaliteit1"), { pc: "PC-10" });
    assert.equal(kwPc.status, 200);
    assert.equal(kwPc.body.operator.naam, "kwaliteit1");
    assert.equal((await verzoek("POST", "/auth/pc", await login("planner1"), { pc: "PC-10" })).status, 403, "alleen invoerrollen");
  });

  test("inlogscherm: testaccounts alleen in een testomgeving", async () => {
    const r = await app.inject({ method: "GET", url: "/auth/omgeving" });
    const b = JSON.parse(r.body);
    assert.equal(b.test, true);
    assert.ok(b.testaccounts.some((t: { naam: string }) => t.naam === "mes.operator"));
  });

  test("eerste inlog van een ploegleider zonder naam: maakt geen personeelsidentiteit aan (D99)", async () => {
    await beheerDb.query("INSERT INTO fabriek.gebruiker (gebruikersnaam, rol, wachtwoord_hash) VALUES ('ploegleider9', 'ploegleider', fabriek.wachtwoord_hash('demo'))");
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "ploegleider9", wachtwoord: "demo", pc: "PC-09" });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.operator, null);
    assert.equal(JSON.parse(Buffer.from(r.body.token.split(".")[1], "base64url").toString()).operatorId, undefined);
    assert.equal((await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id=o.gebruiker_id WHERE g.gebruikersnaam=\x27ploegleider9\x27")).rows[0].n, 0);
  });

  test("eigen account: naam ligt vast, andere identiteit ook na login geweigerd (D94)", async () => {
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "operator.a", wachtwoord: "demo", pc: "PC-08" });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.naamKiezen, false);
    assert.equal(r.body.operator.naam, "Operator A");
    const tokenA = r.body.token;
    assert.equal((await verzoek("GET", "/auth/operators", tokenA)).status, 404);
    assert.equal((await verzoek("POST", "/auth/operator", tokenA, { operatorId: randomUUID() })).status, 404);
    const nr = "B-2026-8020";
    await bestaandeBatch(nr);
    const start = await verzoek("POST", "/registraties", tokenA, { stapcode: "PS1", batchnummer: nr });
    assert.equal(start.body.operator, "Operator A");
    // Wachtrij met invoer van Operator B, die niet op PC-08 inlogde: geweigerd.
    const [opB] = (await beheerDb.query("SELECT id FROM fabriek.operator WHERE naam = 'Operator B'")).rows;
    const nr2 = "B-2026-8021";
    const fout = await metKoppen("POST", "/batches", tokenA, { "x-batchgui-operator": opB.id }, { batchnummer: nr2 });
    assert.equal(fout.status, 403, JSON.stringify(fout.body));

    // Een eerdere login geeft geen bevoegdheid namens een andere persoon.
    await login("operator.b", "PC-08");
    assert.equal((await metKoppen("POST", "/batches", tokenA, { "x-batchgui-operator": opB.id }, { batchnummer: nr2 })).status, 403);

  });
});

describe("Inloggen beveiligen (D45)", () => {
  test("hoofdletters in de gebruikersnaam tellen niet mee; het token krijgt de opgeslagen naam", async () => {
    const r = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "Kwaliteit1", wachtwoord: "demo" });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    const inhoud = JSON.parse(Buffer.from(r.body.token.split(".")[1], "base64url").toString());
    assert.equal(inhoud.naam, "kwaliteit1");
    const beheer = await login("beheerder1");
    const dubbel = await verzoek("POST", "/beheer/gebruikers", beheer, { gebruikersnaam: "KWALITEIT1", rol: "kwaliteit", wachtwoord: "geheim-123" });
    assert.equal(dubbel.status, 400, "nieuwe gebruikersnamen zijn altijd kleine letters");
  });

  test("na 5 foute wachtwoorden 1 minuut wachten, ook met het goede wachtwoord; pogingen vastgelegd", async () => {
    for (let i = 0; i < 5; i++) {
      assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "planner1", wachtwoord: "fout" })).status, 401);
    }
    const geblokt = await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "Planner1", wachtwoord: "demo" });
    assert.equal(geblokt.status, 429, JSON.stringify(geblokt.body));
    assert.match(geblokt.body.fout, /Wacht \d+ seconden/);
    const { rows } = await beheerDb.query(
      "SELECT uitkomst, count(*)::int AS n FROM fabriek.inlogpoging WHERE lower(gebruikersnaam) = 'planner1' AND uitkomst <> 'gelukt' GROUP BY uitkomst ORDER BY uitkomst");
    assert.deepEqual(rows, [{ uitkomst: "geblokkeerd", n: 1 }, { uitkomst: "mislukt", n: 5 }]);
    // Na een minuut mag het weer: zet de pogingen terug in de tijd.
    await beheerDb.query("ALTER TABLE fabriek.inlogpoging DISABLE TRIGGER inlogpoging_vast");
    await beheerDb.query("UPDATE fabriek.inlogpoging SET op = op - interval '2 minutes' WHERE lower(gebruikersnaam) = 'planner1'");
    await beheerDb.query("ALTER TABLE fabriek.inlogpoging ENABLE TRIGGER inlogpoging_vast");
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "planner1", wachtwoord: "demo" })).status, 200);
  });

  test("nieuwe wachtwoorden met bcrypt sterkte 11", async () => {
    const { rows } = await beheerDb.query("SELECT fabriek.wachtwoord_hash('x') AS h");
    assert.match(rows[0].h, /^\$2a\$11\$/);
  });

  test("pagina's krijgen beveiligingskoppen; de API-documentatie geen CSP", async () => {
    const start = await app.inject({ method: "GET", url: "/" });
    assert.match(String(start.headers["content-security-policy"]), /default-src 'self'/);
    assert.equal(start.headers["x-frame-options"], "DENY");
    assert.equal(start.headers["x-content-type-options"], "nosniff");
    const docs = await app.inject({ method: "GET", url: "/docs/" });
    assert.equal(docs.headers["content-security-policy"], undefined);
  });
});

describe("Velden importeren uit het Excel-sjabloon (D46)", () => {
  const basis = { soort: "overig", verplicht: true, op_certificaat: false, actief: true };
  test("proefronde wijzigt niets; met fouten wordt niets opgeslagen; daarna wel", async () => {
    const bh = await login("mes.engineer");
    const regels = [
      { regel: 2, stapcode: "PS3", code: "S3.1", naam: "Temperatuur menger", soort: "procesparameter", eenheid: "°C", verplicht: true,
        tolerantie: 3, tolerantie_soort: "absoluut", grens_min: 60, grens_max: 95, op_certificaat: false, actief: true },
      { regel: 3, stapcode: "ps3", code: null, naam: "Viscositeit", ...basis, eenheid: "mPa·s", grens_min: 100, grens_max: 400 },
      { regel: 4, stapcode: "PS3", code: null, naam: "Fout veld", ...basis, grens_min: 10, grens_max: 5 },
    ];
    const proef = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: true, regels });
    assert.equal(proef.status, 200, JSON.stringify(proef.body));
    assert.equal(proef.body.uitgevoerd, false);
    assert.equal(proef.body.fouten, 1);
    assert.equal(proef.body.regels[2].fout, "De ondergrens is hoger dan de bovengrens");
    assert.equal(proef.body.regels[0].actie, "wijzigen");
    assert.ok(proef.body.regels[0].wijzigingen.some((w: string) => w.startsWith("naam:")), JSON.stringify(proef.body.regels[0]));
    const voor = await beheerDb.query("SELECT naam FROM fabriek.veld WHERE code = 'S3.1'");
    assert.notEqual(voor.rows[0].naam, "Temperatuur menger", "met een fout blijft alles zoals het was");

    const goed = regels.slice(0, 2);
    const droog = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: false, regels: goed });
    assert.equal(droog.body.uitgevoerd, false);
    assert.equal(droog.body.nieuw, 1);
    assert.match(droog.body.regels[1].code, /^S3\.\d+$/);
    assert.equal((await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.veld WHERE naam = 'Viscositeit'")).rows[0].n, 0, "proefronde slaat niets op");

    const echt = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: true, regels: goed });
    assert.equal(echt.body.uitgevoerd, true, JSON.stringify(echt.body));
    assert.equal((await beheerDb.query("SELECT naam FROM fabriek.veld WHERE code = 'S3.1'")).rows[0].naam, "Temperatuur menger");
    const [v] = (await beheerDb.query("SELECT code, eenheid FROM fabriek.veld WHERE naam = 'Viscositeit'")).rows;
    assert.equal(v.code, droog.body.regels[1].code, "de proefronde toont de code die het veld echt krijgt");
    const log = await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.config_log WHERE tabel = 'veld' AND gewijzigd_door = 'mes.engineer' AND gewijzigd_op > now() - interval '1 minute'");
    assert.ok(log.rows[0].n >= 2, "wijzigingen staan in het logboek");

    const nogmaals = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: false, regels: [{ ...goed[0] }] });
    assert.equal(nogmaals.body.gelijk, 1, "ongewijzigd veld telt als gelijk");
  });

  test("soort en stap van een bestaand veld veranderen niet; onbekende code; alleen de Process Engineer", async () => {
    const bh = await login("mes.engineer");
    const r = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: false, regels: [
      { regel: 2, stapcode: "PS3", code: "S3.2", naam: "x", ...basis },
      { regel: 3, stapcode: "PS4", code: "S3.1", naam: "x", ...basis, soort: "procesparameter" },
      { regel: 4, stapcode: "PS3", code: "S3.99", naam: "x", ...basis },
      { regel: 5, stapcode: "PS99", code: null, naam: "x", ...basis },
    ] });
    assert.deepEqual(r.body.regels.map((x: any) => x.actie), ["fout", "fout", "fout", "fout"], JSON.stringify(r.body.regels));
    assert.match(r.body.regels[0].fout, /soort/);
    assert.match(r.body.regels[1].fout, /hoort bij PS3/);
    assert.match(r.body.regels[2].fout, /bestaat niet/);
    assert.match(r.body.regels[3].fout, /Onbekende stap/);
    const kw = await login("kwaliteit1");
    assert.equal((await verzoek("POST", "/beheer/velden/import", kw, { uitvoeren: false, regels: [] })).status, 403);
  });
});

describe("Startpagina en testaccounts (0.22.1)", () => {
  test("met testdata noemt de startpagina de testaccounts, zonder niet", async () => {
    const r = await app.inject({ method: "GET", url: "/" });
    assert.match(r.body, /Testomgeving met fictieve gegevens/);
    assert.match(r.body, /mes\.planner/);
    const echt = startpagina(false);
    assert.doesNotMatch(echt, /Testaccounts|demo|Testomgeving/);
  });

  test("Beheer > Server waarschuwt voor testaccounts met wachtwoord demo", async () => {
    const r = await verzoek("GET", "/beheer/server", await login("beheerder1"));
    assert.equal(r.status, 200);
    assert.ok(r.body.testaccounts.includes("mes.system"), JSON.stringify(r.body.testaccounts));
    assert.ok(["mes.operator.b", "mes.supervisor.b"].every((n) => r.body.testaccounts.includes(n)), "punt 2 (D209): ook de extra accounts: " + JSON.stringify(r.body.testaccounts));
    assert.ok(!r.body.waarschuwingen.some((w: { tekst: string }) => /testaccount/.test(w.tekst)), "geen waarschuwing: met testdata is dit normaal");
  });
});

describe("Decimalen per veld (0.23.0)", () => {
  test("instellen in Beheer, terug in de configuratie en in het sjabloon zonder kolom blijft hij staan", async () => {
    const bh = await login("mes.engineer");
    const r = await verzoek("PATCH", "/beheer/velden/S5.1", bh, { decimalen: 2 });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.decimalen, 2);
    assert.equal((await verzoek("PATCH", "/beheer/velden/S5.1", bh, { decimalen: 7 })).status, 400);
    const stappen = await verzoek("GET", "/config/stappen", bh);
    const v = stappen.body.flatMap((s: any) => s.velden).find((x: any) => x.code === "S5.1");
    assert.equal(v.decimalen, 2);
    const regel = { regel: 2, stapcode: "PS5", code: "S5.1", naam: v.naam, soort: v.soort, eenheid: v.eenheid, verplicht: v.verplicht,
      tolerantie: v.tolerantie, tolerantie_soort: v.tolerantie_soort, grens_min: v.grens_min, grens_max: v.grens_max, op_certificaat: !!v.op_certificaat, actief: v.actief };
    const zonder = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: false, regels: [regel] });
    assert.equal(zonder.body.regels[0].actie, "gelijk", "zonder kolom Decimalen verandert er niets");
    const met = await verzoek("POST", "/beheer/velden/import", bh, { uitvoeren: false, regels: [{ ...regel, decimalen: 1 }] });
    assert.deepEqual(met.body.regels[0].wijzigingen, ["decimalen: 2 → 1"]);
  });
});

describe("Een 0 blijft een 0 (0.23.0)", () => {
  test("setting 0 bij een meetwaarde en ondergrens 0 bij een veld worden niet leeg", async () => {
    const bh = await login("mes.engineer");
    const r = await verzoek("PATCH", "/beheer/velden/S6.1", bh, { grens_min: 0 });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(Number(r.body.grens_min), 0);
    const leeg = await verzoek("PATCH", "/beheer/velden/S6.1", bh, { grens_min: null });
    assert.equal(leeg.body.grens_min, null, "null blijft null");
    const token = await login("operator.c", "PC-01");
    const nr = "B-2026-8010";
    await bestaandeBatch(nr);
    const start = await verzoek("POST", "/registraties", token, { stapcode: "PS1", batchnummer: nr });
    const w = await verzoek("POST", `/registraties/${start.body.id}/waarden`, token, {
      waarden: [{ id: randomUUID(), veldcode: "S1.1", setting: 0, gemeten: 0 }] });
    assert.equal(w.status, 200, JSON.stringify(w.body));
    const { rows } = await beheerDb.query("SELECT setting::float AS s, gemeten::float AS g FROM fabriek.waarde w JOIN fabriek.veld v ON v.id = w.veld_id WHERE v.code = 'S1.1' AND w.stapregistratie_id = $1", [start.body.id]);
    assert.deepEqual(rows[0], { s: 0, g: 0 });
  });
});

describe("Pilotoverzicht (#77, D66)", () => {
  test("geweigerde invoer van een pc wordt vastgelegd, niet-ingelogd en lezen niet", async () => {
    const token = await login("operator.c", "PC-02");
    const voor = Number((await beheerDb.query("SELECT count(*) FROM fabriek.geweigerde_invoer")).rows[0].count);
    const fout = await verzoek("POST", "/registraties", token, { stapcode: "PS1", batchnummer: "B-2026-9999" });
    assert.ok(fout.status >= 400 && fout.status < 500, JSON.stringify(fout.body));
    assert.equal((await verzoek("POST", "/registraties", undefined, { stapcode: "PS1", batchnummer: "B-2026-9999" })).status, 401);
    assert.equal((await verzoek("GET", "/registraties/00000000-0000-0000-0000-000000000000", token)).status >= 400, true);
    assert.equal((await verzoek("POST", "/auth/login", undefined, { gebruikersnaam: "operator", wachtwoord: "fout", pc: "PC-02" })).status, 401);
    const { rows } = await beheerDb.query(`SELECT x.*, pc.naam AS pc, o.naam AS operator FROM fabriek.geweigerde_invoer x
      LEFT JOIN fabriek.pc ON pc.id = x.pc_id LEFT JOIN fabriek.operator o ON o.id = x.operator_id ORDER BY x.id DESC`);
    assert.equal(rows.length, voor + 1, "alleen de geweigerde invoer met een pc, niet niet-ingelogd, lezen of inloggen");
    assert.deepEqual([rows[0].pc, rows[0].operator, rows[0].pad, rows[0].stapcode, rows[0].batchnummer, rows[0].status],
      ["PC-02", "Operator C", "/registraties", "PS1", "B-2026-9999", fout.status]);
    assert.equal(rows[0].fout, fout.body.fout);
  });

  test("pilotrapportage en instellingen uitgesteld; instellingen blijven intact", async () => {
    const voor = (await beheerDb.query("SELECT sleutel,waarde FROM fabriek.instelling ORDER BY sleutel")).rows;
    for (const name of ["productiemanager1","mes.system","planner1"]) {
      const token = await login(name);
      assert.equal((await verzoek("GET", "/pilot", token)).status,403);
      assert.equal((await verzoek("PUT", "/pilot/instellingen", token, { pilot_start: null, te_laat_minuten: 90 })).status,403);
    }
    assert.deepEqual((await beheerDb.query("SELECT sleutel,waarde FROM fabriek.instelling ORDER BY sleutel")).rows,voor);
  });
});

 test("sessiegeneratie: oude tokens herleven niet na wijziging of deactivatie", async () => {
  await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('session.test','operator',fabriek.wachtwoord_hash('demo'))");
  await beheerDb.query("INSERT INTO fabriek.operator(naam,gebruiker_id) SELECT 'session.test',id FROM fabriek.gebruiker WHERE gebruikersnaam='session.test'");
  await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,'operator' FROM fabriek.gebruiker WHERE gebruikersnaam='session.test'");
  const old = await login("session.test");
  const changed = await verzoek("POST","/auth/wachtwoord",old,{huidig:"demo",nieuw:"session-new-password"});
  assert.equal(changed.status,200);
  assert.equal((await verzoek("POST","/auth/pc",old,{pc:"PC-01"})).status,401);
  assert.equal((await verzoek("POST","/auth/pc",changed.body.token,{pc:"PC-01"})).status,200);
  await beheerDb.query("UPDATE fabriek.gebruiker SET actief=false WHERE gebruikersnaam='session.test'");
  await beheerDb.query("UPDATE fabriek.gebruiker SET actief=true WHERE gebruikersnaam='session.test'");
  assert.equal((await verzoek("POST","/auth/pc",changed.body.token,{pc:"PC-01"})).status,401);
});

describe("#109 materiaal-API", () => {
  test("persoonlijke toegang, actuele grants en onveranderlijke revisies", async () => {
    const engineer = await login("mes.engineer");
    const operator = await login("mes.operator");
    const system = await login("mes.system");
    const approver = await login("mes.eng.approver");
    const legacy = await login("analist1");
    const base = "/materials/";
    const payload = { code:"API-MAT",name:"Fictief",material_class_id:null,unit:"kg",product_id:null,raw_material_id:null };
    assert.equal((await verzoek("GET",base)).status,401);
    for (const token of [operator,system,approver,legacy]) {
      assert.equal((await verzoek("GET",base,token)).status,403);
      assert.equal((await verzoek("POST",base+"definitions",token,payload)).status,403);
    }
    assert.equal((await verzoek("POST",base+"definitions",engineer,{...payload,created_by:randomUUID()})).status,400);
    assert.equal((await verzoek("POST",base+"definitions",engineer,{...payload,name:"   "})).status,400);
    const klasse = await verzoek("POST",base+"classes",engineer,{code:"API-MAT-C",name:"Fictieve klasse"});
    assert.equal(klasse.status,201,JSON.stringify(klasse.body));
    const created = await verzoek("POST",base+"definitions",engineer,{...payload,material_class_id:klasse.body.id});
    assert.equal(created.status,201,JSON.stringify(created.body));
    const url = base+"definitions/"+created.body.id+"/versions";
    const change = {expected_revision:1,name:"Fictief 2",material_class_id:klasse.body.id,unit:"kg"};
    assert.equal((await verzoek("POST",url,engineer,change)).status,201);
    assert.equal((await verzoek("POST",url,engineer,change)).status,409);
    assert.equal((await verzoek("POST",base+"definitions",engineer,payload)).status,409);
    assert.equal((await verzoek("POST",base+"definitions",engineer,{...payload,code:"API-MAT-BAD",material_class_id:randomUUID()})).status,422);
    const result = await verzoek("GET",base,engineer);
    assert.equal(result.status,200,JSON.stringify(result.body));
    const versions = result.body.versions.filter((v:any)=>v.material_definition_id===created.body.id);
    assert.deepEqual(versions.map((v:any)=>v.revision),[1,2]);
    const {rows:[actor]} = await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.engineer'");
    assert.ok(versions.every((v:any)=>v.created_by===actor.id));
    assert.ok(!result.body.definitions.some((d:any)=>d.code==="API-MAT-BAD"));
  });
  test("ingetrokken grant blokkeert een nog geldig token", async () => {
    const naam = "mes.material.revoked";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[g]} = await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,'process_engineer' FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam]);
    const token = await login(naam);
    assert.equal((await verzoek("GET","/materials/",token)).status,200);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[g.id]);
    assert.equal((await verzoek("GET","/materials/",token)).status,403);
    assert.equal((await verzoek("POST","/materials/classes",token,{code:"REVOKED",name:"Geweigerd"})).status,403);
  });
});

describe("#110 MBR-API", () => {
  test("productscope, revisies en persoonlijke conceptaudit", async () => {
    const engineer = await login("mes.engineer");
    const op = await login("mes.operator");
    const system = await login("mes.system");
    const { rows: products } = await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa = products.find(p=>p.code==="PRD-A").id;
    const pb = products.find(p=>p.code==="PRD-B").id;
    const naam = "mes.recipe.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]} = await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped = await login(naam);
    const base = "/recipes/";
    const listA = base+"?product_id="+pa;
    const listB = base+"?product_id="+pb;
    const payload = {product_id:pa,code:"API-MBR-A",name:"Fictief A",description:""};
    assert.equal((await verzoek("GET",listA)).status,401);
    for(const token of [op,system]) {
      assert.equal((await verzoek("GET",listA,token)).status,403);
      assert.equal((await verzoek("POST",base,token,payload)).status,403);
    }
    assert.equal((await verzoek("GET",listB,scoped)).status,403);
    assert.equal((await verzoek("POST",base,scoped,{...payload,product_id:pb})).status,403);
    const a = await verzoek("POST",base,scoped,payload);
    assert.equal(a.status,201,JSON.stringify(a.body));
    const b = await verzoek("POST",base,engineer,{...payload,product_id:pb,code:"API-MBR-B"});
    assert.equal(b.status,201,JSON.stringify(b.body));
    assert.equal((await verzoek("POST",base,scoped,payload)).status,409);
    assert.equal((await verzoek("POST",base,scoped,{...payload,created_by:randomUUID()})).status,400);
    const next = {expected_revision:1,name:"Fictief A2",description:""};
    assert.equal((await verzoek("POST",base+b.body.id+"/versions",scoped,next)).status,403);
    const version = await verzoek("POST",base+a.body.id+"/versions",scoped,next);
    assert.equal(version.status,201,JSON.stringify(version.body));
    assert.equal((await verzoek("POST",base+a.body.id+"/versions",scoped,next)).status,409);
    const target = base+"versions/"+version.body.id;
    const edit = {expected_change_no:0,name:"Fictief gewijzigd",description:"Test"};
    const edited = await verzoek("PATCH",target,scoped,edit);
    assert.equal(edited.status,200,JSON.stringify(edited.body));
    assert.equal(edited.body.change_no,1);
    assert.equal((await verzoek("PATCH",target,scoped,edit)).status,409);
    const other = await verzoek("GET",listB,engineer);
    assert.equal(other.status,200,JSON.stringify(other.body));
    const otherVersion = other.body.find((x:any)=>x.id===b.body.id).versions[0].id;
    assert.equal((await verzoek("PATCH",base+"versions/"+otherVersion,scoped,edit)).status,403);
    const listing = await verzoek("GET",listA,scoped);
    assert.equal(listing.status,200,JSON.stringify(listing.body));
    const versions = listing.body.find((x:any)=>x.id===a.body.id).versions;
    assert.deepEqual(versions.map((x:any)=>[x.revision,x.name,x.change_no]),[[1,"Fictief A",0],[2,"Fictief gewijzigd",1]]);
    const {rows:[audit]} = await beheerDb.query("SELECT l.actor_origin,g.gebruikersnaam,l.oud,l.nieuw FROM fabriek.config_log l JOIN fabriek.gebruiker g ON g.id=l.actor_user_id WHERE l.tabel='master_recipe_version' AND l.record_id=$1 AND l.actie='UPDATE'",[version.body.id]);
    assert.equal(audit.actor_origin,"personal");
    assert.equal(audit.gebruikersnaam,naam);
    assert.equal(audit.oud.name,"Fictief A2");
    assert.equal(audit.nieuw.name,"Fictief gewijzigd");
    // W46-02-I: kopie als volgende revisie of als nieuw recept, met herkomst in de lijst.
    const source = versions[0].id;
    const copy = (id:string) => base+"versions/"+id+"/copy";
    const asRevision = {expected_change_no:0,expected_revision:2,name:"Kopie A",description:""};
    const asRecipe = {expected_change_no:0,new_code:"API-MBR-KOPIE",name:"Kopie nieuw",description:""};
    assert.equal((await verzoek("POST",copy(source),scoped,{...asRevision,new_code:"X"})).status,400);
    assert.equal((await verzoek("POST",copy(source),scoped,{...asRevision,expected_change_no:5})).status,409);
    assert.equal((await verzoek("POST",copy(otherVersion),scoped,asRecipe)).status,403);
    assert.equal((await verzoek("POST",copy(source),op,asRecipe)).status,403);
    const copiedRevision = await verzoek("POST",copy(source),scoped,asRevision);
    assert.equal(copiedRevision.status,201,JSON.stringify(copiedRevision.body));
    assert.equal(copiedRevision.body.recipe_id,a.body.id);
    assert.equal((await verzoek("POST",copy(source),scoped,asRevision)).status,409);
    const copiedRecipe = await verzoek("POST",copy(source),scoped,asRecipe);
    assert.equal(copiedRecipe.status,201,JSON.stringify(copiedRecipe.body));
    assert.notEqual(copiedRecipe.body.recipe_id,a.body.id);
    const afterCopy = (await verzoek("GET",listA,scoped)).body;
    const origin = {code:"API-MBR-A",revision:1,change_no:0};
    assert.deepEqual(afterCopy.find((x:any)=>x.id===a.body.id).versions.map((x:any)=>[x.revision,x.lifecycle_status,x.copied_from??null]),
      [[1,"draft",null],[2,"draft",null],[3,"draft",origin]]);
    assert.deepEqual(afterCopy.find((x:any)=>x.code==="API-MBR-KOPIE").versions.map((x:any)=>[x.revision,x.name,x.copied_from]),
      [[1,"Kopie nieuw",origin]]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("PATCH",target,scoped,{...edit,expected_change_no:1})).status,403);
  });
});

describe("#103/110 procedure-API", () => {
  test("versiegebonden boom, productscope, audit en gezamenlijke teller", async () => {
    const engineer = await login("mes.engineer");
    const op = await login("mes.operator");
    const system = await login("mes.system");
    const {rows:products} = await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa = products.find(p=>p.code==="PRD-A").id;
    const pb = products.find(p=>p.code==="PRD-B").id;
    const naam = "mes.procedure.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]} = await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped = await login(naam);
    const make = async (product_id:string,code:string) => {
      const made = await verzoek("POST","/recipes/",engineer,{product_id,code,name:code,description:""});
      assert.equal(made.status,201,JSON.stringify(made.body));
      const list = await verzoek("GET","/recipes/?product_id="+product_id,engineer);
      assert.equal(list.status,200,JSON.stringify(list.body));
      return list.body.find((r:any)=>r.id===made.body.id).versions[0].id as string;
    };
    const version = await make(pa,"API-PROC-A");
    const other = await make(pb,"API-PROC-B");
    const base = "/recipes/versions/"+version+"/procedure";
    const otherBase = "/recipes/versions/"+other+"/procedure";
    const body = (expected_change_no:number,parent_id:string|null,kind:string,code:string,position:number,required=true) =>
      ({expected_change_no,parent_id,kind,code,name:code,position,required});
    const add = async (n:number,parent:string|null,kind:string,code:string,pos:number,required=true) => {
      const r = await verzoek("POST",base+"/elements",scoped,body(n,parent,kind,code,pos,required));
      assert.equal(r.status,201,JSON.stringify(r.body));
      assert.equal(r.body.change_no,n+1);
      return r.body.id as string;
    };
    assert.equal((await verzoek("GET",base)).status,401);
    for (const token of [op,system]) {
      assert.equal((await verzoek("GET",base,token)).status,403);
      assert.equal((await verzoek("POST",base+"/elements",token,body(0,null,"procedure","NO",1))).status,403);
    }
    assert.equal((await verzoek("GET",otherBase,scoped)).status,403);
    assert.equal((await verzoek("POST",otherBase+"/elements",scoped,body(0,null,"procedure","NO",1))).status,403);
    assert.equal((await verzoek("POST",base+"/elements",scoped,{...body(0,null,"procedure","NO",1),parent_kind:"procedure"})).status,400);
    const root = await add(0,null,"procedure","ROOT",1);
    const up = await add(1,root,"unit_procedure","UP",1);
    const operation = await add(2,up,"operation","OP",1);
    const first = await add(3,operation,"phase","P1",1);
    const second = await add(4,operation,"phase","P2",2,false);
    assert.equal((await verzoek("PATCH","/recipes/versions/"+version,scoped,{expected_change_no:0,name:"Oud",description:""})).status,409);
    const edge = await verzoek("POST",base+"/dependencies",scoped,{expected_change_no:5,predecessor_id:first,successor_id:second});
    assert.equal(edge.status,201,JSON.stringify(edge.body));
    assert.equal(edge.body.change_no,6);
    assert.equal((await verzoek("POST",base+"/dependencies",scoped,{expected_change_no:6,predecessor_id:second,successor_id:first})).status,422);
    assert.equal((await verzoek("DELETE",base+"/elements/"+first+"?expected_change_no=6",scoped)).status,422);
    assert.equal((await verzoek("PATCH",base+"/elements/"+second,scoped,body(5,operation,"phase","OLD",2))).status,409);
    const changed = await verzoek("PATCH",base+"/elements/"+second,scoped,body(6,operation,"phase","P2-EDIT",2,false));
    assert.equal(changed.status,200,JSON.stringify(changed.body));
    assert.equal(changed.body.id,second);
    assert.equal(changed.body.change_no,7);
    const delEdge = await verzoek("DELETE",base+"/dependencies/"+edge.body.id+"?expected_change_no=7",scoped);
    assert.equal(delEdge.status,200,JSON.stringify(delEdge.body));
    assert.equal(delEdge.body.change_no,8);
    const del = await verzoek("DELETE",base+"/elements/"+second+"?expected_change_no=8",scoped);
    assert.equal(del.status,200,JSON.stringify(del.body));
    assert.equal(del.body.change_no,9);
    const list = await verzoek("GET",base,scoped);
    assert.equal(list.status,200,JSON.stringify(list.body));
    assert.equal(list.body.change_no,9);
    assert.equal(list.body.elements.length,4);
    assert.deepEqual(list.body.dependencies,[]);
    const {rows:[audit]} = await beheerDb.query("SELECT l.actor_origin,g.gebruikersnaam,l.oud,l.nieuw FROM fabriek.config_log l JOIN fabriek.gebruiker g ON g.id=l.actor_user_id WHERE l.tabel='recipe_procedural_element' AND l.record_id=$1 AND l.actie='DELETE'",[second]);
    assert.equal(audit.actor_origin,"personal");
    assert.equal(audit.gebruikersnaam,naam);
    assert.equal(audit.oud.code,"P2-EDIT");
    assert.equal(audit.nieuw,null);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET",base,scoped)).status,403);
    assert.equal((await verzoek("DELETE",base+"/elements/"+first+"?expected_change_no=9",scoped)).status,403);
  });
});

describe("#114 middelenbeheer en scopemapping API", () => {
  test("persoonlijke catalogus, scope, functiescheiding en intrekking", async () => {
    const prefix="mes.resources.";
    for (const [name,role,area] of [
      ["manager","resource_catalog_manager",null],
      ["scoped","resource_catalog_manager","API-AREA"],
      ["mapper","resource_scope_administrator",null],
    ] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,area_code) SELECT id,$2,$3 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role,area]);
    }
    const manager=await login(prefix+"manager"), scoped=await login(prefix+"scoped"), mapper=await login(prefix+"mapper");
    const operator=await login("mes.operator");
    const get=async(path:string,token:string,status=200)=>{
      const r=await verzoek("GET",path,token);assert.equal(r.status,status,JSON.stringify(r.body));return r.body;
    };
    const post=async(path:string,token:string,body:object,status=201)=>{
      const r=await verzoek("POST",path,token,body);assert.equal(r.status,status,JSON.stringify(r.body));return r.body.id as string;
    };
    assert.equal((await verzoek("GET","/resources/")).status,401);
    await get("/resources/",operator,403);
    await get("/resources/",mapper,403);
    await get("/resources/scopes",manager,403);
    await get("/resources/",scoped,403);
    assert.equal((await get("/auth/permissions",scoped)).resourceCatalog,false);
    const root=await post("/resources/hierarchy",manager,{code:"API-ENT",name:"Enterprise",level:"enterprise",parent_id:null});
    const site=await post("/resources/hierarchy",manager,{code:"API-SITE",name:"Site",level:"site",parent_id:root});
    const area=await post("/resources/hierarchy",manager,{code:"API-AREA",name:"Area",level:"area",parent_id:site});
    const other=await post("/resources/hierarchy",manager,{code:"API-OTHER",name:"Other area",level:"area",parent_id:site});
    const e=await post("/resources/equipment",manager,{code:"API-E1",name:"Middel",hierarchy_id:area});
    const e2=await post("/resources/equipment",manager,{code:"API-E2",name:"Ander middel",hierarchy_id:other});
    await post("/resources/scopes/areas",manager,{area_code:"API-AREA",hierarchy_id:area},403);
    await post("/resources/scopes/areas",mapper,{area_code:"API-AREA",hierarchy_id:area});
    const p=await get("/auth/permissions",scoped);
    assert.equal(p.resourceCatalog,true);
    assert.ok(!p.global.includes("resource.catalog.manage"));
    const c=await get("/resources/",scoped);
    assert.equal(c.global,false);
    assert.deepEqual(c.equipment.map((x:any)=>x.id),[e]);
    assert.deepEqual(c.hierarchy.map((x:any)=>x.id),[area]);
    const cls=await post("/resources/classes",manager,{code:"API-CLASS",name:"Klasse"});
    await post("/resources/classes",scoped,{code:"API-DENIED",name:"Geen"},403);
    await post("/resources/class-assignments",scoped,{equipment_id:e,equipment_class_id:cls});
    await post("/resources/class-assignments",scoped,{equipment_id:e2,equipment_class_id:cls},403);
    const asset=await post("/resources/assets",manager,{code:"API-ASSET",name:"Asset"});
    const assignment=await post("/resources/asset-assignments",manager,{equipment_id:e,physical_asset_id:asset,valid_from:"2026-01-01T00:00:00Z"});
    await post("/resources/asset-assignments",manager,{equipment_id:e2,physical_asset_id:asset,valid_from:"2026-01-02T00:00:00Z"},409);
    await post("/resources/asset-assignments/"+assignment+"/close",scoped,{valid_until:"2026-01-02T00:00:00Z"},200);
    await post("/resources/asset-assignments/"+assignment+"/close",scoped,{valid_until:"2026-01-03T00:00:00Z"},409);
    const rename={expected_change_no:0,name:"Nieuwe naam"};
    assert.equal((await verzoek("PATCH","/resources/equipment/"+e,scoped,rename)).status,200);
    assert.equal((await verzoek("PATCH","/resources/equipment/"+e,scoped,rename)).status,409);
    assert.equal((await verzoek("PATCH","/resources/equipment/"+e2,scoped,rename)).status,403);
    await post("/resources/classes",manager,{code:"API-UNKNOWN",name:"Geen",actor_id:randomUUID()},400);
    const security=await get("/resources/scopes",mapper);
    assert.deepEqual(Object.keys(security).sort(),["area_scopes","areas","equipment","equipment_scopes"]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1)",[prefix+"scoped"]);
    assert.equal((await get("/auth/permissions",scoped)).resourceCatalog,false);
    await get("/resources/",scoped,403);
  });
});

describe("#141 eenhedencatalogus en materiaal-eenheidsAPI", () => {
  test("exacte conversierevisies, persoonlijke scope en onveranderlijke materiaalversies", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id;
    const pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.units.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped=await login(naam);
    const dim={length_exp:0,mass_exp:1,time_exp:0,current_exp:0,temperature_exp:0,amount_exp:0,luminous_exp:0};
    assert.equal((await verzoek("GET","/units/")).status,401);
    assert.equal((await verzoek("GET","/units/",operator)).status,403);
    assert.equal((await verzoek("POST","/units/dimensions",scoped,dim)).status,403);
    const post=async (path:string,body:object) => {
      const res=await verzoek("POST",path,engineer,body);
      assert.equal(res.status,201,JSON.stringify(res.body));
      return res.body.id as string;
    };
    const d=await post("/units/dimensions",dim);
    const k=await post("/units/quantity-kinds",{dimension_id:d,code:"API-MASS",name:"Massa",value_semantics:"ratio"});
    const kg=await post("/units/units",{quantity_kind_id:k,code:"API-KG",symbol:"kg",name:"Kilogram"});
    const g=await post("/units/units",{quantity_kind_id:k,code:"API-G",symbol:"g",name:"Gram"});
    const factors={factor_numerator:"1000",factor_denominator:"1",additive_offset:"0",source_reference:"Fictieve bron"};
    const c=await post("/units/conversions",{from_unit_id:kg,to_unit_id:g,...factors});
    const revision="/units/conversions/"+c+"/versions";
    const precise="9007199254740993";
    await post(revision,{expected_revision:1,...factors,factor_numerator:precise});
    assert.equal((await verzoek("POST",revision,engineer,{expected_revision:1,...factors})).status,409);
    assert.equal((await verzoek("POST",revision,engineer,{expected_revision:2,...factors,factor_denominator:"0"})).status,422);
    assert.equal((await verzoek("GET","/units/",scoped)).status,403);
    assert.equal((await verzoek("GET","/units/for-product/"+pb,scoped)).status,403);
    const data=await verzoek("GET","/units/for-product/"+pa,scoped);
    assert.equal(data.status,200,JSON.stringify(data.body));
    assert.deepEqual(data.body.versions.filter((v:any)=>v.conversion_id===c).map((v:any)=>v.factor_numerator),["1000",precise]);
    const mat=await post("/materials/definitions/with-unit",{code:"API-MAT-UNIT",name:"Fictief",material_class_id:null,measurement_unit_id:kg,product_id:null,raw_material_id:null});
    await post("/materials/definitions/"+mat+"/versions/with-unit",{expected_revision:1,name:"Fictief 2",material_class_id:null,measurement_unit_id:g});
    assert.equal((await verzoek("POST","/materials/definitions/"+mat+"/versions",engineer,{expected_revision:2,name:"Fictief 3",material_class_id:null,unit:"kg"})).status,422);
    const mats=await verzoek("GET","/materials/",engineer);
    assert.equal(mats.status,200,JSON.stringify(mats.body));
    assert.deepEqual(mats.body.versions.filter((v:any)=>v.material_definition_id===mat).map((v:any)=>[v.revision,v.unit,v.measurement_unit_id]),[[1,"kg",kg],[2,"g",g]]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET","/units/for-product/"+pa,scoped)).status,403);
  });
});

describe("#111 receptinhoud-API", () => {
  test("persoonlijke productscope, exacte hoeveelheden, gezamenlijke teller en gecontroleerde mutaties", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id;
    const pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.content.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped=await login(naam);
    const make=async (product_id:string,code:string) => {
      const r=await verzoek("POST","/recipes/",engineer,{product_id,code,name:code,description:""});
      assert.equal(r.status,201,JSON.stringify(r.body));
      const list=await verzoek("GET","/recipes/?product_id="+product_id,engineer);
      assert.equal(list.status,200,JSON.stringify(list.body));
      return list.body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    };
    const v=await make(pa,"API-CONTENT-A");
    const other=await make(pb,"API-CONTENT-B");
    const base="/recipes/versions/"+v+"/content";
    const otherBase="/recipes/versions/"+other+"/content";
    const root=await verzoek("POST","/recipes/versions/"+v+"/procedure/elements",scoped,{expected_change_no:0,parent_id:null,kind:"procedure",code:"ROOT",name:"Root",position:1,required:true});
    assert.equal(root.status,201,JSON.stringify(root.body));
    const {rows:[mv]}=await beheerDb.query("WITH m AS (INSERT INTO fabriek.material_definition(code) VALUES ('API-CONTENT-MAT') RETURNING id) INSERT INTO fabriek.material_definition_version(material_definition_id,revision,name,unit,created_by) SELECT m.id,1,'Fictief','kg',g.id FROM m CROSS JOIN fabriek.gebruiker g WHERE g.gebruikersnaam='mes.engineer' RETURNING id");
    const parameter={expected_change_no:1,procedural_element_id:root.body.id,code:"TEMP",name:"Temperatuur",data_type:"decimal",unit:"degC",frequency:"per batch",required:true,responsible_activity:"productie",critical:true,measurement_unit_id:null};
    assert.equal((await verzoek("GET",base)).status,401);
    assert.equal((await verzoek("GET",base,operator)).status,403);
    assert.equal((await verzoek("GET",otherBase,scoped)).status,403);
    assert.equal((await verzoek("POST",otherBase+"/parameters",scoped,parameter)).status,403);
    assert.equal((await verzoek("POST",base+"/parameters",scoped,{...parameter,created_by:randomUUID()})).status,400);
    const add=async (path:string,body:object) => {
      const res=await verzoek("POST",base+"/"+path,scoped,body);
      assert.equal(res.status,201,JSON.stringify(res.body));
      return res.body;
    };
    const p=await add("parameters",parameter);
    const precise="9007199254740993.125";
    const limit={expected_change_no:2,parameter_id:p.id,data_type:"decimal",category:"target",target_value:precise,lower_value:null,upper_value:null,scaling:"fixed"};
    const l=await add("parameter-limits",limit);
    const f=await add("formulas",{expected_change_no:3,reference_quantity:"1000.125",reference_unit:"kg",reference_unit_id:null});
    const m=await add("material-requirements",{expected_change_no:4,formula_id:f.id,procedural_element_id:root.body.id,material_version_id:mv.id,code:"INPUT",direction:"input",quantity:"600.125",unit:"kg",scaling:"linear",measurement_unit_id:null});
    const data=await verzoek("GET",base,scoped);
    assert.equal(data.status,200,JSON.stringify(data.body));
    assert.equal(data.body.change_no,5);
    assert.equal(data.body.parameter_limits[0].target_value,precise);
    assert.equal(data.body.formulas[0].reference_quantity,"1000.125");
    assert.equal(data.body.material_requirements[0].quantity,"600.125");
    assert.equal((await verzoek("PATCH",base+"/parameter-limits/"+l.id,scoped,limit)).status,409);
    assert.equal((await verzoek("POST",base+"/parameter-limits",scoped,{...limit,expected_change_no:5,category:"process_limit",target_value:null,lower_value:"10",upper_value:"1"})).status,422);
    assert.equal((await verzoek("DELETE",base+"/parameters/"+p.id+"?expected_change_no=5",scoped)).status,422);
    const updated=await verzoek("PATCH",base+"/parameter-limits/"+l.id,scoped,{...limit,expected_change_no:5,target_value:"91.125"});
    assert.equal(updated.status,200,JSON.stringify(updated.body));
    assert.equal(updated.body.id,l.id);
    assert.equal(updated.body.change_no,6);
    let n=6;
    for(const [path,id] of [["material-requirements",m.id],["formulas",f.id],["parameter-limits",l.id],["parameters",p.id]]) {
      const deleted=await verzoek("DELETE",base+"/"+path+"/"+id+"?expected_change_no="+n,scoped);
      assert.equal(deleted.status,200,JSON.stringify(deleted.body));
      assert.equal(deleted.body.change_no,++n);
    }
    const final=await verzoek("GET",base,scoped);
    assert.equal(final.status,200,JSON.stringify(final.body));
    assert.equal(final.body.change_no,10);
    for(const key of ["parameters","parameter_limits","formulas","material_requirements"]) assert.deepEqual(final.body[key],[]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET",base,scoped)).status,403);
  });
});

describe("#111 receptvereisten-API", () => {
  test("persoonlijke productscope, zes vereisten, lotnorm, vertrouwde kwalificatie en exacte capaciteit", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id;
    const pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.requirements.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped=await login(naam);
    const make=async (product_id:string,code:string) => {
      const r=await verzoek("POST","/recipes/",engineer,{product_id,code,name:code,description:""});
      assert.equal(r.status,201,JSON.stringify(r.body));
      const list=await verzoek("GET","/recipes/?product_id="+product_id,engineer);
      assert.equal(list.status,200,JSON.stringify(list.body));
      return list.body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    };
    const v=await make(pa,"API-REQ-A");
    const compatible=await make(pa,"API-REQ-C");
    const other=await make(pb,"API-REQ-B");
    const prefix="/recipes/versions/"+v;
    const base=prefix+"/requirements";
    const root=await verzoek("POST",prefix+"/procedure/elements",scoped,{expected_change_no:0,parent_id:null,kind:"procedure",code:"ROOT",name:"Root",position:1,required:true});
    assert.equal(root.status,201,JSON.stringify(root.body));
    const parameter=await verzoek("POST",prefix+"/content/parameters",scoped,{expected_change_no:1,procedural_element_id:root.body.id,code:"Q",name:"Quality",data_type:"decimal",unit:"kg",frequency:"per batch",required:true,responsible_activity:"kwaliteit",critical:true,measurement_unit_id:null});
    assert.equal(parameter.status,201,JSON.stringify(parameter.body));
    const limit=await verzoek("POST",prefix+"/content/parameter-limits",scoped,{expected_change_no:2,parameter_id:parameter.body.id,data_type:"decimal",category:"specification_limit",target_value:null,lower_value:"1",upper_value:"2",scaling:"fixed"});
    assert.equal(limit.status,201,JSON.stringify(limit.body));
    await beheerDb.query("INSERT INTO fabriek.qualification(code,description) VALUES ('api_req_training','Fictieve training')");
    await beheerDb.query("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) ON CONFLICT DO NOTHING");
    const {rows:[dim]}=await beheerDb.query("SELECT id FROM fabriek.quantity_dimension WHERE length_exp=0 AND mass_exp=1 AND time_exp=0 AND current_exp=0 AND temperature_exp=0 AND amount_exp=0 AND luminous_exp=0");
    const {rows:[kind]}=await beheerDb.query("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'API-REQ-MASS','Massa','ratio') RETURNING id",[dim.id]);
    const {rows:[unit]}=await beheerDb.query("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API-REQ-KG','kg','Kilogram') RETURNING id",[kind.id]);
    assert.equal((await verzoek("GET",base)).status,401);
    assert.equal((await verzoek("GET",base,operator)).status,403);
    assert.equal((await verzoek("GET","/recipes/versions/"+other+"/requirements",scoped)).status,403);
    assert.equal((await verzoek("POST","/recipes/versions/"+other+"/requirements/lot-rules",scoped,{expected_change_no:0,nominal_batch_count:6,deviation_approval_required:true})).status,403);
    const add=async (path:string,body:object) => {
      const res=await verzoek("POST",base+"/"+path,scoped,body);
      assert.equal(res.status,201,JSON.stringify(res.body));
      return res.body;
    };
    const precise="9007199254740993.125";
    const eq=await add("equipment-requirements",{expected_change_no:3,procedural_element_id:root.body.id,code:"EQ",equipment_class_code:"MIXER",description:"Fictief",required_count:1,minimum_capacity:precise,capacity_unit_id:unit.id});
    const perBody={expected_change_no:4,procedural_element_id:root.body.id,code:"PERSON",qualification_code:"api_req_training",required_count:2};
    assert.equal((await verzoek("POST",base+"/personnel-requirements",scoped,{...perBody,qualification_description:"vervalst"})).status,400);
    const per=await add("personnel-requirements",perBody);
    const ins=await add("instructions",{expected_change_no:5,procedural_element_id:root.body.id,code:"I",position:1,instruction_text:"Fictief",confirmation_required:true});
    const spec=await add("specification-links",{expected_change_no:6,parameter_limit_id:limit.body.id,code:"S",description:"Fictieve eis"});
    const lotBody={expected_change_no:7,nominal_batch_count:6,deviation_approval_required:true};
    assert.equal((await verzoek("POST",base+"/lot-rules",scoped,{...lotBody,deviation_reason_required:false})).status,400);
    const lot=await add("lot-rules",lotBody);
    assert.equal((await verzoek("POST",base+"/compatibility-rules",scoped,{expected_change_no:8,other_recipe_version_id:other,reason:"Fictief"})).status,422);
    const comp=await add("compatibility-rules",{expected_change_no:8,other_recipe_version_id:compatible,reason:"Fictieve incompatibiliteit"});
    const data=await verzoek("GET",base,scoped);
    assert.equal(data.status,200,JSON.stringify(data.body));
    assert.equal(data.body.change_no,9);
    for(const key of ["equipment_requirements","personnel_requirements","instructions","specification_links","lot_rules","compatibility_rules"]) assert.equal(data.body[key].length,1);
    assert.equal(data.body.equipment_requirements[0].minimum_capacity,precise);
    assert.equal(data.body.personnel_requirements[0].qualification_description,"Fictieve training");
    assert.equal(data.body.lot_rules[0].deviation_reason_required,true);
    assert.equal((await verzoek("PATCH",base+"/lot-rules/"+lot.id,scoped,lotBody)).status,409);
    assert.equal((await verzoek("PATCH",base+"/lot-rules/"+lot.id,scoped,{...lotBody,expected_change_no:9,nominal_batch_count:51})).status,400);
    const changed=await verzoek("PATCH",base+"/lot-rules/"+lot.id,scoped,{...lotBody,expected_change_no:9,nominal_batch_count:8});
    assert.equal(changed.status,200,JSON.stringify(changed.body));
    assert.equal(changed.body.id,lot.id);
    assert.equal(changed.body.change_no,10);
    let n=10;
    for(const [path,id] of [["compatibility-rules",comp.id],["lot-rules",lot.id],["specification-links",spec.id],["instructions",ins.id],["personnel-requirements",per.id],["equipment-requirements",eq.id]]) {
      const deleted=await verzoek("DELETE",base+"/"+path+"/"+id+"?expected_change_no="+n,scoped);
      assert.equal(deleted.status,200,JSON.stringify(deleted.body));
      assert.equal(deleted.body.change_no,++n);
    }
    const final=await verzoek("GET",base,scoped);
    assert.equal(final.status,200,JSON.stringify(final.body));
    assert.equal(final.body.change_no,16);
    for(const key of ["equipment_requirements","personnel_requirements","instructions","specification_links","lot_rules","compatibility_rules"]) assert.deepEqual(final.body[key],[]);
    // #116.3d.4: explicit catalog identities, trusted units and personal scope.
    const {rows:[cls]}=await beheerDb.query("INSERT INTO fabriek.equipment_class(code,name) VALUES ('API-116-CLASS','Fictieve klasse') RETURNING id");
    const {rows:[prop]}=await beheerDb.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('API-116-CAP','Fictieve capaciteit',$1,$2) RETURNING id",[kind.id,unit.id]);
    const refs=await verzoek("GET","/recipes/references/"+pa,scoped);
    assert.equal(refs.status,200,JSON.stringify(refs.body));
    assert.ok(refs.body.equipment_classes.some((x:any)=>x.id===cls.id&&x.code==="API-116-CLASS"));
    assert.ok(refs.body.equipment_properties.some((x:any)=>x.id===prop.id&&x.measurement_unit_id===unit.id));
    const linked=base+"/linked-equipment-requirements";
    const payload={expected_change_no:16,procedural_element_id:root.body.id,code:"LINKED",equipment_class_id:cls.id,description:"Fictief",required_count:2,minimum_capacity:precise,capacity_property_definition_id:prop.id};
    assert.equal((await verzoek("POST",linked,operator,payload)).status,403);
    assert.equal((await verzoek("POST","/recipes/versions/"+other+"/requirements/linked-equipment-requirements",scoped,payload)).status,403);
    assert.equal((await verzoek("POST",linked,scoped,{...payload,capacity_unit_id:unit.id})).status,400);
    assert.equal((await verzoek("POST",linked,scoped,{...payload,equipment_class_id:randomUUID()})).status,422);
    assert.equal((await verzoek("POST",linked,scoped,{...payload,capacity_property_definition_id:null})).status,422);
    const created=await verzoek("POST",linked,scoped,payload);
    assert.equal(created.status,201,JSON.stringify(created.body));
    assert.equal(created.body.change_no,17);
    const read=await verzoek("GET",base,scoped);
    assert.equal(read.status,200,JSON.stringify(read.body));
    const record=read.body.equipment_requirements.find((x:any)=>x.id===created.body.id);
    assert.equal(record.equipment_class_id,cls.id);
    assert.equal(record.equipment_class_code,"API-116-CLASS");
    assert.equal(record.capacity_property_definition_id,prop.id);
    assert.equal(record.capacity_unit_id,unit.id);
    assert.equal(record.minimum_capacity,precise);
    assert.equal((await verzoek("PATCH",linked+"/"+created.body.id,scoped,payload)).status,409);
    const legacy={expected_change_no:17,procedural_element_id:root.body.id,code:"LINKED",equipment_class_code:"API-116-CLASS",description:"Fictief",required_count:2,minimum_capacity:precise,capacity_unit_id:unit.id};
    assert.equal((await verzoek("PATCH",base+"/equipment-requirements/"+created.body.id,scoped,legacy)).status,422);
    // #116.3e/0161: an existing capacity never silently changes unit.
    const {rows:[altUnit]}=await beheerDb.query("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API-116-ALT','g','Gram') RETURNING id",[kind.id]);
    const {rows:[altProp]}=await beheerDb.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('API-116-CAP-ALT','Fictieve capaciteit gram',$1,$2) RETURNING id",[kind.id,altUnit.id]);
    const unitSwitch=await verzoek("PATCH",linked+"/"+created.body.id,scoped,{...payload,expected_change_no:17,capacity_property_definition_id:altProp.id});
    assert.equal(unitSwitch.status,422,JSON.stringify(unitSwitch.body));
    const unchanged=(await verzoek("GET",base,scoped)).body;
    assert.equal(unchanged.change_no,17);
    assert.equal(unchanged.equipment_requirements.find((x:any)=>x.id===created.body.id).capacity_unit_id,unit.id);
    const revised=await verzoek("PATCH",linked+"/"+created.body.id,scoped,{...payload,expected_change_no:17,required_count:3});
    assert.equal(revised.status,200,JSON.stringify(revised.body));
    assert.equal(revised.body.change_no,18);
    assert.equal((await verzoek("DELETE",base+"/equipment-requirements/"+created.body.id+"?expected_change_no=18",scoped)).status,200);

    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET",base,scoped)).status,403);
  });
});

describe("#120.2 koppeling recept ↔ uitvoering API (D124/C2)", () => {
  test("receptfase aan processtap en parameter aan invoerveld, met momentopname, scope en weigeringen", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id, pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.binding.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[naam,pa]);
    const scoped=await login(naam);
    // Bestaande routestap van PRD-A; een nieuw fictief veld met eigen eenheid en een stap buiten de route.
    // Ook een product zonder eigen route (standaardroute via route()) moet koppelbaar zijn (correctie 0173).
    const {rows:[stap]}=await beheerDb.query("SELECT s.id,s.code FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",[pa]);
    const {rows:[buiten]}=await beheerDb.query("INSERT INTO fabriek.processtap(code,naam,volgorde,niveau,soort) VALUES ('API-B-X','Keuring buiten route',961,'batch','keuring') RETURNING id");
    const {rows:[veld]}=await beheerDb.query("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES ($1,'API-B-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1) RETURNING id",[stap.id]);
    const make=async (product_id:string,code:string) => {
      const r=await verzoek("POST","/recipes/",engineer,{product_id,code,name:code,description:""});
      assert.equal(r.status,201,JSON.stringify(r.body));
      const list=await verzoek("GET","/recipes/?product_id="+product_id,engineer);
      return list.body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    };
    const v=await make(pa,"API-BIND-A"), other=await make(pb,"API-BIND-B");
    const prefix="/recipes/versions/"+v;
    let n=0;
    const el=async (parent:string|null,kind:string,code:string) => {
      const r=await verzoek("POST",prefix+"/procedure/elements",scoped,{expected_change_no:n,parent_id:parent,kind,code,name:code,position:1,required:true});
      assert.equal(r.status,201,JSON.stringify(r.body)); n=r.body.change_no; return r.body.id as string;
    };
    const root=await el(null,"procedure","P"), up=await el(root,"unit_procedure","UP"), op=await el(up,"operation","OP"), ph=await el(op,"phase","PH");
    const par=await verzoek("POST",prefix+"/content/parameters",scoped,{expected_change_no:n,procedural_element_id:ph,code:"TEMP",name:"Temperatuur",data_type:"decimal",unit:"°C",frequency:"per batch",required:true,responsible_activity:"productie",critical:true,measurement_unit_id:null});
    assert.equal(par.status,201,JSON.stringify(par.body)); n=par.body.change_no;
    const base=prefix+"/execution-bindings";
    assert.equal((await verzoek("GET",base)).status,401);
    assert.equal((await verzoek("GET",base,operator)).status,403);
    assert.equal((await verzoek("GET","/recipes/versions/"+other+"/execution-bindings",scoped)).status,403);
    const leeg=await verzoek("GET",base,scoped);
    assert.equal(leeg.status,200,JSON.stringify(leeg.body));
    assert.deepEqual([leeg.body.step_bindings.length,leeg.body.parameter_bindings.length],[0,0]);
    assert.ok(leeg.body.route_steps.some((x:any)=>x.code===stap.code) && !leeg.body.route_steps.some((x:any)=>x.code==="API-B-X"));
    const vooraf=await verzoek("POST",base+"/parameters",scoped,{expected_change_no:n,parameter_id:par.body.id,veld_id:veld.id});
    assert.equal(vooraf.status,422); assert.match(vooraf.body.fout,/Koppel eerst/);
    const buitenRoute=await verzoek("POST",base+"/steps",scoped,{expected_change_no:n,procedural_element_id:ph,processtap_id:buiten.id});
    assert.equal(buitenRoute.status,422); assert.match(buitenRoute.body.fout,/route/);
    assert.equal((await verzoek("POST",base+"/steps",scoped,{expected_change_no:n,procedural_element_id:op,processtap_id:stap.id})).status,422);
    assert.equal((await verzoek("POST",base+"/steps",scoped,{expected_change_no:n,procedural_element_id:ph,processtap_id:stap.id,processtap_code:"VERVALST"})).status,400);
    assert.equal((await verzoek("POST",base+"/steps",scoped,{expected_change_no:n-1,procedural_element_id:ph,processtap_id:stap.id})).status,409);
    const sb=await verzoek("POST",base+"/steps",scoped,{expected_change_no:n,procedural_element_id:ph,processtap_id:stap.id});
    assert.equal(sb.status,201,JSON.stringify(sb.body)); n=sb.body.change_no;
    const pbd=await verzoek("POST",base+"/parameters",scoped,{expected_change_no:n,parameter_id:par.body.id,veld_id:veld.id});
    assert.equal(pbd.status,201,JSON.stringify(pbd.body)); n=pbd.body.change_no;
    const data=await verzoek("GET",base,scoped);
    assert.equal(data.body.change_no,n);
    assert.deepEqual(data.body.step_bindings.map((x:any)=>[x.element_code,x.processtap_code]),[["PH",stap.code]]);
    assert.deepEqual(data.body.parameter_bindings.map((x:any)=>[x.parameter_code,x.veld_code,x.veld_eenheid,x.veld_decimalen]),[["TEMP","API-B-TEMP","°C",1]]);
    const vast=await verzoek("DELETE",base+"/steps/"+sb.body.id+"?expected_change_no="+n,scoped);
    assert.equal(vast.status,422); assert.match(vast.body.fout,/Verwijder eerst/);
    const weg=await verzoek("DELETE",base+"/parameters/"+pbd.body.id+"?expected_change_no="+n,scoped);
    assert.equal(weg.status,200,JSON.stringify(weg.body)); n=weg.body.change_no;
    const weg2=await verzoek("DELETE",base+"/steps/"+sb.body.id+"?expected_change_no="+n,scoped);
    assert.equal(weg2.status,200,JSON.stringify(weg2.body));
    const {rows:[audit]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.config_log WHERE tabel IN ('recipe_step_binding','recipe_parameter_binding') AND actor_origin='personal' AND record_id IN ($1,$2)",[sb.body.id,pbd.body.id]);
    assert.equal(audit.n,4);
  });
});

describe("#141 schaalregel-API", () => {
  test("persoonlijke productscope, exacte constante, formulevalidatie en gedeelde teller", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id;
    const pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.scaling.scoped";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const scoped=await login(naam);
    const make=async (product_id:string,code:string) => {
      const r=await verzoek("POST","/recipes/",engineer,{product_id,code,name:code,description:""});
      assert.equal(r.status,201,JSON.stringify(r.body));
      const list=await verzoek("GET","/recipes/?product_id="+product_id,engineer);
      assert.equal(list.status,200,JSON.stringify(list.body));
      return list.body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    };
    const v=await make(pa,"API-SCALE-A");
    const other=await make(pb,"API-SCALE-B");
    const prefix="/recipes/versions/"+v;
    const base=prefix+"/scaling";
    await beheerDb.query("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) ON CONFLICT DO NOTHING");
    const {rows:[dim]}=await beheerDb.query("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)");
    const {rows:[kind]}=await beheerDb.query("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'API-SCALE-MASS','Massa','ratio') RETURNING id",[dim.id]);
    const {rows:[kg]}=await beheerDb.query("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API-SCALE-KG','kg','Kilogram') RETURNING id",[kind.id]);
    const {rows:[g]}=await beheerDb.query("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API-SCALE-G','g','Gram') RETURNING id",[kind.id]);
    const root=await verzoek("POST",prefix+"/procedure/elements",scoped,{expected_change_no:0,parent_id:null,kind:"procedure",code:"ROOT",name:"Root",position:1,required:true});
    assert.equal(root.status,201,JSON.stringify(root.body));
    const parameter=await verzoek("POST",prefix+"/content/parameters",scoped,{expected_change_no:1,procedural_element_id:root.body.id,code:"Q",name:"Massa",data_type:"decimal",unit:"kg",frequency:"per batch",required:true,responsible_activity:"productie",critical:true,measurement_unit_id:kg.id});
    assert.equal(parameter.status,201,JSON.stringify(parameter.body));
    const limit=await verzoek("POST",prefix+"/content/parameter-limits",scoped,{expected_change_no:2,parameter_id:parameter.body.id,data_type:"decimal",category:"target",target_value:"2",lower_value:null,upper_value:null,scaling:"fixed"});
    assert.equal(limit.status,201,JSON.stringify(limit.body));
    assert.equal((await verzoek("GET",base)).status,401);
    assert.equal((await verzoek("GET",base,operator)).status,403);
    assert.equal((await verzoek("GET","/recipes/versions/"+other+"/scaling",scoped)).status,403);
    const ruleBody={expected_change_no:3,code:"R",description:"Fictief",rule_kind:"nonlinear",output_unit_id:kg.id,source_reference:"Bron",applicability:"Test"};
    assert.equal((await verzoek("POST","/recipes/versions/"+other+"/scaling/rules",scoped,{...ruleBody,expected_change_no:0})).status,403);
    const add=async (path:string,body:object) => {
      const res=await verzoek("POST",base+"/"+path,scoped,body);
      assert.equal(res.status,201,JSON.stringify(res.body));
      return res.body;
    };
    const r=await add("rules",ruleBody);
    const precise="9007199254740993.125";
    const inputBody={expected_change_no:4,rule_id:r.id,code:"A",source_kind:"constant",parameter_id:null,equipment_property:null,constant_value:precise,unit_id:kg.id,conversion_version_id:null};
    const a=await add("inputs",inputBody);
    const b=await add("inputs",{...inputBody,expected_change_no:5,code:"B",unit_id:g.id});
    const binding=await add("bindings",{expected_change_no:6,rule_id:r.id,parameter_limit_id:limit.body.id,material_requirement_id:null});
    const expr=base+"/rules/"+r.id+"/expression";
    const token={op:"input",id:a.id};
    assert.equal((await verzoek("PUT",expr,scoped,{expected_change_no:7,tokens:[{op:"eval",script:"1+1"}]})).status,400);
    assert.equal((await verzoek("PUT",expr,scoped,{expected_change_no:7,tokens:[token,{op:"add"}]})).status,422);
    assert.equal((await verzoek("PUT",expr,scoped,{expected_change_no:7,tokens:[token,{op:"input",id:b.id},{op:"add"}]})).status,422);
    assert.equal((await verzoek("POST",base+"/inputs",scoped,{...inputBody,expected_change_no:7,code:"CYCLE",source_kind:"parameter",parameter_id:parameter.body.id,constant_value:null})).status,422);
    const saved=await verzoek("PUT",expr,scoped,{expected_change_no:7,tokens:[token,token,{op:"add"}]});
    assert.equal(saved.status,200,JSON.stringify(saved.body));
    assert.equal(saved.body.change_no,8);
    const data=await verzoek("GET",base,scoped);
    assert.equal(data.status,200,JSON.stringify(data.body));
    assert.equal(data.body.change_no,8);
    assert.equal(data.body.inputs.find((x:any)=>x.id===a.id).constant_value,precise);
    assert.equal(data.body.bindings[0].id,binding.id);
    assert.equal(data.body.expressions[0].grammar_version,1);
    assert.deepEqual(data.body.expressions[0].tokens,[token,token,{op:"add"}]);
    assert.equal((await verzoek("PUT",expr,scoped,{expected_change_no:7,tokens:[token]})).status,409);
    assert.equal((await verzoek("DELETE",base+"/inputs/"+a.id+"?expected_change_no=8",scoped)).status,422);
    const updated=await verzoek("PUT",expr,scoped,{expected_change_no:8,tokens:[token]});
    assert.equal(updated.status,200,JSON.stringify(updated.body));
    assert.equal(updated.body.id,saved.body.id);
    assert.equal(updated.body.change_no,9);
    const deletedExpr=await verzoek("DELETE",expr+"?expected_change_no=9",scoped);
    assert.equal(deletedExpr.status,200,JSON.stringify(deletedExpr.body));
    assert.equal(deletedExpr.body.change_no,10);
    let n=10;
    for(const [path,id] of [["bindings",binding.id],["inputs",a.id],["inputs",b.id],["rules",r.id]]) {
      const deleted=await verzoek("DELETE",base+"/"+path+"/"+id+"?expected_change_no="+n,scoped);
      assert.equal(deleted.status,200,JSON.stringify(deleted.body));
      assert.equal(deleted.body.change_no,++n);
    }
    const final=await verzoek("GET",base,scoped);
    assert.equal(final.status,200,JSON.stringify(final.body));
    assert.equal(final.body.change_no,14);
    for(const key of ["rules","inputs","bindings","expressions"]) assert.deepEqual(final.body[key],[]);
    // #116.3d.4b: explicit equipment source, derived unit and personal scope.
    const {rows:[prop]}=await beheerDb.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('API-116-SCALE','Fictieve schaalbron',$1,$2) RETURNING id",[kind.id,kg.id]);
    const linkedRule=await add("rules",{...ruleBody,expected_change_no:14,code:"R-LINKED",rule_kind:"equipment_dependent"});
    const linked=base+"/linked-equipment-inputs";
    const payload={expected_change_no:15,rule_id:linkedRule.id,code:"LINKED",equipment_property_definition_id:prop.id};
    assert.equal((await verzoek("POST",linked,operator,payload)).status,403);
    assert.equal((await verzoek("POST","/recipes/versions/"+other+"/scaling/linked-equipment-inputs",scoped,payload)).status,403);
    assert.equal((await verzoek("POST",linked,scoped,{...payload,unit_id:g.id})).status,400);
    assert.equal((await verzoek("POST",linked,scoped,{...payload,equipment_property_definition_id:randomUUID()})).status,422);
    const old=await add("inputs",{...inputBody,expected_change_no:15,rule_id:linkedRule.id,code:"LEGACY",source_kind:"equipment_property",equipment_property:"API-116-SCALE",constant_value:null});
    const oldRead=await verzoek("GET",base,scoped);
    assert.equal(oldRead.status,200,JSON.stringify(oldRead.body));
    assert.equal(oldRead.body.inputs.find((x:any)=>x.id===old.id).equipment_property_definition_id,null);
    const created=await verzoek("PATCH",linked+"/"+old.id,scoped,{...payload,expected_change_no:16});
    assert.equal(created.status,200,JSON.stringify(created.body));
    assert.equal(created.body.id,old.id);
    assert.equal(created.body.change_no,17);
    const read=await verzoek("GET",base,scoped);
    assert.equal(read.status,200,JSON.stringify(read.body));
    const record=read.body.inputs.find((x:any)=>x.id===old.id);
    assert.equal(record.equipment_property_definition_id,prop.id);
    assert.equal(record.equipment_property,"API-116-SCALE");
    assert.equal(record.unit_id,kg.id);
    assert.equal(record.conversion_version_id,null);
    assert.equal(record.source_kind,"equipment_property");
    assert.equal((await verzoek("PATCH",linked+"/"+old.id,scoped,{...payload,expected_change_no:16})).status,409);
    // #116.3e/0161: an existing scaling source never silently changes unit.
    const {rows:[propG]}=await beheerDb.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('API-116-SCALE-G','Fictieve schaalbron gram',$1,$2) RETURNING id",[kind.id,g.id]);
    const sourceSwitch=await verzoek("PATCH",linked+"/"+old.id,scoped,{...payload,expected_change_no:17,equipment_property_definition_id:propG.id});
    assert.equal(sourceSwitch.status,422,JSON.stringify(sourceSwitch.body));
    const kept=(await verzoek("GET",base,scoped)).body;
    assert.equal(kept.change_no,17);
    assert.equal(kept.inputs.find((x:any)=>x.id===old.id).unit_id,kg.id);
    assert.equal((await verzoek("PATCH",base+"/inputs/"+old.id,scoped,{...inputBody,expected_change_no:17,rule_id:linkedRule.id})).status,422);
    const fresh=await verzoek("POST",linked,scoped,{...payload,expected_change_no:17,code:"SECOND"});
    assert.equal(fresh.status,201,JSON.stringify(fresh.body));
    assert.equal(fresh.body.change_no,18);
    const validation=await verzoek("GET",prefix+"/release-validation",scoped);
    assert.equal(validation.status,200,JSON.stringify(validation.body));
    assert.ok(validation.body.blockers.some((x:any)=>x.code==="complex_scaling_unproven"&&x.record_id===linkedRule.id));
    // 0256: de blokkade noemt het onderdeel bij naam.
    assert.equal(validation.body.blockers.find((x:any)=>x.record_id===linkedRule.id).subject,"Schaalregel R-LINKED");
    assert.equal((await verzoek("DELETE",base+"/inputs/"+fresh.body.id+"?expected_change_no=18",scoped)).status,200);
    assert.equal((await verzoek("DELETE",base+"/inputs/"+old.id+"?expected_change_no=19",scoped)).status,200);
    assert.equal((await verzoek("DELETE",base+"/rules/"+linkedRule.id+"?expected_change_no=20",scoped)).status,200);

    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET",base,scoped)).status,403);
  });
});

describe("#112 MOC- en beoordelings-API", () => {
  test("persoonlijke scope, MOC, exacte vergelijking en bevestigde beoordelingsronde", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const approver=await login("mes.eng.approver");
    const {rows:[p]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const made=await verzoek("POST","/recipes/",engineer,{product_id:p.id,code:"API-MOC-REVIEW",name:"Fictief",description:""});
    assert.equal(made.status,201,JSON.stringify(made.body));
    const list=await verzoek("GET","/recipes/?product_id="+p.id,engineer);
    assert.equal(list.status,200,JSON.stringify(list.body));
    const v=list.body.find((x:any)=>x.id===made.body.id).versions[0].id;
    const base="/recipes/versions/"+v;
    assert.equal((await verzoek("GET",base+"/moc")).status,401);
    assert.equal((await verzoek("GET",base+"/moc",operator)).status,403);
    assert.equal((await verzoek("GET",base+"/moc",approver)).status,403);
    const validation=await verzoek("GET",base+"/release-validation",engineer);
    assert.equal(validation.status,200,JSON.stringify(validation.body));
    assert.equal(validation.body.content_valid,false);
    assert.ok(validation.body.blockers.some((x:any)=>x.code==="missing_moc"));
    assert.equal(validation.body.blockers.find((x:any)=>x.code==="missing_moc").subject,null,"Blokkade over de hele revisie heeft geen onderdeel");
    assert.equal((await verzoek("GET",base+"/release-validation",approver)).status,403);
    assert.equal((await verzoek("GET",base+"/release-validation",operator)).status,403);
    assert.equal((await verzoek("GET",base+"/release-validation")).status,401);
    const moc=await verzoek("POST",base+"/moc",engineer,{expected_change_no:0,baseline_version_id:null,reason:"Initiële invoer",impact_description:"Fictief"});
    assert.equal(moc.status,201,JSON.stringify(moc.body));
    const impact=await verzoek("POST",base+"/moc/impacts",engineer,{expected_change_no:1,request_id:moc.body.id,area:"header",explanation:"Fictief"});
    assert.equal(impact.status,201,JSON.stringify(impact.body));
    assert.equal((await verzoek("PATCH",base+"/moc/"+moc.body.id,engineer,{expected_change_no:1,reason:"Verouderd",impact_description:"Fictief"})).status,409);
    const diff=await verzoek("GET",base+"/moc/comparison",engineer);
    assert.equal(diff.status,200,JSON.stringify(diff.body));
    assert.equal(JSON.parse(diff.body.comparison_text).change_no,2);
    const plan=await verzoek("GET",base+"/review-requirements",engineer);
    assert.equal(plan.status,200,JSON.stringify(plan.body));
    assert.deepEqual(plan.body.required_reviews,["engineering","production","quality"]);
    const {rows:[before]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam='mes.engineer' AND uitkomst='mislukt'");
    assert.equal((await verzoek("POST",base+"/reviews",engineer,{expected_change_no:2,expected_baseline_change_no:null,password:"onjuist"})).status,403);
    const {rows:[after]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam='mes.engineer' AND uitkomst='mislukt'");
    assert.equal(after.n,before.n+1);
    // Een werkelijke referentieteller 0 is niet hetzelfde als geen referentie.
    assert.equal((await verzoek("POST",base+"/reviews",engineer,{expected_change_no:2,expected_baseline_change_no:0,password:"demo"})).status,409);
    assert.equal((await verzoek("POST",base+"/reviews",engineer,{expected_change_no:2,expected_baseline_change_no:false,password:"demo"})).status,400);
    const submitted=await verzoek("POST",base+"/reviews",engineer,{expected_change_no:2,expected_baseline_change_no:null,password:"demo"});
    assert.equal(submitted.status,201,JSON.stringify(submitted.body));
    const round=submitted.body.round_id;
    assert.equal((await verzoek("GET","/recipes/reviews/"+round,operator)).status,403);
    const inbox=await verzoek("GET","/recipes/reviews?product_id="+p.id,approver);
    assert.equal(inbox.status,200,JSON.stringify(inbox.body));
    assert.deepEqual(inbox.body.find((x:any)=>x.round_id===round).my_pending_domains,["engineering"]);
    const dossier=await verzoek("GET","/recipes/reviews/"+round,approver);
    assert.equal(dossier.status,200,JSON.stringify(dossier.body));
    assert.equal(JSON.parse(dossier.body.round.snapshot_text).current.recipe_change_request[0].id,moc.body.id);
    // 0256: leesbare namen voor indiener en revisie.
    const {rows:[eng]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.engineer'");
    assert.equal(dossier.body.labels[eng.id],"mes.engineer");
    assert.equal(dossier.body.labels[v],"API-MOC-REVIEW revisie 1");
    const mocView=await verzoek("GET",base+"/moc",engineer);
    assert.deepEqual(mocView.body.labels,{[eng.id]:"mes.engineer"});
    const body={expected_change_no:2,domain:"engineering",decision:"approve",reason:"Fictief",password:"demo"};
    assert.equal((await verzoek("POST","/recipes/reviews/"+round+"/decisions",engineer,body)).status,403);
    assert.equal((await verzoek("POST","/recipes/reviews/"+round+"/decisions",approver,{...body,password:"onjuist"})).status,403);
    const decision=await verzoek("POST","/recipes/reviews/"+round+"/decisions",approver,body);
    assert.equal(decision.status,201,JSON.stringify(decision.body));
    assert.equal(decision.body.lifecycle_status,"in_review");
    const blocked=await verzoek("GET",base+"/release-validation",approver);
    assert.equal(blocked.status,200,JSON.stringify(blocked.body));
    assert.equal(blocked.body.content_valid,false);
    assert.ok(blocked.body.blockers.some((x:any)=>x.code==="missing_formula"));
    const releaseBody={round_id:round,expected_change_no:2,effective_from:null,reason:"Fictief",password:"demo"};
    assert.equal((await verzoek("POST",base+"/releases",engineer,releaseBody)).status,403);
    assert.equal((await verzoek("POST",base+"/releases",approver,releaseBody)).status,409);
    assert.equal((await verzoek("POST",base+"/releases",approver,{...releaseBody,effective_from:"ongeldig"})).status,400);
    assert.equal((await verzoek("POST","/recipes/releases/"+round+"/withdrawals",approver,{reason:"Fictief",password:"demo"})).status,422);
    assert.equal((await verzoek("POST","/recipes/reviews/"+round+"/decisions",approver,body)).status,409);
    assert.equal((await verzoek("PATCH",base+"/moc/"+moc.body.id,engineer,{expected_change_no:2,reason:"Bevroren",impact_description:"Fictief"})).status,409);
    // Reject the first round and resubmit unchanged: equal counters alone must not make old rounds actionable.
    const qa=await login("mes.quality.approver");
    const reject=await verzoek("POST","/recipes/reviews/"+round+"/decisions",qa,{...body,domain:"quality",decision:"reject"});
    assert.equal(reject.status,201,JSON.stringify(reject.body));
    assert.equal(reject.body.lifecycle_status,"draft");
    // D186 (bevinding 13): de engineer hoort dat zijn recept is afgewezen; de beoordelaar heeft daar geen taak in.
    const rejected=(await verzoek("GET","/meldingen",engineer)).body.meldingen.filter((x:any)=>x.soort==="recept_afgewezen");
    assert.equal(rejected.length,1); assert.match(rejected[0].tekst,/afgewezen door mes\.quality\.approver/);
    assert.equal((await verzoek("GET","/meldingen",approver)).status,403);
    assert.ok(!(await verzoek("GET","/meldingen",qa)).body.meldingen.some((x:any)=>x.soort==="recept_afgewezen"));
    const second=await verzoek("POST",base+"/reviews",engineer,{expected_change_no:2,expected_baseline_change_no:null,password:"demo"});
    assert.equal(second.status,201,JSON.stringify(second.body));
    const secondRound=second.body.round_id;
    const history=await verzoek("GET","/recipes/reviews?product_id="+p.id,approver);
    assert.equal(history.status,200,JSON.stringify(history.body));
    const rounds=history.body.filter((x:any)=>x.recipe_version_id===v);
    assert.deepEqual(rounds.map((x:any)=>x.round_id),[secondRound,round]);
    assert.deepEqual(rounds[0].my_pending_domains,["engineering"]);
    assert.deepEqual(rounds[1].my_pending_domains,[]);
    const historical=await verzoek("GET","/recipes/reviews/"+round,approver);
    assert.equal(historical.status,200);
    assert.equal(historical.body.is_current,false);
    assert.equal(historical.body.round.snapshot_text,dossier.body.round.snapshot_text);
    assert.equal(historical.body.decisions.length,2);
    assert.equal((await verzoek("POST","/recipes/reviews/"+round+"/decisions",approver,body)).status,409);
    assert.equal((await verzoek("POST",base+"/releases",approver,releaseBody)).status,409);
    assert.equal((await verzoek("GET","/recipes/reviews/"+round,operator)).status,403);
    assert.equal((await verzoek("GET","/recipes/reviews?product_id="+p.id,operator)).status,403);
  });
});

describe("#112 formele vrijgave en effectieve geldigheid (D109)", () => {
  test("persoonlijke vrijgave, toekomstige vervanging, intrekking en historisch bewijs", async () => {
    const engineer=await login("mes.engineer");
    const approver=await login("mes.eng.approver");
    const qa=await login("mes.quality.approver");
    const production=await login("mes.manager");
    const {rows:[p]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    // Gebruik de expliciete cataloguseenheid uit de eerdere catalogusfixture.
    const {rows:[unit]}=await beheerDb.query("SELECT id,symbol FROM fabriek.measurement_unit WHERE code='API-KG'");
    assert.ok(unit,"Expliciete fictieve cataloguseenheid vereist");
    const post=async (path:string,token:string,body:object) => {
      const res=await verzoek("POST",path,token,body);
      assert.equal(res.status,201,path+": "+JSON.stringify(res.body));
      return res.body;
    };
    const recipe=await post("/recipes/",engineer,{product_id:p.id,code:"API-RELEASE",name:"Fictief",description:""});
    const list=await verzoek("GET","/recipes/?product_id="+p.id,engineer);
    assert.equal(list.status,200);
    const first=list.body.find((x:any)=>x.id===recipe.id).versions[0].id as string;
    async function prepare(v:string,baseline:string|null,baselineCounter:number|null) {
      const base="/recipes/versions/"+v;
      let n=0;
      let parent:string|null=null;
      for(const kind of ["procedure","unit_procedure","operation","phase"]) {
        const el=await post(base+"/procedure/elements",engineer,{expected_change_no:n++,parent_id:parent,kind,code:kind.toUpperCase(),name:kind,position:1,required:true});
        parent=el.id;
      }
      // D124/C2: verplichte receptfase gekoppeld aan een processtap van de productroute.
      const {rows:[routeStep]}=await beheerDb.query("SELECT r.processtap_id AS id FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",[p.id]);
      await post(base+"/execution-bindings/steps",engineer,{expected_change_no:n++,procedural_element_id:parent,processtap_id:routeStep.id});
      await post(base+"/content/formulas",engineer,{expected_change_no:n++,reference_quantity:"1000.125",reference_unit:unit.symbol,reference_unit_id:unit.id});
      // D185: elk meetveld van de gekoppelde stap vraagt een bewuste keuze over de grens.
      const bindings=(await verzoek("GET",base+"/execution-bindings",engineer)).body;
      const open=bindings.field_limits.filter((x:any)=>x.state==="missing");
      assert.ok(open.length>0);
      const blocked=await verzoek("GET",base+"/release-validation",engineer);
      assert.equal(blocked.body.blockers.filter((x:any)=>x.code==="field_limit_missing").length,open.length);
      await unitsFor(bindings.fields);
      for(const x of open) {
        const body={expected_change_no:n,procedural_element_id:x.procedural_element_id,veld_id:x.veld_id,choice:"none"};
        assert.equal((await verzoek("PUT",base+"/field-limits",engineer,body)).status,422);
        assert.equal((await verzoek("PUT",base+"/field-limits",engineer,{...body,choice:"auto"})).status,400);
        assert.equal((await verzoek("PUT",base+"/field-limits",approver,{...body,reason:"Fictief"})).status,403);
        const saved=await verzoek("PUT",base+"/field-limits",engineer,{...body,reason:"Fictief: ter informatie"});
        assert.equal(saved.status,200,JSON.stringify(saved.body));
        n=saved.body.change_no;
      }
      await post(base+"/requirements/lot-rules",engineer,{expected_change_no:n++,nominal_batch_count:6,deviation_approval_required:true});
      const moc=await post(base+"/moc",engineer,{expected_change_no:n++,baseline_version_id:baseline,reason:"Fictief besluit",impact_description:"Fictieve impact"});
      await post(base+"/moc/impacts",engineer,{expected_change_no:n++,request_id:moc.id,area:"formula",explanation:"Fictief"});
      const validation=await verzoek("GET",base+"/release-validation",engineer);
      assert.equal(validation.status,200);
      assert.deepEqual(validation.body.blockers,[]);
      assert.equal(validation.body.content_valid,true);
      const round=await post(base+"/reviews",engineer,{expected_change_no:n,expected_baseline_change_no:baselineCounter,password:"demo"});
      const decisionPath="/recipes/reviews/"+round.round_id+"/decisions";
      // Twee gelijktijdige identieke besluiten: precies één mag slagen.
      const decision={expected_change_no:n,domain:"engineering",decision:"approve",reason:"Fictief",password:"demo"};
      const duplicate=await Promise.all([verzoek("POST",decisionPath,approver,decision),verzoek("POST",decisionPath,approver,decision)]);
      assert.deepEqual(duplicate.map(x=>x.status).sort(),[201,409]);
      await post(decisionPath,production,{...decision,domain:"production"});
      const approved=await post(decisionPath,qa,{...decision,domain:"quality"});
      assert.equal(approved.lifecycle_status,"approved");
      return {base,n,round:round.round_id};
    }
    const a=await prepare(first,null,null);
    const releaseBody={round_id:a.round,expected_change_no:a.n,effective_from:null,reason:"Fictief vrijgavebesluit",password:"demo"};
    assert.equal((await verzoek("POST",a.base+"/releases",qa,releaseBody)).status,403);
    assert.equal((await verzoek("POST",a.base+"/releases",approver,{...releaseBody,expected_change_no:a.n-1})).status,409);
    const parallel=await Promise.all([verzoek("POST",a.base+"/releases",approver,releaseBody),verzoek("POST",a.base+"/releases",approver,releaseBody)]);
    assert.deepEqual(parallel.map(x=>x.status).sort(),[201,409]);
    const rel=parallel.find(x=>x.status===201)!.body.release_id;
    const {rows:[evidence]}=await beheerDb.query("SELECT effective_from::text,released_at::text FROM fabriek.recipe_release WHERE id=$1",[rel]);
    const selected=async (at:string,known:string) => (await beheerDb.query("SELECT fabriek.recipe_effective_release($1,$2,$3) AS id",[recipe.id,at,known])).rows[0].id;
    assert.equal(await selected(evidence.effective_from,evidence.released_at),first);
    const next=await post("/recipes/"+recipe.id+"/versions",engineer,{expected_revision:1,name:"Fictief 2",description:""});
    const b=await prepare(next.id,first,a.n);
    const future=new Date(Date.now()+86400000).toISOString();
    const second=await post(b.base+"/releases",approver,{round_id:b.round,expected_change_no:b.n,effective_from:future,reason:"Fictieve vervanging",password:"demo"});
    const {rows:[secondEvidence]}=await beheerDb.query("SELECT effective_from::text,released_at::text FROM fabriek.recipe_release WHERE id=$1",[second.release_id]);
    assert.equal(await selected(evidence.effective_from,secondEvidence.released_at),first);
    assert.equal(await selected(future,secondEvidence.released_at),next.id);
    assert.equal(await selected(future,evidence.released_at),first);
    const withdrawn=await post("/recipes/releases/"+second.release_id+"/withdrawals",qa,{reason:"Fictieve intrekking vóór ingang",password:"demo"});
    const {rows:[w]}=await beheerDb.query("SELECT withdrawn_at::text FROM fabriek.recipe_release_withdrawal WHERE id=$1",[withdrawn.withdrawal_id]);
    assert.equal(await selected(future,w.withdrawn_at),null,"Geen automatische terugval na intrekking");
    assert.equal(await selected(future,secondEvidence.released_at),next.id,"Historische kennisgrens blijft behouden");
    const intervals=await beheerDb.query("SELECT recipe_version_id,valid_from=valid_until AS empty FROM fabriek.recipe_release_intervals($1,$2)",[recipe.id,w.withdrawn_at]);
    assert.equal(intervals.rows.find(x=>x.recipe_version_id===next.id).empty,true);
    const dossier=await verzoek("GET","/recipes/reviews/"+b.round,qa);
    assert.equal(dossier.status,200);
    assert.equal(dossier.body.release.id,second.release_id);
    assert.equal(dossier.body.withdrawal.id,withdrawn.withdrawal_id);
  });
});

describe("#113 persoonlijke receptproductkeuze", () => {
  test("uitsluitend actuele productscope, geen impliciet conceptrecht", async () => {
    const {rows:[p]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const naam="mes.recipe.product.scope";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'quality_approver',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,p.id]);
    const token=await login(naam);
    const result=await verzoek("GET","/recipes/products",token);
    assert.equal(result.status,200,JSON.stringify(result.body));
    assert.deepEqual(result.body.map((x:any)=>[x.id,x.can_edit,x.can_review]),[[p.id,false,true]]);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    const empty=await verzoek("GET","/recipes/products",token);
    assert.equal(empty.status,200);
    assert.deepEqual(empty.body,[]);
    assert.equal((await verzoek("GET","/recipes/products")).status,401);
  });
});

describe("#113.4c.1 beperkte referentiecatalogus", () => {
  test("persoonlijke productscope geeft uitsluitend referentielezing, geen globaal materiaalbeheer", async () => {
    const {rows:products}=await beheerDb.query("SELECT id,code FROM fabriek.product WHERE code IN ('PRD-A','PRD-B')");
    const pa=products.find(p=>p.code==="PRD-A").id;
    const pb=products.find(p=>p.code==="PRD-B").id;
    const naam="mes.recipe.references.scope";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[naam]);
    const {rows:[grant]}=await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1 RETURNING id",[naam,pa]);
    const token=await login(naam);
    const pad="/recipes/references/"+pa;
    const result=await verzoek("GET",pad,token);
    assert.equal(result.status,200,JSON.stringify(result.body));
    assert.ok(Array.isArray(result.body.materials));
    assert.ok(Array.isArray(result.body.qualifications));
    assert.ok(result.body.materials.every((m:any)=>Object.keys(m).sort().join(",")==="id,material_code,measurement_unit_id,name,revision,unit"));
    assert.ok(result.body.qualifications.every((q:any)=>Object.keys(q).sort().join(",")==="code,description"));
    assert.equal((await verzoek("GET","/recipes/references/"+pb,token)).status,403);
    assert.equal((await verzoek("GET","/materials/",token)).status,403);
    assert.equal((await verzoek("POST","/materials/classes",token,{code:"DENIED-127",name:"Niet toegestaan"})).status,403);
    assert.equal((await verzoek("GET",pad)).status,401);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE id=$1",[grant.id]);
    assert.equal((await verzoek("GET",pad,token)).status,403);
  });
});


describe("#115.5 middelstilstand online", () => {
  test("F4-115-E01–E05: persoonlijke context, replay, scheiding en audit", async () => {
    const {rows:[person]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='operator.a'");
    const {rows:[station]}=await beheerDb.query("INSERT INTO fabriek.pc(naam) VALUES ('F115-API-PC') RETURNING id");
    const {rows:[step]}=await beheerDb.query("INSERT INTO fabriek.processtap(code,naam,volgorde,niveau) VALUES ('PS9155','Fictief',(SELECT max(volgorde)+1 FROM fabriek.processtap),'batch') RETURNING id");
    await beheerDb.query("INSERT INTO fabriek.pc_stap(pc_id,processtap_id) VALUES ($1,$2)",[station.id,step.id]);
    const {rows:[hierarchy]}=await beheerDb.query("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('F115-API-ENT','Fictief','enterprise') RETURNING id");
    const {rows:equipment}=await beheerDb.query("INSERT INTO fabriek.equipment(code,name,hierarchy_id) SELECT code,'Fictief',$1 FROM unnest(ARRAY['F115-API-A','F115-API-B','F115-API-C']) AS t(code) RETURNING id,code",[hierarchy.id]);
    const a=equipment.find(x=>x.code==="F115-API-A")!.id;
    const b=equipment.find(x=>x.code==="F115-API-B")!.id;
    const c=equipment.find(x=>x.code==="F115-API-C")!.id;
    for(const id of [a,b]) await beheerDb.query("INSERT INTO fabriek.equipment_workstation(pc_id,equipment_id,opened_by,open_reason) VALUES ($1,$2,$3,'Test')",[station.id,id,person.id]);
    const op=await login("operator.a","F115-API-PC");
    const other=await login("operator.b","F115-API-PC");
    const pl=await login("ploegleider1");
    const path="/stilstand/middelen";
    const close=(id:string)=>path+"/"+id+"/einde";
    const body={id:randomUUID(),stapcode:"PS9155",equipmentId:a,oorzaak:"STOR-MACH",toelichting:"Fictieve storing"};
    const second={...body,id:randomUUID(),equipmentId:b};
    assert.equal((await verzoek("POST",path,undefined,body)).status,401);
    assert.equal((await verzoek("POST",path,await login("kwaliteit1","F115-API-PC"),body)).status,403);
    assert.equal((await verzoek("POST",path,await login("operator.a"),body)).status,400);
    assert.equal((await verzoek("POST",path,await login("operator.a","PC-01"),body)).status,403);
    assert.equal((await verzoek("POST",path,op,{...body,equipmentId:c})).status,403);
    // D156: de stap is context; een keuringsstap is geen processtap voor middelstilstand.
    assert.equal((await verzoek("POST",path,op,{...body,stapcode:"EK"})).status,422);
    assert.equal((await verzoek("POST",path,op,{...body,oorzaak:"ONBEKEND"})).status,422);
    for(const header of ["x-batchgui-moment","x-batchgui-verzonden"]){
      const rejected=await verzoek("POST",path,op,body,{[header]:new Date().toISOString()});
      assert.equal(rejected.status,400,JSON.stringify(rejected.body));
    }
    assert.equal((await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.stilstand WHERE id=$1",[body.id])).rows[0].n,0);
    const legacy={id:randomUUID(),stapcode:body.stapcode,oorzaak:body.oorzaak,begin_op:new Date(Date.now()-60*60_000).toISOString()};
    assert.equal((await verzoek("POST","/stilstand",op,legacy)).status,201);
    const baseline=await verzoek("GET","/analyse/stilstand",pl);
    assert.equal(baseline.status,200);
    const before=(await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.equipment_status_history")).rows[0].n;
    const both=await Promise.all([verzoek("POST",path,op,body),verzoek("POST",path,op,body)]);
    for(const r of both){assert.equal(r.status,200,JSON.stringify(r.body));assert.deepEqual(r.body,{id:body.id});}
    assert.deepEqual((await verzoek("POST",path,op,second)).body,{id:second.id});
    assert.equal((await verzoek("POST",path,op,{...body,id:randomUUID()})).status,409);
    assert.equal((await verzoek("POST",path,other,body)).status,409);
    assert.equal((await verzoek("POST",path,op,{...body,toelichting:"Anders"})).status,409);
    assert.equal((await verzoek("POST",path,op,{...body,id:legacy.id})).status,409);
    assert.equal((await verzoek("POST","/stilstand",op,{...legacy,id:body.id})).status,409);
    assert.equal((await verzoek("POST","/stilstand/"+body.id+"/einde",op,{})).status,404);
    assert.equal((await verzoek("POST",close(legacy.id),op,{})).status,404);
    const list=await verzoek("GET","/stilstand",op);
    assert.equal(list.status,200);
    assert.deepEqual(list.body.filter((x:any)=>x.stap===body.stapcode).map((x:any)=>x.id),[legacy.id]);
    const display=await verzoek("GET","/stilstand",await login("scherm1"));
    assert.equal(display.status,200);
    assert.deepEqual(display.body.filter((x:any)=>x.stap===body.stapcode).map((x:any)=>x.id),[legacy.id]);
    const analysis=await verzoek("GET","/analyse/stilstand",pl);
    assert.equal(analysis.status,200);
    assert.equal(analysis.body.per_stap.find((x:any)=>x.stap===body.stapcode).aantal,1);
    assert.deepEqual(analysis.body.per_oorzaak.map((x:any)=>[x.oorzaak,x.aantal]).sort(),baseline.body.per_oorzaak.map((x:any)=>[x.oorzaak,x.aantal]).sort());
    assert.ok(!analysis.body.lijst.some((x:any)=>x.id===body.id||x.id===second.id));
    await beheerDb.query("UPDATE fabriek.equipment_workstation SET closed_by=$1,closed_at=clock_timestamp(),close_reason='Ontkoppeld' WHERE pc_id=$2 AND equipment_id=$3",[person.id,station.id,a]);
    for(const header of ["x-batchgui-moment","x-batchgui-verzonden"]){
      const rejected=await verzoek("POST",close(body.id),op,{notitie:"Hersteld"},{[header]:new Date().toISOString()});
      assert.equal(rejected.status,400,JSON.stringify(rejected.body));
    }
    assert.equal((await beheerDb.query("SELECT eind_op FROM fabriek.stilstand WHERE id=$1",[body.id])).rows[0].eind_op,null);
    const end=await Promise.all([verzoek("POST",close(body.id),op,{notitie:"Hersteld"}),verzoek("POST",close(body.id),op,{notitie:"Hersteld"})]);
    for(const r of end){assert.equal(r.status,200,JSON.stringify(r.body));assert.deepEqual(r.body,{id:body.id});}
    assert.equal((await verzoek("POST",close(body.id),op,{notitie:"Anders"})).status,409);
    assert.equal((await verzoek("POST",close(body.id),other,{notitie:"Hersteld"})).status,409);
    assert.equal((await verzoek("POST",close(second.id),await login("kwaliteit1"),{})).status,403);
    assert.equal((await verzoek("POST",close(randomUUID()),op,{})).status,404);
    assert.equal((await verzoek("POST",close(second.id),op,{})).status,200);
    assert.equal((await verzoek("POST","/stilstand/"+legacy.id+"/einde",op,{})).status,200);
    const {rows:[evidence]}=await beheerDb.query("SELECT (SELECT count(*)::int FROM fabriek.stilstand WHERE id IN ($1,$2) AND eind_op IS NOT NULL AND equipment_id IS NOT NULL) AS records,(SELECT count(*)::int FROM fabriek.melding WHERE bron_id IN ($1,$2)) AS messages,(SELECT count(*)::int FROM fabriek.config_log WHERE tabel='stilstand' AND record_id IN ($1,$2) AND actor_origin='personal' AND actor_user_id=$3) AS audits,(SELECT count(*)::int FROM fabriek.equipment_status_history) AS statuses",[body.id,second.id,person.id]);
    assert.deepEqual(evidence,{records:2,messages:2,audits:4,statuses:before});
    // Closed intervals: compare the report with the actual step-only duration.
    const {rows:[duration]}=await beheerDb.query(
      "SELECT round((extract(epoch FROM (eind_op-begin_op))/60)::numeric,1)::float AS minutes FROM fabriek.stilstand WHERE id=$1",[legacy.id]);
    const {rows:[overlap]}=await beheerDb.query(
      "SELECT count(*)::int AS n FROM fabriek.stilstand m JOIN fabriek.stilstand s ON s.id=$1 WHERE m.id IN ($2,$3) AND m.begin_op<s.eind_op AND m.eind_op>s.begin_op",[legacy.id,body.id,second.id]);
    assert.equal(overlap.n,2);
    const closedAnalysis=await verzoek("GET","/analyse/stilstand",pl);
    assert.equal(closedAnalysis.status,200);
    const stepTotals=closedAnalysis.body.per_stap.find((x:any)=>x.stap===body.stapcode);
    assert.equal(stepTotals.aantal,1);
    assert.equal(stepTotals.storing,duration.minutes);
    assert.equal(closedAnalysis.body.lijst.find((x:any)=>x.id===legacy.id).minuten,duration.minutes);
    assert.ok(!closedAnalysis.body.lijst.some((x:any)=>x.id===body.id||x.id===second.id));
  });
});


describe("#115.6 middelenprojecties en beheercontracten", () => {
  test("F4-115-F01–F06: exacte decimalen, gescheiden rechten en werkstationkeuze", async () => {
    const prefix="mes.resources.f115.";
    const accounts=[
      ["catalog","resource_catalog_manager",null],
      ["scoped","resource_catalog_manager","API-AREA"],
      ["status","resource_status_manager",null],
      ["statusScoped","resource_status_manager","API-AREA"],
      ["reader","resource_status_reader",null],
      ["readerScoped","resource_status_reader","API-AREA"],
      ["maintenance","maintenance_technician",null],
    ] as const;
    for(const [name,role,area] of accounts){
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,area_code) SELECT id,$2,$3 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role,area]);
    }
    const catalog=await login(prefix+"catalog"), scoped=await login(prefix+"scoped"), status=await login(prefix+"status"), statusScoped=await login(prefix+"statusScoped"), maintenance=await login(prefix+"maintenance");
    const reader=await login(prefix+"reader"), readerScoped=await login(prefix+"readerScoped");
    const op=await login("operator.a","F115-API-PC");
    const display=await login("scherm1");
    const get=async(path:string,token:string,status=200)=>{
      const r=await verzoek("GET",path,token); assert.equal(r.status,status,JSON.stringify(r.body));return r.body;
    };
    const post=async(path:string,token:string,body:object,status=201)=>{
      const r=await verzoek("POST",path,token,body); assert.equal(r.status,status,JSON.stringify(r.body));return r.body;
    };
    const perms=async(token:string)=>get("/auth/permissions",token);
    assert.deepEqual([(await perms(catalog)).resourceCatalog,(await perms(catalog)).resourceStatus],[true,false]);
    assert.deepEqual([(await perms(status)).resourceCatalog,(await perms(status)).resourceStatus],[false,true]);
    assert.equal((await perms(statusScoped)).resourceStatus,true);
    assert.equal((await perms(scoped)).resourceCatalog,true);
    assert.equal((await perms(display)).resourceStatus,false);
    assert.equal((await perms(op)).resourceStatus,false);
    const {rows:equipment}=await beheerDb.query("SELECT id,code FROM fabriek.equipment WHERE code IN ('API-E1','API-E2','F115-API-B')");
    const e=equipment.find(x=>x.code==="API-E1")!.id, outside=equipment.find(x=>x.code==="API-E2")!.id;
    const linked=equipment.find(x=>x.code==="F115-API-B")!.id;
    const {rows:[station]}=await beheerDb.query("SELECT id FROM fabriek.pc WHERE naam='F115-API-PC'");
    const {rows:[dim]}=await beheerDb.query("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)");
    const {rows:[kind]}=await beheerDb.query("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'F115-HTTP-MASS','Fictief','ratio') RETURNING id",[dim.id]);
    const {rows:[unit]}=await beheerDb.query("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'F115-HTTP-KG','kg','Fictief') RETURNING id",[kind.id]);
    const references=await get("/resources/property-references",catalog);
    assert.ok(references.quantity_kinds.some((x:any)=>x.id===kind.id));
    assert.ok(references.units.some((x:any)=>x.id===unit.id&&x.quantity_kind_id===kind.id));
    assert.deepEqual(Object.keys(references).sort(),["quantity_kinds","units"]);
    await get("/resources/property-references",scoped,403);
    await get("/resources/property-references",status,403);
    await get("/resources/property-references",op,403);
    const prop=(await post("/resources/properties",catalog,{code:"F115-HTTP-P",name:"Fictieve capaciteit",quantity_kind_id:kind.id,measurement_unit_id:unit.id})).id;
    const base={equipment_id:e,property_definition_id:prop,value:"9007199254740993.123456789",reason:"Exact"};
    for(const value of [9007199254740992,"1e3","NaN","Infinity","",null]){
      await post("/resources/capabilities",catalog,{...base,value},400);
    }
    await post("/resources/capabilities",catalog,{...base,actor_id:randomUUID()},400);
    await post("/resources/capabilities",status,base,403);
    await post("/resources/capabilities",scoped,{...base,equipment_id:outside},403);
    const cap=(await post("/resources/capabilities",scoped,base)).id;
    await post("/resources/capabilities/"+cap+"/capacity",scoped,{expected_revision:1});
    const caps=await get("/resources/capabilities",scoped);
    assert.deepEqual(caps.equipment.map((x:any)=>x.id),[e]);
    assert.equal(caps.capabilities.find((x:any)=>x.id===cap).value,base.value);
    assert.equal(caps.capabilities.find((x:any)=>x.id===cap).capacity,true);
    await post("/resources/capabilities/"+cap+"/revisions",scoped,{expected_revision:1,value:0,reason:"Geen"},400);
    await post("/resources/capabilities/"+cap+"/revisions",scoped,{expected_revision:1,value:"0",reason:"Geen"},422);
    const rev={expected_revision:1,value:"9007199254740993.123456790",reason:"Revisie"};
    assert.equal((await post("/resources/capabilities/"+cap+"/revisions",scoped,rev,200)).revision,2);
    await post("/resources/capabilities/"+cap+"/revisions",scoped,rev,409);
    assert.equal((await get("/resources/capabilities",scoped)).capabilities.find((x:any)=>x.id===cap).value,rev.value);
    await get("/resources/capabilities",status,403);
    await get("/resources/statuses",catalog,403);
    const unknown=(await get("/resources/statuses",status)).find((x:any)=>x.id===outside);
    assert.equal(unknown.status,"unknown");assert.equal(unknown.revision,0);
    const statusPath="/resources/equipment/"+e+"/status";
    await post(statusPath,catalog,{expected_revision:0,status:"blocked",reason:"Geen"},403);
    assert.equal((await post(statusPath,statusScoped,{expected_revision:0,status:"blocked",reason:"Test"},200)).revision,1);
    await post(statusPath,statusScoped,{expected_revision:0,status:"available",reason:"Oud"},409);
    await post("/resources/equipment/"+outside+"/status",statusScoped,{expected_revision:0,status:"blocked",reason:"Geen"},403);
    assert.equal((await post(statusPath,statusScoped,{expected_revision:1,status:"available",reason:"Hersteld"},200)).revision,2);
    const statuses=await get("/resources/statuses",statusScoped);
    assert.deepEqual(statuses.map((x:any)=>x.id),[e]);
    assert.equal(statuses[0].status,"available");
    assert.equal(statuses[0].can_manage,true);
    for(const token of [reader,readerScoped]){
      assert.equal((await perms(token)).resourceStatus,true);
      assert.equal((await perms(token)).resourceCatalog,false);
      const visible=await get("/resources/statuses",token);
      assert.ok(visible.some((x:any)=>x.id===e&&x.status==="available"));
      assert.ok(visible.every((x:any)=>x.can_manage===false));
      if(token===readerScoped)assert.deepEqual(visible.map((x:any)=>x.id),[e]);
      else assert.ok(visible.some((x:any)=>x.id===outside));
      assert.deepEqual((await get("/resources/equipment/"+e+"/status-history",token)).map((x:any)=>x.revision),[2,1]);
      await post(statusPath,token,{expected_revision:2,status:"blocked",reason:"Geen mutatierecht"},403);
      await get("/resources/capabilities",token,403);
      await get("/stilstand/middelen",token,403);
    }
    await get("/resources/equipment/"+outside+"/status-history",readerScoped,403);
    assert.equal((await get("/resources/statuses",statusScoped))[0].revision,2);
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1)",[prefix+"readerScoped"]);
    assert.equal((await perms(readerScoped)).resourceStatus,false);
    await get("/resources/statuses",readerScoped,403);
    await get("/resources/equipment/"+e+"/status-history",readerScoped,403);
    const history=await get("/resources/equipment/"+e+"/status-history",statusScoped);
    assert.deepEqual(history.map((x:any)=>x.revision),[2,1]);
    assert.equal(history[0].created_by_name,prefix+"statusScoped");
    await get("/resources/equipment/"+outside+"/status-history",statusScoped,403);
    await get("/resources/workstations",scoped,403);
    const assignment=(await post("/resources/workstation-assignments",catalog,{pc_id:station.id,equipment_id:e,reason:"Test"})).id;
    assert.ok((await get("/resources/workstations",catalog)).assignments.some((x:any)=>x.id===assignment&&x.closed_at===null));
    const choices="/stilstand/middelen/keuzes?stapcode=PS9155";
    assert.deepEqual((await get(choices,op)).map((x:any)=>x.id).sort(),[e,linked].sort());
    // D156: een andere pc zonder deze middelen ziet ze niet; een stapkoppeling is geen toegang.
    assert.ok(!(await get(choices,await login("operator.a","PC-01"))).some((x:any)=>[e,linked].includes(x.id)));
    await get(choices,maintenance,403);
    await get("/stilstand/middelen",catalog,403);
    await get("/stilstand/middelen",display,403);
    const downtime={id:randomUUID(),stapcode:"PS9155",equipmentId:e,oorzaak:"STOR-MACH"};
    await post("/stilstand/middelen",op,{...downtime,pcId:station.id},400);
    await post("/stilstand/middelen",op,{...downtime,begin_op:"2020-01-01T00:00:00Z"},400);
    await post("/stilstand/middelen",op,downtime,200);
    assert.ok((await get("/stilstand/middelen",maintenance)).some((x:any)=>x.id===downtime.id));
    assert.equal((await get(choices,op)).find((x:any)=>x.id===e).open_downtime_id,downtime.id);
    await post("/resources/workstation-assignments/"+assignment+"/close",catalog,{reason:"Ontkoppeld"},200);
    assert.deepEqual((await get(choices,op)).map((x:any)=>x.id),[linked]);
    await post("/stilstand/middelen/"+downtime.id+"/einde",op,{},200);
    assert.ok(!(await get("/stilstand/middelen",maintenance)).some((x:any)=>x.id===downtime.id));
    await beheerDb.query("UPDATE fabriek.authorization_grant SET revoked_at=now() WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1)",[prefix+"statusScoped"]);
    assert.equal((await perms(statusScoped)).resourceStatus,false);
    await get("/resources/statuses",statusScoped,403);
  });
});

describe("#117.4/#118/#119 werkplanning en werkvrijgave API", () => {
  test("orders, lots, batches, waarschuwingen, vrijgave met batchnummer, intrekking en annulering", async () => {
    const prefix="mes.workplan.";
    for (const [name,role] of [["planner","production_planner"],["supervisor","shift_supervisor"],["manager","manufacturing_manager"]] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role]);
    }
    const {rows:[{id:product}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[{id:planner}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+"planner"]);
    // Eigenaarfixture: gebied, eenheid en een vrijgegeven receptrevisie (het MOC-/reviewpad is in fase 2 bewezen).
    const c=await beheerDb.connect();
    let hal:string, kg:string, rel:string;
    try {
      await c.query("BEGIN");
      const q=async(sql:string,args:unknown[]=[])=>(await c.query(sql,args)).rows[0]?.id as string;
      const ent=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('WP-ENT','E','enterprise') RETURNING id");
      const site=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('WP-SITE','S','site',$1) RETURNING id",[ent]);
      hal=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('WP-HAL','Hal','area',$1) RETURNING id",[site]);
      const dim=await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) ON CONFLICT DO NOTHING RETURNING id")
        ?? await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)");
      const kind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'WP-MASS','Massa','ratio') RETURNING id",[dim]);
      kg=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'WP-KG','kg','Kilogram') RETURNING id",[kind]);
      await c.query("SET LOCAL session_replication_role = replica");
      const rec=await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'WP-MAIN',$2) RETURNING id",[product,planner]);
      const ver=await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id",[rec,planner]);
      await c.query("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)",[ver,kg]);
      await c.query("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)",[ver]);
      rel=await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id",[rec,ver,planner]);
      await c.query("COMMIT");
    } finally { c.release(); }
    const [pl,sv,mg,op]=[await login(prefix+"planner"),await login(prefix+"supervisor"),await login(prefix+"manager"),await login("mes.operator")];
    const call=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
    };
    const perms=async(t:string)=>(await verzoek("GET","/auth/permissions",t)).body;
    assert.deepEqual([(await perms(pl)).workPlanning,(await perms(sv)).workPlanning,(await perms(op)).workPlanning],[true,true,false]);
    assert.ok((await call("GET","/products",pl)).some((p:any)=>p.id===product && p.can_manage));
    assert.ok((await call("GET","/products",sv)).every((p:any)=>!p.can_manage));
    assert.deepEqual(await call("GET","/products",op),[]);
    assert.equal((await verzoek("GET","/work-planning/overview")).status,401);
    await call("GET","/overview",op,undefined,200);
    assert.deepEqual((await call("GET","/overview",op)).orders,[]);
    const order={product_id:product,requested_quantity:"4000.500",measurement_unit_id:kg,due_at:"2027-05-31T04:00:00Z",priority:5,external_reference:null,description:""};
    await call("POST","/orders",pl,{...order,requested_quantity:4000.5},400);
    await call("POST","/orders",sv,order,403);
    await call("POST","/orders",pl,{...order,actor_id:planner},400);
    const o=await call("POST","/orders",pl,order,201);
    assert.match(o.code,/^PO-\d{4}-\d{4}$/);
    await call("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    await call("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0},409);
    const refs=await call("GET",`/references/${product}`,pl);
    assert.ok(refs.releases.some((r:any)=>r.id===rel && r.nominal_batch_count===4));
    const wr=await call("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:5,description:""},422);
    assert.match(wr.fout,/lotregel/);
    const r=await call("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:4,description:"Lot"},201);
    const job=(i:number)=>({work_request_id:r.id,recipe_release_id:rel,planned_quantity:"1000",measurement_unit_id:kg,
      planned_start:`2027-05-0${i}T04:00:00Z`,planned_end:`2027-05-0${i}T12:00:00Z`,sequence:i});
    const j1=await call("POST","/jobs",pl,job(1),201), j2=await call("POST","/jobs",pl,job(2),201), j3=await call("POST","/jobs",pl,job(3),201);
    let ov=await call("GET","/overview",pl);
    const jobs=()=>ov.orders.find((x:any)=>x.id===o.id).requests[0].jobs;
    assert.deepEqual(jobs().map((j:any)=>[j.code,j.status,j.batchnummer]),[[j1.code,"planned",null],[j2.code,"planned",null],[j3.code,"planned",null]]);
    assert.equal(jobs()[0].planned_quantity,"1000");
    assert.deepEqual((await call("GET",`/jobs/${j1.id}/warnings`,pl)).warnings,[]);
    // 6.1-H4 (0300): bezettingsstand per geplande batch en wat er in dezelfde tijd al bezet is.
    assert.deepEqual(ov.staffing[j1.id],{equipment_missing:false,personnel_missing:false});
    assert.deepEqual((await call("GET",`/jobs/${j1.id}`,pl)).occupancy,[]);
    assert.deepEqual((await call("GET","/overview",op)).staffing,{});
    // D155: de planner controleert, maar geeft niet vrij.
    assert.deepEqual((await call("POST","/release-preview",pl,{job_order_ids:[j1.id]})).items.map((i:any)=>[i.releasable,i.may_release]),[[true,false]]);
    const pv=await call("POST","/release-preview",sv,{job_order_ids:[j1.id,j2.id]});
    assert.deepEqual(pv.items.map((i:any)=>i.releasable),[true,true]);
    const rel1={request_id:randomUUID(),job_order_ids:[j1.id,j2.id],expected_released_ids:[j1.id,j2.id],rush:false,reason:null,valid_until:null,password:"fout"};
    await call("POST","/releases",sv,rel1,403);
    assert.equal((await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE lower(gebruikersnaam)=$1 AND uitkomst='mislukt'",[prefix+"supervisor"])).rows[0].n>=1,true);
    await call("POST","/releases",sv,{...rel1,request_id:randomUUID(),rush:true,password:"demo"},422);
    await call("POST","/releases",sv,{...rel1,request_id:randomUUID(),expected_released_ids:[j1.id],password:"demo"},409);
    const out=await call("POST","/releases",sv,{...rel1,password:"demo"});
    assert.equal(out.status,"completed");
    const nrs=out.items.map((i:any)=>i.batchnummer);
    assert.ok(nrs.every((n:string)=>/^B-\d{4}-\d{4}$/.test(n)) && nrs[0]!==nrs[1]);
    const again=await call("POST","/releases",sv,{...rel1,password:"demo"});
    assert.equal(again.status,"replayed"); assert.deepEqual(again.items.map((i:any)=>i.batchnummer).sort(),[...nrs].sort());
    // #120.3: iedere vrijgegeven batch heeft een Control Recipe met vrijgavebaseline; herhaling maakt geen tweede revisie.
    for (const it of again.items) {
      const cr=await call("GET",`/jobs/${it.job_order_id}/control-recipe`,pl);
      assert.equal(cr.control_recipe.code,"CR-"+it.batchnummer);
      assert.deepEqual(cr.revisions.map((r:any)=>[r.revision,r.baseline]),[[1,"release"]]);
    }
    await call("GET",`/jobs/${again.items[0].job_order_id}/control-recipe`,op,undefined,403);
    ov=await call("GET","/overview",pl);
    assert.deepEqual(jobs().map((j:any)=>j.status),["dispatched","dispatched","planned"]);
    assert.deepEqual([ov.staffing[j1.id],!!ov.staffing[j3.id]],[undefined,true]); // alleen nog niet uitgegeven werk
    assert.equal(jobs()[0].dispatch.released_by_name,prefix+"supervisor");
    const {work_request_id:_w,...upd}=job(1);
    await call("PATCH",`/jobs/${j1.id}`,pl,{...upd,expected_change_no:1,status:"planned"},400);
    const frozen=await call("PATCH",`/jobs/${j1.id}`,pl,{...upd,expected_change_no:1},409);
    assert.match(frozen.fout,/intrekking/);
    await call("POST",`/jobs/${j1.id}/revoke`,pl,{expected_change_no:1,reason:"Herplannen",password:"demo"},403);
    await call("POST",`/jobs/${j1.id}/revoke`,mg,{expected_change_no:1,reason:"Herplannen",password:"fout"},403);
    const rv=await call("POST",`/jobs/${j1.id}/revoke`,mg,{expected_change_no:1,reason:"Herplannen",password:"demo"});
    assert.equal(rv.batchnummer,nrs[0]);
    const cn=await call("POST",`/jobs/${j2.id}/cancel-released`,sv,{expected_change_no:1,reason:"Vervalt",password:"demo"});
    assert.equal(cn.status,"cancelled");
    const detail=await call("GET",`/jobs/${j1.id}`,pl);
    assert.deepEqual(detail.history.map((h:any)=>h.to_status),["planned","dispatched","planned"]);
    assert.equal(detail.dispatches[0].revoke_reason,"Herplannen");
    assert.equal(detail.responses[0].batchnummer,nrs[0]);
    // Start via de bestaande invoerroute met het toegekende nummer; ingetrokken werk start niet (D120/D122).
    const {rows:[{code:eerste}]}=await beheerDb.query("SELECT code FROM fabriek.processtap WHERE id=fabriek.route_eerste($1,'batch')",[product]);
    const opa=await login("operator.a","PC-01");
    const geweigerd=await verzoek("POST","/registraties",opa,{stapcode:eerste,batchnummer:nrs[0]});
    assert.equal(geweigerd.status,409,JSON.stringify(geweigerd.body)); assert.match(geweigerd.body.fout,/niet \(meer\) uitgegeven/);
    const opnieuw=await call("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[j1.id],expected_released_ids:[j1.id],rush:false,reason:null,valid_until:null,password:"demo"});
    assert.equal(opnieuw.items[0].batchnummer,nrs[0]);
    // #188 (D201): werk van een latere dag start pas als de ploegleider het naar voren haalt.
    const teVroeg=await verzoek("POST","/registraties",opa,{stapcode:eerste,batchnummer:nrs[0]});
    assert.equal(teVroeg.status,409); assert.match(teVroeg.body.fout,/staat pas op 01-05-2027 gepland/);
    const nu=(await call("GET",`/jobs/${j1.id}`,sv)).job;
    await call("POST",`/jobs/${j1.id}/advance`,sv,{request_id:randomUUID(),expected_change_no:nu.change_no,reason:"Fictief: gat in het plan",password:"demo"});
    const gestart=await verzoek("POST","/registraties",opa,{stapcode:eerste,batchnummer:nrs[0]});
    assert.equal(gestart.status,201,JSON.stringify(gestart.body));
    assert.equal((await call("GET",`/jobs/${j1.id}`,pl)).job.status,"in_execution");
    const lopend=await call("POST",`/jobs/${j1.id}/revoke`,mg,{expected_change_no:4,reason:"Te laat",password:"demo"},409);
    assert.match(lopend.fout,/Gestart werk/);
    await call("POST",`/jobs/${j1.id}/cancel`,pl,{expected_change_no:4,reason:"x"},409);
    await call("POST",`/orders/${o.id}/cancel`,pl,{expected_change_no:1,reason:"Open werk"},409);
    await call("GET",`/jobs/${j1.id}`,op,undefined,403);
    // Bestaande dagplanning blijft werken (D120).
    assert.equal((await verzoek("GET","/planning/week",pl)).status!==404,true);
  });
});

describe("#120.5 conflictproces geweigerde offline invoer (D124/C4)", () => {
  test("#169 pakket 1 (D167): eigen achtergebleven invoer bevestigen; ploegleider stuurt invoer van een collega naar beoordeling", async () => {
    const opa=await login("operator.a","PC-01");
    // Het tijdstip volgens de pc: operator.a werkt op deze pc; daarna loggen de ploegleiders hier in (G-169-B2 N01, G-169-B3 N04).
    const moment=new Date().toISOString();
    await new Promise(r=>setTimeout(r,5));
    const svPc=await login("mes.supervisor","PC-01");
    const sv2=await login("mes.supervisor.b","PC-01");
    const ids=(await beheerDb.query("SELECT g.id AS user_id,o.id AS operator_id FROM fabriek.gebruiker g JOIN fabriek.operator o ON o.gebruiker_id=g.id WHERE g.gebruikersnaam='operator.a'")).rows[0];
    const svId=(await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.supervisor'")).rows[0].id;
    // 1. Eigen invoer bevestigen: alleen het juiste wachtwoord; niets wordt vastgelegd.
    const eigen="/conflicten/offline-invoer/eigen-bevestigen";
    assert.equal((await verzoek("POST",eigen,opa,{wachtwoord:"fout"})).status,403);
    assert.equal((await verzoek("POST",eigen,opa,{wachtwoord:"demo",extra:1})).status,400);
    const ok=await verzoek("POST",eigen,opa,{wachtwoord:"demo"});
    assert.equal(ok.status,200,JSON.stringify(ok.body)); assert.deepEqual(ok.body,{status:"ok"});
    // 2. Ploegleider stuurt de invoer van de afwezige operator naar beoordeling.
    const route="/conflicten/offline-invoer/achtergebleven";
    const key=randomUUID(), payload={waarden:[{veldcode:"P",gemeten:7}],batchnummer:"B-FICT-169",stapcode:"PS1"};
    const regel={path:"/registraties/"+randomUUID()+"/waarden",request_key:key,registered_at:moment,payload,...ids};
    const body={reden:"Fictief: collega is naar huis",wachtwoord:"demo",regels:[regel]};
    assert.equal((await verzoek("POST",route,opa,{...body,regels:[{...regel,user_id:svId,operator_id:null}]})).status,403,"een operator stuurt geen invoer van een ander door");
    assert.equal((await verzoek("POST",route,svPc,{...body,reden:"x"})).status,400);
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[]})).status,400);
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,path:"/auth/login"}]})).status,422,"alleen wachtrijpaden");
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,payload:{wachtwoord:"fictief-geheim-169"}}]})).status,400,"geen wachtwoord als zaak");
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,user_id:svId,operator_id:null}]})).status,403,"eigen invoer bevestig je zelf");
    assert.equal((await verzoek("POST",route,svPc,{...body,wachtwoord:"fout"})).status,403);
    const r=await verzoek("POST",route,svPc,body);
    assert.equal(r.status,200,JSON.stringify(r.body));
    assert.equal(r.body.status,"recorded"); assert.equal(r.body.cases.length,1); assert.equal(r.body.cases[0].request_key,key);
    const {rows:[z]}=await beheerDb.query("SELECT * FROM fabriek.execution_input_case WHERE id=$1",[r.body.cases[0].case_id]);
    // #170 (D174): alleen de velden die de route kent; batchnummer en stapcode horen niet bij een meting.
    assert.equal(z.reason_code,"leftover_input"); assert.equal(z.status,"open"); assert.deepEqual(z.payload,{waarden:payload.waarden});
    assert.equal(z.user_id,ids.user_id); assert.equal(z.operator_id,ids.operator_id); assert.equal(z.submitted_by,svId);
    assert.equal(z.reason,"Fictief: collega is naar huis"); assert.equal(z.batchnummer,null); assert.equal(z.stapcode,null);
    // Bij een start horen ze wel bij de route: dan blijven ze in de inhoud en vullen ze de zaak.
    const startCase=await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),path:"/registraties",payload:{id:randomUUID(),stapcode:"PS1",batchnummer:"B-FICT-169",onbekend:1}}]});
    assert.equal(startCase.status,200,JSON.stringify(startCase.body));
    const {rows:[zs]}=await beheerDb.query("SELECT payload,batchnummer,stapcode FROM fabriek.execution_input_case WHERE id=$1",[startCase.body.cases[0].case_id]);
    assert.deepEqual([zs.batchnummer,zs.stapcode,"onbekend" in zs.payload],["B-FICT-169","PS1",false]);
    assert.equal(new Date(z.registered_at).toISOString(),moment); assert.ok(z.pc_id);
    const {rows:[{n:leak}]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.execution_input_case c WHERE c::text LIKE '%fictief-geheim-169%'");
    assert.equal(leak,0,"geen wachtwoord bewaard");
    assert.equal(z.origin_verified,true,"operator.a logde op deze pc in: herkomst bevestigd");
    // G-169-B1 V03: een persoon die nooit op deze pc werkte, komt als onbevestigde bewering in de zaak.
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('mes.fictief.afwezig','operator',fabriek.wachtwoord_hash('demo'))");
    await beheerDb.query("INSERT INTO fabriek.operator(naam,gebruiker_id) SELECT 'Fictief afwezig',id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.fictief.afwezig'");
    const d=(await beheerDb.query("SELECT g.id AS user_id,o.id AS operator_id FROM fabriek.gebruiker g JOIN fabriek.operator o ON o.gebruiker_id=g.id WHERE g.gebruikersnaam='mes.fictief.afwezig'")).rows[0];
    const dKey=randomUUID();
    const dCase=await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:dKey,...d}]});
    assert.equal(dCase.status,200,JSON.stringify(dCase.body));
    assert.equal((await beheerDb.query("SELECT origin_verified FROM fabriek.execution_input_case WHERE id=$1",[dCase.body.cases[0].case_id])).rows[0].origin_verified,false);
    const verified=async (row:any)=>{
      const res=await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),...row}]});
      assert.equal(res.status,200,JSON.stringify(res.body));
      return (await beheerDb.query("SELECT origin_verified,user_id,operator_id FROM fabriek.execution_input_case WHERE id=$1",[res.body.cases[0].case_id])).rows[0];
    };
    // G-169-B2 N01: alleen een inlog of sessie op deze pc rond het tijdstip van de invoer telt, niet een oude.
    await beheerDb.query("INSERT INTO fabriek.inlogpoging(gebruikersnaam,pc,uitkomst,op) VALUES ('mes.fictief.afwezig','PC-01','gelukt',now()-interval '400 days')");
    assert.equal((await verified(d)).origin_verified,false,"een inlog van 400 dagen geleden bevestigt niets");
    assert.equal((await verified({...d,registered_at:new Date(Date.now()-400*864e5+60e3).toISOString()})).origin_verified,true,"wel een inlog vlak voor de invoer");
    assert.equal((await verified({registered_at:new Date(Date.now()-400*864e5).toISOString()})).origin_verified,false,"operator.a werkte toen niet op deze pc");
    assert.equal((await verified({registered_at:new Date(Date.now()+2*864e5).toISOString()})).origin_verified,false,"tijdstip in de toekomst");
    assert.equal((await verified({registered_at:null})).origin_verified,false,"geen tijdstip");
    // G-169-B3 N04: logde na die persoon iemand anders op deze pc in, dan bevestigt de eerdere inlog niets meer.
    const t0=Date.now()-400*864e5;
    await beheerDb.query("INSERT INTO fabriek.inlogpoging(gebruikersnaam,pc,uitkomst,op) VALUES ('mes.supervisor.b','PC-01','gelukt',$1)",[new Date(t0+3600e3)]);
    assert.equal((await verified({...d,registered_at:new Date(t0+5*3600e3).toISOString()})).origin_verified,false,"na de inlog van een ander");
    assert.equal((await verified({...d,registered_at:new Date(t0+60e3).toISOString()})).origin_verified,true,"vóór de inlog van een ander");
    assert.equal((await verified({...ids,registered_at:new Date(Date.now()+5*60e3).toISOString()})).origin_verified,false,"ploegleiders logden na operator.a in, vóór dit tijdstip");
    // G-169-B3 N05: een gedeeld account (D6/D53) bevestigt nooit een persoon, ook niet met een eigen inlog op deze pc.
    const shared=(await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash,gedeeld) VALUES ('mes.fictief.gedeeld','operator',fabriek.wachtwoord_hash('demo'),true) RETURNING id")).rows[0].id;
    const t1=Date.now()-2*864e5;
    await beheerDb.query("INSERT INTO fabriek.inlogpoging(gebruikersnaam,pc,uitkomst,op) VALUES ('mes.fictief.gedeeld','PC-01','gelukt',$1)",[new Date(t1)]);
    assert.equal((await verified({user_id:shared,operator_id:null,registered_at:new Date(t1+60e3).toISOString()})).origin_verified,false,"gedeeld account");
    // G-169-B2 N02: een naam zonder eigen account (zoals bij het oude gedeelde account, D53) gaat als onbevestigde zaak door.
    const loose=(await beheerDb.query("INSERT INTO fabriek.operator(naam) VALUES ('Fictieve naam zonder account') RETURNING id")).rows[0].id;
    // Op een tijdstip waarop het account wel op deze pc ingelogd was: de naam is toch niet bevestigd.
    const viaShared=await verified({user_id:d.user_id,operator_id:loose,registered_at:new Date(Date.now()-400*864e5+60e3).toISOString()});
    assert.deepEqual([viaShared.origin_verified,viaShared.user_id,viaShared.operator_id],[false,d.user_id,loose],"naam bij een gedeeld account");
    const nameOnly=await verified({user_id:null,operator_id:loose});
    assert.deepEqual([nameOnly.origin_verified,nameOnly.user_id],[false,null],"alleen een naam");
    assert.equal((await verified({user_id:null,operator_id:d.operator_id})).origin_verified,false,"naam met account, persoon niet meegestuurd");
    const wrongName=await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),user_id:d.user_id,operator_id:ids.operator_id}]});
    assert.equal(wrongName.status,422,"naam van een ander account blijft geweigerd");
    const svOperator=(await beheerDb.query("SELECT id FROM fabriek.operator WHERE gebruiker_id=$1",[svId])).rows[0]?.id;
    if (svOperator) assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),user_id:null,operator_id:svOperator}]})).status,403,"eigen naam zonder persoon blijft eigen invoer");
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),user_id:null,operator_id:randomUUID()}]})).status,422,"onbekende naam");
    // G-169-B1 V02: alleen wachtrijpaden; de productbevoegdheid volgt het pad, nooit de inhoud.
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,request_key:randomUUID(),path:"/registraties/"+randomUUID()}]})).status,422);
    const {rows:[productStep]}=await beheerDb.query("SELECT id,product_id FROM fabriek.stapregistratie WHERE product_id IS NOT NULL LIMIT 1");
    if (productStep) {
      const scoped="mes.product.supervisor";
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[scoped]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'shift_supervisor',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[scoped,productStep.product_id]);
      await beheerDb.query("INSERT INTO fabriek.operator(naam,gebruiker_id) SELECT 'Fictieve productploegleider',id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[scoped]);
      const scopedPc=await login(scoped,"PC-01");
      const viaContent={...regel,request_key:randomUUID(),path:"/batches",payload:{id:randomUUID(),registratieId:productStep.id}};
      assert.equal((await verzoek("POST",route,scopedPc,{...body,regels:[viaContent]})).status,403,"inhoud geeft geen productbevoegdheid");
      const viaPath={...regel,request_key:randomUUID(),path:"/registraties/"+productStep.id+"/waarden"};
      const okScoped=await verzoek("POST",route,scopedPc,{...body,regels:[viaPath]});
      assert.equal(okScoped.status,200,JSON.stringify(okScoped.body));
    }
    // Hetzelfde nog eens: dezelfde zaak. Andere inhoud onder dezelfde sleutel: geweigerd.
    const again=await verzoek("POST",route,svPc,body);
    assert.equal(again.status,200); assert.equal(again.body.cases[0].case_id,z.id); assert.equal(again.body.cases[0].case_status,"open");
    // #170 (D174): een ander bekend veld (een onbekend veld wordt niet bewaard en maakt de inhoud dus niet anders).
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,payload:{...payload,waarden:[{veldcode:"P",gemeten:8}]}}]})).status,409);
    assert.equal((await verzoek("POST",route,svPc,{...body,regels:[{...regel,payload:{...payload,stapcode:"PS2"}}]})).status,200,"alleen een onbekend veld anders: dezelfde zaak");
    // De oorspronkelijke persoon ziet zijn zaak; de beoordelaar ziet wie haar stuurde.
    assert.ok((await verzoek("GET","/conflicten/offline-invoer/mijn",opa)).body.some((x:any)=>x.id===z.id));
    const lijst=await verzoek("GET","/conflicten/offline-invoer",sv2);
    assert.ok(lijst.body.some((x:any)=>x.id===z.id && x.submitted_by==="mes.supervisor" && x.user==="operator.a" && x.origin_verified===true),JSON.stringify(lijst.body).slice(0,300));
    // G-169-B1 V06: wie doorstuurde en of de herkomst bevestigd is, zijn onveranderlijk.
    await assert.rejects(beheerDb.query("UPDATE fabriek.execution_input_case SET submitted_by=NULL WHERE id=$1",[z.id]),/onveranderlijk/);
    await assert.rejects(beheerDb.query("UPDATE fabriek.execution_input_case SET origin_verified=false WHERE id=$1",[z.id]),/onveranderlijk/);
    // Wie de zaak stuurde, sluit haar niet zelf af; een andere ploegleider wel.
    const af="/conflicten/offline-invoer/"+z.id+"/afhandelen";
    const own=await verzoek("POST",af,svPc,{besluit:"handled",reden:"Fictief nagekeken",wachtwoord:"demo"});
    assert.equal(own.status,403,JSON.stringify(own.body));
    const done=await verzoek("POST",af,sv2,{besluit:"handled",reden:"Fictief nagekeken",wachtwoord:"demo"});
    assert.equal(done.status,200,JSON.stringify(done.body)); assert.equal(done.body.status,"handled");
  });

  test("wachtrijverzoek dat de server weigert: één zaak met volledige inhoud, geautoriseerd afgehandeld", async () => {
    const opa=await login("operator.a","PC-01");
    const {rows:[bestaand]}=await beheerDb.query("SELECT batchnummer FROM fabriek.batch ORDER BY batchnummer LIMIT 1");
    const body={id:randomUUID(),batchnummer:bestaand.batchnummer};
    const koppen={"x-batchgui-moment":"2026-11-29T06:00:00.000Z","x-batchgui-verzonden":new Date().toISOString()};
    const eerste=await verzoek("POST","/batches",opa,body,koppen);
    const tweede=await verzoek("POST","/batches",opa,body,koppen);
    assert.ok(eerste.status>=400 && eerste.status===tweede.status,JSON.stringify([eerste,tweede]));
    // Interactief (zonder wachtrijkop) geen zaak; het pilotoverzicht houdt de weigering wel bij.
    await verzoek("POST","/batches",opa,{id:randomUUID(),batchnummer:bestaand.batchnummer});
    let zaken:any[]=[];
    for (let i=0;i<40 && zaken.length===0;i++) {
      zaken=(await beheerDb.query("SELECT * FROM fabriek.execution_input_case WHERE request_key=$1",[body.id])).rows;
      if (!zaken.length) await new Promise(r=>setTimeout(r,50));
    }
    assert.equal(zaken.length,1,"één zaak bij herhaalde synchronisatie");
    const z=zaken[0];
    assert.deepEqual(z.payload,body);
    assert.equal(z.source_path,"/batches"); assert.equal(z.batchnummer,bestaand.batchnummer); assert.equal(z.http_status,eerste.status);
    assert.equal(new Date(z.registered_at).toISOString(),"2026-11-29T06:00:00.000Z"); assert.ok(z.received_at); assert.ok(z.reason);
    const {rows:[{n:zonderKop}]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.execution_input_case WHERE source_path='/batches' AND registered_at IS NULL");
    assert.equal(zonderKop,0);
    const naam="mes.conflict.supervisor";
    await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[naam]);
    await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,'shift_supervisor' FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[naam]);
    const sv=await login(naam);
    assert.equal((await verzoek("GET","/conflicten/offline-invoer",opa)).status,403);
    const lijst=await verzoek("GET","/conflicten/offline-invoer",sv);
    assert.equal(lijst.status,200,JSON.stringify(lijst.body));
    assert.ok(lijst.body.some((x:any)=>x.id===z.id && x.status==="open" && x.user==="operator.a"));
    // D166: uitzondering bij niet-verzonden invoer; volledig verloop met een echte lotstap staat in portaal/e2e/lotvorming.mjs.
    const {rows:[step]}=await beheerDb.query("SELECT id FROM fabriek.stapregistratie WHERE batch_id IS NOT NULL LIMIT 1");
    if (step) {
      const svPc=await login("mes.supervisor","PC-01");
      const exceptionPath=`/registraties/${step.id}/middelen/uitzondering`, exception={id:randomUUID(),aantal:1,reden:"Fictieve reden",wachtwoord:"demo"};
      assert.equal((await verzoek("POST",exceptionPath,opa,exception)).status,403,"operator maakt geen uitzondering");
      assert.equal((await verzoek("POST",exceptionPath,svPc,{...exception,reden:"x"})).status,400);
      assert.equal((await verzoek("POST",exceptionPath,svPc,{...exception,aantal:0})).status,400);
      assert.equal((await verzoek("POST",exceptionPath,svPc,exception)).status,409,"alleen in een lotstap");
      // #169 pakket 3 (D172): gebruikt middel melden alleen in een lotstap, met een vaste vorm; het volledige verloop staat in lotvorming.mjs.
      const reportPath=`/registraties/${step.id}/middelen/gemeld`, report={id:randomUUID(),eis:"LIJN",middel:"M1"};
      assert.equal((await verzoek("POST",reportPath,svPc,{...report,extra:1})).status,400,"D172 vaste vorm");
      assert.equal((await verzoek("POST",reportPath,svPc,report,koppen)).status,409,"D172 alleen in een lotstap");
      // G-163-B2 N05: ook met de kop van de wachtrij wordt een geweigerd verzoek met wachtwoord nergens als zaak bewaard.
      const secret="fictief-geheim-n05";
      const secretPaths:[string,unknown][]=[[exceptionPath,{...exception,id:randomUUID(),wachtwoord:secret}],[exceptionPath,{id:randomUUID(),reden:"x",wachtwoord:secret}],
        ["/registraties/"+randomUUID()+"/middelen",{id:randomUUID(),eis:"LIJN",middel:"M1",wachtwoord:secret}],
        ["/registraties/"+randomUUID()+"/middelen/gemeld",{id:randomUUID(),eis:"LIJN",middel:"M1",wachtwoord:secret}],
        ["/conflicten/offline-invoer/"+randomUUID()+"/afhandelen",{besluit:"handled",reden:"Fictieve reden",wachtwoord:secret}],["/batches",{id:randomUUID(),batchnummer:bestaand.batchnummer,extra:{wachtwoord:secret}}]];
      for (const [p,b] of secretPaths) assert.ok((await verzoek("POST",p,svPc,b,koppen)).status>=400,p);
      const control={id:randomUUID(),batchnummer:bestaand.batchnummer};
      await verzoek("POST","/batches",opa,control,koppen);
      for (let i=0;i<40;i++) { if ((await beheerDb.query("SELECT 1 FROM fabriek.execution_input_case WHERE request_key=$1",[control.id])).rowCount) break; await new Promise(r=>setTimeout(r,50)); }
      const {rows:[leak]}=await beheerDb.query("SELECT count(*) FILTER (WHERE c::text LIKE '%'||$1||'%')::int AS n,count(*) FILTER (WHERE request_key=$2)::int AS control FROM fabriek.execution_input_case c",[secret,control.id]);
      assert.deepEqual(leak,{n:0,control:1},"geen wachtwoord in een zaak; gewone wachtrijinvoer nog wel bewaard");
    }
    const pad="/conflicten/offline-invoer/"+z.id+"/afhandelen";
    assert.equal((await verzoek("POST",pad,sv,{besluit:"rejected",reden:"x",wachtwoord:"demo"})).status,400);
    assert.equal((await verzoek("POST",pad,sv,{besluit:"rejected",reden:"Fictief: bestaand nummer",wachtwoord:"fout"})).status,403);
    const ok=await verzoek("POST",pad,sv,{besluit:"rejected",reden:"Fictief: bestaand nummer",wachtwoord:"demo"});
    assert.equal(ok.status,200,JSON.stringify(ok.body)); assert.equal(ok.body.status,"rejected");
    assert.equal((await verzoek("POST",pad,sv,{besluit:"handled",reden:"Tweede besluit",wachtwoord:"demo"})).status,409);
    const {rows:[na]}=await beheerDb.query("SELECT status,payload FROM fabriek.execution_input_case WHERE id=$1",[z.id]);
    assert.equal(na.status,"rejected"); assert.deepEqual(na.payload,body);
    // #161 (D164): eigenaargebonden opvraag per verzoek (pad, sleutel en moment), zonder tijdvenster.
    const status=(t:string,requests:unknown)=>verzoek("POST","/conflicten/offline-invoer/status",t,{requests});
    const moment=koppen["x-batchgui-moment"];
    // Fictief verouderen; de onveranderlijkheidstrigger alleen binnen deze testtransactie overslaan (G-161-B2 N10).
    const oud=await beheerDb.connect();
    try {
      await oud.query("BEGIN");
      await oud.query("SET LOCAL session_replication_role=replica");
      const veroudering=await oud.query("UPDATE fabriek.execution_input_case SET received_at=now()-interval '30 days' WHERE id=$1",[z.id]);
      assert.equal(veroudering.rowCount,1);
      await oud.query("COMMIT");
    } catch (e) { await oud.query("ROLLBACK"); throw e; } finally { oud.release(); }
    const {rows:[{dagen}]}=await beheerDb.query("SELECT extract(day FROM now()-received_at)::int AS dagen FROM fabriek.execution_input_case WHERE id=$1",[z.id]);
    assert.ok(dagen>=29,"precies deze zaak is 30 dagen oud");
    const eigen=await status(opa,[{path:"/batches",request_key:body.id,registered_at:moment},{path:"/batches",request_key:randomUUID(),registered_at:moment}]);
    assert.equal(eigen.status,200,JSON.stringify(eigen.body));
    assert.deepEqual(eigen.body,[{path:"/batches",request_key:body.id,registered_at:moment,case_id:z.id,status:"rejected",payload:body}],"alleen het eigen, gevonden verzoek, met inhoud; ook na 30 dagen");
    // G-161-B3 P08: een ongeldige kalenderdatum treft alleen dat ene verzoek; een gelijk tijdstip in een andere schrijfwijze telt.
    const calendarCheck=await status(opa,[{path:"/batches",request_key:body.id,registered_at:"2026-02-31T06:00:00.000Z"},{path:"/batches",request_key:body.id,registered_at:moment}]);
    assert.equal(calendarCheck.status,200,JSON.stringify(calendarCheck.body));
    assert.deepEqual(calendarCheck.body.map((x:any)=>x.registered_at),[moment],"ongeldige datum alleen overgeslagen");
    const timeZoneVariant=await status(opa,[{path:"/batches",request_key:body.id,registered_at:"2026-11-29T07:00:00.000+01:00"}]);
    assert.deepEqual(timeZoneVariant.body.map((x:any)=>[x.case_id,x.registered_at]),[[z.id,"2026-11-29T07:00:00.000+01:00"]],"zelfde tijdstip, andere timeZoneVariant; gevraagde schrijfwijze terug");
    assert.deepEqual((await status(sv,[{path:"/batches",request_key:body.id,registered_at:moment}])).body,[],"zaak van een ander: geen antwoord");
    assert.deepEqual((await status(opa,[{path:"/lots",request_key:body.id,registered_at:moment}])).body,[],"ander pad: geen antwoord");
    assert.deepEqual((await status(opa,[{path:"/batches",request_key:body.id,registered_at:"2026-11-29T06:00:01.000Z"}])).body,[],"ander moment (hergebruikte sleutel): geen antwoord");
    assert.deepEqual((await status(opa,[{path:"/batches",request_key:body.id,registered_at:"geen-datum-maar-wel-lang"}])).body,[],"ongeldig moment: geen antwoord");
    assert.equal((await status(opa,[{path:"/batches",request_key:body.id}])).status,400,"moment verplicht");
    assert.equal((await status(opa,[{path:"/batches",request_key:"x".repeat(201),registered_at:moment}])).status,400);
    assert.equal((await status(opa,[{path:"/batches",request_key:body.id,registered_at:moment,extra:1}])).status,400,"extra veld in een verzoek");
    assert.equal((await status(opa,Array.from({length:101},()=>({path:"/batches",request_key:randomUUID(),registered_at:moment})))).status,400);
    assert.equal((await verzoek("POST","/conflicten/offline-invoer/status",opa,{requests:[],extra:1})).status,400);
    // Inhoud zonder id: de eigen verzoeksleutel uit de kop (alleen UUID) wordt de zaaksleutel.
    const headerKey=randomUUID();
    const zonderId=await verzoek("POST","/batches",opa,{batchnummer:bestaand.batchnummer},{...koppen,"x-batchgui-request-key":headerKey.toUpperCase()});
    assert.ok(zonderId.status>=400,JSON.stringify(zonderId));
    let gevonden:any[]=[];
    for (let i=0;i<40 && !gevonden.length;i++) {
      gevonden=(await status(opa,[{path:"/batches",request_key:headerKey,registered_at:moment}])).body;
      if (!gevonden.length) await new Promise(r=>setTimeout(r,50));
    }
    assert.equal(gevonden.length,1,"zaak op de eigen verzoeksleutel");
    assert.equal(gevonden[0].status,"open");
    assert.deepEqual(gevonden[0].payload,{batchnummer:bestaand.batchnummer},"opgeslagen inhoud mee terug (P07)");
    // Een zaak zonder geldig moment wordt nooit bevestigd.
    const keyWithoutMoment=randomUUID();
    await beheerDb.query("SELECT fabriek.execution_input_case_record(NULL,(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='operator.a'),NULL,'/batches',409,'Fictief','{}'::jsonb,'geen-tijd',$1,NULL,NULL)",[keyWithoutMoment]);
    assert.deepEqual((await status(opa,[{path:"/batches",request_key:keyWithoutMoment,registered_at:moment}])).body,[],"zaak zonder moment: geen antwoord");
    // Ongeldige kop: de server valt terug op de bestaande hash; die zaak bestaat echt (G-161-B2 N10).
    const ongeldigBody={batchnummer:bestaand.batchnummer,notitie:"fictief-ongeldige-kop-"+randomUUID()};
    const ongeldig=await verzoek("POST","/batches",opa,ongeldigBody,{...koppen,"x-batchgui-request-key":"geen-uuid"});
    assert.ok(ongeldig.status>=400);
    const {rows:[{id:opaId}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='operator.a'");
    const hash=createHash("sha256").update(JSON.stringify([opaId,"/batches",moment,ongeldigBody])).digest("hex");
    let opHash:any[]=[];
    for (let i=0;i<40 && !opHash.length;i++) {
      // #170 (D174): notitie is geen veld van /batches en wordt niet bewaard; daarom op de verwachte sleutel zoeken.
      opHash=(await beheerDb.query("SELECT request_key,payload FROM fabriek.execution_input_case WHERE request_key=$1",[hash])).rows;
      if (!opHash.length) await new Promise(r=>setTimeout(r,50));
    }
    assert.deepEqual(opHash.map(r=>r.request_key),[hash],"een ongeldige kop wordt nooit de sleutel; de hash wel");
    assert.deepEqual(opHash[0].payload,{batchnummer:bestaand.batchnummer},"de sleutel komt uit de volledige inhoud, bewaard zijn alleen bekende velden");
  });

  test("D174 #170 alleen bekende velden in een zaak; #177 zaakstatus van deze pc zonder inhoud", async () => {
    const opa=await login("operator.a","PC-01");
    const koppen={"x-batchgui-moment":"2026-12-02T06:00:00.000Z","x-batchgui-verzonden":new Date().toISOString()};
    const wachtOp=async (key:string)=>{
      for (let i=0;i<40;i++) { const {rows}=await beheerDb.query("SELECT * FROM fabriek.execution_input_case WHERE request_key=$1",[key]); if (rows.length) return rows[0]; await new Promise(r=>setTimeout(r,50)); }
      assert.fail("geen zaak voor "+key);
    };
    // #170: onbekende velden (bovenaan, in een lijst en in een geneste waarde) worden niet bewaard; bekende velden wel, ook met een foute
    // waarde. Een object op een plek waar de route een getal verwacht, valt weg.
    const meetId=randomUUID(), regId=randomUUID();
    const meting={waarden:[{id:meetId,veldcode:"P",gemeten:"geen getal",onbekend:"fictief-170-a"},{veldcode:"Q",gemeten:2,setting:{diep:"fictief-170-b"}}],extra:{x:"fictief-170-c"}};
    const r1=await verzoek("POST",`/registraties/${regId}/waarden`,opa,meting,{...koppen,"x-batchgui-request-key":meetId});
    assert.ok(r1.status>=400,JSON.stringify(r1));
    const z1=await wachtOp(meetId);
    assert.deepEqual(z1.payload,{waarden:[{id:meetId,veldcode:"P",gemeten:"geen getal"},{veldcode:"Q",gemeten:2}]},JSON.stringify(z1.payload));
    const {rows:[{n:onbekend}]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.execution_input_case c WHERE c.payload::text LIKE '%fictief-170-%'");
    assert.equal(onbekend,0,"geen onbekend veld bewaard");
    // G-170-B1 V01: een route zonder inhoudsschema kent geen enkel veld; de zaak krijgt een lege inhoud.
    const afKey=randomUUID();
    const afPad=`/registraties/${randomUUID()}/afronden`;
    const af0=await verzoek("POST",afPad,opa,{onbekend:"fictief-170-e",diep:{lijst:[{x:"fictief-170-f"}]},batchnummer:"B-FICT-V07-A",stapcode:"FICT-V07-A"},{...koppen,"x-batchgui-request-key":afKey});
    assert.ok(af0.status>=400,JSON.stringify(af0));
    const zaf=await wachtOp(afKey);
    assert.deepEqual(zaf.payload,{},"geen schema: lege inhoud");
    // G-170-B2 V07: ook batchnummer en stapcode alleen uit bekende velden, in de zaak én in het pilotoverzicht.
    const geweigerd=async (pad:string)=>{
      for (let i=0;i<40;i++) { const {rows}=await beheerDb.query("SELECT batchnummer,stapcode FROM fabriek.geweigerde_invoer WHERE pad=$1",[pad]); if (rows.length) return rows; await new Promise(r=>setTimeout(r,50)); }
      assert.fail("geen geweigerde invoer voor "+pad);
    };
    assert.deepEqual([zaf.batchnummer,zaf.stapcode],[null,null],"afronden: onbekend batchnummer en stapcode niet in de zaak");
    assert.deepEqual((await geweigerd(afPad)).map(r=>[r.batchnummer,r.stapcode]),[[null,null]],"afronden: ook niet in het pilotoverzicht");
    const wPad=`/registraties/${randomUUID()}/waarden`, wKey=randomUUID();
    await verzoek("POST",wPad,opa,{waarden:[{veldcode:"P",gemeten:1}],batchnummer:"B-FICT-V07-B",stapcode:"FICT-V07-B"},{...koppen,"x-batchgui-request-key":wKey});
    const zw=await wachtOp(wKey);
    assert.deepEqual([zw.batchnummer,zw.stapcode],[null,null],"waarden: onbekend batchnummer en stapcode niet in de zaak");
    assert.deepEqual((await geweigerd(wPad)).map(r=>[r.batchnummer,r.stapcode]),[[null,null]],"waarden: ook niet in het pilotoverzicht");
    const {rows:[{n:v07}]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.geweigerde_invoer WHERE batchnummer LIKE 'B-FICT-V07%' OR stapcode LIKE 'FICT-V07%'");
    assert.equal(v07,0);
    // Een onbekend adres antwoordt in de vaste vorm { fout } (V02: zo onderscheidt de pc een echte weigering).
    const unknownPath=await verzoek("POST","/bestaat-niet-fictief",opa,{});
    assert.equal(unknownPath.status,404); assert.equal(typeof unknownPath.body.fout,"string");
    // Een route met vaste vorm: bekende velden blijven volledig (D18).
    await bestaandeBatch("B-2099-1700");
    const batchBody={id:randomUUID(),batchnummer:"B-2099-1700"};
    await verzoek("POST","/batches",opa,batchBody,koppen);
    const zb=await wachtOp(batchBody.id);
    assert.deepEqual(zb.payload,batchBody,"bekende velden volledig bewaard");
    assert.equal(zb.batchnummer,"B-2099-1700","bekend batchnummer: kolom gevuld");
    assert.ok((await geweigerd("/batches")).some(r=>r.batchnummer==="B-2099-1700"),"bekend batchnummer ook in het pilotoverzicht");
    // Doorgestuurde achtergebleven invoer: begrensd op de route van die regel.
    const svPc=await login("mes.supervisor","PC-01");
    const ids=(await beheerDb.query("SELECT g.id AS user_id,o.id AS operator_id FROM fabriek.gebruiker g JOIN fabriek.operator o ON o.gebruiker_id=g.id WHERE g.gebruikersnaam='operator.a'")).rows[0];
    const fwKey=randomUUID();
    const fw=await verzoek("POST","/conflicten/offline-invoer/achtergebleven",svPc,{reden:"Fictief: collega is weg",wachtwoord:"demo",regels:[{path:`/registraties/${randomUUID()}/waarden`,
      request_key:fwKey,registered_at:koppen["x-batchgui-moment"],payload:{waarden:[{veldcode:"P",gemeten:3,onbekend:"fictief-170-d"}],extra:1},...ids}]});
    assert.equal(fw.status,200,JSON.stringify(fw.body));
    const {rows:[zf]}=await beheerDb.query("SELECT payload FROM fabriek.execution_input_case WHERE id=$1",[fw.body.cases[0].case_id]);
    assert.deepEqual(zf.payload,{waarden:[{veldcode:"P",gemeten:3}]},"doorgestuurde inhoud begrensd");
    // #177: alleen de status van zaken van deze pc; geen inhoud, naam of reden; alleen met een persoonlijke sessie.
    const route="/conflicten/offline-invoer/zaakstatus";
    const st=await verzoek("POST",route,opa,{cases:[z1.id,fw.body.cases[0].case_id,randomUUID()]});
    assert.equal(st.status,200,JSON.stringify(st.body));
    assert.deepEqual([...st.body].sort((a:any,b:any)=>a.case_id.localeCompare(b.case_id)),
      [{case_id:z1.id,status:"open"},{case_id:fw.body.cases[0].case_id,status:"open"}].sort((a,b)=>a.case_id.localeCompare(b.case_id)));
    const opb=await login("operator.b","PC-02");
    assert.deepEqual((await verzoek("POST",route,opb,{cases:[z1.id]})).body,[],"een andere pc ziet de zaak niet");
    assert.equal((await verzoek("POST",route,opa,{cases:[]})).status,400);
    assert.equal((await verzoek("POST",route,opa,{cases:["geen-uuid"]})).status,400);
    assert.equal((await verzoek("POST",route,opa,{cases:[z1.id],extra:1})).status,400);
    assert.equal((await verzoek("POST",route,opa,{cases:Array.from({length:101},()=>randomUUID())})).status,400);
    assert.equal((await verzoek("POST",route,undefined,{cases:[z1.id]})).status,401);
    // Afgehandeld: de pc ziet de nieuwe status.
    const sv=await login("mes.supervisor");
    const af=await verzoek("POST",`/conflicten/offline-invoer/${z1.id}/afhandelen`,sv,{besluit:"rejected",reden:"Fictief afgewezen",wachtwoord:"demo"});
    assert.equal(af.status,200,JSON.stringify(af.body));
    assert.deepEqual((await verzoek("POST",route,opa,{cases:[z1.id]})).body,[{case_id:z1.id,status:"rejected"}]);
  });
});

describe("#120.6 gecontroleerde wijzigingen Control Recipe API (D124/C7)", () => {
  test("aanvragen, exacte goedkeuring, activering als nieuwe revisie, geen zelfgoedkeuring", async () => {
    const prefix="mes.crchange.";
    for (const [name,role] of [["planner","production_planner"],["supervisor","shift_supervisor"],["engineer","engineering_approver"],["quality","quality_approver"]] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role]);
    }
    const {rows:[{id:product}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[{id:planner}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+"planner"]);
    const {rows:steps}=await beheerDb.query("SELECT s.id,s.code,s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",[product]);
    // Eigenaarfixture: vrijgegeven recept met twee receptfasen in twee processtappen; de tweede heeft een procesgrens.
    const c=await beheerDb.connect();
    let hal:string, kg:string, rel:string;
    try {
      await c.query("BEGIN");
      const q=async(sql:string,args:unknown[]=[])=>(await c.query(sql,args)).rows[0]?.id as string;
      const ent=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('CRC-ENT','E','enterprise') RETURNING id");
      const site=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CRC-SITE','S','site',$1) RETURNING id",[ent]);
      hal=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CRC-HAL','Hal','area',$1) RETURNING id",[site]);
      const dim=await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) ON CONFLICT DO NOTHING RETURNING id")
        ?? await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)");
      const kind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'CRC-MASS','Massa','ratio') RETURNING id",[dim]);
      kg=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'CRC-KG','kg','Kilogram') RETURNING id",[kind]);
      const veld=await q("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES ($1,'CRC-DRUK','Druk','procesparameter','bar',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1) RETURNING id",[steps[1].id]);
      const veld1=await q("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen,verplicht) VALUES ($1,'CRC-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1,false) RETURNING id",[steps[0].id]);
      await c.query("SET LOCAL session_replication_role = replica");
      const rec=await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'CRC-MAIN',$2) RETURNING id",[product,planner]);
      const ver=await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id",[rec,planner]);
      const root=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES ($1,'procedure','P','Procedure',1) RETURNING id",[ver]);
      const up=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",[ver,root]);
      const op=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'unit_procedure','operation','OP','Operatie',1) RETURNING id",[ver,up]);
      const ph=[] as string[];
      for (const [i,code] of [[1,"PH1"],[2,"PH2"]] as const) {
        ph.push(await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'operation','phase',$3,$3,$4) RETURNING id",[ver,op,code,i]));
        await c.query("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES ($1,$2,$3,$4,$5,'batch')",[ver,ph[i-1],steps[i-1].id,steps[i-1].code,steps[i-1].naam]);
      }
      await c.query("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)",[ver,kg]);
      await c.query("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)",[ver]);
      const par=await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES ($1,$2,'DRUK','Druk','decimal','bar','per batch',true,'productie',false) RETURNING id",[ver,ph[1]]);
      await c.query("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',70,90,'fixed')",[ver,par]);
      await c.query(`INSERT INTO fabriek.recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                     SELECT $1,$2,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM fabriek.veld f WHERE f.id=$3`,[ver,par,veld]);
      // #120.7: optionele parameter in de eerste stap met doelwaarde en procesgrens.
      const par1=await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES ($1,$2,'TEMP','Temperatuur','decimal','°C','per batch',false,'productie',false) RETURNING id",[ver,ph[0]]);
      await c.query("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES ($1,$2,'decimal','target',65,'fixed')",[ver,par1]);
      await c.query("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',60,70,'fixed')",[ver,par1]);
      await c.query(`INSERT INTO fabriek.recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                     SELECT $1,$2,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM fabriek.veld f WHERE f.id=$3`,[ver,par1,veld1]);
      rel=await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id",[rec,ver,planner]);
      await c.query("COMMIT");
    } finally { c.release(); }
    const [pl,sv,en,qa,op]=[await login(prefix+"planner"),await login(prefix+"supervisor"),await login(prefix+"engineer"),await login(prefix+"quality"),await login("mes.operator")];
    const wp=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
    };
    const call=async(method:string,path:string,token:string|undefined,body?:object,status=200)=>{
      const r=await verzoek(method,"/control-recipe-changes"+path,token,body);assert.equal(r.status,status,method+" "+path+" "+JSON.stringify(r.body));return r.body;
    };
    const o=await wp("POST","/orders",pl,{product_id:product,requested_quantity:"2000",measurement_unit_id:kg,due_at:"2027-06-30T04:00:00Z",priority:5,external_reference:null,description:""},201);
    await wp("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    const r=await wp("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:4,description:"Lot"},201);
    const start=new Date(Date.now()-3600e3).toISOString(), eind=new Date(Date.now()+7*3600e3).toISOString();
    const j=await wp("POST","/jobs",pl,{work_request_id:r.id,recipe_release_id:rel,planned_quantity:"1000",measurement_unit_id:kg,planned_start:start,planned_end:eind,sequence:1},201);
    const out=await wp("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[j.id],expected_released_ids:[j.id],rush:false,reason:null,valid_until:null,password:"demo"});
    assert.equal(out.status,"completed",JSON.stringify(out));
    const {rows:[{batch_id:batch}]}=await beheerDb.query("SELECT batch_id FROM fabriek.job_order WHERE id=$1",[j.id]);
    const aanvraag=(over:object={})=>({id:randomUUID(),batch_id:batch,item_kind:"parameter_limit",item_code:"DRUK",limit_category:"process_limit",change_class:3,
      new_value:{target_value:null,lower_value:"72",upper_value:"88"},reason:"Fictieve aanpassing persdruk",supersedes_id:null,password:"demo",...over});
    await call("GET","/",undefined,undefined,401);
    assert.equal((await call("POST","/",sv,aanvraag(),409)).fout.includes("gestarte batch"),true);
    // Echte start door een operator via de bestaande invoerroute met het toegekende nummer.
    const opa=await login("operator.a","PC-01");
    const gestart=await verzoek("POST","/registraties",opa,{stapcode:steps[0].code,batchnummer:out.items[0].batchnummer});
    assert.equal(gestart.status,201,JSON.stringify(gestart.body));
    assert.deepEqual((await call("GET","/batches",sv)).filter((b:any)=>b.batch_id===batch).map((b:any)=>b.current_revision),[2]);
    assert.deepEqual(await call("GET","/batches",en),[]);
    await call("GET",`/batches/${batch}`,op,undefined,403);
    const ctx=await call("GET",`/batches/${batch}`,sv);
    assert.deepEqual(ctx.items.map((i:any)=>[i.item_code,i.limit_category,i.change_class,i.executed]),
      [["DRUK","process_limit",3,false],["TEMP","process_limit",3,true],["TEMP","target",3,true]]);
    // #120.7: het registratiedetail toont de geldende revisie en receptwaarden; de meting wordt tegen de receptgrens gemarkeerd.
    const detail=await verzoek("GET",`/registraties/${gestart.body.id}`,opa);
    assert.equal(detail.status,200,JSON.stringify(detail.body));
    const { occurrence_identity: identity, ...recipeDetail } = detail.body.control_recipe;
    assert.ok(identity?.snapshot_id, "Historische registratielink bewijst de batchtoepassing");
    assert.deepEqual(recipeDetail,{code:"CR-"+out.items[0].batchnummer,revisie:2,baseline:"start",actuele_revisie:2,receptfase:{element_code:"PH1",element_name:"PH1"},instructies:[],middelen:[],vastgehouden:false});
    const temp=detail.body.velden.find((v:any)=>v.code==="CRC-TEMP");
    assert.deepEqual([temp.grens_min,temp.grens_max,temp.tolerantie,temp.recept.doelwaarde,temp.recept.procesgrens_min,temp.recept.procesgrens_max],[60,70,null,65,60,70]);
    assert.ok(detail.body.velden.filter((v:any)=>v.code!=="CRC-TEMP").every((v:any)=>v.recept===undefined),"alleen gekoppelde velden met receptwaarden");
    const gemeten=await verzoek("POST",`/registraties/${gestart.body.id}/waarden`,opa,{waarden:[{id:randomUUID(),veldcode:"CRC-TEMP",setting:65,gemeten:75}]});
    assert.ok(gemeten.status<300,JSON.stringify(gemeten.body));
    const na=(await verzoek("GET",`/registraties/${gestart.body.id}`,opa)).body.velden.find((v:any)=>v.code==="CRC-TEMP");
    assert.deepEqual([na.waarde.setting,na.waarde.gemeten,na.waarde.markering,na.grens_max,na.recept.doelwaarde],[65,75,"buiten_grens",70,65]);
    await call("POST","/",op,aanvraag(),403);
    await call("POST","/",sv,{...aanvraag(),actor_id:planner},400);
    await call("POST","/",sv,aanvraag({change_class:4}),422);
    await call("POST","/",sv,aanvraag({password:"fout"}),403);
    const a=aanvraag();
    const req1=await call("POST","/",sv,a);
    assert.equal(req1.status,"requested"); assert.match(req1.fingerprint,/^[0-9a-f]{64}$/);
    assert.equal((await call("POST","/",sv,a)).status,"replayed");
    await call("POST","/",sv,aanvraag({new_value:{target_value:null,lower_value:"73",upper_value:"88"}}),409);
    const lijst=await call("GET","/",en);
    assert.deepEqual(lijst.map((x:any)=>[x.id,x.status,x.can_decide,x.processtap_code,x.unit]),[[a.id,"requested",["engineering"],steps[1].code,"bar"]]);
    await call("POST",`/${a.id}/approve`,qa,{role:"quality",fingerprint:req1.fingerprint,password:"demo"},422);
    await call("POST",`/${a.id}/approve`,sv,{role:"engineering",fingerprint:req1.fingerprint,password:"demo"},403);
    await call("POST",`/${a.id}/approve`,en,{role:"engineering",fingerprint:"0".repeat(64),password:"demo"},409);
    await call("POST",`/${a.id}/approve`,en,{role:"engineering",fingerprint:req1.fingerprint,password:"fout"},403);
    const act=await call("POST",`/${a.id}/approve`,en,{role:"engineering",fingerprint:req1.fingerprint,password:"demo"});
    assert.deepEqual(act,{status:"activated",revision:3});
    const cr=await wp("GET",`/jobs/${j.id}/control-recipe`,pl);
    assert.deepEqual(cr.revisions.map((x:any)=>x.baseline),["release","start","change"]);
    const lim=(x:any)=>x.parameters[0].limits[0];
    assert.deepEqual([lim(cr.revisions[1]).lower_value,lim(cr.revisions[2]).lower_value,lim(cr.revisions[2]).source_lower],["70","72","70"]);
    assert.equal(cr.revisions[2].change.id,a.id);
    await call("POST",`/${a.id}/approve`,en,{role:"engineering",fingerprint:req1.fingerprint,password:"demo"},409);
    // Intrekken door de aanvrager; een ander kan dat niet.
    const b=aanvraag({new_value:{target_value:null,lower_value:"74",upper_value:"86"}});
    await call("POST","/",sv,b);
    await call("POST",`/${b.id}/withdraw`,en,{reason:"Fictief"},403);
    assert.deepEqual(await call("POST",`/${b.id}/withdraw`,sv,{reason:"Fictief: niet meer nodig"}),{status:"withdrawn"});
    assert.deepEqual((await call("GET","/?open=false",sv)).map((x:any)=>x.status).sort(),["activated","withdrawn"]);
    const {rows:[{n}]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.recipe_parameter_limit l JOIN fabriek.recipe_parameter p ON p.id=l.parameter_id WHERE p.code='DRUK' AND l.lower_value=70");
    assert.ok(n>=1,"Master Recipe ongewijzigd");

    const paperJob = await wp("POST", "/jobs", pl, {
      work_request_id: r.id, recipe_release_id: rel, planned_quantity: "1000", measurement_unit_id: kg,
      planned_start: start, planned_end: eind, sequence: 2,
    }, 201);
    const paperRelease = await wp("POST", "/releases", sv, {
      request_id: randomUUID(), job_order_ids: [paperJob.id], expected_released_ids: [paperJob.id],
      rush: false, reason: null, valid_until: null, password: "demo",
    });
    assert.equal(paperRelease.status, "completed", JSON.stringify(paperRelease));
    const paperBatch = paperRelease.items[0].batchnummer;
    const transcriber = await login("ploegleider1", "PC-02");
    const paperChoices = await verzoek("GET", "/nalevering/keuzes", transcriber);
    assert.equal(paperChoices.status, 200);
    // The full suite's earlier execution-binding fixture adds a required field to this step.
    // Supply its fictitious reading when present; isolated execution has no such field.
    const { rows: [bindingFixture] } = await beheerDb.query(`SELECT EXISTS (
      SELECT 1 FROM fabriek.veld WHERE processtap_id=$1 AND code='API-B-TEMP' AND actief AND verplicht
    ) AS present`, [steps[0].id]);
    const paperValues = [{ veldcode: "S1.1", setting: 80, gemeten: 81 }, { veldcode: "S1.2", gemeten: 410 }];
    if (bindingFixture.present) paperValues.push({ veldcode: "API-B-TEMP", setting: 65, gemeten: 65 });
    const paper = await verzoek("POST", "/nalevering", transcriber, {
      stapcode: steps[0].code, nummer: paperBatch,
      pc: paperChoices.body.pcs.find((choice: any) => choice.naam === "PC-04").id,
      operator: paperChoices.body.operators.find((choice: any) => choice.naam === "Operator D").id,
      begin: new Date(Date.now() - 3000).toISOString(), eind: new Date(Date.now() - 1000).toISOString(),
      reden: "Fictieve papieren overdracht",
      waarden: paperValues,
      grondstoffen: [{ code: "GS-A", partij: "LEV-PAPIER-0209", hoeveelheid: 120 }],
    });
    assert.equal(paper.status, 201, JSON.stringify(paper.body));
    assert.deepEqual([paper.body.operator, paper.body.nageleverd_door, paper.body.poging], ["Operator D", "ploegleider1", 1]);
    const { rows: [paperProof] } = await beheerDb.query(`SELECT s.revision_id, s.id AS snapshot_id, s.procedural_element_id AS occurrence_id
      FROM fabriek.stapregistratie a JOIN fabriek.control_recipe_step s ON s.id=a.control_recipe_step_id WHERE a.id=$1`, [paper.body.id]);
    assert.ok(paperProof?.snapshot_id);
    assert.deepEqual(paper.body.control_recipe.occurrence_identity, paperProof);
    const eligible = await verzoek("GET", `/herbewerkingen/stappen?nummer=${paperBatch}`, qa);
    assert.equal(eligible.status, 200, JSON.stringify(eligible.body));
    const option = eligible.body.find((item: any) => item.code === steps[0].code);
    const application = { revision_id: paperProof.revision_id, snapshot_id: paperProof.snapshot_id, registration_id: paper.body.id };
    assert.deepEqual(option?.application, application);
    const reworkRequest = { nummer: paperBatch, stapcode: steps[0].code, reden: "Fictieve herbewerking", wachtwoord: "demo", application };
    assert.equal((await verzoek("POST", "/herbewerkingen", opa, reworkRequest)).status, 403);
    for (const invalid of [null, { revision_id: application.revision_id, snapshot_id: application.snapshot_id }]) {
      assert.equal((await verzoek("POST", "/herbewerkingen", qa, { ...reworkRequest, application: invalid })).status, 400);
    }
    assert.equal((await verzoek("POST", "/herbewerkingen", qa, {
      ...reworkRequest, application: { ...application, registration_id: gestart.body.id },
    })).status, 422);
    const rework = await verzoek("POST", "/herbewerkingen", qa, reworkRequest);
    assert.equal(rework.status, 201, JSON.stringify(rework.body));
    const reworked = await verzoek("POST", "/registraties", opa, {
      id: randomUUID(), stapcode: option.code, batchnummer: paperBatch,
      control_recipe_revisie_id: application.revision_id, control_recipe_stap_id: application.snapshot_id,
    });
    assert.equal(reworked.status, 201, JSON.stringify(reworked.body));
    assert.deepEqual([reworked.body.poging, reworked.body.herbewerking_start], [2, true]);
    const { rows: [boundOrder] } = await beheerDb.query(`SELECT h.stapregistratie_id, x.source_registration_id
      FROM fabriek.herbewerking h JOIN fabriek.rework_order_application x ON x.order_id=h.id WHERE h.id=$1`, [rework.body.id]);
    assert.deepEqual(boundOrder, { stapregistratie_id: reworked.body.id, source_registration_id: paper.body.id });


  });
});

describe("#149 uitvoeringskeuzes en aanpasbare instructies API (C7 klasse 1 en 2, D125)", () => {
  test("conceptbeheer in het masterrecept met scope, wijzigingsteller en weigeringen", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:[{id:pa}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[stap]}=await beheerDb.query("SELECT s.id FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",[pa]);
    const r=await verzoek("POST","/recipes/",engineer,{product_id:pa,code:"API-OPT-A",name:"API-OPT-A",description:""});
    assert.equal(r.status,201,JSON.stringify(r.body));
    const v=(await verzoek("GET","/recipes/?product_id="+pa,engineer)).body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    const prefix="/recipes/versions/"+v;
    let n=0;
    const post=async(path:string,body:object,status=201)=>{const x=await verzoek("POST",prefix+path,engineer,{expected_change_no:n,...body});assert.equal(x.status,status,path+" "+JSON.stringify(x.body));if(x.status<300&&x.body.change_no)n=x.body.change_no;return x.body;};
    const el=async(parent:string|null,kind:string,code:string)=>(await post("/procedure/elements",{parent_id:parent,kind,code,name:code,position:1,required:true})).id as string;
    const root=await el(null,"procedure","P"), up=await el(root,"unit_procedure","UP"), op=await el(up,"operation","OP"), ph=await el(op,"phase","PH");
    const par=(await post("/content/parameters",{procedural_element_id:ph,code:"DRUK",name:"Druk",data_type:"decimal",unit:"bar",frequency:"per batch",required:false,responsible_activity:"productie",critical:false,measurement_unit_id:null})).id;
    await post("/content/parameter-limits",{parameter_id:par,data_type:"decimal",category:"target",target_value:"80",lower_value:null,upper_value:null,scaling:"fixed"});
    await post("/content/parameter-limits",{parameter_id:par,data_type:"decimal",category:"process_limit",target_value:null,lower_value:"70",upper_value:"90",scaling:"fixed"});
    const i1=(await post("/requirements/instructions",{procedural_element_id:ph,code:"I1",position:1,instruction_text:"Fictieve instructie",confirmation_required:false})).id;
    const i2=(await post("/requirements/instructions",{procedural_element_id:op,code:"I2",position:1,instruction_text:"Fictieve operatie-instructie",confirmation_required:false})).id;
    const base=prefix+"/execution-options";
    assert.equal((await verzoek("GET",base)).status,401);
    assert.equal((await verzoek("GET",base,operator)).status,403);
    const keuze=(code:string,values:object,expected=n)=>verzoek("POST",base,engineer,{expected_change_no:expected,parameter_id:par,code,name:"Fictief "+code,values});
    const zonderFase=await keuze("HOOG",{target_value:"85",process_lower:"75",process_upper:"95"});
    assert.equal(zonderFase.status,422); assert.match(zonderFase.body.fout,/processtap/);
    await post("/execution-bindings/steps",{procedural_element_id:ph,processtap_id:stap.id});
    assert.equal((await keuze("HOOG",{target_value:"85",process_lower:"75",process_upper:"95"},n-1)).status,409);
    assert.equal((await keuze("HOOG",{target_value:"85",process_lower:"75",process_upper:"95",veiligheidsgrens:"1"})).status,400);
    assert.equal((await keuze("HOOG",{target_value:"8e1",process_lower:"75",process_upper:"95"})).status,400);
    const vorm=await keuze("HOOG",{target_value:"85"});
    assert.equal(vorm.status,422); assert.match(vorm.body.fout,/dezelfde grenzen/);
    const ok=await keuze("HOOG",{target_value:"85",process_lower:"75",process_upper:"95"});
    assert.equal(ok.status,201,JSON.stringify(ok.body)); n=ok.body.change_no;
    const fase=await verzoek("PUT",base+"/instructions/"+i2,engineer,{expected_change_no:n,adjustable:true});
    assert.equal(fase.status,422); assert.match(fase.body.fout,/receptfase/);
    const m=await verzoek("PUT",base+"/instructions/"+i1,engineer,{expected_change_no:n,adjustable:true});
    assert.equal(m.status,200,JSON.stringify(m.body)); assert.equal(m.body.change_no,n+1); n=m.body.change_no;
    assert.equal((await verzoek("PUT",base+"/instructions/"+i1,engineer,{expected_change_no:n,adjustable:true})).body.change_no,n,"geen wijziging zonder verschil");
    const lijst=await verzoek("GET",base,engineer);
    assert.equal(lijst.status,200,JSON.stringify(lijst.body));
    assert.deepEqual([lijst.body.adjustable_instruction_ids,lijst.body.options.map((o:any)=>[o.parameter_code,o.code,o.target_value,o.process_lower,o.process_upper,o.tolerance_lower])],
      [[i1],[["DRUK","HOOG","85","75","95",null]]]);
    const weg=await verzoek("DELETE",base+"/"+ok.body.id+"?expected_change_no="+n,engineer);
    assert.equal(weg.status,200,JSON.stringify(weg.body)); n=weg.body.change_no;
    const uit=await verzoek("PUT",base+"/instructions/"+i1,engineer,{expected_change_no:n,adjustable:false});
    assert.equal(uit.body.change_no,n+1);
    const {rows:[audit]}=await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.config_log WHERE tabel IN ('recipe_execution_option','recipe_instruction_adjustment') AND actor_origin='personal' AND (nieuw->>'recipe_version_id'=$1 OR oud->>'recipe_version_id'=$1)",[v]);
    assert.equal(audit.n,4);
  });

  test("D148: Process Engineering legt de vormingsfase en de lotgrondslagen vast", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const {rows:[{id:pa}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[batchStep]}=await beheerDb.query("SELECT s.id FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",[pa]);
    const {rows:[lotStep]}=await beheerDb.query("SELECT id FROM fabriek.processtap WHERE code='PS16'");
    const {rows:[weight]}=await beheerDb.query("SELECT id FROM fabriek.veld WHERE code='S16.2'");
    const {rows:[kg]}=await beheerDb.query("SELECT id FROM fabriek.measurement_unit WHERE symbol='kg' LIMIT 1");
    const r=await verzoek("POST","/recipes/",engineer,{product_id:pa,code:"API-LOT-D148",name:"API-LOT-D148",description:""});
    assert.equal(r.status,201,JSON.stringify(r.body));
    const v=(await verzoek("GET","/recipes/?product_id="+pa,engineer)).body.find((x:any)=>x.id===r.body.id).versions[0].id as string;
    const prefix="/recipes/versions/"+v;
    let n=0;
    const send=async(method:string,path:string,body:object,status=method==="POST"?201:200)=>{
      const x=await verzoek(method,prefix+path,engineer,{expected_change_no:n,...body});
      assert.equal(x.status,status,path+" "+JSON.stringify(x.body));
      if(x.status<300&&x.body.change_no)n=x.body.change_no;
      return x.body;
    };
    const el=async(parent:string|null,kind:string,code:string,position=1)=>(await send("POST","/procedure/elements",{parent_id:parent,kind,code,name:code,position,required:true})).id as string;
    const root=await el(null,"procedure","P"), up=await el(root,"unit_procedure","UP"), op=await el(up,"operation","OP"), ph=await el(op,"phase","PS1");
    const batchBinding=(await send("POST","/execution-bindings/steps",{procedural_element_id:ph,processtap_id:batchStep.id})).id;
    const lotUp=await el(root,"unit_procedure","UP-LOT",2), lotOp=await el(lotUp,"operation","OP-LOT"), lotPh=await el(lotOp,"phase","PS16");
    const lotBinding=(await send("POST","/execution-bindings/steps",{procedural_element_id:lotPh,processtap_id:lotStep.id})).id;
    const par=(await send("POST","/content/parameters",{procedural_element_id:lotPh,code:"S16_2",name:"Lotgewicht",data_type:"decimal",unit:"kg",frequency:"per lot",required:true,responsible_activity:"productie",critical:false,measurement_unit_id:kg?.id ?? null})).id;
    await send("POST","/content/parameter-limits",{parameter_id:par,data_type:"decimal",category:"process_limit",target_value:null,lower_value:"1520",upper_value:"1760",scaling:"fixed"});
    await send("POST","/execution-bindings/parameters",{parameter_id:par,veld_id:weight.id});
    const bindingen=await verzoek("GET",prefix+"/execution-bindings",engineer);
    assert.deepEqual(bindingen.body.step_bindings.map((b:any)=>[b.element_code,b.execution_level]).sort(),[["PS1","batch"],["PS16","lot"]]);
    const blokkades=async()=>(await beheerDb.query("SELECT code FROM fabriek.recipe_release_blockers($1) WHERE code LIKE 'lot%' ORDER BY code",[v])).rows.map((x:any)=>x.code);
    assert.deepEqual(await blokkades(),["lot_formation_invalid","lot_parameter_scale_missing"],"een recept met lotfasen vraagt vormingsfase en grondslag");
    assert.equal((await verzoek("PUT",prefix+"/requirements/lot-formation",operator,{expected_change_no:n,step_binding_id:lotBinding})).status,403);
    const fout=await verzoek("PUT",prefix+"/requirements/lot-formation",engineer,{expected_change_no:n,step_binding_id:batchBinding});
    assert.ok(fout.status>=400&&fout.status<500,JSON.stringify(fout.body)); assert.match(fout.body.fout,/lotfase/);
    await send("PUT","/requirements/lot-formation",{step_binding_id:lotBinding});
    assert.equal((await verzoek("PUT",prefix+"/requirements/lot-scales",engineer,{expected_change_no:n,parameter_id:par,category:"process_limit",basis:"per_lot"})).status,400);
    const unknownScale=await verzoek("PUT",prefix+"/requirements/lot-scales",engineer,{expected_change_no:n,parameter_id:par,category:"target",basis:"fixed"});
    assert.ok(unknownScale.status>=400&&unknownScale.status<500,JSON.stringify(unknownScale.body));
    await send("PUT","/requirements/lot-scales",{parameter_id:par,category:"process_limit",basis:"batch_count"});
    assert.deepEqual(await blokkades(),["lot_parameter_scale_invalid"],"per aantal batches vraagt een lotnorm");
    await send("POST","/requirements/lot-rules",{nominal_batch_count:4,deviation_approval_required:true});
    assert.deepEqual(await blokkades(),[],"vormingsfase en grondslag vastgelegd");
    const req=await verzoek("GET",prefix+"/requirements",engineer);
    assert.equal(req.body.lot_formation.step_binding_id,lotBinding);
    assert.deepEqual(req.body.lot_scales.map((x:any)=>[x.parameter_id,x.category,x.basis]),[[par,"process_limit","batch_count"]]);
    await send("PUT","/requirements/lot-scales",{parameter_id:par,category:"process_limit",basis:null});
    assert.deepEqual((await verzoek("GET",prefix+"/requirements",engineer)).body.lot_scales,[]);
    await send("PUT","/requirements/lot-formation",{step_binding_id:null});
    assert.equal((await verzoek("GET",prefix+"/requirements",engineer)).body.lot_formation,null);
  });

  test("keuze door de uitvoerder vóór de stap en instructieaanpassing door de Shift Supervisor", async () => {
    const prefix="mes.cropt.";
    for (const [name,role] of [["planner","production_planner"],["supervisor","shift_supervisor"]] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role]);
    }
    const {rows:[{id:product}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[{id:planner}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+"planner"]);
    const {rows:steps}=await beheerDb.query("SELECT s.id,s.code,s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",[product]);
    const c=await beheerDb.connect();
    let hal:string, kg:string, rel:string;
    try {
      await c.query("BEGIN");
      const q=async(sql:string,args:unknown[]=[])=>(await c.query(sql,args)).rows[0]?.id as string;
      const ent=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('CRO-ENT','E','enterprise') RETURNING id");
      const site=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CRO-SITE','S','site',$1) RETURNING id",[ent]);
      hal=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CRO-HAL','Hal','area',$1) RETURNING id",[site]);
      const dim=await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        ?? await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id");
      const kind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'CRO-MASS','Massa','ratio') RETURNING id",[dim]);
      kg=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'CRO-KG','kg','Kilogram') RETURNING id",[kind]);
      const veld=await q("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen,verplicht) VALUES ($1,'CRO-DRUK','Druk','procesparameter','bar',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1,false) RETURNING id",[steps[1].id]);
      await c.query("SET LOCAL session_replication_role = replica");
      const rec=await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'CRO-MAIN',$2) RETURNING id",[product,planner]);
      const ver=await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id",[rec,planner]);
      const root=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES ($1,'procedure','P','Procedure',1) RETURNING id",[ver]);
      const up=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",[ver,root]);
      const op=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'unit_procedure','operation','OP','Operatie',1) RETURNING id",[ver,up]);
      const ph=[] as string[];
      for (const [i,code] of [[1,"PH1"],[2,"PH2"]] as const) {
        ph.push(await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'operation','phase',$3,$3,$4) RETURNING id",[ver,op,code,i]));
        await c.query("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) VALUES ($1,$2,$3,$4,$5)",[ver,ph[i-1],steps[i-1].id,steps[i-1].code,steps[i-1].naam]);
      }
      await c.query("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)",[ver,kg]);
      await c.query("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)",[ver]);
      const par=await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES ($1,$2,'DRUK','Druk','decimal','bar','per batch',false,'productie',false) RETURNING id",[ver,ph[1]]);
      await c.query("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',70,90,'fixed')",[ver,par]);
      await c.query(`INSERT INTO fabriek.recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                     SELECT $1,$2,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM fabriek.veld f WHERE f.id=$3`,[ver,par,veld]);
      await c.query("INSERT INTO fabriek.recipe_execution_option(recipe_version_id,parameter_id,code,name,process_lower,process_upper) VALUES ($1,$2,'SMAL','Smal venster',75,85)",[ver,par]);
      const ins=await q("INSERT INTO fabriek.recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES ($1,$2,'I2',1,'Fictieve persinstructie',false) RETURNING id",[ver,ph[1]]);
      await c.query("INSERT INTO fabriek.recipe_instruction_adjustment(recipe_version_id,instruction_id) VALUES ($1,$2)",[ver,ins]);
      rel=await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id",[rec,ver,planner]);
      await c.query("COMMIT");
    } finally { c.release(); }
    const [pl,sv,op]=[await login(prefix+"planner"),await login(prefix+"supervisor"),await login("mes.operator")];
    const wp=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
    };
    const call=async(method:string,path:string,token:string|undefined,body?:object,status=200)=>{
      const r=await verzoek(method,"/control-recipe-changes"+path,token,body);assert.equal(r.status,status,method+" "+path+" "+JSON.stringify(r.body));return r.body;
    };
    const o=await wp("POST","/orders",pl,{product_id:product,requested_quantity:"2000",measurement_unit_id:kg,due_at:"2027-06-30T04:00:00Z",priority:5,external_reference:null,description:""},201);
    await wp("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    const r=await wp("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:4,description:"Lot"},201);
    const start=new Date(Date.now()-3600e3).toISOString(), eind=new Date(Date.now()+7*3600e3).toISOString();
    const j=await wp("POST","/jobs",pl,{work_request_id:r.id,recipe_release_id:rel,planned_quantity:"1000",measurement_unit_id:kg,planned_start:start,planned_end:eind,sequence:1},201);
    const out=await wp("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[j.id],expected_released_ids:[j.id],rush:false,reason:null,valid_until:null,password:"demo"});
    assert.equal(out.status,"completed",JSON.stringify(out));
    const {rows:[{batch_id:batch}]}=await beheerDb.query("SELECT batch_id FROM fabriek.job_order WHERE id=$1",[j.id]);
    const opa=await login("operator.a","PC-01");
    await call("GET","/options?stap="+steps[1].code,undefined,undefined,401);
    const lijst=(await call("GET","/options?stap="+steps[1].code,opa)).filter((x:any)=>x.batch_id===batch);
    assert.deepEqual(lijst.map((x:any)=>x.parameters.map((p:any)=>[p.code,p.chosen,p.options.map((k:any)=>k.code)])),[[["DRUK",null,["SMAL"]]]]);
    assert.deepEqual(await call("GET","/options?stap="+steps[1].code,pl),[]);
    const k={id:randomUUID(),batch_id:batch,parameter_code:"DRUK",option_code:"SMAL",remark:null};
    await call("POST","/options",pl,k,403);
    await call("POST","/options",opa,{...k,option_code:"BREED"},422);
    await call("POST","/options",opa,{...k,actor_id:planner},400);
    assert.deepEqual(await call("POST","/options",opa,k),{status:"activated",id:k.id,revision:2});
    assert.equal((await call("POST","/options",opa,k)).status,"replayed");
    const cr=await wp("GET",`/jobs/${j.id}/control-recipe`,pl);
    assert.deepEqual(cr.revisions.map((x:any)=>x.baseline),["release","change"]);
    assert.deepEqual([cr.revisions[1].parameters[0].limits[0].lower_value,cr.revisions[1].parameters[0].limits[0].source_lower],["75","75"]);
    // Start van de batch: startbaseline met de keuze; daarna past de Shift Supervisor de aanpasbare instructie aan.
    const gestart=await verzoek("POST","/registraties",opa,{stapcode:steps[0].code,batchnummer:out.items[0].batchnummer});
    assert.equal(gestart.status,201,JSON.stringify(gestart.body));
    const ctx=await call("GET",`/batches/${batch}`,sv);
    assert.deepEqual(ctx.items.filter((i:any)=>i.item_kind==="instruction").map((i:any)=>[i.item_code,i.change_class,i.executed,i.old_value.text]),[["I2",2,false,"Fictieve persinstructie"]]);
    const t={id:randomUUID(),batch_id:batch,item_kind:"instruction",item_code:"I2",limit_category:null,change_class:2,new_value:{text:"Fictief: langer voorspannen"},
      reason:"Fictief: verduidelijking",supersedes_id:null,password:"demo"};
    await call("POST","/",op,t,403);
    await call("POST","/",sv,{...t,password:"fout"},403);
    await call("POST","/",sv,{...t,change_class:3},422);
    assert.deepEqual((({status,revision})=>({status,revision}))(await call("POST","/",sv,t)),{status:"activated",revision:4});
    const na=await wp("GET",`/jobs/${j.id}/control-recipe`,pl);
    assert.deepEqual(na.revisions.map((x:any)=>x.baseline),["release","change","start","change"]);
    assert.deepEqual(na.revisions[3].instructions.map((x:any)=>[x.code,x.text,x.adjustable]),[["I2","Fictief: langer voorspannen",true]]);
    assert.deepEqual(na.revisions[2].instructions.map((x:any)=>x.text),["Fictieve persinstructie"]);
  });
});

describe("#121 procedure-uitvoering API (instructies, vasthouden, ISA-88-status, D128)", () => {
  test("bevestigen vóór afronden, vasthouden en vrijgeven, job order voltooid na de laatste receptfase", async () => {
    const prefix="mes.cr121.";
    for (const [name,role] of [["planner","production_planner"],["supervisor","shift_supervisor"]] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role]);
    }
    const {rows:[{id:product}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:[{id:planner}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+"planner"]);
    const {rows:steps}=await beheerDb.query("SELECT s.id,s.code,s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",[product]);
    const c=await beheerDb.connect();
    let hal:string, kg:string, rel:string;
    try {
      await c.query("BEGIN");
      const q=async(sql:string,args:unknown[]=[])=>(await c.query(sql,args)).rows[0]?.id as string;
      const ent=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('CR121-ENT','E','enterprise') RETURNING id");
      const site=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CR121-SITE','S','site',$1) RETURNING id",[ent]);
      hal=await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('CR121-HAL','Hal','area',$1) RETURNING id",[site]);
      const dim=await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        ?? await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id");
      const kind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'CR121-MASS','Massa','ratio') RETURNING id",[dim]);
      kg=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'CR121-KG','kg','Kilogram') RETURNING id",[kind]);;
      await c.query("SET LOCAL session_replication_role = replica");
      const rec=await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'CR121-MAIN',$2) RETURNING id",[product,planner]);
      const ver=await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id",[rec,planner]);
      const root=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES ($1,'procedure','P','Procedure',1) RETURNING id",[ver]);
      const up=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",[ver,root]);
      const op=await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'unit_procedure','operation','OP','Operatie',1) RETURNING id",[ver,up]);
      const ph=[] as string[];
      for (const [i,code] of [[1,"PH1"],[2,"PH2"]] as const) {
        ph.push(await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,'operation','phase',$3,$3,$4) RETURNING id",[ver,op,code,i]));
        await c.query("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES ($1,$2,$3,$4,$5,'batch')",[ver,ph[i-1],steps[i-1].id,steps[i-1].code,steps[i-1].naam]);
      }
      await c.query("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)",[ver,kg]);
      await c.query("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)",[ver]);
      await c.query("INSERT INTO fabriek.recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES ($1,$2,'I0',1,'Fictief: draag een veiligheidsbril',true)",[ver,op]);
      await c.query("INSERT INTO fabriek.recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES ($1,$2,'I1',1,'Fictief: mixer leeg controleren',true)",[ver,ph[0]]);
      rel=await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id",[rec,ver,planner]);
      await c.query("COMMIT");
    } finally { c.release(); }
    const [pl,sv]=[await login(prefix+"planner"),await login(prefix+"supervisor")];
    const wp=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
    };
    const call=async(method:string,path:string,token:string|undefined,body?:object,status=200)=>{
      const r=await verzoek(method,"/control-recipe-changes"+path,token,body);assert.equal(r.status,status,method+" "+path+" "+JSON.stringify(r.body));return r.body;
    };
    const o=await wp("POST","/orders",pl,{product_id:product,requested_quantity:"1000",measurement_unit_id:kg,due_at:"2027-06-30T04:00:00Z",priority:5,external_reference:null,description:""},201);
    await wp("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    const r=await wp("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:4,description:"Lot"},201);
    const start=new Date(Date.now()-3600e3).toISOString(), eind=new Date(Date.now()+7*3600e3).toISOString();
    const j=await wp("POST","/jobs",pl,{work_request_id:r.id,recipe_release_id:rel,planned_quantity:"1000",measurement_unit_id:kg,planned_start:start,planned_end:eind,sequence:1},201);
    const out=await wp("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[j.id],expected_released_ids:[j.id],rush:false,reason:null,valid_until:null,password:"demo"});
    assert.equal(out.status,"completed",JSON.stringify(out));
    const {rows:[{batch_id:batch}]}=await beheerDb.query("SELECT batch_id FROM fabriek.job_order WHERE id=$1",[j.id]);
    assert.equal((await call("GET",`/execution/jobs/${j.id}`,sv)).state,"ready");
    const opa=await login("operator.a","PC-01");
    const vul=async(reg:any)=>{
      const w=await verzoek("POST",`/registraties/${reg.id}/waarden`,opa,{waarden:waardenVoor(reg)});
      assert.equal(w.status,200,JSON.stringify(w.body));
      const gs=reg.grondstoffen.filter((g:any)=>g.verplicht&&!g.gebruik);
      if (gs.length) assert.equal((await verzoek("POST",`/registraties/${reg.id}/grondstoffen`,opa,{grondstoffen:gs.map((g:any)=>({id:randomUUID(),code:g.code,partij:`LEV-${g.code}-TEST`,hoeveelheid:120}))})).status,200);
    };
    const pakket=await verzoek("GET","/werkvoorraad/werkpakket",opa);
    assert.equal(pakket.status,200,JSON.stringify(pakket.body));
    const vrijgegeven=pakket.body.batches.find((x:any)=>x.batchnummer===out.items[0].batchnummer);
    assert.ok(vrijgegeven,"vrijgegeven batch in werkpakket");
    const fase=vrijgegeven.steps.find((s:any)=>s.processtap_code===steps[0].code);
    assert.ok(fase?.control_recipe_stap_id,"exacte toepassing in vrijgavebaseline");
    const workQueue = await verzoek("GET", `/werkvoorraad/${steps[0].code}`, opa);
    assert.equal(workQueue.status, 200);
    assert.equal(workQueue.body.wachtend.find((item: any) => item.nummer === vrijgegeven.batchnummer)?.recipe_application_required, true);
    const startverzoek={id:randomUUID(),stapcode:steps[0].code,batchnummer:vrijgegeven.batchnummer,
      control_recipe_revisie_id:vrijgegeven.control_recipe.revision_id,control_recipe_stap_id:fase.control_recipe_stap_id};
    const sessie=async (naam:string)=>{
      const {rows:[r]}=await beheerDb.query(`SELECT x.id,x.session_proof,o.id AS operator,p.id AS pc
        FROM fabriek.execution_session_login($1,'demo','PC-01') x
        LEFT JOIN fabriek.operator o ON o.gebruiker_id=x.id
        CROSS JOIN fabriek.pc p WHERE p.naam='PC-01'`,[naam]);
      assert.ok(r?.session_proof);
      return r;
    };
    const [persoon,anderPersoon,annuleerder]=await Promise.all(
      ["operator.a","operator.b",prefix+"supervisor"].map(sessie));
    const [eerste,tweede]=await Promise.all([db.connect(),db.connect()]);
    const {rows:[{pid:eerstePid}]}=await eerste.query("SELECT pg_backend_pid() AS pid");
    const {rows:[{pid:tweedePid}]}=await tweede.query("SELECT pg_backend_pid() AS pid");
    const begin=async (tx:typeof eerste,persoon:Awaited<ReturnType<typeof sessie>>,
        niveau:"READ COMMITTED"|"REPEATABLE READ"|"SERIALIZABLE"="READ COMMITTED")=>{
      await tx.query(`BEGIN ISOLATION LEVEL ${niveau}`);
      await tx.query("SET LOCAL statement_timeout = '15s'");
      await tx.query("SET LOCAL search_path = fabriek,public");
      await tx.query("SELECT execution_bind_transaction($1,$2)",[persoon.session_proof,persoon.id]);
    };
    const wachtOp=async (wachtend:number,blokkerend:number)=>{
      for(let i=0;i<100;i++){
        const {rows:[r]}=await beheerDb.query("SELECT $2=ANY(pg_blocking_pids($1)) AS wacht",[wachtend,blokkerend]);
        if(r.wacht) return;
        await new Promise(resolve=>setTimeout(resolve,25));
      }
      assert.fail("Verwachte blokkade tussen beide transacties ontbreekt");
    };
    const startExpliciet=(tx:typeof eerste,wie:typeof persoon,code:string,rev:string,stap:string,id:string)=>
      tx.query("SELECT execution_occurrence_start($1,$2,$3,$4,$5,$6,$7) AS id",[code,batch,rev,stap,wie.pc,wie.operator,id]);
    const startCompatibel=(tx:typeof eerste,wie:typeof persoon,code:string,id:string)=>
      tx.query("SELECT execution_step_start($1,$2,NULL,$3,$4,$5) AS id",[code,batch,wie.pc,wie.operator,id]);
    const {rows:[{change_no:dispatchNo}]}=await beheerDb.query("SELECT change_no FROM fabriek.job_order WHERE id=$1",[j.id]);
    const annuleer=(tx:typeof eerste)=>tx.query(
      "SELECT work_release_cancel_confirmed($1,$2,'Fictief auditconflict','demo') AS resultaat",[j.id,dispatchNo]);
    try {
      await begin(eerste,persoon);
      const zelfdeAccount=begin(tweede,persoon);
      void zelfdeAccount.catch(()=>{});
      await wachtOp(tweedePid,eerstePid);
      await eerste.query("ROLLBACK");
      await zelfdeAccount;
      await tweede.query("ROLLBACK");

      // Annulering houdt het batcheslot. Na rollback kan de wachtende start invoegen.
      await begin(eerste,annuleerder);
      assert.equal((await annuleer(eerste)).rows[0].resultaat.status,"cancelled");
      await begin(tweede,persoon);
      const naRollback=startCompatibel(tweede,persoon,steps[0].code,randomUUID());
      void naRollback.catch(()=>{});
      await wachtOp(tweedePid,eerstePid);
      await eerste.query("ROLLBACK");
      assert.equal((await naRollback).rowCount,1);
      await tweede.query("ROLLBACK");

      // Pauzeer start op zijn eerste slot, vóór het jobslot. Een annuleerder
      // die de job al zou bezitten veroorzaakt hier een wachtcyclus.
      const startTx=await beheerDb.connect();
      try {
        await begin(startTx,persoon);
        const {rows:[{pid}]}=await startTx.query("SELECT pg_backend_pid() AS pid");
        await startTx.query("SELECT id FROM batch WHERE id=$1 FOR UPDATE",[batch]);
        await startTx.query("SET LOCAL ROLE mes_app");
        await begin(tweede,annuleerder);
        const naStart=annuleer(tweede);
        void naStart.catch(()=>{});
        await wachtOp(tweedePid,pid);
        assert.equal((await startCompatibel(startTx,persoon,steps[0].code,randomUUID())).rowCount,1);
        await startTx.query("ROLLBACK");
        assert.equal((await naStart).rows[0].resultaat.status,"cancelled");
        await tweede.query("ROLLBACK");
      } finally {
        await startTx.query("ROLLBACK");
        startTx.release();
      }
      const {rows:[r]}=await beheerDb.query(`SELECT j.status,j.change_no,
        (SELECT count(*) FROM fabriek.stapregistratie WHERE batch_id=j.batch_id) AS registraties
        FROM fabriek.job_order j WHERE j.id=$1`,[j.id]);
      assert.deepEqual(r,{status:"dispatched",change_no:dispatchNo,registraties:0});
    } finally {
      await Promise.all([eerste.query("ROLLBACK"),tweede.query("ROLLBACK")]);
      eerste.release();
      tweede.release();
    }

    for (const invalid of [
      { ...startverzoek, control_recipe_stap_id: undefined },
      { ...startverzoek, control_recipe_revisie_id: undefined },
      { ...startverzoek, control_recipe_stap_id: null },
      { ...startverzoek, control_recipe_revisie_id: null },
      { ...startverzoek, control_recipe_stap_id: null, control_recipe_revisie_id: null },
    ]) {
      assert.equal((await verzoek("POST", "/registraties", opa, invalid)).status, 400,
        "An incomplete or null identity cannot start by process step code");
    }
    const s1=await verzoek("POST","/registraties",opa,startverzoek);
    assert.equal(s1.status,201,JSON.stringify(s1.body));
    assert.deepEqual([s1.body.id,s1.body.poging],[startverzoek.id,1]);
    const herhaald=await verzoek("POST","/registraties",opa,startverzoek);
    assert.deepEqual([herhaald.status,herhaald.body.id],[200,startverzoek.id]);
    // W66: een collega was net eerder; de melding zegt wie, met dezelfde status als voorheen.
    const teLaat=await verzoek("POST","/registraties",opa,{...startverzoek,id:randomUUID()});
    assert.equal(teLaat.status,409,JSON.stringify(teLaat.body));
    assert.match(teLaat.body.fout,new RegExp(`^.+ is al bezig met .+ van ${startverzoek.batchnummer}$`));
    const {rows:[bewijs]}=await beheerDb.query(`SELECT s.id AS stap_id,s.revision_id,s.procedural_element_id,
          a.procedural_element_id=s.procedural_element_id AND a.procedural_element_id=o.procedural_element_id AS toepassing_klopt
        FROM fabriek.stapregistratie a JOIN fabriek.control_recipe_step s ON s.id=a.control_recipe_step_id
        JOIN fabriek.execution_occurrence_request r ON r.registration_id=a.id
        JOIN fabriek.control_recipe_step o ON o.id=r.requested_step_id WHERE a.id=$1`,[startverzoek.id]);
    assert.ok(bewijs?.toepassing_klopt,"logische toepassing vastgelegd over de startbaseline");
    assert.deepEqual(s1.body.control_recipe.occurrence_identity, {
      revision_id: bewijs.revision_id, snapshot_id: bewijs.stap_id, occurrence_id: bewijs.procedural_element_id,
    });
    assert.deepEqual(herhaald.body.control_recipe.occurrence_identity, s1.body.control_recipe.occurrence_identity);
    const runningJob = await call("GET", `/execution/jobs/${j.id}`, sv);
    const runningPhase = runningJob.phases.find((phase: any) => phase.snapshot_id === bewijs.stap_id);
    assert.deepEqual([runningJob.revision_id, runningPhase?.occurrence_id, runningPhase?.last_registration_id,
      runningPhase?.last_attempt, runningPhase?.progress_state],
      [bewijs.revision_id, bewijs.procedural_element_id, startverzoek.id, 1, "running"]);
    assert.notEqual(bewijs.stap_id,startverzoek.control_recipe_stap_id);
    assert.notEqual(bewijs.revision_id,startverzoek.control_recipe_revisie_id);
    const andereSnapshot=await verzoek("POST","/registraties",opa,{...startverzoek,
      control_recipe_revisie_id:bewijs.revision_id,control_recipe_stap_id:bewijs.stap_id});
    assert.equal(andereSnapshot.status,422,JSON.stringify(andereSnapshot.body));
    assert.match(andereSnapshot.body.fout,/ander startverzoek/);
    const zonderSnapshot={id:startverzoek.id,stapcode:startverzoek.stapcode,batchnummer:startverzoek.batchnummer};
    assert.equal((await verzoek("POST","/registraties",opa,zonderSnapshot)).status,422);
    // Fictieve rij in de vorm van vóór 0203. Het 0199-verzoekbewijs blijft opgesteld
    // door de echte startfunctie en blijft tijdens deze fixturebewerking intact.
    const historie=await beheerDb.connect();
    try {
      await historie.query("BEGIN");
      await historie.query("SET LOCAL session_replication_role = replica");
      await historie.query(`UPDATE fabriek.stapregistratie
        SET control_recipe_step_id=NULL,procedural_element_id=NULL WHERE id=$1`,[startverzoek.id]);
      await historie.query("COMMIT");
    } finally {
      await historie.query("ROLLBACK");
      historie.release();
    }
    assert.equal((await verzoek("POST","/registraties",opa,zonderSnapshot)).status,422);
    assert.equal((await verzoek("POST","/registraties",opa,startverzoek)).status,200);

    const retry=await db.connect();
    try {
      await begin(retry,annuleerder);
      await assert.rejects(annuleer(retry),{code:"40001"});
    } finally {
      await retry.query("ROLLBACK");
      retry.release();
    }
    assert.deepEqual(s1.body.control_recipe.instructies.map((i:any)=>[i.code,i.receptfase,i.bevestigen,i.bevestigd_op]),[["I0",false,true,null],["I1",true,true,null]]);
    assert.equal(s1.body.control_recipe.vastgehouden,false);
    await vul(s1.body);
    const te_vroeg=await verzoek("POST",`/registraties/${s1.body.id}/afronden`,opa);
    assert.equal(te_vroeg.status,409,JSON.stringify(te_vroeg.body)); assert.match(te_vroeg.body.fout,/Nog niet bevestigd: instructie I0, I1/);
    const bev=(code:string,tekst:string,id=randomUUID())=>verzoek("POST",`/registraties/${s1.body.id}/instructies`,opa,{id,code,tekst});
    assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/instructies`,undefined,{id:randomUUID(),code:"I0",tekst:"x"})).status,401);
    assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/instructies`,opa,{id:randomUUID(),code:"I0",tekst:"x",operator_id:planner})).status,400);
    const ander=await bev("I1","Oude tekst");
    assert.equal(ander.status,409); assert.match(ander.body.fout,/ondertussen gewijzigd|laad/);
    const id0=randomUUID();
    const b0=await bev("I0","Fictief: draag een veiligheidsbril",id0);
    assert.equal(b0.status,200,JSON.stringify(b0.body));
    assert.equal(b0.body.control_recipe.instructies[0].bevestigd_door,"Operator A");
    assert.equal((await bev("I0","Fictief: draag een veiligheidsbril",id0)).status,200,"herhaald verzoek uit de wachtrij");
    assert.equal((await bev("I1","Fictief: mixer leeg controleren")).status,200);
    assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/afronden`,opa)).status,200);
    assert.equal((await call("GET",`/execution/jobs/${j.id}`,sv)).state,"running");
    // Vasthouden door de ploegleider: geen nieuwe stap tot vrijgeven.
    const h={id:randomUUID(),batch_id:batch,reason:"Fictief: controle leiding",password:"demo"};
    await call("POST","/holds",opa,h,403);
    await call("POST","/holds",sv,{...h,password:"fout"},403);
    await call("POST","/holds",sv,{...h,reason:"x"},400);
    assert.deepEqual(await call("POST","/holds",sv,h),{status:"held",id:h.id});
    assert.equal((await call("GET","/execution",sv)).find((x:any)=>x.batch_id===batch).state,"held");
    const geweigerd=await verzoek("POST","/registraties",opa,{stapcode:steps[1].code,batchnummer:out.items[0].batchnummer});
    assert.equal(geweigerd.status,409,JSON.stringify(geweigerd.body)); assert.match(geweigerd.body.fout,/vastgehouden/);
    const vrij={request_id:randomUUID(),reason:"Fictief: leiding in orde",password:"demo"};
    await call("POST",`/holds/${h.id}/release`,opa,vrij,403);
    assert.equal((await call("POST",`/holds/${h.id}/release`,sv,vrij)).status,"released");
    assert.equal((await call("POST",`/holds/${h.id}/release`,sv,vrij)).status,"replayed");
    const code=steps[1].code;
    const {rows:[snapshot]}=await beheerDb.query(`SELECT x.id,x.revision_id FROM fabriek.control_recipe_step x
      WHERE x.revision_id=fabriek.control_recipe_current_revision($1) AND x.processtap_code=$2`,[batch,code]);
    assert.ok(snapshot?.id);
    const [a,b]=await Promise.all([db.connect(),db.connect()]);
    const {rows:[{pid:aPid}]}=await a.query("SELECT pg_backend_pid() AS pid");
    const {rows:[{pid:bPid}]}=await b.query("SELECT pg_backend_pid() AS pid");
    const schrijf=(tx:typeof a,expliciet:boolean,wie:typeof persoon,id:string)=>expliciet
      ? startExpliciet(tx,wie,code,snapshot.revision_id,snapshot.id,id)
      : startCompatibel(tx,wie,code,id);
    const {rows:[{id:stapId}]}=await beheerDb.query("SELECT id FROM fabriek.processtap WHERE code=$1",[code]);
    const bewijsPoging=async(tx:typeof a|null,id:string)=>{
      // De link is alleen leesbaar voor de beheerverbinding na commit.
      const {rows:[r]}=await (tx??beheerDb).query(`SELECT count(*) AS aantal,min(poging) AS poging,
        bool_and(id=$3) AS doel FROM fabriek.stapregistratie WHERE batch_id=$1 AND processtap_id=$2`,[batch,stapId,id]);
      assert.deepEqual(r,{aantal:1,poging:1,doel:true});
    };
    const winnaarId=randomUUID();
    try {
      for(const niveau of ["REPEATABLE READ","SERIALIZABLE"] as const){
        for(const expliciet of [true,false]){
          await begin(b,anderPersoon,niveau);
          await begin(a,persoon);
          await schrijf(a,!expliciet,persoon,randomUUID());
          const geweigerd=schrijf(b,expliciet,anderPersoon,randomUUID());
          void geweigerd.catch(()=>{});
          await wachtOp(bPid,aPid);
          await a.query("ROLLBACK");
          await assert.rejects(geweigerd,{code:"25001"});
          await b.query("ROLLBACK");
        }
      }
      for(const explicietEerst of [true,false]){
        const eersteId=explicietEerst?randomUUID():winnaarId;
        const tweedeId=randomUUID();
        await begin(a,persoon);
        await begin(b,anderPersoon);
        assert.equal((await schrijf(a,explicietEerst,persoon,eersteId)).rows[0].id,eersteId);
        const wacht=schrijf(b,!explicietEerst,anderPersoon,tweedeId);
        void wacht.catch(()=>{});
        await wachtOp(bPid,aPid);
        if(explicietEerst){
          await bewijsPoging(a,eersteId);
          await a.query("ROLLBACK");
          assert.equal((await wacht).rows[0].id,tweedeId);
          await bewijsPoging(b,tweedeId);
        }else{
          await a.query("COMMIT");
          await assert.rejects(wacht,{code:"P0001"});
        }
        await b.query("ROLLBACK");
      }
      await bewijsPoging(null,winnaarId);
      assert.equal((await beheerDb.query(`SELECT count(*) AS n FROM fabriek.control_recipe_execution_link l
        JOIN fabriek.stapregistratie r ON r.id=l.stapregistratie_id
        WHERE r.batch_id=$1 AND r.processtap_id=$2 AND l.stapregistratie_id=$3 AND l.revision_id=$4`,
      [batch,stapId,winnaarId,snapshot.revision_id])).rows[0].n,1);
    } finally {
      await Promise.all([a.query("ROLLBACK"),b.query("ROLLBACK")]);
      a.release();
      b.release();
    }
    const s2=await verzoek("POST","/registraties",opa,{id:winnaarId,stapcode:code,batchnummer:out.items[0].batchnummer});
    assert.equal(s2.status,200,JSON.stringify(s2.body));
    assert.equal(s2.body.id,winnaarId);
    assert.deepEqual(s2.body.control_recipe.instructies.map((i:any)=>i.code),["I0"]);
    await vul(s2.body);
    assert.equal((await verzoek("POST",`/registraties/${s2.body.id}/instructies`,opa,{id:randomUUID(),code:"I0",tekst:"Fictief: draag een veiligheidsbril"})).status,200);
    assert.equal((await verzoek("POST",`/registraties/${s2.body.id}/afronden`,opa)).status,200);
    const eind_=await call("GET",`/execution/jobs/${j.id}`,sv);
    assert.deepEqual([eind_.state,eind_.job_status,eind_.phases.map((f:any)=>f.status),eind_.holds.length],["complete","completed",["done","done"],1]);
    const det=await wp("GET",`/jobs/${j.id}`,pl);
    assert.equal(det.history.at(-1).to_status,"completed");
    assert.equal((await call("GET","/execution",sv)).some((x:any)=>x.batch_id===batch),false,"voltooid werk staat niet meer in het overzicht");
    assert.equal((await verzoek("GET",`/control-recipe-changes/execution/jobs/${j.id}`,await login("mes.engineer"))).status,403);
  });

  test("#122 offline werkpakket, tijdstipregel bij vasthouden en eigen zaken (D129)", async () => {
    const sv=await login("mes.cr121.supervisor");
    const pl=await login("mes.cr121.planner");
    const {rows:[{id:rel}]}=await beheerDb.query("SELECT r.id FROM fabriek.recipe_release r JOIN fabriek.master_recipe m ON m.id=r.master_recipe_id WHERE m.code='CR121-MAIN'");
    const {rows:[{id:kg}]}=await beheerDb.query("SELECT id FROM fabriek.measurement_unit WHERE code='CR121-KG'");
    const {rows:[{id:hal}]}=await beheerDb.query("SELECT id FROM fabriek.equipment_hierarchy WHERE code='CR121-HAL'");
    const {rows:[{id:product}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:steps}=await beheerDb.query("SELECT s.code FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",[product]);
    const wp=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
    };
    const o=await wp("POST","/orders",pl,{product_id:product,requested_quantity:"1000",measurement_unit_id:kg,due_at:"2027-07-30T04:00:00Z",priority:5,external_reference:null,description:""},201);
    await wp("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    const r=await wp("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:4,description:"Lot"},201);
    const j=await wp("POST","/jobs",pl,{work_request_id:r.id,recipe_release_id:rel,planned_quantity:"1000",measurement_unit_id:kg,
      planned_start:new Date(Date.now()-3600e3).toISOString(),planned_end:new Date(Date.now()+7*3600e3).toISOString(),sequence:1},201);
    const out=await wp("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[j.id],expected_released_ids:[j.id],rush:false,reason:null,valid_until:null,password:"demo"});
    const nr=out.items[0].batchnummer;
    const opa=await login("operator.a","PC-01");
    assert.equal((await verzoek("GET","/werkvoorraad/werkpakket")).status,401);
    const pak=await verzoek("GET","/werkvoorraad/werkpakket",opa);
    assert.equal(pak.status,200,JSON.stringify(pak.body));
    const b=pak.body.batches.find((x:any)=>x.batchnummer===nr);
    assert.ok(b,"vrijgegeven batch in het werkpakket");
    assert.deepEqual([b.state,b.held,b.control_recipe.code,b.steps.map((s:any)=>[s.processtap_code,s.instructions.map((i:any)=>i.code)])],
      ["ready",false,"CR-"+nr,[[steps[0].code,["I0","I1"]],[steps[1].code,["I0"]]]]);
    assert.ok(Date.parse(pak.body.offline_valid_until)-Date.parse(pak.body.issued_at)<=12*3600e3+1000);
    assert.equal((await verzoek("GET","/werkvoorraad/werkpakket",await login("mes.engineer"))).body.batches.some((x:any)=>x.batchnummer===nr),false);
    // Batchstart, daarna vasthouden; een offline start van vóór het vasthouden wordt bij synchronisatie verwerkt.
    const s1=await verzoek("POST","/registraties",opa,{stapcode:steps[0].code,batchnummer:nr});
    assert.equal(s1.status,201,JSON.stringify(s1.body));
    assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/waarden`,opa,{waarden:waardenVoor(s1.body)})).status,200);
    const gs=s1.body.grondstoffen.filter((g:any)=>g.verplicht&&!g.gebruik);
    if (gs.length) assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/grondstoffen`,opa,{grondstoffen:gs.map((g:any)=>({id:randomUUID(),code:g.code,partij:`LEV-${g.code}-TEST`,hoeveelheid:120}))})).status,200);
    for (const i of s1.body.control_recipe.instructies)
      assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/instructies`,opa,{id:randomUUID(),code:i.code,tekst:i.tekst})).status,200);
    assert.equal((await verzoek("POST",`/registraties/${s1.body.id}/afronden`,opa)).status,200);
    await new Promise(r=>setTimeout(r,1500));
    const gedaan=new Date().toISOString();
    await new Promise(r=>setTimeout(r,1500));
    const {rows:[{id:batch}]}=await beheerDb.query("SELECT id FROM fabriek.batch WHERE batchnummer=$1",[nr]);
    const h={id:randomUUID(),batch_id:batch,reason:"Fictief: controle",password:"demo"};
    assert.equal((await verzoek("POST","/control-recipe-changes/holds",sv,h)).status,200);
    const nu=await verzoek("POST","/registraties",opa,{stapcode:steps[1].code,batchnummer:nr});
    assert.equal(nu.status,409,"start na het vasthouden geweigerd");
    const offline=await verzoek("POST","/registraties",opa,{id:randomUUID(),stapcode:steps[1].code,batchnummer:nr},
      {"x-batchgui-moment":gedaan,"x-batchgui-verzonden":new Date().toISOString()});
    assert.equal(offline.status,201,"offline start van vóór het vasthouden: "+JSON.stringify(offline.body));
    // Eigen zaken: alleen de eigen geweigerde acties.
    const {rows:[{id:opUser}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='operator.a'");
    const sleutel="api-122-"+randomUUID();
    await beheerDb.query("SELECT fabriek.execution_input_case_record(NULL,$1,NULL,'/registraties',409,'Fictief: geweigerd','{}'::jsonb,now()::text,$2,$3,$4)",[opUser,sleutel,nr,steps[1].code]);
    const mijn=await verzoek("GET","/conflicten/offline-invoer/mijn",opa);
    assert.equal(mijn.status,200,JSON.stringify(mijn.body));
    assert.ok(mijn.body.some((z:any)=>z.batchnummer===nr&&z.reason==="Fictief: geweigerd"&&z.status==="open"&&!("payload" in z)));
    // #161 (keuze A): de eigen verzoeksleutel komt mee, zodat de pc de lokale kopie na afhandeling kan opruimen.
    assert.ok(mijn.body.some((z:any)=>z.batchnummer===nr&&z.request_key===sleutel),JSON.stringify(mijn.body));
    // #160 H1 (0287, D175): de zaak noemt batch en stap; vervolginvoer die op het vasthouden wordt geweigerd ook.
    const vervolg=await verzoek("POST",`/registraties/${s1.body.id}/afronden`,await login("operator.b","PC-02"),undefined,{"x-batchgui-moment":new Date().toISOString(),"x-batchgui-verzonden":new Date().toISOString()});
    assert.equal(vervolg.status>=400&&vervolg.status<500,true,String(vervolg.status));
    // De server legt de zaak vast ná het antwoord (onResponse); even wachten hoort hier dus bij.
    const opB=await login("operator.b","PC-02"); let vanB:any;
    for (let i=0;!vanB&&i<40;i++) { if (i) await new Promise(r=>setTimeout(r,100));
      vanB=(await verzoek("GET","/conflicten/offline-invoer/mijn",opB)).body.find((z:any)=>z.source_path===`/registraties/${s1.body.id}/afronden`); }
    assert.deepEqual([vanB?.batchnummer,vanB?.context?.kind,vanB?.context?.number,vanB?.context?.step_code],[null,"batch",nr,steps[0].code],JSON.stringify(vanB));
    assert.equal(typeof vanB.context.recipe_phase?.element_code,"string");
    // Geschiedenis: receptfase en poging binnen die fase.
    const historie=await verzoek("GET",`/batches/${nr}`,opa);
    assert.equal(historie.status,200);
    assert.deepEqual(historie.body.registraties.map((r:any)=>[r.stapcode,typeof r.recipe_phase?.element_name,r.recipe_phase?.attempt_no]),[[steps[0].code,"string",1],[steps[1].code,"string",1]]);
    assert.equal((await verzoek("GET","/conflicten/offline-invoer/mijn",sv)).body.some((z:any)=>z.batchnummer===nr),false);
  });

  test("#104/#105 lot uit een work request in de lotstap (D130)", async () => {
    const opa=await login("operator.a","PC-01");
    const {rows:[wr]}=await beheerDb.query(`SELECT w.id,w.code,w.nominal_batch_count FROM fabriek.work_request w JOIN fabriek.job_order j ON j.work_request_id=w.id
       JOIN fabriek.recipe_release r ON r.id=w.norm_recipe_release_id JOIN fabriek.master_recipe m ON m.id=r.master_recipe_id
      WHERE m.code='CR121-MAIN' AND j.status='completed' AND w.status='planned' LIMIT 1`);
    assert.ok(wr,"work request met voltooide batch uit de #121-test");
    // #181 (0288, D176): een herbewerking na voltooiing. De batch blijft zichtbaar, staat weer in het werkpakket en kan starten.
    {
      const sv=await login("mes.cr121.supervisor");
      const {rows:[b]}=await beheerDb.query(`SELECT b.id,b.batchnummer FROM fabriek.batch b JOIN fabriek.job_order j ON j.batch_id=b.id WHERE j.work_request_id=$1 AND j.status='completed'`,[wr.id]);
      const uitvoering=async()=>(await verzoek("GET","/control-recipe-changes/execution",sv)).body.find((x:any)=>x.batchnummer===b.batchnummer);
      const inPackage=async()=>(await verzoek("GET","/werkvoorraad/werkpakket",opa)).body.batches.find((x:any)=>x.batchnummer===b.batchnummer);
      assert.equal(await uitvoering(),undefined,"voltooide batch staat niet in de uitvoering");
      assert.equal(await inPackage(),undefined);
      const {rows:[laatste]}=await beheerDb.query(`SELECT s.id,s.code FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE r.batch_id=$1 ORDER BY r.gestart_op DESC LIMIT 1`,[b.id]);
      const {rows:[kw]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='kwaliteit'");
      const {rows:[{id:rework}]}=await beheerDb.query("INSERT INTO fabriek.herbewerking(batch_id,processtap_id,reden,aangemaakt_door) VALUES ($1,$2,'Fictief: opnieuw drogen',$3) RETURNING id",[b.id,laatste.id,kw?.id??(await beheerDb.query("SELECT id FROM fabriek.gebruiker LIMIT 1")).rows[0].id]);
      const u=await uitvoering();
      assert.deepEqual([u?.state,u?.rework?.status,u?.rework?.processtap_code,u?.rework?.reason,u?.job_status],["rework","open",laatste.code,"Fictief: opnieuw drogen","completed"],JSON.stringify(u));
      // D208 (punt 47): per afgeronde fase wanneer en door wie; een fase zonder registratie heeft dat niet.
      assert.ok(u.phases.some((x:any)=>x.status==="done")&&u.phases.every((x:any)=>x.last_registration_id?!!x.performed_by&&!!x.started_at&&(x.status!=="done"||!!x.completed_at):x.performed_by===undefined),JSON.stringify(u.phases));
      const p=await inPackage();
      assert.deepEqual([p?.rework,p?.ready_steps,p?.state],[{id:rework,processtap_code:laatste.code,reason:"Fictief: opnieuw drogen"},[laatste.code],"rework"]);
      assert.ok(Date.parse(p.valid_until)>Date.now(),"het einde van de werkvrijgave telt niet voor een herbewerking");
      assert.equal((await verzoek("GET",`/batches/${b.batchnummer}`,opa)).body.rework.status,"open");
      const lots=(await verzoek("GET","/lots/work-requests",opa)).body.find((x:any)=>x.work_request_id===wr.id);
      assert.ok(lots.blockers.length>0,"geen lot zolang de herbewerking openstaat");
      const st=p.steps.find((x:any)=>x.processtap_code===laatste.code);
      // G-H1-B1-02 (0289, D177): een start van vóór deze herbewerking wordt niet de uitvoering ervan; de verwachting uit pakket en lijst wel.
      const startBody={stapcode:laatste.code,batchnummer:b.batchnummer,control_recipe_revisie_id:p.control_recipe.revision_id,control_recipe_stap_id:st.control_recipe_stap_id};
      const row=(await verzoek("GET",`/werkvoorraad/${laatste.code}`,opa)).body.wachtend.find((x:any)=>x.nummer===b.batchnummer);
      assert.deepEqual(row.start_expectation,{attempt:p.attempts[laatste.code]+1,rework_id:rework});
      const early=await verzoek("POST","/registraties",opa,{...startBody,id:randomUUID(),expected_attempt:p.attempts[laatste.code],expected_rework_id:null});
      assert.equal(early.status,409,JSON.stringify(early.body)); assert.match(early.body.fout,/intussen opnieuw besteld/);
      assert.equal((await beheerDb.query("SELECT status FROM fabriek.herbewerking WHERE id=$1",[rework])).rows[0].status,"open");
      for (const half of [{expected_attempt:1},{expected_rework_id:null},{weighing_basis:[randomUUID()]}])
        assert.equal((await verzoek("POST","/registraties",opa,{...startBody,id:randomUUID(),...half})).status,400,JSON.stringify(half));
      const goodBody={...startBody,id:randomUUID(),expected_attempt:row.start_expectation.attempt,expected_rework_id:rework};
      const start=await verzoek("POST","/registraties",opa,goodBody);
      assert.equal(start.status,201,JSON.stringify(start.body));
      assert.equal((await verzoek("POST","/registraties",opa,goodBody)).status,200,"dezelfde start opnieuw versturen");
      if (start.status===201) {
        assert.equal((await uitvoering()).rework.status,"running");
        if (waardenVoor(start.body).length) assert.equal((await verzoek("POST",`/registraties/${start.body.id}/waarden`,opa,{waarden:waardenVoor(start.body)})).status,200);
        const gs=start.body.grondstoffen.filter((g:any)=>g.verplicht&&!g.gebruik);
        if (gs.length) assert.equal((await verzoek("POST",`/registraties/${start.body.id}/grondstoffen`,opa,{grondstoffen:gs.map((g:any)=>({id:randomUUID(),code:g.code,partij:`LEV-${g.code}-TEST`,hoeveelheid:120}))})).status,200);
        for (const i of start.body.control_recipe.instructies) assert.equal((await verzoek("POST",`/registraties/${start.body.id}/instructies`,opa,{id:randomUUID(),code:i.code,tekst:i.tekst})).status,200);
        const af=await verzoek("POST",`/registraties/${start.body.id}/afronden`,opa);
        assert.equal(af.status,200,JSON.stringify(af.body));
      } else assert.fail("herbewerking na voltooiing start niet: "+JSON.stringify(start.body));
      const keuring=await beheerDb.query("SELECT k.id FROM fabriek.keuring k WHERE k.stapregistratie_id=$1 AND k.status='open'",[start.body.id]);
      if (keuring.rows.length) { assert.equal((await uitvoering()).rework.status,"quality"); await beheerDb.query("UPDATE fabriek.keuring SET status='vrijgegeven',besloten_op=now() WHERE id=$1",[keuring.rows[0].id]); }
      assert.equal(await uitvoering(),undefined,"na de herbewerking weer voltooid");
      assert.equal((await verzoek("GET",`/batches/${b.batchnummer}`,opa)).body.rework,null);
      assert.ok(rework);
    }
    assert.equal((await verzoek("GET","/lots/work-requests")).status,401);
    { // D188 (0295): een batch wisselt van lot of wacht zonder lot; order en uitvoering blijven gelijk.
      const {rows:[own]}=await beheerDb.query(`SELECT j.id,j.recipe_release_id,j.measurement_unit_id,j.hierarchy_id,j.change_no,o.product_id,o.code AS order_code,b.batchnummer
        FROM fabriek.job_order j JOIN fabriek.production_order o ON o.id=j.production_order_id JOIN fabriek.batch b ON b.id=j.batch_id WHERE j.work_request_id=$1 AND j.status='completed'`,[wr.id]);
      const planner=await login("mes.cr121.planner"), leader=await login("mes.cr121.supervisor");
      const plan=async(method:string,path:string,token:string,body:object|undefined,status:number)=>{
        const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,path+" "+JSON.stringify(r.body));return r.body;
      };
      const order=await plan("POST","/orders",planner,{product_id:own.product_id,requested_quantity:"1000",measurement_unit_id:own.measurement_unit_id,due_at:"2027-07-30T04:00:00Z",priority:5,external_reference:null,description:""},201);
      await plan("POST",`/orders/${order.id}/release`,planner,{expected_change_no:0},200);
      const jobBody={recipe_release_id:own.recipe_release_id,planned_quantity:"1000",measurement_unit_id:own.measurement_unit_id,
        planned_start:new Date(Date.now()+48*3600e3).toISOString(),planned_end:new Date(Date.now()+56*3600e3).toISOString(),sequence:1};
      await plan("POST","/jobs",planner,jobBody,400);
      const loose=await plan("POST","/jobs",planner,{...jobBody,production_order_id:order.id,hierarchy_id:own.hierarchy_id},201);
      const seen=(await plan("GET","/overview",planner,undefined,200)).orders.find((x:any)=>x.id===order.id);
      assert.deepEqual(seen.jobs.map((x:any)=>[x.id,x.work_request_id]),[[loose.id,null]]);
      const other=await plan("POST","/requests",planner,{production_order_id:order.id,hierarchy_id:own.hierarchy_id,norm_recipe_release_id:own.recipe_release_id,nominal_batch_count:4,description:""},201);
      const options=await plan("GET",`/jobs/${own.id}/lots`,leader,undefined,200);
      assert.ok(options.lots.some((x:any)=>x.id===other.id&&x.production_order_code===order.code));
      await plan("POST",`/jobs/${own.id}/lot`,opa,{expected_work_request_id:wr.id,work_request_id:null,reason:"Fictief"},403);
      const noReason=await verzoek("POST",`/work-planning/jobs/${own.id}/lot`,leader,{expected_work_request_id:wr.id,work_request_id:null,reason:null});
      assert.ok(noReason.status>=400&&noReason.status<500); assert.match(noReason.body.fout,/reden/);
      await plan("POST",`/jobs/${own.id}/lot`,leader,{expected_work_request_id:wr.id,work_request_id:null,reason:"Fictief: lot nog niet bekend"},200);
      const free=(await verzoek("GET","/lots/unassigned-batches",opa)).body;
      assert.deepEqual(free.filter((x:any)=>x.batchnummer===own.batchnummer).map((x:any)=>x.production_order_code),[own.order_code]);
      // Twee mensen tegelijk: één indeling telt, de ander krijgt te horen dat het intussen veranderd is.
      const both=await Promise.all([wr.id,other.id].map((target,i)=>verzoek("POST",`/work-planning/jobs/${own.id}/lot`,i?planner:leader,{expected_work_request_id:null,work_request_id:target,reason:null})));
      assert.deepEqual(both.map(x=>x.status).sort(),[200,409],JSON.stringify(both.map(x=>x.body)));
      if (both[1].status===200) await plan("POST",`/jobs/${own.id}/lot`,leader,{expected_work_request_id:other.id,work_request_id:wr.id,reason:"Fictief: terug"},200);
      const detail=await plan("GET",`/jobs/${own.id}`,planner,undefined,200);
      assert.deepEqual([detail.job.work_request_id,detail.job.change_no,detail.lot_history[0].reason],[wr.id,own.change_no,"Fictief: lot nog niet bekend"]);
      await plan("POST",`/jobs/${loose.id}/cancel`,planner,{expected_change_no:0,reason:"Fictief"},200);
    }
    { // D189 (0296): lotnummers per product, los van de productcode; het nummer hoort bij het lot vanaf het plannen.
      const engineer=await login("mes.engineer"), planner=await login("mes.cr121.planner");
      const code="F189"+Date.now()%1e6, made=await verzoek("POST","/planning/producten",engineer,{code,naam:"Fictief poeder"});
      assert.equal(made.status,201,JSON.stringify(made.body));
      const path=`/planning/producten/${made.body.id}/lotnummering`, rule={expected_change_no:null,prefix:"XTZ",digits:6,next_number:1};
      assert.equal((await verzoek("PUT",path,planner,rule)).status,403);
      assert.equal((await verzoek("PUT",path,engineer,{...rule,prefix:"B-"})).status,422);
      const both=await Promise.all([rule,{...rule,prefix:"XTY"}].map(x=>verzoek("PUT",path,engineer,x)));
      assert.deepEqual(both.map(x=>x.status).sort(),[200,409],JSON.stringify(both.map(x=>x.body)));
      const shown=(await verzoek("GET","/planning/producten/lotnummering",engineer)).body.find((x:any)=>x.product_id===made.body.id);
      assert.match(shown.example,/^XT[ZY]000001$/); assert.equal(shown.change_no,0);
      assert.equal((await verzoek("GET","/lots/XTZ000001",engineer)).status,404,"een lotnummer in een nieuwe vorm is geen ongeldig verzoek");
      assert.equal((await verzoek("GET","/lots/B-2026-0001",engineer)).status,400);
      // Tegelijk aangemaakte lots krijgen elk een eigen, opeenvolgend nummer.
      const {rows:[ctx]}=await beheerDb.query("SELECT w.production_order_id,w.hierarchy_id,w.norm_recipe_release_id,w.nominal_batch_count,o.product_id FROM fabriek.work_request w JOIN fabriek.production_order o ON o.id=w.production_order_id WHERE w.id=$1",[wr.id]);
      await beheerDb.query("BEGIN");
      try {
        await beheerDb.query("SET LOCAL session_replication_role = replica");
        await beheerDb.query("INSERT INTO fabriek.product_lot_numbering(product_id,prefix,digits,next_number) VALUES ($1,'RACE-',5,1)",[ctx.product_id]);
        await beheerDb.query("COMMIT");
      } catch (e) { await beheerDb.query("ROLLBACK"); throw e; }
      const {product_id,...request}=ctx;
      const lots=await Promise.all([1,2,3].map(()=>verzoek("POST","/work-planning/requests",planner,{...request,description:""})));
      assert.deepEqual(lots.map(x=>x.status),[201,201,201],JSON.stringify(lots.map(x=>x.body)));
      const {rows:issued}=await beheerDb.query("SELECT number FROM fabriek.lot_number WHERE number LIKE 'RACE-%' ORDER BY number");
      assert.deepEqual(issued.map((x:any)=>x.number),["RACE-00001","RACE-00002","RACE-00003"]);
      for (const x of lots) assert.equal((await verzoek("POST",`/work-planning/requests/${x.body.id}/cancel`,planner,{expected_change_no:0,reason:"Fictief"})).status,200);
      await beheerDb.query("SET session_replication_role = replica");
      await beheerDb.query("DELETE FROM fabriek.product_lot_numbering WHERE product_id=$1",[product_id]);
      await beheerDb.query("SET session_replication_role = origin");
    }
    const lijst=await verzoek("GET","/lots/work-requests",opa);
    assert.equal(lijst.status,200,JSON.stringify(lijst.body));
    const k=lijst.body.find((x:any)=>x.work_request_id===wr.id);
    assert.deepEqual([k.blockers,k.batches.map((b:any)=>b.ready),k.approval_required],[[],[true],false]);
    const body={id:randomUUID(),registratieId:randomUUID(),lotnummer:"L-2026-8201",reden:null,wachtwoord:null};
    const zonder=await verzoek("POST",`/lots/work-requests/${wr.id}`,opa,body);
    assert.equal(zonder.status,422,JSON.stringify(zonder.body)); assert.match(zonder.body.fout,/1 batches in plaats van 4/);
    const ok=await verzoek("POST",`/lots/work-requests/${wr.id}`,opa,{...body,reden:"Fictief: één batch in dit lot"});
    assert.equal(ok.status,200,JSON.stringify(ok.body));
    assert.equal(ok.body.status,"formed");
    assert.equal(ok.body.registratie.lotnummer,"L-2026-8201");
    assert.equal((await verzoek("POST",`/lots/work-requests/${wr.id}`,opa,{...body,reden:"Fictief: één batch in dit lot"})).body.status,"replayed");
    const {rows:[x]}=await beheerDb.query("SELECT actual_batch_count,deviation_reason FROM fabriek.lot_control_recipe c JOIN fabriek.lot l ON l.id=c.lot_id WHERE l.lotnummer='L-2026-8201'");
    assert.deepEqual([x.actual_batch_count,x.deviation_reason],[1,"Fictief: één batch in dit lot"]);
    // #160/128 (D175): een lotstap met lotcontract vraagt de receptgegevens van de server; het oude veld blijft bij een lot
    // onwaar, want een ouder invoerscherm leest dat als ontbrekend werkpakket (D18).
    const {rows:contract}=await beheerDb.query("SELECT 1 FROM fabriek.lot l CROSS JOIN LATERAL fabriek.lot_contract_progress(l.id) WHERE l.lotnummer='L-2026-8201'");
    const {rows:lotstappen}=await beheerDb.query("SELECT code FROM fabriek.processtap WHERE niveau='lot' AND NOT is_lot_stap AND actief ORDER BY volgorde");
    const wachtend:any[]=[];
    for (const {code} of lotstappen) wachtend.push(...(await verzoek("GET",`/werkvoorraad/${code}`,opa)).body.wachtend);
    assert.ok(wachtend.every((w:any)=>w.recipe_application_required===false),"geen batchveld op een lot");
    for (const w of wachtend) {
      const {rows}=await beheerDb.query("SELECT count(p.application_id)::int AS n FROM fabriek.lot l LEFT JOIN LATERAL fabriek.lot_contract_progress(l.id) p ON true WHERE l.lotnummer=$1",[w.nummer]);
      assert.equal(w.lot_contract_required,rows[0].n>0,w.nummer);
    }
    const lotdetail=(await verzoek("GET","/lots/L-2026-8201",opa)).body;
    assert.equal(lotdetail.registraties.length>0&&lotdetail.registraties.every((r:any)=>(typeof r.recipe_phase==="object")===(contract.length>0)),true,JSON.stringify(lotdetail.registraties));
  });
});

describe("#142 receptberekeningen API (D127)", () => {
  test("SI-factor, materiaaleigenschap, invoer materiaaleigenschap en herleiding lezen", async () => {
    const engineer=await login("mes.engineer");
    const operator=await login("mes.operator");
    const q=async(sql:string,args:unknown[]=[])=>(await beheerDb.query(sql,args)).rows[0]?.id as string;
    const dim=async(...e:number[])=>(await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=($1,$2,$3,$4,$5,$6,$7)",e))
      ?? await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING id",e);
    const kind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'API142-DEN','Dichtheid','ratio') RETURNING id",[await dim(-3,1,0,0,0,0,0)]);
    const kgl=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API142-KGL','kg/L','kg per liter') RETURNING id",[kind]);
    const vkind=await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'API142-VOL','Volume','ratio') RETURNING id",[await dim(3,0,0,0,0,0,0)]);
    const liter=await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'API142-L','L','liter') RETURNING id",[vkind]);
    const f={expected_revision:0,factor_numerator:"1000",factor_denominator:"1",source_reference:"Fictief"};
    assert.equal((await verzoek("POST",`/units/units/${kgl}/coherent-factor`,operator,f)).status,403);
    assert.equal((await verzoek("POST",`/units/units/${kgl}/coherent-factor`,engineer,{...f,factor_numerator:"-1"})).status,400);
    const r1=await verzoek("POST",`/units/units/${kgl}/coherent-factor`,engineer,f);
    assert.equal(r1.status,201,JSON.stringify(r1.body)); assert.equal(r1.body.revision,1);
    assert.equal((await verzoek("POST",`/units/units/${kgl}/coherent-factor`,engineer,f)).status,409);
    const lijst=await verzoek("GET","/units/coherent-factors",engineer);
    assert.deepEqual(lijst.body.filter((x:any)=>x.unit_id===kgl).map((x:any)=>[x.revision,x.factor_numerator,x.factor_denominator]),[[1,"1000","1"]]);
    const mid=await q("INSERT INTO fabriek.material_definition(code) VALUES ('API142-WATER') RETURNING id");
    const {rows:[{id:planner}]}=await beheerDb.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.engineer'");
    const mv=await q("INSERT INTO fabriek.material_definition_version(material_definition_id,revision,name,created_by,unit,measurement_unit_id) VALUES ($1,1,'Water',$2,'L',$3) RETURNING id",[mid,planner,liter]);
    const p={property_kind:"density",expected_revision:0,value:"0.998",unit_id:kgl,conditions:"20 °C",source_reference:"Fictief"};
    assert.equal((await verzoek("POST",`/materials/versions/${mv}/properties`,engineer,{...p,unit_id:liter})).status,422);
    const r2=await verzoek("POST",`/materials/versions/${mv}/properties`,engineer,p);
    assert.equal(r2.status,201,JSON.stringify(r2.body));
    const props=(await verzoek("GET","/materials/properties",engineer)).body.filter((x:any)=>x.material_version_id===mv);
    assert.deepEqual(props.map((x:any)=>[x.property_kind,x.value,x.symbol,x.conditions]),[["density","0.998","kg/L","20 °C"]]);
    // Concept-receptrevisie met een regel en een materiaalvereiste in liter.
    const {rows:[{id:pa}]}=await beheerDb.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const rec=await verzoek("POST","/recipes/",engineer,{product_id:pa,code:"API-CALC",name:"API-CALC",description:""});
    const v=(await verzoek("GET","/recipes/?product_id="+pa,engineer)).body.find((x:any)=>x.id===rec.body.id).versions[0].id as string;
    const {rows:[{id:kg}]}=await beheerDb.query("SELECT id FROM fabriek.measurement_unit WHERE symbol='kg' ORDER BY code LIMIT 1");
    const form=await q("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2) RETURNING id",[v,kg]);
    const mat=await q("INSERT INTO fabriek.recipe_material_requirement(recipe_version_id,formula_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id) VALUES ($1,$2,$3,'WATER','input',400,'L','linear',$4) RETURNING id",[v,form,mv,liter]);
    const rule=await q("INSERT INTO fabriek.recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES ($1,'R1','Fictief','nonlinear',$2,'Fictief','Fictief') RETURNING id",[v,liter]);
    const {rows:[{change_no:n}]}=await beheerDb.query("SELECT change_no FROM fabriek.master_recipe_version WHERE id=$1",[v]);
    const body={expected_change_no:n,rule_id:rule,code:"DICHT",material_requirement_id:mat,property_kind:"density",unit_id:kgl};
    assert.equal((await verzoek("POST",`/recipes/versions/${v}/scaling/material-inputs`,engineer,{...body,unit_id:liter})).status,422);
    const r3=await verzoek("POST",`/recipes/versions/${v}/scaling/material-inputs`,engineer,body);
    assert.equal(r3.status,201,JSON.stringify(r3.body)); assert.equal(r3.body.change_no,n+1);
    const sc=await verzoek("GET",`/recipes/versions/${v}/scaling`,engineer);
    assert.equal(sc.status,200,JSON.stringify(sc.body));
    assert.deepEqual(sc.body.inputs.map((x:any)=>[x.code,x.source_kind,x.material_requirement_id,x.material_property_kind]),[["DICHT","material_property",mat,"density"]]);
    const val=await verzoek("GET",`/recipes/versions/${v}/release-validation`,engineer);
    if (val.status===200) assert.ok(val.body.blockers.some((x:any)=>x.code==="complex_scaling_unproven"&&/formule ontbreekt/.test(x.detail)),JSON.stringify(val.body.blockers));
    // Herleiding lezen: zonder planningsinzage geweigerd.
    const {rows:[job]}=await beheerDb.query("SELECT id FROM fabriek.job_order ORDER BY id LIMIT 1");
    if (job) assert.equal((await verzoek("GET",`/work-planning/jobs/${job.id}/control-recipe/calculations`,operator)).status,403);
  });
});

describe("#148 ketenregressie MBR → productie-uitvoering (A02)", () => {
  test("masterrecept, MOC, beoordeling en vrijgave; order, lot en batches; middelen en personeel; werkvrijgave; uitvoering; lot uit het work request; traceerbaarheid en audit", async () => {
    // Eigenaarfixture: uitsluitend fictieve stamgegevens (accounts, eenheid, gebied, middelen, kwalificatie, invoerveld).
    const prefix="mes.keten.";
    for (const [name,role] of [["planner","production_planner"],["supervisor","shift_supervisor"]] as const) {
      await beheerDb.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'pending',fabriek.wachtwoord_hash('demo'))",[prefix+name]);
      await beheerDb.query("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[prefix+name,role]);
    }
    const id=async(sql:string,args:unknown[]=[])=>(await beheerDb.query(sql,args)).rows[0]?.id as string;
    const product=await id("SELECT id FROM fabriek.product WHERE code='PRD-A'");
    const {rows:steps}=await beheerDb.query("SELECT s.id,s.code FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",[product]);
    const opaId=await id("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='operator.a'");
    const ent=await id("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('KET-ENT','E','enterprise') RETURNING id");
    const site=await id("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('KET-SITE','S','site',$1) RETURNING id",[ent]);
    const hal=await id("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('KET-HAL','Hal','area',$1) RETURNING id",[site]);
    const dim=await id("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
      ?? await id("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id");
    const kind=await id("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'KET-MASS','Massa','ratio') RETURNING id",[dim]);
    const kg=await id("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'KET-KG','kg','Kilogram') RETURNING id",[kind]);
    const pdim=await id("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(-1,1,-2,0,0,0,0)")
      ?? await id("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (-1,1,-2,0,0,0,0) RETURNING id");
    const pkind=await id("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'KET-DRUK','Druk','ratio') RETURNING id",[pdim]);
    const bar=await id("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'KET-BAR','bar','Bar') RETURNING id",[pkind]);
    const cls=await id("INSERT INTO fabriek.equipment_class(code,name) VALUES ('KET-MIXER','Fictieve mixer') RETURNING id");
    const prop=await id("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('KET-CAP','Fictieve capaciteit',$1,$2) RETURNING id",[kind,kg]);
    const mixers:string[]=[];
    for (const code of ["KET-MIX-1","KET-MIX-2"]) {
      const e=await id("INSERT INTO fabriek.equipment(code,name,hierarchy_id) VALUES ($1,$1,$2) RETURNING id",[code,hal]);
      await beheerDb.query("INSERT INTO fabriek.equipment_class_assignment(equipment_id,equipment_class_id) VALUES ($1,$2)",[e,cls]);
      await beheerDb.query("INSERT INTO fabriek.equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES ($1,1,'available','Fictief: gecontroleerd',$2)",[e,opaId]);
      const cap=await id("INSERT INTO fabriek.equipment_capability(equipment_id,property_definition_id) VALUES ($1,$2) RETURNING id",[e,prop]);
      await beheerDb.query("INSERT INTO fabriek.equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES ($1,1,2000,$2,'Fictief')",[cap,opaId]);
      await beheerDb.query("INSERT INTO fabriek.equipment_capacity(capability_id) VALUES ($1)",[cap]);
      mixers.push(e);
    }
    await beheerDb.query("INSERT INTO fabriek.qualification(code,description) VALUES ('ket_menger','Fictieve mengtraining')");
    await beheerDb.query("INSERT INTO fabriek.personnel_qualification(user_id,qualification_code) VALUES ($1,'ket_menger')",[opaId]);
    const veld=await id("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen,verplicht) VALUES ($1,'KET-DRUK','Druk','procesparameter','bar',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1,false) RETURNING id",[steps[1].id]);

    // K01 masterrecept via de persoonlijke Process Engineering-API.
    const engineer=await login("mes.engineer");
    const made=await verzoek("POST","/recipes/",engineer,{product_id:product,code:"KET-RECEPT",name:"Fictieve keten",description:""});
    assert.equal(made.status,201,JSON.stringify(made.body));
    const v=(await verzoek("GET","/recipes/?product_id="+product,engineer)).body.find((x:any)=>x.id===made.body.id).versions[0].id as string;
    const base="/recipes/versions/"+v;
    let n=0;
    const rpost=async(path:string,body:object)=>{const x=await verzoek("POST",base+path,engineer,{expected_change_no:n,...body});assert.equal(x.status,201,path+" "+JSON.stringify(x.body));n=x.body.change_no??n+1;return x.body;};
    const el=async(parent:string|null,kind:string,code:string,position=1)=>(await rpost("/procedure/elements",{parent_id:parent,kind,code,name:code,position,required:true})).id as string;
    const root=await el(null,"procedure","P"), up=await el(root,"unit_procedure","UP"), op=await el(up,"operation","OP");
    const ph1=await el(op,"phase","MENGEN",1), ph2=await el(op,"phase","DRUKKEN",2);
    await rpost("/execution-bindings/steps",{procedural_element_id:ph1,processtap_id:steps[0].id});
    await rpost("/execution-bindings/steps",{procedural_element_id:ph2,processtap_id:steps[1].id});
    const par=(await rpost("/content/parameters",{procedural_element_id:ph2,code:"DRUK",name:"Druk",data_type:"decimal",unit:"bar",frequency:"per batch",required:true,responsible_activity:"productie",critical:true,measurement_unit_id:bar})).id;
    await rpost("/content/parameter-limits",{parameter_id:par,data_type:"decimal",category:"target",target_value:"80",lower_value:null,upper_value:null,scaling:"fixed"});
    await rpost("/content/parameter-limits",{parameter_id:par,data_type:"decimal",category:"process_limit",target_value:null,lower_value:"70",upper_value:"90",scaling:"fixed"});
    await rpost("/execution-bindings/parameters",{parameter_id:par,veld_id:veld});
    await rpost("/requirements/instructions",{procedural_element_id:ph1,code:"KET-I1",position:1,instruction_text:"Fictief: menger leeg controleren",confirmation_required:true});
    const eqReq=(await rpost("/requirements/linked-equipment-requirements",{procedural_element_id:ph1,code:"MIXER",equipment_class_id:cls,description:"Fictief",required_count:1,minimum_capacity:"1000",capacity_property_definition_id:prop})).id;
    const perReq=(await rpost("/requirements/personnel-requirements",{procedural_element_id:ph1,code:"MENGER",qualification_code:"ket_menger",required_count:1})).id;
    const formula=(await rpost("/content/formulas",{reference_quantity:"1000",reference_unit:"kg",reference_unit_id:kg})).id;
    const materialPost=async (path:string,body:object) => {
      const response=await verzoek("POST","/materials"+path,engineer,body);
      assert.equal(response.status,201,path+" "+JSON.stringify(response.body));
      return response.body.id as string;
    };
    const rawClass=await materialPost("/classes",{code:"KET-RAW",name:"Fictieve grondstoffen"});
    const finishedClass=await materialPost("/classes",{code:"KET-FIN",name:"Fictieve eindproducten"});
    const rawMaterial=await id("SELECT id FROM fabriek.grondstof WHERE code='GS-A'");
    const raw=await materialPost("/definitions/with-unit",{code:"KET-RAW-A",name:"Fictieve grondstof A",material_class_id:rawClass,measurement_unit_id:kg,product_id:null,raw_material_id:rawMaterial});
    const finished=await materialPost("/definitions/with-unit",{code:"KET-FIN-A",name:"Fictief eindproduct A",material_class_id:finishedClass,measurement_unit_id:kg,product_id:product,raw_material_id:null});
    const materials=await verzoek("GET","/materials/",engineer);
    assert.equal(materials.status,200,JSON.stringify(materials.body));
    const rawVersion=materials.body.versions.find((m:any)=>m.material_definition_id===raw && m.revision===1).id;
    const finishedVersion=materials.body.versions.find((m:any)=>m.material_definition_id===finished && m.revision===1).id;
    const input={formula_id:formula,procedural_element_id:ph1,material_version_id:rawVersion,code:"KET-INPUT",direction:"input",quantity:"600",scaling:"linear"};
    const wrongUnit=await verzoek("POST",base+"/content/material-requirements",engineer,{expected_change_no:n,...input,unit:"bar",measurement_unit_id:bar});
    assert.equal(wrongUnit.status,422,JSON.stringify(wrongUnit.body));
    await rpost("/content/material-requirements",{...input,unit:"kg",measurement_unit_id:kg});
    await rpost("/content/material-requirements",{formula_id:formula,procedural_element_id:ph2,material_version_id:finishedVersion,code:"KET-OUTPUT",
      direction:"output",quantity:"25",unit:"kg",measurement_unit_id:kg,scaling:"fixed"});
    await rpost("/requirements/lot-rules",{nominal_batch_count:3,deviation_approval_required:true});
    // D185: elk meetveld een bewuste keuze; het gewicht van de eerste stap schaalt mee met de batchgrootte.
    const fieldState=(await verzoek("GET",base+"/execution-bindings",engineer)).body;
    await unitsFor(fieldState.fields);
    for (const x of fieldState.field_limits.filter((y:any)=>y.state==="missing")) {
      const scaled=fieldState.fields.find((y:any)=>y.id===x.veld_id).code==="S1.2";
      const saved=await verzoek("PUT",base+"/field-limits",engineer,{expected_change_no:n,procedural_element_id:x.procedural_element_id,veld_id:x.veld_id,
        ...(scaled?{choice:"own",lower_value:"950",upper_value:"1050",scaling:"linear"}:{choice:"none",reason:"Fictief: ter informatie"})});
      assert.equal(saved.status,200,JSON.stringify(saved.body));
      n=saved.body.change_no;
    }
    // K02 MOC, beoordeling door drie domeinen en formele vrijgave.
    const moc=await rpost("/moc",{baseline_version_id:null,reason:"Fictief: nieuw product in de keten",impact_description:"Fictief"});
    await rpost("/moc/impacts",{request_id:moc.id,area:"header",explanation:"Fictief"});
    const val=await verzoek("GET",base+"/release-validation",engineer);
    assert.deepEqual([val.status,val.body.blockers,val.body.content_valid],[200,[],true],JSON.stringify(val.body));
    const round=(await rpost("/reviews",{expected_baseline_change_no:null,password:"demo"})).round_id as string;
    n=(await verzoek("GET",base+"/moc",engineer)).body.change_no??n;
    for (const [who,domain] of [["mes.eng.approver","engineering"],["mes.manager","production"],["mes.quality.approver","quality"]] as const) {
      const d=await verzoek("POST","/recipes/reviews/"+round+"/decisions",await login(who),{expected_change_no:n,domain,decision:"approve",reason:"Fictief akkoord",password:"demo"});
      assert.equal(d.status,201,domain+" "+JSON.stringify(d.body));
    }
    const release=await verzoek("POST",base+"/releases",await login("mes.eng.approver"),{round_id:round,expected_change_no:n,effective_from:null,reason:"Fictieve vrijgave keten",password:"demo"});
    assert.equal(release.status,201,JSON.stringify(release.body));
    const rel=release.body.release_id as string;
    const successorMaterial=await materialPost(`/definitions/${raw}/versions/with-unit`,{expected_revision:1,name:"Fictieve grondstof A revisie 2",material_class_id:rawClass,measurement_unit_id:kg});
    assert.notEqual(successorMaterial,rawVersion);

    // K03 productieorder, lot (work request) en drie batches (job orders) met middel en uitvoerder.
    const [pl,sv]=[await login(prefix+"planner"),await login(prefix+"supervisor")];
    const wp=async(method:string,path:string,token:string,body?:object,status=200)=>{
      const r=await verzoek(method,"/work-planning"+path,token,body);assert.equal(r.status,status,method+" "+path+" "+JSON.stringify(r.body));return r.body;
    };
    const o=await wp("POST","/orders",pl,{product_id:product,requested_quantity:"3000",measurement_unit_id:kg,due_at:"2027-06-30T04:00:00Z",priority:5,external_reference:null,description:"Fictieve keten"},201);
    await wp("POST",`/orders/${o.id}/release`,pl,{expected_change_no:0});
    const wr=await wp("POST","/requests",pl,{production_order_id:o.id,hierarchy_id:hal,norm_recipe_release_id:rel,nominal_batch_count:3,description:"Lot keten"},201);
    // De vrijgave van het recept geldt vanaf nu; de batches beginnen direct daarna.
    const start=new Date(Date.now()+60e3).toISOString(), eind=new Date(Date.now()+8*3600e3).toISOString();
    const jobs:any[]=[];
    for (let i=0;i<3;i++) jobs.push(await wp("POST","/jobs",pl,{work_request_id:wr.id,recipe_release_id:rel,planned_quantity:i===1?"800":"1000",measurement_unit_id:kg,planned_start:start,planned_end:eind,sequence:i+1},201));
    const warn=await wp("GET",`/jobs/${jobs[0].id}/warnings`,pl);
    assert.ok(warn.warnings.includes("equipment_missing") && warn.warnings.includes("personnel_missing"),"F6-148-K03 ontbrekend middel en personeel gemeld: "+JSON.stringify(warn));
    for (let i=0;i<2;i++) {
      const a=await wp("POST",`/jobs/${jobs[i].id}/equipment`,pl,{expected_change_no:jobs[i].change_no,requirement_id:eqReq,equipment_id:mixers[i]},201);
      await wp("POST",`/jobs/${jobs[i].id}/personnel`,pl,{expected_change_no:a.change_no,requirement_id:perReq,user_id:opaId},201);
      assert.deepEqual((await wp("GET",`/jobs/${jobs[i].id}/warnings`,pl)).warnings,[],"F6-148-K03 middel met voldoende capaciteit en gekwalificeerde uitvoerder");
    }
    const pv=await wp("POST","/release-preview",sv,{job_order_ids:jobs.map(j=>j.id)});
    assert.deepEqual(pv.items.map((i:any)=>i.releasable),[true,true,false],"F6-148-K04 derde batch zonder middelen niet vrij te geven");
    // K04 werkvrijgave met wachtwoord: batchnummer en Control Recipe.
    const out=await wp("POST","/releases",sv,{request_id:randomUUID(),job_order_ids:[jobs[0].id,jobs[1].id],expected_released_ids:[jobs[0].id,jobs[1].id],rush:false,reason:null,valid_until:null,password:"demo"});
    assert.equal(out.status,"completed",JSON.stringify(out));
    const nrs:string[]=out.items.map((i:any)=>i.batchnummer);
    for (const it of out.items) {
      const cr=await wp("GET",`/jobs/${it.job_order_id}/control-recipe`,pl);
      assert.equal(cr.control_recipe.code,"CR-"+it.batchnummer,"F6-148-K05 Control Recipe per batch");
    }
    const {rows:materialSnapshots}=await beheerDb.query(`SELECT j.sequence,m.element_code,m.direction,m.material_version_id,
        trim_scale(m.quantity)::text AS quantity,m.measurement_unit_id
      FROM fabriek.job_order j JOIN fabriek.control_recipe c ON c.job_order_id=j.id
      JOIN fabriek.control_recipe_revision r ON r.control_recipe_id=c.id AND r.baseline='release'
      JOIN fabriek.control_recipe_material m ON m.revision_id=r.id
      WHERE j.work_request_id=$1 ORDER BY j.sequence,m.code`,[wr.id]);
    assert.deepEqual(materialSnapshots.map(m=>[m.sequence,m.element_code,m.direction,m.material_version_id,m.quantity,m.measurement_unit_id]),[
      [1,"MENGEN","input",rawVersion,"600",kg],[1,"DRUKKEN","output",finishedVersion,"25",kg],
      [2,"MENGEN","input",rawVersion,"480",kg],[2,"DRUKKEN","output",finishedVersion,"25",kg],
    ],"WP5.4 phase, fixed and linear quantity, exact unit and material revision at work release");
    const det=await wp("GET",`/jobs/${jobs[2].id}`,pl);
    await wp("POST",`/jobs/${jobs[2].id}/cancel`,pl,{expected_change_no:det.job.change_no,reason:"Fictief: grondstof op"});

    // K06 uitvoering in het invoerscherm: instructie bevestigen, stappen afronden, meting met receptgrenzen.
    const opa=await login("operator.a","PC-01");
    for (const nr of nrs) {
      for (const [k,stap] of steps.entries()) {
        const s=await verzoek("POST","/registraties",opa,{stapcode:stap.code,batchnummer:nr});
        assert.equal(s.status,201,nr+" "+stap.code+" "+JSON.stringify(s.body));
        if (k===0) {
          const ins=s.body.control_recipe.instructies.find((i:any)=>i.code==="KET-I1");
          assert.ok(ins?.bevestigen,"F6-148-K06 bevestigingsplichtige instructie in de eerste stap");
          const b=await verzoek("POST",`/registraties/${s.body.id}/instructies`,opa,{id:randomUUID(),code:"KET-I1",tekst:ins.tekst});
          assert.equal(b.status,200,JSON.stringify(b.body));
        }
        const w=await verzoek("POST",`/registraties/${s.body.id}/waarden`,opa,{waarden:waardenVoor(s.body,{"KET-DRUK":[80,95]})});
        assert.equal(w.status,200,JSON.stringify(w.body));
        const gs=s.body.grondstoffen.filter((g:any)=>g.verplicht&&!g.gebruik);
        if (gs.length) assert.equal((await verzoek("POST",`/registraties/${s.body.id}/grondstoffen`,opa,{grondstoffen:gs.map((g:any)=>({id:randomUUID(),code:g.code,partij:`LEV-${g.code}-KET`,hoeveelheid:120}))})).status,200);
        const a=await verzoek("POST",`/registraties/${s.body.id}/afronden`,opa);
        assert.equal(a.status,200,nr+" "+stap.code+" "+JSON.stringify(a.body));
      }
    }
    const {rows:meting}=await beheerDb.query(`SELECT w.markering,m.process_lower::text AS lo,m.process_upper::text AS hi FROM fabriek.waarde w
      JOIN fabriek.veld f ON f.id=w.veld_id JOIN fabriek.control_recipe_measurement m ON m.waarde_id=w.id WHERE f.code='KET-DRUK' ORDER BY w.id`);
    assert.deepEqual(meting.map(x=>[x.markering,x.lo,x.hi]),[["buiten_grens","70","90"],["buiten_grens","70","90"]],"F6-148-K07 meting buiten de receptgrens gemarkeerd, receptwaarden vastgelegd");
    const {rows:scaled}=await beheerDb.query(`SELECT trim_scale(w.grens_min)::text AS lo,trim_scale(w.grens_max)::text AS hi FROM fabriek.waarde w JOIN fabriek.veld f ON f.id=w.veld_id
      JOIN fabriek.stapregistratie r ON r.id=w.stapregistratie_id JOIN fabriek.batch b ON b.id=r.batch_id WHERE f.code='S1.2' AND b.batchnummer=ANY($1) ORDER BY b.batchnummer`,[nrs]);
    assert.deepEqual(scaled.map(x=>[x.lo,x.hi]),[["950","1050"],["760","840"]],"D185 gewichtsgrens schaalt van 1000 naar 800 kg");
    const {rows:unlimited}=await beheerDb.query(`SELECT count(*)::int AS n,count(coalesce(w.grens_min,w.grens_max,w.tolerantie))::int AS limited FROM fabriek.waarde w JOIN fabriek.veld f ON f.id=w.veld_id
      JOIN fabriek.stapregistratie r ON r.id=w.stapregistratie_id JOIN fabriek.batch b ON b.id=r.batch_id WHERE f.code IN ('S1.1','S2.2') AND b.batchnummer=ANY($1)`,[nrs]);
    assert.ok(unlimited[0].n>0 && unlimited[0].limited===0,"D185 bewust geen grens: ook de stapgrens geldt niet "+JSON.stringify(unlimited));
    const {rows:jst}=await beheerDb.query("SELECT status FROM fabriek.job_order WHERE id=ANY($1::uuid[]) ORDER BY sequence",[jobs.map(j=>j.id)]);
    assert.deepEqual(jst.map(x=>x.status),["completed","completed","cancelled"],"F6-148-K08 job orders voltooid na de laatste receptfase; derde geannuleerd");

    // K09 lot uit het work request: afwijking van de norm met reden, goedkeuring door de ploegleider.
    const kand=(await verzoek("GET","/lots/work-requests",opa)).body.find((x:any)=>x.work_request_id===wr.id);
    assert.deepEqual([kand.blockers,kand.approval_required,kand.batches.filter((b:any)=>b.ready).length],[[],true,2],JSON.stringify(kand));
    const lotBody={id:randomUUID(),registratieId:randomUUID(),lotnummer:"L-2026-8301",reden:"Fictief: één batch geannuleerd",wachtwoord:"demo"};
    const door_op=await verzoek("POST",`/lots/work-requests/${wr.id}`,opa,lotBody);
    assert.equal(door_op.status,403,"F6-148-K09 operator keurt de afwijking niet goed: "+JSON.stringify(door_op.body));
    const sup=await login("ploegleider1","PC-01");
    const fout=await verzoek("POST",`/lots/work-requests/${wr.id}`,sup,{...lotBody,wachtwoord:"fout"});
    assert.equal(fout.status,403);
    const lot=await verzoek("POST",`/lots/work-requests/${wr.id}`,sup,lotBody);
    assert.equal(lot.status,200,JSON.stringify(lot.body));
    assert.equal(lot.body.status,"formed");
    const replay=await verzoek("POST",`/lots/work-requests/${wr.id}`,sup,lotBody);
    assert.deepEqual([replay.status,replay.body.status,replay.body.registratie.id],[200,"replayed",lotBody.registratieId]);
    const otherRegistration=await verzoek("POST",`/lots/work-requests/${wr.id}`,sup,{...lotBody,registratieId:randomUUID()});
    assert.equal(otherRegistration.status,409,JSON.stringify(otherRegistration.body));
    assert.equal((await verzoek("POST",`/lots/work-requests/${wr.id}`,await login("kwaliteit1","PC-01"),lotBody)).status,403);

    // K10 traceerbaarheid: lot-Control Recipe, lotpaspoort, Control Recipe-revisie en MBR-versie per batch.
    const {rows:[lcr]}=await beheerDb.query(`SELECT c.nominal_batch_count,c.actual_batch_count,c.deviation_reason,g.gebruikersnaam AS goedgekeurd,c.composition
      FROM fabriek.lot_control_recipe c JOIN fabriek.lot l ON l.id=c.lot_id JOIN fabriek.gebruiker g ON g.id=c.approved_by WHERE l.lotnummer='L-2026-8301'`);
    assert.deepEqual([lcr.nominal_batch_count,lcr.actual_batch_count,lcr.deviation_reason,lcr.goedgekeurd],[3,2,"Fictief: één batch geannuleerd","ploegleider1"]);
    assert.deepEqual(lcr.composition.map((c:any)=>c.batchnummer).sort(),[...nrs].sort(),"F6-148-K10 samenstelling: precies de voltooide batches");
    assert.ok(lcr.composition.every((c:any)=>c.master_recipe_version_id===v && c.revision===2 && c.control_recipe_code==="CR-"+c.batchnummer && /^JO-/.test(c.job_order_code)),"F6-148-K10 MBR-versie en Control Recipe-revisie per batch: "+JSON.stringify(lcr.composition));
    const {rows:batchSources}=await beheerDb.query(`SELECT b.batchnummer,fabriek.control_recipe_current_revision(b.id) AS revision_id
      FROM fabriek.batch b WHERE b.batchnummer=ANY($1) ORDER BY b.batchnummer`,[nrs]);
    assert.deepEqual(lcr.composition.map((c:any)=>[c.batchnummer,c.control_recipe_revision_id,c.recipe_release_id]).sort(),
      batchSources.map(b=>[b.batchnummer,b.revision_id,rel]),"WP5.3 lot sources preserve the exact revision and release of each participating batch");
    const {rows:actualMaterials}=await beheerDb.query(`SELECT b.batchnummer,g.partij,g.hoeveelheid::text AS quantity
      FROM fabriek.grondstof_gebruik_actueel g JOIN fabriek.stapregistratie s ON s.id=g.stapregistratie_id
      JOIN fabriek.batch b ON b.id=s.batch_id JOIN fabriek.material_definition m ON m.raw_material_id=g.grondstof_id
      WHERE b.batchnummer=ANY($1) AND m.id=$2 ORDER BY b.batchnummer`,[nrs,raw]);
    assert.deepEqual(actualMaterials.map(m=>[m.batchnummer,m.partij,Number(m.quantity)]),
      [...nrs].sort().map(number=>[number,"LEV-GS-A-KET",120]),"WP5.4 explicit material mapping keeps actual usage distinct from planned quantity");
    const pas=await verzoek("GET","/lots/L-2026-8301/paspoort",await login("kwaliteit1"));
    // D207: kop van het paspoort en het recept per batch, zonder extra rechten.
    assert.ok(pas.body.product && pas.body.product_name && /^PO-/.test(pas.body.order) && pas.body.formed_by && pas.body.formed_at,"D207 product, order en vormer: "+JSON.stringify({...pas.body,regels:0}));
    assert.deepEqual(pas.body.members.map((m:any)=>m.batch),pas.body.batches);
    assert.ok(pas.body.members.every((m:any)=>m.recipe&&m.recipe_revision>=1)&&pas.body.planned_batches===3&&pas.body.regels.every((r:any)=>r.stapnaam));
    assert.equal(pas.status,200,JSON.stringify(pas.body));
    assert.deepEqual([...pas.body.batches].sort(),[...nrs].sort());
    assert.ok(pas.body.regels.some((r:any)=>r.veld==="KET-DRUK"),"F6-148-K10 meting van de gekoppelde parameter in het lotpaspoort");
    // H6-082/098/101: read only the formation evidence under the existing whole-lot scope.
    const formationPath="/lots/L-2026-8301/formation-evidence";
    const qualityToken=await login("kwaliteit1");
    const path = "/lots/L-2026-8301/genealogy";
    const response = await app.inject({ method: "GET", url: path, headers: { authorization: `Bearer ${qualityToken}` } });
    assert.equal(response.statusCode, 200, response.body);
    assert.equal(response.headers["cache-control"], "no-store");
    const formationResponse = await app.inject({ method: "GET", url: formationPath, headers: { authorization: `Bearer ${qualityToken}` } });
    assert.equal(formationResponse.statusCode, 200, formationResponse.body);
    assert.equal(formationResponse.headers["cache-control"], "no-store", "B1-F05 old historical GET is not cacheable either");
    const { sections } = response.json();
    // This non-activated work request has exact composition keys but no contract snapshot.
    assert.deepEqual(sections.contract, { status: "unavailable", data: null });
    assert.equal(sections.original_norm_release.data.release_id, rel);
    assert.equal(sections.legacy_membership_reconciliation.data.result, "complete");
    assert.equal(sections.frozen_members.data.length, 2);
    assert.equal(sections.formation.data.approval_at.status, "unknown");
    assert.equal(sections.registrations.status, "recorded");
    // G-H3a-B5 R03/R06: real later writer, two extended entries. One entry losing both extended IDs is a gap
    // (unavailable), never a valid older shape; the legacy GET over HTTP follows. Restored afterwards.
    const vectorOf = (body: any) => Object.fromEntries(Object.entries(body.sections).map(([k, x]: [string, any]) => [k, x.status]));
    const positiveVector = vectorOf(response.json());
    const lotFilter = "lot_id=(SELECT id FROM fabriek.lot WHERE lotnummer='L-2026-8301')";
    const { rows: [shape] } = await beheerDb.query(`SELECT jsonb_array_length(composition) AS n,
      bool_and(x ?& ARRAY['recipe_release_id','control_recipe_revision_id']) AS extended
      FROM fabriek.lot_control_recipe CROSS JOIN jsonb_array_elements(composition) x WHERE ${lotFilter} GROUP BY composition`);
    assert.deepEqual([shape.n, shape.extended], [2, true], "the real later writer stores the extended shape in every entry");
    // The parent is append-only; this fictive fixture change bypasses its guard, like the database tests do.
    const asOwner = (sql: string) => beheerDb.query(`BEGIN; SET LOCAL session_replication_role=replica; ${sql}; COMMIT`);
    await asOwner(`UPDATE fabriek.lot_control_recipe SET composition=jsonb_set(composition,'{1}',
      (composition->1)-'recipe_release_id'-'control_recipe_revision_id') WHERE ${lotFilter}`);
    try {
      const gap = await verzoek("GET", path, qualityToken);
      assert.equal(gap.status, 200, JSON.stringify(gap.body));
      assert.deepEqual(vectorOf(gap.body), { ...positiveVector, formation: "unavailable", frozen_members: "unavailable",
        legacy_membership_reconciliation: "unavailable", registrations: "unavailable", rework_orders: "unavailable",
        batch_decisions: "unavailable" }, "R03 one entry without both extended IDs is a gap");
      assert.equal((await verzoek("GET", formationPath, qualityToken)).status, 404, "R06 legacy GET over HTTP follows the gap");
    } finally {
      await asOwner(`UPDATE fabriek.lot_control_recipe SET composition='${JSON.stringify(lcr.composition).replace(/'/g, "''")}'::jsonb WHERE ${lotFilter}`);
    }
    assert.deepEqual(vectorOf((await verzoek("GET", path, qualityToken)).body), positiveVector);
    assert.equal((await verzoek("GET", path)).status, 401);
    assert.deepEqual(await verzoek("GET", path, await login("beheerder1")), await verzoek("GET", "/lots/L-2026-9999/genealogy", qualityToken));
    const formation=await verzoek("GET",formationPath,qualityToken);
    assert.equal(formation.status,200,JSON.stringify(formation.body));
    assert.deepEqual([formation.body.nominal_batch_count,formation.body.actual_batch_count,formation.body.deviation_reason,formation.body.approved_by],
      [3,2,lcr.deviation_reason,lcr.goedgekeurd]);
    assert.deepEqual(formation.body.composition,lcr.composition);
    const {rows:[formed]}=await beheerDb.query(`SELECT c.formed_at,g.gebruikersnaam AS formed_by,w.code AS work_request_code
      FROM fabriek.lot_control_recipe c JOIN fabriek.lot l ON l.id=c.lot_id JOIN fabriek.gebruiker g ON g.id=c.formed_by
      JOIN fabriek.work_request w ON w.id=c.work_request_id WHERE l.lotnummer='L-2026-8301'`);
    assert.equal(formation.body.work_request_code,formed.work_request_code);
    assert.equal(formation.body.formed_by,formed.formed_by);
    assert.equal(new Date(formation.body.formed_at).toISOString(),formed.formed_at.toISOString());
    assert.equal((await verzoek("GET",formationPath)).status,401);
    const absent=await verzoek("GET","/lots/L-2026-9999/formation-evidence",qualityToken);
    assert.equal(absent.status,404);
    const oldLot=await verzoek("GET","/lots/L-2026-0001/formation-evidence",qualityToken);
    assert.equal(oldLot.status,404,"Historisch lot zonder vormingsbewijs blijft onbekend");
    // A planning-only account must not acquire access through the new read route.
    const {rows:[scope]}=await beheerDb.query(`SELECT fabriek.authorization_read_lot(g.id,l.id) AS allowed
      FROM fabriek.gebruiker g CROSS JOIN fabriek.lot l WHERE g.gebruikersnaam=$1 AND l.lotnummer='L-2026-8301'`,[prefix+"planner"]);
    const plannerFormation=await verzoek("GET",formationPath,pl);
    assert.equal(plannerFormation.status,scope.allowed?200:404);
    if(!scope.allowed) assert.deepEqual(plannerFormation.body,absent.body);
    const {rows:[link]}=await beheerDb.query(`SELECT count(*)::int AS n, count(*) FILTER (WHERE r.baseline='start')::int AS start FROM fabriek.stapregistratie s
      JOIN fabriek.batch b ON b.id=s.batch_id JOIN fabriek.control_recipe_execution_link l ON l.stapregistratie_id=s.id
      JOIN fabriek.control_recipe_revision r ON r.id=l.revision_id WHERE b.batchnummer=ANY($1)`,[nrs]);
    assert.deepEqual([link.n,link.start],[4,4],"F6-148-K10 iedere registratie gekoppeld aan de startbaseline");

    // K11 audit en historie op persoonlijke naam.
    const naam=async(sql:string,args:unknown[])=>(await beheerDb.query(sql,args)).rows.map(r=>r.n);
    const {rows:audit}=await beheerDb.query(`SELECT c.tabel,c.actor_origin,g.gebruikersnaam FROM fabriek.config_log c LEFT JOIN fabriek.gebruiker g ON g.id=c.actor_user_id
      WHERE c.nieuw->>'recipe_version_id'=$1 OR c.record_id=$1::uuid`,[v]);
    assert.ok(audit.length>0 && audit.every(a=>a.actor_origin==="personal"),"F6-148-K11 receptinhoud en levenscyclus uitsluitend persoonlijk geaudit");
    assert.deepEqual([...new Set(audit.filter(a=>a.tabel!=="master_recipe_version").map(a=>a.gebruikersnaam))],["mes.engineer"],"F6-148-K11 receptinhoud door de Process Engineer");
    for (const t of ["recipe_procedural_element","recipe_step_binding","recipe_parameter_binding","recipe_parameter_limit","recipe_instruction","recipe_equipment_requirement","recipe_personnel_requirement","recipe_lot_rule","recipe_change_request"])
      assert.ok(audit.some(a=>a.tabel===t),"F6-148-K11 audit voor "+t);
    assert.deepEqual((await naam("SELECT g.gebruikersnaam AS n FROM fabriek.recipe_review_decision d JOIN fabriek.gebruiker g ON g.id=d.reviewer_id WHERE d.round_id=$1 ORDER BY 1",[round])),["mes.eng.approver","mes.manager","mes.quality.approver"]);
    assert.deepEqual(await naam("SELECT g.gebruikersnaam AS n FROM fabriek.recipe_release r JOIN fabriek.gebruiker g ON g.id=r.released_by WHERE r.id=$1",[rel]),["mes.eng.approver"]);
    assert.deepEqual(await naam("SELECT DISTINCT g.gebruikersnaam AS n FROM fabriek.job_dispatch d JOIN fabriek.gebruiker g ON g.id=d.released_by WHERE d.job_order_id=ANY($1::uuid[])",[jobs.map(j=>j.id)]),[prefix+"supervisor"]);
    assert.deepEqual(await naam(`SELECT h.to_status||':'||g.gebruikersnaam AS n FROM fabriek.job_order_status_history h JOIN fabriek.gebruiker g ON g.id=h.changed_by
      WHERE h.job_order_id=$1 ORDER BY h.change_no`,[jobs[0].id]),["planned:"+prefix+"planner","dispatched:"+prefix+"supervisor","in_execution:operator.a","completed:operator.a"]);
    assert.deepEqual(await naam(`SELECT h.to_status||':'||g.gebruikersnaam AS n FROM fabriek.work_request_status_history h JOIN fabriek.gebruiker g ON g.id=h.changed_by
      WHERE h.work_request_id=$1 ORDER BY h.change_no DESC LIMIT 1`,[wr.id]),["lot_formed:ploegleider1"],"F6-148-K11 lotvorming in de historie van het work request");
    // K12 na de keten: geen nieuw werk buiten de werkvrijgave (D130/L4).
    const dagplan=await verzoek("POST","/planning/batches",pl,{dag:"2027-06-01",aantal:1,productId:product});
    assert.ok([403,409].includes(dagplan.status),"F6-148-K12 geen batch buiten de werkvrijgave: "+JSON.stringify(dagplan.body));
    assert.equal((await beheerDb.query("SELECT count(*)::int AS n FROM fabriek.batch WHERE geplande_dag='2027-06-01'")).rows[0].n,0);
  });
});

test("H1-T06a server proof is isolated, durable and personally scoped", async () => {
  const secret = "test-geheim-dat-lang-genoeg-is-0123456789";
  const gated = await bouwApp({ db, jwtGeheim: secret, startRequestTestRoutes: true });
  const a = await login("operator.a", "PC-01");
  const b = await login("operator.b", "PC-01");
  const otherPc = await login("operator.a", "PC-02");
  const headers = { authorization: `Bearer ${a}`, "content-type": "application/json" };
  const lookup = (id: string, token = a) => gated.inject({
    method: "GET", url: `/registraties/startverzoeken/${id}`, headers: { authorization: `Bearer ${token}` },
  });
  const post = (body: object) => gated.inject({ method: "POST", url: "/registraties/startverzoek", headers, payload: body });
  const target = randomUUID();
  const refused = randomUUID();
  const writeFailure = randomUUID();
  const committed = randomUUID();
  const request = { id: refused, kind: "batch", target_id: target, step_code: "PS1",
    revision_id: null, application_id: null, attempt: 2 };
  gated.addHook("onSend", (req, reply, payload, done) => {
    if (req.method === "POST" && req.url === "/registraties/startverzoek" &&
        (req.body as { id?: string } | undefined)?.id === committed && reply.statusCode === 201) {
      reply.hijack();
      reply.raw.destroy();
    } else done(null, payload);
  });
  try {
    assert.equal((await verzoek("GET", `/registraties/startverzoeken/${refused}`, a)).status, 404);
    assert.equal((await post(request)).statusCode, 403);
    await beheerDb.query("INSERT INTO fabriek.start_request_test_workstation SELECT id FROM fabriek.pc WHERE naam IN ('PC-01','PC-02')");
    await bestaandeBatch("B-2026-0991", target);
    await assert.rejects(db.query("SELECT * FROM fabriek.start_request_outcome"), { code: "42501" });
    // Fail during durable refusal recording, after the savepoint rolled the start back.
    await beheerDb.query(`ALTER TABLE fabriek.start_request_outcome ADD CONSTRAINT h1_test_write_fail CHECK (id <> '${writeFailure}')`);
    const failed = await post({ ...request, id: writeFailure });
    assert.ok(failed.statusCode >= 400);
    assert.equal((await lookup(writeFailure)).statusCode, 404);
    const { rows: [failedState] } = await beheerDb.query(
      "SELECT (SELECT count(*) FROM fabriek.stapregistratie WHERE id=$1) AS registrations, (SELECT count(*) FROM fabriek.execution_input_case WHERE request_key=$1::text) AS cases",
      [writeFailure]);
    assert.deepEqual(failedState, { registrations: 0, cases: 0 });

    const refusal = await post(request);
    assert.equal(refusal.statusCode, 409);
    assert.equal(refusal.json().status, "terminal_refusal");
    assert.equal(refusal.json().reason_code, "attempt_changed");
    assert.equal((await post(request)).json().case_id, refusal.json().case_id);
    assert.equal((await post({ ...request, attempt: 1 })).json().status, "conflict");
    const unknown = await lookup(randomUUID());
    for (const token of [b, otherPc]) {
      const wrong = await lookup(refused, token);
      assert.equal(wrong.statusCode, unknown.statusCode);
      assert.equal(wrong.body, unknown.body);
    }
    // Existing old evidence is a fixture for lookup retention, never reconstructed by the server.
    const historical = randomUUID();
    await beheerDb.query(`WITH original AS (
         SELECT * FROM fabriek.start_request_outcome WHERE id=$1
      ), old_case AS (
         INSERT INTO fabriek.execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,received_at,
             http_status,reason_code,reason,status,resolved_by,resolved_at,resolution_note)
         SELECT $2::text,'/registraties',request_payload||jsonb_build_object('id',$2::uuid),pc_id,actor_id,operator_id,
             now()-interval '30 days',409,'rejected_input','Fictief','rejected',
             (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='ploegleider1'),now()-interval '29 days','Fictief besluit'
           FROM original RETURNING id
      )
      INSERT INTO fabriek.start_request_outcome(id,actor_id,operator_id,pc_id,request_payload,case_id,reason_code,recorded_at)
      SELECT $2::uuid,actor_id,operator_id,pc_id,request_payload||jsonb_build_object('id',$2::uuid),old_case.id,reason_code,
             now()-interval '30 days' FROM original CROSS JOIN old_case`, [refused, historical]);
    assert.equal((await lookup(historical)).json().case_status, "rejected");
    const legacy = await verzoek("POST", "/registraties", a, { id: refused, stapcode: "PS1", batchnummer: "B-2026-0991" });
    assert.ok(legacy.status >= 400);

    const address = await gated.listen({ host: "127.0.0.1", port: 0 });
    const successfulRequest = { ...request, id: committed, attempt: 1 };
    await assert.rejects(fetch(address + "/registraties/startverzoek", {
      method: "POST", headers, body: JSON.stringify(successfulRequest),
    }));
    const proof = await lookup(committed);
    assert.equal(proof.statusCode, 200);
    assert.equal(proof.json().registration_id, committed);
    // A delayed independent audit case cannot overwrite the committed result.
    await beheerDb.query(`SELECT fabriek.execution_input_case_record(pc_id,actor_id,operator_id,'/registraties',500,
      'Fictieve late auditzaak',request_payload,NULL,id::text,NULL,'PS1') FROM fabriek.start_request_outcome WHERE id=$1`, [committed]);
    const afterAudit = (await lookup(committed)).json();
    assert.equal(afterAudit.status, "committed");
    assert.equal(afterAudit.case_id, null);
    const results = await Promise.all([post(successfulRequest), post(successfulRequest)]);
    assert.ok(results.every(response => response.statusCode === 200 && response.json().replayed));
    const { rows: [counts] } = await beheerDb.query(
      "SELECT (SELECT count(*) FROM fabriek.stapregistratie WHERE id=$1) AS registrations, (SELECT count(*) FROM fabriek.start_request_outcome WHERE id=$1) AS outcomes",
      [committed]);
    assert.deepEqual(counts, { registrations: 1, outcomes: 1 });
    const racedTarget = randomUUID();
    await bestaandeBatch("B-2026-0992", racedTarget);
    const raced = { ...successfulRequest, id: randomUUID(), target_id: racedTarget };
    const concurrent = await Promise.all([post(raced), post(raced)]);
    assert.deepEqual(concurrent.map(response => response.statusCode).sort(), [200, 201]);
    assert.ok(concurrent.every(response => response.json().registration_id === raced.id));
  } finally {
    await beheerDb.query("ALTER TABLE fabriek.start_request_outcome DROP CONSTRAINT IF EXISTS h1_test_write_fail");
    await gated.close();
  }
});
