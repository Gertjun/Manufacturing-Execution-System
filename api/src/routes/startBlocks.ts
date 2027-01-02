import { Type } from "@fastify/type-provider-typebox";
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { invoerTransactie } from "../auth.js";
import { personalSession, requiresPermission } from "../modules/authorization/access.js";
import { lees } from "../db.js";
import { BatchNummer, StapCode } from "./schemas.js";

/**
 * Startblokkades (#157, D146): melden kan iedereen met uitvoeringsrecht; bij een blokkade door de receptinstellingen
 * kan de ploegleider doorgaan op papier vastleggen. De database beslist wat een blokkade door instellingen is;
 * nainvoeren blijft de gewone receptcontrole doorlopen (geen achterdeur).
 */
const routes: FastifyPluginAsyncTypebox = async (app) => {
  app.post(
    "/",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        description: "Een startblokkade melden. Antwoordt of het een blokkade door de receptinstellingen is en of jij doorgaan op papier mag vastleggen.",
        body: Type.Object({
          batch: BatchNummer,
          step: StapCode,
          reason: Type.Union([Type.Literal("application_ambiguous"), Type.Literal("other")]),
          detail: Type.Optional(Type.Union([Type.Null(), Type.String({ minLength: 1, maxLength: 500 })])),
          pc: Type.Optional(Type.Union([Type.Null(), Type.String({ format: "uuid" })])),
        }),
        response: {
          201: Type.Object({
            id: Type.String({ format: "uuid" }),
            configuration_block: Type.Boolean(),
            paper_fallback_allowed: Type.Boolean(),
          }),
        },
      },
    },
    async (req, reply) => {
      const b = req.body;
      const result = await invoerTransactie(app.db, req, async (tx) => {
        const { rows } = await tx.query("SELECT start_block_report_create($1, $2, $3, $4, $5) AS r",
          [b.batch, b.step, b.reason, b.detail ?? null, b.pc ?? null]);
        return rows[0].r;
      });
      return reply.status(201).send(result as never);
    },
  );

  app.post(
    "/:id/paper-fallback",
    {
      preHandler: personalSession,
      schema: {
        tags: ["registraties"],
        description: "Doorgaan op papier vastleggen (alleen ploegleider, alleen bij een blokkade door de receptinstellingen die nog bestaat).",
        params: Type.Object({ id: Type.String({ format: "uuid" }) }),
        body: Type.Object({ reason: Type.String({ minLength: 1, maxLength: 500 }) }),
        response: { 201: Type.Object({ id: Type.String({ format: "uuid" }) }) },
      },
    },
    async (req, reply) => {
      const id = await invoerTransactie(app.db, req, async (tx) => {
        const { rows } = await tx.query("SELECT paper_fallback_create($1, $2) AS id", [req.params.id, req.body.reason]);
        return rows[0].id as string;
      });
      return reply.status(201).send({ id });
    },
  );

  app.get(
    "/overview",
    {
      preHandler: requiresPermission("system.read"),
      schema: {
        tags: ["beheer"],
        description: "Startblokkades per reden, product en stap in de laatste dagen, met het aantal uitwijken naar papier.",
        querystring: Type.Object({ days: Type.Optional(Type.Integer({ minimum: 1, maximum: 366, default: 30 })) }),
        response: {
          200: Type.Array(Type.Object({
            reason_code: Type.String(),
            configuration_block: Type.Boolean(),
            product_code: Type.String(),
            step_code: Type.String(),
            step_name: Type.String(),
            reports: Type.Integer(),
            paper_fallbacks: Type.Integer(),
            last_reported_at: Type.String({ format: "date-time" }),
          })),
        },
      },
    },
    async (req) => (await lees(app.db,
      "SELECT reason_code, configuration_block, product_code, step_code, step_name, reports::int, paper_fallbacks::int, last_reported_at FROM start_block_overview($1)",
      [req.query.days ?? 30])) as never,
  );
};

export default routes;
