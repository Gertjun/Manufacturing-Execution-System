// Vergelijkt wat Geert zelf aanmaakt (bijvoorbeeld WIN-…) met de referentieset REF- (#151, TESTDATA.md §4).
// Alleen lezen. Gebruik (vanuit api/): npx tsx ../tools/testdata/vergelijk.ts <eigenaar-url> <recept A> <recept B> [order A] [order B]
// Voorbeeld: npx tsx ../tools/testdata/vergelijk.ts postgres://postgres@localhost/batchgui REF-RECEPT WIN-RECEPT REF-ORDER WIN-ORDER
import { maakPool } from "../../api/src/db.js";

const [url, receptA, receptB, orderA, orderB] = process.argv.slice(2);
if (!url || !receptA || !receptB) {
  console.error("Gebruik: vergelijk.ts <eigenaar-url> <recept A> <recept B> [order A] [order B]");
  process.exit(2);
}
const db = maakPool(url);
const een = async (sql: string, args: unknown[]) => (await db.query(sql, args)).rows[0] ?? {};

/** Kenmerken van de laatst vrijgegeven versie van een masterrecept (op code). */
async function recept(code: string): Promise<Record<string, unknown>> {
  return een(`
    WITH m AS (SELECT id FROM fabriek.master_recipe WHERE code = $1),
         v AS (SELECT v.* FROM fabriek.master_recipe_version v JOIN m ON m.id = v.master_recipe_id
                WHERE EXISTS (SELECT 1 FROM fabriek.recipe_release r WHERE r.recipe_version_id = v.id) ORDER BY v.revision DESC LIMIT 1)
    SELECT (SELECT count(*) FROM fabriek.master_recipe_version x JOIN m ON m.id = x.master_recipe_id) AS "versies",
           v.revision AS "vrijgegeven revisie",
           (SELECT count(*) FROM fabriek.recipe_procedural_element e WHERE e.recipe_version_id = v.id AND e.kind = 'phase') AS "receptfasen",
           (SELECT count(*) FROM fabriek.recipe_step_binding b WHERE b.recipe_version_id = v.id) AS "gekoppelde stappen",
           (SELECT string_agg(p.code || ' ' || coalesce(l.lower_value::text, '') || '–' || coalesce(l.upper_value::text, ''), ', ' ORDER BY p.code)
              FROM fabriek.recipe_parameter p JOIN fabriek.recipe_parameter_limit l ON l.parameter_id = p.id AND l.category = 'process_limit'
             WHERE p.recipe_version_id = v.id) AS "procesgrenzen",
           (SELECT count(*) FROM fabriek.recipe_parameter_binding b WHERE b.recipe_version_id = v.id) AS "gekoppelde parameters",
           (SELECT string_agg(i.code || CASE WHEN i.confirmation_required THEN ' (bevestigen)' ELSE '' END, ', ') FROM fabriek.recipe_instruction i WHERE i.recipe_version_id = v.id) AS "instructies",
           (SELECT string_agg(c.code || ' ≥ ' || r.minimum_capacity, ', ') FROM fabriek.recipe_equipment_requirement r JOIN fabriek.equipment_class c ON c.id = r.equipment_class_id WHERE r.recipe_version_id = v.id) AS "middelenvereiste",
           (SELECT string_agg(r.qualification_code || ' × ' || r.required_count, ', ') FROM fabriek.recipe_personnel_requirement r WHERE r.recipe_version_id = v.id) AS "personeelsvereiste",
           (SELECT nominal_batch_count || CASE WHEN deviation_approval_required THEN ' (afwijking met goedkeuring)' ELSE '' END FROM fabriek.recipe_lot_rule r WHERE r.recipe_version_id = v.id) AS "lotnorm",
           (SELECT string_agg(DISTINCT d.domain || ':' || d.decision, ', ') FROM fabriek.recipe_review_round o JOIN fabriek.recipe_review_decision d ON d.round_id = o.id WHERE o.recipe_version_id = v.id) AS "beoordeling",
           (SELECT g.gebruikersnaam FROM fabriek.recipe_release r JOIN fabriek.gebruiker g ON g.id = r.released_by WHERE r.recipe_version_id = v.id LIMIT 1) AS "vrijgegeven door"
      FROM v`, [code]);
}

/** Kenmerken van een productieorder (op externe referentie) tot en met het lot. */
async function order(ref: string): Promise<Record<string, unknown>> {
  return een(`
    WITH o AS (SELECT * FROM fabriek.production_order WHERE external_reference = $1 ORDER BY id LIMIT 1),
         w AS (SELECT w.* FROM fabriek.work_request w JOIN o ON o.id = w.production_order_id),
         j AS (SELECT j.* FROM fabriek.job_order j JOIN w ON w.id = j.work_request_id)
    SELECT (SELECT status FROM o) AS "orderstatus",
           (SELECT string_agg(status, ', ') FROM w) AS "work request",
           (SELECT string_agg(status || ':' || n, ', ') FROM (SELECT status, count(*) n FROM j GROUP BY status) x) AS "job orders",
           (SELECT count(*) FROM j JOIN fabriek.job_order_equipment_plan e ON e.job_order_id = j.id) AS "met middel",
           (SELECT count(*) FROM j JOIN fabriek.job_order_personnel_plan p ON p.job_order_id = j.id) AS "met uitvoerder",
           (SELECT count(*) FROM j WHERE j.batch_id IS NOT NULL) AS "met batchnummer",
           (SELECT count(*) FROM j JOIN fabriek.control_recipe c ON c.job_order_id = j.id WHERE c.code = 'CR-' || (SELECT batchnummer FROM fabriek.batch b WHERE b.id = j.batch_id)) AS "Control Recipe per batch",
           (SELECT string_agg(DISTINCT g.gebruikersnaam, ', ') FROM j JOIN fabriek.job_dispatch d ON d.job_order_id = j.id JOIN fabriek.gebruiker g ON g.id = d.released_by) AS "werkvrijgave door",
           (SELECT l.status FROM fabriek.lot_control_recipe c JOIN fabriek.lot l ON l.id = c.lot_id WHERE c.work_request_id IN (SELECT id FROM w) LIMIT 1) AS "lotstatus",
           (SELECT c.actual_batch_count || ' van ' || c.nominal_batch_count FROM fabriek.lot_control_recipe c WHERE c.work_request_id IN (SELECT id FROM w) LIMIT 1) AS "batches in lot"`, [ref]);
}

function toon(titel: string, a: Record<string, unknown>, b: Record<string, unknown>, na: string, nb: string) {
  console.log(`\n${titel}\n${"kenmerk".padEnd(26)} | ${na.padEnd(34)} | ${nb.padEnd(34)} | gelijk`);
  for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
    const x = String(a[k] ?? "—"), y = String(b[k] ?? "—");
    const gelijk = k.endsWith(" door") ? "(naam)" : x === y ? "ja" : "NEE";
    console.log(`${k.padEnd(26)} | ${x.slice(0, 34).padEnd(34)} | ${y.slice(0, 34).padEnd(34)} | ${gelijk}`);
  }
}

try {
  toon("Masterrecept", await recept(receptA), await recept(receptB), receptA, receptB);
  if (orderA && orderB) toon("Order tot en met lot", await order(orderA), await order(orderB), orderA, orderB);
} finally {
  await db.end();
}
