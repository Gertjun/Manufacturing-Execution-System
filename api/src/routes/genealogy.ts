import { Type as T } from "@fastify/type-provider-typebox";
import type { TSchema } from "typebox";

const object = <P extends Record<string, TSchema>>(properties: P) =>
  T.Object(properties, { additionalProperties: false });
const choices = (...names: string[]) => T.Union(names.map(name => T.Literal(name)));
const id = T.String({ format: "uuid" });
const time = T.String({ format: "date-time", pattern: "(Z|[+]00:00)$" });
const count = T.Integer({ minimum: 1 });
const text = T.String();
const nullableId = T.Union([id, T.Null()]);
// B1-F05: an actor ID whose account row no longer resolves stays recorded, but without a label.
const actor = T.Union([
  object({ id, identifier: text, label_kind: T.Literal("current_identifier") }),
  object({ id: nullableId, identifier: T.Null(), label_kind: T.Literal("unknown") }),
]);
const section = <S extends TSchema>(data: S) => T.Union([
  object({ status: T.Literal("recorded"), data }),
  object({ status: choices("unavailable", "inconsistent", "not_applicable"), data: T.Null() }),
]);
const field = <S extends TSchema>(value: S) => T.Union([
  object({ status: T.Literal("recorded"), value }),
  object({ status: choices("unknown", "not_applicable"), value: T.Null() }),
]);
const release = object({
  release_id: id, recipe_version_id: id, review_round_id: id, recipe_id: id,
  recipe_code: text, recipe_version_name: text, revision: count,
});
const subject = { subject_kind: choices("batch", "lot"), subject_id: id };
const inspection = object({
  inspection_id: id, registration_id: id, status: choices("open", "vrijgegeven", "herbewerken", "afgekeurd"),
  created_at: time, decided_by: actor, decided_at: field(time), reason: field(text), rework_id: nullableId,
});
const registration = object({
  ...subject, registration_id: id, product_id: nullableId, step_id: id, attempt_no: count,
  application: field(object({ application_id: id, binding_id: id, occurrence_id: id })),
  status: choices("open", "afgerond", "afgebroken"), started_at: time, completed_at: field(time),
  inspection: section(inspection),
});
const rework = object({
  ...subject, rework_id: id, target_step_id: id, status: choices("open", "gestart", "ingetrokken"),
  reason: text, created_by: actor, created_at: time, withdrawn_by: actor, withdrawn_at: field(time),
  withdrawal_reason: field(text), origin_inspection: T.Union([
    object({ status: T.Literal("recorded"), value: object({ inspection_id: id }) }),
    object({ status: T.Literal("unknown"), value: T.Null() }),
  ]),
  followup_registration: field(object({ registration_id: id, attempt_no: count })),
});
const formation = object({
  lot_id: id, work_request_id: id, work_request_code: text, production_order_id: id, production_order_code: text,
  nominal_batch_count: count, actual_batch_count: count, deviation_reason: field(text),
  approval_required: T.Boolean(), approved_by: actor,
  approval_at: object({ status: T.Literal("unknown"), value: T.Null() }),
  formed_by: actor, formed_at: time, lot_route: T.Array(text),
});
const contract = object({
  snapshot_lot_id: id, original_release: release, selected_release: release,
  formation_binding_id: id, formation_registration_id: id, formation_application_id: id,
  formation_attempt_no: T.Literal(1), measurement_cutoff: time, recorded_at: time,
  // D150/v0.6: a successor release is impossible; the transition section can only be not_applicable.
  transition: object({ status: T.Literal("not_applicable"), data: T.Null() }),
});

export const Genealogy = object({
  schema_version: T.Literal(1), lot: object({ id, number: text }), read_at: time,
  sections: object({
    // D188: a lot may hold batches of several production orders; null for a batch without a job order.
    current_members: section(T.Array(object({ batch_id: id, batch_number: text, production_order_code: T.Union([text, T.Null()]) }))),
    formation: section(formation), original_norm_release: section(release), contract: section(contract),
    legacy_membership_reconciliation: section(object({ result: choices("complete", "proven_exclusions") })),
    frozen_members: section(T.Array(object({
      batch_id: id, batch_number: text, job_order_id: id, job_order_code: text, control_recipe_id: id,
      control_recipe_code: text, revision_id: id, revision: count, recipe_version_id: id, recipe_release_id: id,
    }), { minItems: 1, maxItems: 50 })),
    registrations: section(T.Array(registration)), rework_orders: section(T.Array(rework)),
    batch_decisions: section(T.Array(object({
      decision_id: id, batch_id: id, decision: choices("in_beoordeling", "vrijgegeven", "afgekeurd", "herbewerken"),
      reason: text, decided_by: actor, decided_at: time,
    }))),
  }),
});
