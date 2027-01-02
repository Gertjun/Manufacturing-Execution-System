import { withWorkContext } from "./work-context.js";
import { personalSession, requireTransactionPermission } from "../modules/authorization/access.js";
import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { apparaatMoment, invoerContext, invoerTransactie, persoonlijkeTransactie } from "../auth.js";
import { lees, type Db, type Tx } from "../db.js";
import { ApiFout, niet } from "../fouten.js";
import { BatchNummer, LotNummer, RegistratieDetail, RegistratieKort, REGISTRATIE_SQL, StapCode, NulGetal } from "./schemas.js";

const intussenGewijzigd = () => new ApiFout(409, "Dit is intussen door iemand anders gewijzigd; bekijk de stap opnieuw");

const Id = Type.Object({ id: Type.String({ format: "uuid" }) });

type Getal = number | null;
interface RecipeMaterial { code: string; element_code: string; material_code: string; material_name: string; material_revision: number;
  direction: "input" | "output"; scaling: string; quantity: Getal; unit: string; raw_material_id: string | null; raw_material_code: string | null }
interface ControlRecipeProjectie { occurrence?: { element_code: string; element_name: string; repeat_no?: number | null; repeat_count?: number | null } | null; code: string; revision: number; baseline: string; current_revision: number;
  occurrence_identity?: { revision_id: string; snapshot_id: string; occurrence_id: string } | null;
  fields: { veld_code: string; parameter_code: string; target_value: Getal; operating_lower: Getal; operating_upper: Getal; process_lower: Getal;
    process_upper: Getal; specification_lower: Getal; specification_upper: Getal; statistical_lower: Getal; statistical_upper: Getal }[];
  instructions?: { code: string; element_code: string; phase: boolean; text: string; confirmation_required: boolean;
    confirmed_at: string | null; confirmed_by_name: string | null }[];
  equipment?: { requirement_code: string; equipment_code: string; status: string }[]; held?: boolean;
  equipment_options?: { requirement_code: string; element_code: string; description: string; required_count: number;
    chosen: { equipment_code: string; equipment_name: string }[];
    candidates: { equipment_code: string; equipment_name: string; problem: string | null; planned?: boolean }[] }[] }

/** Geschiedenis van een batch of lot: per registratie de receptfase, het voorkomen en de poging binnen die fase (D175). */
export async function withRecipePhases<T extends object>(db: Db, registrations: T[]): Promise<T[]> {
  const ids = registrations.map((r) => (r as { id: string }).id);
  if (!ids.length) return registrations;
  const rows = await lees<{ registration_id: string; recipe_phase: object }>(db, "SELECT registration_id, recipe_phase FROM registration_recipe_phases($1::uuid[])", [ids]);
  const phases = new Map(rows.map((r) => [r.registration_id, r.recipe_phase]));
  return registrations.map((r) => { const phase = phases.get((r as { id: string }).id); return phase ? { ...r, recipe_phase: phase } : r; });
}

export async function registratieDetail(db: Db, id: string) {
  const [reg] = await lees(db, `${REGISTRATIE_SQL} WHERE r.id = $1`, [id]);
  if (!reg) throw niet("Registratie");
  const velden = await lees(
    db,
    `SELECT v.code, v.naam, v.soort, v.eenheid, v.decimalen, v.gemeten_door,
            -- Grenzen van de meting als die er is, anders wat nu geldt voor het product (D55).
            CASE WHEN w.id IS NULL THEN g.grens_min ELSE w.grens_min END AS grens_min,
            CASE WHEN w.id IS NULL THEN g.grens_max ELSE w.grens_max END AS grens_max,
            CASE WHEN w.id IS NULL THEN g.tolerantie ELSE w.tolerantie END AS tolerantie,
            coalesce(CASE WHEN w.id IS NULL THEN g.tolerantie_soort ELSE w.tolerantie_soort END, v.tolerantie_soort) AS tolerantie_soort,
            v.verplicht,
            CASE WHEN w.id IS NULL THEN NULL ELSE json_build_object(
              'id', w.id, 'setting', w.setting, 'gemeten', w.gemeten, 'markering', w.markering,
              'gecorrigeerd', w.vervangt_waarde_id IS NOT NULL, 'ingevoerd_op', w.ingevoerd_op) END AS waarde
       FROM stapregistratie r
       JOIN veld v ON v.processtap_id = r.processtap_id
       CROSS JOIN LATERAL registration_field_limits(r.id, v.id) g -- D185: nooit stil de algemene stapgrens bij een recept
       LEFT JOIN waarde_actueel w ON w.stapregistratie_id = r.id AND w.veld_id = v.id
      WHERE r.id = $1 AND (v.actief OR w.id IS NOT NULL)
      ORDER BY v.volgnummer`,
    [id],
  );
  // D149: bevat het recept materialen, dan bepaalt de receptfase welke grondstoffen horen (met de receptmaat);
  // anders de stapkoppeling van Beheer. Oudere invoerschermen negeren het extra veld recept (D18).
  const [mat] = await lees<{ data: { governed: boolean; materials: RecipeMaterial[] } }>(db,
    "SELECT control_recipe_registration_materials($1) AS data", [id]);
  const recept = mat?.data?.governed ? mat.data.materials : null;
  const grondstoffen = recept ? await lees(
    db,
    `WITH m AS (SELECT x FROM jsonb_array_elements($2::jsonb) x WHERE x->>'direction' = 'input' AND x->>'raw_material_id' IS NOT NULL)
     SELECT g.code, g.naam, g.eenheid, m.x IS NOT NULL AS verplicht,
            CASE WHEN m.x IS NULL THEN NULL ELSE json_build_object(
              'materiaal', m.x->>'material_code', 'naam', m.x->>'material_name', 'revisie', (m.x->>'material_revision')::int,
              'hoeveelheid', (m.x->>'quantity')::float8, 'eenheid', m.x->>'unit') END AS recept,
            CASE WHEN u.id IS NULL THEN NULL ELSE json_build_object(
              'id', u.id, 'partij', u.partij, 'hoeveelheid', u.hoeveelheid,
              'gecorrigeerd', u.vervangt_id IS NOT NULL, 'ingevoerd_op', u.ingevoerd_op) END AS gebruik
       FROM stapregistratie r
       JOIN grondstof g ON true
       LEFT JOIN m ON (m.x->>'raw_material_id')::uuid = g.id
       LEFT JOIN grondstof_gebruik_actueel u ON u.stapregistratie_id = r.id AND u.grondstof_id = g.id
      WHERE r.id = $1 AND (m.x IS NOT NULL OR u.id IS NOT NULL)
      ORDER BY g.code`,
    [id, JSON.stringify(recept)],
  ) : await lees(
    db,
    `SELECT g.code, g.naam, g.eenheid, coalesce(x.verplicht AND x.actief, false) AS verplicht,
            CASE WHEN u.id IS NULL THEN NULL ELSE json_build_object(
              'id', u.id, 'partij', u.partij, 'hoeveelheid', u.hoeveelheid,
              'gecorrigeerd', u.vervangt_id IS NOT NULL, 'ingevoerd_op', u.ingevoerd_op) END AS gebruik
       FROM stapregistratie r
       JOIN grondstof g ON true
       LEFT JOIN stap_grondstof x ON x.processtap_id = r.processtap_id AND x.grondstof_id = g.id
       LEFT JOIN grondstof_gebruik_actueel u ON u.stapregistratie_id = r.id AND u.grondstof_id = g.id
      WHERE r.id = $1 AND ((x.actief AND g.actief) OR u.id IS NOT NULL)
      ORDER BY g.code`,
    [id],
  );
  const [keuring] = await lees(
    db,
    `SELECT k.id, k.status, k.reden, g.gebruikersnaam AS besloten_door, k.besloten_op
       FROM keuring k LEFT JOIN gebruiker g ON g.id = k.besloten_door WHERE k.stapregistratie_id = $1`,
    [id],
  );
  const conflicten = await lees(db, `${CONFLICT_SQL} WHERE c.stapregistratie_id = $1 AND c.status = 'open' ORDER BY c.ontvangen_op`, [id]);
  // #120.7 (D124/C2): voor een batch met Control Recipe gelden voor gekoppelde velden de receptwaarden
  // van de revisie van deze registratie. Receptwaarden staan apart (recept); de meting houdt haar eigen
  // vastgelegde grenzen. Oudere invoerschermen negeren de extra velden (D18).
  const [cr] = await lees<{ data: ControlRecipeProjectie | null }>(db, "SELECT control_recipe_registration($1) AS data", [id]);
  const projectie = cr?.data ?? null;
  // #169 pakket 3 (D172): gemelde middelen die op een ploegleider wachten of geen akkoord kregen.
  const gemeld = projectie?.equipment_options?.length
    ? ((await lees<{ data: { eis: string; middel: string; status: string; reden: string; gemeld_op: string | null }[] }>(db,
        "SELECT lot_contract_equipment_reports($1) AS data", [id]))[0]?.data ?? []) : [];
  if (projectie) {
    for (const v of velden as Record<string, unknown>[]) {
      const f = projectie.fields.find(x => x.veld_code === v.code);
      if (!f) continue;
      v.recept = { parameter: f.parameter_code, doelwaarde: f.target_value, bediening_min: f.operating_lower, bediening_max: f.operating_upper,
        procesgrens_min: f.process_lower, procesgrens_max: f.process_upper, specificatie_min: f.specification_lower, specificatie_max: f.specification_upper,
        regelgrens_min: f.statistical_lower, regelgrens_max: f.statistical_upper };
      if (v.waarde === null) {
        const proces = f.process_lower !== null || f.process_upper !== null;
        v.grens_min = proces ? f.process_lower : f.specification_lower;
        v.grens_max = proces ? f.process_upper : f.specification_upper;
        v.tolerantie = null; v.tolerantie_soort = "absoluut";
      }
    }
  }
  const holdReason = projectie?.held ? (await lees<{ reason: string | null }>(db, "SELECT execution_hold_reason($1) AS reason",
    [(reg as { batchnummer?: string | null }).batchnummer ?? (reg as { lotnummer?: string | null }).lotnummer]))[0]?.reason : null;
  const control_recipe = projectie ? { code: projectie.code, revisie: projectie.revision, baseline: projectie.baseline, actuele_revisie: projectie.current_revision,
    // D151: bij een herhaalde lotstap ook het hoeveelste voorkomen; anders zoals voorheen.
    receptfase: projectie.occurrence ? { element_code: projectie.occurrence.element_code, element_name: projectie.occurrence.element_name,
      ...((projectie.occurrence.repeat_count ?? 1) > 1 ? { herhaling: { nummer: projectie.occurrence.repeat_no!, aantal: projectie.occurrence.repeat_count! } } : {}) } : null,
    occurrence_identity: projectie.occurrence_identity ?? null,
    instructies: (projectie.instructions ?? []).map(i => ({ code: i.code, element: i.element_code, receptfase: i.phase, tekst: i.text,
      bevestigen: i.confirmation_required, bevestigd_op: i.confirmed_at, bevestigd_door: i.confirmed_by_name })),
    middelen: (projectie.equipment ?? []).map(e => ({ eis: e.requirement_code, middel: e.equipment_code, status: e.status })),
    // D151: in een lotstap kiest de operator de middelen; alleen aanwezig als de lotfase middelen vraagt.
    ...(projectie.equipment_options?.length ? { middelkeuze: projectie.equipment_options.map(q => ({ eis: q.requirement_code,
      omschrijving: q.description, aantal: q.required_count, gekozen: q.chosen.map(c => c.equipment_code),
      ...(gemeld.some(g => g.eis === q.requirement_code)
        ? { gemeld: gemeld.filter(g => g.eis === q.requirement_code).map(({ middel, status, reden, gemeld_op }) => ({ middel, status, reden, gemeld_op })) } : {}),
      kandidaten: q.candidates.map(c => ({ middel: c.equipment_code, naam: c.equipment_name, reden: c.problem, ...(c.planned ? { gepland: true } : {}) })) })) } : {}),
    vastgehouden: projectie.held ?? false,
    ...(holdReason ? { hold_reason: holdReason } : {}),
    // Alleen als het recept materialen bevat; zonder materialen blijft het antwoord zoals voorheen.
    ...(recept ? { materialen: recept.map(m => ({ code: m.code, materiaal: m.material_code, naam: m.material_name, revisie: m.material_revision,
      richting: m.direction, hoeveelheid: m.quantity, eenheid: m.unit, grondstof: m.raw_material_code })) } : {}) } : null;
  // D192/D193: toelichtingen bij afwijkingen en een gemelde tikfout die nog op een beoordeling wacht.
  const review = await lees<{ code: string; notes: object[]; correction: object | null }>(db,
    "SELECT v.code, m.notes, m.correction FROM measurement_review(ARRAY[$1]::uuid[]) m JOIN veld v ON v.id = m.field_id", [id]);
  for (const v of velden as Record<string, unknown>[]) {
    const m = review.find((x) => x.code === v.code);
    if (m?.notes.length) v.notes = m.notes;
    if (m?.correction) v.correction = m.correction;
  }
  const [notice] = await lees<{ changes: object[] | null }>(db, "SELECT lot_start_context_open($1) AS changes", [id]);
  const [context] = await withWorkContext(db, [reg as { batchnummer?: string | null; lotnummer?: string | null }], (r) => r.batchnummer ?? r.lotnummer);
  return { ...context, velden, grondstoffen, keuring: keuring ?? null, conflicten, control_recipe, ...(notice?.changes ? { start_context_changes: notice.changes } : {}) };
}

/** De waarde in het verzoek hoort bij de registratie en het veld in het adres. */
async function valueOfField(tx: Tx, registration: string, field: string, value: string) {
  const { rows } = await tx.query("SELECT 1 FROM waarde w JOIN veld v ON v.id = w.veld_id WHERE w.id = $1 AND w.stapregistratie_id = $2 AND v.code = $3", [value, registration, field]);
  if (!rows[0]) throw niet("Meting");
}
/** De melding hoort bij de registratie in het adres. */
async function correctionOfRegistration(tx: Tx, registration: string, correction: string) {
  const { rows } = await tx.query("SELECT 1 FROM measurement_correction_belongs($1,$2) b WHERE b", [correction, registration]);
  if (!rows[0]) throw niet("Melding");
}

/** Open conflicten met wat er nu staat en wat er als tweede binnenkwam (#85, D75). */
export const CONFLICT_SQL = `
  SELECT c.id, CASE WHEN c.veld_id IS NULL THEN 'grondstof' ELSE 'waarde' END AS soort,
         coalesce(v.code, g.code) AS code,
         CASE WHEN c.veld_id IS NULL
              THEN u.partij || coalesce(', ' || replace(u.hoeveelheid::text, '.', ','), '')
              ELSE replace(w.gemeten::text, '.', ',') || coalesce(' (setting ' || replace(w.setting::text, '.', ',') || ')', '') END AS bestaand,
         coalesce(gw.gebruikersnaam, ow.naam, gu.gebruikersnaam, ou.naam) AS bestaand_door,
         coalesce(w.ingevoerd_op, u.ingevoerd_op) AS bestaand_op,
         CASE WHEN c.veld_id IS NULL
              THEN c.partij || coalesce(', ' || replace(c.hoeveelheid::text, '.', ','), '')
              ELSE replace(c.gemeten::text, '.', ',') || coalesce(' (setting ' || replace(c.setting::text, '.', ',') || ')', '') END AS nieuw,
         oc.naam AS nieuw_door, c.ingevoerd_op AS nieuw_op,
         CASE WHEN v.gemeten_door = 'kwaliteit' THEN 'kwaliteit' ELSE 'ploegleider' END AS wie_kiest
    FROM invoerconflict c
    JOIN operator oc ON oc.id = c.ingevoerd_door
    LEFT JOIN veld v ON v.id = c.veld_id
    LEFT JOIN grondstof g ON g.id = c.grondstof_id
    LEFT JOIN waarde_actueel w ON w.stapregistratie_id = c.stapregistratie_id AND w.veld_id = c.veld_id
    LEFT JOIN operator ow ON ow.id = w.ingevoerd_door
    LEFT JOIN gebruiker gw ON gw.id = w.gecorrigeerd_door
    LEFT JOIN grondstof_gebruik_actueel u ON u.stapregistratie_id = c.stapregistratie_id AND u.grondstof_id = c.grondstof_id
    LEFT JOIN operator ou ON ou.id = u.ingevoerd_door
    LEFT JOIN gebruiker gu ON gu.id = u.gecorrigeerd_door`;

async function registrationPermission(tx: Tx, userId: string, id: string, permission: string) {
  const { rows: [target] } = await tx.query<{ product_id: string | null }>(
    "SELECT product_id FROM stapregistratie WHERE id=$1", [id]);
  if (!target) throw niet("Registratie");
  await requireTransactionPermission(tx, userId, permission, { product: target.product_id ?? undefined });
}

const routes: FastifyPluginAsyncTypebox<{ startRequestTestRoutes?: boolean }> = async (app, options) => {
  if (options.startRequestTestRoutes) {
    const uuid = Type.String({ format: "uuid" });
    const nullableUuid = Type.Union([uuid, Type.Null()]);
    const schema = Type.Object({
      id: uuid, kind: Type.Union([Type.Literal("batch"), Type.Literal("lot")]),
      target_id: uuid, step_code: StapCode, revision_id: nullableUuid, application_id: nullableUuid,
      attempt: Type.Integer({ minimum: 1, maximum: 2147483647 }),
    }, { additionalProperties: false });
    app.post("/startverzoek", { preHandler: personalSession, schema: { body: schema } }, async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const body = req.body;
      const outcome = await persoonlijkeTransactie(app.db, req, async tx => {
        const { rows: [row] } = await tx.query(
          "SELECT start_request_submit($1,$2,$3,$4,$5,$6,$7,$8,$9) AS outcome",
          [body.id, pcId, operatorId, body.kind, body.target_id, body.step_code, body.revision_id, body.application_id, body.attempt]);
        return row.outcome;
      });
      return reply.status(outcome.status === "committed" ? (outcome.replayed ? 200 : 201) : 409).send(outcome);
    });
    app.get("/startverzoeken/:id", { preHandler: personalSession, schema: { params: Id } }, async (req, reply) => {
      const { pcId, operatorId } = req.user;
      if (!pcId || !operatorId) return reply.status(404).send({ status: "unverified" });
      const outcome = await persoonlijkeTransactie(app.db, req, async tx => {
        const { rows: [row] } = await tx.query("SELECT start_request_lookup($1,$2,$3) AS outcome",
          [req.params.id, pcId, operatorId]);
        return row.outcome;
      });
      return outcome ?? reply.status(404).send({ status: "unverified" });
    });
  }
  // Een stap starten voor een batch (PS1-PS15) of een lot (PS17-PS18).
  // Met een eigen id (UUID van het apparaat) is opnieuw versturen veilig.
  app.post(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        description:
          "Start een stap. PS16 start via POST /lots, herbewerking via POST /lots/{lotnummer}/herbewerking. " +
          "Kwaliteit start alleen een keuringsstap (#80); die is meteen afgerond en de keuring staat dan open.",
        body: Type.Object({
          id: Type.Optional(Type.String({ format: "uuid", description: "Door het apparaat gemaakt; maakt opnieuw versturen veilig" })),
          stapcode: StapCode,
          batchnummer: Type.Optional(BatchNummer),
          lotnummer: Type.Optional(LotNummer),
          control_recipe_revisie_id: Type.Optional(Type.String({ format: "uuid" })),
          control_recipe_stap_id: Type.Optional(Type.String({ format: "uuid" })),
          lot_application_id: Type.Optional(Type.String({ format: "uuid", description: "Lotstap uit het werkpakket: de receptfase waarvoor de getoonde gegevens golden (D176)" })),
          weighing_basis: Type.Optional(Type.Array(Type.String({ format: "uuid" }), { maxItems: 50, description: "De wegingen waarop de getoonde grenzen en hoeveelheden berusten (D177)" })),
          expected_attempt: Type.Optional(Type.Integer({ minimum: 1, maximum: 2147483647, description: "De hoeveelste keer deze stap volgens het scherm werd gestart (D177)" })),
          expected_rework_id: Type.Optional(Type.Union([Type.Null(), Type.String({ format: "uuid" })], { description: "De herbewerkingsopdracht die de medewerker zag; null: geen. Alleen samen met expected_attempt (D177)" })),
        }),
        response: { 200: RegistratieDetail, 201: RegistratieDetail },
      },
    },
    async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const { id, stapcode, batchnummer, lotnummer, control_recipe_revisie_id, control_recipe_stap_id, lot_application_id, weighing_basis, expected_attempt, expected_rework_id } = req.body;
      const expliciet = control_recipe_revisie_id !== undefined || control_recipe_stap_id !== undefined;
      if (expliciet && (!id || !batchnummer || lotnummer || !control_recipe_revisie_id || !control_recipe_stap_id))
        throw new ApiFout(400, "Een recepttoepassing vereist batch, registratie-ID, revisie-ID en stap-ID");
      if (!batchnummer === !lotnummer) throw new ApiFout(400, "Geef een batchnummer óf een lotnummer");
      if (lot_application_id && !lotnummer) throw new ApiFout(400, "Een lottoepassing hoort bij een lotnummer");
      if (weighing_basis && !lot_application_id) throw new ApiFout(400, "Een wegingsbasis hoort bij een lottoepassing");
      if ((expected_attempt === undefined) !== (expected_rework_id === undefined)) throw new ApiFout(400, "Geef de verwachte poging en herbewerking samen op");
      // G-H1-B1-02 (D177): alleen bij een nieuwe start; dezelfde start opnieuw versturen geeft gewoon de bestaande registratie.
      const checkExpectation = async (tx: Tx, registration: string) => {
        if (expected_attempt !== undefined) await tx.query("SELECT execution_start_expectation_check($1,$2,$3)", [registration, expected_attempt, expected_rework_id]);
      };
      let opnieuw = false, permitted = false;
      const nieuwId = await invoerTransactie(app.db, req, async (tx) => {
        if (id) await tx.query("SELECT legacy_start_request_lock($1)", [id]);
        let batchId: string | null = null;
        let lotId: string | null = null;
        if (batchnummer) {
          const { rows } = await tx.query("SELECT id FROM batch WHERE batchnummer = $1", [batchnummer]);
          if (!rows[0]) throw niet("Batch");
          batchId = rows[0].id;
        } else {
          const { rows } = await tx.query("SELECT id FROM lot WHERE lotnummer = $1", [lotnummer]);
          if (!rows[0]) throw niet("Lot");
          lotId = rows[0].id;
        }
        const { rows: [st] } = await tx.query<{ soort: string }>("SELECT soort FROM processtap WHERE code=$1", [stapcode]);
        if (!st) throw niet("Processtap");
        const { rows: [target] } = await tx.query<{ product_id: string | null }>(
          batchId ? "SELECT product_id FROM batch WHERE id=$1" :
            "SELECT CASE WHEN count(*)=count(product_id) AND count(DISTINCT product_id)=1 THEN (array_agg(product_id))[1] ELSE NULL END AS product_id FROM lot_scope_products($1)",
          [batchId ?? lotId]);
        const permission = st.soort === "keuring" ? "inspection.start" : "execution.start";
        await requireTransactionPermission(tx, req.user.sub, permission, { product: target?.product_id ?? undefined });
        permitted = true;
        if (id) {
          const { rows: [existing] } = await tx.query("SELECT r.batch_id,r.lot_id,s.code FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id WHERE r.id=$1", [id]);
          if (existing) {
            if (existing.code !== stapcode || existing.batch_id !== batchId || existing.lot_id !== lotId) throw new ApiFout(409,"Dit id hoort bij een andere registratie");
            await registrationPermission(tx, req.user.sub, id, permission);
            if (batchId) {
              await tx.query("SELECT execution_occurrence_start($1,$2,$3,$4,$5,$6,$7)",
                [stapcode,batchId,control_recipe_revisie_id ?? null,control_recipe_stap_id ?? null,pcId,operatorId,id]);
            }
            if (lot_application_id) await tx.query("SELECT lot_contract_start_check($1,$2)", [id, lot_application_id]);
            opnieuw = true;
            return id;
          }
        }
        if (expliciet) {
          const { rows } = await tx.query("SELECT execution_occurrence_start($1,$2,$3,$4,$5,$6,$7) AS id",
            [stapcode,batchId,control_recipe_revisie_id,control_recipe_stap_id,pcId,operatorId,id]);
          await checkExpectation(tx, rows[0].id);
          return rows[0].id as string;
        }
        const { rows } = await tx.query("SELECT execution_step_start($1, $2, $3, $4, $5, $6) AS id", [
          stapcode,
          batchId,
          lotId,
          pcId,
          operatorId,
          id ?? null,
        ]);
        // #182 (D176): de start hoort bij de receptfase die de medewerker zag; anders gaat de hele start terug.
        if (lot_application_id) await tx.query("SELECT lot_contract_start_check($1,$2)", [rows[0].id, lot_application_id]);
        await checkExpectation(tx, rows[0].id);
        // G-H1-B1-01 (D177): de start blijft staan; verschillen met wat de medewerker zag, worden een melding op de registratie.
        if (weighing_basis?.length) await tx.query("SELECT lot_start_context_compare($1,$2::uuid[])", [rows[0].id, weighing_basis]);
        return rows[0].id as string;
      }).catch(async (error: { code?: string }) => {
        // Hertest W66: was een collega net eerder, zeg dan wie; "laad opnieuw" helpt de operator niet. Status 409 blijft gelijk (D18).
        if (error?.code !== "40001" || !permitted) throw error;
        const [other] = await lees<{ step: string; person: string }>(app.db,
          `SELECT s.naam AS step, o.naam AS person FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id JOIN operator o ON o.id=r.operator_id
             LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id
            WHERE s.code=$1 AND r.status='open' AND ($2::text IS NULL OR b.batchnummer=$2) AND ($3::text IS NULL OR l.lotnummer=$3)
            ORDER BY r.gestart_op DESC LIMIT 1`, [stapcode, batchnummer ?? null, lotnummer ?? null]);
        if (!other) throw error;
        throw new ApiFout(409, `${other.person} is al bezig met ${other.step} van ${batchnummer ?? lotnummer}`);
      });
      return reply.status(opnieuw ? 200 : 201).send((await registratieDetail(app.db, nieuwId)) as never);
    },
  );

  app.get(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        querystring: Type.Object({
          status: Type.Optional(Type.Union([Type.Literal("open"), Type.Literal("afgerond"), Type.Literal("afgebroken")])),
          stapcode: Type.Optional(StapCode),
          limiet: Type.Optional(Type.Integer({ minimum: 1, maximum: 500, default: 100 })),
        }),
        response: { 200: Type.Array(RegistratieKort) },
      },
    },
    async (req) => {
      const params: unknown[] = [req.query.status ?? null, req.query.stapcode ?? null, req.query.limiet ?? 100, req.user.sub];
      return lees(
        app.db,
        `${REGISTRATIE_SQL} WHERE ($1::text IS NULL OR r.status = $1) AND ($2::text IS NULL OR s.code = $2)
          AND authorization_read_execution($4,r.product_id)
          ORDER BY r.gestart_op DESC LIMIT $3`,
        params,
      ) as never;
    },
  );

  app.get(
    "/:id",
    { preHandler: personalSession, schema: { tags: ["registraties"], params: Id, response: { 200: RegistratieDetail } } },
    async (req) => {
      const [row] = await lees<{ allowed: boolean }>(app.db, "SELECT authorization_read_execution($1,product_id) AS allowed FROM stapregistratie WHERE id=$2", [req.user.sub,req.params.id]);
      if (!row) throw niet("Registratie");
      if (!row.allowed) throw new ApiFout(403,"Geen geldige MES-leesbevoegdheid");
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // G-H1-B1-01 (D177): de medewerker heeft zijn waarden gecontroleerd aan de vastgelegde grenzen en hoeveelheden.
  app.post(
    "/:id/startgegevens/bevestigen",
    { preHandler: personalSession, schema: { tags: ["registraties"], params: Id, response: { 200: RegistratieDetail } } },
    async (req) => {
      await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.record");
        await tx.query("SELECT lot_start_context_acknowledge($1)", [req.params.id]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // Waarden invullen. Meerdere tegelijk; elke waarde mag een eigen id meekrijgen.
  app.post(
    "/:id/waarden",
    {
      // Kwaliteit vult de velden in die Kwaliteit meet (sinds 0.37.0, #64); de database bewaakt welke dat zijn.
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          waarden: Type.Array(
            Type.Object({
              id: Type.Optional(Type.String({ format: "uuid" })),
              veldcode: Type.String({ examples: ["S3.1"] }),
              setting: Type.Optional(NulGetal()),
              gemeten: Type.Number(),
            }),
            { minItems: 1 },
          ),
        }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        for (const w of req.body.waarden) {
          const { rows: [field] } = await tx.query<{ gemeten_door: string }>("SELECT v.gemeten_door FROM veld v JOIN stapregistratie r ON r.processtap_id=v.processtap_id WHERE r.id=$1 AND v.code=$2", [req.params.id,w.veldcode]);
          if (!field) throw niet("Veld");
          await registrationPermission(tx, req.user.sub, req.params.id, field.gemeten_door === "kwaliteit" ? "inspection.record" : "execution.record");
          if (w.id) {
            const { rows } = await tx.query(
              "SELECT stapregistratie_id FROM waarde WHERE id = $1 UNION ALL SELECT stapregistratie_id FROM invoerconflict WHERE invoer_id = $1", [w.id]);
            if (rows[0]) {
              if (rows[0].stapregistratie_id !== req.params.id) throw new ApiFout(409, "Dit waarde-id hoort bij een andere registratie");
              continue; // al ontvangen
            }
          }
          const veld = await tx.query(
            `SELECT v.id FROM veld v JOIN stapregistratie r ON r.processtap_id = v.processtap_id
              WHERE r.id = $1 AND v.code = $2`,
            [req.params.id, w.veldcode],
          );
          if (!veld.rows[0]) throw new ApiFout(422, `Veld ${w.veldcode} hoort niet bij deze registratie`);
          try {
            await tx.query("SAVEPOINT w");
            await tx.query(
              `INSERT INTO waarde (id, stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door)
               VALUES (coalesce($1, gen_random_uuid()), $2, $3, $4, $5, $6)`,
              [w.id ?? null, req.params.id, veld.rows[0].id, w.setting ?? null, w.gemeten, operatorId],
            );
          } catch (e) {
            if ((e as { constraint?: string }).constraint !== "waarde_een_origineel") throw e;
            // Al ingevuld, door iemand anders of op een andere pc: dezelfde waarde is goed, een andere wordt
            // een conflict dat een ploegleider (of Kwaliteit) oplost (#85, D75). De rest van de invoer gaat door.
            await tx.query("ROLLBACK TO SAVEPOINT w");
            await tx.query("SELECT leg_invoerconflict_vast($1, $2, $3, $4, $5, $6, $7)",
              [req.params.id, veld.rows[0].id, w.setting ?? null, w.gemeten, operatorId, pcId, w.id ?? null]);
          }
        }
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  app.post(
    "/:id/afronden",
    { preHandler: personalSession, schema: { tags: ["registraties"], params: Id, response: { 200: RegistratieDetail } } },
    async (req) => {
      // Wie afrondt, kan een ander zijn dan wie startte (ploegwissel, #55).
      const { pcId, operatorId } = await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.complete");
        await tx.query("SELECT execution_step_complete($1, $2, $3)", [req.params.id, operatorId, pcId]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // #121/U1: bevestiging van een instructie uit de Control Recipe, met de tekst zoals getoond. Mag in de
  // offline wachtrij (vóór het afronden); hetzelfde id geeft de vastgelegde bevestiging terug.
  app.post(
    "/:id/instructies",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          id: Type.String({ format: "uuid" }),
          code: Type.String({ minLength: 1, maxLength: 100 }),
          tekst: Type.String({ minLength: 1, maxLength: 4000 }),
        }, { additionalProperties: false }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.record");
        await tx.query("SELECT control_recipe_instruction_confirm($1,$2,$3,$4,$5,$6,$7)",
          [req.body.id, req.params.id, req.body.code, req.body.tekst, apparaatMoment(req), operatorId, pcId]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // D151: middel kiezen voor een lotstap. Het invoerscherm doet dit alleen met verbinding (D165); de server toetst (soort, gebied,
  // capaciteit, geblokkeerd, bezet). Elk verzoek-id krijgt één vaste uitslag: gekozen, of geweigerd (409 met outcome
  // "refused"); een later binnenkomend dubbel verzoek verandert die niet (G-163-B2 N01, N02). `uitzonderingen`: de
  // uitzonderingen van een ploegleider waarop de pc zich beroept (D166); ontbreekt er een, dan wordt de keuze geweigerd.
  // Nieuwe invoerschermen sturen dit nooit via de wachtrij; een oudere pc kan nog een wachtrijregel hebben. Een weigering
  // daarvan wordt zoals vroeger een offline zaak (D18, D124; G-163-B3 V02). De inhoud is begrensd en bevat geen geheim.
  app.post(
    "/:id/middelen",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          id: Type.String({ format: "uuid" }),
          eis: Type.String({ minLength: 1, maxLength: 100 }),
          middel: Type.String({ minLength: 1, maxLength: 100 }),
          uitzonderingen: Type.Optional(Type.Array(Type.String({ format: "uuid" }), { maxItems: 1000 })),
        }, { additionalProperties: false }),
        response: { 200: RegistratieDetail, 409: Type.Object({ fout: Type.String(), outcome: Type.Optional(Type.Literal("refused")),
          missing_exceptions: Type.Optional(Type.Array(Type.String())) }) },
      },
    },
    async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const result = await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.record");
        return (await tx.query("SELECT lot_contract_equipment_decide($1,$2,$3,$4,$5,$6,$7,$8) AS data",
          [req.body.id, req.params.id, req.body.eis, req.body.middel, req.body.uitzonderingen ?? [], apparaatMoment(req), operatorId, pcId])).rows[0].data as
          { status: string; reason?: string; missing_exceptions?: string[] };
      });
      // De weigering is vastgelegd; daarom geen fout binnen de transactie.
      if (result.status === "refused")
        return reply.status(409).send({ fout: result.reason ?? "Geweigerd", outcome: "refused", missing_exceptions: result.missing_exceptions ?? [] } as never);
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // #169 pakket 3 (D172): gebruikt middel melden na het werk in een lotstap zonder verbinding. Komt via de offline
  // wachtrij; het moment is dat van de melding op de pc. De server toetst het middel op dat moment: klopt het, dan staat
  // het vast als gekozen; anders wordt het een open zaak voor een ploegleider. Beide geven 200 met het detail. Geen keuze
  // die offline werd gemaakt (D165): alleen wat er is gebruikt. Hetzelfde id geeft dezelfde uitkomst.
  app.post(
    "/:id/middelen/gemeld",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          id: Type.String({ format: "uuid" }),
          eis: Type.String({ minLength: 1, maxLength: 100 }),
          middel: Type.String({ minLength: 1, maxLength: 100 }),
        }, { additionalProperties: false }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.record");
        await tx.query("SELECT lot_contract_equipment_report_record($1,$2,$3,$4,$5,$6,$7)",
          [req.body.id, req.params.id, req.body.eis, req.body.middel, apparaatMoment(req), operatorId, pcId]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // #163 (D166): uitzondering van de ploegleider als niet-verzonden invoer op deze pc de middelkeuze tegenhoudt. De pc
  // meldt alleen het aantal regels; reden, persoon en moment komen als open zaak bij "Invoer ter beoordeling".
  app.post(
    "/:id/middelen/uitzondering",
    {
      preHandler: personalSession,
      config: { directOnly: true },
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          id: Type.String({ format: "uuid" }),
          aantal: Type.Integer({ minimum: 1, maximum: 10000 }),
          reden: Type.String({ minLength: 3, maxLength: 500 }),
          wachtwoord: Type.String({ minLength: 1, maxLength: 200 }),
        }, { additionalProperties: false }),
        response: { 200: Type.Object({ status: Type.Literal("recorded"), id: Type.String() }), 403: Type.Object({ fout: Type.String() }), 429: Type.Object({ fout: Type.String() }) },
      },
    },
    async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const r = await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.correct");
        return (await tx.query("SELECT held_input_exception_record($1,$2,$3,$4,$5,$6,$7) AS data",
          [req.body.id, req.params.id, req.body.aantal, req.body.reden, req.body.wachtwoord, operatorId, pcId])).rows[0].data as { status: string; id: string };
      });
      // Een onjuist wachtwoord is geteld en vastgelegd; daarom geen fout binnen de transactie.
      if (r.status === "denied") return reply.status(403).send({ fout: "Het wachtwoord klopt niet" } as never);
      if (r.status === "locked") return reply.status(429).send({ fout: "Te veel onjuiste pogingen. Wacht even en probeer het opnieuw" } as never);
      return r as never;
    },
  );

  // D193: vrijwillige toelichting bij een waarde buiten de grens. Verandert niets aan de meting of de beoordeling.
  app.post(
    "/:id/waarden/:veldcode/toelichting",
    { preHandler: personalSession, config: { directOnly: true }, schema: { tags: ["registraties"], description: "Toelichting bij een afwijkende waarde (D193)",
      params: Type.Object({ id: Type.String({ format: "uuid" }), veldcode: Type.String() }),
      body: Type.Object({ id: Type.String({ format: "uuid" }), waarde_id: Type.String({ format: "uuid" }), tekst: Type.String({ minLength: 3, maxLength: 500 }) }, { additionalProperties: false }),
      response: { 200: RegistratieDetail } } },
    async (req) => {
      await persoonlijkeTransactie(app.db, req, async (tx) => {
        await valueOfField(tx, req.params.id, req.params.veldcode, req.body.waarde_id);
        await tx.query("SELECT measurement_note_add($1,$2,$3)", [req.body.id, req.body.waarde_id, req.body.tekst]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // D192: een tikfout in een meting van Kwaliteit melden. De waarde verandert pas als iemand anders de melding goedkeurt.
  app.post(
    "/:id/waarden/:veldcode/tikfout",
    { preHandler: personalSession, config: { directOnly: true }, schema: { tags: ["registraties"], description: "Tikfout in een kwaliteitsmeting melden (D192)",
      params: Type.Object({ id: Type.String({ format: "uuid" }), veldcode: Type.String() }),
      body: Type.Object({ id: Type.String({ format: "uuid" }), waarde_id: Type.String({ format: "uuid" }), setting: Type.Optional(NulGetal()), gemeten: Type.Number(),
        reden: Type.String({ minLength: 3, maxLength: 500 }) }, { additionalProperties: false }),
      response: { 200: RegistratieDetail } } },
    async (req) => {
      const { pcId } = await invoerContext(app.db, req);
      await persoonlijkeTransactie(app.db, req, async (tx) => {
        await valueOfField(tx, req.params.id, req.params.veldcode, req.body.waarde_id);
        await tx.query("SELECT measurement_correction_report($1,$2,$3,$4,$5,$6)",
          [req.body.id, req.body.waarde_id, req.body.setting ?? null, req.body.gemeten, req.body.reden, pcId]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  app.post(
    "/:id/tikfouten/:melding/besluit",
    { preHandler: personalSession, config: { directOnly: true }, schema: { tags: ["registraties"], description: "Gemelde tikfout goedkeuren of afwijzen, door iemand anders en met wachtwoord (D192)",
      params: Type.Object({ id: Type.String({ format: "uuid" }), melding: Type.String({ format: "uuid" }) }),
      body: Type.Object({ besluit: Type.Union([Type.Literal("goedkeuren"), Type.Literal("afwijzen")]), reden: Type.Optional(Type.String({ maxLength: 500 })),
        wachtwoord: Type.String({ minLength: 1, maxLength: 200 }) }, { additionalProperties: false }),
      response: { 200: RegistratieDetail, 403: Type.Object({ fout: Type.String() }), 429: Type.Object({ fout: Type.String() }) } } },
    async (req, reply) => {
      const outcome = await persoonlijkeTransactie(app.db, req, async (tx) => {
        await correctionOfRegistration(tx, req.params.id, req.params.melding);
        return (await tx.query("SELECT measurement_correction_decide($1,$2,$3,$4) AS outcome",
          [req.params.melding, req.body.besluit === "goedkeuren" ? "accepted" : "rejected", req.body.reden ?? null, req.body.wachtwoord])).rows[0].outcome as string;
      });
      if (outcome === "denied") return reply.status(403).send({ fout: "De melding is niet beoordeeld: controleer je wachtwoord" } as never);
      if (outcome === "locked") return reply.status(429).send({ fout: "Te veel onjuiste pogingen. Wacht even en probeer het opnieuw" } as never);
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  app.post(
    "/:id/tikfouten/:melding/intrekken",
    { preHandler: personalSession, config: { directOnly: true }, schema: { tags: ["registraties"], description: "Eigen melding van een tikfout intrekken (D192)",
      params: Type.Object({ id: Type.String({ format: "uuid" }), melding: Type.String({ format: "uuid" }) }), response: { 200: RegistratieDetail } } },
    async (req) => {
      await persoonlijkeTransactie(app.db, req, async (tx) => {
        await correctionOfRegistration(tx, req.params.id, req.params.melding);
        await tx.query("SELECT measurement_correction_withdraw($1)", [req.params.melding]);
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  // Grondstoffen: partijnummer (en eventueel hoeveelheid) per grondstof van de stap.
  app.post(
    "/:id/grondstoffen",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Id,
        body: Type.Object({
          grondstoffen: Type.Array(
            Type.Object({
              id: Type.Optional(Type.String({ format: "uuid" })),
              code: Type.String({ examples: ["GS-A"] }),
              partij: Type.String({ minLength: 1, maxLength: 60, examples: ["LEV-GS-A-2611-03"] }),
              hoeveelheid: Type.Optional(NulGetal({ exclusiveMinimum: 0 })),
            }),
            { minItems: 1 },
          ),
        }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.record");
        for (const g of req.body.grondstoffen) {
          if (g.id) {
            const { rows } = await tx.query(
              "SELECT stapregistratie_id FROM grondstof_gebruik WHERE id = $1 UNION ALL SELECT stapregistratie_id FROM invoerconflict WHERE invoer_id = $1", [g.id]);
            if (rows[0]) {
              if (rows[0].stapregistratie_id !== req.params.id) throw new ApiFout(409, "Dit id hoort bij een andere registratie");
              continue; // al ontvangen
            }
          }
          const { rows: gs } = await tx.query("SELECT id FROM grondstof WHERE code = $1", [g.code]);
          if (!gs[0]) throw new ApiFout(422, `Onbekende grondstof ${g.code}`);
          try {
            await tx.query("SAVEPOINT g");
            await tx.query(
              `INSERT INTO grondstof_gebruik (id, stapregistratie_id, grondstof_id, partij, hoeveelheid, ingevoerd_door)
               VALUES (coalesce($1, gen_random_uuid()), $2, $3, $4, $5, $6)`,
              [g.id ?? null, req.params.id, gs[0].id, g.partij, g.hoeveelheid ?? null, operatorId],
            );
          } catch (e) {
            if ((e as { constraint?: string }).constraint !== "grondstof_gebruik_een_origineel") throw e;
            await tx.query("ROLLBACK TO SAVEPOINT g");
            await tx.query("SELECT leg_grondstofconflict_vast($1, $2, $3, $4, $5, $6, $7)",
              [req.params.id, gs[0].id, g.partij, g.hoeveelheid ?? null, operatorId, pcId, g.id ?? null]);
          }
        }
      });
      return (await registratieDetail(app.db, req.params.id)) as never;
    },
  );

  app.post(
    "/:id/grondstoffen/:code/correctie",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Type.Object({ id: Type.String({ format: "uuid" }), code: Type.String() }),
        body: Type.Object({
          partij: Type.String({ minLength: 1, maxLength: 60 }),
          hoeveelheid: Type.Optional(NulGetal({ exclusiveMinimum: 0 })),
          reden: Type.String({ minLength: 1 }),
          vervangt: Type.Optional(Type.String({ format: "uuid", description: "Id van de regel die je zag (sinds 0.52.0): is die intussen vervangen, dan weigert de server (#85)" })),
        }),
        response: { 201: RegistratieDetail },
      },
    },
    async (req, reply) => {
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.correct");
        const { rows } = await tx.query(
          `SELECT u.id, u.grondstof_id, u.hoeveelheid FROM grondstof_gebruik_actueel u JOIN grondstof g ON g.id = u.grondstof_id
            WHERE u.stapregistratie_id = $1 AND g.code = $2`,
          [req.params.id, req.params.code],
        );
        if (!rows[0]) throw niet("Grondstofregel");
        if (req.body.vervangt && req.body.vervangt !== rows[0].id) throw intussenGewijzigd();
        await tx.query(
          `INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, vervangt_id, correctie_reden, gecorrigeerd_door)
           VALUES ($1, $2, $3, $4, $5, $6, $7)`,
          [req.params.id, rows[0].grondstof_id, req.body.partij, req.body.hoeveelheid === undefined ? rows[0].hoeveelheid : req.body.hoeveelheid,
            rows[0].id, req.body.reden, req.user.sub],
        );
      });
      return reply.status(201).send((await registratieDetail(app.db, req.params.id)) as never);
    },
  );

  // Correctie van een waarde (ploegleider of hoger). Het origineel blijft bewaard.
  app.post(
    "/:id/waarden/:veldcode/correctie",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        params: Type.Object({ id: Type.String({ format: "uuid" }), veldcode: Type.String() }),
        body: Type.Object({
          setting: Type.Optional(NulGetal()),
          gemeten: Type.Number(),
          reden: Type.String({ minLength: 1 }),
          vervangt: Type.Optional(Type.String({ format: "uuid", description: "Id van de waarde die je zag (sinds 0.52.0): is die intussen vervangen, dan weigert de server (#85)" })),
        }),
        response: { 201: RegistratieDetail },
      },
    },
    async (req, reply) => {
      await invoerTransactie(app.db, req, async (tx) => {
        await registrationPermission(tx, req.user.sub, req.params.id, "execution.correct");
        const { rows } = await tx.query(
          `SELECT w.id, w.veld_id, w.setting FROM waarde_actueel w JOIN veld v ON v.id = w.veld_id
            WHERE w.stapregistratie_id = $1 AND v.code = $2`,
          [req.params.id, req.params.veldcode],
        );
        if (!rows[0]) throw niet("Waarde");
        if (req.body.vervangt && req.body.vervangt !== rows[0].id) throw intussenGewijzigd();
        const setting = req.body.setting === undefined ? rows[0].setting : req.body.setting;
        await tx.query(
          `INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
           VALUES ($1, $2, $3, $4, $5, $6, $7)`,
          [req.params.id, rows[0].veld_id, setting, req.body.gemeten, rows[0].id, req.body.reden, req.user.sub],
        );
      });
      return reply.status(201).send((await registratieDetail(app.db, req.params.id)) as never);
    },
  );
};

export default routes;
