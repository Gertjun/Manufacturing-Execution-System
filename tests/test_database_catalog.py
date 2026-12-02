import unittest

from tools.database_catalog import comparable_rows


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


if __name__ == "__main__":
    unittest.main()
