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
- Alleen voor de vergelijking tussen databases worden OID-afhankelijke interne RI-triggernamen en strikt geïdentificeerde interne TOAST-afhankelijkheden genormaliseerd; het ruwe bewijs blijft intact. De normalisatie behoudt multipliciteit, constraintnaam, definitie en de identiteit van de eigenaarstabel. Onverklaarde verschillen blijven fouten en worden apart geëxporteerd.
- summary.json: werkelijke aantallen, verschillen, FK-overtredingen, niet-lege kernfixture, lege tabellen en aantallen FK's met werkelijke verwijzingen. Een groen collectorresultaat betekent niet dat de dataset alle acceptatiegevallen dekt. Een niet-nul exit blijft een bevinding; geen stilzwijgende skips, geen bewijshergebruik.
- Routine- en viewdefinities komen uit de fictieve schema-installatie; rapporten alleen als private ontwikkelartefact bewaren, geen productiegegevens of credentialvelden exporteren.

Nog nodig voor stap 2: runtimebewijs op exacte head; opvolging alle fouten; vergelijking met installatie via migraties en afzonderlijke upgrade/legacy-rolfixture; domeinspecifieke nonempty coverage en correctie-/auditketens; effectief gebruik via API/SQL/fixtures/generatoren/distributie; dynamische SQL en IndexedDB-contracten met expliciete unresolved-lijst; per object semantiek, actuele/historische/compatibele/onbekende classificatie en naamvoorstel. Afwezigheid van tokenhits of nul records is geen verwijderbewijs. Geen naamwijzigingen vóór afzonderlijke WP7-goedkeuring. Alle bestaande 0188/0201, security-, upgrade-, offline- en acceptatiepoorten blijven gelden.


## Eerste daadwerkelijk uitgevoerde audit (0207)

[CI-run 46996979900](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46996979900), job 143878932896; head `4279e43feacdf009241b3766210698ca23544b6d`, tree `3d588e385257dd59fa9a75aee92e940128d9816e`, base `552c1c97c92916d7c3ba2d6dd2215d597c99a264`. PostgreSQL 18.7. Schema/preflight/vergelijkingsunittests 6+5+3 groen; collector beide databases daadwerkelijk uitgevoerd, job rood wegens afhankelijkheidsvergelijking. [Ruw bewijs](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46996979900/artifacts/15665779294), ZIP SHA-256 `ac8c2b4e463ff42a5a347b318beca2f1110414d098a6ec0a089c60c47f3438b4` onafhankelijk gedownload en gecontroleerd. Schema SHA-256 `8e043467bccc5319842f15d023a51319eabe4226de3c320e19cb364b26ca17e6`; rechten `73b19a49c83ede781bf4a63e654d8fa803ff9c3ff2c7a60e7836e9ebcf22ff39`; fictieve dump `bfb8d13a700eb1894c740e4c83f14fa84675fe744f3dd50c55c1750fe43f75ad`.

- Catalogus: 150 tabellen, 9 views, 526 routines (287 SECURITY DEFINER; drie namen met twee overloads), 1243 tabel-/viewkolommen, 376 indexen, 2001 constraints, 1808 triggers (320 niet-intern), 5 sequences en 372 FK's. 8314 lokale afhankelijkheidsregels, 323 gedeelde afhankelijkheden; 515 tracked bestanden, waarvan 499 lexicaal gescand. Geen ongeldige indexen of ongevalideerde constraints aangetroffen; geen PUBLIC EXECUTE op de 526 routines. Dit bewijst niet dat alle functionele autorisatieregels correct zijn.
- Exacte rijtellingen: clean 377, fixture 138736; 98 van 150 tabellen gevuld; 52 leeg; 226 van 372 FK's hebben minstens één volledig gevulde verwijzing. Geen geconstateerde FK-overtredingen. Lege objecten en 146 niet-gevulde FK's zijn geen bewijs van redundantie of gedragsdekking.
- Enige vergelijkingafwijking: 129 interne TOAST-afhankelijkheden per database hadden OID-afhankelijke namen, met exact dezelfde eigenaarstabel. Op de gedownloade ruwe resultaten levert de beperkte normalisatie nul resterende verschillen op (multisetvergelijking); CI-herhaling vereist. Geen afwijking in MES-objectidentiteit weggefilterd.
- Gegevenshiaten t.o.v. de beschrijving in TESTDATA.md: o.a. physical_asset, equipment_asset_assignment, equipment_status_history, qualification_issue, material_definition, recipe_material_requirement, recipe_scaling_rule, control_recipe_material en work_schedule zijn leeg. Dit is een concreet vervolgonderzoek naar de fixture en de bijbehorende testdekking, geen autorisatie om de dataset te muteren of deze tabellen te verwijderen. Daartegenover staan onder meer 550 batches, 134 lots, 550 Control Recipes, 8054 stapregistraties, 17256 waarden, 1617 grondstofverbruiken en 6996 config_log-regels.
- Correctieketens: 19 gevulde waarde.vervangt_waarde_id-referenties, nul grondstof_gebruik.vervangt_id-referenties. Alleen referentiële integriteit bewezen; cyclus-, tijds-, semantische en auditcontroles ontbreken nog.
- Eerste D137-kandidaten: gebruiker (34), processtap (21), stapregistratie (8054), waarde (17256), grondstof_gebruik (1617), keuring (368), config_log (6996) bevatten werkelijke records; hernoemen alleen met behoud van identiteiten en historie. lot_voorstel/lot_voorstel_batch zijn leeg maar aanwezig; eerdere compatibiliteitsbewijzen behouden. plan_batches, bewaar_lot_voorstel, start_stap, rond_stap_af, maak_lot, lever_stap_na en controleer_login bestaan maar hebben geen directe EXECUTE voor mes_app/mes_security_channel; interne wrappers, SECURITY DEFINER en upgradepaden nog verifiëren. control_recipe_markering en wachtwoord_hash zijn direct uitvoerbaar voor mes_app; technische naamgeving alleen gecontroleerd wijzigen. Geen definitieve naam- of verwijderbesluiten.
- Geen lokale PostgreSQL-runtime in Chat; artefactanalyse wel lokaal uitgevoerd. Geen productie- of Windows-validatie. Het ruwe CI-artefact heeft 30 dagen retentie; dit checkpoint, hashes en de collector maken de bevindingen centraal reproduceerbaar.
