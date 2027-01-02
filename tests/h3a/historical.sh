#!/usr/bin/env bash
# Private PostgreSQL cluster only. Requires psycopg 3 and the historical Git object.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d /tmp/h3a.XXXXXXXX)
export PGHOST="$work" PGUSER=postgres PGPORT=5432 PGDATABASE=postgres
unset PGSERVICE PGSERVICEFILE
initdb -U postgres -D "$work/data" -A trust --locale=C.UTF-8 >/dev/null
pg_ctl -D "$work/data" -l "$work/server.log" -o "-k $work -c listen_addresses=''" start
trap 'pg_ctl -D "$work/data" -m fast stop' EXIT
echo "Fictieve testcluster in $work"
revision=d552d14099a98d21793cfe4e4a94d70bfb4aaa33
git archive "$revision" db/schema.sql db/rechten.sql db/seed_config.sql db/seed_accounts_demo.sql tests/test_regels.py | tar -x -C "$work"
# Reuse the pinned fixture up to the cancellation of JO3. The old F104 fixture
# omitted the round row. Supply it before release, never after formation.
python3 - "$work" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1]) / "tests"
source = (root / "test_regels.py").read_text()
prefix, _ = source.split('        d104("op1","F6-104-B03')
start = prefix.index('        rel=val("INSERT INTO recipe_release',prefix.index('#104/#105 (0185)'))
end = prefix.index('\n', start)
release = prefix[start:end].replace('gen_random_uuid()', '%s').replace('(rec,ver,owner)', '(rec,ver,round_id,owner)')
(root / 'base.py').write_text(prefix[:start]+'''        round_id=val("""INSERT INTO recipe_review_round(recipe_version_id,round_no,change_no,matrix_version,
          snapshot,required_reviews,contributors,created_by) VALUES(%s,1,0,1,'{}',ARRAY['engineering'],ARRAY[%s],%s)
          RETURNING id""",(ver,owner,owner))
'''+release+prefix[end:]+'''        assert all(ok for _,ok,_ in resultaten)
        con.execute("COMMIT")
    finally:
        con.close()
main()
''')
PY
createdb fixture
python3 "$work/tests/base.py" dbname=fixture
for direction in forward reverse; do
  createdb -T fixture "$direction"
  python3 tests/h3a/locks.py "$direction" "$direction"
  cat db/migraties/018[6-9]* db/migraties/019* db/migraties/02* db/rechten.sql |
    psql -Xq -d "$direction" -v ON_ERROR_STOP=1 -1 -f -
  python3 tests/h3a/verify.py "$direction" "$direction"
done
# H3-T03 d: the same pinned fixture with lot norm 4 and approval required; the real 0185 writer forms 1/4.
python3 - "$work" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1]) / "tests"
source = (root / "base.py").read_text()
for old, new in (("VALUES (%s,3,true)", "VALUES (%s,4,true)"), ("planning_request_create(%s,%s,%s,3,'')", "planning_request_create(%s,%s,%s,4,'')")):
    assert source.count(old) >= 1, old
    source = source.replace(old, new)
(root / "base14.py").write_text(source)
PY
createdb fixture14
python3 "$work/tests/base14.py" dbname=fixture14
python3 tests/h3a/locks.py fixture14 forward
cat db/migraties/018[6-9]* db/migraties/019* db/migraties/02* db/rechten.sql | psql -Xq -d fixture14 -v ON_ERROR_STOP=1 -1 -f -
python3 tests/h3a/norm14.py fixture14
createdb -T forward snapshot
python3 tests/h3a/snapshot.py snapshot
