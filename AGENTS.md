# Ontwikkelinstructies voor alle agents

Volg CLAUDE.md, DECISIONS.md en ROADMAP.md. Geen merge of publicatie zonder expliciete toestemming.

## SQL en migraties (D135)
- Alleen nieuwe genummerde migraties in db/migraties onderhouden; gepubliceerde migraties nooit aanpassen.
- Genereer db/schema.sql uitsluitend met python3 tools/generate_schema.py. Geen handmatige schema-edit of JavaScript-stringvervanging (replacement strings interpreteren dubbele dollartekens).
- Controleer python3 tests/test_schema_generation.py en python3 tools/generate_schema.py --check vóór commit; vervolgens tests/test_migraties.sh en relevante PostgreSQL-regressies. Bij geen lokale runtime: CI gebruiken en geen lokaal bewijs claimen.
- Geen testcriteria versoepelen; controleer werkelijke run op actuele head/base. Fictieve data en afgeleide documentatie bijwerken conform CLAUDE.md.

## Voorcontrole bij schemawijzigingen (D136)
- **Schemavoorcontrole:** voer vóór een database-baseline, integrale acceptatie of laptoppakketbeveiliging `python3 tools/schema_preflight.py` uit. Bij een achterlopende fictieve dataset eerst echt regenereren met `tools/testdata/maak.sh` (geen handmatige versieheader). Tijdens conceptontwikkeling mogen migraties worden gebundeld; de zware CI-tests blijven geblokkeerd totdat de voorcontrole slaagt. Classificeer nieuwe tabellen in `tools/schema_plaatje.py`, controleer rechten en regressies en genereer afgeleide documentatie vóór acceptatie. De voorcontrole vervangt geen PostgreSQL-installatie-, upgrade-, ACL-, API- of hersteltests.

## Samenwerking Chat, Work en Codex (opdrachtgever akkoord 2 december 2026)
- Lees `docs/project/WORKFLOW.md` voor taakverdeling, overdracht en testpoorten. GitHub is de bron van waarheid; geen afhankelijkheid van chatgeheugen.
- Fase 6.1 volledig technisch afronden, inclusief alle UX-bevindingen, voordat een nieuw Windows-kandidaatpakket voor hervatting W46 wordt aangeboden. Geen scope-uitbreiding naar fase 7/9.
- Eén schrijver per branch/werkpakket. Codex werkt op een aparte taakbranch vanaf de actuele overeengekomen integratie-HEAD. Geen merge, release, tag, publicatie of wijziging van branchbeveiliging zonder expliciete toestemming; ook integratie van taakbranches vraagt akkoord.
- Lokale tests eerst waar mogelijk, bundel wijzigingen, behoud onafhankelijke CI en exacte head/base-bewijzen. Rapporteer mislukte, overgeslagen en niet-uitgevoerde tests afzonderlijk. Geen testversoepeling, geen echte fabrieksgegevens, geen geheimen.

## Technische naamgeving (D137)
- Nieuwe technische identifiers Engels (SQL snake_case), ISA-88/95-termen waar passend. UI en gebruikershandleidingen Nederlands. Bestaande identifiers niet opportunistisch hernoemen: gecontroleerde harmonisatie in 6.1-WP7 (#28), na WP5/WP6. Geen wijzigingen in historische migraties of opgeslagen bewijs.
