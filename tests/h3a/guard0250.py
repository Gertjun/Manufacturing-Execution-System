"""H3-T03 b2 (v0.6): the unchanged migration 0250 refuses every reachable transition-evidence variant
with SQLSTATE 55000 and keeps rows and schema; a database without such evidence upgrades through 0264.
Private socket-only cluster created by tests/h3a/guard0250.sh; fictive owner fixtures only."""
import os
import json
import subprocess
import sys
from pathlib import Path

socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a.") or not (socket_dir / "data/postmaster.pid").exists():
    raise RuntimeError("Run via tests/h3a/guard0250.sh on a private fixture cluster")

import psycopg

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from generate_schema import generate  # noqa: E402

migrations = sorted((ROOT / "db/migraties").glob("*.sql"))
work = socket_dir / "m0249"
work.mkdir(exist_ok=True)
for path in migrations[:249]:
    (work / path.name).write_bytes(path.read_bytes())
schema0249 = generate(work, ROOT / "db/baseline/schema-0186.sql").decode()
later = [path.read_text() for path in migrations[249:]]
guard = migrations[249].read_text()
assert migrations[249].name.startswith("0250_") and "ERRCODE='55000'" in guard


def fill(db, table, overrides):
    """Insert one fictive row: every column gets a typed placeholder, overrides win. FKs are not checked (replica)."""
    cols = db.execute("""SELECT column_name,data_type FROM information_schema.columns
        WHERE table_schema='fabriek' AND table_name=%s AND is_generated='NEVER' ORDER BY ordinal_position""", (table,)).fetchall()
    values = {"uuid": "gen_random_uuid()", "text": "'Fictief'", "jsonb": "'{}'::jsonb", "boolean": "false",
              "integer": "1", "bigint": "1", "numeric": "1", "timestamp with time zone": "now()"}
    names, exprs = [], []
    for name, kind in cols:
        names.append(name)
        exprs.append(overrides.get(name, values.get(kind, "NULL")))
    db.execute(f"INSERT INTO {table}({','.join(names)}) VALUES ({','.join(exprs)})")


def snapshot_state(db):
    """Exact row contents of the three guarded tables, the schema version and a fingerprint of all
    columns, constraints and function sources in fabriek: proves nothing changed, not only the counts."""
    return db.execute("""SELECT
        (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t::text),'[]') FROM work_request_lot_transition_evidence t),
        (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t::text),'[]') FROM work_request_lot_activation t),
        (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t::text),'[]') FROM lot_contract_snapshot t),
        (SELECT max(nummer) FROM schema_versie),
        md5((SELECT string_agg(table_name||'.'||column_name||':'||data_type||':'||is_nullable,',' ORDER BY table_name,column_name)
             FROM information_schema.columns WHERE table_schema='fabriek')
          ||(SELECT string_agg(conrelid::regclass::text||':'||conname||':'||pg_get_constraintdef(oid),',' ORDER BY conrelid::regclass::text,conname)
             FROM pg_constraint WHERE connamespace='fabriek'::regnamespace)
          ||(SELECT string_agg(p.oid::regprocedure::text||':'||md5(p.prosrc),',' ORDER BY p.oid::regprocedure::text)
             FROM pg_proc p WHERE p.pronamespace='fabriek'::regnamespace))""").fetchone()


def official_migrate(database):
    """The official entry point (tools/migreer.mjs): pending migrations, registration and rights."""
    settings = socket_dir / f"{database}.json"
    settings.write_text(json.dumps({"db": {"host": str(socket_dir), "port": 5432, "database": database, "user": "mes_app", "password": ""},
                                    "beheerDb": {"user": "postgres", "password": ""}}))
    return subprocess.run(["node", str(ROOT / "tools/migreer.mjs"), "--instellingen", str(settings)],
                          capture_output=True, text=True, cwd=ROOT)


def full_dump(database):
    """Complete plain dump (schema, data, ACLs) except the maintenance log, whose one intended refusal row is
    asserted separately; the random \\restrict keys and the dump header are dropped."""
    out = subprocess.run(["pg_dump", "--no-sync", "--exclude-table-data=fabriek.onderhoud_log", "-d", database],
                         capture_output=True, text=True, check=True).stdout
    return "\n".join(line for line in out.splitlines()
                     if not line.startswith(("-- Dumped ", "\\restrict ", "\\unrestrict "))
                     and "onderhoud_log_id_seq'" not in line)


def refusal_logged(database):
    """The official tool records exactly one failed 0250 run in the maintenance log, nothing else."""
    with psycopg.connect(dbname=database) as db:
        return db.execute("""SELECT count(*)=1 AND bool_and(soort='migratie' AND NOT gelukt AND melding LIKE '%%Migratie 0250 gestopt%%')
            FROM fabriek.onderhoud_log""").fetchone()[0]


# Each guard subcondition separately. A variant the 0249 constraints already forbid is reported, not faked.
variants = {
    "transition evidence row": [("work_request_lot_transition_evidence", {})],
    "activation with evidence id and equal releases": [("work_request_lot_activation",
        {"original_release_id": "'00000000-0000-4000-8000-0000000000a1'", "selected_release_id": "'00000000-0000-4000-8000-0000000000a1'"})],
    "activation with a successor release and no evidence id": [("work_request_lot_activation", {"transition_evidence_id": "NULL"})],
    "snapshot with evidence id and equal releases": [("lot_contract_snapshot",
        {"original_release_id": "'00000000-0000-4000-8000-0000000000a2'", "selected_release_id": "'00000000-0000-4000-8000-0000000000a2'"})],
    "snapshot with a successor release and no evidence id": [("lot_contract_snapshot", {"transition_evidence_id": "NULL"})],
    # Reachable at 0249: evidence id and successor release occur together (CHECK), for both tables.
    "activation with evidence id and a successor release": [("work_request_lot_activation", {})],
    "snapshot with evidence id and a successor release": [("lot_contract_snapshot", {})],
}
for label, rows in variants.items():
    name = "guard_" + str(abs(hash(label)) % 10**8)
    with psycopg.connect(dbname="postgres", autocommit=True) as admin:
        admin.execute(f"CREATE DATABASE {name}")
    with psycopg.connect(dbname=name, autocommit=True) as db:
        db.execute(schema0249)
        db.execute("SET search_path=fabriek,public")
        try:
            with db.transaction():
                db.execute("SET LOCAL session_replication_role=replica")
                for table, overrides in rows:
                    fill(db, table, overrides)
        except psycopg.errors.CheckViolation as error:
            definition = db.execute("""SELECT pg_get_constraintdef(oid) FROM pg_constraint
                WHERE conname=%s AND connamespace='fabriek'::regnamespace""", (error.diag.constraint_name,)).fetchone()[0]
            # Proof instead of a fake: the 0249 schema itself forbids this variant.
            assert "transition_evidence_id IS NULL" in definition, definition
            print("PASS H3-T03 b2 variant unreachable at 0249:", label, "-", error.diag.constraint_name, definition)
            continue
        before = snapshot_state(db)
        assert before[3] == 249, before
        try:
            with db.transaction():
                db.execute(guard)
            raise AssertionError(label + ": 0250 did not stop")
        except psycopg.Error as error:
            assert error.sqlstate == "55000", (label, error.sqlstate, str(error))
        after = snapshot_state(db)
        assert after == before, (label, before, after)
        print("PASS H3-T03 b2 0250 refuses", label, "with 55000; exact rows, version and schema fingerprint unchanged")
    # G-H3a-B3 F13: the same variant through the official entry point, compared on a complete dump
    # (all schemas, rows, defaults, indexes, triggers, ACLs and function sources), not only a fingerprint.
    official = name + "_official"
    with psycopg.connect(dbname="postgres", autocommit=True) as admin:
        admin.execute(f"CREATE DATABASE {official} TEMPLATE {name}")
    dump_before = full_dump(official)
    result = official_migrate(official)
    assert result.returncode != 0 and "Migratie 0250 gestopt" in result.stdout + result.stderr, (label, result.stdout[-400:] + result.stderr[-400:])
    dump_after = full_dump(official)
    assert refusal_logged(official), label + ": refusal not logged exactly once"
    if dump_after != dump_before:
        import difflib
        print("\n".join(list(difflib.unified_diff(dump_before.splitlines(), dump_after.splitlines(), lineterm=""))[:60]))
    assert dump_after == dump_before, label + ": official refusal changed the database"
    print("PASS H3-T03 b2 official migreer.mjs refuses", label, "; complete dump unchanged apart from one logged refusal")

with psycopg.connect(dbname="postgres", autocommit=True) as admin:
    admin.execute("CREATE DATABASE guard_clean")
with psycopg.connect(dbname="guard_clean", autocommit=True) as db:
    db.execute(schema0249)
    for number, sql in enumerate(later, start=250):
        with db.transaction():
            db.execute(sql)
            db.execute("SET search_path=fabriek,public")
            db.execute("INSERT INTO schema_versie(nummer,naam) VALUES (%s,%s)", (number, migrations[number - 1].stem[5:]))
    db.execute("SET search_path=fabriek,public")
    state = db.execute("""SELECT max(nummer),
        to_regclass('fabriek.work_request_lot_transition_evidence') IS NULL,
        NOT EXISTS (SELECT FROM information_schema.columns WHERE table_schema='fabriek' AND column_name='transition_evidence_id'),
        to_regprocedure('fabriek.genealogy_candidate_scope(uuid,jsonb,uuid)') IS NOT NULL
        FROM schema_versie""").fetchone()
    assert state == (len(migrations), True, True, True), state
    print("PASS H3-T03 b2 transition-free upgrade 0249 -> %04d" % state[0])


# Official upgrade path: refused with evidence (state unchanged), complete without evidence.
for database, evidence in (("guard_official_refused", True), ("guard_official_clean", False)):
    with psycopg.connect(dbname="postgres", autocommit=True) as admin:
        admin.execute(f"CREATE DATABASE {database}")
    with psycopg.connect(dbname=database, autocommit=True) as db:
        db.execute(schema0249)
        db.execute("SET search_path=fabriek,public")
        if evidence:
            with db.transaction():
                db.execute("SET LOCAL session_replication_role=replica")
                fill(db, "work_request_lot_transition_evidence", {})
        before = snapshot_state(db)
    result = official_migrate(database)
    with psycopg.connect(dbname=database, options="-c search_path=fabriek,public") as db:
        after = snapshot_state(db) if evidence else db.execute("""SELECT NULL,NULL,NULL,max(nummer),
            to_regclass('fabriek.work_request_lot_transition_evidence') IS NULL FROM schema_versie""").fetchone()
    if evidence:
        assert result.returncode != 0 and "Migratie 0250 gestopt" in result.stdout + result.stderr, result.stdout[-400:] + result.stderr[-400:]
        assert after == before, "official refusal changed the database"
        print("PASS H3-T03 b2 official migreer.mjs stops at 0250; exact rows, version and schema fingerprint unchanged")
    else:
        assert result.returncode == 0, result.stdout[-600:] + result.stderr[-600:]
        assert after[3] == len(migrations) and after[4], after
        print("PASS H3-T03 b2 official migreer.mjs upgrade 0249 -> %04d without transition evidence" % after[3])
