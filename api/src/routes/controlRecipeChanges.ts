import { withWorkContext } from "./work-context.js";
import { Type, type FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import type { FastifyRequest } from "fastify";
import { persoonlijkeTransactie } from "../auth.js";
import { personalSession } from "../modules/authorization/access.js";
import { ApiFout } from "../fouten.js";
import { lees } from "../db.js";

// #120.6 (D124/C7): gecontroleerde wijzigingen van een gestarte Control Recipe. Matrix en regels in
// docs/mes/CONTROL-RECIPE-EXECUTION.md §15. Geen actor, rol of scope uit de body: de persoonlijke
// transactie bindt de identiteit en de database toetst bevoegdheid, klasse, vingerafdruk en status.

const Id = Type.String({ format: "uuid" });
const Params = Type.Object({ id: Id });
const strict = { additionalProperties: false } as const;
const tags = ["control-recipe-wijzigingen"];
const Data = Type.Object({}, { additionalProperties: true });
const Status = Type.Object({ status: Type.String() }, { additionalProperties: true });
const Reason = Type.String({ minLength: 3, maxLength: 2000, pattern: "\\S" });
const Password = Type.String({ minLength: 1, maxLength: 200 });
const Fingerprint = Type.String({ pattern: "^[0-9a-f]{64}$" });
const Role = Type.Union([Type.Literal("engineering"), Type.Literal("quality")]);
// Nieuwe waarde als object met exacte decimalen als tekst (null waar het recept geen grens kent);
// de database controleert vorm, getallen, eenheid en gelijkheid (geen tweede validatielaag hier).
const NewValue = Type.Object({}, { additionalProperties: true, maxProperties: 3 });

interface Execution { batchnummer: string; phases: ({ last_registration_id?: string | null } & Partial<Omit<Moment, "id">>)[] }
interface Moment { id: string; started_at: string; completed_at: string | null; performed_by: string }

/** Herauthenticatie: denied/locked zijn retourwaarden; de transactie is gecommit (inlogpogingen blijven bewaard). */
function confirmed<T extends { status: string }>(result: T): T {
  if (result.status === "locked") throw new ApiFout(429, "Te vaak een verkeerd wachtwoord. Wacht een minuut en probeer het opnieuw; er is niets vastgelegd.");
  if (result.status === "denied") throw new ApiFout(403, "Het wachtwoord klopt niet. Er is niets vastgelegd.");
  return result;
}

const routes: FastifyPluginAsyncTypebox = async app => {
  const fn = <T>(req: FastifyRequest, sql: string, args: unknown[]) =>
    persoonlijkeTransactie(app.db, req, async tx => (await tx.query(sql, args)).rows[0].data as T);

  app.get("/", { preHandler: personalSession, schema: { tags, description: "Wijzigingsaanvragen binnen je scope (aanvragers en goedkeurders).",
    querystring: Type.Object({ open: Type.Optional(Type.Boolean({ default: true })) }, strict), response: { 200: Type.Array(Data) } } },
    async req => fn(req, "SELECT control_recipe_change_list($1) AS data", [req.query.open ?? true]));
  app.get("/batches", { preHandler: personalSession, schema: { tags, description: "Gestarte batches met Control Recipe waarvoor je een wijziging mag aanvragen.",
    response: { 200: Type.Array(Data) } } },
    async req => fn(req, "SELECT control_recipe_change_batches() AS data", []));
  app.get("/batches/:id", { preHandler: personalSession, schema: { tags, params: Params,
    description: "Actuele revisie met per onderdeel klasse, vereiste goedkeuringen en of het al in uitvoering is.", response: { 200: Data } } },
    async req => fn(req, "SELECT control_recipe_change_context($1) AS data", [req.params.id]));

  app.post("/", { preHandler: personalSession, schema: { tags,
    description: "Aanvragen (Shift Supervisor). De database bepaalt de klasse; een afwijkende opgave wordt geweigerd. Klasse 2 (aanpasbare instructie) is direct actief. "
      + "supersedes_id: aangepaste versie van je eigen open aanvraag (opnieuw volledig goedkeuren). Herhaald id geeft de vastgelegde aanvraag terug.",
    body: Type.Object({ id: Id, batch_id: Id,
      item_kind: Type.Union([Type.Literal("parameter_limit"), Type.Literal("material_quantity"), Type.Literal("material_substitution"), Type.Literal("instruction")]),
      item_code: Type.String({ minLength: 1, maxLength: 100 }),
      limit_category: Type.Union([Type.Literal("target"), Type.Literal("operating_tolerance"), Type.Literal("process_limit"),
        Type.Literal("specification_limit"), Type.Literal("statistical_control_limit"), Type.Null()]),
      change_class: Type.Integer({ minimum: 1, maximum: 5 }),
      new_value: NewValue,
      reason: Reason, supersedes_id: Type.Union([Id, Type.Null()]), password: Password }, strict),
    response: { 200: Status } } },
    async req => {
      const b = req.body;
      return confirmed(await fn<{ status: string }>(req, "SELECT control_recipe_change_request_confirmed($1,$2,$3,$4,$5,$6,$7::jsonb,$8,$9,$10) AS data",
        [b.id, b.batch_id, b.item_kind, b.item_code, b.limit_category, b.change_class, JSON.stringify(b.new_value), b.reason, b.supersedes_id, b.password]));
    });

  // #149 klasse 1: de uitvoerder kiest een vooraf goedgekeurde keuze vóór de start van de stap (geen aanvraag, geen goedkeuring).
  app.get("/options", { preHandler: personalSession, schema: { tags,
    description: "Batches die in deze stap nog moeten starten, met de vooraf goedgekeurde keuzes van hun parameters in deze stap.",
    querystring: Type.Object({ stap: Type.String({ minLength: 1, maxLength: 100 }) }, strict), response: { 200: Type.Array(Data) } } },
    async req => fn(req, "SELECT control_recipe_options_for_step($1) AS data", [req.query.stap]));
  app.post("/options", { preHandler: personalSession, schema: { tags,
    description: "Uitvoeringskeuze vastleggen (execution.start en de vereiste kwalificaties). Herhaald id geeft de vastgelegde keuze terug.",
    body: Type.Object({ id: Id, batch_id: Id, parameter_code: Type.String({ minLength: 1, maxLength: 100 }),
      option_code: Type.String({ minLength: 1, maxLength: 40 }), remark: Type.Union([Type.String({ maxLength: 1000 }), Type.Null()]) }, strict),
    response: { 200: Status } } },
    async req => fn(req, "SELECT control_recipe_option_select($1,$2,$3,$4,$5) AS data",
      [req.body.id, req.body.batch_id, req.body.parameter_code, req.body.option_code, req.body.remark]));

  // #121 (D128): ISA-88-status van de uitvoering en vasthouden door de ploegleider (execution.hold, reden en wachtwoord).
  app.get("/execution", { preHandler: personalSession, schema: { tags,
    description: "Vrijgegeven en lopende batches met Control Recipe: status (klaar, actief, vastgehouden, voltooid, afgebroken), fasen en vasthouden.",
    response: { 200: Type.Array(Data) } } },
    async req => {
      const batches = await fn<Execution[]>(req, "SELECT control_recipe_execution_overview() AS data", []);
      // Punt 47: per fase wanneer en door wie. Alleen van registraties die de functie hierboven al aan deze persoon geeft.
      const ids = batches.flatMap((b) => b.phases.flatMap((x) => x.last_registration_id ?? []));
      const moments = new Map((ids.length ? await lees<Moment>(app.db, `SELECT r.id, r.gestart_op AS started_at, r.afgerond_op AS completed_at, o.naam AS performed_by
          FROM stapregistratie r JOIN operator o ON o.id = r.operator_id WHERE r.id = ANY($1::uuid[])`, [ids]) : []).map(({ id, ...moment }) => [id, moment]));
      for (const b of batches) for (const x of b.phases) if (x.last_registration_id) Object.assign(x, moments.get(x.last_registration_id));
      return withWorkContext(app.db, batches, (b) => b.batchnummer);
    });
  app.get("/execution/jobs/:id", { preHandler: personalSession, schema: { tags, params: Params,
    description: "Uitvoeringsstatus van één job order met Control Recipe (leeg zonder Control Recipe).", response: { 200: Type.Union([Data, Type.Null()]) } } },
    async req => fn(req, "SELECT control_recipe_execution_state($1) AS data", [req.params.id]));
  app.post("/holds", { preHandler: personalSession, schema: { tags,
    description: "Gestarte batch vasthouden: geen nieuwe stap tot vrijgeven; lopende stappen mogen worden afgerond. Los van de kwaliteitsbeoordeling. Herhaald id geeft de vastgelegde uitkomst.",
    body: Type.Object({ id: Id, batch_id: Id, reason: Reason, password: Password }, strict), response: { 200: Status } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT batch_hold_set($1,$2,$3,$4) AS data",
      [req.body.id, req.body.batch_id, req.body.reason, req.body.password])));
  // D199: hetzelfde voor een rechtstreeks lot.
  app.get("/lot-execution", { preHandler: personalSession, schema: { tags, description: "Uitgegeven en lopende lots zonder batches: stand, stappen en vasthouden (D199).",
    response: { 200: Type.Array(Data) } } }, async req => fn(req, "SELECT direct_lot_overview() AS data", []));
  app.post("/lot-holds", { preHandler: personalSession, schema: { tags,
      body: Type.Object({ id: Id, lot_number: Type.String({ minLength: 3, maxLength: 30 }), reason: Reason, password: Password }, strict), response: { 200: Data } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT direct_lot_hold_set($1,$2,$3,$4) AS data",
      [req.body.id, req.body.lot_number, req.body.reason, req.body.password])));
  app.post("/lot-holds/:id/release", { preHandler: personalSession, schema: { tags, params: Params,
      body: Type.Object({ id: Id, reason: Reason, password: Password }, strict), response: { 200: Data } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT direct_lot_hold_release($1,$2,$3,$4) AS data",
      [req.body.id, req.params.id, req.body.reason, req.body.password])));
  app.post("/holds/:id/release", { preHandler: personalSession, schema: { tags, params: Params,
    description: "Vasthouden opheffen met reden en wachtwoord. request_id maakt herhaling veilig.",
    body: Type.Object({ request_id: Id, reason: Reason, password: Password }, strict), response: { 200: Status } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT batch_hold_release($1,$2,$3,$4) AS data",
      [req.body.request_id, req.params.id, req.body.reason, req.body.password])));

  app.post("/:id/approve", { preHandler: personalSession, schema: { tags, params: Params,
    description: "Goedkeuren namens Engineering of Quality op exact de vingerafdruk. Na de laatste vereiste goedkeuring volgt hercontrole en activering (nieuwe revisie) of verval.",
    body: Type.Object({ role: Role, fingerprint: Fingerprint, password: Password }, strict), response: { 200: Status } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT control_recipe_change_approve_confirmed($1,$2,$3,$4) AS data",
      [req.params.id, req.body.role, req.body.fingerprint, req.body.password])));

  app.post("/:id/reject", { preHandler: personalSession, schema: { tags, params: Params,
    body: Type.Object({ role: Role, fingerprint: Fingerprint, reason: Reason, password: Password }, strict), response: { 200: Status } } },
    async req => confirmed(await fn<{ status: string }>(req, "SELECT control_recipe_change_reject_confirmed($1,$2,$3,$4,$5) AS data",
      [req.params.id, req.body.role, req.body.fingerprint, req.body.reason, req.body.password])));

  app.post("/:id/withdraw", { preHandler: personalSession, schema: { tags, params: Params,
    body: Type.Object({ reason: Reason }, strict), response: { 200: Status } } },
    async req => fn(req, "SELECT control_recipe_change_withdraw($1,$2) AS data", [req.params.id, req.body.reason]));
};

export default routes;
