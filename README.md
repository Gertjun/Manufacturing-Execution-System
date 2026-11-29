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

De opbouw van de database als plaatje: [`docs/DATABASE.md`](docs/DATABASE.md) (automatisch gemaakt uit `db/schema.sql`, D84). Handleidingen voor een bepaalde lezer: [`docs/SERVER.md`](docs/SERVER.md) (IT installeert de fabrieksserver), [`docs/PRAKTIJKTESTS.md`](docs/PRAKTIJKTESTS.md) (de tests met echte apparaten en het fabrieksnetwerk, #33), [`tools/pakket/README.md`](tools/pakket/README.md) (het laptoppakket, gaat mee in de zip) en [`CLAUDE.md`](CLAUDE.md) (werkafspraken voor Claude).

## Stand

Bijgewerkt: 29 november 2026 · versie **0.64.0** (officieel uitgebracht).

- **Ontwikkeling:** fase 1 gepubliceerd als v0.63.0; fase 2 en 3 technisch geaccepteerd en gemerged, schema 0129. Windows-praktijktest W01–W12 uitgevoerd; 11 blokken geslaagd binnen hun uitgevoerde scope, W10 met fysieke 4K-beperking. Functioneel geaccepteerd op 27 november 2026 op bron 33b7a91, inclusief beperkingen en 14 verbeterpunten ([functionele acceptatie PR #9](https://github.com/Gertjun/Manufacturing-Execution-System/pull/9#issuecomment-7217036681)); officieel gepubliceerd op 27 november 2026 ([release v0.64.0](https://github.com/Gertjun/Manufacturing-Execution-System/releases/tag/v0.64.0)). Zie ROADMAP en ACCEPTANCE-CRITERIA. D110: structurele MBR Excel-import/export geparkeerd; ISA-model leidend.
- **Databaseplaatje:** schema 0170 (123 tabellen en 275 relaties), technische SVG's uit Diagramcontrole-generatie op `3e261b1` (archief-SHA-256 gecontroleerd). Vóór release opnieuw verifiëren op de geaccepteerde tree (D115-aanvulling).
- **Omgevingen:** Windows-laptoppakket en PostgreSQL leidend; browserdemo historisch en buiten verplichte scope (D99). Alleen fictieve gegevens.
- **Open:** fase 4 en 5 technisch geaccepteerd en gemerged (fase 5: merge `b44f097`, schema 0170). Fase 6 loopt in concept-PR #16 op `feature/mes-phase-6`, schema 0185: R-F5-01 (0171, D123); C1–C7 met voorwaarden (D124, `docs/mes/CONTROL-RECIPE-EXECUTION.md`); #120 gebouwd: koppeling recept ↔ uitvoering (0172–0174), Control Recipe bij werkvrijgave (0175), startbaseline en kwalificatie (0176), conflictproces en gesloten operatorroute (0177–0178), gecontroleerde wijzigingen na start met autorisatiematrix §15 (0179), invoer met Control Recipe-waarden §16 (0180). Gericht groen op `6ef658d`: baseline [1009](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46259495896) (2387/2387 SQL, 137/137 API, security 16/16, upgrade 0035→180 en 0129→180) en volledige schermsuite `scherm-test` [1010](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46259523755). #149 (klasse 1 en 2, D125/D126) gebouwd in 0181: CI baseline [1013](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46265824505) op `4d44c4d` (database ongewijzigd daarna), volledige `scherm-test` [1016](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46268276803) en `scherm-formaten-uitgebreid-test` [1017](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46268316410) op `bf3c555` groen; #150 opgelost. #142 gebouwd in 0182 (D127): baseline [1021](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46285167072) en `scherm-test` [1022](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46285197172) op `01ce887` groen. #121 gebouwd in 0183 (D128): instructies bevestigen vóór afronden, middelenblokkade per stap, vasthouden door de ploegleider (scherm Batchuitvoering), ISA-88-status en einde job order; CI baseline [1025](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46296247088) en `scherm-test` [1026](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46296247419) op `df466af` groen. #122 gebouwd in 0184 (D129): offline werkpakket, tijdstipregel bij synchronisatie, eigen zaken; CI 1028/1029 op `3dc299e` groen. #104/#105 gebouwd in 0185 (D130): route volgens de Control Recipe en lot uit een work request in de lotstap; lokaal 2615/2615 SQL, 143/143 API, Chrome planning, flow en productie groen; CI 1031/1032 op `d552d14` groen. Volgende in fase 6: #104/#105, #147 vóór pilot (D120/C5), #148 ketenregressie, DOC6; daarna integrale audit en testreview. D119: Windows-praktijkacceptatie fasen 4–6 na fase 6. Geen nieuwe release of pilotvrijgave. Zie ROADMAP en ACCEPTANCE-CRITERIA.
- **Releases:** uitsluitend op aanvraag na acceptatie. Fase 1 is uitgebracht; fase 2 en 3 gepubliceerd als v0.64.0 (D111). Fasen 4 en 5 technisch gemerged; gezamenlijke release fasen 4–6 na praktijkacceptatie en afzonderlijke toestemming (D119).

**Links**
- Code: https://github.com/Gertjun/Manufacturing-Execution-System (privé)
- Browserdemo (historische momentopname, niet ondersteund): https://claude.ai/artifact/AvBGewCSnACg6h6CeUKZQN
- Invulblad praktijktests (blijft actueel, de uitkomsten van #33): https://claude.ai/artifact/WQn3YnEVcuy5W5ieXenwRg
- Projectdocument in het Claude-project: `claude/architectuur-en-besluiten.md` (korte instap met links)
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
- Stap 1: een geplande batch starten (een ongeplande batch is een uitzondering). Stap 16: 4 batches samenvoegen tot een lot, volgens het lotvoorstel of met een reden.
- Grondstofpartijen invoeren, stilstand melden en beëindigen, ploegoverdracht schrijven, etiketten printen, scannen met een handscanner.
- Ploegleiders corrigeren waarden en zetten een batch in beoordeling; ze zien ook de meldingen.
- **Uitvoeringskeuze (#149):** heeft het recept vooraf goedgekeurde keuzes voor een parameter van de stap, dan kiest de gekwalificeerde uitvoerder er vóór de start één (knop Uitvoeringskeuze bij de batch, alleen met verbinding). Aanpasbare instructies past de ploegleider aan in Manufacturing Operations → Wijzigingen Control Recipe.
- **Instructies (#121):** bij een batch met Control Recipe staan boven de velden de instructies van de stap uit de geldende revisie en het toegewezen middel. Instructies met bevestigingsplicht vink je af met "Gelezen en uitgevoerd" (ook zonder verbinding); de stap afronden kan pas als alles bevestigd is. Houdt de ploegleider de batch vast (portaal Manufacturing Operations → Batchuitvoering), dan rond je de lopende stap af, maar start er geen nieuwe tot hij vrijgeeft.
- **Offline werkpakket (#122):** met verbinding bewaart het invoerscherm per vrijgegeven batch met Control Recipe de receptwaarden, instructies en middelen op de pc ("Offline geldig tot …", hoogstens 12 uur, gewist bij afmelden). Zonder verbinding, ook na herladen, kun je die batches starten en invullen; bij synchronisatie toetst de server alles opnieuw. Eigen geweigerde acties staan onder Verzenden → "Mijn zaken ter beoordeling".
- **Twee keer ingevuld:** vullen twee mensen hetzelfde veld of dezelfde grondstof in, dan blijft de eerste staan en staat de tweede als conflict bij het veld; een ploegleider (bij een veld van Kwaliteit: Kwaliteit) kiest welke blijft (D75).
- **Iets melden:** in de balk van het invoerscherm (ook zonder verbinding, via de wachtrij) en onderaan het menu van de portalen; de beheerder ziet ze bij Beheer → Opmerkingen en handelt ze af (D62).
- **Nainvoeren van papier:** lag de invoer stil, dan voert de ploegleider of beheerder de stap later in via de tegel "Nainvoeren (papier)", met de tijden van het papier (tot 7 dagen terug); daar ook de lege formulieren per stap (D60).
- **Overnemen:** een open stap kan iedereen met een invoerrol afmaken, ook die een ander op een andere pc startte ("Afmaken" bij Bezig). Vastgelegd wordt wie startte en waar, en wie afrondde en waar (D60).
- **Zonder verbinding** gaat de invoer door: alles wordt op de pc bewaard en daarna op volgorde verstuurd, met het moment van invoer en de naam van wie het invoerde (D43). De statusbalk toont hoeveel acties wachten; afmelden met wachtende acties vraagt eerst om bevestiging. Correcties, besluiten, zoeken en inloggen vragen wel verbinding.

### Portaal Kwaliteit
Bij de analyses en in het lotpaspoort staat in de filterbalk een gele productkeuze: alle producten of één product, onthouden op deze computer (D55, D82). Hetzelfde geldt voor doorlooptijden, productie per week en correcties in Manufacturing Operations.

| Onderdeel | Wat je ziet |
| --- | --- |
| Overzicht | Kerncijfers, afwijkingen per week, velden met de meeste afwijkingen |
| Te beoordelen | Batches in beoordeling; Kwaliteit voert hier OK, NOK of Herbewerken in. Daaronder wat op een meting van Kwaliteit wacht (D58) |
| Lotpaspoort | Eén lot met zijn 4 batches, afwijkingen bovenaan (klik op het resultaat voor de meting, correcties en keurresultaat), grondstofpartijen, afdrukbaar; met etiket en certificaat |
| Certificaat | Analysecertificaat per lot: concept, uitgeven met volgnummer, afdrukken of pdf (D37) |
| Grondstoffen terugzoeken | Op partijnummer: in welke batches en lots zit die partij |
| Regelkaarten | Per veld een regelkaart met signalen en Cpk (D38); onder 20 metingen voorlopig en zonder Cpk |
| Afwijkingen | Alle metingen buiten tolerantie of grens, met filters |
| Trend per veld | Eén veld door de tijd, met tolerantielijnen (oranje, gestreept) en grenzen (rood) |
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
| Batches plannen | Bestaande batches per dag, de dagen onder elkaar, per product de starts tegen de capaciteit. Verschuiven of laten vervallen met reden (D29). Nieuwe batches ontstaan alleen bij de werkvrijgave (D130/L4) |
| Stappen plannen | Per dag en stap welke batches of lots gedaan moeten worden. Bij Toevoegen staat apart wat klaar is, wat op tijd klaar komt en waarvan de vorige stap niet op tijd is; dat laatste mag, met ⚠ (D52) |
| Dagoverzicht | Alle stappen van één dag onder elkaar, met ⚠ waar de vorige stap niet op tijd is (D52); naar een dag springen met de kalender (#97) |
| Batchroute | Per batch die nog niet in een lot zit: per stap klaar, bezig of de geplande dag, met ⚠ en een filter (D52, #48) |
| Lotvoorstellen | Bestaande voorstellen van 4 batches bekijken of laten vervallen; nieuwe komen er niet meer bij (D130/L4) |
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
- **Hulp** per rol staat in het invoerscherm (in de balk, ook zonder verbinding) en in de portalen (menu en startpagina), en is per rol af te drukken als één A4 (D59). De tekst staat in `gedeeld/hulp.ts`.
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

### Mappen
| Map of bestand | Wat |
| --- | --- |
| `db/schema.sql` | Tabellen, regels (triggers) en acties in schema `fabriek`; gelijk aan alle migraties samen |
| `db/migraties/` | Genummerde database-updates (D23); nooit achteraf aanpassen |
| `db/rechten.sql` | Rechten van de applicatiegebruiker `mes_app` (D24/D91; bestaande login tijdelijk compatibel) |
| `db/seed_config.sql` | Stappen, voorbeeldvelden, operators, pc's, producten, grondstoffen, diensten, ploegen met rooster, oorzaken (geen accounts) |
| `db/seed_accounts_demo.sql` | Fictieve testaccounts |
| `db/seed_demo.sql` | Kleine fictieve productie voor de invoertest |
| `tools/genereer_testdata.py` | Maanden fictieve productie met ingebouwde afwijkingen |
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
| `maak_lot(lotnummer, 4 batches, pc, operator)` | PS16: alleen met 4 batches die PS1–PS15 afrondden |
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
set DATABASE_URL=postgres://postgres@localhost:5432/batchgui
set JWT_GEHEIM=<willekeurige tekst van minstens 32 tekens>
npm start
```
Inloggen: `POST /auth/login` met gebruikersnaam, wachtwoord en (op het invoerscherm) de pc-naam. Een eigen account van een operator of ploegleider krijgt meteen zijn naam in het token; alleen het oude gedeelde account kiest daarna een naam (`POST /auth/operator`, D53). Van de startpagina naar het invoerscherm: `POST /auth/pc` geeft hetzelfde account met de pc erbij (D54). Invoeren kan alleen met een pc in het token. Het token gaat mee als `Authorization: Bearer <token>`.

### Testdata
```
psql -f db/schema.sql && psql -f db/seed_config.sql && psql -f db/seed_accounts_demo.sql
python3 tools/genereer_testdata.py "host=localhost user=postgres dbname=batchgui" --dagen 90
```
Ongeveer 540 batches en 130 lots, via dezelfde databaseregels als echte invoer, met ingebouwde afwijkingen (S5.1 loopt op, een operator weegt te zwaar, een natte week met herbewerkingen), planning, stilstand en overdrachten.

De testdata in het laptoppakket (`tools/pakket/testdata.sql`) maak je daarna met
`pg_dump --data-only --schema=fabriek --inserts --rows-per-insert=500 --exclude-table=fabriek.schema_versie --exclude-table=fabriek.onderhoud_log --exclude-table=fabriek.inlogpoging`.

### Testen
Vóór elke push (zie ook `CLAUDE.md`):

| Wat | Hoe | Op GitHub |
| --- | --- | --- |
| Roadmap bij met de laatste versie | `tests/test_roadmap.sh` | ja |
| Databaseregels | `python3 tests/test_regels.py "<verbinding>"` (leegt de database) | ja |
| API | `cd api && npm test` met `TEST_DATABASE_URL` en `TEST_APP_DATABASE_URL` (voor `mes_app`) | ja |
| Schema en migraties gelijk | `tests/test_migraties.sh` | ja |
| Plaatje van de database bij (`docs/DATABASE.md`, D84) | `tests/test_schema_plaatje.sh` | ja |
| Beheertools | `tests/test_tools.sh` | ja |
| Opruimschema back-ups | `node --test tests/rotatie.test.mjs` | ja |
| Laptoppakket | `tests/test_laptoppakket.sh` (als gewone gebruiker) | ja |
| Schermtests in Chrome: invoerscherm en alle portalen (PostgreSQL) | `tests/test_schermen.sh` (met `DATABASE_URL`; zet zelf telkens de juiste testdata klaar). Eén test los: `cd portaal && node e2e/<naam>.mjs` (formaten: alle schermen in zes formaten van telefoon tot pc, D64; portaal, productie, wandscherm, grondstoffen, meldingen, certificaat, regelkaarten, excel op verse testdata; hulp vraagt alleen de testaccounts; nalevering op verse testdata; beheer, planning en sjabloon zetten zelf hun database klaar) | ja |

### Versies
Eén versienummer voor het hele platform (D17), in `VERSIE`; zetten met `tools/zet_versie.sh <versie>`. Een release wordt uitsluitend op aanvraag gemaakt (`release.yml`), na acceptatie van de exacte inhoud, met het Windows-laptoppakket als bijlage (D88). Tussentijdse wijzigingen staan onder Unreleased. Downloaden: repository → Releases → versie → Assets. Wat er per versie veranderde: [`CHANGELOG.md`](CHANGELOG.md).
