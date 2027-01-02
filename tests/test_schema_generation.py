#!/usr/bin/env python3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.generate_schema import generate

class SchemaGeneration(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        (self.directory / "0001_basis.sql").write_bytes(b"-- base\nBEGIN;\nSELECT 1;\nCOMMIT;\n")
        self.body = b"DO $$\nBEGIN\n PERFORM '$1';\nEND $$;\nSELECT $function$hello$function$;\n"
        (self.directory / "0002_next.sql").write_bytes(self.body)

    def test_literal_sql(self):
        result = generate(self.directory)
        self.assertIn(self.body, result)
        self.assertEqual(result.count(b"\nBEGIN;\n"), 1)
        self.assertTrue(result.endswith(b"\nCOMMIT;\n"))
        self.assertIn(b"(1, 'basis'), (2, 'next')", result)
        self.assertEqual(result, generate(self.directory))

    def test_historical_baseline(self):
        baseline = self.directory / "baseline.txt"
        old = b"BEGIN;\nSELECT 'historical install';\nINSERT INTO schema_versie (nummer, naam) VALUES (1, 'basis');\nCOMMIT;\n"
        baseline.write_bytes(old)
        result = generate(self.directory, baseline, 1)
        self.assertIn(b"SELECT 'historical install';", result)
        self.assertIn(self.body, result)
        self.assertIn(b"(1, 'basis'), (2, 'next')", result)
        self.assertEqual(baseline.read_bytes(), old)
        self.assertNotIn(b"SELECT 1;", result)

    def test_gap(self):
        (self.directory / "0004_gap.sql").write_bytes(b"SELECT 4;\n")
        with self.assertRaises(ValueError):
            generate(self.directory)

    def test_duplicate(self):
        (self.directory / "0002_duplicate.sql").write_bytes(b"SELECT 2;\n")
        with self.assertRaises(ValueError):
            generate(self.directory)

    def test_invalid_filename(self):
        (self.directory / "bad.sql").write_bytes(b"SELECT 1;\n")
        with self.assertRaises(ValueError):
            generate(self.directory)

    def test_missing_newline(self):
        (self.directory / "0002_next.sql").write_bytes(b"SELECT 2;")
        with self.assertRaises(ValueError):
            generate(self.directory)

if __name__ == "__main__":
    unittest.main()
