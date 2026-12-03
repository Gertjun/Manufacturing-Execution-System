# Fase 6.1 — uitvoeringsregister #32

Baserevisie `e0f095d82be1bcb29a2e0f3e677efa1b52e7e9b4`, tree `0a0a76a89d4722fc4985afb465bfef11e5732bb5`, schema 0207, versie 0.64.0. Integratiebranch `feature/windows-acceptance-4-6`. GitHub-acceptatie van #29 betreft dezelfde tree via #30, met [Tests 47060748653](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/47060748653), 2834 SQL- en 145 API-controles (11 autorisatie), en afzonderlijk catalogus-, diagram-, documentatie- en beleidsbewijs. Zie ook de [onafhankelijke Work-review](https://github.com/Gertjun/Manufacturing-Execution-System/pull/30#issuecomment-7372497807).

## M0 — inventaris

De oorspronkelijke veertien meldingen zijn 01-A, 02-A t/m L en 03-A. De latere meldingen 05-A en 12-A staan apart in hetzelfde register. Historische gefaseerde tests geven bewijs voor de genoemde bron en testscope. Windows-hertest en formele acceptatie van fase 6.1 staan voor iedere rij open. Herkomst is de [praktijkregistratie in #18](https://github.com/Gertjun/Manufacturing-Execution-System/pull/18). Eisen en bestaande regressies zijn vastgelegd in [ACCEPTANCE-CRITERIA.md](../mes/ACCEPTANCE-CRITERIA.md) en [PRAKTIJKTESTS.md](../PRAKTIJKTESTS.md).

| Bevinding | WP | Actieve bron en bewijs | Resterend technisch bewijs of werk |
| --- | --- | --- | --- |
| W46-01-A Orders per product | 6 | `portaal/src/planning/werkvrijgave.ts`, bestaande Planning-e2e | Productfilter met status/zoeken, selectie en werkvrijgave behouden. Test wisselen tussen twee producten. |
| W46-02-A Variabele lotnorm | 6 | Receptrevisie toont eigen norm in `engineering/inhoud.ts`; vaste teksten in `planning/schermen.ts` en kwaliteit | Inventariseer actieve teksten per MES/legacy-context. Toon variabele norm waar geldend en toets meerdere normen. |
| W46-02-B Actuele versus bevroren route | 5 | Migraties 0175–0185 en 0194–0195, bestaande CR-regressies | Bevroren route afdwingen bij lotstart en vervolgstappen na wijziging van de productroute; schermtekst toetsen. |
| W46-02-C Herbruikbare fasen en batch/lot | 5 | 0189–0207, [#21](https://github.com/Gertjun/Manufacturing-Execution-System/issues/21) en [#24](https://github.com/Gertjun/Manufacturing-Execution-System/issues/24) bewijzen interne contracten | Verticale uitvoering en lotprocedure. PS3–PS9–PS3; PS14 op passend niveau; herhaling versus herwerk. |
| W46-02-D Lotgrenzen | 5 | `work_request_lot_preview` en `work_request_form_lot` (0185) | Feitelijke aantallen/massa, vaste versus lineaire norm, negatieve gevallen zonder grondslag. |
| W46-02-E B+ selectorkleur | 6 | Gedeelde portaalstijl en productselector, formaatregressies | Beoordeling in licht/donker en gangbare formaten; wijzig uitsluitend vastgestelde afwijking. |
| W46-02-F Representatieve materialen | 5 | `tools/testdata/genereer.ts`, schema- en datasetvoorcontrole | Representatieve fictieve materiaalrevisies en vereist verbruik aantoonbaar in de keten. |
| W46-02-G Identiteit en materiaalafhankelijkheden | 5 | Bestaande receptformule/revisie, schaalengine, legacy `grondstof_gebruik` | Expliciete mapping per toepassing en eenheden; weigering bij ontbrekende/incompatibele gegevens; behoud werkelijk verbruik. |
| W46-02-H Master Recipe begeleiden | 2/6 | `engineering/{recepten,procedure,inhoud}.ts`, Chrome 46624793604 op 4037543 | Controleer resterende doel-/grenszichtbaarheid, schaaleditor en proefberekening via dezelfde engine. Behoud huidige fase- en parameterkoppeling. |
| W46-02-I Recept als basis | 3 | 0187, actieve duplicatie- en herkomstregressies; Tests 46645862885 | Technisch afgesloten in eerder traject, eindregressie en Windows-hertest inclusief W07-UX07. |
| W46-02-J Beoordelaarsrol duidelijk | 4 | `engineering/{moc-presentatie,beoordelingen}.ts`; Chrome 46651849626 | Gerichte regressie groen; behouden en rolgericht fysiek toetsen. |
| W46-02-K Impact in concepteditor | 4 | `engineering/moc.ts`; Chrome 46651849626 | Gerichte regressie groen; behoud baseline, onderscheid opgegeven/afgeleide impact en fysieke bruikbaarheid. |
| W46-02-L Conceptpreflight | 4 | Persoonlijke release-validation, Chrome 46651849626 | Gerichte regressie groen; behoud status-/tellerguard en serverassert, fysieke controle W46-02.14D/W46-04. |
| W46-03-A Demoautorisatie | 1 | `db/seed_accounts_demo.sql`, `tests/test_regels.py`, `tests/test_laptoppakket.sh`; 46621961862 bewijst herstelpad | Gebruik reguliere gecontroleerde fictieve herstelroute. Hertest pakketupgrade, accounts, scope, idempotentie en behoud WIN-data. |
| W46-05-A Capaciteit per product | 6 | `planning/schermen.ts` bevat verplichte productkeuze; Planning 46625387484 | Behoud keuze en afwijkende dagen, hercontrole bij wijziging. |
| W46-12-A Regelkaarten | 1/6 | `api/src/routes/analyse.ts`, `portaal/src/kwaliteit/schermen.ts`, `portaal/e2e/regelkaarten.mjs` | Scheid proces/equipment en productkeuring volgens rol- en scopebesluit. Toets weigeringen, classificatie, afwezige equipmentcontext, behoud bestaande meetgrenzen. |

| WP | Techniek op baseline | Onafhankelijk bewijs | Formele status |
| --- | --- | --- | --- |
| 1 | Demoherstel en middelengrants aanwezig; SPC-scope open | Bestaande beperkte API, demoherstel en security; SPC-splitsing open | Fysiek en fase open |
| 2 | Fase-/veldkoppeling en feedback aanwezig; rest UX beoordelen | Gerichte Engineering-regressie | Fysiek en fase open |
| 3 | Duplicatie technisch afgesloten | Tests 46645862885 | Fysiek en fase open |
| 4 | MOC-delen technisch aanwezig | Chrome 46651849626 | Fysiek en fase open |
| 5 | WP5.0 generator/preflight, WP5.1 ontwerp, WP5.2a poort en 0203–0207 interne bouwstenen aanwezig; verticale keten/lot/materialen open | #21/#24 deelbewijs en #30-baseline | #21/#24 afgebakend geaccepteerd; WP5 als geheel open |
| 6 | Capaciteitselectie aanwezig; overige open rijen hierboven | Planning 46625387484; open regressies | Fysiek en fase open |
| 7 | Voorinventaris #29 en D137-review aanwezig | Catalogus op 0207; geen actueel ontwerp- of migratiebewijs | Concrete mapping en migratiegoedkeuring open |

## Volgorde, toetsing en weging

Gewichten gelden voor het resterende mastertraject. Ze weerspiegelen ketenomvang, integratierisico en bewijsinspanning. Een mijlpaal telt technisch mee wanneer de afgebakende bronwijziging en benodigde lokale verificatie gereed zijn. Houd onafhankelijke validatie afzonderlijk bij per relevant pakket en geef formele acceptatie alleen na registratie van opdrachtgeverakkoord. Baselinebewijs telt als voorgeschiedenis.

| M | Gewicht | Zijde van de keten en uitgangscriteria |
| --- | ---: | --- |
| M0 | 5% | Baseline, bevindingen en prioriteit autorisatie, inventaris, plan en hervatcontext. |
| M1 | 25% | Doorloop de [call-site-matrix](../mes/WP5-ATTEMPT-CALL-SITES.md) opnieuw op 0207. Bepaal per schrijver en lezer de actuele CR-revisie, logische toepassing, snapshot, registratie en geldige poging. SQL/HTTP/UI/IndexedDB en papier/lot/legacy. Test status, kwaliteit, herwerk, gelijke of onbekende tijden, foreign/stale identiteit, lockvolgorde, rollback, idempotentie en dubbele replay. |
| M2 | 12% | Lot uit work request, verenigbare bevroren revisies, batch-/lottoepassing, aantal/massa en vaste/lineaire grenzen. Negatieve gevallen voor dubbele/onvoltooide batches, ontbrekende grondslag en incompatibele routes. |
| M3 | 10% | Fictieve fixture via normale MES-API, expliciete materiaal- en eenheidmapping, toepassingsvereisten en behoud van verbruiksidentiteit. |
| M4 | 8% | Samenhangende SQL/API/Chrome/offline, kwaliteit, planning en lot. Regeneratie, schema_preflight en gecontroleerd 0186-upgradebewijs. Lokale en onafhankelijke gerichte validatie bundelen volgens de centrale strategie. |
| M5 | 12% | Open UX en DOC6, inclusief roltoegang SPC en bevindingenmatrix. Chrome voor rolpaden en formaatmatrix bij gedeelde CSS/navigatie. |
| M6 | 12% | Actuele inventaris en concreet WP7.3-ontwerp volgens #28 en D137, inclusief afhankelijkheden, duurzame contracten, audit, ACL en herstel. Leg exact head/tree voor aan opdrachtgever. |
| M7 | 9% | Uitsluitend na expliciete WP7.3-goedkeuring. Migraties plus semantische, security-, offline-, audit- en herstelregressie en herinventaris. |
| M8 | 7% | Onafhankelijke integrale T3 op definitieve head/base/tree, technisch eindrapport en Windows-kandidaatvoorbereiding met echte 0186-upgrade en provenance. |

M1–M3 volgen [WP5-ontwerp](../mes/WP5-ROUTE-LOT-MATERIAL.md) en [ISA-conformiteitskader](../mes/ISA-CONFORMANCE.md). Versiebeheer, fixtures, centrale teststrategie en D135/D136 gelden bij iedere wijziging. M1 begint bij de grens van 0207: reconcilieer de definitiegebaseerde lezers met de bestaande exacte SQL-contracten en sluit de selectie- en replayketen op die contracten aan. Behoud 0188 en 0201. Bij een keuze die deze poorten raakt, leg de exacte benodigde ontwerpbeslissing en bewijsgrens vast en werk veilig door aan onafhankelijke onderdelen. WP7.4 start pas na formeel akkoord op het concrete WP7.3-ontwerp. W46-hervatting en iedere merge, release of publicatie vereisen separate toestemming.

## Hervatten

Verifieer de integratieref, eigen remote head, tree, CI en afwezigheid van andere schrijvers. Lees de huidige concept-PR en #32-commentaren. Actualiseer dit register met de exacte M1-aanroepers per risico voordat uitvoeringsinterfaces veranderen. Begin met een geïsoleerde fictieve PS3–PS9–PS3-keten die de bestaande interne contracten gebruikt en de uitgaande poorten behoudt. Voeg gerichte SQL/API-regressies toe vóór gebundelde CI. Gebruik de bestaande lokale PostgreSQL 18-, Node 22/26- en Python-installaties nadat hun versies zijn gecontroleerd. De enige taakbranch is `codex/phase-6-1-completion`.

## Lokaal bewijs M0

Op de geverifieerde baseline slaagt `python3 tools/schema_preflight.py` voor 0207. `python3 tools/generate_schema.py --check` bevestigt byte-identiteit; schema-generator 6/6, preflight-unittests 5/5, roadmap 0.64.0 en diffcontrole groen. Cumulatieve `tests/test_regels.py <test-dsn> --group db-authorization` op een nieuw fictief cluster met uitsluitend een Unix-socket: 305/305 in 12,797 s (PostgreSQL 18.6, Python 3.12.14, psycopg 3.3.9). Twee voorbereidende starts stopten vóór de suite door respectievelijk ontbrekende `createdb` en een ontbrekende `psql` op PATH. De werkende opdracht gebruikt de bestaande PostgreSQL 18-clientwrapper. Lokale volledige SQL/API/Chrome, upgrade en Windows nog open. Voor M0 wordt bestaand onafhankelijk baselinebewijs aangehaald; er is geen nieuwe onafhankelijke functionele run gestart.

Voortgang #32 na M0: technisch 5% volgens bovenstaande gewichten, onafhankelijke validatie van nieuwe mijlpalen 0%, formele faseacceptatie 0%. De M0-diff bevat dit register en wijzigt geen applicatie- of testsuitegedrag.

## M1 — eerste deelcheckpoint

`invoer/src/werkpakket.ts` onderscheidt binnen een bekende CR-revisie een ontbrekende toepassingsprojectie (onder 0201 onder meer bij een herhaalde stapdefinitie) en expliciet lotniveau van de oude compatibiliteitsvorm. De normale batchstart weigert de eerste twee vóór wachtrijopslag. `invoer/e2e/offline-rechten.mjs` bewijst beide weigeringen en behoudt de bestaande compatibiliteits- en replayasserties. Het harmonisatieregister bevat dit nieuwe uitvoeringsdocument.

`npm run build` en `node --import <lokale Chromium-launcher> e2e/offline-rechten.mjs` lokaal groen op Node 22.23.5 en 26.13.1 (beide 52/52) met Chromium 156.0.8078.79; Node 22 circa 1,2 s build en 2,1 s browsercontrole. Lokaal Chromium en geïsoleerde browserfixture leveren ontwikkelbewijs. Gebundelde onafhankelijke CI volgt wanneer meer van de verticale keten aantoonbaar beschikbaar is.

M1 blijft open. Volgende stap: geef de exacte snapshot- en logische toepassingsidentiteit door aan de registratieprojectie en werkvoorraad. Houd de gevraagde start-ID's voor replay apart van de snapshot die na startbaseline werkelijk voor registratie geldt. Toets daarna dat de selectie, lokale projectie en serverregistratie dezelfde toepassing gebruiken. Behandel codegebaseerd herwerk, papier en lot afzonderlijk en behoud uitsluitend eenduidige legacycompatibiliteit. Rond de audit van overige lezers (certificaat/lotpaspoort, planning, kwaliteit) en schrijvers op 0207 af. De voortgang blijft 5% technisch volgens de mijlpaalmethode.

## M1 — exacte registratie, voortgang en pakketselectie

Migratie 0208 projecteert de revisie, snapshot en logische toepassing van vastgelegde batchregistraties, inclusief de bestaande poging via de registratie. De API houdt deze uitvoeringsidentiteit apart van de aangevraagde snapshot in het 0199-replaybewijs. De joborderprojectie gebruikt de voortgang van 0207, inclusief kwaliteitsblokkade en downstream-herwerkinvalidatie. De lijsten voor Kwaliteit tonen de bevroren receptfase; het keuringsbesluit behoudt de registratie-ID als sleutel.

Pakketversie 2 vereist een volledige toepassing, ook bij eenduidig herwerk. Compatibele V1-invoer blijft eenduidig. Een expliciete null of onvolledige identiteit in de bestaande wachtrij blijft met originele payload voor beoordeling bewaard; afhankelijke invoer wordt niet doorgestuurd. De afbakening per ingang staat in [WP5-ATTEMPT-CALL-SITES.md](../mes/WP5-ATTEMPT-CALL-SITES.md).

Volgend werk binnen M1 omvat het exacte autoritatieve selectiecontract voor codegebaseerde werkvoorraad, herwerkopdracht en papieren nalevering, plus de lezers voor lotpaspoort en certificaat. Implementeer en toets deze contracten met behoud van 0188 en 0201. Pas daarna de WP5.3-lotprocedure en bewijsgrenzen toe.

De werkvoorraad markeert batches waarvoor een persoonlijk werkpakket nodig is. Startknop en scanner delen de controle vóór wachtrijopslag. Herwerkaanbod voor batches leest de batchroute. Papieren nalevering en herwerkopdracht weigeren expliciete ID’s die hun huidige opdrachtcontract anders zou negeren. Lotpaspoortdetails kiezen op exacte registratie-ID indien die wordt meegestuurd en weigeren een meervoudige tekstmatch. De huidige paspoortlijst geeft het exacte ID nog niet door.

Ontwikkelbewijs 0208: schema-generatoridentiteit en migratie-equivalentie door 0208 groen. Node 26.13.1 API 145/145 op de eerdere 0208-kandidaat (380,8 s bij gelijktijdige fictieve datageneratie). Gerichte API-regressie 19/19 op de uitgebreidere kandidaat met werkvoorraadmarker (49,9 s). Invoer- en portaalbuilds groen op Node 22.23.5 en 26.13.1. Lokale Chromium-regressie blijft beperkt tot browser- en IndexedDB-bewijs. Voer de volledige SQL-stabilisatiestaart uit zodra de 90-daagse dataset opnieuw is gegenereerd en de preflight voor 0208 slaagt. Onafhankelijke CI volgt op een gebundelde, voorcontroleerbare tree. M1 blijft open. Gewogen technisch 5%, onafhankelijke validatie van nieuwe mijlpalen 0%, formele faseacceptatie 0%.

De 90-daagse dataset is echt opnieuw opgebouwd met `tools/testdata/maak.sh` op geïsoleerde PostgreSQL 18.6 en Node 26.13.1. Duur 12m10s, 12/12 verplichte scenario’s, 544 batches, 8049 stappen en 134 lots in de simulator. `python3 tools/schema_preflight.py` slaagt voor 0208. De meest recente gerichte API-test (inclusief papier en exacte paspoortdetails) slaagt 19/19 in 26,6 s. De volledige lokale SQL-suite is daarna gestart op een aparte fictieve database.

Onafhankelijke Node 22-compatibiliteit was groen op 0208-head `6266736a5764bc8d742cb543a9511d711de69fb4`, tree `3b7021ca3c26a890e7465b891fe6453e2b2225ee`, met daadwerkelijk uitgevoerde builds, browser- en offlinecontroles. De SQL-baseline, Node 26-acceptatiesuite en fysieke praktijkcontrole vallen buiten dit bewijs. [CI 47077114714](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/47077114714/job/144151343000)

0209 koppelt de paspoortlijst rechtstreeks aan de registratie-ID en gebruikt die bij het openen van een meting. Eenduidige papieren batchnalevering met vastgelegd batchniveau registreert de exacte toepassing onder batch-, job- en CR-slot. Historisch onbekend uitvoeringsniveau behoudt de getoetste compatibiliteitsroute. De transcribent blijft de geautoriseerde actor, de oorspronkelijke operator blijft papieren herkomst. Herhaalde routes blijven gesloten. De gerichte API-test voor papier, registratie-identiteit en paspoort slaagt 14/14 in 28,7 s na correctie van de testfixture (die aanvankelijk historisch onbekend uitvoeringsniveau gebruikte). Migratie-equivalentie door 0209 is groen. Regeneratie van de 90-daagse dataset op 0209 en actuele SQL-regressie zijn nog vereist voor beoordeling van deze tree.

De 0209-dataset is via de officiële generator opnieuw gemaakt met 12/12 verplichte scenario’s. 0210 voegt een onveranderlijke koppeling toe van herwerkopdracht naar exacte snapshot en bronregistratie. Voor eenduidige vrijgegeven batchuitvoering loopt de keuze via de persoonlijk geautoriseerde API, portaalkeuze en persoonlijke wachtwoordbevestiging. Start verbruikt alleen de bijpassende opdracht op dezelfde toepassingsidentiteit. Bij een veranderde revisie moet de leiding de oude opdracht intrekken en een actuele opdracht bevestigen. Historische batch- en lotopdrachten blijven via hun compatibiliteitsroute beschikbaar.

Het interne fictieve traject PS1–PS2–PS1 is transactioneel beproefd. De tweede PS1 kon de opdracht voor de eerste niet verbruiken. Start van de eerste maakte de beide vervolgfasen opnieuw noodzakelijk; daarna ontstonden drie afzonderlijke tweede pogingen. De fixture rondde in die gerichte proef stappen als eigenaar af en rolde alles terug. De volledige SQL-regressie bevat aanvullend PS3–PS9–PS3 via de echte bestaande afrondingsfuncties. Deze interne reworkproef verleent geen runtimevrijgave. 0188 en 0201 blijven actief.

Gerichte API op 0210 slaagt 17/17 in 22,4 s, inclusief legacy lot en herwerk, papieren bron, exacte herwerkkeuze, weigering van null, onvolledige of vreemde bronidentiteit en persoonlijke autorisatie. De certificaatconceptroute vraagt om eenduidig toepassingsbewijs waar gemeten batchrecords verschillende of deels onbekende toepassingen bevatten. Bestaande uitgegeven verklaringen behouden hun vastgelegde inhoud. Een specifieke toewijzing van certificaatkenmerken voor toekomstige productie met herhaalde toepassingen blijft open. Schemabron en migratie-equivalentie door 0210 slagen. De 90-daagse datasetregeneratie op 0210 loopt. Samenhangend SQL- en onafhankelijk bewijs op 0210 blijft vereist.

De herhaalde 0208 SQL-run passeerde de gecorrigeerde herwerkfixture en bracht één compatibiliteitsregressie aan het licht: voor een historische binding met niveau `NULL` toonde de joborder een aantoonbaar afgeronde fase als open. 0211 gebruikt alleen de bestaande exacte registratielink om de historische voortgang te tonen. Het historische niveau blijft `NULL` en is geen startbewijs. Een geïsoleerde gerichte test bewees dat de historische voltooiingsstatus met exacte laatste poging zichtbaar blijft. De bestaande F6-121-B01-assertie blijft behouden voor de volledige herrun.

## Voorbereiding M2 — bevroren lotroute

0212 zorgt dat reeds gevormde MES-lots hun vastgelegde lotroute volgen bij werkvoorraad, start, herwerk en gereedmelding na afronding of keuring. Lots zonder Lot-Control Recipe behouden de bestaande productroute. Ontbrekende of dubbele stapcodes in de bevroren route leveren geen uitvoerbare route op. Een geïsoleerde proef wijzigde de actuele productroute van een gevormd fictief lot en bewees dat de oorspronkelijke vervolgstap zowel in de werkvoorraad verscheen als via een persoonlijke start kon worden geregistreerd. De SQL-regressie legt deze proef ook vast.

M2 blijft open voor keuze en compatibiliteit van de procedure bij lotvorming, expliciete lottoepassingen zoals PS14 en vaste of lineaire grenzen met bewezen massa- of aantalgrondslag. M1-validatie blijft open. De afzonderlijke generatiepoging voor 0210 is gestopt voordat een dump werd geschreven. De lokale generatie wordt gebundeld voor 0212, inclusief de 0211-compatibiliteitscorrectie. Op dit checkpoint staat de vaste dump nog op 0209.

### 0212 — datasetregeneratie na overdracht aan Chat

[Generatie 47088523293](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/47088523293), job 144190965368, bronhead `ffc5fa5e90d912372476c671b290f217306dd723`, ouder `0f577cac6c11e703ec5f5b5f63ebbc4a04a3de4d` met tree `9d70fab7105318711eaba613d8b34e5875df8dc8`. Officiële generator en 90-daagse dataset via PostgreSQL 18.7, Node 22; 641 s, 12/12 verplichte scenario's, 544 batches, 8049 stappen, 134 lots, 47 herbewerkingen. Schemavoorcontrole 0212 groen. SHA-256 schema `0be03c869f45bf915cf3b1ddc0fa1dfc5aacc722fca8bfa2c7ffda45f3b8559e`, dataset `5a2e4eb0a24b7314fad971cdfd16b1645ccfb1a247a61bde4ebf0bdbd40ad5c0` volgens werkelijke runnerlog. Afgeleide DATABASE.md (151 tabellen, 375 verbanden) gegenereerd. Botcommit `67b28d1bb5f5718cb3cc82219d8fbd7c2480f118`, tree `392647a9c573b0d37ebacf1670294bc4bfd701ba`, uitsluitend dump en DATABASE.md gewijzigd; schema identiek. Tijdelijke workflow verwijderd in deze checkpointcommit. Dit is generatiebewijs, geen volledige regressie of acceptatie. Volgende stap: database-baseline met volledige SQL-stabilisatiestaart, API, security en beheer/upgrade; expliciet F6-121-B01 en 0208–0212 toetsen. 0188 en 0201 blijven actief. M1-validatie en M2 open; technisch 5%, onafhankelijke validatie volledige nieuwe mijlpalen 0%, formele faseacceptatie 0%.
