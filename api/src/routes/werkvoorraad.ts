import { WorkContext, withWorkContext } from "./work-context.js";
import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { personalSession, requiresGlobalExecutionRead } from "../modules/authorization/access.js";
import { persoonlijkeTransactie } from "../auth.js";
import { lees } from "../db.js";
import { RegistratieKort, REGISTRATIE_SQL, StapCode } from "./schemas.js";

const routes: FastifyPluginAsyncTypebox = async (app) => {
  // #122 (D129): offline werkpakket voor de ingelogde persoon: vrijgegeven en gestarte batches met Control Recipe
  // binnen scope, met receptwaarden, instructies en middelen per stap en "offline geldig tot" (hoogstens 12 uur).
  app.get("/werkpakket", {
    preHandler: personalSession,
    schema: { tags: ["werkvoorraad"], description: "Offline werkpakket (D129 V1/V2). De pc bewaart het tot afmelden; de server blijft leidend bij synchronisatie.",
      response: { 200: Type.Object({ version: Type.Integer(), issued_at: Type.String(), offline_valid_until: Type.String(),
        batches: Type.Array(Type.Object({}, { additionalProperties: true })),
        lots: Type.Optional(Type.Array(Type.Object({}, { additionalProperties: true }), { description: "Lots die op een lotstap wachten, met de receptgegevens van die stap (D176); sinds 0304 ook lots zonder batches" })),
        held_lots: Type.Optional(Type.Array(Type.Object({}, { additionalProperties: true }), { description: "Lots zonder batches die de ploegleider vasthoudt, met de stap waar ze wachten (sinds 0304)" })) }) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.production_execution_package() AS data")).rows[0].data));

  // Per stap: hoeveel staat er open en hoeveel staat klaar.
  app.get(
    "/",
    {
      preHandler: requiresGlobalExecutionRead,
      schema: {
        tags: ["werkvoorraad"],
        response: {
          200: Type.Array(
            Type.Object({
              stapcode: Type.String(),
              stapnaam: Type.String(),
              niveau: Type.String(),
              open: Type.Integer(),
              wachtend: Type.Integer(),
              oudste_open: Type.Union([Type.Null(), Type.String({ format: "date-time" })]),
              oudste_wachtend: Type.Union([Type.Null(), Type.String({ format: "date-time" })]),
            }),
          ),
        },
      },
    },
    async () =>
      (await lees(
        app.db,
        `SELECT s.code AS stapcode, s.naam AS stapnaam, s.niveau,
                (SELECT count(*) FROM stapregistratie r WHERE r.processtap_id = s.id AND r.status = 'open') AS open,
                w.n AS wachtend,
                (SELECT min(r.gestart_op) FROM stapregistratie r WHERE r.processtap_id = s.id AND r.status = 'open') AS oudste_open,
                w.oudste AS oudste_wachtend
           FROM processtap s
           CROSS JOIN LATERAL (SELECT count(*) AS n, min(sinds) AS oudste FROM werkvoorraad(s.code)) w
          WHERE s.actief ORDER BY s.volgorde`,
      )) as never,
  );

  // Voor één stap: open registraties en wat klaarstaat om te starten.
  app.get(
    "/:stapcode",
    {
      preHandler: requiresGlobalExecutionRead,
      schema: {
        tags: ["werkvoorraad"],
        params: Type.Object({ stapcode: StapCode }),
        response: {
          200: Type.Object({
            open: Type.Array(RegistratieKort),
            // G-H1-B1-01 (D177): lots waarvan de grenzen bij de start afweken van wat de medewerker zag, tot hij dat bevestigt.
            start_notices: Type.Optional(Type.Array(Type.Object({ id: Type.String({ format: "uuid" }), lotnummer: Type.String() }))),
            planned_later: Type.Optional(Type.Array(Type.Object({ batch_number: Type.String(), product_code: Type.Union([Type.Null(), Type.String()]),
              product_name: Type.Union([Type.Null(), Type.String()]), planned_day: Type.String({ format: "date" }) }), { description: "Uitgegeven werk voor een latere dag dat in deze stap begint (D204)" })),
            wachtend: Type.Array(
              Type.Object({
                start_expectation: Type.Optional(Type.Union([Type.Null(), Type.Object({ attempt: Type.Integer(), rework_id: Type.Union([Type.Null(), Type.String({ format: "uuid" })]) })],
                  { description: "Wat er nu te starten is: de hoeveelste poging en welke herbewerking; de pc stuurt dit mee bij de start (D177)" })),
                soort: Type.Union([Type.Literal("batch"), Type.Literal("lot")]),
                nummer: Type.String(),
                sinds: Type.Union([Type.Null(), Type.String({ format: "date-time" })]),
                recipe_application_required: Type.Optional(Type.Boolean()),
                lot_contract_required: Type.Optional(Type.Boolean({ description: "Lot met bevroren lotcontract: de pc toont de invoer pas na bevestiging van de start (D175)" })),
                product: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Productcode (D55)" })),
                product_name: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Productnaam, om te tonen (D203)" })),
                hold_reason: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Reden van vasthouden (D204)" })),
                work_context: Type.Optional(WorkContext),
                herbewerking: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Reden, als dit een herbewerking is die hier start (#61)" })),
              }),
            ),
          }),
        },
      },
    },
    async (req) => {
      const open = await lees(app.db, `${REGISTRATIE_SQL} WHERE s.code = $1 AND r.status = 'open' ORDER BY r.gestart_op`, [
        req.params.stapcode,
      ]);
      const wachtend = await lees(
        app.db,
        `SELECT w.soort, w.nummer, w.sinds, coalesce(pb.code, pl.code) AS product, coalesce(pb.naam, pl.naam) AS product_name, execution_hold_reason(w.nummer) AS hold_reason,
                b.id IS NOT NULL AND batch_has_control_recipe(b.id) AS recipe_application_required,
                -- Eigen veld: een ouder invoerscherm leest recipe_application_required bij een lot als blokkade (D18).
                l.id IS NOT NULL AND EXISTS (SELECT 1 FROM lot_contract_progress(l.id)) AS lot_contract_required,
                execution_start_expectation(b.id, l.id, $1) AS start_expectation,
                (SELECT h.reden FROM herbewerking h JOIN processtap s ON s.id = h.processtap_id
                  WHERE h.status = 'open' AND s.code = $1 AND (h.batch_id = b.id OR h.lot_id = l.id)) AS herbewerking
           FROM werkvoorraad($1) w
           LEFT JOIN batch b ON w.soort = 'batch' AND b.batchnummer = w.nummer
           LEFT JOIN product pb ON pb.id = b.product_id
           LEFT JOIN lot l ON w.soort = 'lot' AND l.lotnummer = w.nummer
           LEFT JOIN product pl ON pl.id = lot_product(l.id)
          ORDER BY w.sinds`,
        [req.params.stapcode],
      );
      const start_notices = await lees(app.db, "SELECT id, lotnummer FROM lot_start_context_notices($1)", [req.params.stapcode]);
      const planned_later = await lees(app.db, "SELECT batch_number, product_code, product_name, planned_day::text FROM work_planned_later($1)", [req.params.stapcode]);
      const [openRows, waitingRows] = await Promise.all([
        withWorkContext(app.db, open as { batchnummer?: string | null; lotnummer?: string | null }[], (r) => r.batchnummer ?? r.lotnummer),
        withWorkContext(app.db, wachtend as { soort: string; nummer: string }[], (w) => w.nummer)]);
      return { open: openRows, wachtend: waitingRows, ...(planned_later.length ? { planned_later } : {}), ...(start_notices.length ? { start_notices } : {}) } as never;
    },
  );
};

export default routes;
