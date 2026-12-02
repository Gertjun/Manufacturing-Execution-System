import test from "node:test";
import assert from "node:assert/strict";
import { manifest, selectImpact, validateManifest } from "../tools/test-impact.mjs";
const all = Object.keys(manifest.groups).sort();
const has = (result, ...ids) => ids.every(id => result.groups.includes(id));
test("test-only DB change retains the current whole DB suite and schema prerequisite", () => {
  const x = selectImpact(["tests/test_regels.py"]);
  assert.deepEqual(x.groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
  assert.equal(x.mode, "shadow");
  assert.equal(x.fallback, false);
});
test("isolated roadmap test does not request runtime regressions", () => {
  assert.deepEqual(selectImpact(["tests/test_roadmap.sh"]).groups, ["DOC"]);
});
test("schema source affects runtime, tooling, package and diagrams", () => {
  const x = selectImpact(["db/migraties/0208_example.sql"]);
  assert.ok(has(x, "SCHEMA", "DB-REGRESSION", "API-INTEGRATION", "UI-E2E", "TOOLS", "PACKAGE", "DIAGRAM", "UI-BUILD"));
});
test("mixed changes are unioned and dependencies closed", () => {
  const x = selectImpact(["api/test/authorization.test.ts", "portaal/e2e/productie.mjs"]);
  assert.ok(has(x, "API-UNIT", "UI-E2E", "UI-BUILD", "SCHEMA"));
  assert.equal(x.fallback, false);
});
test("markdown rules do not accidentally swallow fixture JSON", () => {
  assert.ok(has(selectImpact(["docs/mes/fixtures/phase2-source-cases.json"]), "TOOLS"));
  assert.equal(selectImpact(["docs/mes/fixtures/unknown.json"]).fallback, true);
});
test("unclassified inputs and changes to policy/runtime use all groups", () => {
  for (const path of [".github/workflows/tests.yml", "tools/test-impact.mjs", "tools/test-groups.json", "api/package-lock.json", "unknown.txt"]) {
    const x = selectImpact([path]);
    assert.deepEqual(x.groups, all);
    assert.equal(x.fallback, true);
  }
});
test("empty, malformed and traversal paths fail conservatively", () => {
  for (const paths of [[], null, ["/tmp/test"], ["docs/../db/schema.sql"], ["docs//README.md"], ["docs\\foo.md"], ["bad\npath"]]) {
    assert.deepEqual(selectImpact(paths).groups, all);
    assert.equal(selectImpact(paths).fallback, true);
  }
});
test("invalid manifests cannot silently omit groups", () => {
  const m = structuredClone(manifest);
  m.groups.DOC.requires = ["missing"];
  assert.throws(() => validateManifest(m));
  const cyclic = structuredClone(manifest);
  cyclic.groups.SCHEMA.requires = ["DB-REGRESSION"];
  assert.throws(() => validateManifest(cyclic), /Cyclic/);
  const bad = structuredClone(manifest);
  bad.rules[0].groups = ["missing"];
  assert.throws(() => validateManifest(bad));
});
test("all selections are explicitly shadow-only", () => {
  assert.equal(selectImpact(["README.md"]).mode, "shadow");
  assert.equal(selectImpact(["unknown"]).mode, "shadow");
});

test("shared DB harness and extracted module request both DB validations", () => {
  for (const path of ["tests/test_regels.py", "tests/db_security_group.py"]) {
    assert.deepEqual(selectImpact([path]).groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
  }
});
test("source-level group contract is a policy test", () => {
  assert.deepEqual(selectImpact(["tests/test_db_group_contract.py"]).groups, ["CI-POLICY"]);
});

test("authorization module retains shared security prerequisite and full regression", () => {
  assert.deepEqual(selectImpact(["tests/db_authorization_group.py"]).groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
});

test("production fixture changes retain full regression and cumulative group", () => {
  assert.deepEqual(selectImpact(["tests/db_production_fixture.py"]).groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
});

test("master recipe group retains cumulative prerequisites", () => {
  assert.deepEqual(selectImpact(["tests/test_regels.py"]).groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
});

test("resources group declares explicit cumulative recipe prerequisite", () => {
  assert.deepEqual(selectImpact(["tests/test_regels.py"]).groups, ["DB-AUTHORIZATION", "DB-BATCH-LOT", "DB-CONTROL-EXECUTION", "DB-MASTER-RECIPE", "DB-PLANNING-RELEASE", "DB-REGRESSION", "DB-RESOURCES", "DB-SECURITY", "SCHEMA"]);
});

test("planning and release group preserves resource prerequisite and full regression", () => {
  assert.deepEqual(manifest.groups["DB-PLANNING-RELEASE"].requires, ["DB-RESOURCES"]);
  assert.ok(has(selectImpact(["tests/test_regels.py"]), "DB-PLANNING-RELEASE", "DB-RESOURCES", "DB-REGRESSION"));
});

test("control execution group preserves planning prerequisite and full regression", () => {
  assert.deepEqual(manifest.groups["DB-CONTROL-EXECUTION"].requires, ["DB-PLANNING-RELEASE"]);
  assert.ok(has(selectImpact(["tests/test_regels.py"]), "DB-CONTROL-EXECUTION", "DB-PLANNING-RELEASE", "DB-REGRESSION"));
});

test("stabilization tail requires the complete DB regression", () => {
  assert.deepEqual(selectImpact(["tests/db_stabilization_group.py"]).groups, ["DB-REGRESSION", "SCHEMA"]);
});
