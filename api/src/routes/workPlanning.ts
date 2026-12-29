import { Type, type FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import type { FastifyRequest } from "fastify";
import { persoonlijkeTransactie } from "../auth.js";
import { personalSession } from "../modules/authorization/access.js";
import { ApiFout } from "../fouten.js";

// Fase 5 (#117.4, #118, #119): productieorders, work schedules, work requests (lot),
// job orders (batch) en werkvrijgave. Geen actor of scope uit de HTTP-body; de persoonlijke
// transactie bindt de identiteit en iedere databasefunctie toetst de actuele doelcontext.
// De bestaande dagplanning onder /planning blijft ongewijzigd (D120).

const Id = Type.String({ format: "uuid" });
const NullId = Type.Union([Id, Type.Null()]);
const Time = Type.String({ format: "date-time" });
const NullTime = Type.Union([Time, Type.Null()]);
const Change = Type.Integer({ minimum: 0, maximum: 2147483646 });
const Text = Type.String({ maxLength: 2000 });
const NullText = Type.Union([Type.String({ maxLength: 100 }), Type.Null()]);
const Reason = Type.String({ minLength: 1, maxLength: 2000, pattern: "\\S" });
const NullReason = Type.Union([Reason, Type.Null()]);
const Password = Type.String({ minLength: 1, maxLength: 200 });
// Geen JSON-number: exacte decimale waarde als tekst tot aan PostgreSQL.
const Decimal = Type.String({ minLength: 1, maxLength: 256, pattern: "^[+-]?[0-9]+(?:\\.[0-9]+)?$" });
const Params = Type.Object({ id: Id });
const strict = { additionalProperties: false } as const;
const tags = ["werkplanning"];
const Created = Type.Object({ id: Id, code: Type.String(), change_no: Type.Integer() }, { additionalProperties: true });
const Changed = Type.Object({ change_no: Type.Integer({ minimum: 1 }) });
const Data = Type.Object({}, { additionalProperties: true });
const Expected = Type.Object({ expected_change_no: Change }, strict);
const ExpectedReason = Type.Object({ expected_change_no: Change, reason: Reason }, strict);
const ExpectedOptionalReason = Type.Object({ expected_change_no: Change, reason: NullReason }, strict);
const Confirmed = Type.Object({ expected_change_no: Change, reason: Reason, password: Password }, strict);

/** Pre-validation vóór AJV-coercion: een al afgerond JSON-number nooit als decimale tekst aannemen. */
function exactDecimal(...fields: string[]) {
  return async (req: FastifyRequest) => {
    const b = req.body as Record<string, unknown> | null;
    for (const f of fields) {
      if (typeof b?.[f] !== "string") throw new ApiFout(400, "Geef de exacte decimale waarde als tekst");
    }
  };
}

/** Herauthenticatie: denied/locked zijn retourwaarden; de transactie is gecommit (inlogpogingen blijven bewaard). */
function confirmed<T extends { status: string }>(result: T): T {
  if (result.status === "locked") throw new ApiFout(429, "Te vaak een verkeerd wachtwoord. Wacht een minuut en probeer het opnieuw; er is niets vastgelegd.");
  if (result.status === "denied") throw new ApiFout(403, "Het wachtwoord klopt niet. Er is niets vastgelegd.");
  return result;
}

type PlannedJob = { id: string; status: string };

const routes: FastifyPluginAsyncTypebox = async app => {
  const fn = <T>(req: FastifyRequest, sql: string, args: unknown[], column = "data") =>
    persoonlijkeTransactie(app.db, req, async tx => (await tx.query(sql, args)).rows[0][column] as T);

  // ---- Lezen ----
  app.get("/overview", { preHandler: personalSession, schema: { tags,
    querystring: Type.Object({ include_closed: Type.Optional(Type.Boolean()) }, strict), response: { 200: Data } } },
    // Bevinding 22 (H4): per geplande batch of de bezetting rond is; ontbreekt bij een oudere server.
    async req => persoonlijkeTransactie(app.db, req, async tx => {
      const data = (await tx.query("SELECT planning_overview($1) AS data", [req.query.include_closed ?? false])).rows[0].data as { orders?: { requests?: { jobs?: PlannedJob[] }[]; jobs?: PlannedJob[] }[] };
      const jobs = (data.orders ?? []).flatMap(o => [...(o.requests ?? []).flatMap(w => w.jobs ?? []), ...(o.jobs ?? [])]).filter(j => j.status === "planned");
      const staffing = jobs.length ? (await tx.query("SELECT planning_staffing($1::uuid[]) AS data", [[...new Set(jobs.map(j => j.id))]])).rows[0].data : {};
      return { ...data, staffing };
    }));
  app.get("/products", { preHandler: personalSession, schema: { tags, response: { 200: Type.Array(Data) } } },
    async req => fn(req, "SELECT planning_products() AS data", []));
  app.get("/schedules", { preHandler: personalSession, schema: { tags, response: { 200: Type.Array(Data) } } },
    async req => fn(req, "SELECT planning_schedule_list() AS data", []));
  app.get("/references/:id", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data } } },
    async req => fn(req, "SELECT planning_references($1) AS data", [req.params.id]));
  app.get("/jobs/:id", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data } } },
    // Bevinding 20 (H4): middelen en personen die in deze tijd al ander werk hebben.
    async req => persoonlijkeTransactie(app.db, req, async tx => ({
      ...(await tx.query("SELECT planning_job_detail($1) AS data", [req.params.id])).rows[0].data,
      occupancy: (await tx.query("SELECT planning_occupancy($1) AS data", [req.params.id])).rows[0].data,
      // D206: om welk middel, welke persoon en welk ander werk een waarschuwing gaat; en welke middelen nu niet kunnen.
      finding_details: (await tx.query("SELECT planning_finding_details(ARRAY[$1::uuid]) AS data", [req.params.id])).rows[0].data,
      candidate_status: (await tx.query("SELECT planning_candidate_status($1) AS data", [req.params.id])).rows[0].data })));
  // #120.3 (D124/C1): Control Recipe met alle baselines; dezelfde scope als het batchdetail.
  app.get("/jobs/:id/control-recipe/calculations", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data },
    description: "Herleiding van berekende waarden per revisie (#142) en, vóór de vrijgave, een proefberekening met uitkomst of reden." } },
    async req => fn(req, "SELECT control_recipe_calculations_read($1) AS data", [req.params.id]));
  app.get("/jobs/:id/control-recipe", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data } } },
    async req => fn(req, "SELECT control_recipe_read($1) AS data", [req.params.id]));
  app.get("/jobs/:id/warnings", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data } } },
    async req => fn(req, "SELECT planning_job_warnings($1) AS data", [req.params.id]));

  // ---- Productieorders (reguliere planning, geen wachtwoord) ----
  const OrderFields = { requested_quantity: Decimal, measurement_unit_id: Id, due_at: Time,
    priority: Type.Integer({ minimum: 1, maximum: 9 }), external_reference: NullText, description: Text };
  app.post("/orders", { preValidation: exactDecimal("requested_quantity"), preHandler: personalSession,
    schema: { tags, body: Type.Object({ product_id: Id, ...OrderFields }, strict), response: { 201: Created } } },
    async (req, reply) => {
      const b = req.body;
      const r = await fn<Record<string, unknown>>(req, "SELECT planning_order_create($1,$2::numeric,$3,$4,$5,$6,$7) AS data",
        [b.product_id, b.requested_quantity, b.measurement_unit_id, b.due_at, b.priority, b.external_reference, b.description]);
      return reply.code(201).send(r as never);
    });
  app.patch("/orders/:id", { preValidation: exactDecimal("requested_quantity"), preHandler: personalSession,
    schema: { tags, params: Params, body: Type.Object({ expected_change_no: Change, ...OrderFields }, strict), response: { 200: Changed } } },
    async req => {
      const b = req.body;
      return { change_no: await fn<number>(req, "SELECT planning_order_update($1,$2,$3::numeric,$4,$5,$6,$7,$8) AS data",
        [req.params.id, b.expected_change_no, b.requested_quantity, b.measurement_unit_id, b.due_at, b.priority, b.external_reference, b.description]) };
    });
  app.post("/orders/:id/release", { preHandler: personalSession, schema: { tags, params: Params, body: Expected, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_order_release($1,$2) AS data", [req.params.id, req.body.expected_change_no]) }));
  app.post("/orders/:id/close", { preHandler: personalSession, schema: { tags, params: Params, body: ExpectedOptionalReason, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_order_close($1,$2,$3) AS data", [req.params.id, req.body.expected_change_no, req.body.reason]) }));
  app.post("/orders/:id/cancel", { preHandler: personalSession, schema: { tags, params: Params, body: ExpectedReason, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_order_cancel($1,$2,$3) AS data", [req.params.id, req.body.expected_change_no, req.body.reason]) }));

  // ---- Work schedules ----
  const Period = { period_from: Time, period_until: Time, description: Text };
  app.post("/schedules", { preHandler: personalSession, schema: { tags, body: Type.Object({ hierarchy_id: Id, ...Period }, strict), response: { 201: Created } } },
    async (req, reply) => {
      const b = req.body;
      return reply.code(201).send(await fn(req, "SELECT planning_schedule_create($1,$2,$3,$4) AS data",
        [b.hierarchy_id, b.period_from, b.period_until, b.description]) as never);
    });
  app.patch("/schedules/:id", { preHandler: personalSession, schema: { tags, params: Params, body: Type.Object({ expected_change_no: Change, ...Period }, strict), response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_schedule_update($1,$2,$3,$4,$5) AS data",
      [req.params.id, req.body.expected_change_no, req.body.period_from, req.body.period_until, req.body.description]) }));
  app.post("/schedules/:id/revisions", { preHandler: personalSession, schema: { tags, params: Params, body: Type.Object({ expected_change_no: Change, ...Period }, strict), response: { 201: Created } } },
    async (req, reply) => reply.code(201).send(await fn(req, "SELECT planning_schedule_revise($1,$2,$3,$4,$5) AS data",
      [req.params.id, req.body.expected_change_no, req.body.period_from, req.body.period_until, req.body.description]) as never));
  app.post("/schedules/:id/publish", { preHandler: personalSession, schema: { tags, params: Params, body: Expected, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_schedule_publish($1,$2) AS data", [req.params.id, req.body.expected_change_no]) }));
  app.post("/schedules/:id/cancel", { preHandler: personalSession, schema: { tags, params: Params, body: ExpectedReason, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_schedule_cancel($1,$2,$3) AS data", [req.params.id, req.body.expected_change_no, req.body.reason]) }));

  // ---- Work requests (toekomstig lot) ----
  app.post("/requests", { preHandler: personalSession, schema: { tags, body: Type.Object({ production_order_id: Id, hierarchy_id: Id,
      norm_recipe_release_id: Id, nominal_batch_count: Type.Integer({ minimum: 1, maximum: 50 }), description: Text }, strict), response: { 201: Created } } },
    async (req, reply) => {
      const b = req.body;
      return reply.code(201).send(await fn(req, "SELECT planning_request_create($1,$2,$3,$4,$5) AS data",
        [b.production_order_id, b.hierarchy_id, b.norm_recipe_release_id, b.nominal_batch_count, b.description]) as never);
    });
  app.patch("/requests/:id", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ expected_change_no: Change, deviation_reason: NullReason, description: Text }, strict), response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_request_update($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_change_no, req.body.deviation_reason, req.body.description]) }));
  app.post("/requests/:id/cancel", { preHandler: personalSession, schema: { tags, params: Params, body: ExpectedReason, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_request_cancel($1,$2,$3) AS data", [req.params.id, req.body.expected_change_no, req.body.reason]) }));

  // ---- Rechtstreeks lot (D199): werkopdracht met lotnummer en de ene opdracht in één keer ----
  app.post("/direct-lots", { preValidation: exactDecimal("planned_quantity"), preHandler: personalSession,
    schema: { tags, description: "Lot plannen met een recept dat rechtstreeks een lot maakt, zonder batches (D199).",
      body: Type.Object({ production_order_id: Id, hierarchy_id: Id, recipe_release_id: Id, planned_quantity: Decimal, measurement_unit_id: Id,
        planned_start: Time, planned_end: Time, description: Text }, strict), response: { 201: Created } } },
    async (req, reply) => {
      const b = req.body;
      return reply.code(201).send(await fn(req, "SELECT planning_direct_lot_create($1,$2,$3,$4::numeric,$5,$6,$7,$8) AS data",
        [b.production_order_id, b.hierarchy_id, b.recipe_release_id, b.planned_quantity, b.measurement_unit_id, b.planned_start, b.planned_end, b.description]) as never);
    });

  // ---- Job orders (batch) ----
  const JobFields = { recipe_release_id: Id, planned_quantity: Decimal, measurement_unit_id: Id,
    planned_start: Time, planned_end: Time, sequence: Type.Integer({ minimum: 1, maximum: 10000 }) };
  app.post("/jobs", { preValidation: exactDecimal("planned_quantity"), preHandler: personalSession,
    schema: { tags, description: "Batch plannen (D188). Met production_order_id hoeft er nog geen lot te zijn; zonder volgt de batch de order en het gebied van het lot.",
      body: Type.Object({ work_request_id: Type.Optional(NullId), production_order_id: Type.Optional(Id), hierarchy_id: Type.Optional(NullId), ...JobFields }, strict), response: { 201: Created } } },
    async (req, reply) => {
      const b = req.body;
      if (b.production_order_id) return reply.code(201).send(await fn(req, "SELECT planning_order_job_create($1,$2,$3,$4,$5::numeric,$6,$7,$8,$9) AS data",
        [b.production_order_id, b.hierarchy_id ?? null, b.work_request_id ?? null, b.recipe_release_id, b.planned_quantity, b.measurement_unit_id, b.planned_start, b.planned_end, b.sequence]) as never);
      if (!b.work_request_id) throw new ApiFout(400, "Geef de productieorder of het lot van deze batch");
      return reply.code(201).send(await fn(req, "SELECT planning_job_create($1,$2,$3::numeric,$4,$5,$6,$7) AS data",
        [b.work_request_id, b.recipe_release_id, b.planned_quantity, b.measurement_unit_id, b.planned_start, b.planned_end, b.sequence]) as never);
    });
  app.patch("/jobs/:id", { preValidation: exactDecimal("planned_quantity"), preHandler: personalSession,
    schema: { tags, params: Params, body: Type.Object({ expected_change_no: Change, ...JobFields }, strict), response: { 200: Changed } } },
    async req => {
      const b = req.body;
      return { change_no: await fn<number>(req, "SELECT planning_job_update($1,$2,$3,$4::numeric,$5,$6,$7,$8) AS data",
        [req.params.id, b.expected_change_no, b.recipe_release_id, b.planned_quantity, b.measurement_unit_id, b.planned_start, b.planned_end, b.sequence]) };
    });
  app.post("/jobs/:id/cancel", { preHandler: personalSession, schema: { tags, params: Params, body: ExpectedReason, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_job_cancel($1,$2,$3) AS data", [req.params.id, req.body.expected_change_no, req.body.reason]) }));
  // D188: indelen in een lot door de planner of de ploegleider; de database toetst recht, product, recept en vorming.
  app.get("/jobs/:id/lots", { preHandler: personalSession, schema: { tags, params: Params, response: { 200: Data } } },
    async req => fn(req, "SELECT planning_job_lot_options($1) AS data", [req.params.id]));
  app.post("/jobs/:id/lot", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ expected_work_request_id: NullId, work_request_id: NullId, reason: NullReason }, strict), response: { 200: Data } } },
    async req => fn(req, "SELECT job_order_assign_lot($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_work_request_id, req.body.work_request_id, req.body.reason]));
  app.post("/jobs/:id/equipment", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ expected_change_no: Change, requirement_id: Id, equipment_id: Id }, strict), response: { 201: Data } } },
    async (req, reply) => reply.code(201).send(await fn(req, "SELECT planning_job_assign_equipment($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_change_no, req.body.requirement_id, req.body.equipment_id]) as never));
  app.post("/jobs/:id/personnel", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ expected_change_no: Change, requirement_id: Id, user_id: NullId }, strict), response: { 201: Data } } },
    async (req, reply) => reply.code(201).send(await fn(req, "SELECT planning_job_assign_personnel($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_change_no, req.body.requirement_id, req.body.user_id]) as never));
  app.post("/equipment-plans/:id/remove", { preHandler: personalSession, schema: { tags, params: Params, body: Expected, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_job_unassign_equipment($1,$2) AS data", [req.params.id, req.body.expected_change_no]) }));
  app.post("/personnel-plans/:id/remove", { preHandler: personalSession, schema: { tags, params: Params, body: Expected, response: { 200: Changed } } },
    async req => ({ change_no: await fn<number>(req, "SELECT planning_job_unassign_personnel($1,$2) AS data", [req.params.id, req.body.expected_change_no]) }));

  // ---- Werkvrijgave (D121/D122): wachtwoord bij vrijgave, intrekking en annulering ----
  const Jobs = Type.Array(Id, { minItems: 1, maxItems: 100, uniqueItems: true });
  app.post("/release-preview", { preHandler: personalSession, schema: { tags, body: Type.Object({ job_order_ids: Jobs }, strict), response: { 200: Data } } },
    async req => persoonlijkeTransactie(app.db, req, async tx => ({
      ...(await tx.query("SELECT work_release_preview($1::uuid[]) AS data", [req.body.job_order_ids])).rows[0].data,
      details: (await tx.query("SELECT planning_finding_details($1::uuid[]) AS data", [req.body.job_order_ids])).rows[0].data })));
  app.post("/releases", { preHandler: personalSession, schema: { tags, body: Type.Object({
      request_id: Id, job_order_ids: Jobs, expected_released_ids: Type.Array(Id, { maxItems: 100, uniqueItems: true }),
      rush: Type.Boolean(), reason: NullReason, valid_until: NullTime, password: Password }, strict), response: { 200: Data } } },
    async req => {
      const b = req.body;
      return confirmed(await fn<{ status: string }>(req, "SELECT work_release_confirmed($1,$2::uuid[],$3::uuid[],$4,$5,$6,$7) AS data",
        [b.request_id, b.job_order_ids, b.expected_released_ids, b.rush, b.reason, b.valid_until, b.password]));
    });
  app.post("/jobs/:id/revoke", { preHandler: personalSession, schema: { tags, params: Params, body: Confirmed, response: { 200: Data } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT work_release_revoke_confirmed($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_change_no, req.body.reason, req.body.password])));
  // D160/K2 (D186): uitgegeven werk van een latere dag naar voren halen binnen de lopende dienst; het plan blijft staan.
  app.post("/jobs/:id/advance", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ request_id: Id, expected_change_no: Change, reason: Reason, password: Password }, strict), response: { 200: Data } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT work_advance_confirmed($1,$2,$3,$4,$5) AS data",
      [req.body.request_id, req.params.id, req.body.expected_change_no, req.body.reason, req.body.password])));
  app.post("/jobs/:id/cancel-released", { preHandler: personalSession, schema: { tags, params: Params, body: Confirmed, response: { 200: Data } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT work_release_cancel_confirmed($1,$2,$3,$4) AS data",
      [req.params.id, req.body.expected_change_no, req.body.reason, req.body.password])));
};
export default routes;
