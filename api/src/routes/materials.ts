import { Type, type FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { persoonlijkeTransactie } from "../auth.js";
import { personalSession } from "../modules/authorization/access.js";

const Id = Type.String({ format: "uuid" });
const Code = Type.String({ minLength: 1, maxLength: 100, pattern: "\\S" });
const Naam = Type.String({ minLength: 1, maxLength: 250, pattern: "\\S" });
const OptId = Type.Union([Id, Type.Null()]);
const Eenheid = Type.Union([Type.String({ minLength: 1, maxLength: 40, pattern: "\\S" }), Type.Null()]);
const Uitkomst = Type.Object({ id: Id });
const Klasse = Type.Object({ id: Id, code: Code, name: Naam });
const Definitie = Type.Object({ id: Id, code: Code, product_id: OptId, raw_material_id: OptId });
const Versie = Type.Object({
  id: Id, material_definition_id: Id, revision: Type.Integer({ minimum: 1 }),
  name: Naam, material_class_id: OptId, unit: Eenheid, measurement_unit_id: OptId,
  created_at: Type.String(), created_by: Id,
});

// Alle vier functies controleren opnieuw de persoonlijke actor en de actuele
// globale material.definition.manage in PostgreSQL. Geen directe tabeltoegang.
const routes: FastifyPluginAsyncTypebox = async (app) => {
  app.get("/", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], response: { 200: Type.Object({
      classes: Type.Array(Klasse), definitions: Type.Array(Definitie), versions: Type.Array(Versie),
      raw_materials: Type.Optional(Type.Array(Type.Object({ id: Id, code: Type.String(), naam: Type.String(), eenheid: Eenheid }),
        { description: "Grondstoffen die aan een materiaal gekoppeld kunnen worden (D149)" })),
    }) } },
  }, async (req) => persoonlijkeTransactie(app.db, req, async tx => {
    const data = (await tx.query("SELECT material_list() AS data")).rows[0].data;
    // D149: een materiaal wordt bij het aanmaken expliciet aan een grondstof gekoppeld; nooit automatisch op naam.
    const raw = (await tx.query("SELECT id, code, naam, eenheid FROM grondstof WHERE actief ORDER BY code")).rows;
    return { ...data, raw_materials: raw };
  }));

  app.post("/classes", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], body: Type.Object({ code: Code, name: Naam }, { additionalProperties: false }),
      response: { 201: Uitkomst } },
  }, async (req, reply) => {
    const { code, name } = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_create_class($1,$2) AS id", [code, name])).rows[0]);
    return reply.code(201).send(result as { id: string });
  });

  app.post("/definitions", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], body: Type.Object({
      code: Code, name: Naam, material_class_id: OptId, unit: Eenheid,
      product_id: OptId, raw_material_id: OptId,
    }, { additionalProperties: false }), response: { 201: Uitkomst } },
  }, async (req, reply) => {
    const b = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_create_definition($1,$2,$3,$4,$5,$6) AS id",
        [b.code,b.name,b.material_class_id,b.unit,b.product_id,b.raw_material_id])).rows[0]);
    return reply.code(201).send(result as { id: string });
  });

  app.post("/definitions/:id/versions", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], params: Type.Object({ id: Id }), body: Type.Object({
      expected_revision: Type.Integer({ minimum: 1, maximum: 2147483646 }),
      name: Naam, material_class_id: OptId, unit: Eenheid,
    }, { additionalProperties: false }), response: { 201: Uitkomst } },
  }, async (req, reply) => {
    const b = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_append_version($1,$2,$3,$4,$5) AS id",
        [req.params.id,b.expected_revision,b.name,b.material_class_id,b.unit])).rows[0]);
    return reply.code(201).send(result as { id: string });
  });
  app.post("/definitions/with-unit", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], body: Type.Object({
      code: Code, name: Naam, material_class_id: OptId, measurement_unit_id: Id,
      product_id: OptId, raw_material_id: OptId,
    }, { additionalProperties: false }), response: { 201: Uitkomst } },
  }, async (req, reply) => {
    const b = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_create_definition_with_unit($1,$2,$3,$4,$5,$6) AS id",
        [b.code,b.name,b.material_class_id,b.measurement_unit_id,b.product_id,b.raw_material_id])).rows[0]);
    return reply.code(201).send(result as { id: string });
  });

  app.post("/definitions/:id/versions/with-unit", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], params: Type.Object({ id: Id }), body: Type.Object({
      expected_revision: Type.Integer({ minimum: 1, maximum: 2147483646 }),
      name: Naam, material_class_id: OptId, measurement_unit_id: Id,
    }, { additionalProperties: false }), response: { 201: Uitkomst } },
  }, async (req, reply) => {
    const b = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_append_version_with_unit($1,$2,$3,$4,$5) AS id",
        [req.params.id,b.expected_revision,b.name,b.material_class_id,b.measurement_unit_id])).rows[0]);
    return reply.code(201).send(result as { id: string });
  });

  // #142 (D127/R2): dichtheid en molmassa per materiaalversie, met eenheid, condities en bron.
  const PropertyKind = Type.Union([Type.Literal("density"), Type.Literal("molar_mass")]);
  const Eigenschap = Type.Object({ id: Id, material_version_id: Id, material_code: Type.String(), material_revision: Type.Integer(), property_kind: PropertyKind,
    revision: Type.Integer({ minimum: 1 }), value: Type.String(), unit_id: Id, symbol: Type.String(), conditions: Type.String(), source_reference: Type.String(),
    created_by: Type.String(), created_at: Type.String() });
  app.get("/properties", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], response: { 200: Type.Array(Eigenschap) } },
  }, async req => persoonlijkeTransactie(app.db, req, async tx => (await tx.query("SELECT material_property_list() AS data")).rows[0].data));
  app.post("/versions/:id/properties", {
    preHandler: personalSession,
    schema: { tags: ["materialen"], params: Type.Object({ id: Id }), body: Type.Object({
      property_kind: PropertyKind, expected_revision: Type.Integer({ minimum: 0, maximum: 2147483646 }),
      value: Type.String({ minLength: 1, maxLength: 40, pattern: "^[0-9]{1,20}(\\.[0-9]{1,12})?$" }), unit_id: Id,
      conditions: Type.String({ minLength: 1, maxLength: 500, pattern: "\\S" }), source_reference: Type.String({ minLength: 1, maxLength: 500, pattern: "\\S" }),
    }, { additionalProperties: false }), response: { 201: Type.Object({ id: Id, revision: Type.Integer({ minimum: 1 }) }) } },
  }, async (req, reply) => {
    const b = req.body;
    const result = await persoonlijkeTransactie(app.db, req, async tx =>
      (await tx.query("SELECT material_property_append($1,$2,$3,$4,$5,$6,$7) AS data",
        [req.params.id,b.property_kind,b.expected_revision,b.value,b.unit_id,b.conditions,b.source_reference])).rows[0].data);
    return reply.code(201).send(result);
  });

};

export default routes;
