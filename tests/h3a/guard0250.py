"""H3-T03 b2 (v0.6): the unchanged migration 0250 refuses every reachable transition-evidence variant
with SQLSTATE 55000 and keeps rows and schema; a database without such evidence upgrades through 0264.
Private socket-only cluster created by tests/h3a/guard0250.sh; fictive owner fixtures only."""
import os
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
    return db.execute("""SELECT (SELECT count(*) FROM work_request_lot_transition_evidence),
        (SELECT count(*) FROM work_request_lot_activation), (SELECT count(*) FROM lot_contract_snapshot),
        (SELECT count(*) FROM information_schema.columns WHERE table_schema='fabriek' AND column_name='transition_evidence_id'),
        (SELECT max(nummer) FROM schema_versie)""").fetchone()


variants = {
    "transition evidence row": [("work_request_lot_transition_evidence", {})],
    "activation with a successor release": [("work_request_lot_activation", {})],
    "snapshot with a successor release": [("lot_contract_snapshot", {})],
}
for label, rows in variants.items():
    name = "guard_" + str(abs(hash(label)) % 10**8)
    with psycopg.connect(dbname="postgres", autocommit=True) as admin:
        admin.execute(f"CREATE DATABASE {name}")
    with psycopg.connect(dbname=name, autocommit=True) as db:
        db.execute(schema0249)
        db.execute("SET search_path=fabriek,public")
        with db.transaction():
            db.execute("SET LOCAL session_replication_role=replica")
            for table, overrides in rows:
                fill(db, table, overrides)
        before = snapshot_state(db)
        assert before[4] == 249 and before[3] == 2, before
        try:
            with db.transaction():
                db.execute(guard)
            raise AssertionError(label + ": 0250 did not stop")
        except psycopg.Error as error:
            assert error.sqlstate == "55000", (label, error.sqlstate, str(error))
        after = snapshot_state(db)
        assert after == before, (label, before, after)
        print("PASS H3-T03 b2 0250 refuses", label, "with 55000; rows and schema unchanged", after)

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
