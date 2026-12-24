// G-H3a-B4 N05: the browser gate (closed contract + semantic invariants) on a real projection written by
// tests/test_regels.py with H3A_PROJECTION_OUT. Fictive data only. Usage (from api/, where tsx is installed): node --import tsx ../tests/h3a/projection_check.mjs <file>
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { validProjection } from "../../gedeeld/genealogy.ts";
const projection = JSON.parse(readFileSync(process.argv[2], "utf8"));
assert.equal(projection.sections.contract.status, "recorded", "a modern contract projection");
assert.equal(validProjection(projection), true, "the real modern projection passes the browser gate");
const broken = structuredClone(projection);
broken.sections.contract.data.formation_registration_id = "00000000-0000-4000-8000-000000000099";
assert.equal(validProjection(broken), false, "a contract naming another formation registration fails closed");
// G-H3a-B5 R05: only the contract's formation binding changed: fails closed as well.
const otherBinding = structuredClone(projection);
otherBinding.sections.contract.data.formation_binding_id = "00000000-0000-4000-8000-000000000098";
assert.equal(validProjection(otherBinding), false, "a contract naming another formation binding fails closed");
console.log("PASS H3-T03 g real modern projection accepted by the browser gate; changed formation registration or binding refused");
