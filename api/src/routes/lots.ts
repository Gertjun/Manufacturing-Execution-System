import { Genealogy } from "./genealogy.js";
import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { invoerContext, invoerTransactie, persoonlijkeTransactie } from "../auth.js";
import { personalSession, requireTransactionPermission } from "../modules/authorization/access.js";
import { inTransactie, lees } from "../db.js";
import { ApiFout, niet } from "../fouten.js";
import { registratieDetail, withRecipePhases } from "./registraties.js";
import { BatchNummer, LotNummer, PaspoortRegel, RegistratieDetail, RegistratieKort, REGISTRATIE_SQL, StapCode, NulGetal } from "./schemas.js";

import { measurementEvidenceColumns, measurementEvidenceJoin } from "./measurement-evidence.js";
import { MeasurementEvidence } from "./schemas.js";
import { withWorkContext } from "./work-context.js";

const Lot = Type.Object({
  lotnummer: Type.String(),
  status: Type.String(),
  aangemaakt_op: Type.String({ format: "date-time" }),
  batches: Type.Array(Type.String()),
  direct_lot: Type.Optional(Type.Boolean({ description: "Rechtstreeks gemaakt, zonder batches (D199)" })),
});

const LOT_SQL = `
  SELECT l.lotnummer, l.status, l.aangemaakt_op, l.direct_product_id IS NOT NULL AS direct_lot,
         coalesce(array_agg(b.batchnummer ORDER BY b.batchnummer) FILTER (WHERE b.id IS NOT NULL), '{}') AS batches
    FROM lot l LEFT JOIN batch b ON b.lot_id = l.id`;

const OptT = Type.Union([Type.Null(), Type.String()]);

const routes: FastifyPluginAsyncTypebox = async (app) => {
  // #104/#105 (D130): lot uit een work request. Alleen met verbinding; de database toetst voltooide batches,
  // lopende job orders, norm, reden, goedkeuring (ploegleider, wachtwoord) en compatibiliteit.
  app.get("/work-requests", {
    preHandler: personalSession,
    schema: { tags: ["lots"], description: "Open work requests met voltooide batches met Control Recipe, met wat er nog ontbreekt voor lotvorming.",
      response: { 200: Type.Array(Type.Object({}, { additionalProperties: true })) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.work_request_lot_candidates() AS data")).rows[0].data));

  // D188: voltooide batches zonder lot; de planner of de ploegleider deelt ze in.
  app.get("/unassigned-batches", {
    preHandler: personalSession,
    schema: { tags: ["lots"], response: { 200: Type.Array(Type.Object({ batchnummer: Type.String(), product: Type.String(), production_order_code: Type.String() })) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async (tx) =>
    (await tx.query("SELECT fabriek.unassigned_lot_batches() AS data")).rows[0].data));

  app.post("/work-requests/:id", {
    preHandler: personalSession,
    schema: { tags: ["lots"], params: Type.Object({ id: Type.String({ format: "uuid" }) }),
      description: "Lot vormen uit alle voltooide batches van het work request. Herhaald lot-id geeft de vastgelegde uitkomst.",
      body: Type.Object({
        id: Type.String({ format: "uuid", description: "Id voor het lot, door het apparaat gemaakt" }),
        registratieId: Type.String({ format: "uuid", description: "Id voor de registratie van de lotstap" }),
        lotnummer: Type.Optional(Type.Union([Type.Null(), LotNummer], { description: "Alleen nodig als er nog geen lotnummer is uitgegeven (D189)" })),
        reden: Type.Union([Type.Null(), Type.String({ minLength: 3, maxLength: 2000 })]),
        wachtwoord: Type.Union([Type.Null(), Type.String({ minLength: 1, maxLength: 200 })]),
        goedkeurder: Type.Optional(Type.Union([Type.Null(), Type.String({ minLength: 1, maxLength: 100, description: "Gebruikersnaam van de ploegleider die een afwijkend aantal goedkeurt; het wachtwoord is dan van die persoon (D190)" })])),
      }, { additionalProperties: false }),
      response: { 200: Type.Object({ status: Type.String(), registratie: Type.Optional(RegistratieDetail) }) } },
  }, async (req) => {
    const { pcId, operatorId } = await invoerContext(app.db, req);
    const r = await invoerTransactie(app.db, req, async (tx) =>
      (req.body.goedkeurder
        ? await tx.query<{ data: { status: string } }>("SELECT fabriek.work_request_form_lot_approved($1,$2,$3,$4,$5,$6,$7,$8,$9) AS data",
          [req.body.id, req.params.id, req.body.lotnummer ?? null, req.body.reden, req.body.goedkeurder, req.body.wachtwoord, pcId, operatorId, req.body.registratieId])
        : await tx.query<{ data: { status: string } }>("SELECT fabriek.work_request_form_lot($1,$2,$3,$4,$5,$6,$7,$8) AS data",
        [req.body.id, req.params.id, req.body.lotnummer ?? null, req.body.reden, req.body.wachtwoord, pcId, operatorId, req.body.registratieId])).rows[0].data);
    if (r.status === "locked") throw new ApiFout(429, "Te vaak een verkeerd wachtwoord. Wacht een minuut en probeer het opnieuw; er is niets vastgelegd.");
    if (r.status === "not_permitted") throw new ApiFout(403, `${req.body.goedkeurder} mag dit niet goedkeuren; dat doet de ploegleider`);
    if (r.status === "denied" && req.body.goedkeurder) throw new ApiFout(403, "Goedkeuring geweigerd: controleer de naam en het wachtwoord van de ploegleider");
    if (r.status === "denied") throw new ApiFout(403, "Het wachtwoord klopt niet. Er is niets vastgelegd.");
    return { status: r.status, registratie: await registratieDetail(app.db, req.body.registratieId) } as never;
  });

  // D191: de oude lotvorming (4 losse batches) is weg. Alleen een herhaald verzoek uit een oudere wachtrij krijgt nog zijn
  // vastgelegde lot terug; al het andere weigert de database met uitleg en gaat naar de ploegleider (D18).
  app.post(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots"],
        body: Type.Object({
          id: Type.Optional(Type.String({ format: "uuid", description: "Id voor het lot, door het apparaat gemaakt" })),
          registratieId: Type.Optional(Type.String({ format: "uuid", description: "Id voor de PS16-registratie" })),
          lotnummer: LotNummer,
          batchnummers: Type.Array(BatchNummer, { minItems: 4, maxItems: 4 }),
          afwijkingReden: Type.Optional(
            Type.Union([Type.Null(), Type.String({ minLength: 3, maxLength: 500, description: "Verplicht als de batches afwijken van een lotvoorstel" })]),
          ),
        }),
        response: {
          200: Type.Object({ lot: Lot, registratie: RegistratieDetail }),
          201: Type.Object({ lot: Lot, registratie: RegistratieDetail }),
        },
      },
    },
    async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const antwoord = async (status: 200 | 201) => {
        const [lot] = await lees(app.db, `${LOT_SQL} WHERE l.lotnummer = $1 GROUP BY l.id`, [req.body.lotnummer]);
        const [ps16] = await lees<{ id: string }>(app.db, `${REGISTRATIE_SQL} WHERE l.lotnummer = $1 AND s.is_lot_stap ORDER BY r.poging LIMIT 1`, [
          req.body.lotnummer,
        ]);
        return reply.status(status).send({ lot, registratie: await registratieDetail(app.db, ps16.id) } as never);
      };
      let opnieuw = false;
      await invoerTransactie(app.db, req, async (tx) => {
        const { rows } = await tx.query("SELECT batchnummer,id,product_id,lot_id FROM batch WHERE batchnummer = ANY($1) ORDER BY id FOR UPDATE", [req.body.batchnummers]);
        const gevonden = new Map(rows.map((r) => [r.batchnummer as string, r.id as string]));
        const ontbreekt = req.body.batchnummers.filter((n) => !gevonden.has(n));
        if (ontbreekt.length) throw niet(`Batch ${ontbreekt.join(", ")}`);
        if (new Set(req.body.batchnummers).size !== req.body.batchnummers.length) throw new ApiFout(422,"Dubbele batch");
        for (const row of rows) await requireTransactionPermission(tx,req.user.sub,"execution.lot.create",{product:row.product_id ?? undefined});
        if (req.body.id) {
          const { rows: [existing] } = await tx.query("SELECT l.lotnummer,(SELECT count(*)::int FROM batch WHERE lot_id=l.id) AS n FROM lot l WHERE id=$1", [req.body.id]);
          if (existing) {
            if (existing.lotnummer !== req.body.lotnummer || existing.n !== rows.length || rows.some(row=>row.lot_id!==req.body.id)) throw new ApiFout(409,"Dit id hoort bij een ander lot");
            const { rows: [original] } = await tx.query("SELECT operator_id FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id WHERE r.lot_id=$1 AND s.is_lot_stap ORDER BY r.poging LIMIT 1",[req.body.id]);
            if (original?.operator_id !== operatorId) throw new ApiFout(409,"Dit lot is door een andere operator geregistreerd");
            opnieuw=true; return;
          }
        }
        await tx.query("SELECT execution_create_lot($1, $2, $3, $4, $5, $6, $7)", [
          req.body.lotnummer,
          req.body.batchnummers.map((n) => gevonden.get(n)),
          pcId,
          operatorId,
          req.body.id ?? null,
          req.body.registratieId ?? null,
          req.body.afwijkingReden?.trim() || null,
        ]);
      });
      return antwoord(opnieuw ? 200 : 201);
    },
  );

  // Lots zoeken en bladeren (nieuwste eerst), met het aantal afwijkingen per lot.
  app.get(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots"],
        querystring: Type.Object({
          zoek: Type.Optional(Type.String({ description: "Deel van een lot- of batchnummer" })),
          product: Type.Optional(Type.String({ description: "Alleen lots van dit product (productcode, D55). Leeg = alle producten" })),
          limiet: Type.Optional(Type.Integer({ minimum: 1, maximum: 500, default: 50 })),
        }),
        response: {
          200: Type.Array(Type.Intersect([Lot, Type.Object({ afwijkingen: Type.Integer(), herbewerkingen: Type.Integer(), product: Type.Union([Type.String(), Type.Null()]),
            product_name: Type.Optional(Type.Union([Type.String(), Type.Null()])), rework_open: Type.Optional(Type.Boolean()) })])),
        },
      },
    },
    async (req) => {
      const zoek = req.query.zoek ? `%${req.query.zoek.toUpperCase()}%` : null;
      return lees(
        app.db,
        `SELECT l.lotnummer, l.status, l.aangemaakt_op, l.direct_product_id IS NOT NULL AS direct_lot,
                (SELECT coalesce(array_agg(b.batchnummer ORDER BY b.batchnummer), '{}') FROM batch b WHERE b.lot_id = l.id) AS batches,
                (SELECT count(*) FROM lotpaspoort p WHERE p.lotnummer = l.lotnummer AND p.markering <> 'ok') AS afwijkingen,
                (SELECT count(*) FROM stapregistratie r WHERE r.lot_id = l.id AND r.herbewerking_start) AS herbewerkingen,
                (SELECT min(pr.code) FROM lot_scope_products(l.id) b JOIN product pr ON pr.id = b.product_id) AS product,
                (SELECT min(pr.naam) FROM lot_scope_products(l.id) b JOIN product pr ON pr.id = b.product_id) AS product_name,
                EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open') AS rework_open
           FROM lot l
          WHERE ($1::text IS NULL OR l.lotnummer LIKE $1
             OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id = l.id AND b.batchnummer LIKE $1))
            AND ($3::text IS NULL OR EXISTS (SELECT 1 FROM lot_scope_products(l.id) b JOIN product pr ON pr.id = b.product_id
                                              WHERE pr.code = $3))
            AND authorization_read_lot($4,l.id)
          ORDER BY l.aangemaakt_op DESC LIMIT $2`,
        [zoek, req.query.limiet ?? 50, req.query.product || null,req.user.sub],
      ) as never;
    },
  );

  app.get(
    "/:lotnummer",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots"],
        params: Type.Object({ lotnummer: LotNummer }),
        response: { 200: Type.Intersect([Lot, Type.Object({ registraties: Type.Array(RegistratieKort),
          rework: Type.Optional(Type.Union([Type.Null(), Type.Object({ processtap_code: Type.String(), processtap_name: Type.String(), reason: Type.String(), ordered_at: Type.String(), status: Type.String() })],
            { description: "Lopende herbewerking van het lot (#183)" })) })]) },
      },
    },
    async (req) => {
      const [lot] = await lees(app.db, `${LOT_SQL} WHERE l.lotnummer = $1 AND authorization_read_lot($2,l.id) GROUP BY l.id`, [req.params.lotnummer,req.user.sub]);
      if (!lot) throw niet("Lot");
      // Op volgorde van uitvoering, zoals bij een batch: een herhaalde lotstap staat dan op haar eigen plek (D175).
      const registraties = await withRecipePhases(app.db, await lees(app.db, `${REGISTRATIE_SQL} WHERE l.lotnummer = $1 ORDER BY r.gestart_op, s.volgorde`, [
        req.params.lotnummer,
      ]));
      // #183: een bestelde herbewerking telt ook als het lot zelf nog op gereed staat; een gestarte tot het lot weer gereed is.
      const [rework] = await lees(app.db, `
        SELECT s.code AS processtap_code, s.naam AS processtap_name, h.reden AS reason, h.aangemaakt_op AS ordered_at,
               CASE WHEN h.status = 'open' THEN 'open'
                    WHEN NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
                     AND EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id WHERE r.lot_id = l.id AND k.status = 'open') THEN 'quality'
                    ELSE 'running' END AS status
          FROM lot l JOIN herbewerking h ON h.lot_id = l.id JOIN processtap s ON s.id = h.processtap_id
         WHERE l.lotnummer = $1 AND l.status <> 'geblokkeerd' AND (h.status = 'open' OR (h.status = 'gestart' AND l.status = 'in_productie'))
         ORDER BY (h.status = 'open') DESC, h.aangemaakt_op DESC, h.id LIMIT 1`, [req.params.lotnummer]);
      return { ...lot, registraties, rework: rework ? { ...rework, ordered_at: new Date((rework as { ordered_at: string }).ordered_at).toISOString() } : null } as never;
    },
  );

  // Herbewerking: lot terug naar een lot-stap; daarna alle volgende stappen opnieuw.
  app.post(
    "/:lotnummer/herbewerking",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots"],
        params: Type.Object({ lotnummer: LotNummer }),
        body: Type.Object({
          id: Type.Optional(Type.String({ format: "uuid" })),
          stapcode: StapCode,
          reden: Type.String({ minLength: 1, examples: ["te nat na verpakken"] }),
        }),
        response: { 201: RegistratieDetail },
      },
    },
    async (req, reply) => {
      const { pcId, operatorId } = await invoerContext(app.db, req);
      const id = await invoerTransactie(app.db, req, async (tx) => {
        // De gecontroleerde databasefunctie vergrendelt het lot en toetst alle leden opnieuw.
        // De app-rol heeft bewust geen UPDATE-recht op lot.
        const { rows } = await tx.query("SELECT id FROM lot WHERE lotnummer = $1", [req.params.lotnummer]);
        if (!rows[0]) throw niet("Lot");
        const { rows: members } = await tx.query<{product_id:string|null}>("SELECT product_id FROM lot_scope_products($1)", [rows[0].id]);
        for (const member of members.length ? members : [{product_id:null}]) await requireTransactionPermission(tx,req.user.sub,"execution.rework",{product:member.product_id ?? undefined});
        const r = await tx.query("SELECT execution_step_rework($1, $2, $3, $4, $5, $6) AS id", [
          rows[0].id,
          req.body.stapcode,
          req.body.reden,
          pcId,
          operatorId,
          req.body.id ?? null,
        ]);
        return r.rows[0].id as string;
      });
      return reply.status(201).send((await registratieDetail(app.db, id)) as never);
    },
  );

  // Eén meting uit het lotpaspoort met alles eromheen (0.32.0, #56): de versies (met correcties), wie wat deed,
  // en het keurresultaat van de batch of de herbewerkingen van het lot.
  const OptN = Type.Union([Type.Null(), Type.Number()]);
  app.get(
    "/:lotnummer/meting",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots", "analyse"],
        description: "Eén meting uit het lotpaspoort: alle versies, de effectieve versie en het keurresultaat van de batch of de herbewerkingen van het lot.",
        params: Type.Object({ lotnummer: LotNummer }),
        querystring: Type.Object({ nummer: Type.String({ description: "Batch- of lotnummer zoals in het lotpaspoort" }), stap: StapCode, poging: Type.Integer({ minimum: 1 }), veld: Type.String(), registration_id: Type.Optional(Type.String({ format: "uuid" })) }),
        response: {
          200: Type.Object({
            batch_of_lot: Type.String(), stap: Type.String(), stapnaam: Type.String(), poging: Type.Integer(), herbewerking_reden: OptT,
            veld: Type.String(), veldnaam: Type.String(), soort: Type.String(), eenheid: OptT, decimalen: Type.Union([Type.Null(), Type.Integer()]),
            operator: Type.String(), pc: Type.String(), gestart_op: Type.String({ format: "date-time" }), afgerond_op: Type.Union([Type.Null(), Type.String({ format: "date-time" })]),
            product: OptT,
            ...MeasurementEvidence,
            versies: Type.Array(Type.Object({
              setting: OptN, gemeten: Type.Number(), grens_min: OptN, grens_max: OptN, tolerantie: OptN, tolerantie_soort: OptT,
              markering: Type.String(), ingevoerd_op: Type.String({ format: "date-time" }), door: Type.String(), correctie_reden: OptT,
              is_original: Type.Optional(Type.Boolean()), is_effective: Type.Optional(Type.Boolean()),
            }), { description: "Op invoermoment gesorteerd; is_effective volgt de vervangingsketen, niet het tijdstip" }),
            besluiten: Type.Array(Type.Object({ besluit: Type.String(), reden: Type.String(), besloten_door: Type.String(), besloten_op: Type.String({ format: "date-time" }) })),
            herbewerkingen: Type.Array(Type.Object({ stap: Type.String(), poging: Type.Integer(), reden: OptT, gestart_op: Type.String({ format: "date-time" }) })),
          }),
        },
      },
    },
    async (req) => {
      const q = req.query;
      const matches = await lees<{ id: string; batch_id: string | null; lot_id: string }>(
        app.db,
        `SELECT r.id, r.batch_id, l.id AS lot_id, coalesce(b.batchnummer, l.lotnummer) AS batch_of_lot, s.code AS stap, s.naam AS stapnaam,
                r.poging, r.reden AS herbewerking_reden, v.code AS veld, v.naam AS veldnaam, v.soort, v.eenheid, v.decimalen,
                -- Wie de oorspronkelijke waarde invoerde; bij een overgenomen stap (#55) is dat niet altijd wie startte.
                coalesce(evidence.original_recorded_by, o.naam) AS operator,
                p.naam AS pc, r.gestart_op, r.afgerond_op, pr.code AS product,
                ${measurementEvidenceColumns}
           FROM lot l
           JOIN stapregistratie r ON r.lot_id = l.id OR r.batch_id IN (SELECT id FROM batch WHERE lot_id = l.id)
           LEFT JOIN batch b ON b.id = r.batch_id
           JOIN processtap s ON s.id = r.processtap_id
           JOIN veld v ON v.processtap_id = s.id AND v.code = $5
           JOIN operator o ON o.id = r.operator_id
           JOIN pc p ON p.id = r.pc_id
           LEFT JOIN product pr ON pr.id = r.product_id
           ${measurementEvidenceJoin("r.id", "v.id")}
          WHERE l.lotnummer = $1 AND authorization_read_lot($6,l.id) AND coalesce(b.batchnummer, l.lotnummer) = $2 AND s.code = $3 AND r.poging = $4
            AND ($7::uuid IS NULL OR r.id = $7)
          LIMIT 2`,
        [req.params.lotnummer, q.nummer, q.stap, q.poging, q.veld, req.user.sub, q.registration_id ?? null],
      );
      if (matches.length > 1)
        throw new ApiFout(409, "Deze meting heeft meerdere passende registraties. Geef de registratie-ID op.");
      const [r] = matches;
      if (!r) throw niet("Meting");
      const versies = await lees(
        app.db,
        `SELECT w.setting, w.gemeten, w.grens_min, w.grens_max, w.tolerantie, w.tolerantie_soort, w.markering, w.ingevoerd_op,
                coalesce(CASE WHEN w.vervangt_waarde_id IS NULL THEN o.naam ELSE g.gebruikersnaam END, '?') AS door,
                w.correctie_reden, (w.vervangt_waarde_id IS NULL) AS is_original,
                EXISTS (SELECT 1 FROM waarde_actueel current_value WHERE current_value.id=w.id) AS is_effective
           FROM waarde w JOIN veld v ON v.id = w.veld_id
           LEFT JOIN operator o ON o.id = w.ingevoerd_door LEFT JOIN gebruiker g ON g.id = w.gecorrigeerd_door
          WHERE w.stapregistratie_id = $1 AND v.code = $2
          ORDER BY w.ingevoerd_op, w.vervangt_waarde_id NULLS FIRST, w.id`,
        [r.id, q.veld],
      );
      const besluiten = r.batch_id
        ? await lees(app.db,
            `SELECT d.besluit, d.reden, g.gebruikersnaam AS besloten_door, d.besloten_op
               FROM batch_besluit d JOIN gebruiker g ON g.id = d.besloten_door WHERE d.batch_id = $1 ORDER BY d.besloten_op`, [r.batch_id])
        : [];
      const herbewerkingen = r.batch_id
        ? []
        : await lees(app.db,
            `SELECT s.code AS stap, x.poging, x.reden, x.gestart_op FROM stapregistratie x JOIN processtap s ON s.id = x.processtap_id
              WHERE x.lot_id = $1 AND x.herbewerking_start ORDER BY x.gestart_op`, [r.lot_id]);
      const { id: _id, batch_id: _b, lot_id: _l, ...rest } = r;
      return { ...rest, versies, besluiten, herbewerkingen } as never;
    },
  );

  app.get("/:lotnummer/genealogy", {
    onRequest: async (_req, reply) => { reply.header("Cache-Control", "no-store"); },
    preHandler: personalSession,
    schema: {
      tags: ["lots", "analyse"],
      description: "Historische lotgenealogie voor één persoonlijke selectie.",
      params: Type.Object({ lotnummer: LotNummer }, { additionalProperties: false }),
      response: { 200: Genealogy },
    },
  }, async req => persoonlijkeTransactie(app.db, req, async tx => {
    const { rows: [result] } = await tx.query("SELECT fabriek.lot_genealogy_read($1) AS data", [req.params.lotnummer]);
    if (!result?.data) throw niet("Lot");
    return result.data;
  }));

  // D199: uitgifte, recept en voortgang van een rechtstreeks lot; null bij een lot uit batches.
  app.get("/:lotnummer/direct", { preHandler: personalSession, schema: { tags: ["lots"], params: Type.Object({ lotnummer: LotNummer }),
      response: { 200: Type.Union([Type.Object({}, { additionalProperties: true }), Type.Null()]) } } },
    async req => persoonlijkeTransactie(app.db, req, async tx => (await tx.query("SELECT direct_lot_read($1) AS data", [req.params.lotnummer])).rows[0].data));

  // H3a: immutable formation evidence, not the current recipe or planning state.
  // The existing SECURITY DEFINER reader verifies the personal proof and all lot member scopes.
  app.get("/:lotnummer/formation-evidence", {
    // B1-F05: historical evidence is never cached, also not by an older client.
    onRequest: async (_req, reply) => { reply.header("Cache-Control", "no-store"); },
    preHandler: personalSession,
    schema: {
      tags: ["lots", "analyse"],
      description: "Vastgelegde lotvorming en samenstelling; geen huidige recept- of normreconstructie.",
      params: Type.Object({ lotnummer: LotNummer }),
      response: { 200: Type.Object({
        work_request_code: Type.String(),
        nominal_batch_count: Type.Integer(),
        actual_batch_count: Type.Integer(),
        deviation_reason: OptT,
        approval_required: Type.Boolean(),
        approved_by: OptT,
        formed_by: OptT,
        formed_at: Type.String({ format: "date-time" }),
        lot_route: Type.Array(Type.String()),
        composition: Type.Array(Type.Object({
          batchnummer: Type.String(),
          job_order_code: Type.Optional(OptT),
          control_recipe_code: Type.Optional(OptT),
          revision: Type.Optional(Type.Union([Type.Null(), Type.Integer()])),
          master_recipe_version_id: Type.Optional(OptT),
          control_recipe_revision_id: Type.Optional(OptT),
          recipe_release_id: Type.Optional(OptT),
        })),
      }) },
    },
  }, async req => persoonlijkeTransactie(app.db, req, async tx => {
    const { rows: [result] } = await tx.query("SELECT fabriek.lot_control_recipe_read($1) AS data", [req.params.lotnummer]);
    // Missing evidence and inaccessible evidence have the same externally visible result.
    if (!result?.data) throw niet("Vormingsbewijs");
    return result.data;
  }));

  // Lotpaspoort: alle actuele waarden van het lot en zijn batches.
  app.get(
    "/:lotnummer/paspoort",
    {
      preHandler: personalSession,
      schema: {
        tags: ["lots", "analyse"],
        params: Type.Object({ lotnummer: LotNummer }),
        querystring: Type.Object({ alleenAfwijkingen: Type.Optional(Type.Boolean()) }),
        response: {
          200: Type.Object({
            lotnummer: Type.String(),
            batches: Type.Array(Type.String()),
            aantal_afwijkingen: Type.Integer(),
            regels: Type.Array(PaspoortRegel),
            grondstoffen: Type.Array(Type.Object({
              batch_of_lot: Type.String(), stap: Type.String(), grondstof: Type.String(), grondstofnaam: Type.String(),
              partij: Type.String(), hoeveelheid: NulGetal(), eenheid: Type.Union([Type.Null(), Type.String()]),
              gecorrigeerd: Type.Boolean(),
            }), { description: "Gebruikte grondstofpartijen van het lot en zijn batches" }),
            product: Type.Optional(OptT), product_name: Type.Optional(OptT), order: Type.Optional(OptT),
            formed_by: Type.Optional(OptT), formed_at: Type.Optional(OptT), planned_batches: Type.Optional(Type.Union([Type.Null(), Type.Integer()])),
            members: Type.Optional(Type.Array(Type.Object({ batch: Type.String(), recipe: OptT, recipe_revision: Type.Union([Type.Null(), Type.Integer()]) }),
              { description: "Batches van het lot met hun recept (D207)" })),
            inspections: Type.Optional(Type.Array(Type.Object({ registration_id: Type.String(), number: Type.String(), step: Type.String(), step_name: Type.String(), attempt: Type.Integer(), status: Type.String(), decided_by: OptT, decided_at: OptT }))),
          }),
        },
      },
    },
    async (req) => {
      const [lot] = await lees<{ batches: string[] }>(app.db, `${LOT_SQL} WHERE l.lotnummer = $1 AND authorization_read_lot($2,l.id) GROUP BY l.id`, [
        req.params.lotnummer,req.user.sub,
      ]);
      if (!lot) throw niet("Lot");
      const regels = await lees<{ markering: string }>(
        app.db,
        `SELECT lp.*, ps.naam AS stapnaam, ${measurementEvidenceColumns} FROM lotpaspoort lp
          LEFT JOIN processtap ps ON ps.code=lp.stap
          LEFT JOIN veld v ON v.code=lp.veld
          ${measurementEvidenceJoin("lp.registration_id", "v.id")}
          WHERE lp.lotnummer = $1 AND (NOT $2 OR lp.markering <> 'ok')
          ORDER BY (lp.markering = 'ok'), lp.volgorde, lp.batch_of_lot, lp.poging, lp.veld`,
        [req.params.lotnummer, req.query.alleenAfwijkingen ?? false],
      );
      const [{ n }] = await lees<{ n: number }>(
        app.db,
        "SELECT count(*) AS n FROM lotpaspoort WHERE lotnummer = $1 AND markering <> 'ok'",
        [req.params.lotnummer],
      );
      const grondstoffen = await lees(
        app.db,
        `SELECT coalesce(b.batchnummer, l.lotnummer) AS batch_of_lot, s.code AS stap, g.code AS grondstof, g.naam AS grondstofnaam,
                u.partij, u.hoeveelheid, g.eenheid, u.vervangt_id IS NOT NULL AS gecorrigeerd
           FROM grondstof_gebruik_actueel u
           JOIN grondstof g ON g.id = u.grondstof_id
           JOIN stapregistratie r ON r.id = u.stapregistratie_id
           JOIN processtap s ON s.id = r.processtap_id
           LEFT JOIN batch b ON b.id = r.batch_id
           LEFT JOIN lot l ON l.id = coalesce(r.lot_id, b.lot_id)
          WHERE l.lotnummer = $1
          ORDER BY s.volgorde, 1, g.code`,
        [req.params.lotnummer],
      );
      // D207: kop van het paspoort (product, order, wie het lot vormde) en het recept per batch; alleen om te tonen.
      const [head] = await lees<{ product: string | null; product_name: string | null; order_code: string | null; planned_batches: number | null; formed_by: string | null; formed_at: Date | null }>(
        app.db, "SELECT * FROM lot_passport_head($1)", [req.params.lotnummer]);
      const inspections = await lees(app.db, `
        SELECT r.id AS registration_id, coalesce(b.batchnummer, l.lotnummer) AS number, s.code AS step, s.naam AS step_name, r.poging AS attempt, k.status,
               g.gebruikersnaam AS decided_by, to_char(k.besloten_op AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS decided_at
          FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id JOIN processtap s ON s.id = r.processtap_id
          LEFT JOIN batch b ON b.id = r.batch_id JOIN lot l ON l.id = coalesce(r.lot_id, b.lot_id)
          LEFT JOIN gebruiker g ON g.id = k.besloten_door WHERE l.lotnummer = $1 ORDER BY r.gestart_op, r.id`, [req.params.lotnummer]);
      const members = (await withWorkContext(app.db, lot.batches.map((batch) => ({ batch }) as { batch: string; work_context?: { recipe: string | null; recipe_revision: number | null } }), (x) => x.batch))
        .map((x) => ({ batch: x.batch, recipe: x.work_context?.recipe ?? null, recipe_revision: x.work_context?.recipe_revision ?? null }));
      return { lotnummer: req.params.lotnummer, batches: lot.batches, aantal_afwijkingen: n, regels, grondstoffen, product: head?.product ?? null, product_name: head?.product_name ?? null, order: head?.order_code ?? null,
        planned_batches: head?.planned_batches ?? null, formed_by: head?.formed_by ?? null, formed_at: head?.formed_at ? new Date(head.formed_at).toISOString() : null, inspections, members } as never;
    },
  );
};

export default routes;
