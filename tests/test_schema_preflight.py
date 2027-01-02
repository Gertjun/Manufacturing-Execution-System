#!/usr/bin/env python3
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from schema_preflight import check, dataset_version


class Preflight(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "db/migraties").mkdir(parents=True)
        (self.root / "db/migraties/0192_test.sql").write_text("SELECT 1;\n")
        (self.root / "db/schema.sql").write_bytes(b"schema")
        self.dump = self.root / "tools/pakket/testdata.sql"
        self.dump.parent.mkdir(parents=True)
        self.write_dump(192)

    def write_dump(self, version):
        self.dump.write_text(f"-- Fictieve MES-testdata (#151)\n-- Schemaversie: {version}\n")

    @patch("schema_preflight.generate", return_value=b"schema")
    def test_current(self, _):
        self.assertEqual(check(self.root), 192)

    @patch("schema_preflight.generate", return_value=b"schema")
    def test_stale(self, _):
        self.write_dump(188)
        with self.assertRaisesRegex(ValueError, "0188 != 0192"):
            check(self.root)

    @patch("schema_preflight.generate", return_value=b"schema")
    def test_future(self, _):
        self.write_dump(193)
        with self.assertRaisesRegex(ValueError, "0193 != 0192"):
            check(self.root)

    @patch("schema_preflight.generate", return_value=b"schema")
    def test_schema_drift(self, _):
        (self.root / "db/schema.sql").write_bytes(b"other")
        with self.assertRaisesRegex(ValueError, "schema.sql wijkt af"):
            check(self.root)

    def test_missing_header(self):
        self.dump.write_text("-- Fictieve MES-testdata\nSELECT 1;\n")
        with self.assertRaises(ValueError):
            dataset_version(self.dump)


if __name__ == "__main__":
    unittest.main()
