"""Source-level guard for the first SQL regression extraction (no database required)."""
import ast
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent

class DatabaseGroupContract(unittest.TestCase):
    def test_group_is_shared_and_full_is_default(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        module = ast.parse((ROOT / "db_security_group.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        group = next(n for n in module.body if isinstance(n, ast.FunctionDef) and n.name == "run_db_security")
        self.assertEqual(main.args.defaults[0].value, "full")
        self.assertEqual([x.arg for x in group.args.args], ["con", "one", "val", "faalt", "check", "ROOT"])
        calls = [n for n in ast.walk(main) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "run_db_security"]
        self.assertEqual(len(calls), 1)
        self.assertEqual(len([n for n in ast.walk(group) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in ("check", "faalt")]), 28)

    def test_authorization_group_is_shared(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        module = ast.parse((ROOT / "db_authorization_group.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        group = next(n for n in module.body if isinstance(n, ast.FunctionDef) and n.name == "run_db_authorization")
        self.assertEqual([x.arg for x in group.args.args], ["con", "one", "val", "faalt", "check", "ROOT", "rechten_sql"])
        names = [n.func.id for n in ast.walk(main) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name)]
        self.assertEqual(names.count("run_db_authorization"), 1)
        self.assertLess(names.index("run_db_security"), names.index("run_db_authorization"))
        self.assertEqual(len([n for n in ast.walk(group) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in ("check", "faalt")]), 231)

if __name__ == "__main__":
    unittest.main()
