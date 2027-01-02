"""Run only on an isolated copy of the historical test database (writer commits)."""
import os
from pathlib import Path

# Only the private, socket-only cluster created by historical.sh.
socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if not __debug__ or socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a.") or not (socket_dir / "data/postmaster.pid").exists():
    raise RuntimeError("Run via tests/h3a/historical.sh on a private fixture cluster")

import sys
import time
from concurrent.futures import ThreadPoolExecutor
import psycopg

def connect():
    return psycopg.connect(dbname=sys.argv[1],options="-c search_path=fabriek -c statement_timeout=15000")

with connect() as fixture, connect() as reader, connect() as writer:
    actor = fixture.execute("SELECT id FROM gebruiker WHERE gebruikersnaam='f104.sup'").fetchone()[0]
    reader.execute("SET ROLE mes_app")
    proof = reader.execute("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)").fetchone()[0]
    reader.commit()
    def bind():
        reader.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actor))
    def query():
        return reader.execute("""WITH gate AS MATERIALIZED (SELECT pg_advisory_xact_lock(81123))
            SELECT lot_genealogy_read('L-2026-8101') FROM gate""").fetchone()[0]
    def blocked(waiter,holder):
        for _ in range(500):
            if fixture.execute("SELECT %s=ANY(pg_blocking_pids(%s))",
                               (holder.info.backend_pid,waiter.info.backend_pid)).fetchone()[0]:
                return
            time.sleep(.01)
        raise AssertionError("Expected lock wait")
    with ThreadPoolExecutor() as pool:
        bind()
        future = pool.submit(writer.execute,"SELECT id FROM gebruiker WHERE id=%s FOR UPDATE",(actor,))
        blocked(writer,reader)
        reader.commit()
        future.result()
        writer.rollback()
        print("PASS actor lock")
        for change in ("inspection","grant"):
            bind()
            writer.execute("SELECT pg_advisory_xact_lock(81123)")
            future = pool.submit(query)
            blocked(reader,writer)
            writer.execute("SET LOCAL session_replication_role=replica")
            if change == "inspection":
                assert writer.execute("""INSERT INTO keuring(stapregistratie_id)
                    SELECT r.id FROM stapregistratie r JOIN lot_control_recipe f ON f.lot_id=r.lot_id
                    WHERE NOT EXISTS (SELECT FROM keuring WHERE stapregistratie_id=r.id) LIMIT 1""").rowcount == 1
            else:
                assert writer.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actor,)).rowcount
            writer.commit()
            previous = future.result()
            assert previous
            reader.commit()
            bind()
            latest = query()
            if change == "inspection":
                def count(data):
                    return sum(r["inspection"]["status"]=="recorded" for r in data["sections"]["registrations"]["data"])
                assert count(latest) == count(previous) + 1
            else:
                assert latest is None
                assert reader.execute("SELECT lot_control_recipe_read('L-2026-8101')").fetchone()[0] is None
            reader.commit()
            print("PASS snapshot and next request",change)
