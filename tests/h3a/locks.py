import os
from pathlib import Path

# Only the private, socket-only cluster created by historical.sh.
socket_dir = Path(os.environ.get("PGHOST", "")).resolve()
if not __debug__ or socket_dir.parent != Path("/tmp") or not socket_dir.name.startswith("h3a.") or not (socket_dir / "data/postmaster.pid").exists():
    raise RuntimeError("Run via tests/h3a/historical.sh on a private fixture cluster")

import psycopg,sys,time
from concurrent.futures import ThreadPoolExecutor
def connect():
    db=psycopg.connect(dbname=sys.argv[1],options='-c search_path=fabriek -c statement_timeout=8000')
    return db
def scalar(c,q,p=()):
    return c.execute(q,p).fetchone()[0]
with connect() as check, connect() as first, connect() as second:
    wr,batch=check.execute("""select j.work_request_id,j.batch_id from job_order j join recipe_release r on r.id=j.recipe_release_id join recipe_review_round rr on rr.id=r.round_id join master_recipe m on m.id=r.master_recipe_id where m.code='F104-MBR' and j.sequence=2""").fetchone()
    uid,op=check.execute("select gebruiker_id,id from operator where naam='F104 sup'").fetchone()
    aid,version=check.execute("select id,session_version from gebruiker where gebruikersnaam='mes.quality.approver'").fetchone()
    pc=scalar(check,'select id from pc order by naam limit 1')
    assert scalar(check,"select tgenabled from pg_trigger where tgrelid='batch'::regclass and tgname='batch_02_work_release'")=='O'
    for db,name,password,user in [(first,'f104.sup','fictief-f104',uid),(second,'mes.quality.approver','demo',aid)]:
        db.execute('set role mes_app')
        proof=scalar(db,'select session_proof from execution_session_login(%s,%s,NULL)',(name,password))
        db.commit()
        scalar(db,'select execution_bind_transaction(%s,%s)',(proof,user))
    def form():
        return scalar(first,"select work_request_form_lot(gen_random_uuid(),%s,'L-2026-8101','Fictief H3','fictief-f104',%s,%s,gen_random_uuid())",(wr,pc,op))
    def reject():
        second.execute("select execution_batch_hold(%s,'Fictief H3')",(batch,))
        assert scalar(second,"select quality_decision_confirmed(%s,%s,'batch',%s,'afgekeurd','Fictief H3',NULL,'demo')",(aid,version,batch))=='decided'
    reverse=sys.argv[2]=='reverse'
    if reverse:
        assert form()['batch_count']==2
    else:
        reject()
    holder,waiter=(first,second) if reverse else (second,first)
    with ThreadPoolExecutor() as pool:
        future=pool.submit(reject if reverse else form)
        for i in range(100):
            if scalar(check,'select %s=any(pg_blocking_pids(%s))',(holder.info.backend_pid,waiter.info.backend_pid)): break
            if future.done(): print(future.result())
            time.sleep(.02)
        else: raise AssertionError('no lock wait')
        holder.commit()
        if reverse:
            try: future.result()
            except psycopg.errors.RaiseException as exc:
                assert 'in_lot' in str(exc),str(exc)
                waiter.rollback()
            else: raise AssertionError('accepted after formation')
        else:
            assert future.result()['batch_count']==1
            waiter.commit()
    print('PASS',sys.argv[2])
