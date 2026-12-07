#!/usr/bin/env python3
"""Fail fast before expensive MES database tests; no database required."""
import re
from pathlib import Path
from generate_schema import ROOT, NAME, generate


def dataset_version(path):
    # The dump is large: only the first two header lines are required.
    with path.open("rb") as stream:
        first = stream.readline(4096)
        second = stream.readline(4096)
    if not first.startswith(b"-- Fictieve MES-testdata"):
        raise ValueError("Onbekende testdataset-header")
    match = re.fullmatch(rb"-- Schemaversie: ([1-9][0-9]*)\r?\n", second)
    if not match:
        raise ValueError("Ontbrekende of ongeldige schemaversie van testdataset")
    return int(match[1])


def check(root):
    migrations = root / "db/migraties"
    expected = generate(migrations, root / "db/baseline/schema-0186.sql")
    if (root / "db/schema.sql").read_bytes() != expected:
        raise ValueError("schema.sql wijkt af; voer python3 tools/generate_schema.py uit")
    latest = max(int(NAME.fullmatch(p.name)[1]) for p in migrations.glob("*.sql"))
    actual = dataset_version(root / "tools/pakket/testdata.sql")
    if actual != latest:
        raise ValueError(f"Testdataset schema {actual:04d} != {latest:04d}; regenereer met tools/testdata/maak.sh")
    return latest


if __name__ == "__main__":
    try:
        version = check(ROOT)
    except (OSError, ValueError) as error:
        raise SystemExit(f"Schemavoorcontrole: {error}")
    print(f"Schemavoorcontrole geslaagd: {version:04d}")
