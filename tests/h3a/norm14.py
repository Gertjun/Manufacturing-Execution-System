"""H3-T03 d: exact 1/4. The pinned historical fixture with lot norm 4 (approval required): the real 0185 writer forms
the lot from one batch after the second is rejected (locks.py forward). The genealogy shows exactly norm 4, one
member, the deviation reason, approver and former, approval moment unknown (never invented), the formation moment
of the row, and the legacy reader agrees. Private socket-only cluster (historical.sh); fictive rows only."""
import os, sys
from pathlib import Path
socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a."):
    raise RuntimeError("Run via tests/h3a/historical.sh on a private fixture cluster")
import psycopg
with psycopg.connect(dbname=sys.argv[1], options="-c search_path=fabriek") as db:
    actor, number = db.execute("SELECT g.id,u.gebruikersnaam FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id JOIN gebruiker u ON u.id=g.id WHERE o.naam='F104 sup'").fetchone()
    row = db.execute("""SELECT f.nominal_batch_count,f.actual_batch_count,f.deviation_reason,f.approval_required,a.gebruikersnaam,
        b.gebruikersnaam,f.formed_at FROM lot_control_recipe f LEFT JOIN gebruiker a ON a.id=f.approved_by
        LEFT JOIN gebruiker b ON b.id=f.formed_by JOIN lot l ON l.id=f.lot_id WHERE l.lotnummer='L-2026-8101'""").fetchone()
    assert row[:4] == (4, 1, "Fictief H3", True) and row[4] and row[5], row
    db.execute("SET ROLE mes_app")
    proof = db.execute("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)").fetchone()[0]
    db.execute("SELECT execution_bind_transaction(%s,%s)", (proof, actor))
    data = db.execute("SELECT lot_genealogy_read('L-2026-8101')").fetchone()[0]
    legacy = db.execute("SELECT lot_control_recipe_read('L-2026-8101')").fetchone()[0]
    formation = data["sections"]["formation"]
    assert formation["status"] == "recorded", {k: v["status"] for k, v in data["sections"].items()}
    f = formation["data"]
    assert (f["nominal_batch_count"], f["actual_batch_count"]) == (4, 1), f
    assert f["deviation_reason"] == {"status": "recorded", "value": "Fictief H3"}, f
    assert f["approval_required"] is True and f["approved_by"]["identifier"] == row[4] and f["formed_by"]["identifier"] == row[5], f
    assert f["approval_at"] == {"status": "unknown", "value": None}, f
    from datetime import datetime
    assert datetime.fromisoformat(f["formed_at"]) == row[6], (f["formed_at"], row[6])
    assert len(data["sections"]["frozen_members"]["data"]) == 1 and len(data["sections"]["current_members"]["data"]) == 1
    assert data["sections"]["legacy_membership_reconciliation"]["data"]["result"] == "proven_exclusions"
    assert data["sections"]["contract"] == {"status": "unavailable", "data": None}
    assert legacy is not None and (legacy["nominal_batch_count"], legacy["actual_batch_count"], legacy["deviation_reason"]) == (4, 1, "Fictief H3"), legacy
    print("PASS H3-T03 d exact 1/4 via the real 0185 writer: norm 4, one member, reason, approver, former, approval moment unknown,"
          " exact formation moment, proven exclusion, legacy reader agrees")
