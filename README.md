# MES

> **MES-transitie:** fase 1 functioneel geaccepteerd op 25 november 2026; release 0.63.0 gepubliceerd; fase 2 technisch geaccepteerd op 8987ea7 en gemerged naar main (411a9d3); fase 3 technisch geaccepteerd op c91791e en gemerged via PR #8 (33b7a91). Windows-praktijktest W01–W12 uitgevoerd; 11 blokken geslaagd binnen hun uitgevoerde scope, W10 met fysieke 4K-beperking. Functioneel geaccepteerd op 27 november 2026 op bron 33b7a91, inclusief beperkingen en 14 verbeterpunten ([functionele acceptatie PR #9](https://github.com/Gertjun/Manufacturing-Execution-System/pull/9#issuecomment-7217036681)); officieel gepubliceerd op 27 november 2026 ([release v0.64.0](https://github.com/Gertjun/Manufacturing-Execution-System/releases/tag/v0.64.0)). Architectuur: [docs/mes/BLUEPRINT.md](docs/mes/BLUEPRINT.md), D89–D106 en [ROADMAP.md](ROADMAP.md). PR #1 blijft historisch. Geen operationele fabrieksvrijgave.

Platform om per batch en per lot de productiegegevens van de fabriek vast te leggen en te analyseren. De huidige fictieve PoC gebruikt 18 processtappen en een lot van vier batches in PS16; dit is een tijdelijk model, geen definitief MES-recept. Lokale registratie ondersteunt offline werken. **Alle namen, nummers en waarden in deze repository zijn fictief.**

## Waar vind je wat

Elk onderwerp staat op één plek; de andere bestanden verwijzen ernaar (D48).

| | Vraag | Bestand |
| --- | --- | --- |
| Heden | Waar staan we nu, hoe zit het in elkaar, hoe start en test je het? | dit bestand, `README.md` |
| Toekomst | Wat moet er nog gebeuren, in welke volgorde en wanneer? | [`ROADMAP.md`](ROADMAP.md) |
| Verleden | Wat is er per versie veranderd? | [`CHANGELOG.md`](CHANGELOG.md) |
| Verleden | Waarom is iets zo gekozen? | [`DECISIONS.md`](DECISIONS.md) |
| Testbeleid | Welke tests en acceptatiepoorten gelden? | [`TEST-STRATEGY.md`](docs/project/TEST-STRATEGY.md) |

De opbouw van de database als plaatje: [`docs/DATABASE.md`](docs/DATABASE.md) (automatisch gemaakt uit `db/schema.sql`, D84). Handleidingen voor een bepaalde lezer: [`docs/SERVER.md`](docs/SERVER.md) (IT installeert de fabrieksserver), [`docs/PRAKTIJKTESTS.md`](docs/PRAKTIJKTESTS.md) (de tests met echte apparaten en het fabrieksnetwerk, #33), [`tools/pakket/README.md`](tools/pakket/README.md) (het laptoppakket, gaat mee in de zip) en [`CLAUDE.md`](CLAUDE.md) (werkafspraken voor Claude).

## Stand

**2 januari 2027:** Windows-hertest W66 is op 30 december uitgevoerd: 22 goed, 3 fout (02, 04 en 22), 1 niet gedaan (25, handscanner); bevindingen 169 t/m 186 staan in het eindverslag op PR #51. Geert heeft besloten eerst PR #41 t/m #48 en #50 samen te voegen in de integratiebranch. PR #50 bevat al het werk daarvan, met herstelde testgegevens voor het nieuwe jaar. Daarna volgt het HUX-programma voor de schermen, na een onafhankelijke ontwerpbeoordeling en apart akkoord.

**29 december 2026:** Windows-eindtest fase 6.1 gedaan (40 goed, 10 fout). De schermen worden in zes delen aangepast op PR #50 (D203, ROADMAP #196); deel 1 (vaste balk en gedeelde bouwstenen) is akkoord, deel 2 (invoerscherm) is akkoord, deel 3 (Planning) is akkoord, deel 4 (Kwaliteit en regelkaarten) is akkoord (D207), deel 5 (Manufacturing Operations en Process Engineering) is akkoord (D208), deel 6 (Maintenance, Beheer, startpagina en hulp) is akkoord (D209). Alle zes delen zijn klaar; het Windows-pakket met testlijst W66 staat klaar in PR #51, de hertest is nog niet uitgevoerd. De wachttijd van een keuring is per product instelbaar (D205). Ook gebouwd: meldingen voor wie meet bij Kwaliteit en geen start tijdens een stilstand (D204). Versie 0.64.0, schema 0312. De vaste testdata (`tools/pakket/testdata.sql`) staat op 0312. Laatste testronde (deel 6, schema 0312): de volledige reeks schermproeven, de databaseregels, de API, de migraties, de beheertools en het laptoppakket op Linux geslaagd. Windows nog niet.

Bijgewerkt: 26 december 2026 · versie **0.64.0** (officieel uitgebracht); PR #35 op schema 0280, taakbranch #169 op schema 0284, bundel D174 op schema 0286. PR #35–#38 zijn op 22 december samengevoegd in de integratiebranch (`9de996a`); de rest van H1 (D175) met #181 en #182 (D176) is PR #39. G-H1-B1 gaf GO met twaalf punten (hersteld, D177); G-H1-B2 gaf NO-GO met zes punten (hersteld, D178), schema 0290. G-H1-B3 gaf GO met drie kleine punten (hersteld, D179); G-H1-B4 gaf GO met vier punten (hersteld, D180); G-H1-B5 gaf GO met negen punten (hersteld, D181); G-H1-B6 gaf GO met acht punten (hersteld, D182); G-H1-B7 (door Claude zelf, met toestemming van Geert) gaf GO met acht kleine punten (hersteld, D183). Geaccepteerd door Geert en samengevoegd in de integratiebranch op 24 december (`0a6c774`). Windows-testpakket en testlijst W63 staan klaar op PR #40 en gaan mee in de eindtest van fase 6.1. H2 is begonnen op `feature/h2-recept-planning-middelen` (concept-PR #41; D184 t/m D191, schema 0298) en gebouwd, met geslaagde controles op GitHub (Tests 51783300857). H3 en de losse punten #183 t/m #185 zijn gebouwd op `feature/h3-kwaliteit-traceerbaarheid` (concept-PR #42; D192 t/m D194, schema 0299), met geslaagde controles op GitHub (Tests 51791720860). H4, de schermpunten, is gebouwd op `feature/h4-schermen` (concept-PR #43; D195, schema 0300), met geslaagde controles op GitHub (Tests 51816456655). H5, pakket, testdata en handleidingen, is gebouwd op `feature/h5-pakket-handleidingen` (concept-PR #44; D196 en D197, schema 0301), met geslaagde controles op GitHub (Tests 51835871087); Rollenbeheer (K3) blijft uit tot de echte server wordt ingericht (D198). Lots zonder batches zijn gebouwd op `feature/k7-directe-lots` (concept-PR #45; D199, schema 0302), met geslaagde controles op GitHub (Tests 51856467791); vaste testdataset op 0305. Per receptfase kiezen tussen batch en lot is gebouwd op `feature/k7-stapniveau` (D200, schema 0303). De technische eindcontrole (H6) staat in [RECOVERY-6.1-H6.md](docs/project/RECOVERY-6.1-H6.md). De laatste bouwpunten zitten op `feature/phase-6-1-remainder` (D201, schema 0304), met de nacontrole (D202, schema 0305, alleen teksten in de database). Nog te doen in fase 6.1: de Windows-test.

- **H1 en K3 op de herstelbranch:** afgeschermde H1-serverproef en afzonderlijke native K3-proefbediening, met lokale database-, API- en kanaalcontroles. H1-clientreconciliatie en historisch herstel wachten op ontwerp-GO. K7-slot- en leesgrenzen liggen voor herreview. Zie de [herreviewmatrix](docs/project/RECOVERY-6.1-HERREVIEW.md).
- **H3a en schermregressies op concept-PR #35 (14 december):** H3a technisch GO (G-H3a-B13, migraties 0265–0274, D162/D163). Schermregressies en geweigerde offline invoer volgens D164 (migraties 0275–0278): technisch geaccepteerd op `dd016f9` na G-161-B10 (GO, 15 december), zie ROADMAP #161; vervolgpunten in #162 en #165. #163 (middel kiezen alleen met verbinding, D165) en #164 (late 401 na sessiewissel) zijn daarna gebouwd; G-163-B1 gaf NO-GO op #163 (V01–V04) en geen bezwaar op #164; de vier punten zijn hersteld en de uitzondering voor de ploegleider is gebouwd (D166, 0279); G-163-B2 gaf opnieuw NO-GO op #163 (N01–N08), die punten zijn hersteld (0280). G-163-B3 gaf NO-GO op twee punten (V01, V02), G-163-B4 op één punt (R01), G-163-B5 op drie punten (T01–T03), G-163-B6 op twee (U01 eindlezing, U02 markering bij open invoer), G-163-B7 op drie (W01 middelen bij open invoer zonder markering, W02 eindtoets, X01 markering zonder nieuwe revisie); alle hersteld. G-163-B8 gaf GO; volgens D168 is daarna een strenge test toegevoegd (Z01), en G-163-B9 gaf daarop GO. #163 en #164 zijn technisch geaccepteerd op `ceb734b` (19 december, akkoord Geert). #171 is daarna gebouwd (verzonden invoer nooit als geweigerd na een lokale opslagfout); G-171-B1 gaf NO-GO (V01 ander tabblad en herladen, V02–V04), alle vier hersteld, en stelde #172 en #173 voor. G-171-B2 gaf GO, met V05 (opruimen wiste een andere markering), V06 en V07; hersteld, en voorstel #174. G-171-B3 gaf GO; #171 is technisch geaccepteerd op `e5c6fea` (D169, akkoord Geert). #172 en #175 zijn daarna gebouwd (een weigering die de pc niet kan bewaren gaat niet steeds opnieuw; de melding blijft tot alles is bijgewerkt); G-172-B1 gaf NO-GO (V01–V03), hersteld; G-172-B2 gaf GO. #172 en #175 zijn technisch geaccepteerd op `e52e096` (D169, akkoord Geert 20 december). #169 pakket 1 (achtergebleven invoer van een collega, D170, migratie 0281) is gebouwd op een eigen taakbranch met concept-PR #36; G-169-B1 gaf NO-GO (V01 al aangenomen invoer doorsturen, V02 productbevoegdheid, V03 herkomst, V04–V09), hersteld, met voorstel #177; G-169-B2 gaf GO met drie kleine punten (N01 herkomst zonder termijn, N02 naam zonder eigen account, N03 testdekking), die op verzoek van Geert vóór de acceptatie zijn hersteld; G-169-B3 gaf GO. Pakket 1 is technisch geaccepteerd op `b378fe1` (D170, akkoord Geert 20 december); pakket 2 (opnieuw starten na een geweigerde start, D171, met N04 en N05 uit G-169-B3) is gebouwd op dezelfde taakbranch; G-169-B4 gaf NO-GO (P01 scanner, P02–P06), hersteld; G-169-B5 gaf GO. Pakket 2 is technisch geaccepteerd op `5774916` (D171, akkoord Geert 20 december). Pakket 3 ("Werk klaar" in een lotstap zonder verbinding, D172, migratie 0282) is gebouwd, met als eerste stap Q01–Q03 uit G-169-B5; G-169-B6 gaf NO-GO (S01 geblokkeerd middel via Akkoord, S02–S04), alle vier hersteld; G-169-B7 gaf GO. Q01–Q03 en pakket 3 zijn technisch geaccepteerd op `6f8f130` (D172, akkoord Geert 20 december). S05 uit G-169-B7 (#178, D173, migratie 0283: Akkoord op een gemeld middel toetst met het moment van ontvangst, niet de klok van nu) is daarna gebouwd; G-178-B1 gaf GO met T01 (grens precies op ontvangst + 15 minuten) en T02 (lijnkeuze in de schermtest), beide hersteld (migratie 0284); vaste testdataset opnieuw gemaakt op 0284; technisch geaccepteerd op `715055b` na G-178-B2 (GO met punten, 21 december), vervolgpunten in #179. De bundel vóór de pilot (#170, #173, #174, #176, #177 met #179; D174, migratie 0285) is daarna gebouwd op de eigen taakbranch `feature/bundel-veilig-bijwerken` (concept-PR #37, met #180 en migratie 0286); G-170-B1 gaf NO-GO met V01–V06, alle hersteld; G-170-B2 gaf GO met punten, ook hersteld; technisch geaccepteerd op `b438320` (22 december). PR #35, #36 en #37 zijn op 22 december samengevoegd in de integratiebranch (`b290b08`, akkoord Geert); een nieuw Windows-testpakket op schema 0286 met testlijst W62 wordt gebouwd. Niets naar `main`, niets uitgebracht.
- **H0/H1 op concept-PR #35:** lokale controles van bekende hold en geblokkeerde vervolginvoer, eerste ontwerp- en broninventaris K7/K3/H4 en een matrix met 132 oorspronkelijke bevindingen. Centrale koppeling van het exacte startverzoek aan de afgehandelde zaak en het hervatten in dezelfde browser staan open. Zie het [herstelcontract](docs/project/RECOVERY-6.1.md).

- **Windows-hertest fase 6.1 afgesloten (11 december):** v0.64.0/schema 0256, build 47769601953, bron `b1bc1c6562c4758d571ed3328c18d0626cbe0887`. 23 blokken, 146 genummerde stappen, 132 bevindingen, 12 eerdere ontwerpvoorstellen; niet alle criteria bewezen. NO-GO functionele acceptatie/pilot, GO voorbereiding herstel. Zie [eigenaarakkoord](https://github.com/Gertjun/Manufacturing-Execution-System/pull/18#issuecomment-7620608894) en ROADMAP #160. Actieve herstelbranch `fix/windows-hertest-6-1-ronde1`, concept-PR #35, schema 0278 op de herstelbranch, D154–D159; integratie-PR #18 blijft ongewijzigd. Vaste testdataset op 0278. Geen nieuwe kandidaat vóór integrale technische en UI/UX-poort. Eigenaarbesluiten D160/D161 (K1–K13 besloten); configureerbare rollen en flexibele batch-/lotproductie inclusief directe lots zonder batches onderdeel van fase 6.1. Voorlopig herstel 230 IE, nog geen gevalideerde nieuwe voortgang. Onafhankelijke review [#7622756445](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7622756445): K7/K3/H1 ontwerp-NO-GO; detailcorrecties vóór activering, geen wijziging in eigenaarbesluiten. De [gerichte herreview](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7623352645) geeft GO voor begrensde K3-bouw en H1-serverkern; NO-GO voor K7 en H1-clientketen/historisch herstel. Zie [herreviewmatrix](docs/project/RECOVERY-6.1-HERREVIEW.md) voor de resterende poorten; geen activering of kandidaat. Chat zet H4 voort met de eerste presentatiecorrecties aan Invoer ter beoordeling (50/51/75); browserbewijs nog open. Zie ROADMAP en herstelcontract.
- **Fase 6.1 (historisch bouwbewijs tot schema 0256):** W46-01-A, W46-02-A/B/E en W46-02-H (receptonderdelen, formule in gewone notatie, proefberekening 0244, navigatie vanuit vrijgaveblokkades) gebouwd; D137-naamcontrole; D145 leesbare functiebronnen (0241, `db/functions/`); #157 startblokkades (0242 vrijgaveblokkades, 0243 Blokkade melden, Doorgaan op papier en Beheer → Startblokkades, D146); W46-12-A regelkaarten per doel van de meting (0245, D147: Procesregelkaarten in Process Engineering, Productregelkaarten in Kwaliteit). Dit betrof de toen bekende schermpunten; de afgesloten hertest toont aanvullende tekortkomingen. WP5 lotvorming als één werkende keten (0246, D148): lot vormen en lotstappen uitvoeren volgens het vrijgegeven recept, met vaste en aantalgrenzen; Process Engineering wijst vormingsfase en grondslagen aan (onderdeel 7). Daarna (0247–0248) lotgrenzen op batchmassa in alle lotfasen en werkinstructies en kwalificaties in lotfasen. WP5.4 materialen (0249, D149): het recept bepaalt per receptfase materiaal en hoeveelheid, de operator legt partij en gebruikte hoeveelheid vast; materiaalcatalogus in de testgegevens. De ongebruikte D139/D141-overgang is verwijderd (0250, D150). Lotketen compleet (0251–0254, D151): middelen kiezen in lotstappen, lotmaterialen met grondslag, schaling op een lotweging en herhaalde lotstappen. Recept kopiëren (0255, D152, W46-02-I): per revisie Kopiëren als nieuwe revisie of als nieuw recept, inclusief lotinstellingen, met zichtbare herkomst; hulp voor operators aangevuld. Leesbare dossiers en namen in plaats van ID's, blokkades met onderdeel, meldingen met sluitknop (0256, D153, W07-UX09/10/11, W12-UX01). D158: oude lotvorming zonder recept intrekken na verwijderingsvoorstel. Schema 0256. Lokaal groen (0256): databaseregels (3079), API (147), schermtests portaal, productie, specificaties, certificaat, regelkaarten, hulp, nalevering, grondstoffen, lotvorming, materialen en de groepen engineering, flow, planning en beheer. Zie actuele hertestuitkomst hierboven.
- **Ontwikkeling:** fase 1 gepubliceerd als v0.63.0; fase 2 en 3 technisch geaccepteerd en gemerged, schema 0129. Windows-praktijktest W01–W12 uitgevoerd; 11 blokken geslaagd binnen hun uitgevoerde scope, W10 met fysieke 4K-beperking. Functioneel geaccepteerd op 27 november 2026 op bron 33b7a91, inclusief beperkingen en 14 verbeterpunten ([functionele acceptatie PR #9](https://github.com/Gertjun/Manufacturing-Execution-System/pull/9#issuecomment-7217036681)); officieel gepubliceerd op 27 november 2026 ([release v0.64.0](https://github.com/Gertjun/Manufacturing-Execution-System/releases/tag/v0.64.0)). Zie ROADMAP en ACCEPTANCE-CRITERIA. D110: structurele MBR Excel-import/export geparkeerd; ISA-model leidend.
- **Databaseplaatje:** het [databaseoverzicht](docs/DATABASE.md) toont het schema van de taakbranch met 185 tabellen en 484 foreign keys. Vóór release volgt verificatie op de geaccepteerde tree (D115).
- **WP5.3 (historisch checkpoint):** schema 0238 onafhankelijk gevalideerd. Bundel 0233–0235 bevat duurzame activering en afgeschermde vorming. 0236 hercontroleert de definitieve uitvoeringsvoorwaarden (T1 groen); 0237 bevriest parameteridentiteit (T1 groen); 0238 bewaakt opslag en koppelt de bronleestoets aan de exacte registratie (T1 groen); officiële generatie en onafhankelijke validatie 0236–0238 groen; 0239 berekent vaste/aantalgebonden lotgrenzen intern (T1 groen); concept 0240 projecteert exacte batchmassabronnen vóór vorming voor de oorspronkelijke vrijgave. Operationele toepassingsgebonden registratie blijft open. Dit beschrijft het eerdere checkpoint; actuele schema- en datasetstand staan hierboven. Zie het [uitvoeringsregister](docs/project/PHASE-6.1.md).
- **Batchpogingen:** een expliciete persoonlijke batchstart legt de logische recepttoepassing en de exacte Control Recipe-stap vast vóór de pogingvalidatie. Vrijgavepoort 0188 blijft actief. Zie [WP5-bewijs](docs/mes/WP5-ROUTE-LOT-MATERIAL.md).
- **Omgevingen:** Windows-laptoppakket en PostgreSQL leidend; browserdemo historisch en buiten verplichte scope (D99). Alleen fictieve gegevens.
- **Open:** fasen 4, 5 en 6 technisch geaccepteerd en gemerged; fase 6.1 blijft open. H1–H6 op concept-PR #35 (ROADMAP #160), inclusief alle UX-bevindingen, integrale CI en gecontroleerde upgrade vanaf schema 0186 zonder reset. Volgende Windows-ronde pas na technische eindpoort; geen fase 7/9. Zie [uitvoeringsregister](docs/project/PHASE-6.1.md) en [PRAKTIJKTESTS.md](docs/PRAKTIJKTESTS.md).
- **Releases:** uitsluitend op aanvraag na acceptatie. Fase 1 is uitgebracht; fase 2 en 3 gepubliceerd als v0.64.0 (D111). Fasen 4 en 5 technisch gemerged; gezamenlijke release fasen 4–6 na praktijkacceptatie en afzonderlijke toestemming (D119).

**Links**
- Code: https://github.com/Gertjun/Manufacturing-Execution-System (privé)
- Browserdemo (historische momentopname, niet ondersteund): https://claude.ai/artifact/AvBGewCSnACg6h6CeUKZQN
- Praktijktests en actuele bewijsprocedure: [docs/PRAKTIJKTESTS.md](docs/PRAKTIJKTESTS.md). Het oude externe invulblad blijft historische referentie, geen verplichte actuele bewijsbron: https://claude.ai/artifact/WQn3YnEVcuy5W5ieXenwRg
- Actuele projectinstructies: [AGENTS.md](AGENTS.md), [WORKFLOW.md](docs/project/WORKFLOW.md) en [TEST-STRATEGY.md](docs/project/TEST-STRATEGY.md).
- Momentopnamen, worden niet bijgewerkt: Whiteboard eerste projectplan https://claude.ai/artifact/Nm9L5rFHZY6Dtgk2JMncnF · advies fabrieksserver https://claude.ai/artifact/XbFZ7nQRDn18zSS5tnQhUf · datamodel v1 https://claude.ai/artifact/54cg2QSsWQ3j6hbkzYBVTA · doorlichting 19-11-2026 https://claude.ai/artifact/6FL8onRKNHTbnqJWSF6U7i · UI/UX-review 20-11-2026 https://claude.ai/artifact/EK83QWUsor3w4ofFDzBra4

## Het platform in het kort

Eén platform met één login. Na het inloggen toont de startpagina (`/`, D54) een tegel voor elk onderdeel waar je account bij mag; een operator gaat meteen naar het invoerscherm. Elke afdeling heeft een eigen portaal; het invoerscherm voor de vloer is technisch een aparte, eenvoudige app die offline werkt. Alles gebruikt dezelfde server, accounts en database; de rol bepaalt wat iemand ziet (D10).

| Onderdeel | Adres | Voor wie |
| --- | --- | --- |
| Invoerscherm | `/invoer/` | Operators en ploegleiders op de vloer, en Kwaliteit op de lab-pc (eigen startscherm Keuringen met openstaande metingen en besluiten en beschikbare keuringsstappen, D78/D96; metingen en keuring, D58; keuringsstappen TK en EK, D73); werkt offline |
| Portaal Kwaliteit | `/portaal/` | Kwaliteit |
| Startpagina | `/` (stuurt door naar `/portaal/`) | Iedereen, na het inloggen |
| Portaal Manufacturing Operations | `/portaal/` | Ploegleiders, productieleiding |
| Portaal Planning | `/portaal/` | Planners (ploegleiders kijken mee) |
| Portaal Beheer | `/portaal/` | Beheerder |
| Wandscherm | `/portaal/#/wandscherm` | Tv in de hal |
| API-documentatie | `/docs` | Ontwikkelaars, latere koppelingen |

**Rollen:** iedereen heeft een eigen account (D53); operator, ploegleider (ook corrigeren en in beoordeling zetten), kwaliteit (keurresultaat, certificaat, herbewerking; meet en keurt in het invoerscherm op de lab-pc, D58), productiemanager (portalen Manufacturing Operations, Kwaliteit en Planning; in beoordeling zetten en herbewerking, D57), planner, beheerder, analist (alleen lezen), scherm (alleen het wandscherm).

**Inloggen:** hoofdletters in de gebruikersnaam tellen niet mee. Na 5 verkeerde wachtwoorden binnen 15 minuten moet je 1 minuut wachten; elke poging wordt vastgelegd (zonder wachtwoord) en Beheer → Server waarschuwt bij veel mislukte pogingen (D45).

**Testaccounts** (uitsluitend nieuwe fictieve Windows-database; wachtwoord `demo`): zie de [pakketinstructies](tools/pakket/README.md#testaccounts) voor de veertien actuele `mes.*`-accounts. Historische identiteiten krijgen bij upgrades geen automatische grants.

### Invoerscherm
- Per stap zie je wat bezig is, wat klaarstaat en wat gepland is voor vandaag. Het formulier komt uit de velden die per stap zijn ingesteld; tijdens het typen zie je of een waarde buiten tolerantie of grens valt.
- Stap 1: een vrijgegeven batch starten (ongeplande batches aanmaken kan niet meer, D98). Stap 16: een lot uit een work request vormen (alle voltooide batches die ervoor zijn ingedeeld, D188; het nummer hoort al bij het lot als de lotnummers van het product zijn ingesteld, D189; afwijken van de norm met reden en zo nodig goedkeuring van de ploegleider in hetzelfde venster, D190).
- Grondstofpartijen invoeren, stilstand melden en beëindigen, ploegoverdracht schrijven, etiketten printen, scannen met een handscanner.
- Ploegleiders corrigeren waarden en zetten een batch in beoordeling; ze zien ook de meldingen.
- **Uitvoeringskeuze (#149):** heeft het recept vooraf goedgekeurde keuzes voor een parameter van de stap, dan kiest de gekwalificeerde uitvoerder er vóór de start één (knop Uitvoeringskeuze bij de batch, alleen met verbinding). Aanpasbare instructies past de ploegleider aan in Manufacturing Operations → Wijzigingen Control Recipe.
- **Instructies (#121):** bij een batch met Control Recipe staan boven de velden de instructies van de stap uit de geldende revisie en het toegewezen middel. Instructies met bevestigingsplicht vink je af met "Gelezen en uitgevoerd" (ook zonder verbinding); de stap afronden kan pas als alles bevestigd is. Houdt de ploegleider de batch vast (portaal Manufacturing Operations → Batchuitvoering), dan rond je de lopende stap af, maar start er geen nieuwe tot hij vrijgeeft.
- **Offline werkpakket (#122):** met verbinding bewaart het invoerscherm per vrijgegeven batch met Control Recipe de receptwaarden, instructies en middelen op de pc ("Zonder verbinding verder werken kan tot …", hoogstens 12 uur, gewist bij afmelden). Zonder verbinding, ook na herladen, kun je die batches starten en invullen; bij synchronisatie toetst de server alles opnieuw. Eigen geweigerde acties staan onder Verzenden → "Mijn zaken ter beoordeling". Een geweigerde actie blijft op de pc staan; zodra de server een eigen centrale zaak bevestigt, staat hij onder "Centraal ter beoordeling" en na afhandeling onder "Afgehandeld op de server" (gearchiveerd). Alleen een gewone, nooit bevestigde weigering kan de operator zelf verwijderen; verzenden vraagt een browser met Web Locks (D164).
- **Twee keer ingevuld:** vullen twee mensen hetzelfde veld of dezelfde grondstof in, dan blijft de eerste staan en staat de tweede als conflict bij het veld; een ploegleider (bij een veld van Kwaliteit: Kwaliteit) kiest welke blijft (D75).
- **Iets melden:** in de balk van het invoerscherm (ook zonder verbinding, via de wachtrij) en onderaan het menu van de portalen; de beheerder ziet ze bij Beheer → Opmerkingen en handelt ze af (D62).
- **Nainvoeren van papier:** lag de invoer stil, dan voert de ploegleider of beheerder de stap later in via de tegel "Nainvoeren (papier)", met de tijden van het papier (tot 7 dagen terug); daar ook de lege formulieren per stap (D60).
- **Overnemen:** een open stap kan iedereen met een invoerrol afmaken, ook die een ander op een andere pc startte ("Afmaken" bij Bezig). Vastgelegd wordt wie startte en waar, en wie afrondde en waar (D60).
- **Zonder verbinding** gaat de invoer door: alles wordt op de pc bewaard en daarna op volgorde verstuurd, met het moment van invoer en de naam van wie het invoerde (D43). De statusbalk toont hoeveel acties wachten; afmelden met wachtende acties vraagt eerst om bevestiging. Correcties, besluiten, zoeken en inloggen vragen wel verbinding.

### Portaal Kwaliteit
Bij de analyses en in het lotpaspoort staat in de filterbalk een blauwe productkeuze: alle producten of één product, onthouden op deze computer (D55, D82, D143). Ook Productieorders en werkvrijgave in Planning heeft hem (W46-01-A). Hetzelfde geldt voor doorlooptijden, productie per week en correcties in Manufacturing Operations.

| Onderdeel | Wat je ziet |
| --- | --- |
| Overzicht | Kerncijfers, afwijkingen per week, velden met de meeste afwijkingen |
| Te beoordelen | Batches in beoordeling; Kwaliteit voert hier OK, NOK of Herbewerken in. Daaronder wat op een meting van Kwaliteit wacht (D58) |
| Lotpaspoort | Eén lot met zijn batches, afwijkingen bovenaan (klik op het resultaat voor de meting, correcties en keurresultaat), grondstofpartijen, afdrukbaar; met etiket en certificaat |
| Certificaat | Analysecertificaat per lot: concept, uitgeven met volgnummer, afdrukken of pdf (D37) |
| Grondstoffen terugzoeken | Op partijnummer: in welke batches en lots zit die partij |
| Productregelkaarten | Per productmeting een regelkaart met signalen en Cpk (D38); onder 20 metingen voorlopig en zonder Cpk. Procesmetingen staan als Procesregelkaarten in Process Engineering, met een link naar het andere portaal voor wie beide mag lezen (D147, D154). Bij een procesparameter wissel je tussen "Verschil met instelling" (de regelkaart) en "Gemeten waarde" |
| Afwijkingen | Alle metingen buiten tolerantie of grens, met filters en per regel een link naar de regelkaart van dat veld. "Trend per veld" is vervallen; oude links komen bij de regelkaart uit (D154) |
| Specificaties | Per product en keuringsstap (TK, EK) waar het product aan moet voldoen, met versies: concept, vaststellen, eerdere versies. Metingen in een keuring houden hun versie; die staat ook op het certificaat (D73) |
| Herbewerkingen en afkeur | Lopende herbewerkingen met hun stand (nog te plannen, gepland, bezig), afgeronde en ingetrokken, en afgekeurde batches; een herbewerking aanmaken kan bij de batch, in het lotpaspoort of bij Te beoordelen (D57) |

### Portaal Manufacturing Operations
| Onderdeel | Wat je ziet |
| --- | --- |
| Werkvoorraad | Per stap wat bezig is en klaarstaat, met de langste wachttijd |
| Doorlooptijden | Per stap wachttijd en bewerkingstijd (mediaan en 90%); per week de batch, het wachten op het lot, het lot en het totaal per lot (#99) |
| Productie per week | Batches gestart en klaar, lots gereed, afkeur; grafieken lots gereed en batches gestart per dag, week of maand |
| Correcties | Oude en nieuwe waarde, reden, wie corrigeerde |
| Ploegoverdracht | Per dag hoeveel van de planning klaar is, en de diensten met hun ploegen, cijfers, afwijkingen (welke, #98) en overdrachten (D32) |
| Stilstand | Wat nu stilligt, per stap en oorzaak, beschikbaarheid en kwaliteit (D34) |

### Portaal Planning
| Onderdeel | Wat je kunt doen |
| --- | --- |
| Weekplanning | Bestaande batches per dag, de dagen onder elkaar, per product de starts tegen de capaciteit. Verschuiven of laten vervallen met reden (D29). Nieuwe batches ontstaan alleen bij de werkvrijgave (D130/L4). Tot #154 heette dit scherm Batches plannen |
| Stappen plannen | Per dag en stap welke batches of lots gedaan moeten worden. Bij Toevoegen staat apart wat klaar is, wat op tijd klaar komt en waarvan de vorige stap niet op tijd is; dat laatste mag, met ⚠ (D52) |
| Dagoverzicht | Alle stappen van één dag onder elkaar, met ⚠ waar de vorige stap niet op tijd is (D52); naar een dag springen met de kalender (#97) |
| Batchroute | Per batch die nog niet in een lot zit: per stap klaar, bezig of de geplande dag, met ⚠ en een filter (D52, #48) |
| Producten | Producten toevoegen, hernoemen of uitzetten, en per product de route: welke stappen het doorloopt en in welke volgorde (D55) |
| Capaciteit | Per product elke stap van zijn route met wat die stap aankan in kg per uur, dag en maand (één invullen, D80), met het gewicht per batch en hoeveel batches of lots per dag dat zijn, elke dag gelijk; een stap zonder capaciteit staat op "nog invullen" en telt in het menu (D71). De eerste stap van de route bepaalt hoeveel batches van een product per dag starten (D55, D69). Afwijkende dagen voor een product en/of stap als percentage (0 % = geen productie). Waarschuwing bij te vol in Batches plannen, Stappen plannen en het Dagoverzicht; plannen mag wel (D36) |
| Etiketten | Etiketten per dag printen: etiketprinter 100 × 50 mm of A4-vel 3 × 7 (D35) |

### Portaal Beheer
| Onderdeel | Wat je kunt doen |
| --- | --- |
| Stappen en velden | Namen, velden, setting, tolerantie en grenzen, op het certificaat; codes worden nooit hergebruikt. Per veld ook het aantal decimalen bij het tonen, wie meet (Productie of Kwaliteit, D58) en eigen grenzen per product (D55): bovenaan kies je een product, dan zie je de stappen van dat product en hun grenzen, met Ondergrens en Bovengrens als aparte kolommen (D82). Ook via een Excel-sjabloon: downloaden, aanpassen, inlezen met een controle vooraf (D46); het tweede blad bevat de grenzen per product |
| Medewerkers, pc's | Medewerkers in drie blokken (operators en ploegleiders, Kwaliteit, overige accounts) met naam, ploeg en account (D77); aanmaken, wijzigen, uitzetten, een wachtwoord van de beheerder is tijdelijk (D61); per pc de stappen |
| Grondstoffen, diensten en ploegen, oorzaken van stilstand | De keuzelijsten en tijden voor de invoer; het rooster van ploegen A–E per divisie, met per dag en dienst wie werkt (D76) |
| Bedrijfsgegevens | Naam, adres en verklaring op het certificaat |
| Opmerkingen | Wat gebruikers via "Iets melden" doorgaven; afhandelen met een notitie (D62) |
| Pilotoverzicht | Hoe de invoer in de pilot loopt: per dag, per pc, per veld, geweigerde invoer; startdatum en grens voor "te laat" (D66). De productiemanager ziet het bij Manufacturing Operations |
| Logboek | Elke wijziging: wie, wanneer, oud en nieuw (wachtwoorden nooit) |
| Server | Versie, schemaversie, laatste back-up en hersteltest, waarschuwingen |

Er blijft altijd minstens één actieve beheerder. Niets wordt verwijderd, alleen uitgezet.

### Overal
- **Hulp** per rol staat in het invoerscherm (in de balk, ook zonder verbinding) en in de portalen (vaste balk en startpagina), en is per rol af te drukken als één A4 (D59). De tekst staat in `gedeeld/hulp.ts`.
- **Meldingen** maakt de database zelf: waarde buiten grens, beoordeling, keurresultaat, afwijkend lot, storing (D33).
- **Naar Excel** staat boven elke tabel in de portalen (D39), bij langere tabellen met **Filteren** ernaast; op elke kolomkop kun je klikken om te sorteren (D83).
- **Wandscherm:** per stap bezig, klaar en gepland, met de kerncijfers van vandaag; per hal via `#/wandscherm/Hal 1`; voor één of enkele stappen via `#/wandscherm/stappen/PS3,PS4` of de knop "Stappen kiezen" onderin (grotere kaarten, cijfers over die stappen). **Wandscherm Kwaliteit** voor het lab via `#/wandscherm/kwaliteit` of de link "Kwaliteit" onderin: wat op Kwaliteit wacht (keuringen en batches in beoordeling, oudste eerst, gele rand als het langer duurt dan normaal), de afwijkingen van vandaag en de kerncijfers van vandaag (D72). Een tv met een schermaccount onthoudt zijn keuze; `#/wandscherm/alle` zet hem terug. Log in met een account met rol scherm (blijft 30 dagen ingelogd) en zet de browser op volledig scherm (D30). Het wandscherm past zich aan het formaat aan zonder scrollen; een schermaccount meldt af met de kleine knop rechtsonder (D81).

## Draaien

| Waar | Hoe | Meer |
| --- | --- | --- |
| Laptop (proof of concept) | `tools/maak_laptoppakket.sh <map> windows` bouwt `batch-gui-laptop-<versie>-windows.zip` met Node.js, PostgreSQL en de Visual C++-runtime erin; uitpakken en `START.bat` (D27) | [`tools/pakket/README.md`](tools/pakket/README.md) |
| Fabrieksserver | `tools/maak_serverpakket.sh` bouwt `batch-gui-server-<versie>.zip` | [`docs/SERVER.md`](docs/SERVER.md) |
| Historische browserdemo | Bron in `demo/`; niet ondersteund en geen bouw- of acceptatieverplichting (D99) | — |
| Ontwikkelen | zie hieronder | — |

Beheertools op de server (lezen `instellingen.json`, `BATCHGUI_INSTELLINGEN` of `--instellingen <pad>`):

| Opdracht | Wat |
| --- | --- |
| `node tools/start-server.mjs` | applicatie starten (controleert eerst de schemaversie) |
| `node tools/migreer.mjs [--status]` | database aanmaken of bijwerken met `db/migraties/` en `db/rechten.sql` |
| `node tools/backup.mjs` | back-up maken en oude opruimen (48 uur, 30 dagen, 12 maanden); ruimt ook inlogpogingen en geweigerde invoer ouder dan 90 dagen op |
| `node tools/herstel.mjs --controle` / `<bestand>` | hersteltest of echt herstel |
| `node tools/beheerder.mjs` | eerste beheerder, of noodsleutel bij een vergeten wachtwoord (D28) |

## Ontwikkelen

Databasewijzigingen (D135): voeg een genummerde migratie toe en voer `python3 tools/generate_schema.py` uit. Het volledige schema is gegenereerd, niet handmatig te wijzigen. Controleer met `python3 tools/generate_schema.py --check`, `python3 tests/test_schema_generation.py` en `tests/test_migraties.sh`. De generator vereist alleen Python 3; geen database voor de tekstcontrole.

### Mappen
| Map of bestand | Wat |
| --- | --- |
| `db/schema.sql` | Tabellen, regels (triggers) en acties in schema `fabriek`; gelijk aan alle migraties samen |
| `db/migraties/` | Genummerde database-updates (D23); nooit achteraf aanpassen |
| `db/rechten.sql` | Rechten van de applicatiegebruiker `mes_app` (D24/D91; bestaande login tijdelijk compatibel) |
| `db/seed_config.sql` | Stappen, voorbeeldvelden, operators, pc's, producten, grondstoffen, diensten, ploegen met rooster, oorzaken (geen accounts) |
| `db/seed_accounts_demo.sql` | Fictieve testaccounts |
| `db/seed_demo.sql` | Kleine fictieve productie voor de invoertest |
| `tools/testdata/` | Generator van de vaste fictieve MES-testdata (`maak.sh`, #151) |
| `api/` | API (Fastify, TypeScript); `api/openapi.json` is de volledige beschrijving |
| `invoer/` | Invoerscherm (PWA) |
| `portaal/` | Portalen en wandscherm |
| `gedeeld/` | Onderdelen die invoerscherm en portalen delen, waaronder `tokens.css` (alle kleuren, afstanden, tekstgroottes en rondingen) en `knoppen.css` (bezig-stand en klikzone) |
| `demo/` | Historische browserdemo; buiten verplichte scope |
| `tools/` | Pakketten bouwen, beheertools, versie zetten |
| `tests/`, `api/test/`, `invoer/e2e/`, `portaal/e2e/` | Tests |

### Database en regels
Alle regels zitten in de database (D9); de API vertaalt ze naar leesbare meldingen (422).

| Actie | Doet |
| --- | --- |
| `start_stap(stapcode, batch, lot, pc, operator)` | Opent een stap; controleert volgorde, niveau en status |
| `rond_stap_af(registratie)` | Rondt af als alle verplichte velden zijn ingevuld |
| `maak_lot(lotnummer, 4 batches, pc, operator)` | Oude lotvorming zonder recept. Niet meer via de app (D191); alleen voor de eigenaar, om historische lots in tests na te bouwen |
| `start_herbewerking(lot, stapcode, reden, pc, operator)` | Lot terug naar een lotstap; alle volgende stappen opnieuw |
| `plan_batches(aantal, dag, product, opmerking, door)` | Plant batches en geeft de volgende vrije nummers |

- Waarden gaan via `INSERT INTO waarde`; markering (ok, buiten tolerantie, buiten grens) en een kopie van de grenzen vult de database zelf in. Correcties zijn een nieuwe waarde met `vervangt_waarde_id`.
- Besluiten gaan via `batch_besluit`: in beoordeling zetten (ploegleider of Kwaliteit), OK of NOK (alleen Kwaliteit). Bij NOK wordt een open stap afgebroken.
- Tolerantie is absoluut of een percentage van de setting. Nummers: `B-JJJJ-nnnn` en `L-JJJJ-nnnn`.
- Apparaten sturen een eigen `id` (UUID) mee; opnieuw versturen maakt geen dubbele records.
- Alle dagen, weken en diensten worden gerekend in de tijdzone van de fabriek (`fabriekstijdzone()`, D44); tijden zijn opgeslagen met tijdzone.
- De wachtrij stuurt het moment van invoer en de operator mee; de API zet dat moment in `fabriek.moment` en de database begrenst het (`apparaat_moment()`, D43). Starten, afronden, meetwaarden en grondstoffen gebruiken dat moment; de aankomst op de server staat in `gestart_ontvangen_op`, `afgerond_ontvangen_op` en `ontvangen_op`.

### API starten
```
cd api && npm install && npm run build
set DATABASE_URL=postgres://mes_app@localhost:5432/batchgui
set JWT_GEHEIM=<willekeurige tekst van minstens 32 tekens>
npm start
```
Inloggen: `POST /auth/login` met gebruikersnaam, wachtwoord en (op het invoerscherm) de pc-naam. Een eigen account van een operator of ploegleider krijgt meteen zijn naam in het token; alleen het oude gedeelde account kiest daarna een naam (`POST /auth/operator`, D53). Van de startpagina naar het invoerscherm: `POST /auth/pc` geeft hetzelfde account met de pc erbij (D54). Invoeren kan alleen met een pc in het token. Het token gaat mee als `Authorization: Bearer <token>`.

### Testdata
Eén vaste fictieve MES-dataset (#151, D132, ontwerp in [docs/mes/TESTDATA.md](docs/mes/TESTDATA.md)): `tools/pakket/testdata.sql`. Het laptoppakket en de schermtests laden hem en schuiven alles op tot nu (`tools/pakket/naar_nu.sql`). Opnieuw maken (na iedere migratie, eventueel gebundeld vóór de zware tests; D136 en de [centrale teststrategie](docs/project/TEST-STRATEGY.md) zijn leidend):
```
tools/testdata/maak.sh 90        # PGHOST/PGPORT/PGUSER (superuser); MES_APP_WACHTWOORD als mes_app een wachtwoord heeft
```
De generator (`tools/testdata/genereer.ts`) doet alles via de echte API als `mes_app`, met persoonlijke sessies van de MES-demo-identiteiten (ook `mes.operator.b` t/m `g` en `mes.supervisor.b`): recepten met MOC, beoordeling en vrijgave (PRD-A krijgt halverwege revisie 2, PRD-B een afgekeurde ronde), weekplanning met work requests en job orders, dagelijkse werkvrijgave, uitvoering van de Control Recipe-stappen, lots uit work requests, keuringen, beoordelingen, herbewerkingen, stilstand en overdrachten. Ingebouwde patronen: S5.1 loopt op, `mes.operator.f` weegt twee weken te zwaar in PS9, een natte week met te hoog vochtgehalte. De tijd wordt nagebootst (live maken, daarna terugzetten).

### Testen

Volg de [centrale teststrategie](docs/project/TEST-STRATEGY.md) voor de actuele testniveaus, commando's, geïsoleerde fixtures, CI-labels en acceptatiepoorten. Draai gerichte tests tijdens ontwikkeling en de volledige suites bij technische acceptatie. De SQL-suite is destructief: uitsluitend op een exclusieve fictieve testomgeving. De API-tests gebruiken een beperkte `mes_app`-verbinding en een afzonderlijke eigenaarverbinding voor fixtures. Voor een afzonderlijke schermtest geldt de centrale fixture- en lifecycleprocedure, niet willekeurig hergebruik van een bestaande database.

### Versies
Eén versienummer voor het hele platform (D17), in `VERSIE`; zetten met `tools/zet_versie.sh <versie>`. Een release wordt uitsluitend op aanvraag gemaakt (`release.yml`), na acceptatie van de exacte inhoud, met het Windows-laptoppakket als bijlage (D88). Tussentijdse wijzigingen staan onder Unreleased. Downloaden: repository → Releases → versie → Assets. Wat er per versie veranderde: [`CHANGELOG.md`](CHANGELOG.md).


**Ontwikkelstand fase 6.1 (concept):** WP5.2b #24 bevat intern toepassingsgebonden voltooiingscontract schema 0207 (inclusief downstream-herwerkinvalidatie; gerichte CI groen); geen operationele vrijgave van herhaalde routes. WP7 #28 reserveert technische naamgevingsharmonisatie (D137) vóór de eindpoort. Geen releaseclaim.
