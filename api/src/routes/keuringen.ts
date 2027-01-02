import { persoonlijkeTransactie } from "../auth.js";
import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { personalSession, requireTransactionPermission } from "../modules/authorization/access.js";
import { inTransactie, lees } from "../db.js";
import { ApiFout, niet } from "../fouten.js";
import { registratieDetail } from "./registraties.js";
import { RegistratieDetail } from "./schemas.js";

/** Keuring door Kwaliteit (#64, D58): wat op een meting van Kwaliteit wacht, en het besluit. */
const routes: FastifyPluginAsyncTypebox = async (app) => {
  app.get(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["keuringen"],
        description: "Stappen die op Kwaliteit wachten (status open), oudste eerst; met stap alleen die stap.",
        querystring: Type.Object({ stap: Type.Optional(Type.String()) }),
        response: {
          200: Type.Array(Type.Object({
            id: Type.String({ format: "uuid" }),
            registratie_id: Type.String({ format: "uuid" }),
            soort: Type.Union([Type.Literal("batch"), Type.Literal("lot")]),
            nummer: Type.String(),
            product: Type.Union([Type.Null(), Type.String()]),
            product_name: Type.Optional(Type.Union([Type.Null(), Type.String()])),
            stap: Type.String(),
            stapnaam: Type.String(),
            recipe_phase: Type.Optional(Type.Union([Type.Null(), Type.Object({ element_code: Type.String(), element_name: Type.String() })])),
            sinds: Type.String({ format: "date-time" }),
            te_meten: Type.Integer({ description: "Verplichte velden van Kwaliteit die nog niet zijn ingevuld" }),
            afwijkingen: Type.Integer({ description: "Afwijkende metingen in deze stap" }),
          })),
        },
      },
    },
    async (req) =>
      lees(
        app.db,
        `SELECT k.id, r.id AS registratie_id, CASE WHEN r.batch_id IS NOT NULL THEN 'batch' ELSE 'lot' END AS soort,
                coalesce(b.batchnummer, l.lotnummer) AS nummer, p.code AS product, p.naam AS product_name, s.code AS stap, s.naam AS stapnaam,
                control_recipe_registration(r.id)->'occurrence' AS recipe_phase,
                coalesce(r.afgerond_op, k.aangemaakt_op) AS sinds,
                (SELECT count(*) FROM veld v WHERE v.processtap_id = s.id AND v.actief AND v.verplicht AND v.gemeten_door = 'kwaliteit'
                    AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = r.id AND w.veld_id = v.id))::int AS te_meten,
                (SELECT count(*) FROM waarde_actueel w WHERE w.stapregistratie_id = r.id AND w.markering <> 'ok')::int AS afwijkingen
           FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id JOIN processtap s ON s.id = r.processtap_id
           LEFT JOIN batch b ON b.id = r.batch_id LEFT JOIN lot l ON l.id = r.lot_id LEFT JOIN product p ON p.id = r.product_id
          WHERE k.status = 'open' AND ($1::text IS NULL OR s.code = $1)
            AND authorization_read_execution($2,r.product_id)
          ORDER BY sinds`,
        [req.query.stap ?? null,req.user.sub],
      ) as never,
  );


  app.post(
    "/:id/besluit",
    {
      preHandler: personalSession,
      schema: {
        tags: ["keuringen"],
        description:
          "Persoonlijk bevestigd proceskeuringsbesluit; geen offline herhaling of definitieve MES-vrijgave.",
        params: Type.Object({ id: Type.String({ format: "uuid" }) }),
        body: Type.Object({
          besluit: Type.Union([Type.Literal("vrijgegeven"), Type.Literal("herbewerken"), Type.Literal("afgekeurd")]),
          reden: Type.Optional(Type.Union([Type.Null(), Type.String({ maxLength: 500 })])),
          stapcode: Type.Optional(Type.String()),
          wachtwoord: Type.String({ minLength: 1, maxLength: 200 }),
        }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const [k] = await lees<{ stapregistratie_id: string }>(app.db, "SELECT stapregistratie_id FROM keuring WHERE id = $1", [req.params.id]);
      if (!k) throw niet("Keuring");
      try {
        const status = await inTransactie(app.db, req.user.naam, async (tx) => {
          const { rows: [target] } = await tx.query<{product_id: string | null}>("SELECT r.product_id FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE k.id=$1", [req.params.id]);
          if (!target) throw niet("Keuring");
          await requireTransactionPermission(tx, req.user.sub, "inspection.decide", { product: target.product_id ?? undefined });
          const { rows: [result] } = await tx.query<{status:string}>("SELECT quality_decision_confirmed($1,$2,'inspection',$3,$4,$5,$6,$7) AS status",[req.user.sub,req.user.sessionVersion,req.params.id,req.body.besluit,req.body.reden ?? null,req.body.stapcode ?? null,req.body.wachtwoord]);
          return result?.status;
        });
        if (status === "locked") throw new ApiFout(429,"Te veel wachtwoordpogingen");
        if (status !== "decided") throw new ApiFout(403,"Persoonlijke bevestiging geweigerd: controleer je wachtwoord");
      } catch (e) {
        // Twee mensen van Kwaliteit op dezelfde keuring (#85): het eerste besluit telt; zeg wie dat nam.
        if (!String((e as Error).message).includes("al beslist")) throw e;
        const [b] = await lees<{ status: string; door: string | null }>(app.db,
          "SELECT k.status, g.gebruikersnaam AS door FROM keuring k LEFT JOIN gebruiker g ON g.id = k.besloten_door WHERE k.id = $1", [req.params.id]);
        const wat = { vrijgegeven: "vrijgegeven", herbewerken: "herbewerken", afgekeurd: "afgekeurd" }[b?.status ?? ""] ?? b?.status;
        throw new ApiFout(409, `Over deze stap is al beslist door ${b?.door ?? "iemand anders"}: ${wat}`);
      }
      return (await registratieDetail(app.db, k.stapregistratie_id)) as never;
    },
  );

  // D205: na hoeveel tijd een meting te laat is, per product en keuring. De database toetst het recht (inspection.decide).
  const WaitLimit = Type.Object({ product_id: Type.String(), product: Type.String(), product_name: Type.String(), step_id: Type.String(), step: Type.String(), step_name: Type.String(),
    inspection_step: Type.Boolean(), wait_minutes: Type.Integer(), change_no: Type.Union([Type.Null(), Type.Integer()]), can_change: Type.Boolean() });
  app.get("/wachttijden", { preHandler: personalSession, schema: { tags: ["keuringen"],
    description: "Per product en keuring na hoeveel minuten een meting van Kwaliteit te laat is; change_no null = de standaardtijd geldt.", response: { 200: Type.Array(WaitLimit) } } },
    async (req) => (await lees<{ data: never }>(app.db, "SELECT inspection_wait_limit_list($1) AS data", [req.user.sub]))[0].data);
  app.put("/wachttijden/:product/:step", { preHandler: personalSession, schema: { tags: ["keuringen"],
    params: Type.Object({ product: Type.String({ format: "uuid" }), step: Type.String({ format: "uuid" }) }),
    body: Type.Object({ expected_change_no: Type.Union([Type.Null(), Type.Integer({ minimum: 0 })]), wait_minutes: Type.Integer({ minimum: 5, maximum: 10080 }) }, { additionalProperties: false }),
    response: { 200: Type.Object({ wait_minutes: Type.Integer(), change_no: Type.Integer() }) } } },
    async (req) => persoonlijkeTransactie(app.db, req, async (tx) => (await tx.query("SELECT inspection_wait_limit_set($1,$2,$3,$4) AS data",
      [req.params.product, req.params.step, req.body.expected_change_no, req.body.wait_minutes])).rows[0].data));
};

export default routes;
