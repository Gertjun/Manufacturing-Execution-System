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

    def test_production_fixture_and_batch_lot_boundary(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        fixture = ast.parse((ROOT / "db_production_fixture.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        factory = next(n for n in fixture.body if isinstance(n, ast.FunctionDef) and n.name == "production_fixture")
        self.assertEqual([x.arg for x in factory.args.args], ["con", "val"])
        assignments = [n for n in main.body if isinstance(n, ast.Assign) and isinstance(n.value, ast.Call) and isinstance(n.value.func, ast.Name) and n.value.func.id == "production_fixture"]
        self.assertEqual(len(assignments), 1)
        returns = [n for n in factory.body if isinstance(n, ast.Return)]
        self.assertEqual(len(returns), 1)
        self.assertEqual([n.id for n in assignments[0].targets[0].elts], [n.id for n in returns[0].value.args])
        gates = [i for i,n in enumerate(main.body) if isinstance(n, ast.If) and isinstance(n.test, ast.Compare) and isinstance(n.test.left, ast.Name) and n.test.left.id == "group" and any(isinstance(v, ast.Constant) and v.value == "db-batch-lot" for v in n.test.comparators)]
        self.assertEqual(len(gates), 1)
        self.assertIn("Fase 2: materiaalstamdatafundament", ast.unparse(main.body[gates[0]+1]))
        self.assertGreater(gates[0], main.body.index(assignments[0]))

    def test_master_recipe_boundary(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        gates = [i for i,n in enumerate(main.body) if isinstance(n, ast.If) and isinstance(n.test, ast.Compare) and isinstance(n.test.left, ast.Name) and n.test.left.id == "group" and any(isinstance(v, ast.Constant) and v.value == "db-master-recipe" for v in n.test.comparators)]
        self.assertEqual(len(gates), 1)
        self.assertIn("#114.2 middelenhiërarchie", ast.unparse(main.body[gates[0]+1]))
        self.assertTrue(any("Fase 2: materiaalstamdatafundament" in ast.unparse(n) for n in main.body[:gates[0]] if isinstance(n, ast.Expr)))
        self.assertTrue(any(isinstance(n, ast.Return) for n in main.body[gates[0]].body))

    def test_resources_boundary(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        gates = [i for i,n in enumerate(main.body) if isinstance(n, ast.If) and isinstance(n.test, ast.Compare) and isinstance(n.test.left, ast.Name) and n.test.left.id == "group" and any(isinstance(v, ast.Constant) and v.value == "db-resources" for v in n.test.comparators)]
        self.assertEqual(len(gates), 1)
        self.assertIn("#117.2 productieorders en work schedules", ast.unparse(main.body[gates[0]+1]))
        self.assertTrue(any("#114.2 middelenhiërarchie" in ast.unparse(n) for n in main.body[:gates[0]] if isinstance(n, ast.Expr)))
        self.assertTrue(any(isinstance(n, ast.Return) for n in main.body[gates[0]].body))

    def test_planning_release_boundary(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        gates = [i for i,n in enumerate(main.body) if isinstance(n, ast.If) and isinstance(n.test, ast.Compare) and isinstance(n.test.left, ast.Name) and n.test.left.id == "group" and any(isinstance(v, ast.Constant) and v.value == "db-planning-release" for v in n.test.comparators)]
        self.assertEqual(len(gates), 1)
        self.assertIn("#120.2 (0172)", ast.unparse(main.body[gates[0]+1]))
        self.assertTrue(any("R-F5-01 (0171)" in ast.unparse(n) for n in main.body[:gates[0]] if isinstance(n, ast.Expr)))
        self.assertTrue(any(isinstance(n, ast.Return) for n in main.body[gates[0]].body))
        self.assertIn("db-planning-release", ast.unparse(main.body[0]))
        self.assertIn("db-planning-release", ast.unparse(suite.body[-1]))

    def test_control_execution_boundary(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        gates = [i for i,n in enumerate(main.body) if isinstance(n, ast.If) and isinstance(n.test, ast.Compare) and isinstance(n.test.left, ast.Name) and n.test.left.id == "group" and any(isinstance(v, ast.Constant) and v.value == "db-control-execution" for v in n.test.comparators)]
        self.assertEqual(len(gates), 1)
        self.assertEqual(ast.unparse(main.body[gates[0]+1]), "run_db_stabilization(con, one, val, faalt, check)")
        self.assertTrue(any("#147 (0186)" in ast.unparse(n) for n in main.body[:gates[0]] if isinstance(n, ast.Expr)))
        self.assertTrue(any(isinstance(n, ast.Return) for n in main.body[gates[0]].body))
        self.assertIn("db-control-execution", ast.unparse(main.body[0]))
        self.assertIn("db-control-execution", ast.unparse(suite.body[-1]))

    def test_stabilization_group_is_full_tail(self):
        suite = ast.parse((ROOT / "test_regels.py").read_text())
        module = ast.parse((ROOT / "db_stabilization_group.py").read_text())
        main = next(n for n in suite.body if isinstance(n, ast.FunctionDef) and n.name == "main")
        group = next(n for n in module.body if isinstance(n, ast.FunctionDef) and n.name == "run_db_stabilization")
        self.assertEqual([x.arg for x in group.args.args], ["con", "one", "val", "faalt", "check"])
        self.assertIn("WP3 (0187)", ast.unparse(group.body[0]))
        self.assertIn("WP5.2b (0196)", ast.unparse(group))
        self.assertEqual(ast.unparse(main.body[-2]), "run_db_stabilization(con, one, val, faalt, check)")
        self.assertEqual(ast.unparse(main.body[-1]), "return report_results()")
        self.assertEqual(main.args.defaults[0].value, "full")

if __name__ == "__main__":
    unittest.main()
