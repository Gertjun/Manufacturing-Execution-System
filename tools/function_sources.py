#!/usr/bin/env python3
"""Readable source per database function (D145).

db/schema.sql is generated from the migrations (D135). Since D145 every
function change is written as a complete CREATE [OR REPLACE] FUNCTION, so the
last definition in db/schema.sql is the definition the database really uses.
This tool writes that definition per function name to db/functions/<name>.sql,
followed by later ALTER/COMMENT/GRANT/REVOKE statements for the same function.
The files are derived: never edit them by hand.

  python3 tools/function_sources.py            write db/functions/
  python3 tools/function_sources.py --check    fail if db/functions/ is stale
                                               or a new migration patches
                                               function text (D145)
  python3 tools/function_sources.py --verify-db <conninfo>
      compare every function body in a database built from db/schema.sql
      with the derived files (proof that the files are complete).
"""
import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "db/schema.sql"
OUT = ROOT / "db/functions"
MIGRATIONS = ROOT / "db/migraties"
FIRST_CLEAN_MIGRATION = 242  # 0241 consolidates all text-patched functions
HEADER = "-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.\n-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.\n\n"
CREATE = re.compile(r"\bCREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:fabriek\.)?([a-z_][a-z0-9_]*)\s*\(", re.I)
DROP = re.compile(r"^DROP\s+FUNCTION\s+(?:IF\s+EXISTS\s+)?(?:fabriek\.)?([a-z_][a-z0-9_]*)\s*\(", re.I)
DOLLAR = re.compile(r"\$([A-Za-z_][A-Za-z0-9_]*)?\$")
FOLLOW = re.compile(r"^(?:ALTER\s+FUNCTION|COMMENT\s+ON\s+FUNCTION|GRANT\s+[^;]*?\s+ON\s+FUNCTION|REVOKE\s+[^;]*?\s+ON\s+FUNCTION)\s+[^;]*?(?:fabriek\.)?([a-z_][a-z0-9_]*)\s*\(", re.I | re.S)


def strip_noise(sql):
    """Blank out comments, quoted strings and dollar-quoted bodies, keeping offsets."""
    out, i, n = list(sql), 0, len(sql)
    while i < n:
        c = sql[i]
        if sql.startswith("--", i):
            j = sql.find("\n", i)
            j = n if j < 0 else j
            out[i:j] = " " * (j - i); i = j
        elif sql.startswith("/*", i):
            j = sql.find("*/", i + 2) + 2
            out[i:j] = [ch if ch == "\n" else " " for ch in sql[i:j]]; i = j
        elif c == "'":
            j = i + 1
            while j < n:
                if sql[j] == "'" and j + 1 < n and sql[j + 1] == "'":
                    j += 2; continue
                if sql[j] == "'":
                    break
                j += 1
            out[i + 1:j] = [ch if ch == "\n" else " " for ch in sql[i + 1:j]]; i = j + 1
        elif c == "$" and DOLLAR.match(sql, i) and (i == 0 or not (sql[i - 1].isalnum() or sql[i - 1] == "_")):
            tag = DOLLAR.match(sql, i).group(0)
            j = sql.find(tag, i + len(tag))
            if j < 0:
                raise ValueError(f"Unclosed dollar quote at offset {i}")
            out[i + len(tag):j] = [ch if ch == "\n" else " " for ch in sql[i + len(tag):j]]; i = j + len(tag)
        else:
            i += 1
    return "".join(out)


def statements(sql):
    """Top-level statements as (start, end) offsets; only parses outside quotes."""
    clean = strip_noise(sql)
    start = 0
    for m in re.finditer(";", clean):
        yield start, m.end()
        start = m.end()


def body(statement):
    """The dollar-quoted body of a CREATE FUNCTION statement."""
    clean = strip_noise(statement)
    m = re.search(r"\bAS\s+(\$[A-Za-z_0-9]*\$)", clean, re.I)
    if not m:
        return None
    tag = m.group(1)
    s = m.end()
    return statement[s:statement.index(tag, s)]

TYPE_ALIASES = {"timestamptz": "timestamp with time zone", "timestamp": "timestamp without time zone", "int": "integer", "int4": "integer",
                "int8": "bigint", "int2": "smallint", "bool": "boolean", "varchar": "character varying", "decimal": "numeric",
                "float8": "double precision", "float4": "real", "timetz": "time with time zone"}
TYPE_START = {"timestamp", "timestamptz", "double", "character", "bit", "time", "interval", "boolean", "integer", "bigint", "smallint",
              "text", "uuid", "numeric", "date", "jsonb", "json", "real", "bytea", "inet", "anyelement", "setof"}
MODES = {"in", "inout", "variadic"}


def signature(args):
    """Identity argument types of a CREATE FUNCTION header, e.g. 'uuid,timestamp with time zone'."""
    parts, depth, cur = [], 0, ""
    for ch in args:
        if ch == "(": depth += 1
        elif ch == ")": depth -= 1
        if ch == "," and depth == 0:
            parts.append(cur); cur = ""
        else:
            cur += ch
    if cur.strip():
        parts.append(cur)
    types = []
    for part in parts:
        part = re.split(r"\s+DEFAULT\s+|\s*=\s*", part.strip(), maxsplit=1, flags=re.I)[0]
        tokens = part.lower().split()
        if tokens and tokens[0] == "out":
            continue
        if tokens and tokens[0] in MODES:
            tokens = tokens[1:]
        if len(tokens) >= 2 and tokens[0] not in TYPE_START:
            tokens = tokens[1:]
        t = re.sub(r"\(.*\)", "", " ".join(tokens)).replace("fabriek.", "").strip()
        array = t.endswith("[]")
        t = t[:-2].strip() if array else t
        t = TYPE_ALIASES.get(t, t) + ("[]" if array else "")
        types.append(t)
    return ",".join(types)


def collect(sql):
    """name -> {"defs": {argkey: text}, "follow": [text]} from the last definitions."""
    functions, dropped = {}, set()
    for s, e in statements(sql):
        text = sql[s:e].strip()
        clean = strip_noise(text).strip()
        m = CREATE.match(clean) or CREATE.search(clean[:200]) if clean.upper().startswith("CREATE") else None
        if m and m.start() == 0:
            name = m.group(1).lower()
            depth, j = 0, m.end() - 1
            while True:
                if clean[j] == "(": depth += 1
                elif clean[j] == ")":
                    depth -= 1
                    if depth == 0: break
                j += 1
            key = signature(clean[m.end():j])
            entry = functions.setdefault(name, {"defs": {}, "follow": []})
            entry["defs"].pop(key, None)  # keep statement order: the latest definition goes last
            entry["defs"][key] = text  # rights and comments survive CREATE OR REPLACE, so follow-ups stay
            continue
        d = DROP.match(clean)
        if d:
            # A DROP FUNCTION removes that signature and the follow-ups that only name it.
            name = d.group(1).lower()
            depth, j = 0, d.end() - 1
            while True:
                if clean[j] == "(": depth += 1
                elif clean[j] == ")":
                    depth -= 1
                    if depth == 0: break
                j += 1
            key = signature(clean[d.end():j])
            entry = functions.get(name)
            if entry:
                entry["defs"].pop(key, None)
                pattern = re.compile(r"(?:fabriek\.)?" + name + r"\s*\(([^()]*(?:\([^()]*\)[^()]*)*)\)", re.I)
                entry["follow"] = [x for x in entry["follow"]
                                   if any(signature(m.group(1)) != key for m in pattern.finditer(strip_noise(x)))]
                if not entry["defs"]:
                    functions.pop(name)
                    dropped.add(name)
            continue
        f = FOLLOW.match(clean)
        if f and f.group(1).lower() in functions and text not in functions[f.group(1).lower()]["follow"]:
            functions[f.group(1).lower()]["follow"].append(text)
    # Follow-ups of a remaining function that also name a dropped function describe an earlier state.
    for entry in functions.values():
        entry["follow"] = [x for x in entry["follow"] if not any(
            re.search(r"(?:fabriek\.)?\b" + n + r"\s*\(", strip_noise(x), re.I) for n in dropped)]
    return functions


def render(functions):
    files = {}
    for name, entry in sorted(functions.items()):
        parts = [HEADER]
        for text in entry["defs"].values():
            parts.append(text.rstrip() + "\n\n")
        for f in entry["follow"]:
            parts.append(f.rstrip() + "\n")
        files[name + ".sql"] = "".join(parts).rstrip() + "\n"
    return files


def patched_migrations():
    bad = []
    for path in sorted(MIGRATIONS.glob("*.sql")):
        number = int(path.name[:4])
        if number >= FIRST_CLEAN_MIGRATION and re.search(r"pg_get_functiondef", path.read_text(), re.I):
            bad.append(path.name)
    return bad


def verify_db(conninfo, functions):
    import psycopg
    bodies = {name: {body(t) for t in entry["defs"].values()} for name, entry in functions.items()}
    with psycopg.connect(conninfo) as conn:
        rows = conn.execute("""SELECT p.proname, p.oid::regprocedure::text, p.prosrc FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'fabriek' AND p.prokind IN ('f','p')
            AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e') ORDER BY 2""").fetchall()
    stale = [sig for name, sig, src in rows if src not in bodies.get(name, set())]
    return rows, stale


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--verify-db")
    ap.add_argument("--list-stale", action="store_true", help="with --verify-db: print the stale signatures")
    a = ap.parse_args()
    functions = collect(SCHEMA.read_text())
    if a.verify_db:
        rows, stale = verify_db(a.verify_db, functions)
        if a.list_stale:
            print("\n".join(stale))
            return 0
        if stale:
            print(f"{len(stale)} of {len(rows)} functions differ from their last written definition:")
            print("\n".join(stale))
            return 1
        print(f"All {len(rows)} functions match their derived source in db/functions/.")
        return 0
    files = render(functions)
    if a.check:
        problems = []
        bad = patched_migrations()
        if bad:
            problems.append("D145: new migrations may not patch function text (pg_get_functiondef): " + ", ".join(bad))
        current = {p.name: p.read_text() for p in OUT.glob("*.sql")} if OUT.exists() else {}
        if current != files:
            changed = sorted(set(current) ^ set(files) | {k for k in files if current.get(k) != files[k]})
            problems.append("db/functions/ is stale; run python3 tools/function_sources.py (" + ", ".join(changed[:10]) + (" …" if len(changed) > 10 else "") + ")")
        if problems:
            print("\n".join(problems))
            return 1
        print(f"db/functions/ is current ({len(files)} files).")
        return 0
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.sql"):
        if old.name not in files:
            old.unlink()
    for name, text in files.items():
        (OUT / name).write_text(text)
    print(f"Wrote {len(files)} files to db/functions/.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
