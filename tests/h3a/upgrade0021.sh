#!/usr/bin/env bash
# H3-T03 e: exact 0021 upgrade through the official migreer.mjs on a private socket-only PostgreSQL cluster. Fictive data only.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d /tmp/h3a.XXXXXXXX)
export PGHOST="$work" PGUSER=postgres PGPORT=5432 PGDATABASE=postgres
unset PGSERVICE PGSERVICEFILE
initdb -U postgres -D "$work/data" -A trust --locale=C.UTF-8 >/dev/null
pg_ctl -D "$work/data" -l "$work/server.log" -o "-k $work -c listen_addresses=''" start >/dev/null
trap 'pg_ctl -D "$work/data" -m fast stop >/dev/null' EXIT
python3 tests/h3a/upgrade0021.py
