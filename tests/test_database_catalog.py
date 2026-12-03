import unittest

from tools.database_catalog import comparable_rows
from tools.fixture_evidence import reconcile
from tools.database_integrity import check_result, graph_profile, empty_table_candidates


class CatalogComparisonTest(unittest.TestCase):
    def test_internal_trigger_oids_do_not_change_equivalence(self):
        left = [{"name": "RI_ConstraintTrigger_a_123", "constraint_name": "fk1",
                 "definition": 'CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_123" AFTER DELETE'}]
        right = [{"name": "RI_ConstraintTrigger_a_987", "constraint_name": "fk1",
                  "definition": 'CREATE CONSTRAINT TRIGGER "RI_ConstraintTrigger_a_987" AFTER DELETE'}]
        self.assertEqual(comparable_rows("triggers", left), comparable_rows("triggers", right))
        right[0]["constraint_name"] = "fk2"
        self.assertNotEqual(comparable_rows("triggers", left), comparable_rows("triggers", right))

    def test_other_identifiers_stay_exact(self):
        self.assertNotEqual(comparable_rows("routines", [{"name": "f1"}]),
                            comparable_rows("routines", [{"name": "f2"}]))

    def test_toast_identity_normalization_preserves_owner_and_type(self):
        left = {"dependent": "pg_toast.pg_toast_123", "dependent_type": "toast table",
                "kind": "i", "referenced": "fabriek.first", "referenced_type": "table"}
        right = {**left, "dependent": "pg_toast.pg_toast_456"}
        self.assertEqual(comparable_rows("dependencies", [left]),
                         comparable_rows("dependencies", [right]))
        self.assertNotEqual(comparable_rows("dependencies", [left]),
                            comparable_rows("dependencies", [{**right, "referenced": "fabriek.second"}]))
        self.assertNotEqual(comparable_rows("dependencies", [left]),
                            comparable_rows("dependencies", [{**right, "kind": "n"}]))
        self.assertNotEqual(comparable_rows("dependencies", [left]),
                            comparable_rows("dependencies", [right, right]))

    def test_dependency_multiplicity_is_preserved(self):
        row = {"dependent": "trigger RI_ConstraintTrigger_c_123", "referenced": "table x"}
        self.assertNotEqual(comparable_rows("dependencies", [row]),
                            comparable_rows("dependencies", [row, row]))



class RecordIntegrityTest(unittest.TestCase):
    def test_empty_is_not_exercised_and_nonempty_diff_fails(self):
        self.assertEqual(check_result(0,0),"not_exercised")
        self.assertEqual(check_result(1,0),"checked")
        self.assertEqual(check_result(0,1),"violation")

    def test_chain_depth_and_cycle(self):
        self.assertEqual(graph_profile([(1,None),(2,1),(3,2)])["max_depth"],2)
        result=graph_profile([(1,2),(2,1),(3,2),(4,None),(5,5)])
        self.assertEqual((result["cycles"],result["violations"]),(2,4))
        self.assertEqual(result["status"],"violation")

    def test_empty_and_unlinked_graph(self):
        self.assertEqual(graph_profile([])["status"],"not_exercised")
        self.assertEqual(graph_profile([(1,None)])["status"],"not_exercised")

    def test_graph_rejects_missing_parent_and_duplicate_identity(self):
        with self.assertRaises(ValueError):
            graph_profile([(1,2)])
        with self.assertRaises(ValueError):
            graph_profile([(1,None),(1,None)])

    def test_long_chain_is_iterative(self):
        self.assertEqual(graph_profile([(i,i-1 if i else None) for i in range(5000)])["max_depth"],4999)

    def test_empty_table_candidates_do_not_claim_test_proof(self):
        data={"identifier_hits":{"a":[{"path":"tests/test_regels.py"},{"path":"tools/testdata/genereer.ts"}]}}
        result=empty_table_candidates({"a":0,"b":0,"c":1},data)
        self.assertEqual([x["table"] for x in result],["a","b"])
        self.assertEqual([x["classification"] for x in result],["unverified_candidates","no_direct_test_token"])
        self.assertTrue(all(x["proof"]=="not_established" for x in result))


class FixtureEvidenceTest(unittest.TestCase):
    def register(self):
        return {"fixture_sha256":"abc","schema_version":207,"evidence":{"sql":{}},
                "entries":[{"table":"a","evidence":"sql","assertion":"assertion",
                            "scope":"one case","limitation":"not all cases","log_matches":1}]}

    def test_exact_snapshot_is_scoped_not_exemption(self):
        result=reconcile(self.register(),"abc",207,{"a":0,"b":1})
        self.assertEqual(result["applicable_entries"],1)
        self.assertFalse(result["regression_exemption"])

    def test_changed_dump_or_schema_or_empty_set_invalidates_applicability(self):
        for hash_, version, counts in [("changed",207,{"a":0}),("abc",208,{"a":0}),
                                        ("abc",207,{"a":0,"b":0}),("abc",207,{"a":1})]:
            with self.subTest(hash_=hash_,version=version,counts=counts):
                result=reconcile(self.register(),hash_,version,counts)
                self.assertEqual(result["status"],"stale_or_incomplete")
                self.assertEqual(result["applicable_entries"],0)

    def test_duplicate_entries_are_rejected(self):
        register=self.register()
        register["entries"]*=2
        with self.assertRaises(ValueError):
            reconcile(register,"abc",207,{"a":0})

    def test_missing_assertion_evidence_is_rejected(self):
        register=self.register()
        register["entries"][0]["log_matches"]=0
        with self.assertRaises(ValueError):
            reconcile(register,"abc",207,{"a":0})


if __name__ == "__main__":
    unittest.main()
