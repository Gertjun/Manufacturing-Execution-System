# Ontwikkelinstructies voor alle agents

Volg CLAUDE.md, DECISIONS.md en ROADMAP.md. Geen merge of publicatie zonder expliciete toestemming.

## SQL en tests
- Volg [TEST-STRATEGY.md](docs/project/TEST-STRATEGY.md) voor de geldende test-, schema- en fixturevoorwaarden (D135/D136). Historische migraties nooit aanpassen.
- Genereer db/schema.sql uitsluitend met de officiële generator; geen handmatige schema-edit of stringvervanging.
- D145: wijzig een databasefunctie alleen met een volledige `CREATE OR REPLACE FUNCTION` in een nieuwe migratie, nooit via `pg_get_functiondef` en tekstvervanging. Draai daarna `python3 tools/generate_schema.py` en `python3 tools/function_sources.py`; de leesbare functie staat dan in `db/functions/<naam>.sql`.

## Samenwerking Chat, Work en Codex (opdrachtgever akkoord 2 december 2026)
- Lees `docs/project/WORKFLOW.md` voor taakverdeling, overdracht en testpoorten. GitHub is de bron van waarheid; geen afhankelijkheid van chatgeheugen.
- D159: leg voortgang standaard vast als commentaar op GitHub (tussenverslag Windows-test op PR #18, taakrapport op de taak-PR), elk met "Volgende stap", zodat Claude en ChatGPT elkaar op elk moment kunnen opvolgen. Begin zelf bij het laatste commentaar op PR #18 en de taak-PR.
- Fase 6.1 volledig technisch afronden, inclusief alle UX-bevindingen, voordat een nieuw Windows-kandidaatpakket voor hervatting W46 wordt aangeboden. Geen scope-uitbreiding naar fase 7/9.
- Eén schrijver per branch/werkpakket. Codex werkt op een aparte taakbranch vanaf de actuele overeengekomen integratie-HEAD. Geen merge, release, tag, publicatie of wijziging van branchbeveiliging zonder expliciete toestemming; ook integratie van taakbranches vraagt akkoord.
- Testbewijs en testselectie volgens de centrale teststrategie. Geen echte fabrieksgegevens of geheimen.

## Technische naamgeving (D137)
- Alle nieuwe technische namen (variabelen, functies, typen, CSS-klassen, SQL-objecten) zijn Engels, ook in bestanden die verder nog Nederlands zijn. `tools/check_new_identifiers.py --base <base>` controleert dit voor toegevoegde regels; GitHub draait hem in de Node 22-taak (`compatibiliteit-test`). Een bewuste uitzondering krijgt `naam-ok` met reden op de regel.
- Nieuwe technische identifiers Engels (SQL snake_case), ISA-88/95-termen waar passend. UI en gebruikershandleidingen Nederlands. Bestaande identifiers niet opportunistisch hernoemen: de gecontroleerde harmonisatie (6.1-WP7, #28) volgt na de pilot (D158). Geen wijzigingen in historische migraties of opgeslagen bewijs.
