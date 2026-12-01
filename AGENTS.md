# Ontwikkelinstructies voor alle agents

Volg CLAUDE.md, DECISIONS.md en ROADMAP.md. Geen merge of publicatie zonder expliciete toestemming.

## SQL en migraties (D135)
- Alleen nieuwe genummerde migraties in db/migraties onderhouden; gepubliceerde migraties nooit aanpassen.
- Genereer db/schema.sql uitsluitend met python3 tools/generate_schema.py. Geen handmatige schema-edit of JavaScript-stringvervanging (replacement strings interpreteren dubbele dollartekens).
- Controleer python3 tests/test_schema_generation.py en python3 tools/generate_schema.py --check vóór commit; vervolgens tests/test_migraties.sh en relevante PostgreSQL-regressies. Bij geen lokale runtime: CI gebruiken en geen lokaal bewijs claimen.
- Geen testcriteria versoepelen; controleer werkelijke run op actuele head/base. Fictieve data en afgeleide documentatie bijwerken conform CLAUDE.md.

## Voorcontrole bij schemawijzigingen (D136)
- **Schemavoorcontrole:** voer vóór een database-baseline, integrale acceptatie of laptoppakketbeveiliging `python3 tools/schema_preflight.py` uit. Bij een achterlopende fictieve dataset eerst echt regenereren met `tools/testdata/maak.sh` (geen handmatige versieheader). Tijdens conceptontwikkeling mogen migraties worden gebundeld; de zware CI-tests blijven geblokkeerd totdat de voorcontrole slaagt. Classificeer nieuwe tabellen in `tools/schema_plaatje.py`, controleer rechten en regressies en genereer afgeleide documentatie vóór acceptatie. De voorcontrole vervangt geen PostgreSQL-installatie-, upgrade-, ACL-, API- of hersteltests.
