# CLAUDE.md – werkafspraken voor Claude

Dit zijn de afspraken uit Geerts andere projecten (Vaste Lasten, Cryptotracker, PWA-Core en de andere apps), aangepast aan dit fabrieksplatform. Bij twijfel gaan de besluiten in `DECISIONS.md` voor.

## Aan het begin van een sessie
1. Lees het blok **Stand** in **`README.md`** (heden), **`ROADMAP.md`** (wat er nog moet), **`DECISIONS.md`** (eerdere besluiten), de **valkuilen** onderaan dit bestand en alleen de bovenste paar versies van **`CHANGELOG.md`**. Lees niet de volledige chatgeschiedenis.
2. Lees daarna alleen de code die je nodig hebt (de rest van `README.md` beschrijft de opbouw).
3. Koppel de GitHub-repository `Gertjun/Manufacturing-Execution-System` met schrijfrechten en haal de laatste versie op (`git fetch origin main`). Kijk of de laatste testrun op GitHub groen is.

## Tijdens het werk
- **D119 / fase 6:** fasen 4 en 5 technisch geaccepteerd en gemerged (fase 5: merge `b44f097`, schema 0170). Fase 6 op eigen branch en concept-PR; verplichte punten in ROADMAP #120 en #148 (R-F5-01 opgelost in 0171, D123). Afzonderlijke technische faseacceptatie behouden. Alleen Windows-praktijkacceptatie fasen 4–6 gecombineerd na fase 6. Geen nieuwe release zonder expliciete toestemming. Zie actuele ROADMAP en ACCEPTANCE-CRITERIA.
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
- **Schermen volgen de UI/UX-richtlijnen** (`ui-ux-richtlijnen.md` in het Claude-project) met de afwijkingen en woorden uit D50 en D51. Kleuren, afstanden en maten alleen via `gedeeld/tokens.css`; loop de checklist (§13) na bij elk nieuw of gewijzigd scherm.
- **Regels horen in de database**, niet in de schermen (D9).
- **Databasewijziging = migratie** (D23): nieuw bestand `db/migraties/NNNN_naam.sql`, dezelfde wijziging in `db/schema.sql` plus de regel in `schema_versie`, en `tests/test_migraties.sh` moet slagen. Afgeleide databasedocumentatie mag tijdens conceptontwikkeling achterlopen (D115-aanvulling); uiterlijk vóór faseacceptatie opnieuw genereren (`python3 tools/schema_plaatje.py "host=localhost user=postgres"`, D84) en `tests/test_schema_plaatje.sh` laten slagen. Migraties nooit achteraf aanpassen.
- **Beperkte databasegebruiker** (D24): de applicatie draait als `mes_app`. Heeft een nieuwe functie extra rechten nodig, pas dan `db/rechten.sql` aan; de API-tests draaien met die gebruiker.
- **Uitsluitend documentatie (D87):** met toestemming van Geert mogen zuiver tekstuele wijzigingen direct naar main, zonder software-PR, versieverhoging, release of softwaretests. Alleen de expliciete lijst in `.github/workflows/tests.yml` valt onder deze uitzondering. ROADMAP/CHANGELOG: controleer `tests/test_roadmap.sh` en de versie-koppen vooraf; voeg geen nieuwe versiekop toe zonder software-PR. Voor `docs/DATABASE.md` is `tests/test_schema_plaatje.sh` verplicht. GitHub draait voor deze gekoppelde documenten alleen de relevante documentatiecontrole; gewone tekstcorrecties starten geen workflow. Bij gemengde wijzigingen of twijfel geldt de normale PR-procedure.
- **Testen en acceptatie via PR:** werk op een branch. Draai tijdens ontwikkeling lokaal de relevante tests en laat Node 22 automatisch controleren bij normale PR-wijzigingen; bij concept-PRs alleen op verzoek via `compatibiliteit-test` of `acceptatie-test` (D90). Bundel wijzigingen; start de volledige Node 26-suite pas wanneer de PR inhoudelijk gereed is, door het label `acceptatie-test` toe te voegen (bij herhaling eerst verwijderen). Controleer in Actions dat de acceptatierun geslaagd is voor de actuele PR-head én actuele base; een overgeslagen job is geen acceptatie. Na iedere nieuwe commit of basewijziging opnieuw accepteren. Geert voert de merge uit. PR-head moet de actuele base bevatten. Op main worden beide suites alleen opnieuw gedraaid wanneer bewijs voor exact dezelfde git-tree ontbreekt. Releases uitsluitend op expliciet verzoek (D88). GitHub Free op deze privérepo dwingt de mergevoorwaarde niet technisch af. Relevante lokale database-, API- en schermtests blijven verplicht waar de wijziging die onderdelen raakt. Geen tests uitschakelen of verwachtingen versoepelen om CI groen te maken.
- **Documentatie-CI:** gewone wijzigingen controleren roadmap, changelog, diagrambronnen en SVG-links. In concept-PRs wordt de automatische PostgreSQL-documentatievergelijking uitgesteld; op main en niet-concept-PRs blijft zij actief bij relevante wijzigingen. SQL-schema-equivalentie, security en integriteitsregressies blijven bij iedere relevante wijziging verplicht; de gerichte PostgreSQL-test blijft daarvoor beschikbaar. Gebruik `diagramcontrole` voor een gerichte review en `acceptatie-test` voor de volledige controle bij faseafronding. Verifieer de afzonderlijke workflow Diagramcontrole op de actuele PR-head. Bundel gewijzigde SVG’s vóór technische acceptatie en verwijder het gekozen label eerst wanneer een nieuwe run nodig is.
- **Foutanalyse en zuinig testen:** onderzoek eerst de grondoorzaak, lees bij herhaling de workflowhistorie en onderscheid applicatie-, testontwerp- en omgevingsfouten. Test gericht, bundel oplossingen en start pas daarna opnieuw de volledige acceptatietest. Controleer ook workflow-syntaxis en uitvoerbaarheidsmarkeringen van gewijzigde scripts. GitHub Actions-minuten zijn beperkt.
- **Groen op GitHub is niet alles.** De automatische tests bewijzen niet dat offline werken, een echte Windows-pc of het netwerk in de fabriek werkt. Noem praktijktests die niet zijn uitgevoerd altijd expliciet.
- **Release-tags worden nooit achteraf gewijzigd.** Alleen na expliciet releaseverzoek: versie voorbereiden via PR, beide suites op die inhoud laten slagen, mergen en Release handmatig starten met de exacte versie. Release controleert main en testbewijs en bouwt alleen het bijbehorende Windows-pakket. Geen automatische backfill. Bij een fout geen tag verplaatsen; herstel uitsluitend volgens de releaseafspraken.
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
5. **Projectdocument** in het Claude-project (`claude/architectuur-en-besluiten.md`): alleen de samenvatting en de links bijwerken. Het Whiteboard en de rapporten op claude.ai zijn momentopnamen: niet bijwerken.
6. Bij software/CI: push naar de PR-branch, controleer Node 22 en vraag pas bij gereedheid acceptatie aan; Geert merget na geslaagde Node 26. Bij uitsluitend toegestane documentatie: volg D87 en push alleen na toestemming rechtstreeks naar main.

## Valkuilen voor de volgende sessie
- `tools/pakket/testdata.sql` opnieuw maken: `schema_versie`, `onderhoud_log` en `inlogpoging` niet meenemen in de dump (zie README, "Testdata").
- De schermtests in Chrome draaien op GitHub (`tests/test_schermen.sh`, ongeveer 4 minuten). Een losse portaaltest vraagt verse testdata; beheer, planning en sjabloon zetten zelf hun database klaar.
- Historische browserdemo (D99): geen verplichte herbouw, publicatie of compatibiliteitscorrecties meer na wijzigingen.
- Historische demo-instructies zijn geen actuele ontwikkel- of acceptatie-eisen.
- Het gedeelde account `operator` pas laten uitzetten als de wachtrijen op de pc's leeg zijn: invoer op een naam zonder recente inlog op die pc weigert de server (D53).
- Links tussen startpagina/portalen en invoerscherm zijn relatief (`../invoer/index.html`). Behoud werkende navigatie in de ondersteunde omgevingen.
- De klasse `bezig` hoort bij tegels op het invoerscherm (stap met werk dat loopt). Een knop die bezig is heet `knop-bezig`; klikken daarop worden tegengehouden. Niet door elkaar halen.
- Een lot en een lotvoorstel bestaan uit batches van één product (D55). Testdata en tests die lots maken, moeten batches van hetzelfde product nemen.
- Een account dat de beheerder (of een test via de API) aanmaakt of een nieuw wachtwoord geeft, heeft een tijdelijk wachtwoord (D61): inloggen geeft dan een token dat alleen `/auth/wachtwoord` mag. In tests eerst het wachtwoord wijzigen, of het account direct in de database zetten. Wandschermaccounts zijn uitgezonderd.
- Nieuwe schermtests: geef de browsercontext `timezoneId: "Europe/Amsterdam"` mee (zoals de bestaande). Anders faalt een test rond middernacht op GitHub, waar Chrome in UTC draait.
- "Naar Excel" komt uit `tabel()` en wordt door `portaal/src/excelplaats.ts` naar de kopregel van het blok of de pagina verplaatst (D63). Een schermtest zoekt de knop daarom binnen het blok, niet direct boven de tabel.
- Regels voor schermformaten (D64) altijd als `@media screen and (...)`. Een A4 is bij afdrukken ongeveer 800 px breed, dus zonder `screen` gelden de telefoon- en tabletregels ook op papier (de hulp paste toen niet meer op één A4).
- Nieuw scherm in de portalen of het invoerscherm: zet de route erbij in `portaal/e2e/formaten.mjs`, zodat hij in zes formaten wordt getest.
- Tijdlijn in `ROADMAP.md` (Mermaid): **geen dubbele punt in een taaknaam**. De eerste `:` scheidt naam en planning; een extra `:` breekt de hele grafiek en GitHub toont dan alleen code. `tests/test_roadmap.sh` vangt dit.
- Een scherm toont zijn kop al tijdens het laden (`toon(kop(...), laden())`). Wacht in een schermtest daarom op de inhoud (een tegel, een rij, een lijst), niet alleen op de kop; anders telt de test een leeg scherm.
- Keuringsstappen (TK, EK, D73) staan niet in de standaardroute en zijn voor operators verborgen. Een test die door een route van PRD-C loopt, moet ze als Kwaliteit doen of de route zonder keuringen zetten; lijsten met alle stappen tellen er 21.
- Elke tabel uit `tabel()` heeft sorteerknoppen in de koppen en vanaf 6 regels een knop Filteren (D83). De filtervelden ontstaan pas als je Filteren opent; een schermtest die ze gebruikt, klikt eerst op Filteren. Een `getByLabel(...)` op een paginafilter kan na het openen ook een filterveld van de tabel raken: zoek dan binnen `.filters:not(.tabel-filters)`.
- De productkeuze (`#product-keuze`, D82) laat het scherm opnieuw tekenen. Wacht in een test tot het oude vak weg is (`waitForFunction(el => !el.isConnected, oud)`), niet op tekst die er vóór het wisselen ook al stond.
- Keuzelijsten binnen een `<label>` (Process Engineering): de toegankelijke naam bevat ook de gekozen optie ("EquipmentklasseMaak een keuze"). Zoek in schermtests met `getByLabel(/^Equipmentklasse/)`, niet met `exact:true`. De receptinhoud van een revisie laadt pas na de knop "Receptinhoud laden / vernieuwen".
- Complexe schaalregels (#142) rekenen in SI-eenheden: iedere eenheid in zo'n regel (invoer én uitvoer) heeft een SI-factor nodig, anders blokkeert de vrijgave. Testfixtures moeten die factoren zelf vastleggen; een materiaal- of middeleigenschap moet dezelfde eenheid hebben als de invoer.
- Control Recipe-fixtures (#121, D128): een instructie met `confirmation_required` blokkeert het afronden van elke stap eronder tot ze per stapregistratie bevestigd is. De job order gaat pas naar `completed`/`cancelled` met een persoonlijk bewijs (`fabriek.execution_proof`) of een batchbesluit; als eigenaar zonder bewijs blijft hij `in_execution`. In `test_regels.py` vereist `execution.record` de fictieve kwalificatie `test_training` (eerder in de suite gezet).
- Route met Control Recipe (D130/L1): een batch met Control Recipe met gekoppelde stappen volgt alleen díe stappen, in procedurevolgorde. Een fixture die een latere productstap wil starten, moet die stap aan een (eventueel facultatieve) receptfase koppelen. Een batch starten als eigenaar vraagt een persoonlijk bewijs (`execution_bind_transaction`). Bestaande functies worden in 0185 met een DO-blok op exacte tekst aangepast; wie die functies later vervangt, neemt de 0185-tekst mee.
- Batches plannen en lotvoorstellen zijn dicht (D130/L4, 0186): via API of scherm geeft het 409. Tests die bestaande dagplanning nodig hebben, maken plannerbatches en lotvoorstellen als eigenaar (`planFixture`/`voorstelFixture` in `api/test/api.test.ts`, `planFixture` in `portaal/e2e/planning.mjs`). `plan_batches` en `bewaar_lot_voorstel` kregen in 0186 met een DO-blok een weigerregel bovenaan; wie die functies later vervangt, neemt `PERFORM legacy_planning_retired_guard(...)` mee.
- API-tests lokaal: zet `TEST_APP_DATABASE_URL` in dezelfde shellopdracht als `npm test` (de shell onthoudt niets tussen opdrachten). Zonder die variabele (of gelijk aan `TEST_DATABASE_URL`) stopt de test meteen (#153).
- Schermtests en databasetests kunnen ook zonder Docker of Codespace in de Claude-werkruimte draaien: lokale PostgreSQL 16 (`/usr/lib/postgresql/16/bin`), Chrome in `/usr/bin/google-chrome` en `tests/test_schermen.sh <selectie>`. Dat is ontwikkelbewijs; CI gebruikt PostgreSQL 18 en blijft leidend. Voor `tests/test_historische_upgrade.sh` eerst de daarin genoemde basiscommits ophalen (`git fetch --depth=1 origin <sha>`).

## MES-architectuur (D89)
Lees vóór wijzigingen docs/mes/BLUEPRINT.md en de gekoppelde ontwerpen; toets aan de 69 besluiten en ISA-matrix. Main is uitgangspunt, PR #1 uitsluitend referentie. Nieuwe domeinen Engels, bestaande Nederlandse namen behouden. Werk per beheersbare PR; testverwachtingen vooraf vastleggen, kritische databaseconstraints, historische gegevens niet gokken. Actualiseer normmapping en bewijs per fase. Geen release of merge zonder afgesproken toestemming. ROADMAP is enige takenlijst.

De acht expliciete MES-ontwerpbestanden in docs/mes vallen eveneens onder D87; geen wildcard voor uitvoerbare bestanden. Bij wijziging ROADMAP/CHANGELOG blijft de gerichte documentatiecontrole vereist.

## D90 – Faseacceptatie
Werk in één concept-PR per fase met logische commits. Draai relevante lokale tests; vraag Node 22 selectief via `compatibiliteit-test` aan. Bij gereedheid `acceptatie-test` (beide suites op exacte head/base), labels bij herhaling eerst verwijderen. Conceptstatus is geen acceptatiebewijs. Oude instructie automatische Node 22 bij elke PR-update geldt alleen voor niet-concept-PRs. Geen merge zonder actuele volledige acceptatie. Behoud tests op bedrijfsregels; vervang alleen onterecht vaste fixtureverwachtingen.

## MES-migratie: bestaande functionaliteit kritisch beoordelen

Werkafspraak met Geert (24 november 2026): D89 en de MES-ontwerpdocumenten zijn leidend. Bestaande functies zijn geen automatisch te behouden scope. Beoordeel per functie of behoud, vereenvoudiging, vervanging of verwijdering beter past. Meld twijfel en gemotiveerde verwijderingsvoorstellen (inclusief impact op gebruikers, gegevens en tests) vóór omvangrijke compatibiliteitsinvesteringen; verwijder bestaande functies alleen na akkoord van Geert. Gewone implementatiewerkzaamheden binnen het verleende mandaat gaan zelfstandig door. Historische productiegegevens en identiteiten blijven beschermd. D92 (accountimport) is het eerste voorbeeld.

Werktempo: voer binnen het bestaande mandaat meerdere opeenvolgende implementatie- en teststappen zelfstandig uit. Stop niet na alleen inventarisatie of voorbereiding. Vraag uitsluitend input bij echte blokkades, inhoudelijke keuzes, functieverwijdering, risico op gegevensverlies of faseacceptatie; geen merge/release/versieverhoging zonder akkoord.

## Integrale testreview vóór faseacceptatie (24 november 2026)

Na de functionele implementatie van iedere MES-fase, vóór volledige acceptatie-CI: inventariseer alle door workflows aangeroepen tests, fixtures, schemaqueries en verwachtingen. Toets ze aan de goedgekeurde MES-besluiten en actuele databasestructuur. Behoud dekking van bedrijfsregels, vervang verouderde verwachtingen door passende positieve/negatieve regressies, los instabiliteit op en controleer workflowtriggers en afhankelijkheden. Leg de review en resterende risico's vast. Tijdens implementatie blijven gerichte tests toegestaan; geen volledige acceptatierun vóór de review. D90 blijft gelden.

## D97 – Fictieve demo- en testgegevens
Er is nog geen pilot uitgevoerd. Geert geeft toestemming om uitsluitend fictieve gegevens en accounts volledig te vervangen door representatieve MES-fixtures indien dat de basis vereenvoudigt. Geen permanente compatibiliteitslaag uitsluitend voor oude fictieve data. Veilige upgrade- en herstelprocedures voor toekomstige echte gegevens blijven vereist; geen destructieve migratie op onbekende databases. Meld voorstellen voor uitstel van nice-to-haves vóór omvangrijke implementatie.

## D98 en legacy-besluitenreview
ISA-88/95 zijn leidende architectuurkaders; D89 en actuele goedgekeurde MES-besluiten gaan vóór strijdige PoC-besluiten. Raadpleeg reviewregister in DECISIONS.md vóór verdere legacy-integratie. D98: geen zelfstandige ongeplande batchcreatie in definitief MES; werkvrijgave in fase 5/6, geen verdere investering in oude route. Alle herzienings- en uitstelvoorstellen uit het reviewregister zijn goedgekeurd onder D99; volg de fasetoewijzing in ROADMAP.md. PGlite-browserdemo is geen verplichte omgeving meer; geen verdere compatibiliteitsinvestering. Schermaccount en autorisatie blijven basis, uitgebreide wandschermen, rolhulp, feedback en pilotrapportage fase 10; geavanceerde analyses fase 11. Behoud noodzakelijke exports en generieke UI-componenten. Beveilig tijdelijke legacy-routes, maar bouw toekomstige procesmodellen niet dubbel. Geen formele normclaim zonder volledige normtekst en toetsbewijs.

## Auditpoort bij gewijzigde uitgangspunten (24 november 2026)
Bij fundamentele ontwerpwijziging: tussentijdse audit van reeds verrichte implementatie, directe correctie van architectuur- en beveiligingsproblemen, gecontroleerde uitfasering en expliciete tijdelijke scope. Daarna resterende fasewerkzaamheden, verplichte integrale eindaudit, integrale testreview en pas daarna volledige acceptatie-CI. Houd auditbevindingen en bewijs in docs/mes/ACCEPTANCE-CRITERIA.md; geen merge/release zonder akkoord.

D105: fase 3 is Portalstructuur, navigatie en UI-harmonisatie; D111 vervangt deze volgorde: fase 2 technisch geaccepteerd op 8987ea7; fase 2 gemerged naar main conform D112, fase 3 op eigen branch. Gecombineerde Windows-praktijkacceptatie gevolgd door expliciet goedgekeurde publicatie vóór fase 4. Oude fasen 3–11 zijn nu 4–12; historische besluiten en bewijs volgens vertaalsleutel D105 lezen. Bij een daadwerkelijke securitybevinding afzonderlijk melden en niet uitstellen. Geen generieke portalwijzigingen tijdens fase 2; Process Engineering blijft fase 2.

## D110 – Scopefilter voor alle resterende MES-fasen
ISA-88/95 en goedgekeurde MES-architectuur eerst; niet de legacy-featurelijst kopiëren. Noodzakelijke fabrieks-/proces-, veiligheids-, wettelijke, kwaliteits-, integriteits- en migratievereisten passend meenemen. Overige legacywensen eerst in het wishlist-/beoordelingsregister in ROADMAP.md (één centrale takenlijst); geen implementatie of acceptatie-eis zonder beoordeling en expliciet besluit. Strijdige vormen herontwerpen of afwijzen. D99 blijft leidend voor veilige overgang; geen automatische verwijdering van bestaande data/interfaces of uitstel van securitycorrecties. #113: native Process Engineering en gecontroleerde bronvoorbereiding; structurele MBR Excel-import/export W01/W02. Geen specifieke importer zonder echte bronbestanden; fictieve fixtures en migratieplan nu, echte bronvalidatie vóór relevante pilotinzet. Fasevolgorde ongewijzigd.

Fase 3: gebruik docs/mes/VISUAL-STYLE.md, controleer actuele head/base en CI; geen bevoegdheidsverruiming of databasewijziging voor vormgeving. Concept-PR 8 vergelijkt met main conform D112. Geen merge/release zonder expliciet akkoord.

## D115 – Zuinig testen zonder verlies van acceptatiedekking
Bundel samenhangende werkpakketten in één commit; gebruik de concept-PR en vraag alleen relevante ontwikkeltests aan. CSS/UI: broncontrole en zo nodig `compatibiliteit-test`; echte Chrome/backend-schermregressies: `scherm-test` (Node 26, volledige bestaande schermsuite op fictieve PostgreSQL, geen integraal acceptatiebewijs). Database/security: bestaande gerichte labels en relevante lokale tests; bij gedeelde/onbekende impact breder testen. Verwijder het label vóór herhaling. Eerst foutanalyse en gerichte hercontrole, pas daarna `acceptatie-test` bij gereedheid en na integrale testreview. Houd mislukte checks expliciet open; geen merge of release zonder alle bestaande acceptatiepoorten op actuele head/base. Diagrambeleid en D90 blijven gelden. Meet runnerduur per uitgevoerde job; geen besparing claimen op basis van overgeslagen jobs of wandkloktijd alleen. Geen lokale installatie of Codespaces verplicht.

### D115 – verplichte ontwikkeltest vóór acceptatie (aanvulling)
Nieuwe of gewijzigde regressies eerst statisch controleren en vervolgens aantoonbaar groen op de actuele relevante bron/test/fixture-inhoud, vóór integrale acceptatie. Individuele schermtests: `scherm-flow-test`, `scherm-formaten-test`, `scherm-productie-test`, `scherm-planning-test`, `scherm-sjabloon-test`, `scherm-engineering-test`. Alleen deze expliciete labels; overige gedeelde/muterende schermtests via `scherm-test` totdat isolatie is beoordeeld. Productie en formaten gebruiken verse volledige fictieve tijdreeks; geen verkorte dataset of overname van vorige schermmutaties. Bij fixture-afhankelijkheid de samenhangende suite gebruiken. Individuele successen zijn geen acceptatiebewijs. Controleer syntax, imports, verwachtingen en relevante head/base; daarna individuele test, zo nodig samenhangende suite, auditreview, pas dan `acceptatie-test`. Dit is een verplichte procespoort, geen automatische GitHub-blokkade. Geen acceptatie zolang gewijzigde regressies of bekende fouten openstaan. Meet runnerduur; niet alle labels tegelijk aanvragen.

### D115 – automatische en praktische tests
Volg A/B/C-verdeling in DECISIONS.md en het faseprotocol in docs/PRAKTIJKTESTS.md. `scherm-test` en `scherm-formaten-test`: 3 basisviewports; `scherm-formaten-uitgebreid-test` en `scherm-review-test`: 8 viewports; laatste label maakt reviewshots. Bij gedeelde CSS/navigatie/huisstijl uitgebreide matrix verplicht. Integrale acceptatie voorlopig alle 8; fase 3 expliciet alle 8. `scherm-meldingen-test`: individuele meldingentest (verse fictieve data; isolatie nog te verifiëren). Bewaar fouten en functionele screenshotbestanden, geen routinematige reviewshots. Geen handmatige vervanging van security, data-integriteit of bedrijfsregels. Geen volledige acceptatie vóór groene gewijzigde regressies; Windows-basis plus fasespecifieke testset, ontbrekende hardware expliciet niet uitgevoerd.

D115 meetresultaat: basisformaten 171 s versus uitgebreid 285 s (40% minder); individuele productie 146 s, meldingen 134 s. Bewaar volledige acceptatie op exact head/base. Herbruikbare fictieve fixturebaseline is uitsluitend een toekomstige onderzoekskandidaat; niet invoeren tijdens lopende acceptatie zonder akkoord.

D115: screenshots zijn nooit synchronisatiebewijs; wacht op specifieke route-inhoud, API-respons en exacte asynchrone status, behoud assertions. Individueel beheer: scherm-beheer-test (verse fictieve historische fixture, isolatie te verifiëren).

D115: alle verplichte Chrome-tests gebruiken de gedeelde API-lifecyclehelper; wacht op proces-exit en databasequiescentie, geen vaste wachttijd of stille retry. Gebruik scherm-overgang-test voor Sjabloon → reset → Engineering. Alleen exclusieve fictieve testdatabase.


D115/#146: bij PR-statuswijziging en gerichte testherhaling exact head/base/modus-bewijs controleren. Geen bewijs betekent werkelijk testen. Voor bewust herhalen eerst label ci-force-herhaling toevoegen, daarna het gewenste testlabel verwijderen/opnieuw toevoegen; force-label na de run verwijderen. Integrale acceptatie-test en scherm-review-test blijven altijd werkelijk uitvoeren. Voor bewijsbeleid uitsluitend ci-policy-test; #146 technisch geaccepteerd en V09 geslaagd; fase 4 pas na administratieve afsluiting.

D115/#146 CI-D: label scherm-bundel-test draait basisformaten, productie en meldingen na één installatie/build op één runner. Elke selectie roept tests/test_schermen.sh afzonderlijk aan met eigen verse fixture; geen fixturecache, geen parallelle databasegebruikers, stop bij fout. Gebruik voor gezamenlijke regressiebehoefte, niet als vervanging van integrale acceptatie. Bundelbewijs mag uitsluitend voor dezelfde volledige bundel op exacte head/base worden hergebruikt; afzonderlijk testbewijs wordt niet uit bundel afgeleid. Bij herstarts of onvolledige metadata conservatief opnieuw testen. Gemeten 329 en 286 s tegenover 451 s afzonderlijk; bewijshergebruik circa 4,9 s. Meet opnieuw bij gewijzigde scope.

D115/#146 CI-E: handmatige laptoppakketworkflow uitsluitend voor ontbrekende officiële pakketten op main; ook expliciete selectie slaat bestaande pakketten over. Geen --clobber; release en backfill delen concurrency. Eventueel herstel van een bestaand pakket vereist afzonderlijk gecontroleerd besluit; geen herstelworkflow ingevoerd.

D115/#146 CI-F: vergelijk nieuwste werkelijke schemabewijs over documentatie, diagrammen en Tests; latere mislukking blokkeert ouder groen. Irrelevante label-events kunnen in Actions zichtbaar blijven, maar starten geen runner. Geen complexiteit toevoegen uitsluitend om overgeslagen registraties te verbergen. Verifieer gericht beleid, schermbundel en hergebruik op ongewijzigde head/base vóór één integrale acceptatierun.

D115/#146 afgesloten: beleidstest #779 (14/14), acceptatie #780, diagram #29, ready_for_review #781, postmerge #782 en documentatie #452 groen; c43c34e → a03d72d, identieke tree. Gebruik de gedeelde chronologische bewijsvalidatie; bij twijfel werkelijk testen. Gebruik GitHub API Actions-overzicht met expliciete head_sha en event=push voor verificatie na merge; PR-overzicht alleen is onvoldoende. Geen release zonder afzonderlijk akkoord. Houd administratieve updates beperkt tot documentatie en bundel ze; geen diagramgeneratie zonder relevante bronwijziging.

D115-aanvulling 27 november 2026: DATABASE.md vermeldt de gegenereerde schemaversie. Afgeleide fysieke ERD/SVG's zijn momentopnamen; actuele SQL is leidend. Vóór faseacceptatie en release zijn gegenereerde documentatie en diagrammen volledig actueel en op de geaccepteerde tree geverifieerd. Integrale acceptatie behoudt de werkelijk uitgevoerde PostgreSQL-documentatievergelijking; releasebewijs vereist ook geslaagde diagramcontrole. Geen handmatige wijziging van relaties. Geen uitstel van noodzakelijke veiligheids-, beveiligings- of migratie-instructies.

Gerichte `database-baseline` blijft SQL, security, API, upgrade en OpenAPI testen, maar genereert geen databaseplaatje. Gebruik op een logisch documentatiemoment het label `schema-generatie` (afzonderlijke lichte generatiejob, artifact met broncommit, DATABASE.md en technische SVG's; geen acceptatiebewijs). Neem de output gecontroleerd op in de PR; daarna werkelijk `acceptatie-test` uitvoeren en Diagramcontrole verifiëren. Bij herhaling het generatielabel eerst verwijderen. Generatorclassificatie en domeinindeling vóór generatie actualiseren.
