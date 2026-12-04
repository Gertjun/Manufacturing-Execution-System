# Teststrategie en CI — centraal contract

Status: concept #29, PR #30. Het huidige CI-contract blijft bindend totdat de nieuwe routering en het bewijsbeleid onafhankelijk zijn gevalideerd en #29 expliciet is geaccepteerd. Dit document centraliseert de bestaande beschermingsregels; het verleent geen toestemming voor merges, releases of het overslaan van tests.

## Doel en niveaus (beoogde indeling)

| Niveau | Doel | Bewijs |
| --- | --- | --- |
| T1 | Gerichte ontwikkeling | Gewijzigde tests, bron en noodzakelijke fixtures |
| T2 | Samenhangend werkpakket | Relevante regressies en onafhankelijke CI |
| T3 | Technische faseacceptatie | Volledige bestaande suites, audit, schema, diagrammen, beveiliging en upgrade |
| T4 | Fysieke praktijk- en releaseacceptatie | Windows-praktijkprotocol en afzonderlijke expliciete releasebesluiten |

Oude rapporten gebruiken T2 voor lokaal samenhangend bewijs en T3 voor onafhankelijke CI; interpreteer die rapporten volgens hun toenmalige scope, niet als bewijs van volledige faseacceptatie. De nieuwe indeling verandert geen functionele acceptatiecriteria.

## Basisregels

- Alleen fictieve gegevens; geen geheimen. Tests met destructieve fixtures uitsluitend op geïsoleerde wegwerpdatabases. Applicatieverbinding als beperkte mes_app, eigenaar alleen voor fixture/controle.
- Bundel samenhangende wijzigingen, statische controle en relevante ontwikkeltests eerst. Geen volledige suite per kleine wijziging. Analyseer bij fouten oorzaak en onderscheid bron-, test- en omgevingsfouten. Geen stille retries, skips of versoepeling.
- Voor faseacceptatie: integrale audit en testreview tegen geldende ontwerpbesluiten, schema, workflows en fixtures. Behoud bedrijfsregels, positieve/negatieve dekking, autorisatie, offline, integriteit en herstel. Los instabiliteit op; leg risico's vast. Bij fundamentele ontwerpwijziging ook tussentijdse audit en gecontroleerde uitfasering.
- Nieuwe/gewijzigde regressies aantoonbaar groen vóór acceptatie. Leg per bewijs head/base/tree, commando, relevante inputs, runtime, resultaten, skips en ontbrekende tests vast. Afwijkende runtime is ontwikkelbewijs. Indien lokaal niet uitvoerbaar, expliciet melden en relevante CI inzetten. Meet werkelijke runnerduur, niet alleen wandkloktijd.
- Vrijgavepoort 0188 en beperking 0201 blijven actief. Fase 6.1 volledig technisch afronden, inclusief upgrade 0186 zonder reset, vóór W46. Zie [samenwerking](WORKFLOW.md), [praktijkprotocol](../PRAKTIJKTESTS.md) en [acceptatiecriteria](../mes/ACCEPTANCE-CRITERIA.md).

## Schema en fixtures (D135/D136)

- **Schemavoorcontrole:** voer vóór een database-baseline, integrale acceptatie of laptoppakketbeveiliging `python3 tools/schema_preflight.py` uit. Bij een achterlopende fictieve dataset eerst echt regenereren met `tools/testdata/maak.sh` (geen handmatige versieheader). Tijdens conceptontwikkeling mogen migraties worden gebundeld; de zware CI-tests blijven geblokkeerd totdat de voorcontrole slaagt. Classificeer nieuwe tabellen in `tools/schema_plaatje.py`, controleer rechten en regressies en genereer afgeleide documentatie vóór acceptatie. De voorcontrole vervangt geen PostgreSQL-installatie-, upgrade-, ACL-, API- of hersteltests.

- **Databasewijziging = migratie** (D23): nieuw bestand `db/migraties/NNNN_naam.sql`; genereer `db/schema.sql` uitsluitend met `python3 tools/generate_schema.py`. Nooit handmatig of via stringvervanging in het gegenereerde schema schrijven. Draai `python3 tests/test_schema_generation.py`, `python3 tools/generate_schema.py --check` en `tests/test_migraties.sh`. Zie D135. Afgeleide databasedocumentatie mag tijdens conceptontwikkeling achterlopen (D115-aanvulling); uiterlijk vóór faseacceptatie opnieuw genereren (`python3 tools/schema_plaatje.py "host=localhost user=postgres"`, D84) en `tests/test_schema_plaatje.sh` laten slagen. Migraties nooit achteraf aanpassen.

- `tools/pakket/testdata.sql` alleen opnieuw maken met `tools/testdata/maak.sh` (90 dagen duurt ongeveer een kwartier; laat de dump rollen, bevoegdheden en logboeken weg). Na iedere afgeronde migratiebundel en vóór de verplichte schemavoorcontrole moet hij opnieuw: `tests/test_tools.sh` vergelijkt de schemaversie in de kop. De generator voert MES-handelingen via de API uit als `mes_app`; uitsluitend de in [TESTDATA.md](../mes/TESTDATA.md) benoemde eigenaarfixtures en tijdcorrecties vallen buiten dit pad. Een onverwachte API-weigering stopt de generator.

### Ontwikkelbundels en vroege schemacontrole (afspraak 4 december 2026)

- Bundel vanaf WP5.3 logisch samenhangende conceptmigraties; richtwaarde twee tot drie, geen verplicht aantal. Een fout of wezenlijke ontwerp-/veiligheidskeuze is reden om eerder te stoppen. Houd per migratie de SQL-bron en regressies herkenbaar.
- Tijdens een ontwikkelbundel mag de gecommitteerde officiële 90-daagse dataset achterlopen. Vóór een reguliere database-baseline, pakkettest, integrale acceptatie of publicatie is de bestaande schemavoorcontrole onverminderd verplicht. Geen versieheader aanpassen, verkorte dataset als vervanging gebruiken of bestaand bewijs heretiketteren.
- Gebruik voor tussentijds T1-bewijs een vers gegenereerd schema op een exclusieve fictieve wegwerpdatabase en de relevante bestaande SQL-testgroep met alle benodigde voorliggende fixtures. Een afzonderlijke taakbranchgebonden ontwikkelworkflow mag dit doen zonder het datasetbestand te gebruiken; uitsluitend leesrechten op de repository, exacte head/base/tree registreren, geen pakket-/acceptatiebewijs claimen. Verwijder tijdelijke workflow na gebruik. Bestaande CI-routering en schemavoorcontrole niet aanpassen.
- Controleer bij nieuwe tabellen beide ERD-classificaties en genereer databasedocumentatie en reproduceerbare SVG's op het actuele schema vóór de kostbare datasetgeneratie. Bij een groen T1-checkpoint en afgeronde samenhangende bundel: één officiële 90-daagse generatie via de ongewijzigde beperkte API, daarna passende onafhankelijke baseline en diagramcontrole. Bij een rode controle eerst de oorzaak oplossen. Volledige faseacceptatie blijft op exacte definitieve kandidaat met alle bestaande poorten.
- Registreer werkelijke runnerduur, aantal generaties en scopes; geen gerealiseerde besparing claimen voordat gemeten. Bij ontbreken van lokaal PostgreSQL gericht CI-ontwikkelbewijs inzetten.

## Geldend CI-contract tijdens de transitie

- **Uitsluitend documentatie (D87):** met toestemming van Geert mogen zuiver tekstuele wijzigingen direct naar main, zonder software-PR, versieverhoging, release of softwaretests. Alleen de expliciete lijst in `.github/workflows/tests.yml` valt onder deze uitzondering. ROADMAP/CHANGELOG: controleer `tests/test_roadmap.sh` en de versie-koppen vooraf; voeg geen nieuwe versiekop toe zonder software-PR. Voor `docs/DATABASE.md` is `tests/test_schema_plaatje.sh` verplicht. GitHub draait voor deze gekoppelde documenten alleen de relevante documentatiecontrole; gewone tekstcorrecties starten geen workflow. Bij gemengde wijzigingen of twijfel geldt de normale PR-procedure.
- **Testen en acceptatie via PR:** werk op een branch. Draai tijdens ontwikkeling lokaal de relevante tests en laat Node 22 automatisch controleren bij normale PR-wijzigingen; bij concept-PRs alleen op verzoek via `compatibiliteit-test` of `acceptatie-test` (D90). Bundel wijzigingen; start de volledige Node 26-suite pas wanneer de PR inhoudelijk gereed is, door het label `acceptatie-test` toe te voegen (bij herhaling eerst verwijderen). Controleer in Actions dat de acceptatierun geslaagd is voor de actuele PR-head én actuele base; een overgeslagen job is geen acceptatie. Na iedere nieuwe commit of basewijziging opnieuw accepteren. De opdrachtgever geeft afzonderlijk expliciete toestemming voor de exacte head en de toegestane merge; uitvoering volgens [WORKFLOW.md](WORKFLOW.md). PR-head moet de actuele base bevatten. Op main worden beide suites alleen opnieuw gedraaid wanneer bewijs voor exact dezelfde git-tree ontbreekt. Releases uitsluitend op expliciet verzoek (D88). GitHub Free op deze privérepo dwingt de mergevoorwaarde niet technisch af. Relevante lokale database-, API- en schermtests blijven verplicht waar de wijziging die onderdelen raakt. Geen tests uitschakelen of verwachtingen versoepelen om CI groen te maken.
- **Documentatie-CI:** gewone wijzigingen controleren roadmap, changelog, diagrambronnen en SVG-links. In concept-PRs wordt de automatische PostgreSQL-documentatievergelijking uitgesteld; op main en niet-concept-PRs blijft zij actief bij relevante wijzigingen. SQL-schema-equivalentie, security en integriteitsregressies blijven bij iedere relevante wijziging verplicht; de gerichte PostgreSQL-test blijft daarvoor beschikbaar. Gebruik `diagramcontrole` voor een gerichte review en `acceptatie-test` voor de volledige controle bij faseafronding. Op de integratiebranch zijn documentatie- en diagramjobs labelgestuurd: `documentatie-test`, `diagramcontrole` en bij acceptatie `acceptatie-test`; geen automatische zware taken bij gewone commits. Verifieer de afzonderlijke workflow Diagramcontrole op de actuele PR-head. Bundel gewijzigde SVG’s vóór technische acceptatie en verwijder het gekozen label eerst wanneer een nieuwe run nodig is.
- **Foutanalyse en zuinig testen:** onderzoek eerst de grondoorzaak, lees bij herhaling de workflowhistorie en onderscheid applicatie-, testontwerp- en omgevingsfouten. Test gericht, bundel oplossingen en start pas daarna opnieuw de volledige acceptatietest. Controleer ook workflow-syntaxis en uitvoerbaarheidsmarkeringen van gewijzigde scripts. GitHub Actions-minuten zijn beperkt.
- **Groen op GitHub is niet alles.** De automatische tests bewijzen niet dat offline werken, een echte Windows-pc of het netwerk in de fabriek werkt. Noem praktijktests die niet zijn uitgevoerd altijd expliciet.
- **Release-tags worden nooit achteraf gewijzigd.** Alleen na expliciet releaseverzoek: versie voorbereiden via PR, beide suites op die inhoud laten slagen, mergen en Release handmatig starten met de exacte versie. Release controleert main en testbewijs en bouwt alleen het bijbehorende Windows-pakket. Geen automatische backfill. Bij een fout geen tag verplaatsen; herstel uitsluitend volgens de releaseafspraken.

Bundel samenhangende werkpakketten in één commit; gebruik de concept-PR en vraag alleen relevante ontwikkeltests aan. CSS/UI: broncontrole en zo nodig `compatibiliteit-test`; echte Chrome/backend-schermregressies: `scherm-test` (Node 26, volledige bestaande schermsuite op fictieve PostgreSQL, geen integraal acceptatiebewijs). Database/security: bestaande gerichte labels en relevante lokale tests; bij gedeelde/onbekende impact breder testen. Verwijder het label vóór herhaling. Eerst foutanalyse en gerichte hercontrole, pas daarna `acceptatie-test` bij gereedheid en na integrale testreview. Houd mislukte checks expliciet open; geen merge of release zonder alle bestaande acceptatiepoorten op actuele head/base. Diagrambeleid en D90 blijven gelden. Meet runnerduur per uitgevoerde job; geen besparing claimen op basis van overgeslagen jobs of wandkloktijd alleen. Geen lokale installatie of Codespaces verplicht.

### D115 – verplichte ontwikkeltest vóór acceptatie (aanvulling)
Nieuwe of gewijzigde regressies eerst statisch controleren en vervolgens aantoonbaar groen op de actuele relevante bron/test/fixture-inhoud, vóór integrale acceptatie. Individuele schermtests: `scherm-flow-test`, `scherm-formaten-test`, `scherm-productie-test`, `scherm-planning-test`, `scherm-sjabloon-test`, `scherm-engineering-test`, en de hieronder beschreven expliciete labels voor uitgebreide formaten, meldingen, beheer, overgang en bundel. Overige gedeelde/muterende schermtests via `scherm-test` totdat isolatie is beoordeeld. Productie en formaten gebruiken verse volledige fictieve tijdreeks; geen verkorte dataset of overname van vorige schermmutaties. Bij fixture-afhankelijkheid de samenhangende suite gebruiken. Individuele successen zijn geen acceptatiebewijs. Controleer syntax, imports, verwachtingen en relevante head/base; daarna individuele test, zo nodig samenhangende suite, auditreview, pas dan `acceptatie-test`. Dit is een verplichte procespoort, geen automatische GitHub-blokkade. Geen acceptatie zolang gewijzigde regressies of bekende fouten openstaan. Meet runnerduur; niet alle labels tegelijk aanvragen.

### D115 – automatische en praktische tests
Volg A/B/C-verdeling in DECISIONS.md en het faseprotocol in docs/PRAKTIJKTESTS.md. `scherm-test` en `scherm-formaten-test`: 3 basisviewports; `scherm-formaten-uitgebreid-test` en `scherm-review-test`: 8 viewports; laatste label maakt reviewshots. Bij gedeelde CSS/navigatie/huisstijl uitgebreide matrix verplicht. Integrale acceptatie voorlopig alle 8; fase 3 expliciet alle 8. `scherm-meldingen-test`: individuele meldingentest (verse fictieve data; isolatie nog te verifiëren). Bewaar fouten en functionele screenshotbestanden, geen routinematige reviewshots. Geen handmatige vervanging van security, data-integriteit of bedrijfsregels. Geen volledige acceptatie vóór groene gewijzigde regressies; Windows-basis plus fasespecifieke testset, ontbrekende hardware expliciet niet uitgevoerd.

D115: screenshots zijn nooit synchronisatiebewijs; wacht op specifieke route-inhoud, API-respons en exacte asynchrone status, behoud assertions. Individueel beheer: scherm-beheer-test (verse fictieve historische fixture, isolatie te verifiëren).

D115: alle verplichte Chrome-tests gebruiken de gedeelde API-lifecyclehelper; wacht op proces-exit en databasequiescentie, geen vaste wachttijd of stille retry. Gebruik scherm-overgang-test voor Sjabloon → reset → Engineering. Alleen exclusieve fictieve testdatabase.

D115/#146: bij PR-statuswijziging en gerichte testherhaling exact head/base/modus-bewijs controleren. Geen bewijs betekent werkelijk testen. Voor bewust herhalen eerst label ci-force-herhaling toevoegen, daarna het gewenste testlabel verwijderen/opnieuw toevoegen; force-label na de run verwijderen. Integrale acceptatie-test en scherm-review-test blijven altijd werkelijk uitvoeren. Voor bewijsbeleid uitsluitend ci-policy-test; #146 technisch geaccepteerd en V09 geslaagd; fase 4 pas na administratieve afsluiting.

D115/#146 CI-D: label scherm-bundel-test draait basisformaten, productie en meldingen na één installatie/build op één runner. Elke selectie roept tests/test_schermen.sh afzonderlijk aan met eigen verse fixture; geen fixturecache, geen parallelle databasegebruikers, stop bij fout. Gebruik voor gezamenlijke regressiebehoefte, niet als vervanging van integrale acceptatie. Bundelbewijs mag uitsluitend voor dezelfde volledige bundel op exacte head/base worden hergebruikt; afzonderlijk testbewijs wordt niet uit bundel afgeleid. Bij herstarts of onvolledige metadata conservatief opnieuw testen. Gemeten 329 en 286 s tegenover 451 s afzonderlijk; bewijshergebruik circa 4,9 s. Meet opnieuw bij gewijzigde scope.

D115/#146 CI-E: handmatige laptoppakketworkflow uitsluitend voor ontbrekende officiële pakketten op main; ook expliciete selectie slaat bestaande pakketten over. Geen --clobber; release en backfill delen concurrency. Eventueel herstel van een bestaand pakket vereist afzonderlijk gecontroleerd besluit; geen herstelworkflow ingevoerd.

D115/#146 CI-F: vergelijk nieuwste werkelijke schemabewijs over documentatie, diagrammen en Tests; latere mislukking blokkeert ouder groen. Irrelevante label-events kunnen in Actions zichtbaar blijven, maar starten geen runner. Geen complexiteit toevoegen uitsluitend om overgeslagen registraties te verbergen. Verifieer gericht beleid, schermbundel en hergebruik op ongewijzigde head/base vóór één integrale acceptatierun.

D115-aanvulling 27 november 2026: DATABASE.md vermeldt de gegenereerde schemaversie. Afgeleide fysieke ERD/SVG's zijn momentopnamen; actuele SQL is leidend. Vóór faseacceptatie en release zijn gegenereerde documentatie en diagrammen volledig actueel en op de geaccepteerde tree geverifieerd. Integrale acceptatie behoudt de werkelijk uitgevoerde PostgreSQL-documentatievergelijking; releasebewijs vereist ook geslaagde diagramcontrole. Geen handmatige wijziging van relaties. Geen uitstel van noodzakelijke veiligheids-, beveiligings- of migratie-instructies.

Gerichte `database-baseline` blijft SQL, security, API, upgrade en OpenAPI testen, maar genereert geen databaseplaatje. Gebruik op een logisch documentatiemoment het label `schema-generatie` (afzonderlijke lichte generatiejob, artifact met broncommit, DATABASE.md en technische SVG's; geen acceptatiebewijs). Neem de output gecontroleerd op in de PR; daarna werkelijk `acceptatie-test` uitvoeren en Diagramcontrole verifiëren. Bij herhaling het generatielabel eerst verwijderen. Generatorclassificatie en domeinindeling vóór generatie actualiseren.

De integrale acceptatie- en schermreviewruns blijven daadwerkelijk uitvoeren; de bestaande exacte bewijscontrole en releasepoorten worden niet verruimd door dit concept. Voor uitbreiding van T1/T2-bewijshergebruik is volledige bron-, test-, fixture-, workflow-, runtime- en base-identiteit vereist. De huidige exacte bewijscontrole wordt niet uitgebreid. Voorgesteld restbesluit #29: shadow-impact blijft adviserend totdat die voorwaarden onafhankelijk zijn bewezen. Onbekende afhankelijkheden of recentere relevante fouten betekenen opnieuw testen. Geen automatische autorisatie voor testoverslaan.

## Testregister in ontwikkeling

[tools/test-groups.json](../../tools/test-groups.json) en [tools/test-impact.mjs](../../tools/test-impact.mjs) werken uitsluitend in shadowmodus. De volledige DB-suite blijft de default; zeven cumulatieve selecties zijn uitsluitend gerichte ontwikkelmodi. Geen productie-CI-job wordt op grond van dit manifest overgeslagen. Eerst dekkings- en fixturebewijs, daarna integratie. Zie [issue #29](https://github.com/Gertjun/Manufacturing-Execution-System/issues/29).

## Praktische testvoorwaarden

- De schermtests in Chrome draaien op GitHub (`tests/test_schermen.sh`); meet runnerduur per werkelijke run. Een losse portaaltest vraagt verse testdata; beheer, planning en sjabloon zetten zelf hun database klaar.
- Nieuwe schermtests: geef de browsercontext `timezoneId: "Europe/Amsterdam"` mee (zoals de bestaande). Anders faalt een test rond middernacht op GitHub, waar Chrome in UTC draait.
- Nieuw scherm in de portalen of het invoerscherm: zet de route erbij in `portaal/e2e/formaten.mjs`, zodat hij in de geldende viewportmatrix wordt getest.
- Een scherm toont zijn kop al tijdens het laden (`toon(kop(...), laden())`). Wacht in een schermtest daarom op de inhoud (een tegel, een rij, een lijst), niet alleen op de kop; anders telt de test een leeg scherm.
- API-tests lokaal: zet `TEST_APP_DATABASE_URL` in dezelfde shellopdracht als `npm test` (de shell onthoudt niets tussen opdrachten). Zonder die variabele (of gelijk aan `TEST_DATABASE_URL`) stopt de test meteen (#153).
- Scherm- en databasetests kunnen lokaal draaien met een beschikbare PostgreSQL- en Chrome-installatie en de bestaande testscripts. Afwijkende runtime is ontwikkelbewijs; CI blijft leidend. Voor `tests/test_historische_upgrade.sh` eerst de daarin genoemde basiscommits ophalen (`git fetch --depth=1 origin <sha>`).

Historische D115-meetresultaten en eerdere acceptatiebewijzen staan in de besluitgeschiedenis en bij de betreffende PR's; deze zijn geen actuele opdrachten.

## Ontdubbeling API-autorisatie (conceptimplementatie)
De volledige API-suite (`npm test`) behoudt de wildcard voor alle testbestanden, inclusief de elf autorisatiecontroles. De baseline draait de zelfstandige autorisatiemodule uitsluitend wanneer de schema-stap niet geslaagd is en de API-suite daardoor niet uitvoerbaar is; typecheck blijft onafhankelijk. Geen extra autorisatierun wanneer de volledige suite draait. De onafhankelijke controle van deze wijziging is onderdeel van #29.

## PostgreSQL-groepen en fixturecontract

De standaardaanroep `python3 tests/test_regels.py <test-dsn>` blijft de volledige destructieve SQL-regressie op een exclusieve fictieve cluster. Gebruik voor gerichte ontwikkeling alleen de onderstaande expliciete cumulatieve selecties met `--group`. Elke selectie omvat alle voorgaande groepen en hun oorspronkelijke fixturemutaties. Geen zelfstandige domeinfixture bewezen; onbekende selecties worden vóór databaseverbinding geweigerd.

| Selectie | Grens / scope |
| --- | --- |
| db-security | Technische D100/D24-beveiliging, clusterrollen |
| db-authorization | Sessies, rollen, vierogen, kwalificaties |
| db-batch-lot | Batch/lot, kwaliteit, herwerk, planning, offline, concurrency, capaciteit |
| db-master-recipe | Materiaalstamdata, recept, schaal, MOC, vrijgave |
| db-resources | Middelenhiërarchie, equipment, capaciteit, kwalificaties, status |
| db-planning-release | #117–119, R-F5-01: planning, werkvrijgave, intrekking, werkvoorraad |
| db-control-execution | #120.2–#147: 0172–0186, uitvoeringsbaseline, offline, receptwijzigingen, lotvorming |
| full (default) | Alle voorgaande controles plus WP3/WP5-stabilisatie vanaf 0187, inclusief 0188/0201 |

Gelijke modules worden vanuit full op dezelfde plaats aangeroepen. Cumulatieve labelruns zijn ontwikkelbewijs, geen vervanging van full of acceptatie-test; testrollen en vaste DB-/poortnamen vereisen exclusiviteit. Historische groepsruns en exacte volledige vergelijking staan in [HARMONIZATION.md](HARMONIZATION.md) en issue #29. De broncontrole vergelijkt check/faalt-aanroepen met de integratiebase. Geen automatisch bewijshergebruik of verwijdering van tests.

### Technische testnaamgeving (D137 voorbereiding)

Nieuwe technische testfuncties, variabelen, helpers en generatoridentifiers Engels conform D137; bestaande namen blijven tot expliciete mapping en compatibiliteitsbeoordeling. Behoud alle historische bewijslabels, test-ID's, bedrijfs-/procescodes, Nederlandse UI-asserties en foutteksten. De lexicale broninventaris (`tools/source_naming_inventory.py`, gerichte `database-catalog-audit`) registreert kandidaat-identifiers, bekende contractnaamovereenkomsten en hashes van kandidaat-bewijslabels. Zij bewijst geen volledige testdekking, taalconformiteit of redundantie; geen automatische testselectie, verwijdering of vrijstelling. Bij daadwerkelijke hernoeming opnieuw relevante testbewijzen inclusief exacte test-ID's en fixture-identiteit vastleggen.
