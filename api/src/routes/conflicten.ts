import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { invoerContext, invoerTransactie, persoonlijkeTransactie } from "../auth.js";
import { containsSecret } from "../geheim.js";
import { storableBodyFor } from "../bekendevelden.js";
import { personalSession } from "../modules/authorization/access.js";
import { lees } from "../db.js";
import { ApiFout, niet } from "../fouten.js";
import { CONFLICT_SQL, registratieDetail } from "./registraties.js";
import { Conflict, RegistratieDetail } from "./schemas.js";

/** Conflicten bij gelijktijdige invoer (#85, D75): wat twee keer is ingevuld, en de keuze welke blijft. */
const routes: FastifyPluginAsyncTypebox = async (app) => {
  app.get(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["conflicten"],
        description: "Open conflicten, oudste eerst, met de stap en de batch of het lot erbij.",
        response: {
          200: Type.Array(Type.Intersect([
            Conflict,
            Type.Object({
              registratie_id: Type.String({ format: "uuid" }),
              stap: Type.String(),
              nummer: Type.String({ description: "Batch- of lotnummer" }),
            }),
          ])),
        },
      },
    },
    async (req) => {
      // Productgebonden grants gelden uitsluitend voor het eigen product.
      const [gate] = await lees<{ allowed: boolean }>(app.db, `SELECT EXISTS (
        SELECT 1 FROM authorization_grant g
        CROSS JOIN (VALUES ('execution.correct'), ('inspection.decide')) p(permission)
        WHERE g.user_id=$1 AND authorization_permits($1,p.permission,NULL,g.product_id,NULL)
      ) AS allowed`, [req.user.sub]);
      if (!gate?.allowed) throw new ApiFout(403, "Geen geldige MES-bevoegdheid voor conflictbeoordeling");
      return (await lees(
        app.db,
        `SELECT x.*, r.id AS registratie_id, s.code AS stap, coalesce(b.batchnummer, l.lotnummer) AS nummer
           FROM (${CONFLICT_SQL} WHERE c.status = 'open') x
           JOIN invoerconflict c ON c.id = x.id
           JOIN stapregistratie r ON r.id = c.stapregistratie_id JOIN processtap s ON s.id = r.processtap_id
           LEFT JOIN batch b ON b.id = r.batch_id LEFT JOIN lot l ON l.id = r.lot_id
          CROSS JOIN LATERAL (SELECT CASE WHEN EXISTS (SELECT 1 FROM veld v WHERE v.id=c.veld_id AND v.gemeten_door='kwaliteit')
            THEN 'inspection.decide' ELSE 'execution.correct' END AS permission) p
          WHERE authorization_permits($1,p.permission,NULL,r.product_id,NULL)
            AND (r.lot_id IS NULL OR NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) lb
              WHERE NOT authorization_permits($1,p.permission,NULL,lb.product_id,NULL)))
          ORDER BY c.ontvangen_op`, [req.user.sub],
      )) as never;
    },
  );

  app.post(
    "/:id/oplossen",
    {
      preHandler: personalSession,
      schema: {
        tags: ["conflicten"],
        description:
          "Kies welke invoer blijft: bestaand (wat er staat) of nieuw (de tweede invoer, als correctie met reden; het origineel blijft bewaard). " +
          "Een kwaliteitsveld vereist inspection.decide; andere conflicten execution.correct. Dezelfde keuze opnieuw versturen geeft de stand terug.",
        params: Type.Object({ id: Type.String({ format: "uuid" }) }),
        body: Type.Object({
          keuze: Type.Union([Type.Literal("bestaand"), Type.Literal("nieuw")]),
          reden: Type.String({ minLength: 1, maxLength: 500 }),
        }),
        response: { 200: RegistratieDetail },
      },
    },
    async (req) => {
      const [c] = await lees<{ stapregistratie_id: string }>(app.db, "SELECT stapregistratie_id FROM invoerconflict WHERE id = $1", [req.params.id]);
      if (!c) throw niet("Conflict");
      await invoerTransactie(app.db, req, (tx) =>
        tx.query("SELECT execution_resolve_conflict($1, $2, $3)", [req.params.id, req.body.keuze, req.body.reden]));
      return (await registratieDetail(app.db, c.stapregistratie_id)) as never;
    },
  );

  // #120.5 (D124/C4): geweigerde offline invoer ter beoordeling; nooit automatisch verwerkt.
  app.get("/offline-invoer", {
    preHandler: personalSession,
    schema: { tags: ["conflicten"], description: "Geweigerde handelingen uit de offline wachtrij, met oorspronkelijke inhoud en herkomst.",
      querystring: Type.Object({ open: Type.Optional(Type.Boolean({ default: true })) }, { additionalProperties: false }),
      response: { 200: Type.Array(Type.Unknown()) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.execution_input_case_list($1) AS data", [req.query.open ?? true])).rows[0].data));

  // #122 (D129 V5): eigen geweigerde acties met reden en afhandeling, zonder inhoud van anderen.
  app.get("/offline-invoer/mijn", {
    preHandler: personalSession,
    schema: { tags: ["conflicten"], description: "Eigen geweigerde handelingen uit de offline wachtrij (open, of de laatste 14 dagen).",
      response: { 200: Type.Array(Type.Unknown()) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.execution_input_case_mine() AS data")).rows[0].data));

  // #161 (D164): bestaat er voor exact deze lokaal bewaarde verzoeken een eigen centrale zaak, en met welke status?
  // Geen tijdvenster; alleen zaken van de ingelogde gebruiker (andere eigenaar: geen antwoord).
  app.post("/offline-invoer/status", {
    preHandler: personalSession,
    schema: { tags: ["conflicten"], description: "Status van eigen centrale zaken voor lokaal bewaarde, geweigerde wachtrijverzoeken.",
      body: Type.Object({ requests: Type.Array(Type.Object({ path: Type.String({ minLength: 1, maxLength: 200 }),
        request_key: Type.String({ minLength: 1, maxLength: 200 }), registered_at: Type.String({ minLength: 20, maxLength: 40 }) },
        { additionalProperties: false }), { maxItems: 100 }) }, { additionalProperties: false }),
      response: { 200: Type.Array(Type.Object({ path: Type.String(), request_key: Type.String(), registered_at: Type.String(), case_id: Type.String(),
        status: Type.Union([Type.Literal("open"), Type.Literal("handled"), Type.Literal("rejected")]), payload: Type.Unknown() })) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.execution_input_case_lookup($1::jsonb) AS data", [JSON.stringify(req.body.requests)])).rows[0].data));

  // #177 (D174): alleen de status van zaken die op deze pc zijn vastgelegd (ook van een collega), zonder inhoud, naam of
  // reden. Zo kan de pc een afgesloten zaak van een collega archiveren zonder dat die collega eerst weer inlogt.
  app.post("/offline-invoer/zaakstatus", {
    preHandler: personalSession,
    config: { directOnly: true },
    schema: { tags: ["conflicten"], description: "Status (open, afgehandeld, afgewezen) van centrale zaken die op deze pc zijn vastgelegd; geen inhoud.",
      body: Type.Object({ cases: Type.Array(Type.String({ format: "uuid" }), { minItems: 1, maxItems: 100 }) }, { additionalProperties: false }),
      response: { 200: Type.Array(Type.Object({ case_id: Type.String(),
        status: Type.Union([Type.Literal("open"), Type.Literal("handled"), Type.Literal("rejected")]) }, { additionalProperties: false })) } },
  }, async (req) => {
    const { pcId } = await invoerContext(app.db, req);
    return persoonlijkeTransactie(app.db, req, async (tx) =>
      (await tx.query("SELECT fabriek.execution_input_case_pc_status($1,$2::jsonb) AS data", [pcId, JSON.stringify(req.body.cases)])).rows[0].data);
  });

  // #169 pakket 1 (D167): de oorspronkelijke persoon bevestigt met zijn wachtwoord dat achtergebleven invoer op deze pc van
  // hem is. De server legt niets vast; de pc verstuurt de invoer daarna op zijn eigen naam en elk verzoek wordt opnieuw getoetst.
  app.post("/offline-invoer/eigen-bevestigen", {
    preHandler: personalSession,
    config: { directOnly: true },
    schema: { tags: ["conflicten"], description: "Eigen achtergebleven invoer op deze pc bevestigen met het wachtwoord.",
      body: Type.Object({ wachtwoord: Type.String({ minLength: 1, maxLength: 200 }) }, { additionalProperties: false }),
      response: { 200: Type.Object({ status: Type.Literal("ok") }), 403: Type.Object({ fout: Type.String() }), 429: Type.Object({ fout: Type.String() }) } },
  }, async (req, reply) => {
    await invoerContext(app.db, req);
    const r = await persoonlijkeTransactie(app.db, req, async (tx) =>
      (await tx.query("SELECT fabriek.leftover_input_confirm($1) AS data", [req.body.wachtwoord])).rows[0].data as { status: string });
    if (r.status === "denied") return reply.status(403).send({ fout: "Het wachtwoord klopt niet" } as never);
    if (r.status === "locked") return reply.status(429).send({ fout: "Te veel onjuiste pogingen. Wacht even en probeer het opnieuw" } as never);
    if (r.status !== "ok") throw new ApiFout(409, "Bevestigen is niet gelukt");
    return { status: "ok" as const };
  });

  // #169 pakket 1 (D167): een ploegleider stuurt achtergebleven invoer van een afwezige collega met reden en wachtwoord naar
  // Invoer ter beoordeling. Per regel een open zaak met de oorspronkelijke inhoud, persoon en pc; niets wordt verwerkt.
  app.post("/offline-invoer/achtergebleven", {
    preHandler: personalSession,
    config: { directOnly: true },
    schema: { tags: ["conflicten"], description: "Achtergebleven invoer van een collega op deze pc met reden naar Invoer ter beoordeling.",
      body: Type.Object({
        reden: Type.String({ minLength: 3, maxLength: 500 }),
        wachtwoord: Type.String({ minLength: 1, maxLength: 200 }),
        regels: Type.Array(Type.Object({
          path: Type.String({ minLength: 1, maxLength: 200 }),
          request_key: Type.String({ minLength: 1, maxLength: 200 }),
          registered_at: Type.Optional(Type.Union([Type.String({ minLength: 20, maxLength: 40 }), Type.Null()])),
          payload: Type.Unknown(),
          user_id: Type.Optional(Type.Union([Type.String({ format: "uuid" }), Type.Null()])),
          operator_id: Type.Optional(Type.Union([Type.String({ format: "uuid" }), Type.Null()])),
        }, { additionalProperties: false }), { minItems: 1, maxItems: 100 }),
      }, { additionalProperties: false }),
      response: { 200: Type.Object({ status: Type.Literal("recorded"), cases: Type.Array(Type.Object({ path: Type.String(), request_key: Type.String(), case_id: Type.String(), case_status: Type.String() })) }),
        403: Type.Object({ fout: Type.String() }), 429: Type.Object({ fout: Type.String() }) } },
  }, async (req, reply) => {
    // D166: inhoud met een wachtwoord of token wordt nooit als zaak bewaard.
    if (req.body.regels.some((r) => containsSecret(r.payload))) throw new ApiFout(400, "Deze invoer bevat een wachtwoord of token en wordt niet bewaard");
    const { pcId } = await invoerContext(app.db, req);
    const r = await persoonlijkeTransactie(app.db, req, async (tx) =>
      (await tx.query("SELECT fabriek.leftover_input_case_record($1,$2,$3,$4::jsonb) AS data",
        // #170 (D174): per regel alleen de velden die de route van die regel kent.
        [req.body.reden, req.body.wachtwoord, pcId, JSON.stringify(req.body.regels.map((r) => ({ ...r, payload: storableBodyFor(r.path, r.payload) })))])).rows[0].data as { status: string; cases?: unknown[] });
    // Een onjuist wachtwoord is geteld en vastgelegd; daarom geen fout binnen de transactie.
    if (r.status === "denied") return reply.status(403).send({ fout: "Het wachtwoord klopt niet" } as never);
    if (r.status === "locked") return reply.status(429).send({ fout: "Te veel onjuiste pogingen. Wacht even en probeer het opnieuw" } as never);
    return r as never;
  });

  app.post("/offline-invoer/:id/afhandelen", {
    preHandler: personalSession,
    schema: { tags: ["conflicten"], params: Type.Object({ id: Type.String({ format: "uuid" }) }),
      body: Type.Object({ besluit: Type.Union([Type.Literal("rejected"), Type.Literal("handled")]), reden: Type.String({ minLength: 3, maxLength: 500 }),
        wachtwoord: Type.String({ minLength: 1, maxLength: 200 }) }, { additionalProperties: false }),
      // Een 403 is een onjuist wachtwoord (status) of een databaseregel, zoals vier ogen (fout, D167).
      response: { 200: Type.Object({ status: Type.String() }),
        403: Type.Object({ status: Type.Optional(Type.String()), fout: Type.Optional(Type.String()) }), 429: Type.Object({ status: Type.String() }) } },
  }, async (req, reply) => {
    const r = await persoonlijkeTransactie(app.db, req, async (tx) =>
      (await tx.query("SELECT fabriek.execution_input_case_resolve_confirmed($1,$2,$3,$4) AS data", [req.params.id, req.body.besluit, req.body.reden, req.body.wachtwoord])).rows[0].data as { status: string });
    if (r.status === "denied") return reply.status(403).send({ status: r.status } as never);
    if (r.status === "locked") return reply.status(429).send({ status: r.status } as never);
    return r;
  });
};

export default routes;
