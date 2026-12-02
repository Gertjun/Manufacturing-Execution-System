# Databasecatalogus en afhankelijkheden — #29 / D137

Status: uitvoerbare eerste collector, geen voltooide afhankelijkheidsinventarisatie of WP7-acceptatie.
Integratiebron: `552c1c97c92916d7c3ba2d6dd2215d597c99a264`, tree `a65e26546b6affaeb70665c3d21ebd25bdeabd0e`, schema 0207.
Taakbranch: `chat/test-strategy-harmonization`, concept-PR #30, voorafgaande head `36f59e29db74ceceaf3bfad8288cdb506cae5c78`. Geen wijziging van schema, migraties, grants, testdataset, applicatiecode of bestaande tests.

Uitgangspunt: [geconsolideerd checkpoint](https://github.com/Gertjun/Manufacturing-Execution-System/issues/29#issuecomment-7362155246) en de acht daar gekoppelde domeinanalyses. Zie D137 en [teststrategie](TEST-STRATEGY.md).

## Uitvoering

Op een schone checkout met Python 3, psycopg 3 en Docker (PostgreSQL 18-image):
```sh
python3 tools/schema_preflight.py
python3 -m py_compile tools/database_catalog.py
python3 -m unittest discover -s tests -p test_database_catalog.py
python3 tools/database_catalog.py --output /tmp/mes-catalog-evidence
```
De doelmap mag niet bestaan. De collector start een eigen wegwerpcontainer met een willekeurige loopbackpoort en twee nieuwe databases. Geen bestaande DSN, mount, server of gegevens gebruiken. De container wordt in finally verwijderd; bij abrupt afbreken zo nodig uitsluitend de eigen mes-catalog-container opruimen. De runner heeft Docker-toegang nodig. In CI: label `database-catalog-audit` op de concept-PR, gericht op deze collector; geen vervanging van de reguliere regressies.

Clean = schema.sql + rechten.sql, zonder seed_config/demo. Fixture = hetzelfde met de vastgelegde fictieve data-only dump, inclusief oorspronkelijke tijdstippen en identiteiten. De bestaande scherm-/pakketloader gebruikt daarnaast tijdverschuiving en actuele demo-bootstrap; die aparte uitvoeringsvariant is nog niet onderzocht. De dump wordt net als de schermfixture met tijdelijk uitgeschakelde triggers geladen. De catalogus en tellingen worden daarna in een read-only repeatable-read transactie met origin-replicatierol verzameld. Geen testdata regenereren of overschrijven.

## Bewijs en grenzen

- metadata.json: exacte uitvoeringscommit/tree, hashes schema/rechten/dump, container-image-ID, voltooiingsstatus.
- Twee catalogusbestanden: schema, relaties, kolommen, views, routineoverloads, definities, constraints, indexen, sequences, triggers, types, RLS, technische rollen, lidmaatschappen, ACL en effectieve object- en kolomrechten; pg_depend en pg_shdepend. Optionele historische rol ontbreekt op schoon cluster tenzij aangemaakt door de huidige scripts.
- Per tabel echte tellingen, per FK populatie en orphan-/partial-nullcontrole (MATCH SIMPLE/FULL), inclusief historische zelfreferenties. Dit bewijst geen volledige correctieketens, acycliciteit, businessregels, historische snapshotconsistentie of unieke/exclusionconstraints na triggerbypass.
- source-dependencies.json: hashes van alle tracked bestanden; lexicale hits per identifier, bestandsklasse en eerste regelnummers, kandidaten voor dynamische SQL en duurzame opslagcontracten. Gegenereerde SVG en grote fictieve dump alleen gehasht; binaire/non-UTF8 bestanden expliciet gemarkeerd. Geen bronregels of recordwaarden in rapport. Tokenhits zijn geen resolved call graph; overloading, runtime SQL, templatevarianten, JSON en opslagupgrades afzonderlijk verifiëren.
- Alleen voor de vergelijking tussen databases worden OID-afhankelijke interne RI-triggernamen genormaliseerd; het ruwe bewijs blijft intact. De normalisatie behoudt multipliciteit, constraintnaam en definitie.
- summary.json: werkelijke aantallen, verschillen, FK-overtredingen en niet-lege kernfixture. Een niet-nul exit blijft een bevinding; geen stilzwijgende skips, geen bewijshergebruik.
- Routine- en viewdefinities komen uit de fictieve schema-installatie; rapporten alleen als private ontwikkelartefact bewaren, geen productiegegevens of credentialvelden exporteren.

Nog nodig voor stap 2: runtimebewijs op exacte head; opvolging alle fouten; vergelijking met installatie via migraties en afzonderlijke upgrade/legacy-rolfixture; domeinspecifieke nonempty coverage en correctie-/auditketens; effectief gebruik via API/SQL/fixtures/generatoren/distributie; dynamische SQL en IndexedDB-contracten met expliciete unresolved-lijst; per object semantiek, actuele/historische/compatibele/onbekende classificatie en naamvoorstel. Afwezigheid van tokenhits of nul records is geen verwijderbewijs. Geen naamwijzigingen vóór afzonderlijke WP7-goedkeuring. Alle bestaande 0188/0201, security-, upgrade-, offline- en acceptatiepoorten blijven gelden.
