import unittest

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


if __name__=="__main__":
    unittest.main()
