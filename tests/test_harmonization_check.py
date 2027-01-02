import unittest
from tools.harmonization_check import compare_assertions, reconcile, local_links

class HarmonizationCheckTest(unittest.TestCase):
    def test_move_retains_assertions_including_multiplicity(self):
        before='check("a",x)\nfaalt("b",q,sqlstate="55000")\ncheck("a",x)'
        after=['def group():\n    check("a", x)\n    faalt("b",q,sqlstate="55000")','check("a", x)']
        self.assertTrue(compare_assertions([before],after)["identical_multiset"])
        self.assertEqual(compare_assertions([before],after[:1])["removed"],1)
        self.assertFalse(compare_assertions([before],[before.replace("55000","23514")])["identical_multiset"])

    def test_inventory_missing_and_unknown_group(self):
        reg={"documents":[{"path":"README.md"}],"workflows":[],"tests":[{"path":"tests/a.py","group":"DB","fixture":"isolated","disposition":"retain"}]}
        result=reconcile(reg,{"README.md","tests/a.py","tests/b.py"},{"DB":{}})
        self.assertEqual(result["tests"]["missing"],["tests/b.py"])
        with self.assertRaises(ValueError):
            reconcile(reg,{"README.md","tests/a.py"},{})
        reg["documents"].append({"path":"README.md"})
        with self.assertRaises(ValueError):
            reconcile(reg,{"README.md","tests/a.py"},{"DB":{}})

    def test_relative_file_links_only(self):
        text="[yes](../README.md#title)\n[missing](gone.md)\n[external](https://example.com)\n~~~md\n[example](ignore.md)\n~~~"
        self.assertEqual(local_links("docs/a.md",text,{"README.md"}),[{"path":"docs/a.md","line":2,"target":"gone.md"}])

if __name__=="__main__":
    unittest.main()
