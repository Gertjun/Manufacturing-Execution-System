# Ontwikkelinstructies voor alle agents

Volg CLAUDE.md, DECISIONS.md en ROADMAP.md. Geen merge of publicatie zonder expliciete toestemming.

## SQL en migraties (D135)
- Alleen nieuwe genummerde migraties in db/migraties onderhouden; gepubliceerde migraties nooit aanpassen.
- Genereer db/schema.sql uitsluitend met python3 tools/generate_schema.py. Geen handmatige schema-edit of JavaScript-stringvervanging (replacement strings interpreteren dubbele dollartekens).
- Controleer python3 tests/test_schema_generation.py en python3 tools/generate_schema.py --check vóór commit; vervolgens tests/test_migraties.sh en relevante PostgreSQL-regressies. Bij geen lokale runtime: CI gebruiken en geen lokaal bewijs claimen.
- Geen testcriteria versoepelen; controleer werkelijke run op actuele head/base. Fictieve data en afgeleide documentatie bijwerken conform CLAUDE.md.
