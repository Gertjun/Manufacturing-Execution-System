"""H3-T03 e: the exact 0021 upgrade. A fictive database on schema 0020 (migrations 0001-0020 as files) holds
old rework starts (herbewerking_start, no order: the pre-0021 shape) for a batch and for a lot. The official
entry point tools/migreer.mjs upgrades it to the current schema, including the real 0021 backfill. The lot
genealogy must then show the backfilled orders exactly: started, no creator (unknown, never invented), the
start registration as follow-up, no origin inspection, no lot formation evidence (no parent: unavailable).
Private socket-only cluster created by tests/h3a/upgrade0021.sh; fictive rows only."""
import json
import os
import subprocess
import sys
from pathlib import Path

socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a.") or not (socket_dir / "data/postmaster.pid").exists():
    raise RuntimeError("Run via tests/h3a/upgrade0021.sh on a private fixture cluster")

import psycopg

ROOT = Path(__file__).resolve().parents[2]
migrations = sorted((ROOT / "db/migraties").glob("*.sql"))
assert migrations[20].name.startswith("0021_")
DB = "upgrade0021"
subprocess.run(["createdb", DB], check=True)
for path in migrations[:20]:
    subprocess.run(["psql", "-Xq", "-d", DB, "-v", "ON_ERROR_STOP=1", "-1", "-f", str(path)], check=True)

with psycopg.connect(dbname=DB, options="-c search_path=fabriek") as db:
    for path in migrations[:20]:
        number, name = path.stem.split("_", 1)
        db.execute("INSERT INTO schema_versie(nummer,naam) VALUES (%s,%s) ON CONFLICT DO NOTHING", (int(number), name))
    # The pre-0021 shape, written as the owner on schema 0020 (the 0.x application is not part of the repository).
    db.execute("SET session_replication_role=replica")
    operator = db.execute("INSERT INTO operator(naam) VALUES ('Fictief oud') RETURNING id").fetchone()[0]
    pc = db.execute("INSERT INTO pc(naam) VALUES ('PC-OUD') RETURNING id").fetchone()[0]
    batch_step = db.execute("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('PS3','Fictieve stap',3,'batch') RETURNING id").fetchone()[0]
    lot_step = db.execute("""INSERT INTO processtap(code,naam,volgorde,niveau,is_lot_stap)
        VALUES ('PS16','Fictieve lotstap',16,'lot',true) RETURNING id""").fetchone()[0]
    lot = db.execute("INSERT INTO lot(lotnummer,status) VALUES ('L-2026-0101','gereed') RETURNING id").fetchone()[0]
    batches = [db.execute("INSERT INTO batch(batchnummer,status,lot_id) VALUES (%s,'in_lot',%s) RETURNING id", (n, lot)).fetchone()[0]
               for n in ("B-2026-0101", "B-2026-0102")]

    def registration(step, batch, lot_id, attempt, rework, start):
        return db.execute("""INSERT INTO stapregistratie(processtap_id,batch_id,lot_id,poging,herbewerking_start,reden,pc_id,operator_id,
                gestart_op,afgerond_op,status)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s::timestamptz,%s::timestamptz+interval '1 hour','afgerond') RETURNING id""",
                          (step, batch, lot_id, attempt, rework, "Fictieve herbewerking" if rework else None, pc, operator, start, start)).fetchone()[0]
    registration(batch_step, batches[0], None, 1, False, "2026-03-01 08:00+01")
    batch_rework = registration(batch_step, batches[0], None, 2, True, "2026-03-01 10:00+01")
    registration(batch_step, batches[1], None, 1, False, "2026-03-01 08:30+01")
    registration(lot_step, None, lot, 1, False, "2026-03-02 08:00+01")
    lot_rework = registration(lot_step, None, lot, 2, True, "2026-03-02 10:00+01")

settings = socket_dir / f"{DB}.json"
settings.write_text(json.dumps({"db": {"host": str(socket_dir), "port": 5432, "database": DB, "user": "mes_app", "password": ""},
                                "beheerDb": {"user": "postgres", "password": ""}}))
result = subprocess.run(["node", str(ROOT / "tools/migreer.mjs"), "--instellingen", str(settings)], capture_output=True, text=True, cwd=ROOT)
assert result.returncode == 0, (result.stdout[-1500:], result.stderr[-1500:])
latest = int(migrations[-1].name[:4])
print(f"PASS H3-T03 e official migreer.mjs upgrades schema 0020 with old rework starts to {latest:04d}")

# Demo identities and screen grants exactly as the screen tests load them (fictive accounts).
block = (ROOT / "db/seed_accounts_demo.sql").read_text()
start = block.index("-- BEGIN MES DEMO IDENTITIES (ook gebruikt door Windows-starter)")
end = block.index("-- END MES DEMO IDENTITIES") + len("-- END MES DEMO IDENTITIES")
with psycopg.connect(dbname=DB, options="-c search_path=fabriek,public") as db:
    db.execute("SELECT set_config('fabriek.gebruiker','seed',true)")
    db.execute(block[start:end])
    db.execute((ROOT / "tests/fixtures/scherm_grants.sql").read_text())
    db.commit()
    with db.transaction():
        orders = db.execute("""SELECT h.stapregistratie_id,h.status,h.aangemaakt_door,h.aangemaakt_op=r.gestart_op,h.reden
            FROM herbewerking h JOIN stapregistratie r ON r.id=h.stapregistratie_id ORDER BY r.gestart_op""").fetchall()
        assert [(o[0], o[1], o[2], o[3], o[4]) for o in orders] == [
            (batch_rework, "gestart", None, True, "Fictieve herbewerking"), (lot_rework, "gestart", None, True, "Fictieve herbewerking")], orders
        print("PASS H3-T03 e the real 0021 backfill created one started order per old rework start, without a creator")
        user = db.execute("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.quality.approver'").fetchone()[0]
        db.execute("SET LOCAL ROLE mes_app")
        proof = db.execute("SELECT session_proof FROM execution_session_login('mes.quality.approver','demo',NULL)").fetchone()[0]
        db.execute("SELECT execution_bind_transaction(%s,%s)", (proof, user))
        data = db.execute("SELECT lot_genealogy_read('L-2026-0101')").fetchone()[0]
        legacy = db.execute("SELECT lot_control_recipe_read('L-2026-0101')").fetchone()[0]
        db.execute("RESET ROLE")
        vector = {k: v["status"] for k, v in data["sections"].items()}
        assert vector == {"current_members": "recorded", "formation": "unavailable", "frozen_members": "unavailable",
                          "original_norm_release": "unavailable", "contract": "unavailable", "legacy_membership_reconciliation": "not_applicable",
                          "registrations": "recorded", "rework_orders": "recorded", "batch_decisions": "recorded"}, vector
        assert legacy is None
        by_followup = {o["followup_registration"]["value"]["registration_id"]: o for o in data["sections"]["rework_orders"]["data"]}
        assert set(by_followup) == {str(batch_rework), str(lot_rework)}, by_followup
        for registration_id, subject_kind in ((batch_rework, "batch"), (lot_rework, "lot")):
            order = by_followup[str(registration_id)]
            assert order["status"] == "gestart" and order["subject_kind"] == subject_kind, order
            assert order["created_by"] == {"id": None, "identifier": None, "label_kind": "unknown"}, order
            assert order["followup_registration"]["value"]["attempt_no"] == 2, order
            assert order["origin_inspection"] == {"status": "unknown", "value": None}, order
        print("PASS H3-T03 e genealogy after the 0021 upgrade: exact vector, both backfilled orders started, creator unknown,"
              " follow-up attempt 2, no origin inspection, no formation evidence (legacy reader 404)")
        raise psycopg.Rollback()
