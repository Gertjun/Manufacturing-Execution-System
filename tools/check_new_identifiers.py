#!/usr/bin/env python3
"""D137: nieuwe technische namen in gewijzigde code zijn Engels.

Vergelijkt HEAD met een basiscommit en kijkt alleen naar toegevoegde regels.
Een naam telt als nieuw als hij nergens in de basisversie van hetzelfde bestand
voorkomt; bestaande Nederlandse namen blijven dus toegestaan tot WP7.
Herkent declaraties (TypeScript/JavaScript, Python), CSS-klassen en SQL-objecten
in nieuwe migraties. De woordenlijst komt uit tools/source_naming_inventory.py.
Een bewuste uitzondering (bijvoorbeeld een bestaand Nederlands API-veld) krijgt
op dezelfde regel het commentaar `naam-ok`.

Gebruik: python3 tools/check_new_identifiers.py --base <commit> [--head <commit>]
"""
import argparse
import ast
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SUFFIXES = {".ts", ".mjs", ".js", ".py", ".css", ".sql"}
SKIP = ("node_modules/", "dist/", "demo/", "tools/pakket/testdata.sql", "db/schema.sql")
DECLARATION = re.compile(r"\b(?:const|let|var|function|class|interface|type|enum|def)\s+([A-Za-z_$][\w$]*)")
CSS_CLASS = re.compile(r"\.([a-z][a-z0-9-]*[a-z0-9])")
SQL_OBJECT = re.compile(r"\b(?:CREATE\s+(?:OR\s+REPLACE\s+)?(?:FUNCTION|TABLE|VIEW|TYPE|INDEX|TRIGGER)|ADD\s+COLUMN)\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:fabriek\.)?([a-z_][a-z0-9_]*)", re.I)
PART = re.compile(r"[A-Z]+(?=[A-Z][a-z]|\d|$)|[A-Z]?[a-z]+|\d+")


def vocabulary():
    """Leest SOURCE_TERMS en EXCLUDE uit de inventaris zonder die module (en pygments) te laden."""
    tree = ast.parse((ROOT / "tools/source_naming_inventory.py").read_text())
    found = {}
    for node in tree.body:
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name) \
                and node.targets[0].id in ("SOURCE_TERMS", "EXCLUDE"):
            words = set()
            for sub in ast.walk(node.value):
                if isinstance(sub, ast.Constant) and isinstance(sub.value, str):
                    words.update(sub.value.split())
            found[node.targets[0].id] = words
    return found["SOURCE_TERMS"] - found["EXCLUDE"]


def dutch_terms(name, terms):
    pieces = [p.lower() for chunk in re.split(r"[_\-]", name.strip("$")) for p in PART.findall(chunk)]
    hits = set()
    for i in range(len(pieces)):
        for j in range(i + 1, min(len(pieces), i + 4) + 1):
            if "_".join(pieces[i:j]) in terms or "".join(pieces[i:j]) in terms:
                hits.add("".join(pieces[i:j]))
    return sorted(hits)


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout


def names_in_line(path, line):
    if path.endswith(".css"):
        selector = line.split("{", 1)[0]
        return CSS_CLASS.findall(selector) if "{" in line or selector.rstrip().endswith(",") else []
    if path.endswith(".sql"):
        return SQL_OBJECT.findall(line)
    return DECLARATION.findall(line)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--head", default=None, help="standaard: de werkmap, inclusief niet-gecommitte wijzigingen")
    a = ap.parse_args()
    terms = vocabulary()
    span = [a.base] + ([a.head] if a.head else [])
    changed = [l.split("\t") for l in git("diff", "--name-status", "--no-renames", *span).splitlines()]
    problems = []
    for status, path in changed:
        if status == "D" or pathlib.PurePath(path).suffix not in SUFFIXES or any(s in path for s in SKIP):
            continue
        # Historische migraties nooit aanpassen; alleen nieuwe migraties toetsen.
        if path.startswith("db/migraties/") and status != "A":
            continue
        base_text = "" if status == "A" else git("show", f"{a.base}:{path}")
        # Een nieuwe migratie mag bestaande databaseobjecten (met hun bestaande naam) vervangen.
        if path.endswith(".sql"):
            base_text += git("show", f"{a.base}:db/schema.sql")
        diff = git("diff", "-U0", *span, "--", path)
        for raw in diff.splitlines():
            if not raw.startswith("+") or raw.startswith("+++") or "naam-ok" in raw:
                continue
            for name in names_in_line(path, raw[1:]):
                if re.search(r"(?<![\w$-])" + re.escape(name) + r"(?![\w$-])", base_text):
                    continue
                hits = dutch_terms(name, terms)
                if hits:
                    problems.append(f"{path}: '{name}' bevat Nederlands ({', '.join(hits)})")
    if problems:
        print("Nieuwe technische namen moeten Engels zijn (D137). Pas aan of zet 'naam-ok' op de regel met een reden:")
        print("\n".join(sorted(set(problems))))
        return 1
    print(f"Nieuwe technische namen: geen Nederlandse namen gevonden ({a.base[:7]}..{a.head or 'werkmap'}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
