# CLAUDE.md – werkafspraken voor Claude

Volg [AGENTS.md](AGENTS.md), [WORKFLOW.md](docs/project/WORKFLOW.md) en [TEST-STRATEGY.md](docs/project/TEST-STRATEGY.md).
## Aan het begin van een sessie
1. Lees het blok **Stand** in **`README.md`** (heden), **`ROADMAP.md`** (wat er nog moet), **`DECISIONS.md`** (eerdere besluiten), de **valkuilen** onderaan dit bestand en alleen de bovenste paar versies van **`CHANGELOG.md`**. Lees niet de volledige chatgeschiedenis.
2. Lees daarna alleen de code die je nodig hebt (de rest van `README.md` beschrijft de opbouw).
3. Haal de actuele afgesproken integratie- en taakbranch op; verifieer head/base en relevante CI.
## Tijdens het werk
- **Taal en uitleg:** Nederlands, kort en zonder vakjargon. Alle teksten in de schermen zijn ook Nederlands.
- **"Hoe zou je…" of "nog niet bouwen":** eerst uitleggen en wachten op akkoord.
- **Alleen fictieve gegevens.** Nooit echte fabrieksgegevens, wachtwoorden of tokens in code, tests, logs of commits. Testdata: de vaste fictieve MES-dataset `tools/pakket/testdata.sql`, gemaakt met `tools/testdata/maak.sh` (#151, `docs/mes/TESTDATA.md`).
- **Versies alleen op releaseverzoek** (`MAJOR.MINOR.PATCH`), zie D88:
  - MAJOR als iemand iets moet doen buiten de schermen om: alle pc's tegelijk bijwerken, een database-omzetting met stilstand, opnieuw instellen. Versie 1.0.0 is de start van de pilot met echte data.
  - MINOR voor een nieuwe functie, ook als de database erbij verandert zonder dat iemand iets hoeft te doen.
  - PATCH voor een kleine verbetering of foutoplossing.
  - **Pas bij releasevoorbereiding versie op alle plekken gelijk ophogen** met `tools/zet_versie.sh <versie>` (`VERSIE`, alle `package.json`'s, `api/src/versie.ts`, `gedeeld/versie.ts`).
  - **`CHANGELOG.md`** bijwerken onder `## Unreleased` (roadmappunten in de kop na `·`). Bij releasevoorbereiding deze wijzigingen verplaatsen naar de nieuwe versiekop.
  - **`ROADMAP.md`** in dezelfde commit bijwerken, niet pas aan het eind van de sessie: kopregel (datum en versie), gebouwde punten eruit, de inleiding van de fase en de tijdlijn. Zie "Hoe we deze roadmap bijhouden" onderaan de roadmap. `tests/test_roadmap.sh` moet slagen.
  - Een download of pakket draagt het versienummer in de bestandsnaam (`batch-gui-laptop-0.5.1.zip`).
- **Oudere invoerschermen blijven werken.** Een pc kan offline zijn en een wachtrij hebben uit een oudere versie. Een wijziging aan de API moet die oudere invoer nog accepteren, of het is een MAJOR-versie met de melding "werk alle pc's bij" (D18).
- **Schermen volgen de actuele [visuele ontwerpstandaard](docs/mes/VISUAL-STYLE.md)** met de afwijkingen en woorden uit D50 en D51. Kleuren, afstanden en maten alleen via `gedeeld/tokens.css`; loop de checklist (§13) na bij elk nieuw of gewijzigd scherm.
- **Regels horen in de database**, niet in de schermen (D9).
- Database- en testvoorwaarden: zie de centrale teststrategie en AGENTS.md.
- **Beperkte databasegebruiker** (D24): de applicatie draait als `mes_app`. Heeft een nieuwe functie extra rechten nodig, pas dan `db/rechten.sql` aan; de API-tests draaien met die gebruiker.
- Ga je in tegen een besluit uit `DECISIONS.md`? Zeg dat en vraag het eerst.
- **Elk onderwerp op één plek (D41).** Schrijf iets in het document dat die vraag beantwoordt (zie "Waar vind je wat" in `README.md`) en verwijs er elders naar; neem het niet over. Nieuwe taken, adviezen, open vragen en praktijktests gaan met het volgende vrije nummer in `ROADMAP.md`, in de fase waar ze horen.
- Het `README.md` heet altijd `README.md` (niet `LEESMIJ.md`).
- Pin externe GitHub Actions op een vaste commit-SHA.
## Skills (D40)
Geert heeft in zijn account drie skillpakketten geïnstalleerd. Gebruik ze in dit project als het onderwerp erbij past; laad de skill vóór je aan dat onderdeel begint. Ook hier geldt: **alleen fictieve gegevens**, en de afspraken in dit bestand en `DECISIONS.md` gaan voor.

**Bouwen en controleren (`coding-skills`)** – bij twijfel welke past: `coding-skills:start-here`.
| Situatie in dit project | Skill |
| --- | --- |
| Nieuwe migratie die een bestaande kolom, tabel of API-antwoord verandert (oudere invoerschermen, D18/D23) | `expand-contract`, `hyrums-law` |
| Ploegtijden, zomer-/wintertijd, tijdstempels van offline pc's, verschuiven van testdata | `clocks-and-time` |
| Twee pc's of mensen tegelijk op dezelfde batch, lot of lotvoorstel | `isolation-anomalies` |
| Offline wachtrij, dubbele invoer, taken in PostgreSQL | `database-queues` |
| Meetwaarden, toleranties, gemiddelden, Cpk | `floating-point` |
| Trage analyse of lange lijst (lotpaspoort, afwijkingen, logboek) | `query-plans`, `index-design`, `keyset-pagination` |
| Databasegroei, back-ups, onderhoud op de fabrieksserver | `mvcc-and-bloat`, `connection-pooling` |
| Invoer of bestanden van buiten (scanner, uploads, zoekvelden) | `algorithmic-complexity-attacks`, `unicode-pitfalls` |
| Nieuwe npm-pakketten of GitHub Actions | `dependency-confusion` |
| Tests beoordelen of uitbreiden (regelkaarten, rekenregels) | `mutation-testing`, `metamorphic-testing` |
| Opbouw van de code, wat eerst opruimen | `module-depth`, `connascence`, `code-hotspots`, `cyclomatic-complexity` |

**Analyses en grafieken (`data`)** – bij nieuwe analyses in de portalen en bij het controleren ervan: `data:statistical-analysis` (regelkaarten, trends, uitschieters), `data:sql-queries` en `data:write-query` (PostgreSQL), `data:explore-data` (testdata of later pilotdata bekijken), `data:validate-data` (een analyse controleren vóór Geert hem laat zien). Grafieken in de schermen volgen daarnaast de skill `dataviz`.

**Fabrieksprocessen (`claude-for-manufacturing`)** – als **vakkennis en controlelijst** bij het ontwerpen van functies, niet als koppeling met echte systemen:
| Onderwerp | Skill |
| --- | --- |
| OEE, stilstand, dagrapport (Portaal Productie, ROADMAP #22) | `daily-production-report`, `morning-plant-pulse`, `breakdown-diagnosis` |
| Afwijking, afkeur, oorzaak en corrigerende maatregel (Portaal Kwaliteit) | `ncr-writeup`, `root-cause-capa`, `inspection-to-capa` |
| Grondstofpartij die een probleem veroorzaakt | `supplier-escape-to-alternate-source` |
| Koppeling met Exact of andere systemen (ROADMAP #6) | `custom-connector`, `data-consolidate` |
Let op: deze skills willen vaak connectors (ERP, CMMS, Microsoft 365) of bedrijfsdocumenten. Draai `onboarding` en koppelingen met echte systemen **niet** zonder akkoord van Geert, en gebruik er nooit echte fabrieksgegevens mee in de repository. Offerte- en ontwerpskills (`rfq-to-quote`, `quote-build`, `customer-inquiry-intake`, `supplier-quote-request`, `design-space-explore`, `trade-study-report`) horen niet bij dit project.

## Aan het eind van een sessie (altijd)
1. Het blok **Stand** in **`README.md`** overschrijven met de stand van nu (versie, wat draait waar, laatste testronde). Geen sessielog: de geschiedenis staat in `CHANGELOG.md` (nog niet uitgegeven wijzigingen onder `Unreleased`). Nieuwe valkuilen onderaan dit bestand, opgeloste weghalen.
2. **`ROADMAP.md`**: controleren dat hij bij is (dat hoort al bij elke wijziging, zie hierboven), en nieuwe punten uit het gesprek erbij met het volgende vrije nummer.
3. **`DECISIONS.md`**: een nieuw `D<n>`-besluit voor elke keuze die een volgende sessie moet kennen.
4. De rest van **`README.md`** bijwerken als de opbouw, een scherm of een test verandert.
5. Leg de oplevering vast op de taak-PR volgens WORKFLOW.md.
## Valkuilen voor de volgende sessie
- Historische browserdemo (D99): geen verplichte herbouw, publicatie of compatibiliteitscorrecties meer na wijzigingen.
- Het gedeelde account `operator` pas laten uitzetten als de wachtrijen op de pc's leeg zijn: invoer op een naam zonder recente inlog op die pc weigert de server (D53).
- Links tussen startpagina/portalen en invoerscherm zijn relatief (`../invoer/index.html`). Behoud werkende navigatie in de ondersteunde omgevingen.
- De klasse `bezig` hoort bij tegels op het invoerscherm (stap met werk dat loopt). Een knop die bezig is heet `knop-bezig`; klikken daarop worden tegengehouden. Niet door elkaar halen.
- Een lot bestaat uit batches van één product (D55). Testdata en tests die lots maken, moeten batches van hetzelfde product nemen.
- Een account dat de beheerder (of een test via de API) aanmaakt of een nieuw wachtwoord geeft, heeft een tijdelijk wachtwoord (D61): inloggen geeft dan een token dat alleen `/auth/wachtwoord` mag. In tests eerst het wachtwoord wijzigen, of het account direct in de database zetten. Wandschermaccounts zijn uitgezonderd.
- "Naar Excel" komt uit `tabel()` en wordt door `portaal/src/excelplaats.ts` naar de kopregel van het blok of de pagina verplaatst (D63). Een schermtest zoekt de knop daarom binnen het blok, niet direct boven de tabel.
- Regels voor schermformaten (D64) altijd als `@media screen and (...)`. Een A4 is bij afdrukken ongeveer 800 px breed, dus zonder `screen` gelden de telefoon- en tabletregels ook op papier (de hulp paste toen niet meer op één A4).
- Tijdlijn in `ROADMAP.md` (Mermaid): **geen dubbele punt in een taaknaam**. De eerste `:` scheidt naam en planning; een extra `:` breekt de hele grafiek en GitHub toont dan alleen code. `tests/test_roadmap.sh` vangt dit.
- Keuringsstappen (TK, EK, D73) staan niet in de standaardroute en zijn voor operators verborgen. Een test die door een route van PRD-C loopt, moet ze als Kwaliteit doen of de route zonder keuringen zetten; lijsten met alle stappen tellen er 21.
- Elke tabel uit `tabel()` heeft sorteerknoppen in de koppen en vanaf 6 regels een knop Filteren (D83). De filtervelden ontstaan pas als je Filteren opent; een schermtest die ze gebruikt, klikt eerst op Filteren. Een `getByLabel(...)` op een paginafilter kan na het openen ook een filterveld van de tabel raken: zoek dan binnen `.filters:not(.tabel-filters)`.
- De productkeuze (`#product-keuze`, D82) laat het scherm opnieuw tekenen. Wacht in een test tot het oude vak weg is (`waitForFunction(el => !el.isConnected, oud)`), niet op tekst die er vóór het wisselen ook al stond.
- Keuzelijsten binnen een `<label>` (Process Engineering): de toegankelijke naam bevat ook de gekozen optie ("EquipmentklasseMaak een keuze"). Zoek in schermtests met `getByLabel(/^Equipmentklasse/)`, niet met `exact:true`. Elke receptrevisie heeft een eigen pagina die vanzelf laadt (D208): wacht op `.recipe-nav [data-part='moc']`, kies een onderdeel met `[data-part='…']` en lees `[data-part-view='…']`; na opslaan staat de nieuwe teller in `.recipe-page[data-change-no]`.
- Complexe schaalregels (#142) rekenen in SI-eenheden: iedere eenheid in zo'n regel (invoer én uitvoer) heeft een SI-factor nodig, anders blokkeert de vrijgave. Testfixtures moeten die factoren zelf vastleggen; een materiaal- of middeleigenschap moet dezelfde eenheid hebben als de invoer.
- Control Recipe-fixtures (#121, D128): een instructie met `confirmation_required` blokkeert het afronden van elke stap eronder tot ze per stapregistratie bevestigd is. De job order gaat pas naar `completed`/`cancelled` met een persoonlijk bewijs (`fabriek.execution_proof`) of een batchbesluit; als eigenaar zonder bewijs blijft hij `in_execution`. In `test_regels.py` vereist `execution.record` de fictieve kwalificatie `test_training` (eerder in de suite gezet).
- Route met Control Recipe (D130/L1): een batch met Control Recipe met gekoppelde stappen volgt alleen díe stappen, in procedurevolgorde. Een fixture die een latere productstap wil starten, moet die stap aan een (eventueel facultatieve) receptfase koppelen. Een batch starten als eigenaar vraagt een persoonlijk bewijs (`execution_bind_transaction`). Bestaande functies worden in 0185 met een DO-blok op exacte tekst aangepast; wie die functies later vervangt, neemt de 0185-tekst mee.
- Oude planning en lotvorming (D130/L4, D191): plannerbatches maken geeft 409; lotvoorstellen en `POST /lots` met 4 losse batches bestaan niet meer (alleen een herhaald verzoek van een al vastgelegd lot krijgt het terug, D18). Tests bouwen zulke historie als eigenaar na (`planFixture`, `voorstelFixture`, `legacyLot` in `api/test/api.test.ts`). `plan_batches` en `bewaar_lot_voorstel` kregen in 0186 met een DO-blok een weigerregel bovenaan; wie die functies later vervangt, neemt `PERFORM legacy_planning_retired_guard(...)` mee.
- Recept kopiëren (D152): een nieuwe tabel met receptinhoud (`recipe_version_id`) moet ook in de tabellenlijst van `recipe_duplicate`, met eventuele nieuwe interne verwijzingen in `refs`; anders gaat die inhoud bij een kopie verloren. De databasetest "D152 elke receptinhoudstabel wordt meegekopieerd" vangt dit.
- Verpakkingslijnen in de testdata (`portaal/e2e/lotvorming.mjs`): er zijn er maar drie (V-01 t/m V-03). Een lotstap die open blijft, houdt haar gekozen lijn bezet. Nieuwe scenario's met middelen gaan aan het eind van dat script en kiezen een lijn die op dat moment vrij is; wachten op "Middelen" na een wissel van registratie kan het vorige scherm vinden (ga eerst naar `#/wachtrij`).
- Verouderd tabblad (#174, D174): elk tabblad van het invoerscherm schrijft bij het laden zijn bouwversie in `localStorage` (`batchgui:invoer:bouw:v1`). Een test die die sleutel met een andere versie en een hoger volgnummer vult, maakt het tabblad verouderd: dan verstuurt het niets meer tot `announceBuildForTest()` (herladen). Twee echte tabbladen uit dezelfde Vite-server hebben dezelfde versie.
- Zaken van collega's (#177, D174): staat er in de wachtrij een regel van een ander met een centrale zaak, dan vraagt elke afstemming ook `POST /conflicten/offline-invoer/zaakstatus`. Een schermtest die alle POST-verzoeken telt, telt die mee.
- `tests/test_laptoppakket.sh` laadt het schema van 0186 over het actuele schema in één transactie. Met `max_connections = 30` (pakket) raakt de slottabel vol zodra het schema groeit ("out of shared memory", sinds 0282); die testopbouw start PostgreSQL daarom met `max_locks_per_transaction=256`. Groeit het schema verder, verhoog dan dat getal.
- Verversen van het invoerscherm (D175): een registratie of lijst met niet-verstuurde invoer tekent zichzelf opnieuw zodra alles is verstuurd, behalve als er iets getypt of gekozen is. Een schermtest die daarna klikt, wacht op de status "Open" of op de nieuwe lijst. Een lotstap met lotcontract toont pas velden na bevestiging van de start: wacht op het veld, niet op de kop.
- Een nieuw veld in `/werkvoorraad/:stapcode` voor lots krijgt een eigen naam: oudere invoerschermen lezen `recipe_application_required` bij een lot als blokkade (D18, D175).
- Playwrights `waitForFunction` wacht niet op de uitkomst van een async functie (altijd meteen "waar"). Gebruik in `invoer/e2e/execution-context.mjs` de hulp `waitUntil`.
- Schermeigenaar (D177): elk scherm van het invoerscherm hoort bij wie er was ingelogd toen `route()` het tekende (`claimScreen`). Een test die het token in `localStorage` naar een andere persoon zet en daarna opslaat, moet eerst een scherm openen; anders weigert de opslag.
- Bevestigde handelingen (D178): toets op de persoon (`isSamePerson`), nooit op `token === sessie.token`; een stille `return` na een bevestigd venster is een fout. `voegToe` en de rechtstreekse handelingen vragen ontbrekende bevoegdheden zelf op (`ensureRights`).
- Tekenen na wachten (D180): roep vóór een venster of verzoek `keepScreen()` aan en teken of navigeer daarna alleen als die nog waar is. Anders komt het oude scherm over het nieuwe, en verdwijnt wat daar is getypt. Vóór het eerste wachten, ook als er daarna nog een venster komt; op een registratie tekenen met `redrawKeepingInput`, niet met `teken` (D181). Schermtests hiervoor: `invoer/e2e/leave-screen.mjs`.
- Naam van de handeling (D182): leg `sessie.token` vast vóór het eerste `await` en roep direct vóór een rechtstreeks POST-verzoek `assertStillPerson(token)` aan; geef het token door aan `voegToe`. Anders komt de handeling op naam van wie intussen inlogde.
- Tekenen en melden (D183): `redrawKeepingInput` geeft terug wat niet kon blijven staan; meld dat met `tellOutcome`. Gebruik `notRecordedMessage()` alleen als het verzoek nog niet is verstuurd. Het meldingvenster bevat ook het sluitteken: vergelijk in een schermtest niet met een tekst tot en met het einde.
- Nieuwste bron (D178): zonder verbinding kiest `currentWork` op `requestedAt` tussen lijst en werkpakket. Een schermtest die een oudere of nieuwere bron nodig heeft, regelt dat met de volgorde van ophalen, niet met `issued_at`.
- Batch, order en lot (D188): order en gebied van een batch staan op `job_order` zelf; `work_request_id` mag leeg zijn. Nooit via het lot naar de order van een batch zoeken. Het lot wijzigt alleen via `job_order_assign_lot`; dat telt niet mee in `change_no`.
- Kwaliteitswaarden (D192): een test die een kwaliteitsmeting wijzigt of een tweede waarde vastlegt, doet dat vóór het keuringsbesluit; daarna weigert de database elke weg, ook als eigenaar. Een open dubbele invoer of gemelde tikfout houdt "vrijgegeven" tegen, ook bij een rechtstreekse `UPDATE keuring`.
- Bevestigd werk (#184): `confirmed-work:v1` in de opslag van de pc bewaart wat de server na een eigen start of afronding antwoordde. Een schermproef die een nieuwe start nabootst, wist die sleutel samen met de wachtrij.
- Lotnummers (D189): herken een lot nooit aan `L-`. Gebruik `isBatchNumber`/`isLotNumber` uit `gedeeld/nummers.ts`; de vorm is per product instelbaar. Een lot met uitgegeven nummer krijgt dat nummer, een getypt nummer mag alleen zonder instelling.
- Nieuwe migratie: begin met `SET search_path=fabriek,public;`. De pakketten zetten dat zelf, maar `tests/test_migraties.sh` niet; draai die proef lokaal na elke migratie.
- Schermproeven draaien op de gebouwde schermen (`dist`): eerst `npm run build` in invoer en portaal, anders test je de vorige versie.
- Middelstatus (D196): een middel zonder technische status blokkeert de werkuitgifte en de middelkeuze in een lotstap. Een fixture die een middel aanmaakt, legt ook een status vast (`equipment_technical_status`), tenzij de proef juist over onbekend gaat.
- Rechtstreeks lot (D199): vraag het product van een lot nooit alleen via `batch`; gebruik `lot_scope_products` (rechten, lijsten) of `lot_product`. Een stap hoort bij een lot of een batch volgens de registratie (`batch_id`/`lot_id`), niet volgens `processtap.niveau`. Zo'n lot start niet vóór zijn geplande dag; de generator geeft `planDirectLot` daarom echte tijden mee.
- Stapniveau (D200): `processtap.niveau` is alleen het voorstel uit Beheer. Of een batch een stap zelf doorloopt, zegt `batch_execution_route`; voor een lot `lot_execution_route`. Filter een werklijst of planning nooit op `niveau`.
- Plandag (D201): een batch met een `geplande_dag` in de toekomst start alleen na naar voren halen. Een fixture plant op vandaag, of zet `geplande_dag` als eigenaar terug. De generator doet dat zelf na elke uitgifte (`makeDue` in `kern.ts`).
- Werkpakket (D201): vastgehouden lots staan in `held_lots`, nooit in `lots`; oudere schermen lezen alles in `lots` als startbaar.
- Getalveld (D202): een veld uit `decimalField` toont een komma, maar `value` geeft de tekst met een punt. Lees en vul dus gewoon via `value`; wat er echt staat, lees je in een proef via de setter van `HTMLInputElement.prototype`.
- Vaste balk (D203): naam, Meldingen, Hulp en Afmelden staan in `#topbar` (portalen) en `#balk` (invoerscherm), niet meer in `#menu`. Het menu bevat alleen het gekozen portaal; een proef kiest een ander portaal met een tegel of rechtstreeks adres. "Wachtwoord wijzigen" en "Alle portalen" zitten achter `.account-button`. Balk en menu blijven staan tijdens het laden: wacht op de inhoud van `#scherm`.
- Nieuw scherm (D202): zet de route in `tests/screen-routes.mjs`. `keyboard.mjs` keurt ook teksten af als "1 batches", "3 l", een ruwe computertijd of "werkvrijgave". Gebruik `wordFor` en `readableUnit` uit `gedeeld/notatie.ts`.
- Invulscherm (D204): een rij heeft `data-code`; de code staat niet meer in beeld. Zoek in schermproeven op `.veld[data-code="S1.1"]`. Receptcode, receptfase en lotsamenstelling staan achter `.step-more > summary`; lees ze met `textContent` of klik eerst open. Kwaliteit krijgt een tabel (`.measure-table`) in plaats van `.veld`.
- Stilstand en starten (0307): een fixture die een stap start terwijl er voor die stap een stilstand loopt, krijgt "staat stil". Beëindig de stilstand eerst, of leg een eerdere starttijd vast. Het venster Stilstand melden vraagt nu altijd een oorzaak te kiezen.
- Meldingen van Kwaliteit (0306): `GET /meldingen` maakt eerst de taken aan die nu openstaan; tel in een proef pas daarna.
- Start met verwachting (D177): `expected_attempt` telt alle registraties van die stap voor de batch of het lot, niet de kolom `poging` (die telt soms per receptfase).
- Planning (D206): een order staat in `.order-row`; alleen de gekozen `.order-card` is zichtbaar. Handelingen achter Meer zijn pas zichtbaar na `.more-menu > summary`. Recept en berekeningen bij Bezetting zitten in `.staffing-recipe`. De Weekplanning toont eerst de vorige stand: wacht in een proef op de nieuwe inhoud, niet op de tabel.
- Wachttijd keuring (D205): `meting_te_laat` kan ook horen bij een keuring die nog niet is gestart; `bron_id` is dan `inspection_ready_key`, geen `keuring.id`.
- Meldingen (0310, D207): `beoordeling`, `herbewerking`, `buiten_grens` en `recept_afgewezen` bestaan alleen zolang het werk openstaat, en nooit voor wie de handeling zelf deed. Een proef die zo'n melding verwacht, kijkt vóór het besluit en met een andere persoon.
- Lotpaspoort (D207): de genealogie zit achter de uitklapper Technische gegevens; een proef klapt die eerst open. Een knop in een kolomkop houdt Chrome tegen om de koppen op elke bladzijde te herhalen; op papier staat `.sorteer` daarom op `display: contents`.
- Regelkaart (D207): zoek op `.kop[data-field="S5.1"]`; de kop zelf heet "Temperatuur in stap 5 · product". Tekens in de tekening: `.chart-plot svg.regelkaart`; de legenda gebruikt dezelfde klassen.
- Batchuitvoering (D208): een batch of lot staat in `tr[data-batch]` of `tr[data-lot]`; de stappen staan op `#/productie/uitvoering/<batch>`. Lange cijfertabellen bij Doorlooptijden en Stilstand zitten in een uitklapper: lees ze met `textContent`.
- Beheer en Maintenance (D209): op een regel staat hoogstens de belangrijkste handeling; Uitzetten, Locatie wijzigen, Klasse koppelen en dergelijke zitten achter `.more-menu > summary`. Een formulier van Maintenance staat in `dialog[open]` en blijft open bij een weigering. "Technische gegevens" en "Testaccounts" bij Server zijn ingeklapt.
- Lange lijst (D209): `longList` meet zijn hoogte na het tekenen en onthoudt per adres hoe ver er is geschoven. Zet er niets in dat pas later hoogte krijgt.
- Nieuw onderdeel in een portaal: zet ook de uitleg in `portaal/src/page-about.ts`. Nieuwe hulptekst moet op één A4 passen (`portaal/e2e/hulp.mjs`).
- `/beheer/server` controleert de testaccounts en duurt daardoor een paar seconden; gebruik `?brief=true` als je alleen de waarschuwingen nodig hebt.
- Een pagina die zichzelf later vult, roept `toon()` pas aan als de titel erin staat; anders ontbreekt de knop Uitleg.
## MES-architectuur (D89)
Lees vóór wijzigingen docs/mes/BLUEPRINT.md en de gekoppelde ontwerpen; toets aan de 69 besluiten en ISA-matrix. De actuele overeengekomen integratiebranch is uitgangspunt; PR #1 uitsluitend historische referentie. Nieuwe domeinen Engels, bestaande Nederlandse namen behouden. Werk per beheersbare PR; testverwachtingen vooraf vastleggen, kritische databaseconstraints, historische gegevens niet gokken. Actualiseer normmapping en bewijs per fase. Geen release of merge zonder afgesproken toestemming. ROADMAP is enige takenlijst.
## MES-migratie: bestaande functionaliteit kritisch beoordelen

Werkafspraak met Geert (24 november 2026): D89 en de MES-ontwerpdocumenten zijn leidend. Bestaande functies zijn geen automatisch te behouden scope. Beoordeel per functie of behoud, vereenvoudiging, vervanging of verwijdering beter past. Meld twijfel en gemotiveerde verwijderingsvoorstellen (inclusief impact op gebruikers, gegevens en tests) vóór omvangrijke compatibiliteitsinvesteringen; verwijder bestaande functies alleen na akkoord van Geert. Gewone implementatiewerkzaamheden binnen het verleende mandaat gaan zelfstandig door. Historische productiegegevens en identiteiten blijven beschermd. D92 (accountimport) is het eerste voorbeeld.

Werktempo: voer binnen het bestaande mandaat meerdere opeenvolgende implementatie- en teststappen zelfstandig uit. Stop niet na alleen inventarisatie of voorbereiding. Vraag uitsluitend input bij echte blokkades, inhoudelijke keuzes, functieverwijdering, risico op gegevensverlies of faseacceptatie; geen merge/release/versieverhoging zonder akkoord.
## D97 – Fictieve demo- en testgegevens
Er is nog geen pilot uitgevoerd. Geert geeft toestemming om uitsluitend fictieve gegevens en accounts volledig te vervangen door representatieve MES-fixtures indien dat de basis vereenvoudigt. Geen permanente compatibiliteitslaag uitsluitend voor oude fictieve data. Veilige upgrade- en herstelprocedures voor toekomstige echte gegevens blijven vereist; geen destructieve migratie op onbekende databases. Meld voorstellen voor uitstel van nice-to-haves vóór omvangrijke implementatie.

## D98 en legacy-besluitenreview
ISA-88/95 zijn leidende architectuurkaders; D89 en actuele goedgekeurde MES-besluiten gaan vóór strijdige PoC-besluiten. Raadpleeg reviewregister in DECISIONS.md vóór verdere legacy-integratie. D98: geen zelfstandige ongeplande batchcreatie in definitief MES; werkvrijgave in fase 5/6, geen verdere investering in oude route. Alle herzienings- en uitstelvoorstellen uit het reviewregister zijn goedgekeurd onder D99; volg de fasetoewijzing in ROADMAP.md. PGlite-browserdemo is geen verplichte omgeving meer; geen verdere compatibiliteitsinvestering. Schermaccount en autorisatie blijven basis, uitgebreide wandschermen, rolhulp, feedback en pilotrapportage fase 10; geavanceerde analyses fase 11. Behoud noodzakelijke exports en generieke UI-componenten. Beveilig tijdelijke legacy-routes, maar bouw toekomstige procesmodellen niet dubbel. Geen formele normclaim zonder volledige normtekst en toetsbewijs.
## D110 – Scopefilter voor alle resterende MES-fasen
ISA-88/95 en goedgekeurde MES-architectuur eerst; niet de legacy-featurelijst kopiëren. Noodzakelijke fabrieks-/proces-, veiligheids-, wettelijke, kwaliteits-, integriteits- en migratievereisten passend meenemen. Overige legacywensen eerst in het wishlist-/beoordelingsregister in ROADMAP.md (één centrale takenlijst); geen implementatie of acceptatie-eis zonder beoordeling en expliciet besluit. Strijdige vormen herontwerpen of afwijzen. D99 blijft leidend voor veilige overgang; geen automatische verwijdering van bestaande data/interfaces of uitstel van securitycorrecties. #113: native Process Engineering en gecontroleerde bronvoorbereiding; structurele MBR Excel-import/export W01/W02. Geen specifieke importer zonder echte bronbestanden; fictieve fixtures en migratieplan nu, echte bronvalidatie vóór relevante pilotinzet. Fasevolgorde ongewijzigd.
