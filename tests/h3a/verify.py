"""Rollback-only negative cases on the isolated upgraded F104 fixture."""
import os
from pathlib import Path

# Only the private, socket-only cluster created by historical.sh.
socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if not __debug__ or socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a.") or not (socket_dir / "data/postmaster.pid").exists():
    raise RuntimeError("Run via tests/h3a/historical.sh on a private fixture cluster")

import json
import time
import sys
import psycopg

with psycopg.connect(dbname=sys.argv[1], options="-c search_path=fabriek") as db:
    def scalar(query, args=None):
        return db.execute(query, args).fetchone()[0]

    actor = scalar("SELECT id FROM gebruiker WHERE gebruikersnaam='f104.sup'")
    batch, number, product = db.execute("""
        SELECT j.batch_id,b.batchnummer,b.product_id FROM job_order j
        JOIN lot_control_recipe f USING(work_request_id) JOIN batch b ON b.id=j.batch_id
        WHERE j.sequence=2""").fetchone()
    assert not scalar("""SELECT bool_or(has_function_privilege('mes_app',p.oid,'EXECUTE'))
        FROM pg_proc p WHERE p.pronamespace='fabriek'::regnamespace AND p.proname LIKE 'genealogy_%'""")
    assert not scalar("SELECT has_table_privilege('mes_app','lot_contract_snapshot','SELECT')")
    assert not scalar("SELECT has_table_privilege('mes_app','lot_control_recipe','SELECT')")
    db.execute("SET LOCAL ROLE mes_app")
    proof = scalar("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)")
    scalar("SELECT execution_bind_transaction(%s,%s)", (proof, actor))
    db.execute("RESET ROLE")

    def read():
        db.execute("SET LOCAL ROLE mes_app")
        result = db.execute("""SELECT lot_genealogy_read('L-2026-8101'),
            lot_control_recipe_read('L-2026-8101')""").fetchone()
        db.execute("RESET ROLE")
        return result

    data, old = read()
    excluded = sys.argv[2] == "forward"
    sections = data["sections"]
    assert sections["legacy_membership_reconciliation"]["data"]["result"] == (
        "proven_exclusions" if excluded else "complete")
    assert old["actual_batch_count"] == len(sections["frozen_members"]["data"]) == (1 if excluded else 2)
    assert sections["formation"]["data"]["approval_at"] == {"status": "unknown", "value": None}
    assert sections["contract"] == {"status": "unavailable", "data": None}
    print("PASS H3-T03 a/c/d/f", sys.argv[2], "membership, ACL, old shape, unknown approval time")
    if excluded:
        assert number not in json.dumps([data, old]) and str(batch) not in json.dumps([data, old])
        assert scalar("""SELECT h.changed_at < d.besloten_op AND d.besloten_op < f.formed_at
            AND f.formed_at <= wh.changed_at FROM job_order j JOIN work_request w ON w.id=j.work_request_id
            JOIN job_order_status_history h ON h.job_order_id=j.id AND h.change_no=j.change_no
            JOIN lot_control_recipe f ON f.work_request_id=w.id
            JOIN work_request_status_history wh ON wh.work_request_id=w.id AND wh.change_no=w.change_no
            JOIN batch_besluit d ON d.batch_id=j.batch_id AND d.besluit='afgekeurd' WHERE j.batch_id=%s""", (batch,))
        # Only deliberately invalid copies under savepoint, never the positive fixture.
        for label, change, expected in [
            ("missing decision", "DELETE FROM batch_besluit WHERE besluit='afgekeurd' AND batch_id=%s", "unavailable"),
            ("equal time", """UPDATE batch_besluit SET besloten_op=(SELECT formed_at FROM lot_control_recipe)
                WHERE besluit='afgekeurd' AND batch_id=%s""", "unavailable"),
            ("wrong status", "UPDATE job_order SET status='in_execution' WHERE batch_id=%s", "inconsistent"),
            ("duplicate", """UPDATE lot_control_recipe SET composition=composition||composition
                WHERE EXISTS(SELECT FROM batch WHERE id=%s)""", "inconsistent"),
            ("unknown identity", """UPDATE lot_control_recipe SET composition=jsonb_set(composition,
                '{0,batchnummer}','"B-0000-0000"') WHERE EXISTS(SELECT FROM batch WHERE id=%s)""", None),
            ("excluded registration outside scope", """UPDATE stapregistratie SET product_id=NULL WHERE batch_id=%s""", None),
            # G-H3a-B2 N05: the exclusion needs one hold after completion, by the rejecting actor when simultaneous.
            ("second hold", """INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door,besloten_op)
                SELECT batch_id,'in_beoordeling','Fictieve tweede vasthouding',besloten_door,besloten_op-interval '1 minute'
                FROM batch_besluit WHERE besluit='in_beoordeling' AND batch_id=%s""", "unavailable"),
            ("simultaneous hold by another actor", """UPDATE batch_besluit d SET besloten_door=(SELECT g.id FROM gebruiker g
                WHERE g.id<>d.besloten_door ORDER BY g.id LIMIT 1) WHERE besluit='in_beoordeling' AND batch_id=%s""", "unavailable"),
            ("hold before completion", """UPDATE batch_besluit d SET besloten_op=(SELECT h.changed_at-interval '1 second'
                FROM job_order j JOIN job_order_status_history h ON h.job_order_id=j.id AND h.change_no=j.change_no
                WHERE j.batch_id=d.batch_id) WHERE besluit='in_beoordeling' AND batch_id=%s""", "unavailable"),
            # G-H3a-B2 N04: without the formation writer's status transition the regime is not proven.
            ("formation history missing", """DELETE FROM work_request_status_history WHERE (work_request_id,change_no)=
                (SELECT w.id,w.change_no FROM work_request w JOIN lot_control_recipe f ON f.work_request_id=w.id)
                AND EXISTS(SELECT FROM batch WHERE id=%s)""", "unavailable"),
            # B1-F01: modern residue contradicts a snapshotless legacy formation (not a fallback to 0185).
            ("legacy with durable activation", """INSERT INTO work_request_lot_activation(work_request_id,original_release_id,
                selected_release_id,activated_by) SELECT w.id,w.norm_recipe_release_id,w.norm_recipe_release_id,w.created_by
                FROM work_request w JOIN lot_control_recipe f ON f.work_request_id=w.id
                WHERE EXISTS(SELECT FROM batch WHERE id=%s)""", "inconsistent"),
        ]:
            db.execute("SAVEPOINT negative")
            db.execute("SET LOCAL session_replication_role=replica")
            if expected is None:
                db.execute("UPDATE authorization_grant SET product_id=%s WHERE user_id=%s", (product,actor))
            assert db.execute(change, (batch,)).rowcount
            db.execute("SET LOCAL session_replication_role=origin")
            if label.startswith("excluded"):
                assert scalar("SELECT authorization_read_lot(%s,(SELECT lot_id FROM lot_control_recipe))", (actor,))
            response, legacy = read()
            assert legacy is None, label
            if expected is None:
                assert response is None, label
            else:
                for key in ["frozen_members","formation","legacy_membership_reconciliation","registrations",
                            "rework_orders","batch_decisions"]:
                    assert response["sections"][key] == {"status":expected,"data":None}, (label,key)
            db.execute("ROLLBACK TO negative")
            print("PASS H3-T03",label)
    db.rollback()

# Status and link matrix on the current member. All synthetic rows roll back.
with psycopg.connect(dbname=sys.argv[1], options="-c search_path=fabriek") as db:
    db.execute("SET LOCAL ROLE mes_app")
    proof = scalar("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)")
    scalar("SELECT execution_bind_transaction(%s,%s)", (proof, actor))
    db.execute("RESET ROLE")
    subject, step, reg = db.execute("""SELECT b.id,r.processtap_id,r.id FROM batch b
        JOIN stapregistratie r ON r.batch_id=b.id JOIN lot_control_recipe f ON f.lot_id=b.lot_id
        WHERE NOT EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=r.id) LIMIT 1""").fetchone()
    for status in ("open","vrijgegeven","herbewerken","afgekeurd"):
        for linked in (False,True):
            db.execute("SAVEPOINT inspection")
            db.execute("SET LOCAL session_replication_role=replica")
            order_id = scalar("""INSERT INTO herbewerking(batch_id,processtap_id,reden)
                VALUES (%s,%s,'Fictief H3') RETURNING id""", (subject,step))
            db.execute("""INSERT INTO keuring(stapregistratie_id,status,herbewerking_id,besloten_op,reden)
                VALUES(%s,%s,%s,CASE WHEN %s THEN NULL ELSE now() END,'Fictief H3')""",
                (reg,status,order_id if linked else None,status=="open"))
            db.execute("SET LOCAL session_replication_role=origin")
            data, _ = read()
            valid = (status == "herbewerken") == linked
            for key in ("registrations","rework_orders"):
                assert data["sections"][key]["status"] == ("recorded" if valid else "inconsistent"), (status,linked)
            assert data["sections"]["batch_decisions"]["status"] == "recorded"
            db.execute("ROLLBACK TO inspection")
    print("PASS H3-T03 e inspection matrix 4 x 2")
    for status in ("open","gestart","ingetrokken"):
        for flag in (True,False):
            db.execute("SAVEPOINT rework")
            db.execute("SET LOCAL session_replication_role=replica")
            db.execute("UPDATE stapregistratie SET herbewerking_start=%s,reden='Fictief H3' WHERE id=%s",(flag,reg))
            db.execute("""INSERT INTO herbewerking(batch_id,processtap_id,reden,status,stapregistratie_id,ingetrokken_reden)
                VALUES (%s,%s,'Fictief H3',%s,%s,%s)""",
                (subject,step,status,reg if status=="gestart" else None,"Fictief" if status=="ingetrokken" else None))
            db.execute("SET LOCAL session_replication_role=origin")
            data, _ = read()
            valid = status != "gestart" or flag
            orders = data["sections"]["rework_orders"]
            assert orders["status"] == ("recorded" if valid else "inconsistent"), (status,flag)
            if valid:
                assert orders["data"][0]["created_by"]["label_kind"] == "unknown"
                assert orders["data"][0]["origin_inspection"]["status"] == "unknown"
            db.execute("ROLLBACK TO rework")
    print("PASS H3-T03 e independent orders and start flag")
    # G-H3a-B2 N10: a started order linked to a follow-up of another step or another subject is a contradiction.
    other_step = scalar("SELECT id FROM processtap WHERE id<>%s ORDER BY code LIMIT 1", (step,))
    foreign_reg = scalar("SELECT id FROM stapregistratie WHERE batch_id IS DISTINCT FROM %s ORDER BY id LIMIT 1", (subject,))
    for label, target_step, link in (("other step", other_step, reg), ("other subject", step, foreign_reg)):
        db.execute("SAVEPOINT link")
        db.execute("SET LOCAL session_replication_role=replica")
        db.execute("UPDATE stapregistratie SET herbewerking_start=true,reden='Fictief H3' WHERE id=%s", (link,))
        db.execute("""INSERT INTO herbewerking(batch_id,processtap_id,reden,status,stapregistratie_id)
            VALUES (%s,%s,'Fictief H3','gestart',%s)""", (subject,target_step,link))
        db.execute("SET LOCAL session_replication_role=origin")
        data, _ = read()
        assert data is None or data["sections"]["rework_orders"]["status"] == "inconsistent", label
        db.execute("ROLLBACK TO link")
    print("PASS H3-T03 e started order linked to another step or subject is never recorded")
    db.rollback()

with psycopg.connect(dbname=sys.argv[1], options="-c search_path=fabriek -c statement_timeout=30000") as db:
    db.execute("SET LOCAL ROLE mes_app")
    proof = scalar("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)")
    scalar("SELECT execution_bind_transaction(%s,%s)", (proof,actor))
    db.execute("RESET ROLE")
    for table in ("authorization_grant","personnel_qualification"):
        db.execute("SAVEPOINT boundary")
        db.execute("SET LOCAL session_replication_role=replica")
        if table == "personnel_qualification":
            db.execute("""INSERT INTO activity_qualification(permission_code,qualification_code)
               SELECT code,'test_training' FROM authorization_permission WHERE code IN
               ('execution.read','analysis.execution.read','inspection.read','engineering.execution.read')
               ON CONFLICT DO NOTHING""")
        assert db.execute(f"UPDATE {table} SET valid_from=now(),valid_until=NULL WHERE user_id=%s",(actor,)).rowcount
        db.execute("SET LOCAL session_replication_role=origin")
        assert all(read()), table
        db.execute("SET LOCAL session_replication_role=replica")
        db.execute(f"UPDATE {table} SET valid_from=now()-interval '1 second',valid_until=now() WHERE user_id=%s",(actor,))
        db.execute("SET LOCAL session_replication_role=origin")
        assert read()==(None,None), table
        db.execute("ROLLBACK TO boundary")
        print("PASS H3-T03 f transaction time boundaries",table)
    # Large current set, independent of immutable composition. Roll back after EXPLAIN.
    db.execute("SET LOCAL session_replication_role=replica")
    db.execute("""INSERT INTO batch(batchnummer,product_id,status,lot_id)
        SELECT 'B-2098-'||lpad(n::text,4,'0'),%s,'in_lot',lot_id
        FROM lot_control_recipe CROSS JOIN generate_series(1,48) n""",(product,))
    assert db.execute("""INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,product_id,
             status,afgerond_op)
        SELECT sample.processtap_id,b.id,n,sample.pc_id,sample.operator_id,b.product_id,'afgerond',clock_timestamp()
        FROM batch b CROSS JOIN generate_series(1,10) n CROSS JOIN
          (SELECT processtap_id,pc_id,operator_id FROM stapregistratie WHERE id=%s) sample
        WHERE b.batchnummer LIKE 'B-2098-%%'""",(reg,)).rowcount==480
    db.execute("SET LOCAL session_replication_role=origin")
    db.execute("SET LOCAL ROLE mes_app")
    plan = scalar("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) SELECT lot_genealogy_read('L-2026-8101')")[0]
    large = scalar("SELECT lot_genealogy_read('L-2026-8101')")
    assert len(large["sections"]["registrations"]["data"])>=480
    print("PASS H3-T03 h outer plan",plan["Plan"]["Node Type"],plan["Execution Time"],"ms",
          plan["Plan"]["Shared Hit Blocks"],"buffer hits")
    db.rollback()

# B1-F07: the number of internal (nested) statements must not grow with members, attempts or grants.
# auto_explain logs every nested statement to this client only; nothing is exposed through the API.
with psycopg.connect(dbname=sys.argv[1], options="-c search_path=fabriek -c statement_timeout=60000") as db:
    db.execute("LOAD 'auto_explain'")
    db.execute("SET LOCAL ROLE mes_app")
    proof = scalar("SELECT session_proof FROM execution_session_login('f104.sup','fictief-f104',NULL)")
    scalar("SELECT execution_bind_transaction(%s,%s)", (proof,actor))
    db.execute("RESET ROLE")
    sample = db.execute("""SELECT r.id FROM stapregistratie r JOIN batch b ON b.id=r.batch_id
        JOIN lot_control_recipe f ON f.lot_id=b.lot_id LIMIT 1""").fetchone()[0]
    counts = {}
    base = scalar("SELECT count(*) FROM batch WHERE lot_id=(SELECT lot_id FROM lot_control_recipe)")
    for size, attempts, grants in ((base,1,1),(max(base,4),3,2),(50,5,3)):
        db.execute("SAVEPOINT cost")
        db.execute("SET LOCAL session_replication_role=replica")
        existing = scalar("SELECT count(*) FROM batch WHERE lot_id=(SELECT lot_id FROM lot_control_recipe)")
        db.execute("""INSERT INTO batch(batchnummer,product_id,status,lot_id)
            SELECT 'B-2097-'||lpad(n::text,4,'0'),%s,'in_lot',lot_id
            FROM lot_control_recipe CROSS JOIN generate_series(1,%s) n""",(product,max(0,size-existing)))
        db.execute("""INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,product_id,status,afgerond_op)
            SELECT sample.processtap_id,b.id,n,sample.pc_id,sample.operator_id,b.product_id,'afgerond',clock_timestamp()
            FROM batch b CROSS JOIN generate_series(1,%s) n CROSS JOIN
              (SELECT processtap_id,pc_id,operator_id FROM stapregistratie WHERE id=%s) sample
            WHERE b.batchnummer LIKE 'B-2097-%%'""",(attempts,sample))
        for n in range(1,grants):
            # Extra fictive area-scoped grants; the existing unscoped grant stays decisive.
            db.execute("""INSERT INTO authorization_grant(user_id,role_code,area_code)
                SELECT user_id,role_code,'H3A-COST-'||%s FROM authorization_grant WHERE user_id=%s AND area_code IS NULL LIMIT 1""",(n,actor))
        db.execute("SET LOCAL session_replication_role=origin")
        db.execute("SET LOCAL auto_explain.log_min_duration=0")
        db.execute("SET LOCAL auto_explain.log_nested_statements=on")
        db.execute("SET LOCAL auto_explain.log_analyze=on")
        db.execute("SET LOCAL auto_explain.log_buffers=on")
        db.execute("SET LOCAL client_min_messages=log")
        logged = []
        db.add_notice_handler(lambda d: logged.append(d.message_primary or ""))
        db.execute("SET LOCAL ROLE mes_app")
        started = time.perf_counter()
        data = scalar("SELECT lot_genealogy_read('L-2026-8101')")
        elapsed = time.perf_counter() - started
        db.execute("RESET ROLE")
        db.execute("SET LOCAL client_min_messages=notice")
        db._notice_handlers.clear()
        members = len(data["sections"]["current_members"]["data"])
        statements = sum(1 for m in logged if m.startswith("duration:"))
        counts[size] = statements
        print(f"PASS-INFO H3-T03 h members={members} attempts={attempts} grants={grants} "
              f"nested_statements={statements} elapsed={elapsed*1000:.1f}ms")
        assert members == size, (members, size)
        db.execute("ROLLBACK TO cost")
    assert len(set(counts.values())) == 1, counts
    print("PASS H3-T03 h statement count independent of members/attempts/grants", counts)
    db.rollback()
