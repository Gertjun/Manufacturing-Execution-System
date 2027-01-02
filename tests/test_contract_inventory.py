import unittest
import hashlib
import tempfile
from pathlib import Path
from tools.naming_inventory import inventory, review_dynamic, column_review, supporting_inventory

from tools.contract_inventory import compare_specs, normalize_path, operations, source_routes, validate_registry, reviewed_resource_dispatch


class ContractInventoryTest(unittest.TestCase):
    def spec(self, properties):
        return {"paths":{"/registraties/":{"post":{"requestBody":{"content":{"application/json":{"schema":{"properties":properties}}}}}}}}

    def test_request_schema_diff(self):
        diff=compare_specs(self.spec({"id":{}}),self.spec({"id":{},"revision":{}}))
        self.assertFalse(diff["identical"])
        self.assertEqual(diff["changed"][0]["request_properties_added"],["revision"])

    def test_method_and_path_added_removed(self):
        diff=compare_specs({"paths":{"/old":{"get":{}}}},{"paths":{"/new":{"post":{}}}})
        self.assertEqual(diff["added"],["POST /new"])
        self.assertEqual(diff["removed"],["GET /old"])

    def test_duplicate_normalized_operations_fail(self):
        with self.assertRaises(ValueError):
            operations({"paths":{"/x":{"get":{}},"/x/":{"get":{}}}})

    def test_route_candidates_keep_prefix_and_scope(self):
        src={"api/src/app.ts":'import routes from "./routes/test.js";\napp.register(routes, { prefix: "/test" });',
             "api/src/routes/test.ts":'app.get(\n"/:id",{},()=>query("SELECT f()"));\napp.post("/",{},()=>query("SELECT g()"));'}
        rows,_=source_routes(src,{"f","g"})
        self.assertEqual([(r["operation"],r["routine_name_candidates"]) for r in rows],
                         [("GET /test/{id}",["f"]),("POST /test",["g"])])
        self.assertEqual(normalize_path("/test/:id/"),"/test/{id}")

    def test_missing_durable_anchor_or_route_needs_review(self):
        reg={"contracts":[{"id":"a","scope":"fixture","anchors":[{"path":"p","literal":"keep"}],"operations":["POST /x"]}]}
        result=validate_registry(reg,{"p":"keep"},{"paths":{"/x":{"post":{}}}})
        self.assertEqual(result[0]["status"],"anchor_matched")
        self.assertEqual(validate_registry(reg,{"p":"change"},{"paths":{}})[0]["status"],"review_required")



    def test_static_dispatch_does_not_invent_routes(self):
        text = '''  for (const [path, fn] of [["classes","class"],["assets","asset"]] as const) {
    app.post("/"+path, {}, async () => query("SELECT resource_"+fn+"_create($1,$2) AS id"));
  }
'''
        rows=reviewed_resource_dispatch(text,{"resource_class_create","resource_asset_create"})
        self.assertEqual([r["operation"] for r in rows],["POST /resources/classes","POST /resources/assets"])
        self.assertEqual(rows[1]["routine_name_candidates"],["resource_asset_create"])
        self.assertEqual(rows[1]["binding"],"reviewed_static_dispatch")
        self.assertEqual(reviewed_resource_dispatch(text.replace('["assets","asset"]','["assets","unknown"]'),{"resource_class_create"}),[])
        self.assertEqual(reviewed_resource_dispatch(text.replace('resource_"+fn','resource_"+client'),{"resource_class_create"}),[])



    def test_dynamic_review_stales_on_changed_file_or_new_location(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            text="SELECT to_regclass('fabriek.x')"
            (root/"x.sql").write_text(text)
            reg={"categories":{"acl":"review"},"files":[{"path":"x.sql","sha256":hashlib.sha256(text.encode()).hexdigest(),"lines":[1],"kind":"acl"}]}
            result=review_dynamic(reg,[{"path":"x.sql","line":1}],root,{"x.sql":text})
            self.assertEqual(result["counts"],{"acl_catalog_probe":1})
            self.assertEqual(result["review_required"],0)
            self.assertEqual(review_dynamic(reg,[{"path":"x.sql","line":2}],root,{"x.sql":text})["review_required"],1)
            (root/"x.sql").write_text(text+" ")
            self.assertEqual(review_dynamic(reg,[{"path":"x.sql","line":1}],root,{"x.sql":text+" "})["review_required"],1)

    def test_inventory_does_not_authorize_proposals_or_unreviewed_names(self):
        cat={"relations":[{"name":"old","kind":"r"},{"name":"existing","kind":"r"}],
             "routines":[{"name":"f","identity":"fabriek.f()"}],
             "columns":[{"relation":"old","name":"id","type":"uuid"}]}
        dep={"routines":[{"identity":"fabriek.f()","classification":"unresolved"}]}
        mapping={"schema_version":207,"approval":"not_approved","relations":[{"name":"old","proposed":"new","disposition":"proposal_only"}],"routines":[],"protected_contracts":[]}
        result=inventory(cat,dep,{"identifier_hits":{}},mapping,207)
        self.assertEqual(result["counts"],{"table":2,"routine":1,"column":1})
        self.assertEqual(result["status_counts"],{"inventory_only":3,"proposal_only":1})
        self.assertFalse(any(r["rename_authorized"] for r in result["rows"]))
        mapping["relations"][0]["proposed"]="existing"
        with self.assertRaises(ValueError):
            inventory(cat,dep,{"identifier_hits":{}},mapping,207)



    def test_column_context_collision_and_ledger_retention(self):
        c={"columns":[{"relation":"x","name":"naam"},{"relation":"x","name":"name"},
                      {"relation":"schema_versie","name":"naam"},{"relation":"y","name":"soort"}]}
        m={"column_vocabulary":[{"name":"naam","proposed":"name"}],"column_unresolved":["soort"]}
        result=column_review(c,m)
        self.assertEqual(result[("x","naam")]["status"],"collision_review_required")
        self.assertEqual(result[("schema_versie","naam")]["status"],"retain_compatibility_interface")
        self.assertEqual(result[("y","soort")]["status"],"semantic_review_required")

    def test_support_objects_keep_constraint_index_and_trigger_order(self):
        c={"relations":[{"name":"old"}],"constraints":[{"name":"old_pkey","relation":"old","kind":"p","definition":"PRIMARY KEY(id)","index_reference":"fabriek.old_pkey"},
                         {"name":"old_fkey","relation":"old","kind":"f","definition":"FK","index_reference":"fabriek.other_pkey"}],
           "indexes":[{"name":"old_pkey","relation":"old","definition":"CREATE INDEX"}],
           "triggers":[{"name":"z","relation":"old","internal":False,"definition":"TRIGGER","enabled":"O"},
                       {"name":"a","relation":"old","internal":False,"definition":"TRIGGER","enabled":"O"},
                       {"name":"RI_123","relation":"old","internal":True,"definition":"TRIGGER","enabled":"O"}]}
        rows=supporting_inventory(c,{"relations":[{"name":"old"}],"routines":[]})
        lookup={(r["kind"],r["identity"]):r for r in rows}
        self.assertTrue(lookup[("constraint","old.old_pkey")]["index_is_backing"])
        self.assertFalse(lookup[("constraint","old.old_fkey")]["index_is_backing"])
        self.assertEqual(lookup[("trigger","old.a")]["table_name_order"],1)
        self.assertEqual(lookup[("trigger","old.z")]["table_name_order"],2)
        self.assertEqual(len([r for r in rows if r["kind"]=="trigger"]),2)
        self.assertFalse(any(r["rename_authorized"] for r in rows))


if __name__=="__main__":
    unittest.main()
