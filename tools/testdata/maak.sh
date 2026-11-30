#!/bin/sh
# Maakt de vaste fictieve MES-testdataset tools/pakket/testdata.sql opnieuw (#151, docs/mes/TESTDATA.md §5).
# Gebruik: tools/testdata/maak.sh [dagen]   (PGHOST, PGPORT, PGUSER zoals voor psql; PGUSER moet superuser zijn;
#          MES_APP_WACHTWOORD als de rol mes_app een wachtwoord heeft; ALLEEN_DUMP=1 dumpt alleen opnieuw).
# Leegt en gebruikt de database batchgui_testdata. Alleen fictieve gegevens; nooit op een database met echte gegevens.
set -e
cd "$(dirname "$0")/../.."
DAGEN="${1:-90}"
DB=batchgui_testdata
H="${PGHOST:-localhost}"; P="${PGPORT:-5432}"; U="${PGUSER:-postgres}"
PSQL="psql -q -v ON_ERROR_STOP=1"
ENC() { node -e 'process.stdout.write(encodeURIComponent(process.argv[1]))' "$1"; }
HOSTPART="host=$(ENC "$H")&port=$P"
if [ -z "${ALLEEN_DUMP:-}" ]; then
  $PSQL -d postgres -c "DROP DATABASE IF EXISTS $DB" -c "CREATE DATABASE $DB"
  for f in db/schema.sql db/rechten.sql db/seed_config.sql db/seed_accounts_demo.sql; do $PSQL -d $DB -f "$f" >/dev/null; done
  APP="postgres://mes_app${MES_APP_WACHTWOORD:+:$(ENC "$MES_APP_WACHTWOORD")}@/$DB?$HOSTPART"
  (cd api && npx tsx ../tools/testdata/genereer.ts "postgres://$U@/$DB?$HOSTPART" "$APP" "$DAGEN")
fi
VERSIE=$(psql -At -d $DB -c "SELECT max(nummer) FROM fabriek.schema_versie")
UIT=tools/pakket/testdata.sql
# Zonder wat schema.sql zelf vult (rollen en bevoegdheden) en zonder logboeken.
{
  echo "-- Fictieve MES-testdata (#151), gemaakt met tools/testdata/maak.sh ($DAGEN dagen). Nooit echte gegevens."
  echo "-- Schemaversie: $VERSIE"
  pg_dump --data-only --schema=fabriek --inserts --rows-per-insert=500 \
    --exclude-table=fabriek.schema_versie --exclude-table=fabriek.onderhoud_log --exclude-table=fabriek.inlogpoging \
    --exclude-table=fabriek.authorization_permission --exclude-table=fabriek.authorization_role \
    --exclude-table=fabriek.authorization_role_permission -d $DB 2>/dev/null
} > "$UIT"
echo "Geschreven: $UIT (schemaversie $VERSIE)"
