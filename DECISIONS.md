# Besluiten – waarom is iets zo gekozen

> **Dit bestand:** de besluiten en waarom. Alleen aanvullen: oude besluiten pas je niet aan, een nieuw besluit vervangt een oud ("vervangt D3").
> **Niet hier:** wat er gebouwd is → [`CHANGELOG.md`](CHANGELOG.md); wat er nog moet → [`ROADMAP.md`](ROADMAP.md).

Besluiten die een volgende sessie moet kennen. Oude besluiten pas je niet aan; een nieuw besluit vervangt een oud ("vervangt D3"). D1–D16 zijn achteraf vastgelegd uit de gesprekken van november 2026.

### D1 – Alleen fictieve gegevens (nov 2026)
- **Besluit:** we bouwen en testen met fictieve gegevens. Echte fabrieksgegevens komen pas in de pilot (versie 1.0.0).
- **Waarom:** veiligheid en vertrouwelijkheid.

### D2 – 18 processtappen, lot van 4 in PS16 (nov 2026)
- **Besluit:** 18 stappen ("Process Step 1…18"). Stap 1–15 per batch, PS16 voegt 4 batches samen tot 1 lot, PS17–18 per lot. De traceerbaarheid naar de batches blijft altijd bestaan.
- **Waarom:** als een klant vraagt wat er met een lot is, moet snel te zien zijn of er afwijkingen waren bij een van de batches.

### D3 – Veldcodes S{stap}.{veld} (nov 2026)
- **Besluit:** velden per stap zijn configuratie met codes als S3.2. Elk veld heeft daarnaast een interne ID; codes worden nooit hergebruikt.

### D4 – Herbewerking (nov 2026)
- **Besluit:** een lot kan terug naar een eerdere lotstap (bijv. opnieuw drogen) en doorloopt daarna alle volgende stappen opnieuw. Sinds 0.35.0 ook een batch, en alleen met een opdracht van Kwaliteit of de productiemanager: zie D57.

### D5 – Lot alleen zonder open stappen; afkeur na overleg (nov 2026)
- **Besluit:** PS16 kan geen lot maken als een batch nog open stappen heeft. Een afgekeurde batch wordt na overleg fysiek afgevoerd; de gegevens blijven bewaard.

### D6 – Eén operatoraccount, correcties door ploegleider (nov 2026) — *gedeeld account vervalt met #49, zie D53*
- **Besluit:** operators loggen in met één gedeeld account en kiezen daarna hun naam. Waarden corrigeren mag alleen een ploegleider of hoger; het origineel blijft zichtbaar.

### D7 – Beoordeling en keurresultaat (18 nov 2026)
- **Besluit:** een ploegleider of Kwaliteit zet een batch in beoordeling. Alleen Kwaliteit voert het keurresultaat in: OK = vrijgave voor de volgende stap, NOK = afkeur. Bij NOK wordt een openstaande stap automatisch afgebroken, met de reden erbij. Sinds 0.35.0 is er een derde keurresultaat, herbewerken (D57); de productiemanager mag ook in beoordeling zetten.

### D8 – Lokaal, offline, in de browser (nov 2026)
- **Besluit:** alles draait op een lokale server in het fabrieksnetwerk, zonder internet. Schermen in de browser op Windows-pc's; het invoerscherm werkt offline met een wachtrij. Later installeerbare apps moet mogelijk blijven.

### D9 – Node.js + TypeScript, PostgreSQL, regels in de database (nov 2026)
- **Besluit:** API in Node.js/TypeScript (Fastify, OpenAPI), PostgreSQL. Alle bedrijfsregels zitten in de database; de schermen bevatten geen bedrijfslogica.
- **Waarom:** dezelfde regels gelden voor elk scherm en elke toekomstige app.

### D10 – Eén platform met een portaal per afdeling (nov 2026) — *invoerscherm wordt een portaal met #50, zie D54*
- **Besluit:** één applicatie met één login en per afdeling een portaal (Kwaliteit, Productie, Beheer; Planning later). Het invoerscherm blijft een aparte, eenvoudige app op hetzelfde platform. Nieuwe afdelingen meldt Geert.

### D11 – Beheer: logboek en altijd een beheerder (18 nov 2026)
- **Besluit:** elke wijziging aan stappen, velden, accounts, operators en pc's komt in een logboek; wachtwoorden nooit, alleen dat ze opnieuw zijn ingesteld. Er blijft altijd minstens één actieve beheerder. Niets wordt verwijderd, alleen uitgezet; gebruikersnamen liggen vast.

### D12 – Geen analyses per operator zonder besluit (nov 2026)
- **Besluit:** analyses per persoon zijn bewust niet gebouwd. Geert beslist of dat gewenst is (zie `WISHLIST.md`).
- **Waarom:** gevoelig voor medewerkers en mogelijk de ondernemingsraad.

### D13 – Laptoppakket voor lokaal testen (18 nov 2026)
- **Besluit:** `tools/maak_laptoppakket.sh` maakt een pakket met `START.bat`; alleen Node.js en PostgreSQL nodig. Standaard alleen bereikbaar op de laptop zelf.

### D14 – Browserdemo alleen als demo (18 nov 2026)
- **Besluit:** `demo/` draait het platform in de browser (PGlite), als privépagina op claude.ai. Bedoeld om te laten zien waar we staan, niet als opzet voor de fabriek.

### D15 – Privé GitHub-repository (18 nov 2026)
- **Besluit:** de code staat in `Gertjun/batch-input-gui` (privé), branch `main`.

### D16 – Claude pusht zelf naar main (18 nov 2026)
- **Besluit:** Claude haalt de code aan het begin uit `Gertjun/batch-input-gui`, test, en pusht nieuwe versies zelf naar `main`, net als bij Geerts apps.

### D17 – Versienummering MAJOR.MINOR.PATCH, elke wijziging een versie (18 nov 2026)
- **Besluit:** één versienummer voor het hele platform. MAJOR als iemand iets moet doen buiten de schermen om (alle pc's tegelijk bijwerken, database-omzetting met stilstand, opnieuw instellen); MINOR voor een nieuwe functie; PATCH voor een kleine verbetering of foutoplossing. Elke wijziging krijgt een eigen versie met changelog en wishlist. Tot de pilot blijven we onder 1.0; 1.0.0 is de start van de pilot.
- **Waarom:** dezelfde afspraak als in Geerts andere projecten.

### D18 – Oudere invoerschermen blijven werken (18 nov 2026)
- **Besluit:** een nieuwere server accepteert ook invoer uit een oudere versie van het invoerscherm (offline wachtrij). Kan dat niet, dan is het een MAJOR-versie met de duidelijke melding "werk alle pc's bij".
- **Waarom:** zelfde gedachte als bij Vaste Lasten (een ouder apparaat mag niet stukgaan); in de fabriek kan een pc offline zijn tijdens een update.

### D19 – Tags en releases automatisch, nooit achteraf wijzigen (18 nov 2026)
- **Besluit:** de workflow `release.yml` maakt voor elke nieuwe versie op `main` een tag `v<versie>` en een GitHub Release met de tekst uit `CHANGELOG.md`. Bestaande tags en releases worden nooit gewijzigd of verwijderd.
- **Waarom:** zoals bij PWA-Core; bovendien kan Claude zelf geen tags pushen.

### D20 – Werkafspraken overgenomen uit de andere projecten (18 nov 2026)
- **Besluit:** `CLAUDE.md`, `NOTES.md`, `DECISIONS.md`, `WISHLIST.md` en `CHANGELOG.md` volgen dezelfde opzet als bij Geerts apps. Automatische tests op GitHub bij elke push, met externe Actions op een vaste commit-SHA.
- **Niet overgenomen:** het werken via branches en pull requests uit PWA-Core (daar is het een gedeelde basis voor vijf apps; hier is één project, zoals bij de apps: direct naar `main`). PWA-Core-pinning en SHA-256-controles van core-bestanden zijn hier niet van toepassing.

### D21 – Inrichting fabrieksserver (18 nov 2026, 0.6.0)
- **Besluit (advies, nog te bevestigen door IT):** één virtuele machine (4 vCPU, 8 GB, 100 GB) of een kleine fysieke server met RAID 1 en UPS; Windows Server 2025 (of 2022) als IT alleen Windows beheert, anders Ubuntu Server LTS; PostgreSQL 18, Node.js 26 LTS; https met een certificaat van IT; alleen poort 443 open. Zie het document "Advies fabrieksserver" en `docs/SERVER.md`.
- **Waarom:** de belasting is klein (ca. 5 MB back-up per jaar, analyses onder 0,1 s); het gaat om beschikbaarheid en herstel.

### D22 – Back-ups en hersteltest (18 nov 2026, 0.6.0)
- **Besluit:** elk uur een volledige back-up met `pg_dump` naar een back-upmap op de server; bewaren 48 uur / 30 dagen / 12 maanden; de NAS of de back-upsoftware van IT haalt ze op (de server kan op de NAS niets wissen); nachtelijke kopie buiten het gebouw; elke maand een automatische hersteltest. Resultaten in `fabriek.onderhoud_log`, zichtbaar in Beheer → Server.
- **Waarom:** maximaal een uur werk verlies, herstel binnen een uur; WAL-archivering is bij 6 batches per dag niet nodig.

### D23 – Database-updates via genummerde migraties (18 nov 2026, 0.6.0)
- **Besluit:** wijzigingen aan de database gaan via `db/migraties/NNNN_naam.sql`, uitgevoerd door `tools/migreer.mjs` en vastgelegd in `fabriek.schema_versie`. `db/schema.sql` blijft het volledige nieuwste schema; de test controleert dat beide hetzelfde opleveren. Een applicatieversie start niet op een database met een andere schemaversie.
- **Waarom:** een bestaande fabrieksdatabase mag nooit opnieuw worden opgebouwd; updates moeten herhaalbaar en controleerbaar zijn.

### D24 – Eigen databasegebruiker met beperkte rechten (18 nov 2026, 0.6.0)
- **Besluit:** de applicatie werkt als `batchgui_app`: lezen, invoeren en wijzigen, verwijderen alleen in `pc_stap`, geen wijzigingen aan de opbouw en geen schrijfrechten op het onderhoudslogboek. Migraties, back-ups en herstel draaien als beheerder. Rechten staan in `db/rechten.sql`.
- **Waarom:** een fout of misbruik via de applicatie kan zo geen gegevens of tabellen wissen.

### D25 – Versiemappen en terugdraaien (18 nov 2026, 0.6.0)
- **Besluit:** elke versie wordt op de server in een eigen map uitgepakt; een koppeling `huidig` wijst naar de versie die draait. Terugdraaien = koppeling terugzetten (en zo nodig de back-up van vóór de update terugzetten).

### D26 – Eerst een proof of concept op de laptop, servers later (19 nov 2026, 0.7.0)
- **Besluit:** Geert is geen IT'er en wil eerst een proof of concept laten zien. Alles wordt zo ingericht dat de applicatie zonder IT op zijn Windows-laptop draait. Het inrichten van de fabrieksserver (D21, WISHLIST #10) wacht tot na de proof of concept; het advies en het serverpakket blijven bestaan.
- **Waarom:** snel laten zien wat het platform kan, zonder afhankelijk te zijn van IT.

### D27 – Laptoppakket brengt alles zelf mee (19 nov 2026, 0.7.0)
- **Besluit:** het Windows-laptoppakket bevat Node.js 26 LTS (`runtime\node.exe`, officiële versie, vingerafdruk gecontroleerd tegen nodejs.org), PostgreSQL 18 (`postgres\`, uit het npm-pakket `@embedded-postgres/windows-x64`) en de Microsoft Visual C++-runtime (door Microsoft ondertekend, app-lokaal). Geen installatie, geen beheerdersrechten, geen wachtwoord: de database draait alleen op `localhost` (poort 54329) en wordt via `pg_ctl` netjes gestart en gestopt. Bij elke start een back-up (kopie van de databasemap, laatste 5), terug te zetten met `BACKUP TERUGZETTEN.bat`. Versies en vingerafdrukken staan vast in `tools/maak_laptoppakket.sh`.
- **Waarom:** het lastigste deel van het laptoppakket (PostgreSQL installeren, wachtwoord, service) valt weg; een bedrijfslaptop zonder beheerdersrechten kan het ook draaien.

### D28 – Eerste beheerder en noodsleutel (19 nov 2026, 0.8.0)
- **Besluit:** zonder actieve beheerder vraagt de applicatie bij de start (laptop) of `tools/beheerder.mjs` (server) om de eerste beheerder. Dezelfde tool is de noodsleutel bij een vergeten wachtwoord: alleen te gebruiken op de computer met de database zelf, en vastgelegd in het logboek (wie: "noodsleutel (op de computer zelf)"). Testaccounts met wachtwoord `demo` staan los in `db/seed_accounts_demo.sql` en komen niet in een lege fabriek of op een echte installatie.
- **Waarom:** Geert merkte op dat je zonder beheerder niet in Portaal Beheer kunt om een beheerder te maken; en bekende wachtwoorden horen niet in een echte installatie.

### D29 – Planning: wie nummert, wat ligt vast, en afwijken mag (19 nov 2026, 0.9.0)
- **Besluit:**
  - De planner plant batches per dag; het systeem geeft het batchnummer uit (volgende vrije nummer van het jaar, `plan_batches`). Een geplande batch heeft status `gepland` en wordt `in_productie` zodra de eerste batchstap start. Daarna liggen dag, volgorde en product vast; de opmerking niet. Een geplande batch die nog niet gestart is, kan vervallen (met reden); het nummer wordt niet hergebruikt.
  - Een ongeplande batch (door de operator aangemaakt, met een zelf ingevoerd nummer) blijft mogelijk als uitzondering en is voor de planner zichtbaar als "niet gepland".
  - De planner legt per dag en per stap vast wat er gedaan moet worden (`stapplanning`). Dat is een richtlijn: het invoerscherm toont het en zet het bovenaan, maar weigert niets dat niet gepland is.
  - Lotsamenstelling: de planner stelt 4 batches voor (`lot_voorstel`). De operator mag afwijken, maar dan is een reden verplicht (databaseregel in `maak_lot`). Een voorstel wordt "gevolgd" of "afgeweken" en blijft bewaard.
  - Plannen mogen de rollen planner en beheerder; iedereen mag de planning lezen.
- **Waarom:** antwoorden van Geert: "Systeem nummert door", "Planner stelt voor" en ongeplande batches "Ja, als uitzondering". De fabriek moet kunnen blijven draaien als de planning niet klopt.

### D30 – Wandscherm en schermaccount (19 nov 2026, 0.10.0)
- **Besluit:** het wandscherm is een pagina van de portalen (`#/wandscherm`), alleen om te kijken, zonder menu, verversend elke 30 seconden. Een nieuwe rol `scherm` mag alleen het wandscherm lezen; het token van zo'n account is 30 dagen geldig (anders 12 uur), en bij elke vraag controleert de server of het account nog actief is. "Langer dan normaal" = langer dan 90% van de wacht- of bewerkingstijden van die stap in de laatste 30 dagen (minimaal 15 minuten). Per hal: de stappen van de actieve pc's met die locatie (een pc zonder stappenkeuze telt voor alle stappen).
- **Waarom:** Geerts vraag om een planningsdashboard waarop operators snel zien wat er te doen staat. Een tv mag niet op naam van een persoon ingelogd zijn, en moet dagen kunnen blijven staan.

### D31 – Grondstoffen: partijnummer per stap, net als waarden (19 nov 2026, 0.11.0)
- **Besluit:** de beheerder legt vast welke grondstoffen in welke stap worden ingevoerd (verplicht of niet). De operator voert per grondstof het partijnummer van de leverancier in, met een optionele hoeveelheid. Dezelfde regels als bij waarden: één invoer per registratie, alleen in een open stap, nooit wijzigen of verwijderen, correctie door een ploegleider of beheerder met reden. Een verplichte grondstof hoort bij "afronden" (`rond_stap_af`). Voorraad en ontvangst van grondstoffen houden we niet bij; dat hoort in Exact.
- **Waarom:** terugzoeken van lot naar grondstof en andersom is nodig voor klachten en audits; het partijnummer is wat op de zak of het vat staat.

### D32 – Ploegen en overdracht (19 nov 2026, 0.12.0)
- **Besluit:** ploegen zijn configuratie (code, naam, begin- en eindtijd); `ploeg_van(tijdstip)` bepaalt de ploeg en de dag (een nachtploeg hoort bij de dag waarop hij begint). Een overdracht is een notitie met bijzonderheden en aandachtspunten, vastgelegd met operator, pc en hal; niet te wijzigen, wel aan te vullen. De cijfers van een ploeg worden niet opgeslagen maar uitgerekend uit de registraties. De ploeg van een offline geschreven overdracht volgt het tijdstip op het apparaat (een tijdstip in de toekomst telt als nu).
- **Waarom:** de volgende ploeg moet in één oogopslag zien wat er speelt, ook als de pc even geen verbinding had.

### D33 – Meldingen: door de database, alleen in de schermen (19 nov 2026, 0.13.0)
- **Besluit:** meldingen worden gemaakt door triggers in de database (waarde buiten de grens, besluit over een batch, lot afgeweken van het voorstel), met per melding de rollen voor wie hij is. Gelezen wordt per gebruiker vastgelegd; meldingen worden niet gewijzigd of verwijderd en zijn 30 dagen zichtbaar. Beheerder en analist zien alle meldingen; operators en het wandscherm geen. Er gaat niets per mail, Teams of sms: het platform moet zonder internet werken (WISHLIST #21 als dat later wel mag).
- **Waarom:** regels horen in de database (D9), dus ook "wanneer moet iemand iets weten"; zo krijgt elke invoer (ook offline ingevoerd en later verstuurd) dezelfde melding.

### D34 – Stilstand en beschikbaarheid (19 nov 2026, 0.14.0)
- **Besluit:** stilstand wordt per stap gemeld (één tegelijk per stap), met een oorzaak uit een lijst in vier soorten: storing, wachten, gepland, overig. Een stilstand ligt vast; alleen het einde wordt één keer ingevuld. Tijden komen van het apparaat (offline), een tijdstip in de toekomst telt als nu. Beschikbaarheid per stap = (ploeguren in de periode − geplande stilstand − ongeplande stilstand) / (ploeguren − geplande stilstand). Kwaliteit = gestarte batches die niet zijn afgekeurd. De prestatie (OEE) volgt pas als er normtijden zijn (WISHLIST #22).
- **Waarom:** zonder oorzaak is stilstand niet te verbeteren; door geplande stilstand apart te houden telt schoonmaken niet als verlies.

### D35 – Etiketten en scannen zonder extra software (19 nov 2026, 0.15.0)
- **Besluit:** barcodes in Code 128 (tekenset B), getekend in de browser (SVG) en afgedrukt via het afdrukvenster van de browser: etiketprinter 100 × 50 mm of A4-vel 3 × 7 (63,5 × 38,1 mm). Geen printerstuurprogramma of labelsoftware van het platform. Scannen met een handscanner die als toetsenbord werkt: snelle toetsen (< 50 ms ertussen) gevolgd door Enter buiten een invoerveld gelden als scan. Geen camera-scannen (nog).
- **Waarom:** werkt op elke pc en offline, zonder installatie; handscanners zijn goedkoop en betrouwbaar.

### D36 – Capaciteit: aantal batches per dag, waarschuwen en niet blokkeren (19 nov 2026, 0.16.0)
- **Vervangen (deels) door D69:** de capaciteit per weekdag voor de hele fabriek bestaat niet meer; waarschuwen en niet blokkeren blijft.
- **Besluit:** capaciteit = het aantal batches dat op een dag kan worden gestart, per weekdag, met afwijkende dagen (met reden). Bezet = alle batches op die dag (gepland, of gestart als ze niet gepland waren), zonder vervallen. Boven de capaciteit plannen mag; de planner krijgt vooraf een vraag en daarna een waarschuwing. Capaciteit per stap of machine doen we (nog) niet.
- **Waarom:** de planner moet kunnen kiezen (spoedorder, extra ploeg); het systeem moet het alleen zichtbaar maken. Batches per dag is wat de planner nu ook telt.

### D37 – Certificaat per lot (19 nov 2026, 0.17.0)
- **Besluit:** het certificaat toont de velden die de beheerder "op het certificaat" zet, met de grenzen als specificatie. Per batchkenmerk tonen we laag–hoog en het gemiddelde over de batches; per lotkenmerk de waarde. We gebruiken de laatste afgeronde meting per batch of lot, met correcties. Alleen Kwaliteit (of de beheerder) geeft uit, alleen voor een lot dat gereed is en volledig binnen de specificatie valt, zonder afgekeurde batch (databaseregel plus API). Een uitgegeven certificaat krijgt een volgnummer en de inhoud wordt bewaard (jsonb), zodat een herdruk gelijk blijft als de configuratie later verandert. Pdf maken gaat via het afdrukvenster van de browser.
- **Waarom:** een klant moet een vast document met een nummer krijgen. Een certificaat met een afwijking hoort niet automatisch te ontstaan; dat is een besluit van Kwaliteit buiten het systeem.

### D38 – Regelkaarten (19 nov 2026, 0.18.0)
- **Besluit:** een regelkaart voor individuele waarden (I-kaart): middenlijn = gemiddelde in de gekozen periode, sigma = gemiddeld bewegend bereik / 1,128, regelgrenzen ± 3 sigma. Signalen volgens de vier Western Electric-regels, één signaal per punt. Bij een procesparameter tekenen we gemeten − setting (de setting kan per batch verschillen); bij andere velden de gemeten waarde, en alleen daar Cpk. Grenzen worden per periode uitgerekend, niet vastgelegd; signalen geven (nog) geen melding.
- **Waarom:** een batch is één meting per stap, dus een I-kaart past; zonder extra configuratie direct bruikbaar. Vaste regelgrenzen en meldingen bij signalen kunnen later, als Kwaliteit weet welke velden dat waard zijn.

### D39 – Export naar Excel in de browser (19 nov 2026, 0.19.0)
- **Besluit:** elke tabel in de portalen krijgt een knop "Naar Excel". De browser maakt zelf een echt .xlsx-bestand van de rijen die op het scherm staan (met de gekozen filters en periode), zonder extra bibliotheek en zonder API-aanroep. Getallen in Nederlandse notatie worden getallen in Excel; tekst blijft tekst. Geen CSV.
- **Waarom:** wat je ziet is wat je krijgt, en het werkt offline en op elke pc. CSV opent in een Nederlandse Excel vaak verkeerd (komma's, puntkomma's, datums). Een eigen kleine schrijver voorkomt een afhankelijkheid van een grote bibliotheek.

### D40 – Skills als vast onderdeel van het werk (19 nov 2026)
- **Besluit:** de skillpakketten `coding-skills`, `data` en `claude-for-manufacturing` uit Geerts account horen bij dit project. `CLAUDE.md` zegt per situatie welke skill Claude laadt. De fabrieksskills gebruiken we als vakkennis en controlelijst bij het ontwerpen (OEE, afwijkingen, oorzaakanalyse), niet om echte systemen te koppelen; koppelingen en `onboarding` alleen na akkoord van Geert, nooit met echte gegevens in de repository. Offerte- en CAD-skills vallen buiten dit project. De skills zelf staan niet in de repository; ze komen uit het account.
- **Waarom:** vaste werkwijzen voor de lastige onderwerpen (migraties zonder stilstand, tijd en ploegen, gelijktijdige invoer, statistiek) verkleinen de kans op fouten, en de fabrieksskills geven een tweede blik op functies voor Productie en Kwaliteit.

### D41 – Elk onderwerp op één plek (19 nov 2026)
- **Besluit:** elk document beantwoordt één vraag. README: hoe het in elkaar zit en hoe je het start en test, met bovenaan "Waar vind je wat". NOTES: alleen de stand van nu, in één scherm. WISHLIST: alles wat nog moet gebeuren, ook praktijktests, acties van Geert en open vragen. CHANGELOG: de enige geschiedenis (geen sessielog meer in NOTES). DECISIONS: waarom. Het projectdocument in het Claude-project is een korte instap met een vaste samenvatting van een halve pagina en links; geen kopie van besluiten of functies. Rapporten op claude.ai (advies fabrieksserver, datamodel v1, doorlichting) zijn momentopnamen en worden niet bijgewerkt; wat eruit volgt staat met een nummer in de wishlist. Het Whiteboard toont alleen de fasen.
- **Waarom:** informatie op meerdere plekken raakt uit de pas (NOTES noemde nog 0.9.0 en oude testaantallen). Geert moet op GitHub direct zien waar hij wat vindt; een gesprek in het Claude-project, dat de repository niet kan lezen, moet toch de hoofdlijn kennen.

### D42 – Roadmap in de repository (19 nov 2026)
- **Besluit:** de volgorde, fasen, poorten en globale planning staan in `ROADMAP.md`, met een tijdlijn die GitHub zelf tekent. De roadmap noemt alleen wishlistnummers; wat een punt inhoudt staat in `WISHLIST.md`. Tot de pilot geen nieuwe functies, behalve wat de pilot dichterbij brengt (#35 velden importeren, #36 training). Pilot in één hal, eerste twee weken met papier ernaast, evaluatie na 8 weken. Het Whiteboard wordt een momentopname (vervangt het deel van D41 over het Whiteboard).
- **Waarom:** de volgorde stond verspreid (wishlist, doorlichting, Whiteboard). Eén plek in de repository is zichtbaar voor Geert op GitHub en voor elke sessie. De data zijn schattingen; het tempo hangt vooral af van Geert, IT en de fabriek.

### D43 – Tijdstip en operator van het apparaat (19 nov 2026, 0.20.0)
- **Besluit:** de offline wachtrij stuurt bij elke actie mee wanneer en door wie die is ingevoerd (koppen `x-batchgui-moment`, `x-batchgui-verzonden`, `x-batchgui-operator`). De API corrigeert het moment voor de klokafwijking van de pc (verschil tussen versturen volgens de pc en de servertijd). De database begrenst het: niet in de toekomst, niet ouder dan 7 dagen (dan servertijd), een stap niet vóór de vorige afgeronde stap, afronden en meetwaarden niet vóór het starten. Het moment van aankomst op de server wordt apart bewaard. De operatorkop telt alleen voor invoerrollen; de pc blijft die uit het token. Zonder koppen (oudere invoerschermen) geldt de servertijd en de operator uit het token.
- **Waarom:** offline ingevoerd werk kreeg de tijd van versturen en de naam van wie toevallig was ingelogd, waardoor doorlooptijden, ploegcijfers en de herleidbaarheid niet klopten (doorlichting 19-11-2026). De operatorkop geeft geen extra rechten: op een gedeeld operatoraccount kiest iedereen al zelf een naam uit de lijst.

### D44 – Vaste tijdzone van de fabriek (19 nov 2026, 0.20.1)
- **Besluit:** de tijdzone van de fabriek staat op één plek in de database (`fabriekstijdzone()`, nu Europe/Amsterdam). Een database-update zet hem op de database (als de gebruiker daar eigenaar van is) en de API zet hem in elke transactie. Ploegtijden zijn kloktijden in die tijdzone: het einde van een ploeg is de eindtijd op de (volgende) dag, niet begin plus duur. Tijden blijven opgeslagen met tijdzone; omzetten naar lokale tijd gebeurt bij het rekenen met dagen en ploegen en in de schermen.
- **Waarom:** "vandaag", ploegen en weken hingen af van de instelling van de computer, en een nachtploeg rond de klokwissel werd 8 uur gerekend terwijl hij 7 of 9 uur duurt (doorlichting 19-11-2026). Eén functie maakt het later instelbaar als er een fabriek in een andere tijdzone bijkomt.

### D45 – Inloggen beveiligen (19 nov 2026, 0.21.0)
- **Besluit:** inloggen gaat via de databasefunctie `inloggen()`. Die legt elke poging vast in `inlogpoging` (nooit het wachtwoord) en weigert 1 minuut lang als er voor die gebruikersnaam 5 mislukte pogingen zijn binnen 15 minuten sinds de laatste geslaagde (antwoord 429 met de wachttijd). Gebruikersnamen zijn hoofdletterongevoelig (unieke index op `lower(gebruikersnaam)`); het token krijgt de naam zoals opgeslagen. Nieuwe wachtwoorden: bcrypt sterkte 11 via `wachtwoord_hash()`. De server stuurt bij pagina's een Content-Security-Policy mee (alleen eigen scripts en gegevens; stijlattributen mogen), behalve voor de API-documentatie.
- **Waarom:** zonder grens kon iemand onbeperkt wachtwoorden proberen, en de laagste bcrypt-sterkte maakt een gestolen back-up makkelijker te kraken (doorlichting 19-11-2026). Een wachttijd per gebruikersnaam is eenvoudig en werkt ook offline op de laptop; het nadeel (iemand kan een account een minuut blokkeren) weegt in een fabrieksnetwerk licht.

### D46 – Velden via een Excel-sjabloon (19 nov 2026, 0.22.0)
- **Besluit:** Beheer kan alle velden als Excel-sjabloon downloaden en een aangepast sjabloon inlezen. Inlezen gaat altijd in twee stappen: eerst een controle die alle regels in één transactie echt uitvoert (dus ook de databaseregels) en daarna terugdraait, dan pas opslaan, alleen als geen regel een fout heeft (alles of niets). Via het sjabloon verandert een veld niet van stap of soort (dat blijft een nieuw veld met een nieuwe code, D3), en velden die niet in het bestand staan blijven ongewijzigd: niets wordt uitgezet doordat een regel ontbreekt. Het bestand wordt in de browser gelezen; de server krijgt alleen de regels.
- **Waarom:** de echte velden (#2) zijn het knelpunt voor de pilot. Geert en de procesmensen werken in Excel; een sjabloon dat precies past en vooraf laat zien wat er verandert, voorkomt overtypen en fouten in 18 stappen.

### D47 – Decimalen per veld en een 0 blijft een 0 (20 nov 2026, 0.23.0)
- **Besluit:** elk veld heeft een optioneel aantal decimalen (0–6) dat alleen het tonen bepaalt; de meetwaarde wordt niet afgerond opgeslagen. Leeg = automatisch (tot 3 decimalen). Statistiek op de regelkaart toont één decimaal meer. Velden in de API die een getal of leeg mogen zijn, gebruiken een schema met twee types (`NulGetal`, `NulGeheel`) in plaats van `anyOf`, omdat de invoercontrole van Fastify bij `anyOf [null, getal]` een 0 omzette naar leeg.
- **Waarom:** het certificaat en de regelkaart moeten de afgesproken nauwkeurigheid tonen, ongeacht wat het scherm toevallig afrondt. De omzetting van 0 naar leeg was een stille fout die echte metingen (een setting van 0) zou aantasten.

### D48 – Documenten naar verleden, heden en toekomst (20 nov 2026)
- **Besluit:** vier bestanden houden het project bij. Heden: `README.md`, met bovenaan het blok "Stand" (vervangt `NOTES.md`). Toekomst: `ROADMAP.md`, de enige takenlijst met fasen, poorten en planning (neemt `WISHLIST.md` op). Verleden: `CHANGELOG.md` (wat, met achter elke versie de nummers van de gebouwde roadmappunten; de lijst "Gerealiseerd" vervalt) en `DECISIONS.md` (waarom). Punten houden hun nummer. De valkuilen voor een volgende sessie staan in `CLAUDE.md`. Handleidingen voor een bepaalde lezer blijven apart: `docs/SERVER.md`, `tools/pakket/README.md`, `CLAUDE.md`. Vervangt de indeling van NOTES en WISHLIST in D17, D20, D41 en D42; oudere besluiten die naar "WISHLIST #n" verwijzen, bedoelen nu roadmappunt #n. Geert wil deze indeling ook in zijn andere projecten.
- **Waarom:** zeven bestanden waren te veel en liepen uit de pas (de roadmap noemde nog 0.22.0, de wishlist nog laptoppakket 0.19.0, en "Gerealiseerd" herhaalde de changelog). De indeling sluit aan bij wat in softwareprojecten gebruikelijk is: README voor het heden, changelog en besluitenlog voor het verleden, één takenlijst of roadmap voor de toekomst.

### D49 – Laptoppakket als bijlage bij elke release (20 nov 2026)
- **Besluit:** de workflow `laptoppakket.yml` bouwt na elke release het laptoppakket voor Windows met de code en het bouwscript van die tag, en hangt het als bijlage aan de release. Met de hand gestart maakt hij ontbrekende pakketten van eerdere versies (vanaf 0.7.0; niet 0.14.0 en 0.15.0, die niet gebruikt mogen worden). Een bijlage toevoegen is de enige wijziging aan een bestaande release die mag; tag en tekst blijven zoals ze zijn (aanvulling op D19).
- **Waarom:** Geert wil elke versie zelf van GitHub kunnen downloaden in plaats van een zip in de chat. Het pakket bevat alleen fictieve testdata en testaccounts en de repository is privé.

### D50 – Schermen volgen de UI/UX-richtlijnen, met vijf bewuste afwijkingen (20 nov 2026)
- **Besluit:** nieuwe en gewijzigde schermen volgen `ui-ux-richtlijnen.md` in het Claude-project (Apple HIG, Material Design 3, WCAG 2.2 AA). De review van 0.23.1 leverde #41–#44 op. Bewust anders dan de richtlijnen: (A) het lettertype Atkinson Hyperlegible in plaats van het systeemlettertype; (B) nog geen donkere modus (#46); (C) de markering binnen of buiten tolerantie verschijnt al tijdens het typen; (D) "Klopt dit?" vóór opslaan, afronden, lot samenstellen en keurresultaat in plaats van "Ongedaan maken"; (E) ontworpen voor pc en tablet, niet mobile-first en zonder safe-area — *vervallen sinds 0.43.0, zie D64*.
- **Kanttekening (Geert):** later kunnen er portalen komen waarmee op een telefoon of tablet wordt ingevoerd (#47). Dan vervalt afwijking E voor die schermen.
- **Waarom:** (A) beter onderscheid tussen 0 en O, 1 en l, en het werkt offline; (B) hal en kantoor zijn fel verlicht; (C) de operator moet een afwijking zien vóór hij opslaat; (D) opgeslagen waarden liggen vast en alleen een ploegleider corrigeert (D6, D9); (E) er zijn nu alleen pc's en tablets.

### D51 – Vaste woorden in de schermen (20 nov 2026)
- **Besluit:** "Instelling" (niet "Setting") naast "Gemeten". Een stap heet in lopende tekst "Stap 5" en in tabellen en op tegels "PS5"; een veld heet "S5.1". In de database en de API blijft het `setting`. Alle schermteksten blijven Nederlands; een talenkeuze komt later (#45) en gebruikt deze woorden als basis.
- **Waarom:** één woord per begrip (richtlijnen §12), en Geert wil later meer talen.

### D52 – Planning waarschuwt als de vorige stap niet op tijd is (20 nov 2026, 0.26.0)
- **Besluit:** de database-functie `planning_vorige_stap` zegt per gepland item hoe de vorige stap ervoor staat: klaar, bezig, dezelfde dag gepland, op een eerdere dag gepland die nog komt (in orde), *achter* (stond op een dag die voorbij is en is niet klaar), pas *later* gepland, of *niet gepland*. Bij een lotvoorstel: alle 4 batches klaar of niet. De laatste drie (en "niet alle batches klaar") geven een ⚠ in Per stap, het keuzevenster bij Toevoegen, het Dagoverzicht en de Batchroute. Plannen blijft mogen. De startdag uit Per week telt als planning van de eerste stap.
- **Waarom:** Geert kon een batch in stap 2 plannen terwijl stap 1 nog niet klaar of zelfs niet gepland was, zonder dat hij het zag. Weigeren past niet bij D29: de planning is een richtlijn en de fabriek moet kunnen doordraaien. Geert koos voor waarschuwen.
- **Proef:** om de planning overzichtelijker te maken staan twee overzichten naast elkaar, Dagoverzicht (alle stappen van één dag) en Batchroute (per batch alle stappen). Geert kiest er één (#48).

### D53 – Eigen inlog per persoon, vóór de pilot (20 nov 2026)
- **Besluit:** iedereen logt in met een eigen account (naam en wachtwoord); de beheerder maakt de accounts en kent de rollen toe. Het gedeelde operatoraccount met "naam kiezen" (D6) vervalt; correcties blijven alleen voor ploegleider of hoger. Komt vóór de pilot (#49).
- **Waarom:** met een gedeeld account kan iedereen onder elke naam invoeren; dat is fraudegevoelig en met echte data niet te verdedigen.
- **Let op:** inloggen gaat via de server. Wie al is ingelogd kan offline doorwerken (zoals nu); een pc die offline is bij het begin van een dienst kan niemand nieuw laten inloggen. Dat hoort bij de praktijktests (#33).
- **Uitwerking (0.27.0):** een account van een operator of ploegleider hoort bij één naam in de namenlijst; de registraties blijven op die naam staan, er verandert niets aan het gegevensmodel. Bij de eerste inlog zonder naam maakt de database er een aan. Het oude gedeelde account blijft werken (met naam kiezen) tot de beheerder het uitzet; Beheer → Accounts waarschuwt zolang het aan staat. Zo hoeft niemand iets te doen buiten de schermen om (MINOR, D17).
- **Wachtrij na een persoonswissel:** een pc kan invoer van de vorige persoon nog versturen als die de laatste 7 dagen op die pc heeft ingelogd (database-functie `mag_invoeren_namens`); anders weigert de server en ziet een ploegleider het in de wachtrij. Wie met een gedeeld account invoert, mag zoals vroeger elke naam zonder account gebruiken.

### D54 – Eén app met startpagina; invoerscherm en wandscherm als portaal (20 nov 2026)
- **Besluit:** na het openen eerst inloggen, daarna de portalen waar je account toegang toe heeft. Het invoerscherm (tot nu een aparte app, D10) en het wandscherm (een link onderin, D30) worden portalen. Het portaal Productie krijgt een naam die laat zien dat het voor de productieleiding is (voorstel: Productieanalyse). Het invoerscherm blijft offline werken.
- **Waarom:** Geerts voorstel; één ingang is duidelijker en past bij eigen inlog (D53).
- **Uitwerking (0.27.0):** de server stuurt `/` door naar `/portaal/`, de startpagina met een tegel per onderdeel. Heeft een account maar één tegel (operator: alleen het invoerscherm), dan gaat het daar meteen heen. Het invoerscherm blijft technisch een eigen app op `/invoer/` (offline wachtrij, D10) en neemt de inlog van de startpagina over via `POST /auth/pc`, dat ook telt als inlog op die pc. Inloggen zonder pc mag daarom nu voor iedereen; invoeren vraagt nog steeds een pc. Afmelden geldt voor beide. Het wandscherm is een tegel voor iedereen behalve operators.

### D55 – Producten hebben een eigen route, vóór de pilot (20 nov 2026)
- **Besluit:** per product ligt vast welke stappen het doorloopt en in welke volgorde; stappen kunnen door producten gedeeld worden. Grenzen en toleranties per veld per product; capaciteit per stap en product. In de portalen staat bovenin een productkiezer die onthouden wordt, met ook "Alle producten"; operators kiezen niets, het product volgt uit de batch. Komt vóór de pilot (#51–#53), en vóór de echte velden worden aangeleverd (#2).
- **Waarom:** de pilothal maakt meerdere producten met verschillende stappen; één vaste route van 18 stappen voor alles klopt dan niet, en analyses van producten door elkaar zeggen weinig.
- **Gekozen boven:** een apart keuzescherm voor het product na het inloggen (Geerts eerste idee). Een kiezer bovenin is één klik minder en laat ook "Alle producten" toe, bijvoorbeeld voor de weekplanning.
- **Uitwerking route (0.28.0, #51):** de tabel `product_stap` legt per product de stappen en hun plek vast. Een product zonder regels daar (en een batch zonder product) volgt de standaardroute: alle actieve stappen. Zo hoefde er niets aan bestaande gegevens te veranderen. Een eigen route heeft minstens één batchstap en altijd de lotstap; eerst de batchstappen, dan de lotstap, dan de lotstappen. Binnen die groepen mag de volgorde afwijken van de stapnummers. Alle regels die "de vorige stap" of "alle batchstappen" gebruiken, gaan via de databasefuncties `route`, `route_vorige`, `in_route` en `batch_klaar_voor_lot` (D9). Een lot en een lotvoorstel bestaan uit batches van één product; het lot volgt de route van dat product. Een stap buiten de route weigert de database; de planning weigert niets en waarschuwt "hoort niet bij de route" (D52). De planner beheert de route bij Planning → Producten, net als de producten zelf. Een gewijzigde route geldt meteen, ook voor lopende batches; wat al gedaan is, blijft staan.
- **Uitwerking grenzen en productkiezer (0.29.0, #52):** de tabel `veld_product` geeft een veld voor één product eigen grenzen en tolerantie; een regel vervangt alle vier de waarden, zonder regel gelden die van het veld. Elke stapregistratie onthoudt bij de start het product van zijn batch of lot (`stapregistratie.product_id`), zodat een meting de grenzen van dat product krijgt en analyses snel per product kunnen filteren. De beheerder stelt de grenzen per product in bij Beheer → Stappen en velden (bij de velden, niet bij de producten). De productkiezer staat in het menu alleen bij schermen die per product kunnen: Kwaliteit (overzicht, regelkaarten, afwijkingen, trend, herbewerkingen) en Productieanalyse (doorlooptijden, productie per week, correcties); niet bij werkvoorraad, stilstand, ploegoverdracht, lotpaspoort en planning, die over de hele fabriek gaan. Met "Alle producten" en een veld met grenzen per product staat er geen Cpk en geen specificatielijn: er is dan geen eenduidige specificatie.
- **Uitwerking capaciteit (0.30.0, #53):** de tabel `capaciteit_stap` legt per stap vast hoeveel items hij per dag aankan: batches bij een batchstap, lotvoorstellen bij de lotstap, lots bij een lotstap. Een regel zonder product geldt voor elk product zonder eigen regel. Bij gemengde producten telt elk item voor zijn deel (6 van A met max 8 en 1 van B met max 3 = 108 %); een product zonder capaciteit telt niet mee. Wat telt: de Planning per stap van die dag, plus in de eerste stap van de route de batches die die dag starten volgens de weekplanning (één keer, ook als ze ook per stap gepland zijn). De capaciteit per dag uit 0.16.0 (batches per dag in de weekplanning) blijft bestaan. Net als bij D52 waarschuwt de planning alleen (Planning per stap, Dagoverzicht en weekplanning), hij weigert niets. De planner beheert dit bij Planning → Capaciteit.
- **Grenzen per product in het sjabloon (0.31.0, #73):** het Excel-sjabloon (D46) heeft een tweede blad "Grenzen per product". Anders dan het blad Velden is dat blad de volledige lijst: eigen grenzen die er niet in staan, worden weggehaald (de controle vooraf toont "Weghalen"). Zo kun je een regel weghalen door hem uit het blad te halen. Een bestand zonder dat blad (een ouder sjabloon) laat de grenzen per product ongemoeid. Een nieuw veld krijgt pas bij opslaan een code; grenzen per product voor zo'n veld kunnen pas in een volgende ronde.

### D56 – Kleine verbeteringen na de eerste demo: keuzes die blijven (21 nov 2026)
- **Besluit:** de keuzes hieronder kwamen bij het bouwen van #58, #62 en een foutoplossing in het certificaat; een volgende sessie moet ze kennen.
- **Planning in de ploegoverdracht per dag (0.33.0, #62):** de planning ligt per dag vast, niet per ploeg. "28 / 32 geplande stappen afgerond" staat daarom één keer boven de ploegen en telt alle ploegen samen. Een geplande stap telt als afgerond als de batch of het lot die stap heeft afgerond, ook als dat op een andere dag was; een lotvoorstel als het lot is samengesteld. Dezelfde telling als de stand in Planning per stap.
- **Per dag, week of maand (0.34.0, #58):** de keuze "Groeperen" staat naast Periode bij de schermen met een grafiek of tabel door de tijd (Kwaliteit-overzicht, Doorlooptijden, Productie per week). Standaard per week; de keuze geldt tot de pagina opnieuw wordt geladen, net als de periode. Een week begint op maandag. Dagen, weken of maanden zonder gegevens staan erbij met nul, zodat de as klopt. De API houdt het veld `week` in de antwoorden (het begin van de dag, week of maand), zodat bestaande aanroepen gelijk blijven; nieuw is de parameter `per`. "Afgelopen jaar" is 365 dagen tot en met vandaag.
- **Wandscherm per stap (0.36.0, #54):** de keuze staat in het adres (`#/wandscherm/stappen/PS3,PS4`), zodat een tv een bladwijzer kan hebben; een schermaccount onthoudt het laatste adres op dat apparaat (`#/wandscherm/alle` vergeet het). Geen instelling in Beheer: elke tv kiest zelf. Met gekozen stappen gaan de cijfers bovenin over die stappen, niet over de fabriek.
- **Certificaat volgt de route (0.33.0):** alleen kenmerken uit stappen in de route van het product, met de grenzen van dat product (D55).

### D57 – Herbewerking met opdracht, voor batch en lot; rol productiemanager (21 nov 2026, 0.35.0)
- **Besluit (Geert):** Kwaliteit en de productieleiding beslissen over een herbewerking, voor batches en lots. De productieleiding is een nieuwe rol, **productiemanager**. Een operator start geen herbewerking zonder opdracht. Een batch kan terug zolang hij nog niet in een lot zit; daarna gaat het lot zelf terug (D4).
- **Uitwerking:** tabel `herbewerking` met de opdracht (batch of lot, terug naar stap, reden, wie, wanneer). Per batch of lot hoogstens één opdracht die nog niet gestart is. Zolang die er is, kan de batch of het lot alleen die stap starten, en die start ís de herbewerking: ook een gewone start vanaf een ouder invoerscherm wordt zo de herbewerking (D18). De oude manier (`start_herbewerking`, het lot-scherm van oudere invoerschermen) blijft werken; die wordt vastgelegd als "zonder opdracht". Herbewerkingen van vóór 0.35.0 staan er ook zo in.
- **Stand:** nog te plannen, gepland (er staat een stapplanning voor die stap vanaf de dag van de opdracht), bezig (gestart), klaar (batch weer klaar voor een lot of in een lot; lot weer gereed), gestopt (batch afgekeurd tijdens de herbewerking) of ingetrokken. Een open opdracht vervalt als de batch wordt afgekeurd.
- **Volgorde van batchstappen:** een batchstap telt als gedaan als hij is afgerond en er daarna geen herbewerking begon bij die stap of eerder in de route (`batch_stap_gedaan`). De volgorde gaat op de aankomst op de server, niet op de klok van de pc. Werkvoorraad, "klaar voor een lot", lot samenstellen en de stand in de planning gebruiken dit.
- **Batch in beoordeling:** dan beslist alleen Kwaliteit (D7); het aanmaken van de herbewerking is dan het keurresultaat "herbewerken" en zet de batch terug in productie.
- **Productiemanager:** portalen Productieanalyse (startportaal), Kwaliteit en Planning (kijken); in beoordeling zetten en herbewerkingen aanmaken en intrekken; geen invoerscherm, geen keurresultaat, geen correcties. Krijgt meldingen over beoordelingen, keurresultaten en herbewerkingen.

### D58 – Metingen van Kwaliteit vóór de pilot; de batch wacht op de vrijgave (21 nov 2026, 0.37.0)
- **Besluit (Geert):** de metingen van Kwaliteit komen vóór de pilot in het systeem (#71). Een batch of lot met metingen van Kwaliteit wacht na de stap op Kwaliteit: pas na de vrijgave gaat hij verder. Kwaliteit voert in via het invoerscherm (lab-pc, werkt offline).
- **Uitwerking:** per veld `gemeten_door` (productie of kwaliteit). "Wat het is" (procesparameter of producteigenschap) volgt uit de bestaande soort: procesparameter, of gewicht/overig = producteigenschap; daar is geen nieuwe kolom voor. Afronden door de operator vraagt alleen de verplichte velden van Productie. Bij het afronden van een stap met velden van Kwaliteit maakt de database een keuring (tabel `keuring`, status open). Zolang die open is, telt de stap niet als gedaan (`batch_stap_gedaan`, en voor lots de laatste poging) en kan er voor die batch of dat lot niets starten. Kwaliteit vult haar velden in (ook na het afronden, alleen zolang de keuring open is; daarna alleen als correctie) en beslist met `beslis_keuring`: vrijgegeven (alle verplichte velden van Kwaliteit ingevuld; laatste lotstap → lot gereed), herbewerken (maakt een herbewerking, D57) of afgekeurd (batch: in beoordeling + NOK, D7; lot: status geblokkeerd).
- **Wie:** alleen Kwaliteit beslist over een keuring en vult velden van Kwaliteit in (de naam bij de invoer moet bij een account met rol kwaliteit horen). Kwaliteit krijgt daarvoor een eigen naam bij de invoer, zoals operators en ploegleiders (aanvulling op D53), en mag via de startpagina naar het invoerscherm. Het invoerscherm neemt de inlog van Kwaliteit alleen over als Kwaliteit daar zelf de tegel "Invoerscherm" kiest (0.37.1); anders zou elke pc waarop Kwaliteit een portaal open heeft het invoerscherm als Kwaliteit openen.
- **Oudere invoerschermen (D18):** afronden blijft werken; een waarde van de operator in een veld van Kwaliteit weigert de server. Zet een veld daarom pas op Kwaliteit als de pc's bijgewerkt zijn.

### D59 – Hulp per rol in de schermen, afdrukbaar als A4; praktijktests in een lijst met invulblad (21 nov 2026, 0.38.0)
- **Besluit (Geert):** de handleiding (#36) staat als "Hulp" in de schermen én is per rol af te drukken als één A4. Eén bron: `gedeeld/hulp.ts`, gebruikt door invoerscherm en portalen. Het invoerscherm toont de hulp voor de eigen rol (operator, ploegleider, Kwaliteit), ook vóór het inloggen en zonder verbinding; de portalen hebben een keuze uit alle rollen. Afgedrukt past elke rol op één A4 met 11 pt tekst; de schermtest `portaal/e2e/hulp.mjs` controleert dat. Wordt een tekst te lang, dan worden woorden geschrapt, niet de letter kleiner.
- **Praktijktests (#33):** wat en hoe staat in `docs/PRAKTIJKTESTS.md` (nummers L, A, V, T, S); de uitkomsten staan in het invulblad "Praktijktests – uitkomsten" op claude.ai, zodat Geert ze op de vloer kan invullen. Geen uitkomsten in de repository.
- **Waarom:** de hulp gaat zo mee in elk laptoppakket en elke versie, werkt offline op de vloer, en een A4 bij de pc helpt bij de training en de eerste pilotweken. Een aparte handleiding naast de schermen zou achterlopen.
- **Let op:** verandert een scherm (knopnaam, volgorde), pas dan ook `gedeeld/hulp.ts` aan.

### D60 – Stap overnemen en nainvoeren na papier (21 nov 2026, 0.39.0)
- **Stap overnemen (#55, gebouwd):** iedereen met een invoerrol mag een open stap afmaken, ook die een ander op een andere pc startte. De stapregistratie houdt wie startte en waar (`operator_id`, `pc_id`) en daarnaast wie afrondde en waar (`afgerond_door`, `afgerond_pc_id`, migratie 0023). Waarden staan al op naam van wie ze invoerde. `rond_stap_af` zonder naam (oudere aanroepen, testdata) gebruikt wie startte. Een stap die op een offline pc werd gestart, ziet een andere pc niet; start die hem ook, dan weigert de server de latere start met wie, waar en wanneer. Dat is niet te voorkomen zolang de pc offline is.
- **Nainvoeren na papier (#75, gebouwd in 0.40.0, keuzes van Geert):** de ploegleider en de beheerder mogen nainvoeren; tot 7 dagen terug; ook het samenstellen van een lot (stap 16) met de tijd van toen. Met reden, zichtbaar als nageleverd (`nageleverd_door`, `nageleverd_reden`, `nageleverd_op`), in het logboek (`config_log`, tabel `nalevering`), en met een afdrukbaar leeg formulier per stap. Het scherm staat in de portalen (tegel op de startpagina), niet in het invoerscherm: de beheerder werkt niet in het invoerscherm, en nainvoeren vraagt toch verbinding. De regels staan in `lever_stap_na`: alles of niets, met dezelfde volgorde- en veldregels als gewone invoer, en het begin niet vóór het einde van de vorige stap. De tijden gaan via hetzelfde mechanisme als offline invoer (`fabriek.moment`, D43).

### D61 – Tijdelijk wachtwoord en accounts via het sjabloon (21 nov 2026, 0.41.0)
- **Besluit:** elk wachtwoord dat de beheerder kiest, is tijdelijk (`gebruiker.wachtwoord_wijzigen`), behalve bij een wandschermaccount. Bij de volgende inlog krijgt de gebruiker een token met `ww: true`; de API weigert met dat token alles behalve `POST /auth/wachtwoord` (huidig en nieuw wachtwoord). De schermen bewaren dat token niet, zodat de offline wachtrij er nooit mee verstuurt. De regels voor een nieuw wachtwoord (huidig klopt, minstens 8 tekens, niet gelijk aan het tijdelijke) staan in `wijzig_eigen_wachtwoord`. Zelf wijzigen kan altijd.
- **Accounts via het sjabloon (#76):** zoals de velden (D46): eerst een proefronde, alles of niets, accounts die niet in het bestand staan blijven zoals ze zijn. Het gedownloade sjabloon bevat nooit wachtwoorden. Een bestaande naam zonder account wordt gekoppeld (de geschiedenis loopt door); een andere naam dan het account al heeft, wijzig je bij Namen, niet via het sjabloon.
- **Waarom:** voor de pilot zijn tientallen persoonlijke accounts nodig; de beheerder hoort hun wachtwoord niet te kennen.
- **Let op (D18):** een invoerscherm van vóór 0.41.0 vraagt niet om een eigen wachtwoord. Pc's bijwerken vóór tijdelijke wachtwoorden worden uitgedeeld.

### D62 – "Iets melden" en Opmerkingen (21 nov 2026, 0.42.0)
- **Besluit:** iedere ingelogde gebruiker (behalve een wandscherm) kan kort iets melden over het systeem of de werkwijze. Het heet in de schermen "Iets melden" en bij de beheerder "Opmerkingen", om het niet te verwarren met de meldingen die het systeem zelf maakt (buiten grens, storing, keuring). Tabel `terugmelding`; het id komt van het apparaat, zodat de wachtrij van het invoerscherm het ook offline kan versturen zonder dubbele (`meld_iets` met `ON CONFLICT DO NOTHING`). Alleen de beheerder ziet de lijst en handelt af, met een notitie.
- **Naam:** de melding komt op naam van het account dat hem verstuurt (de naam uit het token). Een melding uit de wachtrij na een persoonswissel staat dus op naam van wie dan is ingelogd; voor opmerkingen is dat goed genoeg.
- **Waarom:** in de pilot wil Geert de opmerkingen van de vloer niet kwijtraken en ze direct als roadmappunten kunnen oppakken; het pilotoverzicht (#77) telt ze mee.

### D63 – Vaste plek voor koppen, knoppen en tabellen in de portalen (21 nov 2026, 0.42.1)
- **Besluit:** na een rondgang langs alle schermen (op Geerts verzoek) geldt in de portalen: de paginatitel staat altijd linksboven (`.kop`, `align-items: flex-start`); knoppen en filters staan rechts ernaast in `.kop-rechts` en krimpen niet. "Naar Excel" staat rechts in de kopregel van het blok met de tabel, of in de paginakop als de tabel los op de pagina staat; dat doet `portaal/src/excelplaats.ts` vanzelf voor elke `tabel()`. Staan er twee tabellen in één blok, dan blijft de knop boven zijn eigen tabel. Korte celwaarden (tot 13 tekens) breken niet af (`td.kort`); brede tabellen schuiven in hun eigen vak (`.tabel-kader`, `.route-scroll`, beide `position: relative`), de pagina wordt nooit breder dan het scherm. Knoppen breken niet af (`white-space: nowrap`); in een tabelcel gaan ze onder elkaar.
- **Waarom:** blokken zagen er per scherm anders uit (losse regel met alleen "Naar Excel", titels op wisselende hoogte, afgebroken knoppen en batchnummers). Eén regel in de code is betrouwbaarder dan elk scherm apart aanpassen.
- **Bij een nieuw scherm:** gebruik `kop()` en `tabel()`; zet een tabel in een `.blok` met een `h2` als eerste element.

### D64 – Alle schermen geschikt voor telefoon en tablet, staand en liggend (21 nov 2026, 0.43.0–0.45.0)
- **Besluit (Geert, akkoord op het voorstel):** afwijking E van D50 vervalt. Elk scherm werkt op een telefoon en een tablet, staand en liggend, zonder dat de pagina breder wordt dan het scherm. Breekpunten volgens de richtlijnen: smal onder 600 px (telefoon staand), middel 600–839 px (tablet staand), breed vanaf 840 px; daarnaast "laag" (hoogte tot 500 px, liggend) voor een liggende telefoon. Zijmarges en de hoogte van de onderbalk staan in `tokens.css`; safe-area via `viewport-fit=cover` en `env(safe-area-inset-*)`.
- **Invoerscherm:** op een staande telefoon staat de navigatie onderaan (Stappen, Zoeken, Overdracht, Meldingen, Meer), bovenaan alleen pc, naam en verbinding; Opslaan en afronden staan erboven vast in beeld. Liggend blijft de navigatie bovenaan en scrolt de balk mee weg. Op tablet en pc verandert er niets. Klassen: `alleen-breed` (verborgen op een staande telefoon), `#onderbalk`, `.meer-paneel`.
- **Portalen:** tabellen worden op een telefoon kaartjes (elke regel een kaart met "kop: waarde"); alleen Batchroute en Dagoverzicht schuiven bewust opzij. Het wandscherm blijft voor de tv en breekt alleen niet op een tablet.
- **Waarom:** ploegleiders, Kwaliteit en planners willen ook op een telefoon of tablet kunnen kijken en invoeren (#47).
- **Testen:** een schermtest in zes formaten controleert dat geen pagina breder is dan het scherm. Een echte telefoon en tablet via het fabrieksnetwerk staan bij de praktijktests (#33).

### D65 – Notitie bij het einde van een stilstand (22 nov 2026, 0.46.0)
- **Besluit:** bij "Stilstand beëindigen" kan de operator in één tekstvak opschrijven wat het was en wat er is gedaan (`stilstand.eind_notitie`, hoogstens 500 tekens). De notitie is niet verplicht: een stap moet snel weer kunnen draaien, en een lege notitie is beter dan "x". Ze wordt alleen samen met het einde vastgelegd en is daarna niet meer te wijzigen, net als de rest van de stilstand (trigger `bewaak_stilstand`). Wie beëindigde werd al vastgelegd (`beeindigd_door`) en is nu ook zichtbaar.
- **Waarom:** de oorzaakcode zegt wat voor stilstand het was, maar niet wat er aan gedaan is; dat is nodig voor storingsanalyse en voor de volgende ploeg (#31).
- **Later:** blijkt in de pilot dat de notitie vaak leeg blijft bij storingen, dan kan ze voor storingen verplicht worden (regel in de database, D9).

### D66 – Pilotoverzicht en het vastleggen van geweigerde invoer (22 nov 2026, 0.47.0)
- **Besluit (Geert, akkoord op het voorstel):** een pilotoverzicht voor de beheerder (Beheer) en de productiemanager (Productieanalyse, onderdeel alleen voor die rol). Alleen de beheerder wijzigt de instellingen: `pilot_start` (leeg = geen) en `te_laat_minuten` (standaard 15, 1–720), als regels in `instelling` met een controle in de database.
- **"Onderweg"** is de tijd tussen het moment op de pc en de aankomst op de server (`gestart_ontvangen_op`, `afgerond_ontvangen_op`, `waarde.ontvangen_op`). Nageleverde stappen tellen niet mee, metingen van Kwaliteit ook niet (die horen bij de lab-pc, niet bij de pc van de stap). Het is een benadering van offline zijn: een pc zonder verbinding en zonder invoer is niet te zien.
- **Geweigerde invoer:** de API legt elke niet-GET met een pc in het token en een antwoord vanaf 400 (behalve 401 en `/auth`) vast in `geweigerde_invoer`, via `leg_weigering_vast`, buiten de transactie van het verzoek. Dat vastleggen mag nooit mislukken (onbekende verwijzingen worden leeg, teksten ingekort). 90 dagen bewaren, net als de inlogpogingen (`ruim_weigeringen_op`, aangeroepen door de back-up en het opstarten van de laptop).
- **Per veld** telt alleen velden die de operator invult (`gemeten_door = 'productie'`).
- **Waarom:** voor de evaluatie na 8 weken (#77) moet zichtbaar zijn waar de invoer haperde, zonder logbestanden van de pc's te verzamelen.

### D67 – Roadmap bij elke wijziging bijwerken, met een controle op GitHub (23 nov 2026, zonder nieuwe versie)
- **Besluit (Geert):** `ROADMAP.md` wordt bijgewerkt in dezelfde commit als elke wijziging (elke versie, en een wijziging zonder versie die de planning raakt): kopregel met datum en versie, gebouwde punten eruit, inleiding van de fase en de tijdlijn. Dit vervangt de afspraak dat de tijdlijn alleen verandert als een fase klaar is.
- **Controle:** `tests/test_roadmap.sh` draait bij elke push op GitHub en faalt als de kopregel een andere versie noemt dan `VERSIE`, een gebouwd nummer (uit de versiekoppen van de changelog) nog als open punt of in een open balk van de tijdlijn staat, het volgende vrije nummer niet klopt, of een taaknaam in de tijdlijn een dubbele punt heeft.
- **Waarom:** de roadmap stond op 0.38.0 terwijl 0.47.0 klaar was, en een dubbele punt in een taaknaam maakte de tijdlijn op GitHub onleesbaar. Geert leest de roadmap zelf op GitHub; die moet kloppen.

### D68 – Planning: Batches plannen en Stappen plannen (23 nov 2026, 0.47.2)
- **Besluit (Geert):** het scherm "Per week" blijft, ook na de keuze tussen Dagoverzicht en Batchroute (#48): het is de enige plek waar een batch ontstaat (nummer, product, startdag). Dagoverzicht en Batchroute zijn alleen overzichten. In het menu heet het nu **Batches plannen**, en "Per stap" heet **Stappen plannen**. De dagen in Batches plannen staan onder elkaar (0.47.1).
- **Waarom:** de oude namen zeiden over welke periode het ging, niet wat je er doet. Zo heeft elk scherm in Planning één duidelijke taak.

### D69 – Capaciteit alleen per stap en product, met afwijkende dagen als percentage (23 nov 2026, 0.48.0)
- **Besluit (Geert):** de capaciteit per weekdag voor de hele fabriek (D36, 0.16.0) vervalt: de fabriek maakt elke dag verschillende producten op verschillende lijnen, dus één getal per dag zegt weinig. Er is geen maximum voor de hele fabriek. Elke dag van de week geldt dezelfde capaciteit per stap en product (D55). Hoeveel batches van een product per dag kunnen starten, is de capaciteit van de eerste stap van zijn route.
- **Afwijkende dagen** (`capaciteit_afwijking`): een periode (van, tot en met) met een percentage van de gewone capaciteit, voor alle of één product en alle of één stap. 0 % = geen productie, ook in een stap zonder ingestelde capaciteit. Gelden er meer regels tegelijk, dan telt het laagste percentage. Een verlaagde capaciteit wordt naar beneden afgerond, maar minstens 1. Weghalen = uitzetten (`actief`), zoals bij alle configuratie. Regels in de database: `capaciteit_afwijking_voor`, `capaciteit_stap_op`; `stap_belasting` gebruikt ze en geeft ook de reden.
- **Gevolgen:** Batches plannen toont per product de starts tegen de capaciteit van de eerste stap, en de ruimte per product; de waarschuwing bij plannen gaat per product. Plannen blijft altijd mogen (D36). De oude afwijkende dagen zijn omgezet naar een percentage voor alle producten en stappen; de tabellen `capaciteit` en `capaciteit_dag` en de functie `capaciteit_op` zijn weg (migratie 0029). Alleen portaal en API gebruikten ze, die altijd samen worden bijgewerkt; oudere invoerschermen raakt dit niet (D18).
- **Gekozen boven:** een percentage per weekdag, of werkdagen per product (niet nodig: alle dagen gelijk), en een vast aantal per afwijkende dag (een percentage werkt voor alle stappen en producten tegelijk).

### D70 – Grenzen en tolerantie als lijnen in de grafieken (23 nov 2026, 0.48.1)
- **Besluit (Geert):** in de grafieken zijn grenzen een rode doorgetrokken lijn (`--status-kritiek`, 2 px) en de tolerantie oranje gestreepte lijnen (`--status-waarschuwing`, 2 px, streep 6–4), met het label in dezelfde kleur (`--grens`, `--tol`). De instelling blijft grijs gestippeld. De lichtblauwe tolerantieband vervalt (en daarmee het token `--band`). Specificatiegrenzen in de regelkaart volgen dezelfde stijl als de grenzen; regelgrenzen blijven grijs gestreept.
- **Waarom:** de band haalde op wit geen 3 : 1 contrast en was nauwelijks te zien. Oranje en rood betekenen in het hele platform al "buiten tolerantie" en "buiten grens". Kleur én lijnstijl verschillen, zodat kleur nooit de enige drager is (kleurenblindheid, fel licht, afdrukken in grijs).
- **Tolerantie per meting:** de lijnen volgen de instelling van elke meting als traplijn (net als `bereken_markering`), niet de laatste instelling voor de hele periode.

### D71 – Capaciteit alleen per product, uit de route; niets schatten (23 nov 2026, 0.49.0)
- **Besluit (Geert):** Planning → Capaciteit toont per actief product elke stap van zijn route (view `capaciteit_route`); een stap zonder capaciteit staat op "nog invullen", met een melding en een teller in het menu. De regel "voor alle producten" (`capaciteit_stap.product_id` leeg, D55) vervalt: die gaf producten waarvoor niemand iets had ingevuld toch een capaciteit. `product_id` is nu verplicht (migratie 0030); bestaande regels voor alle producten zijn omgezet naar een regel per product met die stap in de route.
- **Plannen blijft altijd mogen (D36):** zonder capaciteit telt een product niet mee in het percentage; de planning toont "capaciteit nog invullen".
- **Gekozen boven:** plannen blokkeren tot alles is ingevuld (gaat in tegen D36).

### D72 – Wandscherm Kwaliteit (23 nov 2026, 0.50.0)
- **Besluit (Geert):** een wandscherm voor het lab met drie dingen: wat op Kwaliteit wacht, de afwijkingen van vandaag en de kerncijfers van vandaag. Geen herbewerkingen (die staan in het portaal Kwaliteit).
- **Uitwerking:** `GET /wandscherm/kwaliteit`, voor dezelfde rollen als het gewone wandscherm. "Wacht" = open keuringen (D58) plus batches in beoordeling (D7). "Lang" = langer dan 90 % van de keuringen in de laatste 30 dagen, minstens een kwartier (zoals D30). "Binnen grenzen" = metingen van vandaag zonder markering (dus ook binnen tolerantie). Afwijkingen tonen hetzelfde teken als in de grafieken (D70): ▲ tolerantie, ◆ grens.


### D73 – Keuringsstappen en specificaties per product (23 nov 2026, 0.51.0)
- **Besluit (Geert):** tussenkeuringen (TK) en de eindkeuring (EK) zijn eigen stappen (`processtap.soort = 'keuring'`) in de route van een product. Alleen Kwaliteit start, meet en beslist; operators zien ze niet. Kwaliteitsvelden in een processtap (D58) blijven bestaan, bijvoorbeeld een gemeten temperatuur. Tussenkeuringen en eindkeuring krijgen allebei een specificatie. Specificatie per klant: later (#84).
- **Uitwerking:** bij het starten is een keuringsstap meteen afgerond, dan staat de keuring open (D58): één manier van keuren. Database: keuringsstap niet als lotstap, velden alleen van Kwaliteit, starten alleen door een operator met een Kwaliteit-account, niet nainvoeren. De standaardroute (product zonder eigen route) heeft geen keuringsstappen.
- **Specificatie:** `specificatie` (per product en keuringsstap, versie, concept → vastgesteld → vervallen; hoogstens één concept en één geldige) met `specificatie_regel` (minimum en/of maximum per veld). Vaststellen via `stel_specificatie_vast`, nieuwe versie via `nieuwe_specificatie` (kopie van de geldige). `grenzen_van` neemt de geldige specificatie voor de veld- en productgrenzen (zonder tolerantie). Elke meting bewaart `specificatie_id`; het certificaat toont versie en grenzen van het moment van meten.
- **Oudere invoerschermen (D18):** MINOR. Alleen de lab-pc moet bijgewerkt zijn voordat een echte route keuringsstappen krijgt; andere pc's merken niets.

### D74 – Verbeterlijst van 23 november: ploegen, capaciteit in kg, Medewerkers, wandscherm (23 nov 2026, zonder versie)
- **Besluit (Geert):** fase A4 in de roadmap met zijn 23 punten, in twee prioriteiten vóór de pilot en een deel in fase F.
- **Ploegen:** 5 ploegen (A–E) in 2 divisies (1 en 2), samen 10. Beide divisies werken tegelijk, dus er zijn altijd twee ploegen aan het werk. Elke ploeg: 2 ochtend, 2 middag, 2 nacht, 4 vrij (cyclus van 10 dagen). Elke medewerker hoort bij één ploeg en één divisie (#86, #87).
- **Capaciteit in kilogram:** voor de pilot een vast gewicht per batch per product; het moet later per batch kunnen verschillen, dus het gewicht niet zo vastleggen dat dat later een grote omzetting wordt (#90).
- **Medewerkers:** Beheer → Operators wordt Medewerkers, met blokken voor operators en Kwaliteit; persoon en account zijn één regel en het accountbeheer gaat erin op (#87).
- **Dagoverzicht en Batchroute blijven allebei** (sluit #48; gaat niet tegen D52 in, die liet de keuze open).
- **Wandscherm instellen in Beheer (Geert vroeg advies):** per wandschermaccount kiest de beheerder in Beheer wat het toont (hal, stappen of Kwaliteit). Dit vervangt "geen instelling in Beheer: elke tv kiest zelf via het adres" uit D54 (0.36.0) voor schermaccounts; anderen kunnen nog via het adres kijken. Waarom: één plek om alle tv's te beheren, en wie de tv aanzet hoeft niets te kiezen of te onthouden (#92).
- **Gekozen boven:** de keuze per tv in het adres houden (dan moet iemand naar elke tv om iets te wijzigen, en raakt een tv na een herstart zijn keuze kwijt als de browser wordt gewist).

### D75 – Twee keer ingevuld: de eerste blijft, de tweede wordt een conflict (23 nov 2026, 0.52.0)
- **Besluit:** vullen twee mensen hetzelfde veld of dezelfde grondstof van een stap in, dan blijft de eerste invoer staan en wordt de tweede bewaard in `invoerconflict` in plaats van geweigerd (#85). Een ploegleider kiest welke blijft; bij een veld dat Kwaliteit meet kiest Kwaliteit; de beheerder kan altijd. Kiezen voor de tweede is een gewone correctie (`los_invoerconflict_op`), het origineel blijft bewaard. Dezelfde waarde nog eens (bij een grondstof: zelfde partij, hoofdletters en spaties tellen niet) is geen conflict.
- **Waarom:** een weigering kwam bij offline invoer pas later in de wachtrij terecht, waar niemand hem zag, en de tweede meting ging verloren. De database hield al tegen dat twee waarden tegelijk gelden (unieke index per stap en veld); wat ontbrak was zien en kiezen.
- **Corrigeren:** een correctie stuurt het id mee van de waarde die de ploegleider zag (`vervangt`). Is die intussen vervangen, dan weigert de server (409). Twee correcties op exact hetzelfde moment houdt de unieke index op `vervangt_waarde_id` tegen. Zonder `vervangt` (oudere schermen) werkt het als vroeger.
- **Kwaliteit corrigeert alleen via een conflict:** Kwaliteit mag een waarde alleen vervangen binnen `los_invoerconflict_op` (instelling `fabriek.conflict`), niet zelf corrigeren; corrigeren blijft aan de ploegleider.
- **Keuring:** het eerste besluit telt (zoals al); de tweede krijgt te zien door wie en wat er besloten is. Een besluit terugdraaien gaat via herbewerking, niet via een conflict.
- **Afronden met een open conflict mag:** de productie stopt niet; het conflict is achteraf op te lossen, zoals een correctie.
- **Gekozen boven:** de laatste invoer laten winnen (dan verdwijnt stil een meting), of de stap blokkeren tot er gekozen is (stilstand op de vloer).

### D76 – Diensten, ploegen en rooster (23 nov 2026, 0.53.0)
- **Besluit (Geert):** de fabriek werkt met 5 ploegen (A tot en met E) in 2 divisies, samen 10 ploegen. Beide divisies werken tegelijk. Elke ploeg draait een cyclus van 10 dagen: 2 ochtend, 2 middag, 2 nacht, 4 vrij (#86, D74).
- **Woorden:** een **dienst** is een tijdvak van de dag (ochtend, middag, nacht, met begin- en eindtijd); een **ploeg** is een groep mensen (A1 … E2: letter en divisie). In de database heet de tabel met diensten nog `ploeg`, omdat de API (`/overdracht/ploegen`, de velden `ploeg` en `ploegnaam`) en oudere invoerschermen hem zo kennen (D18); de ploegen staan in `rooster_ploeg`.
- **Rooster:** één patroon voor alle ploegen (`rooster.patroon`, een rij dienstcodes, `-` = vrij), met per ploeg de eerste dag van zijn cyclus (`cyclus_start`). `rooster_op(dag)` en `ploegen_in_dienst(dag, dienst)` rekenen uit wie werkt. Zo kan IT of de beheerder het echte rooster instellen door alleen de startdagen te zetten; een ander patroon (bijvoorbeeld 3-3-3-6) kan ook.
- **Fictieve indeling:** ploegen twee dagen na elkaar (A 5 januari 2026, B 7 januari, …), divisie 1 en 2 gelijk. Zo draait per divisie elke dienst precies één ploeg. De echte startdagen levert Geert aan bij de echte configuratie (#2).
- **Niet gebouwd:** ruilen van diensten, overwerk en afwijkingen op één dag; per ploeg rekent het systeem alleen met het rooster. Wie in welke ploeg zit, volgt bij Medewerkers (#87). Cijfers per ploeg blijven een open besluit (#63, D12).
- **Gekozen boven:** een rooster per ploeg uitschrijven (veel invoer, foutgevoelig), of de ploeg afleiden uit wie er heeft ingelogd (klopt niet bij invallers).

### D77 – Medewerkers: naam, ploeg en account op één scherm (23 nov 2026, 0.54.0)
- **Besluit (Geert):** Beheer → Accounts en Beheer → Operators worden samen **Medewerkers**, met een blok voor operators en ploegleiders, een blok voor Kwaliteit en een blok voor de overige accounts (kantoor, beheer, wandschermen). Het accountbeheer zit erin (#87, D74).
- **Een medewerker** is een naam bij de invoer (tabel `operator`) met of zonder eigen account (D53). Per persoon één regel, ook als de naam pas bij de eerste inlog ontstaat. Uitzetten zet account en naam samen uit, zodat er geen half-actieve persoon overblijft.
- **Ploeg** (`operator.ploeg_id` → `rooster_ploeg`, D76) mag leeg zijn: niet iedereen werkt in het rooster (Kwaliteit in dagdienst, invallers). Alleen operator, ploegleider en Kwaliteit hebben een ploeg; die hoort bij de naam, niet bij het account. Geef je een account zonder naam een ploeg, dan wordt de naam gemaakt zoals bij de eerste inlog.
- **Sjabloon:** de kolom Ploeg; leeg betekent niets wijzigen (net als het wachtwoord), zodat een oud sjabloon zonder die kolom nog werkt.
- **Gekozen boven:** een apart scherm Ploegindeling (dan staat een persoon op twee plekken), of de ploeg bij het account (een naam zonder account kan dan geen ploeg hebben).

### D78 – Startscherm voor Kwaliteit: nu te doen en verwacht (23 nov 2026, 0.55.0)
- **Besluit (Geert):** Kwaliteit hoeft niet te zien hoeveel batches in elke processtap bezig zijn. Het invoerscherm opent voor de rol kwaliteit op **Keuringen**: Nu te doen (wacht op Kwaliteit, klaar voor een keuringsstap), Verwacht (per dag, met geschatte tijd) en de tegels van de keuringsstappen (#88, D74).
- **Wat telt als "voor Kwaliteit":** een keuringsstap (TK, EK, D73) en een processtap met een actief veld dat Kwaliteit meet (D58). Alleen stappen van hetzelfde niveau: een batch toont batchkeuringen, een lot lotkeuringen. Een batch die nog een lot moet worden, telt dus nog niet mee voor een eindkeuring van het lot.
- **Schatting:** vanaf de stap waar de batch of het lot nu is: is die bezig, dan de start plus de gewone duur; anders het einde. Daarna per stap tot de keuring de mediaan van wachten en bewerken van de laatste 90 dagen (zonder historie 30 en 60 minuten; een keuringsstap duurt 0). Een geplande batch begint op zijn geplande dag. Staat de keuring in Stappen plannen, dan zie je die dag erbij. Bewust eenvoudig: geen capaciteit of ploegen meegerekend. Met echte data (#2, pilot) is te zien of de schatting klopt.
- **Niet bij Verwacht:** wat op Kwaliteit wacht, in beoordeling staat of een open herbewerking heeft; dat staat bij Nu te doen of ligt stil.
- **Gekozen boven:** alleen de planning gebruiken (die is er niet voor elke stap en elke batch), of het gewone stappenoverzicht met een filter (dan blijven de aantallen per processtap staan).

### D79 – Trend: lijnen alleen als ze bij elk punt passen (23 nov 2026, 0.56.0)
- **Besluit:** de trendgrafiek tekent grens-, tolerantie- en instellingslijnen alleen als ze voor alle getoonde metingen gelden. Horen de metingen bij producten met verschillende grenzen of tolerantie (bij "Alle producten"), dan geen lijnen; elk punt blijft gekleurd naar zijn eigen grenzen (de markering bij de meting) en de tooltip noemt product en grenzen (#89, D74).
- **Lijnen per meting:** de lijnen komen uit de grenzen die bij elke meting zijn opgeslagen (D55), als traplijn door de tijd, zoals de tolerantie (D70). Een gewijzigde grens geldt zo pas vanaf dat moment en een oudere meting staat niet ten onrechte buiten de lijn. Een oudere server zonder grenzen per punt valt terug op de grenzen van het veld.
- **Gemengd** = minstens twee producten waarvan de eerste meting andere grenzen of tolerantie heeft. Alleen een wijziging in de tijd bij één product is geen menging.
- **Gekozen boven:** een lijn per product in verschillende kleuren (onleesbaar bij drie of meer producten en botst met de kleuren voor tolerantie en grens), of de afstand tot de eigen grens uitzetten (abstract; Geert wil de gemeten waarde zien).

### D80 – Capaciteit in kilogram, met een gewicht per batch (23 nov 2026, 0.57.0)
- **Besluit (Geert):** capaciteit staat in kilogram, niet in batches. Je vult per uur, per dag of per maand in; de andere twee rekent het systeem uit (#90, D74).
- **Opslag:** `capaciteit_stap.kg_per_dag`. Per uur = per dag ÷ productie-uren per dag (`productie_uren_per_dag()`, de actieve diensten samen, nu 24). Per maand = per dag × 365/12 (de fabriek werkt elke dag even lang, D69). Zo is er één getal als bron en kunnen de drie nooit uit elkaar lopen.
- **Gewicht per batch:** `product.batchgewicht_kg`, voor de pilot vast per product (Geert); een lot weegt 4 batches. Moet het later per batch verschillen, dan komt er een gewicht bij de batch; dit gewicht blijft dan de standaard.
- **Planning blijft in stuks:** `capaciteit_stap_voor` rekent de kilogrammen om naar batches of lots per dag (naar beneden afgerond, minstens 1). Alle bestaande planning, waarschuwingen en afwijkende dagen (D69) werken zo onveranderd. Zonder gewicht per batch: nog invullen.
- **Oude regels:** een regel in stuks van vóór 0.57.0 blijft gelden tot hij in kg is ingevuld (`max_per_dag`, nu leeg mag; nooit allebei leeg). Op de laptop met testdata is alles omgerekend met 410 kg per batch.
- **OEE (later, #22):** de capaciteit in kg per uur is de basis voor de prestatie (gemaakt ÷ wat er in de draaitijd had gekund).
- **Gekozen boven:** capaciteit per uur opslaan (dan hangt de dagcapaciteit af van wijzigingen in de diensten), of alle planning omzetten naar kilogram (groot en riskant vóór de pilot; de planner plant batches).

### D81 – Wandscherm: altijd passend, en afmelden kan (23 nov 2026, 0.58.0)
- **Besluit (Geert):** het wandscherm moet altijd volledig op het scherm passen zonder scrollen, en wie erop zit moet eruit kunnen (#91, D74).
- **Passen:** het scherm is precies de hoogte van het venster; het raster vult de rest, met kaarten van gelijke hoogte en een aantal kolommen naar de verhouding van het scherm (afgerond √(n × breedte ÷ hoogte × 0,9); 6 bij 21 stappen op een tv). `pasIn()` maakt eerst de tekst kleiner (tot 70 %, niet onder 11 px) en zet daarna minder regels per kaart ("+ n meer"), tot geen kaart en geen scherm meer overloopt. Bij een ander formaat gebeurt dat opnieuw. Wat dan nog niet past, valt weg in plaats van een scrollbalk te geven.
- **Afmelden:** een schermaccount heeft op het wandscherm een kleine knop Afmelden (onopvallend, zodat hij in de hal niet stoort). De keuze van de tv (D54) blijft bewaard voor de volgende keer inloggen. Andere accounts houden "Terug naar de portalen".
- **Gekozen boven:** automatisch doorbladeren tussen pagina's (je mist wat net weg is), of een vast lettertype per formaat (past niet bij elk aantal stappen of regels).

### D82 – Productkeuze in de filterbalk, volle breedte, Stappen en velden per product (23 nov 2026, 0.60.0)
- **Besluit (Geert):** de productkeuze hoort bij de filters, niet in het menu; tabellen en grafieken gebruiken de volle breedte; in Stappen en velden kies je eerst een product (#93, #95, #96, D74). Vervangt het deel van D55 over de plek van de productkiezer.
- **Productkeuze:** één bouwsteen (`productKeuze()` in `portaal/src/kwaliteit/schermen.ts`) in de filterbalk van elke analyse die per product kan, en in het lotpaspoort. Geel (`--signaal-vlak`, voller `--signaal` als er een product gekozen is): de keuze verandert alle cijfers, dus hij moet opvallen. Hij blijft onthouden op deze computer (zoals in D55). In Stappen en velden is het een eigen keuze (alleen voor dat scherm), omdat het daar om instellingen gaat en niet om analyses.
- **Breedte:** `#scherm` heeft geen maximale breedte meer. Tekst blijft smal via `p { max-width: 75ch }`; een grafiek wordt hoogstens 70 % van de schermhoogte, zodat hij op een breed scherm niet onder de rand verdwijnt.
- **Stappen en velden:** met een product toont het scherm de stappen uit de route van dat product (zonder eigen route: alle stappen behalve de keuringen, zoals de standaardroute in D73) en de grenzen die voor dat product gelden. Zeldzame gegevens staan als regel onder de naam in plaats van in een eigen kolom ("Kwaliteit meet", "niet verplicht", "op het certificaat"), zodat de knoppen op een laptop van 1440 pixels in beeld blijven; een schermtest controleert dat.
- **Gekozen boven:** de productkiezer in het menu laten en alleen geel maken (dan staat hij ver van de filters en de cijfers), of een kolom per product in Stappen en velden (te breed bij meer producten).

### D83 – Sorteren en filteren per kolom in de gedeelde tabel (23 nov 2026, 0.61.0)
- **Besluit (Geert):** in alle tabellen per kolom sorteren en filteren (#94, D74).
- **Waar:** in `tabel()` zelf (`portaal/src/tabelsorteer.ts`), zodat elk scherm het krijgt zonder eigen code. Het werkt in de browser op de regels die er staan; de API verandert niet. Een lijst die de server afkapt (bijvoorbeeld de nieuwste 500) sorteert en filtert dus alleen binnen wat er getoond wordt; de melding over afkappen blijft staan.
- **Sorteren:** klik op de kop: oplopend, aflopend, oorspronkelijk. De waarde wordt herkend als datum ("4 okt 07:58"), duur ("3 u 15") of getal met eenheid ("1.234,5 kg"), anders tekst (Nederlandse volgorde, cijfers als getal). Een scherm kan een eigen sorteerwaarde meegeven met `data-sort` op de cel. Gelijke waarden houden hun volgorde. Een opengeklapte detailregel blijft onder zijn regel.
- **Filteren:** pas vanaf 6 regels, achter een knop zodat korte en gewone schermen rustig blijven. Een keuzelijst bij hoogstens 12 verschillende waarden, anders een zoekveld ("bevat"). Filters van het scherm zelf (Periode, Product, Stap) blijven bestaan: die vragen andere gegevens op bij de server.
- **Excel:** exporteert wat je ziet (gefilterd en gesorteerd).
- **Gekozen boven:** sorteren en filteren op de server (sneller bij grote lijsten, maar per scherm werk en een API-wijziging), of filtervelden altijd zichtbaar onder de koppen (druk, en onzichtbaar op een telefoon waar de koppen verborgen zijn).

### D84 – Plaatje van de database, gemaakt uit schema.sql (23 nov 2026, 0.62.0)
- **Besluit (Geert):** een plaatje van de tabellen en hun verbanden in de repository, altijd actueel (#100, D74). Het datamodel op claude.ai blijft een momentopname.
- **Hoe:** `tools/schema_plaatje.py` laadt `db/schema.sql` in een tijdelijke database en leest de tabellen, kolommen en verwijzingen uit PostgreSQL zelf (zo tellen ook latere `ALTER TABLE`-regels mee). De uitleg per tabel komt uit het commentaar boven `CREATE TABLE`. Het resultaat is [`docs/DATABASE.md`](docs/DATABASE.md): een Mermaid-diagram (GitHub tekent dat zonder extra programma's) en tabellen met de kolommen.
- **Leesbaar houden:** het diagram toont alleen de tabellen en hun verbanden, zonder kolommen, en zonder de lijnen naar `gebruiker`, `operator` en `pc` (wie of waar: die staan in bijna elke tabel). Die staan wel in de lijsten eronder.
- **Bij blijven:** `tests/test_schema_plaatje.sh` maakt het plaatje opnieuw en vergelijkt; hoort bij elke databasewijziging (CLAUDE.md) en draait op GitHub.
- **Gekozen boven:** een plaatje (png/svg) met een los programma (extra afhankelijkheid, en een plaatje laat zich slecht vergelijken in een test), of het plaatje bij de release laten maken (dan staat het niet in de repository en is het niet te zien zonder download).

### D87 – Gefaseerde CI en documentatie-uitzondering (24 nov 2026)
- **Besluit:** software-, test- en CI-wijzigingen via een PR; korte Node 22-controle automatisch, volledige Node 26-acceptatie op aanvraag op de actuele PR-head en base, merge door Geert, beide suites op main vóór een release. Vervangt de directe main-werkwijze uit D16 en het betreffende deel van D20. Zuivere documentatie uit de expliciete workflowlijst mag met toestemming rechtstreeks naar main, zonder softwaretests of nieuwe versie (uitzondering op D17). ROADMAP/CHANGELOG en het gegenereerde databasediagram houden hun gerichte controles. Geen release of laptoppakket door een documentatie-only wijziging.
- **Waarom:** testdekking behouden en verspilling van Actions-minuten voorkomen. GitHub Free biedt geen afdwingbare ruleset voor deze privérepository; controle vóór merge blijft een werkafspraak.
- **Uitvoering:** zie CLAUDE.md en `.github/workflows/tests.yml`.

### D88 – Releases op aanvraag en hergebruik van testbewijs (24 nov 2026)
- **Besluit:** bundel applicatiewijzigingen onder Unreleased; verhoog de versie pas bij releasevoorbereiding. Een merge is geen release. Vervangt de versieverhoging per wijziging uit D17 en automatische publicatie uit D19/D49. De volledige PR-acceptatie is vereist; PR-head bevat de actuele base en beide jobs testen expliciet die head. Op main alleen opnieuw testen als geen geslaagde Node 22 én Node 26 voor exact dezelfde git-tree aantoonbaar zijn. Vervangt het automatisch dubbel testen uit D87. Release uitsluitend na expliciet verzoek, met exact de huidige geaccepteerde versie en één Windows-pakket. Oude tags blijven intact; geen automatische inhaalreleases.
- **Waarom:** Actions-minuten besparen zonder testdekking of traceerbaarheid te verliezen.

### D89 – MES architectuurbaseline (24 nov 2026)

Door Geert goedgekeurd in zes ontwerprondes. De 69 identifiers hieronder zijn stabiele ontwerpbesluiten, geen roadmappunten. Ontwerpdetails: [docs/mes/BLUEPRINT.md](docs/mes/BLUEPRINT.md) en de daar gekoppelde documenten. G02 betekent dat PR #1 niet wordt gemerged; de branch blijft historische referentie. De nooit gemergede migraties 0036/0037 zijn geen onderdeel van main; nummers en schema bij implementatie opnieuw controleren. D87/D88 blijven geldig.

- **A01** — ISA-88 en ISA-95 leidende architectuurkaders.
- **A02** — MES primair niveau 3.
- **A03** — Acht ISA-95-activiteiten herkenbaar.
- **A04** — Procesdefinities en fysieke installaties scheiden.
- **A05** — MBR omvat Master Recipe met registratie- en kwaliteitseisen.
- **A06** — Iedere nieuwe batch eigen Control Recipe.
- **A07** — Vrijgegeven productiedefinities historisch onveranderlijk.
- **A08** — Fabrieksstructuur hiërarchisch.
- **A09** — Planning en werkvrijgave gescheiden.
- **A10** — Batch- en lotdossiers gebaseerd op ISA-88-recordmodel.
- **A11** — Volledig ERP-, magazijn-, onderhouds- en procesbesturingsbeheer buiten primaire scope.
- **A12** — Toetsbare ISA-88/ISA-95-conformiteitsmatrix.
- **T01** — MES.
- **T02** — Master Batch Record (MBR).
- **T03** — Control Recipe.
- **T04** — Electronic Batch Record.
- **T05** — PS1–PS18 behouden en later classificeren.
- **T06** — Batch en lot afzonderlijk behouden.
- **T07** — Process Engineering.
- **T08** — Bestaand Nederlands behouden, nieuwe domeinen Engels.
- **T09** — Vijf afzonderlijke categorieën voorwaarden modelleren.
- **T10** — Manufacturing Operations.
- **R01** — Meerdere MBR's mogelijk per product.
- **R02** — Vierogenprincipe, beoordeling afhankelijk van wijzigingstype.
- **R03** — Geplande ingangsdatum en expliciete vrijgave.
- **R04** — Bij werkvrijgave, definitief vastleggen bij batchstart.
- **R05** — Alleen gecontroleerd wijzigen, met revisie en autorisatie.
- **R06** — Hiërarchisch en uitbreidbaar naar parallelle en conditionele stappen.
- **R07** — Verschillende MBR-versies toestaan, behalve bij expliciete incompatibiliteit.
- **R08** — Afwijkende lotgrootte: reden verplicht, aanvullende goedkeuring volgens MBR-regels.
- **R09** — Afzonderlijk EBR per batch én per lot.
- **R10** — Correcties na vrijgave: historische aanvulling en indien relevant nieuwe beoordeling.
- **R11** — Offline starten alleen vooraf vrijgegeven werkopdrachten binnen geldigheidsvoorwaarden.
- **R12** — Definitieve kwaliteitsvrijgave altijd expliciet door bevoegde medewerker.
- **M01** — Eén centrale modulaire PostgreSQL-database.
- **M02** — Relationeel datamodel met onveranderlijke versies.
- **M03** — Producten en grondstoffen behouden en koppelen aan generiek materiaalmodel.
- **M04** — Routes omzetten naar MBR-concepten, daarna formeel vrijgeven.
- **M05** — Historische onbekende configuratie expliciet onbekend laten.
- **M06** — Relationeel EBR met onveranderlijke dossierstanden.
- **M07** — Equipment en Physical Asset afzonderlijk modelleren.
- **M08** — Kwalificaties afzonderlijk naast systeemrollen.
- **M09** — Generiek partij- en transformatiemodel.
- **M10** — Gefaseerd uitbreiden, migreren, valideren en opruimen.
- **M11** — Oude tabellen en API's pas verwijderen nadat vervanging en compatibiliteit bewezen zijn.
- **M12** — Kritische bedrijfsregels ook afdwingen in PostgreSQL.
- **P01** — Meerdere rollen per persoonlijk account.
- **P02** — Rollen, concrete rechten, scope en kwalificaties combineren.
- **P03** — Technisch en inhoudelijk beheer strikt scheiden.
- **P04** — Onafhankelijke goedkeuring en geen ongecontroleerde zelftoekenning.
- **P05** — Geldigheidsperiode en verplichte kwalificaties per activiteit.
- **P06** — Expliciete werkvrijgave vóór productie-uitvoering.
- **P07** — Aansluiten op ISA-88-statusmodel binnen MES-scope.
- **P08** — Gecontroleerde wijzigingsworkflow voor MBR's.
- **P09** — Meerdere onafhankelijke blokkadetypen.
- **P10** — Herbewerking als afzonderlijke traceerbare werkopdracht.
- **P11** — Identiteit opnieuw bevestigen en besluitinhoud vastleggen.
- **P12** — Offline bevoegdheden tijdgebonden en beperkt tot vooraf toegestane uitvoering.
- **P13** — Maintenance-portaal voor middelenstatus en technische beschikbaarheid.
- **P14** — Afzonderlijk Management-portaal met overkoepelende KPI's.
- **P15** — Production Execution.
- **G01** — Gefaseerde implementatie volgens de MES-roadmap.
- **G02** — PR #1 verlaten en opnieuw beginnen vanaf main.
- **G03** — Afzonderlijke beheersbare PR's per werkpakket.
- **G04** — Roadmap integreren met behoud van oorspronkelijke nummers en wensen.
- **G05** — Versie 1.0.0 met betrouwbare MES-kernfunctionaliteit.
- **G06** — Pilotdatum opnieuw bepalen na inzicht in implementatievoortgang.
- **G07** — Doorlopende conformiteitsmatrix met ontwerp-, implementatie- en testbewijs.
- **G08** — Alle goedgekeurde ontwerpen en besluiten vastleggen in GitHub, daarna implementeren.


### D90 – Gebundelde faseacceptatie MES (24 nov 2026)

Aanvulling op D88 en G03, goedgekeurd door Geert. In beginsel één PR per ontwikkelfase, logische commits, uitzonderingen bij grote of risicovolle wijzigingen. Concept-PRs geen automatische softwaretests bij pushes; label `compatibiliteit-test` start Node 22, label `acceptatie-test` start beide suites. Labels opnieuw aanbrengen voor nieuwe runs. Normale niet-concept-PRs behouden automatische Node 22. Volledige acceptatie vóór merge, bewijs exact huidige head/base en tree; geen testverzwakking. Main behoudt volledige terugvalcontrole als bewijs ontbreekt. Fase 1 bundelt resterend #106–#108 en herstel van datumafhankelijke schermtest. Geen PS-code verwijderen zonder procesinventarisatie.

### D91 – Naam beperkte databasegebruiker (24 nov 2026)

Op verzoek van Geert wordt `mes_app` de standaardnaam voor nieuwe installaties, tests en serverconfiguratie. D24 blijft inhoudelijk geldig. Bestaande `batchgui_app`-logins blijven tijdelijk compatibel via lidmaatschap van `mes_app`, zonder automatische wachtwoordwijziging of uitschakeling. IT schakelt gecontroleerd om en verwijdert oude toegang pas na verificatie van afhankelijkheden in het cluster. Nieuwe beschermde autorisatietabellen moeten ook tegen directe grants van de oude login worden beschermd. Database- en schemanaam blijven voorlopig gelijk.

### D92 – Geen Excel-import van gebruikersaccounts (24 nov 2026)

Op verzoek van Geert vervalt de accountimport uit D61/#76, inclusief het accountsjabloon en de API-route. Persoonlijk accountbeheer en gecontroleerde bevoegdheidstoekenning volgen D89 P01–P05 en P11. Tijdelijke wachtwoorden en bestaande accounts/historie blijven behouden. Andere Excel-imports blijven bestaan; hun inhoudelijke wijzigingsworkflow volgt de betreffende MES-fase.

### D93 – Gedeeld operatoraccount vervalt (24 nov 2026)

Geert akkoord: uitsluitend persoonlijke operatoraccounts; geen naamkeuze na inloggen. Historische operatoridentiteiten behouden. Oude offline registraties gecontroleerd afhandelen, niet wissen. Testaccounts en regressies aanpassen; geen omschakeling naar productie vóór acceptatie.

### D94 – Geen bevoegdheid namens een ander door eerdere pc-login (24 nov 2026)

Geert akkoord mits passend bij ISA-georiënteerde architectuur. De zevendagenregel voor persoonsverwisseling vervalt; dit is geen claim van formele ISA-conformiteit. Persoonlijke sessie en oorspronkelijke operator moeten overeenkomen. Lokale oude/onverifieerbare acties worden niet gewist of automatisch heretiketteerd. De tijdelijke implementatie zet deze apart voor beoordeling; vooraf begrensde offline autorisatie en gecontroleerde afhandeling volgen nog. De maximale ouderdom van offline registraties is een afzonderlijke ontwerpkeuze.

### D95 – Nieuwe MES-accounts voor de proof of concept (24 nov 2026)

Geert staat toe dat oude accounts niet worden overgenomen als een nieuwe inrichting eenvoudiger is. Gekozen aanpak: nieuwe fictieve persoonlijke MES-identiteiten, minimaal twee afzonderlijke security-identiteiten, expliciete grants en later concrete kwalificaties. Oude testaccounts blijven tijdelijk regressiefixtures totdat de legacy-rolcontroles zijn omgeschakeld; geen permanente dubbele gezaghebbende autorisatie. Geen automatische conversie van bestaande rechten. Historische gebruiker- en operator-ID's en productiegegevens behouden; inactiveren pas via gecontroleerde omschakeling, geen destructieve migratie. Demo-bootstrap uitsluitend op fictieve testdata door database-eigenaar. Definitieve rollenmatrix met organisatie valideren.

### D96 – Voorspelling toekomstige keuringen uitgesteld (24 nov 2026)

Geert besluit de voorspelling uit D78/#88 niet mee te nemen in de basis-MES. Verwijder de actieve voorspellingsroute en het schermblok Verwacht; behoud openstaande metingen en besluiten en toegang tot beschikbare keuringsstappen. #88 keert terug als nice-to-have in fase 10. Geen productiehistorie verwijderen. Bij eventuele herintroductie de nieuwe planning, scope en betrouwbare doorlooptijden gebruiken.

### D97 – Vrijheid bij herinrichting fictieve gegevens (24 nov 2026)

Geert bevestigt dat er nog geen pilot is geweest en historische PoC-gegevens uitsluitend fictief zijn. Demo- en testgegevens mogen volledig worden vervangen door representatieve MES-varianten, inclusief accounts; behoud geen complexiteit alleen voor oude fixtures. Echte of onbekende databases nooit automatisch wissen. Nieuwe migraties, back-up/herstel en tests blijven gericht op betrouwbare gegevensintegriteit. Uitstelvoorstellen voor niet-noodzakelijke functies blijven onderdeel van de werkafspraak.

### D98 – Batchstart uitsluitend vanuit vrijgegeven werk (24 nov 2026)

Geert akkoord met het voorstel: D89 A09/A06/P06/R04/R11 is leidend. Zelfstandig aanmaken van ongeplande batches door operators vervalt bij de omschakeling naar productieorders en dispatching (#117–#120). Batchidentificatie wordt door het systeem uitgegeven vanuit een geautoriseerde werkopdracht; een operator start alleen vrijgegeven werk binnen scope en kwalificaties. Een spoedopdracht vereist eveneens expliciete autorisatie en vrijgave, geen omzeiling. Dit vervangt het betreffende deel van D29/D68. De oude route is uitsluitend tijdelijke PoC-functionaliteit, niet een definitief MES-recht; geen verdere investering daarin. Omschakelen in fase 4/5; geen functionele verwijdering in deze documentatiecommit.

### Review oude besluiten – 24 november 2026 (goedgekeurd onder D99)

D89 en de daaropvolgende goedgekeurde besluiten hebben voorrang op strijdige legacy-besluiten. D98 is goedgekeurd. Onderstaande classificatie is het onder D99 goedgekeurde reviewregister. De originele teksten blijven historisch intact. Vervang legacy-gedrag op de betreffende fasepoort; geen nieuwe implementatie die een bekend conflict permanent maakt. Volledige normteksten ontbreken, dus geen formele conformiteitsclaim.

| Categorie | Besluiten | Behandeling |
|---|---|---|
| Behouden, voor zover niet strijdig met D89 | D1, D3, D8, D9, D12, D13, D21, D22, D23, D26, D27, D35, D39, D40, D44, D45, D47, D48, D50, D63, D64, D67, D70, D76, D79, D81, D83, D84 | Technische, UX-, privacy- of organisatorische uitgangspunten; scope en bewijs blijven vereist. |
| Geheel of gedeeltelijk vervangen | D6, D15, D16, D17, D19, D20, D24, D36, D41, D42, D49, D51, D53, D54, D61, D78 | Lees samen met D48/D89–D98; oude delen niet opnieuw implementeren. |
| Herziening / expliciete overgang | D2, D4, D5, D7, D10, D11, D18, D25, D28, D29, D31, D32, D33, D34, D37, D43, D46, D52, D55, D56, D57, D58, D60, D62, D68, D69, D71, D73, D74, D75, D77, D80, D82 | Zie matrix hieronder. |
| Uitsteladvies | D14, D30, D38, D59, D65, D66, D72 | Uitstel goedgekeurd onder D99; gecontroleerde omschakeling per fase. |
| Actuele besluiten | D87, D88, D89, D90, D91, D92, D93, D94, D95, D96, D97, D98 | Leidende projectbaseline. |

| Legacy | Nieuw uitgangspunt / advies | Fase |
|---|---|---|
| D2,D5,D55 | MBR en CR bepalen route; geen vaste vier batches, geen onmiddellijke wijziging lopende batches, geen standaardroute bij onbekend product; behoud traceerbaarheid. D89 R01–R08. | 2–5 |
| D4,D57 | Afzonderlijke rework Job Order; geen opdrachtloze uitzondering; kwaliteitsblokkade onafhankelijk. P09/P10. | 7 |
| D7,D58,D73 | Meting, beoordeling, vrijgave gescheiden; onafhankelijke holds; expliciete quality release; versiegebonden specificaties. P09/P11/R12. | 1,2,7 |
| D10,D11,D28,D77 | Persoon, account, rollen en kwalificaties scheiden; technisch beheer geen inhoudelijke rechten; gecontroleerde bootstrap/recovery. P01–P05/M08. | 1–3 |
| D18,D43,D60,D62 | Compatibiliteit alleen bij betrouwbare identiteit en vooraf vrijgegeven uitvoering; oorspronkelijke tijd/actor en ontvangst bewaren; onzekere invoer gecontroleerd beoordelen; papieraanvulling met herkomst. P11/P12/R11. | 1,5,6 |
| D25 | Geen automatische terugval die nieuwe echte feiten wist; gecontroleerd herstel en reconciliatie. M10–M12. | 1,9 |
| D29,D52,D68 | D98: dispatch verplicht; voorlopige planning mag waarschuwingen geven, uitvoering niet omzeilen. | 4–5 |
| D31 | Materiaaldefinitie en partijstatus vóór verbruik; werkelijke hoeveelheden en genealogie, geen volledig WMS. M03/M09/A11. | 2,8 |
| D32,D74,D76 | Rooster is planning, niet bewijs van werkelijke personeelsinzet; overdracht op geautoriseerde scope. P02/M08. | 3–5 |
| D33 | Meldingen naar actuele permissions en scope, geen algemene beheerder/analist toegang. | 1 |
| D34,D65 | Stilstand koppelen aan equipment/assets; operationele stop niet automatisch technisch herstel; KPI's valideren. P13/M07. | 3,10 |
| D37,D56 | CoA vanuit vastgelegde quality release en specificatie/dossierstand, geen technische beheerder als uitgever. R09/R10/R12. | 7 |
| D46,D82 | Excel en schermwijzigingen aan MBR-concept, nooit actieve vrijgegeven definitie rechtstreeks wijzigen. R02–R05. | 2 |
| D69,D71,D80 | Capaciteit per recept en middel; werkelijke massa, geen vaste 4-batchlot-aanname, niet afronden naar minimaal 1 bij onvoldoende capaciteit. | 3–4 |
| D75 | Conflicten bewaren; kritische conflicten blokkeren relevante vrijgave, correcties op basis van actuele versie en bevoegdheid. R10/P09/P11. | 5–7 |
| D14 | Voorstel browserdemo/PGlite uit verplichte scope; Windows-pakket voor PoC. | Besluiten vóór verdere compatibiliteitsbouw |
| D30,D72,D74 | Voorstel uitgebreide wandschermfuncties en #92 uitstellen tot betrouwbare kern; basis read-only schermaccount wel in fase 1. | 9 |
| D38,D70,D79 | Voorstel geavanceerde SPC/trends en Cpk pas na betrouwbare data en definities; generieke grafiekcomponenten niet onnodig verwijderen. | 10 |
| D39,D59,D62,D66,D82,D83 | Voorstel nieuwe generieke exports/UI-optimalisaties niet uitbreiden; volledige rolhulp, pilotfeedback en pilotrapportage pas bij stabiele schermen. | 9–10 |

Bronnen voor de architectuurreview: [ISA-88](https://www.isa.org/standards-and-publications/isa-standards/isa-88-standards), [ISA-95](https://www.isa.org/standards-and-publications/isa-standards/isa-95-standard), [OPC UA ISA-95 Job Order](https://reference.opcfoundation.org/specs/OPC-10031-4/4.1), [Job Response](https://reference.opcfoundation.org/specs/OPC-10031-4/4.3). Werkvrijgave, vierogen, offline beleid en precieze rollen zijn projectkeuzes op basis van D89, niet als letterlijke normclausules gepresenteerd.

### D99 – Herziening legacy-besluiten en uitstel van niet-kernfunctionaliteit (24 nov 2026)

Geert heeft alle adviezen uit bovenstaande review doorgenomen en goedgekeurd. De matrix is daarmee bindend voor de verdere MES-ontwikkeling. ISA-88/95 zijn leidende architectuurkaders; D89 en actuele MES-besluiten gaan vóór strijdige PoC-keuzes. Behoud de oorspronkelijke besluiten als historische uitleg, niet als opdracht om achterhaalde functies opnieuw te bouwen.

- Voer de goedgekeurde herzieningen uit in de aangegeven fasen; fase 1 levert het gezaghebbende autorisatiefundament en geen definitieve uitvoering van toekomstige procesmodellen. Tijdelijke legacy-routes mogen geen ongecontroleerde omweg rond dat fundament worden.
- De zelfstandige PGlite-browserdemo (D14) is geen verplichte deliverable of acceptatieomgeving meer. Windows-laptoppakket en echte PostgreSQL blijven leidend. Stop verdere compatibiliteitsinvesteringen; inventariseer afhankelijkheden voordat de demo en specifiek daarvoor bestaande tests/workflows gecontroleerd worden uitgefaseerd.
- Uitgebreide wandschermen en #92 naar fase 9; alleen beperkte read-only display-identiteit en autorisatie in fase 1. Volledige rolhulp, pilotfeedback en pilotrapportage naar fase 9. Storingsnotities herbeoordelen binnen fase 3; geen extra onderhoudssysteem.
- Geavanceerde SPC, Cpk, trends en aanvullende analyses naar fase 10. Geen generieke verplichting tot Excel-export van iedere tabel; behoud noodzakelijke export en bestaande herbruikbare UI-componenten. Geen verdere cosmetische/filteroptimalisatie vóór stabiele functionele kern.
- D97 blijft gelden: uitsluitend fictieve fixtures mogen opnieuw worden opgebouwd. Geen productiedata op onbekende/echte databases wissen. Herontwerp en uitstel zijn geen toestemming om bedrijfsregeltests te verzwakken of kritische functies onbeschermd beschikbaar te laten.
- Acceptatie per fase toetst de actuele goedgekeurde scope; documenteer de uitgestelde onderdelen, de afgeschermde tijdelijke interfaces, en de resterende overgang. Geen claim van formele ISA-conformiteit zonder toepasselijke normteksten en toetsbewijs.

## D100 – Begrensde afsluiting tussentijdse audit (24 nov 2026)

Geert stemt in met een integrale afbakening van de resterende audit, bundeling van noodzakelijke correcties en gerichte tests vóór verdere ontwikkeling. D89/D99 blijven leidend. Stop de opeenvolgende uitbreidingen van tijdelijke legacy-modellen; eerst een gerichte baseline op de huidige ontwikkelbranch. Een fase-1-blokker betreft uitsluitend het gezaghebbende autorisatiefundament, beveiliging van behouden interfaces, gegevensintegriteit of verplichte acceptatie. Ontbrekende toekomstige procescontext niet verzinnen. Verplaats definitieve domeinfunctionaliteit naar de reeds toegewezen fasen. Bij onveilig tijdelijk pad: sluit de omweg, beoordeel de impact en registreer het resterende werk. Geen verlaging van de acceptatie-eisen. De ROADMAP blijft enige planning; ACCEPTANCE-CRITERIA bevat bewijsgrenzen. Geen nieuwe release, volledige acceptatie-CI of merge vóór de afgesproken poorten.

## D101 – MES-permissions als enige gezaghebbende autorisatie (24 nov 2026)

Goedgekeurd door de opdrachtgever: laat de oude beheerdersrol en alle overige legacy-rollen functioneel vervallen als zelfstandige bron van autorisatie binnen fase 1. De actuele MES-grants, permissions, scope en vereiste kwalificaties zijn leidend voor operationele en administratieve handelingen. System Administrator is geen algemene inhoudelijke beheerder. Vervang oude rolcontroles in API, database en gebruikersinterface; de UI is geen beveiligingsgrens. Historische rollen en registraties blijven intact. Tijdelijke rolvelden mogen uitsluitend voor noodzakelijke compatibiliteit of identiteitstype blijven bestaan, zonder zelfstandig functionele rechten te geven. Verwijder fysieke velden pas na afhankelijkheidsreview en veilige migratie; geen automatische omzetting van oude rollen naar nieuwe grants. Behoud gecontroleerd eigenaarsonderhoud, bootstrap en herstel als expliciet begrensde technische processen, niet als applicatierol.

Binnen D100: inventariseer alle behouden interfaces, bundel noodzakelijke beveiligingscorrecties en test weigering bij ontbrekende/ingetrokken grants, verkeerde scope en functiescheiding, naast positieve regressies. Sluit onveilige uitgestelde interfaces zo nodig af in plaats van definitieve domeinfunctionaliteit vooruit te bouwen. Geen wijziging van de goedgekeurde fasering, geen verwijdering van historische feiten, geen formele ISA-conformiteitsclaim. Geen merge/release vóór afgesproken acceptatie.


## D102 – Eenmalige gecontroleerde initialisatie bestaande administratie (25 nov 2026)

Opdrachtgever akkoord met expliciete overgang voor bestaande accounts zonder MES-rechtenhistorie. Tot de pilot zijn uitsluitend fictieve gegevens gebruikt; schone bootstrap heeft de voorkeur voor de huidige PoC. Geen automatische omzetting van oude rollen. Alleen database-eigenaar, drie verschillende actieve persoonlijke accounts (één System Administrator, twee Security Administrators), drie verschillende persoonlijk bevestigde wachtwoorden, organisatorische goedkeuring met referentie. Behoud accounts, oude rollen en historische productiegegevens; verhoog sessiegeneratie van geselecteerde accounts. Exact drie grants, geen overige bevoegdheden, geen herhaling bij bestaande bootstrap/grant/aanvraaghistorie. Onveranderlijk bootstraprecord. Geen noodreset of alternatief bij verlies van bestaande MES-beheerrechten. Praktijkacceptatie blijft vereist.

## D103 – Uniforme MES-demo-initialisatie en Windows-acceptatie (25 nov 2026)

W1 geslaagd op Windows 0.62.1; W2 geblokkeerd: de historische fictieve dump plus één technische demo-identiteit bood niet alle MES-testaccounts. Opdrachtgever kiest uitsluitend actuele MES-demoaccounts voor nieuwe fictieve Windows-installaties en actuele gebruikersinstructies. Historische verwijzingen blijven intact, oude fictieve identiteiten worden alleen bij nieuw opbouwen van de fictieve dataset inactief. Negatieve testfixtures en migratiehistorie blijven waar nodig behouden. Geen automatische accounts, grants of deactivatie bij gewone upgrades. Migratie 0095 wijzigt uitsluitend de demo-indicatie. Heracceptatie en nieuw Windows-pakket vereist; geen merge/release vóór toestemming.

## D104 – Functionele acceptatie fase 1 en releasevoorbereiding (25 nov 2026)

Op 25 november 2026 is fase 1 functioneel geaccepteerd binnen de fictieve PoC-scope ([goedkeuring opdrachtgever](https://github.com/Gertjun/Manufacturing-Execution-System/pull/6#issuecomment-7171313853)). Geteste broncommit `582cf3c11308db77684d3062fed2fc1c2743bf80`, base `31c86973bf13848cba44fc38785084953fe65e39`, versie 0.62.1, schema 0095. [integrale CI 45645684067](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45645684067): Node 26 en Node 22 geslaagd; documentatiecontrole 45645661536 geslaagd. [Windows-build 45665375598](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45665375598): artifact MES-fase1-Windows-582cf3c, herkomst en SHA256 bevestigd. W1–W8: 107 controles, 106 rechtstreeks geslaagd en één als verwacht gedrag beoordeeld (werkplek blijft behouden). Zie [acceptatiebewijs PR #6](https://github.com/Gertjun/Manufacturing-Execution-System/pull/6#issuecomment-7171286531). Releasevoorbereiding 0.63.0 verandert de tree; nieuwe volledige CI vereist. Geen productieacceptatie of formele ISA-conformiteitsclaim.

De opdrachtgever accepteert de fictieve PoC-scope; geen toestemming voor merge of publicatie in dit besluit. D88/D90 blijven leidend; nieuwe releasetree moet beide suites doorstaan. W7 onderbroken redeninvoer: hervatting via START.bat gelukt, oorzaak niet gereproduceerd; geen bewijs van drie werkelijk onafhankelijke accounthouders. W8 oude noodsleutel functioneel geblokkeerd; verouderde aankondiging corrigeren. Operationele TLS, persoonlijke provisioning en intrekking, herstelreconciliatie, uitzonderingsherstel, hardware en fabrieksnetwerk vóór pilot. Uitgestelde domeinfuncties volgens D99 en ROADMAP. Geen automatische legacy-grants en geen echte gegevens.

## D105 – Portalstructuur, navigatie en UI-harmonisatie als afzonderlijke fase 3 (25 nov 2026)

Besluit opdrachtgever na praktijktest van officiële v0.63.0: het portalenscherm toont de juiste beschikbare portalen, maar de linkerbalk niet altijd; bijvoorbeeld mes.quality toont alleen Kwaliteit terwijl ook Production Execution beschikbaar hoort te zijn. Dit is een gemelde navigatie-inconsistentie, geen bewezen beveiligingslek. Centrale portalregistratie, gedeelde actuele permissionprojectie en uniforme UI worden structureel aangepakt vóór verdere productiefunctionaliteit. Zichtbaarheid is nooit de beveiligingsgrens; directe URL en API/database moeten onbevoegde toegang zelfstandig weigeren. Ondersteun meerdere rollen en relevante grant-/scopecombinaties zonder rechten te verruimen of functiescheiding te verzwakken. Uniforme schermopbouw, hoofdbalk, navigatie, namen, iconen, kleuren, typografie, tabellen, formulieren, knoppen, filters, statussen, fouten, dialogen, lege toestanden en herbruikbare componenten voor industrieel gebruik. Alle rollen, combinaties, mes.quality, overeenstemming navigatie, directe toegang en regressiebehoud testen; audit, integrale CI, Windows en formele acceptatie verplicht.

Fase 1 historisch ongewijzigd; fase 2 volledig afronden inclusief Process Engineering, regressies, audit, Windows, formele acceptatie, merge en release vóór fase 3. Nieuwe fase 3 #138–#140; alle oude fasen vanaf 3 schuiven één positie op: oud 3→4 middelen/stilstand, 4→5 planning, 5→6 CR/uitvoering, 6→7 EBR, 7→8 kwaliteit, 8→9 genealogie, 9→10 pilot, 10→11 Intelligence, 11→12 integraties/uitrol. De laatste twee worden behouden omdat zij al in de roadmap stonden; geen werkzaamheden vervallen. Historische fasenummers in D89–D104, oude matrices en fase-1-bewijs zijn te lezen volgens deze vertaalsleutel; actuele planning uitsluitend ROADMAP. D99-uitstel van niet-kernfunctionaliteit blijft gelden, behalve de expliciet goedgekeurde structurele UI-harmonisatie in nieuwe fase 3. Geen vervroegde domeinuitbreiding of wijziging van fase-1-acceptatie. Indicatief 1–2 ontwikkelingsdagen, geen deadline. Bij aanwijzingen voor echte autorisatie-omzeiling: afzonderlijk melden, impact bepalen en noodzakelijke beveiligingscorrectie niet uitstellen. Nu alleen planning/documentatie, geen implementatie fase 3.


### D106 – Uitbreidbare receptschaling, eenhedenmodel en massabalansen (25 nov 2026)

Opdrachtgever akkoord met opname in roadmap. ISA-88 en ISA-95 blijven leidende architectuurkaders (D89); formuleparameters, materiaalvereisten en werkelijk verbruik/productie zijn de aanknopingspunten. Niet-lineaire berekeningen, eenhedenengine, specifieke massabalansalgoritmen en KPI's zijn projectmatige technische invullingen, geen bewezen afzonderlijke ISA-verplichtingen. SI/ISO 80000 als aanvullend uitgangspunt voor grootheden/eenheden; ISO 22400 voor toepasselijke productie-KPI's. Exacte edities/clausules en formele normtoets blijven open.

- Fase 2 #141: centraal fysisch eenhedenmodel, gecontroleerde versiegebonden conversiedefinities en uitbreidbare, versiegebonden schaalregels, inclusief voorbereiding op niet-lineaire relaties, andere parameters en equipment. Integreer met MBR-conceptbeheer en vrijgave; behoud bestaande fixed/linear-definities en historische feiten. Geen rekenengine vooruitbouwen.
- Fase 6 #142: bereken en valideer bij Control Recipe met exact vastgelegde regelversies, context, input, eenheden en resultaten; geen impliciete conversies, lineaire fallback, onveilige scriptuitvoering of retroactieve wijziging. Massa/volume of massa/mol uitsluitend met toepasselijke bekende stofeigenschappen en condities. Onderscheid absolute en verschiltemperaturen, afronding, dimensies, bereik en cycli; ontbrekende gegevens blokkeren ongeldige berekening/vrijgave.
- Fase 9 #143: operationele massabalans per batch, lot, processtap/transformatie, theoretisch versus werkelijk verbruik/opbrengst, voorraadverandering, afval, bijproducten, bekende en onbekende verliezen, expliciete systeemgrens en volledigheid. Geen onbekende waarde als nul, geen dubbeltelling interne bewegingen.
- Fase 11 #144: historische vergelijkingen, rendement, structurele verliezen en procesoptimalisatie; traceerbare KPI-grondslag en datakwaliteit, geen automatische receptwijziging.

Fasering ongewijzigd; #141 is uitbreiding van werkpakket 2.4 en vereist eigen regressies vóór fase-2-acceptatie; #142 en #143 onderdeel van de kern vóór pilot, #144 na pilotpoort volgens bestaande planning. D105 blijft gelden. Precieze formulegrammatica, afrondingsbeleid en catalogus van eenheden/conversies worden bij implementatie ontworpen; geen willekeurige code of onbewezen conversies. Geen nieuwe implementatie of testbewijs in dit besluit.


## D107 – Uniforme huisstijl en visuele ontwerpstandaard binnen fase 3 (25 nov 2026)

Opdrachtgever breidt D105 uit: fase 3 heet **Portalstructuur, navigatie, UI-harmonisatie en visuele ontwerpstandaard**. Fase 2 eerst volledig afronden inclusief acceptatie, merge en release. Nu uitsluitend planning en besluit; geen technische implementatie. ISA-88/95, D89/D99/D101 en bestaande MES-besluiten blijven leidend voor inhoud, rechten en functiescheiding; actueel SQL-schema blijft bron voor fysieke relaties. Vormgeving verandert nooit architectuur of gegevensrelaties. Geen afzonderlijke ISA-conformiteitsclaim voor huisstijl.

| Kleur | Hex | Betekenis |
|---|---|---|
| Donkerblauw | #0B2E59 | Structuur, definitie en titels |
| Oranje | #F28C28 | Actie, uitvoering en accenten |
| Lichtblauw | #E7EEF6 | Structurele blokken |
| Lichtoranje | #FDEBD9 | Uitvoeringsblokken |
| Gebroken wit | #F4F7F9 | Algemene achtergrond |
| Tekstgrijs | #526578 | Ondersteunende tekst |

Donkerblauw bepaalt hoe het moet: architectuur, masterdata, producten, recepten/revisies, specificaties, configuratie, rollen/rechten en equipmentdefinities. Oranje laat zien wat er gebeurt: uitvoering, processtromen, batches/lots, stapregistraties, meetwaarden, besluiten, kwaliteitscontroles/vrijgave, wijzigingen en actieve werkzaamheden. Grijs voor ondersteuning en structurele relaties; groen/rood uitsluitend expliciete status (positief, fout, waarschuwing of blokkade); waarschuwingen onderscheidbaar van regulier oranje. Kleur nooit enige informatiedrager. In planning aparte semantiek: donkerblauw afgerond, oranje in uitvoering, lichtgrijs toekomstig, steeds tekststatus. Interactieve UI onderscheidt actie, focus, selectie en status van diagramsemantiek; contrast toetsen aan relevante toegankelijkheidseisen (voorgesteld WCAG 2.2 AA als toetskader; definitieve toepasselijkheid tijdens fase 3 vastleggen), niet blind alle paletcombinaties toepassen.

Diagramregels: zelfde entiteit consistent gekleurd in dezelfde semantische context; masterdata blauw/lichtblauw, transacties oranje/lichtoranje; oranje proces-/actiepijlen versus neutraal grijze databaserelaties. Pijlen aan blokranden, niet door tekst/blokken, consistente blokmaten, legenda waar nodig, korte Nederlandstalige functionele omschrijvingen van technische entiteiten; leesbaarheid boven paginatal. Geen verwarring tussen FK-relaties en procesvolgorde.

Scope: alle portalen, navigatie, pagina's, knoppen, formulieren, tabellen, dashboards, statussen, dialogen, fouten, typografie, witruimte, iconen, selectie; architectuur-, workflow-, proces- en datamodeldiagrammen, ERD's, roadmaps/Gantt, technische documentatie, presentaties, managementrapportages, opleiding en handleidingen. Centrale tokens/gedeelde componenten waar passend, vermijd CSS-duplicatie. Leg standaard in fase 3 vast in docs/mes/VISUAL-STYLE.md inclusief correcte/ongewenste voorbeelden en pijltypen. Onderzoek generator voor DATABASE.md; SQL-bron, reproduceerbaarheid en integriteitscontroles behouden. Geen handmatige afwijking van gegenereerd model. Bestaand PDF-naslagwerk MES – Van fabriek tot digitale productieomgeving is momentopname; later afzonderlijk actualiseren en harmoniseren.

Werkpakketten en volgorde in ROADMAP, acceptatie in docs/mes/ACCEPTANCE-CRITERIA.md. D105 #138–#140 blijven open en volledig van kracht. Fasen 4–12 gebruiken de standaard voor nieuwe UI/documentatie, geen vooruitbouw. Eerdere duurindicatie fase 3 herijken na inventarisatie, geen nieuwe deadline of pilotdatum. Behoud alle bestaande beveiliging, functionele eisen en acceptatiepoorten.


## D108 – MBR-beoordelingsmatrix en functiescheiding (25 nov 2026)

Opdrachtgever akkoord met voorgestelde matrix voor #112, aanvullend op D89 R02/R05/P04/P08/P11. Dit is projectbeleid, geen letterlijke ISA-normclausule. Matrixversie 1:

| Impactgebied | Engineering | Productie | Kwaliteit |
|---|---|---|---|
| Initieel recept | Ja | Ja | Ja |
| Administratieve header | Ja | Nee | Nee |
| Procedure en route | Ja | Ja | Ja |
| Parameters | Ja | Ja | Ja |
| Formule en materialen | Ja | Ja | Ja |
| Equipment | Ja | Ja | Ja |
| Personeelsvereisten | Ja | Ja | Nee |
| Instructies | Ja | Ja | Ja |
| Kwaliteitsspecificaties | Ja | Nee | Ja |
| Lotregels | Ja | Ja | Ja |
| Schaalregels | Ja | Ja | Ja |
| Overig/onbekend | Ja | Ja | Ja |

Engineering Approver, Manufacturing Manager en Quality Approver krijgen elk hun eigen concrete productspecifieke reviewpermission; geen nieuwe persoonlijke grants. Engineering altijd verplicht. Unie van handmatige en automatisch afgeleide impact; geen wegfilteren van vereisten door gebruiker. Onbekende impact conservatief alle drie domeinen. Geen zelfgoedkeuring (inclusief inhoudelijke bijdragers), één persoon per verplicht beoordelingsdomein per ronde, wijzigingen invalideren eerdere goedkeuringen. Besluit op exacte vastgezette inhoud, actuele autorisatie en herbevestigde identiteit. Goedkeuring is geen vrijgave. Technisch beheer geen automatische inhoudelijke bevoegdheid.

0118 implementeert matrix en persoonlijke preview; exacte rondes, bijdragerscontrole, unieke beoordelaars, herbevestiging, beslisregistratie en vrijgavepoort volgen. Geen goedkeurings- of statusmutaties beschikbaar totdat deze beveiligingen zijn geïmplementeerd en getest.

## D109 – Formele MBR-vrijgave en intrekking (25 nov 2026)

Opdrachtgever akkoord: Engineering Approver mag formeel vrijgeven en intrekken; Quality Approver mag eveneens intrekken. Process Engineer stelt op, D108 bepaalt beoordelingen. Vrijgever mag de onafhankelijke technische beoordelaar zijn, maar geen inhoudelijke bijdrager. Afzonderlijke productspecifieke permissions, geen automatische persoonlijke grants of technisch beheerrecht. Alle verplichte goedkeuringen, exacte actuele ronde, succesvolle inhoudelijke validatie, persoonlijke wachtwoordbevestiging en reden vereist. Intrekking afzonderlijk persoonlijk bevestigd besluit met reden. Vrijgave is geen batch-/kwaliteitsvrijgave.

0123 ontwerpuitwerking: released betekent formeel vrijgegeven, eventueel toekomstig; effectieve selectie en vervanging volgen uit ingangsdatum en historisch bewijs, niet uit timer of mutatie van oude records. Geen terugdatering of automatische terugval. Conservatief oplopende revisie en ingangsdatum, laatste vrijgegeven referentie (ook na intrekking); wijzigingen in dit planningsbeleid en herstel na ingetrokken geplande versie afzonderlijk toetsen. Geen CR-koppeling in fase 2. API, review-leestoegang en integrale regressies volgen.

## D110 – ISA leidend; legacywensen afzonderlijk beoordelen (25 november 2026)

Opdrachtgever akkoord: voor alle verdere MES-fasen ISA-88/95 en goedgekeurde MES-architectuur leidend, niet de featurelijst van de legacy-PoC. ISA is geen uitputtende checklist; noodzakelijke bedrijfs-/procesvereisten, veiligheid, wetgeving, kwaliteit, data-integriteit en gecontroleerde migratie blijven verplicht waar relevant en worden passend ontworpen. Een legacywens zonder aangetoonde noodzaak/architectuurfit gaat eerst naar het wishlist-/beoordelingsregister in ROADMAP.md; beoordeling van gebruikstaak, noodzaak, ISA-relatie, native alternatief, waarde, risico, beheer-/testlast en expliciet besluit vóór opname in fasescope. Strijdige vormen niet kopiëren. Behoud historische besluiten/bewijs en beveilig tijdelijke bestaande interfaces volgens D99; geen ongecontroleerde verwijdering of uitstel van noodzakelijke beveiliging.

Concrete wijziging #113: Process Engineering-portaal en gecontroleerde bronmigratie blijven fase 2; structurele MBR Excel-import/export vervallen als verplichte implementatie/acceptatie en gaan naar W01/W02. D46/D82 gelden niet als opdracht om nieuwe Excel-interfaces voor MBR te bouwen; D39 geen generieke exportverplichting (D99 blijft gelden). Bestaande legacy-export/sjablonen afzonderlijk inventariseren en beoordelen bij uitfasering (W03/W04), niet in deze wijziging verwijderen. Fictieve data vóór pilot: voorbereiden van broninventarisatie, mapping, validatie en representatieve tests; geen specifieke importer of feitelijke productiedatamigratie zonder echte bronbestanden. Historische ID's/feiten en veilige upgrade blijven beschermd. Werkelijke bronmigratie vóór relevante pilotinzet valideren. Geen extra fase; fase 3 en latere fasevolgorde ongewijzigd. Dit besluit wijzigt de toekomstige scope, niet historische releaseacceptatie.

## D111 – Gecombineerde Windows-praktijkacceptatie fase 2 en 3 (25 november 2026)

Opdrachtgever verplaatst de handmatige Windows-praktijktest van fase 2 naar na fase 3, omdat de interface daar nog wordt geharmoniseerd. Dit vervangt uitsluitend de betreffende acceptatievolgorde in D105/D107; historische besluiten blijven behouden. D111: fase 2 sluit technisch af na integrale regressies, audit, correcties en afzonderlijke technische acceptatie. De handmatige Windows-praktijkacceptatie van fase 2 wordt gecombineerd met die van fase 3 na UI-harmonisatie; geen uitstel van automatische functionele, beveiligings-, migratie- of pakketregressies. Fase 3 mag starten na expliciete technische acceptatie van de vastgelegde fase-2-baseline. Voorstel voor één officiële release na gecombineerde praktijkacceptatie; merge-/release-strategie en toestemming blijven bij opdrachtgever. Geen fase 4 vóór gecombineerde acceptatie en officiële release. Fase 1 en pilotpoort ongewijzigd.

## D111 – uitvoeringsvastlegging 26 november 2026

Technisch geaccepteerd op 26 november 2026: head `8987ea70e70aa079d77e71af2ef934bc3b9285d5`, base `ea3b78bc938647140b4e228e9382761504518906`, tree volgens audit `4fca93c0701d4f0cd50048368afeb419835686fc`, schema 0129. [Integrale workflow 675](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45772048106) en [documentatiecontrole 386](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45771796735) geslaagd. [Audit](https://github.com/Gertjun/Manufacturing-Execution-System/pull/7#issuecomment-7185305836) en [expliciete acceptatie](https://github.com/Gertjun/Manufacturing-Execution-System/pull/7#issuecomment-7185377148). 113.7a–f technisch afgerond; beperkingen uit audit blijven gelden. Oorspronkelijke strategie: fase-2-branch en PR 7 open laten, fase 3 vanaf exact deze head; vervangen door het onderstaande besluit tot merge zonder release. Gecombineerde Windows-praktijkacceptatie en afzonderlijke toestemming vóór publicatie en fase 4. Geen productie-/pilotacceptatie.

## D112 – Technische merge en afzonderlijke publicatie (26 november 2026)

Op 26 november 2026 heeft de opdrachtgever de branchstrategie gewijzigd: technisch geaccepteerde fase 2 is via PR 7 gemerged naar main (`411a9d30aa09edb43121108b631bbe6f112ce5e9`), met exact dezelfde tree als 8987ea7 (`4fca93c0701d4f0cd50048368afeb419835686fc`). [Mergecontrole workflow 678](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45776097688) groen via hergebruik van eerder integraal testbewijs; [documentatiecontrole 388](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45776097577) groen. PR 8 vergelijkt voortaan met main; fase 3 blijft afzonderlijk technisch te accepteren. Technische acceptatie kan na expliciete toestemming tot merge leiden; praktijkacceptatie en afzonderlijke releasetoestemming blijven vereist voor publicatie. D111 en gecombineerde Windows-praktijkacceptatie blijven ongewijzigd; geen fase 4 vóór officiële publicatie. Officiële release blijft v0.63.0.

## D113 – Eén MES-gebruikersomgeving (26 november 2026)

Opdrachtgever bevestigt: vanuit het perspectief van de gebruiker geen onderscheid tussen twee applicaties; Production Execution is gewoon een portaal binnen hetzelfde MES, net zoals Kwaliteit of Process Engineering. Gelijke herkenbare aanmelding, portalkeuze, navigatie en huisstijl; technische frontendgrens in 138.1 beoordelen, geen samenvoeging vooraf besloten. Offlinefunctionaliteit, werkstationbinding, scanner, persoonlijke autorisatie en noodzakelijke herbevestiging behouden. D107 ontwerpbaseline in VISUAL-STYLE.md; WCAG 2.2 AA technisch toetskader, geen formele conformiteitsclaim. Geen domeinuitbreiding.

## D114 – Zakelijke MES-huisstijl B+ (26 november 2026)

Opdrachtgever keurt variant B+ goed. Donkerblauwe hoofd-/linkernavigatie, actieve route met subtiel oranje zijaccent; witte omlijnde primaire (contrasterend oranje #B45309), secundaire (donkerblauw) en destructieve (rood) knoppen; witte informatiekaarten met betekenisvol accent, rustige tabellen met lichtblauwe koppen, compacte statusiconen met tekst, grotere kleurvlakken voor kritieke meldingen, 4–8 px radius, minimale functionele schaduw, uniforme lijniconen. D107-palet en betekenis blijven voor diagrammen/documentatie behouden. VISUAL-STYLE.md v2 vervangt uitsluitend tegenstrijdige UI-voorstellen uit v1; D113, offline, security, domeinscope en acceptatiepoorten ongewijzigd.

**Aanvulling D114 (26 november 2026):** opdrachtgever kiest variant B voor kaarten met openstaande acties: doorlopende blauwe linkerrand van 3 px, geen inspringing, gecombineerd met bestaande semantische bovenrand van 3 px en hoekradius 8 px. Alarm- en waarschuwingsaccenten behouden hun eigen breedte en betekenis.

**Herziening D114 (26 november 2026):** opdrachtgever kiest één breedte van 6 px voor alle verticale linkeraccenten; ook waarschuwingen, alarmen en actieve linkernavigatie. Dit vervangt de eerdere 3 px voor open acties en afwijkende alarmbreedtes. Horizontale accenten blijven 3 px; gewone randen en grafieklijnen zijn geen accent. Centrale CSS-token en regressieborging verplicht.

**Aanvulling D114 (26 november 2026):** opdrachtgever keurt grafiekpalet C en zachte regelkaartzones goed; centrale tokens maken latere finetuning mogelijk zonder roadmap te blokkeren. Vullingen, signaleringskleuren en statistische regelgrenzen blijven onderscheiden. D70 en bestaande berekeningen behouden.

**Aanvulling D64 (26 november 2026):** opdrachtgever keurt uitbreiding naar acht CSS-viewports goed: Full HD 1920×1080 en 4K UHD 3840×2160 naast de zes bestaande. Eén gedeelde testmatrix, ook grote schermen in de beperkte displaytest. Windows-schaling 100/125/150/200% afzonderlijk opnemen in D111-praktijkacceptatie; viewportemulatie is geen bewijs van fysieke resolutie of Windows-DPI. Geen wijziging van D99-displaybeperking.

## D115 – CI-minuten beperken zonder afzwakking acceptatie (26 november 2026)

Opdrachtgever akkoord met optimalisatie vóór vervolg fase 3. Bundel werkpakketten; snelle broncontroles vóór CI, gerichte ontwikkeltests, integratie op mijlpalen, volledige acceptatie bij faseafronding. Streefwaarde 50% minder runnerduur per vergelijkbare hoeveelheid werk, nog te meten. npm-cache op lockbestanden, verouderde documentatieruns annuleren, aparte Chrome-schermregressie via `scherm-test` (geen acceptatiebewijs). Bestaande volledige Node 22/26-suite, schema-, security-, diagram-, audit-, Windows- en releasepoorten behouden. Geen automatische versie/release. Nulmeting: run 45813077111 op 4cb17b9: Node 22 50 s, Node 26 713 s waarvan Chrome-schermtests 449 s; documentatie 8 s (45813078696), diagram 42 s (45813077217). Vorige acceptatie 45809007874: 42 + 690 s. Beide integrale runs faalden in Chrome; op verzoek blijft de laatste bevinding open tot na CI-optimalisatie. Geen verklaring over de oorzaak of acceptatie. Bron: jobtijdstempels, niet de facturatie.

**Aanvulling D115 (26 november 2026):** opdrachtgever akkoord met individuele regressies en verplichte groene ontwikkeltests vóór integrale acceptatie. Aanleiding: integrale run 45820963850 op f6e9538 faalde in Chrome na 683 s Node26; Node22 37 s groen, Chrome 433 s; diagram 45820964158 groen. Nieuwe testmatrix was niet vooraf uitgevoerd. Expliciete allowlist van zes individueel selecteerbare scripts (flow, formaten, productie, planning, sjabloon, engineering); juiste fictieve fixture per script, volledige 90-dagenreeks waar vereist. Overige muterende scripts blijven samenhangende suite. Geen argument behoudt volledige bestaande volgorde en dekking. Individuele job telt niet als acceptatie. Verplichte procespoort: gewijzigde regressies vooraf aantoonbaar groen; bij gedeelde impact relevante samenhangende suite; daarna audit en integrale acceptatie. Nog geen automatische gate of gemeten individuele besparing; huidige fout blijft open tot gerichte herstelronde.


## D115 – risicogestuurde verdeling CI en Windows (26 november 2026)
Opdrachtgever akkoord met A (verplicht automatisch: bedrijfsregels, integriteit, security, berekeningen), B (praktisch: fysieke apparaten, leesbaarheid, ergonomie, Windows), C (gecombineerd: technische regressies plus representatieve praktijk). Geen functionele assertions verwijderd. Standaard ontwikkelmatrix: telefoon staand, tablet staand, laptop; `scherm-formaten-uitgebreid-test` en `scherm-review-test` gebruiken alle acht viewports. `scherm-test` gebruikt de basismatrix. Integrale acceptatie blijft voorlopig standaard acht viewports (fase 3 vereist dit); geen reductie van acceptatiedekking zonder expliciete risicoafweging en bewijs. Full HD/4K-displaycontrole blijft. Visuele reviewshots uitsluitend met MES_SCREENSHOTS=review; foutdiagnose en barcode-decodebeeld behouden; PDF/Excel-inhoudscontroles ongewijzigd. Meldingen: Playwright-browserklok versnelt normale 60s-poll; echte API/database blijven, praktische werkelijke verversing bij relevante fase. Individuele meldingentest via `scherm-meldingen-test` met verse historische fixture, runtime-isolatie nog te bewijzen. Linux-pakketregressie bij relevante ontwikkelwijzigingen en integrale acceptatie; Windows-basisprotocol plus fasespecifieke checks, hardware/netwerk/pilotpoorten ongewijzigd. Geen verplaatsing van security-/integriteitsasserties. Baseline 45820963850: Node22 37s + Node26 683s; Chrome 433s, pakket 73s; eerdere geslaagde Chrome 45818078177 406s. Besparing nog niet gemeten, oorspronkelijke fase-3-fout blijft open.


D115 verificatie 26 november 2026, head 85f7ea3 tegen main 411a9d3: documentatie 45827441612 groen; individuele productie 45827603948 groen (146 s), basisformaten 45828121067 groen (171 s), meldingen 45829004253 groen (134 s), uitgebreide formaten 45829695975 groen (285 s). Alle vier op dezelfde bron; eerdere twee regressiefouten gericht groen. Basis versus uitgebreide formaatjob: 114 s / 40% minder runnerduur; productie versus eerdere integrale 720 s: 574 s / 79,7% minder, niet gelijkwaardige dekking. Meldingen zelf circa 13 s; fixturevoorbereiding circa 68 s, kandidaat voor toekomstige optimalisatie, geen wijziging aan fixtures nu. D115 geïmplementeerd en gericht geverifieerd; geen bewijs van alle overige individuele selecties of reviewshotmodus; volledige suite en Windows-acceptatie blijven open. Geen projectbrede facturatieclaim. Integrale acceptatie pas na documentatiecontrole en review op nieuwe head; geen merge/publicatie zonder akkoord.


## D116 – Gefaseerde gebruikershandleidingen en onderhoud (27 november 2026)

Opdrachtgever stelt vier documentatiemomenten vast na functionele stabilisatie en praktische validatie van fasen 6, 9, 10 en 12, als onderdeel van de betreffende faseafronding (DOC6/DOC9/DOC10/DOC12 in ROADMAP). Geen uitgebreide gebruikershandleidingen in fasen 0–5; noodzakelijke instructies voor veiligheid, kwaliteit, autorisaties, gegevensintegriteit, installatie en operationele continuïteit altijd actueel en beschikbaar vóór ingebruikname. Fase-11-functionaliteit die eerder in gebruik komt vereist vooraf de bijbehorende instructies.

- DOC6: Process Engineer, Engineering Approver, Maintenance Technician en Production Planner. Volledig engineer-stappenplan van nieuw product tot vrijgegeven MBR: receptstructuur, productiestappen, parameters/grenzen, schaalregels, eenheidsconversies, middelenvereisten, lotvorming, MOC en revisiebeheer. Wacht op gevalideerde middelen- en uitvoeringsfuncties uit fasen 4 en 6. Praktijkvalidatie per rol.
- DOC9: Operator, Shift Supervisor, Quality Technician en Quality Approver; elektronische batchdossiers, materiaalgenealogie en traceerbaarheid. Eerdere handleidingen uitsluitend functioneel noodzakelijke aanvullingen. Praktijkvalidatie per rol.
- DOC10: Integrale validatie bestaande handleidingen; basishandleiding Manufacturing Manager, System Administrator, Security Administrator, Display Account; IT-installatie, onderhoud, back-up en herstel; training per rol, snelstartkaarten, pilotdraaiboek inclusief terugvalprocedure, definitieve publicatie van pilotgevalideerde documentatie. Verplicht vóór daadwerkelijke pilot; koppeling #134/#128/#74/#129/#10.
- DOC12: Uitbreiding Manufacturing Manager en Process Engineer (analyse), handleiding Analyst, IT-integraties en Integration Account, uitroldraaiboek overige hallen, gerichte actualisatie bestaande handleidingen. Fase 11: OEE, SPC, Cpk, massabalansen, rendementsanalyse, RCA en CAPA; noodzakelijke instructies vóór eventuele eerdere ingebruikname.

Eén centrale versiebeheerde Markdown-bron in `docs/manuals/` (aanmaken bij uitvoering, niet nu); modulaire gedeelde hoofdstukken; uit dezelfde bron afdrukbare PDF en geïntegreerde applicatiehulp genereren. Nederlandstalig, consistente MES-/ISA-88/95-terminologie, centrale huisstijl D107/D114 en screenshots van werkelijk gerealiseerde en gevalideerde applicatie; per handleiding gevalideerde MES-versie vastleggen. D59 bestaande offline rolhulp/A4 blijft tot gecontroleerde overgang; D99 volledige rolhulp wordt gefaseerd uitgewerkt via #134, zonder parallelle handmatige bron. #128 organisatorische acceptatie en #74 training blijven verplicht; DOC10 publicatie en trainingsmateriaal vóór pilot, niet achteraf.

Inhoud per handleiding waar relevant: doel/toepassingsgebied; rol/bevoegdheden/verantwoordelijkheden; benodigde informatie/voorbereiding; stapsgewijze bediening; invoervelden/instellingen; screenshots; uitgewerkte voorbeelden; validatiecriteria; veelgemaakte fouten/foutmeldingen/oplossingen; blokkades/uitzonderingen/escalatie; begrippenlijst; versie-/wijzigingshistorie. Hergebruik als basis voor praktische acceptatietests waar passend; geen vervanging van technische regressies.

Onderhoud: tijdens ontwikkeling alleen behoeften en wijzigingspunten registreren; geen standaardactualisatie na iedere softwarewijziging, geen automatische screenshots bij cosmetische wijzigingen. Bundel documentatie op vier momenten; alleen functioneel noodzakelijke wijzigingen tussendoor, met bovengenoemde uitzonderingen. Geen aparte zware Actions-workflows; combineer controles met faseafronding en bestaande D115-optimalisaties voor documentatie/diagrammen; geen onnodige diagramgeneratie. Bij uitvoering bewijs per rol, gevalideerde versie, publicatie en eventuele beperkingen vastleggen. Geen handleidingen/PDF/helpfunctie of runtimewijziging nu; geen gewijzigde ontwikkelvolgorde, acceptatiebron of releaseprocedure. D116 is aanvullend op D59/D99/D107/D114/D115 en wijzigt uitsluitend het tijdstip en toekomstige bronmodel van uitgebreide rolhandleidingen.


**Aanvulling D115 (27 november 2026):** opdrachtgever akkoord met CI-optimalisatieronde #146 na officiële publicatie v0.64.0 en vóór fase 4. Exact PR-head, base en testmodus moeten aantoonbaar overeenkomen; geslaagde expliciete bewijsmarker en geslaagde run/job verplicht. Ontbrekend bewijs, API-fout of latere mislukking valt terug op echte test. Statuswijzigingen en gerichte herhalingen mogen bestaand bewijs hergebruiken; label ci-force-herhaling maakt een bewuste herhaling mogelijk. Integrale acceptatie-test en scherm-review-test blijven altijd uitvoeren. Per label afzonderlijke concurrency zodat irrelevante labels geen lopende ontwikkeltest annuleren. Bestaande main-/releaseverificatie en alle testasserties ongewijzigd. CI-C/D/E en integrale borging volgen; geen besparing geclaimd vóór meting.

**Afsluiting D115/#146 (27 november 2026):** opdrachtgever accepteert c43c34e technisch met vastgelegde beperkingen en geeft toestemming voor PR #11; gewone merge naar a03d72d, identieke tree acd290ce608dd380597a6ff5aac0b9d4a9af4bb7. V01–V09 technisch afgerond. 14/14 beleidstestgroepen #779; integraal #780 en diagram #29 groen; ready_for_review #781 en postmerge #782 hergebruiken bewijs; documentatie #452 groen. Bij herstarts, onvolledige metadata, overlappende tegenstrijdige resultaten of recentere relevante fouten conservatief opnieuw testen; integrale acceptatie en reviewshots niet overslaan. Schermbundel uitsluitend als volledige bundel hergebruiken; geen afleiding naar afzonderlijke tests. Mergebewijs voor beide suites, identieke tree en expliciete checkout, inclusief recentere mislukkingen. Meetresultaten en beperkingen in ROADMAP #146: 27,1–36,6% minder bundelrunnerduur, circa 89% compatibiliteitsbewijs en 98,3% bundelbewijs; 96,5% kortere workflowduur na merge, geen facturatieclaim. Gelijktijdige aanvragen/reopened, gewijzigde-schemahergebruik en fysieke pakketbescherming niet afzonderlijk live getest; diagrammen automatisch gecontroleerd. Geen nieuwe release of functionele wijziging. Fase 4 pas na administratieve afsluiting; nog niet gestart.

**Aanvulling D115 (27 november 2026, opdrachtgever akkoord):** tijdens actieve ontwikkeling in een concept-PR mag uitsluitend afgeleide technische documentatie (DATABASE.md en fysieke ERD/SVG's) achterlopen. Het gegenereerde overzicht vermeldt zijn schemaversie; actuele SQL is leidend. De automatische PostgreSQL-documentatievergelijking wordt in concept-PRs uitgesteld; gewone documentatiebroncontroles blijven actief. Op main en bij niet-concept-PRs blijft de bestaande relevante documentatievergelijking actief. Gerichte diagramcontrole blijft beschikbaar. Iedere schemawijziging behoudt migratie, identiek installatieschema, gerichte PostgreSQL-integriteits-, security- en upgradecontroles. Vóór faseacceptatie en officiële release volledig hergenereren en daadwerkelijk verifiëren; integrale Node 22/26, schema-equivalentie, DATABASE.md-vergelijking en afzonderlijke Diagramcontrole blijven verplicht. Releasebewijs vereist ook geslaagde schema- en diagramstappen op identieke geaccepteerde tree. Geen versoepeling van runtime-tests of noodzakelijke veiligheids-/securitydocumentatie. Geen nieuwe release of heropening van afgerond werkpakket #146; verificatie van deze aanvulling volgt.

Gerichte `database-baseline` blijft SQL, security, API, upgrade en OpenAPI testen, maar genereert geen databaseplaatje. Gebruik op een logisch documentatiemoment het label `schema-generatie` (afzonderlijke lichte generatiejob, artifact met broncommit, DATABASE.md en technische SVG's; geen acceptatiebewijs). Neem de output gecontroleerd op in de PR; daarna werkelijk `acceptatie-test` uitvoeren en Diagramcontrole verifiëren. Bij herhaling het generatielabel eerst verwijderen. Generatorclassificatie en domeinindeling vóór generatie actualiseren.

## D117 – Geen stilzwijgende eenheidswissel bij catalogusgebonden receptkoppeling (28 november 2026)

Bij het koppelen van een bestaande receptcapaciteit of equipmentschaalbron aan een catalogusdefinitie bepaalt de server de eenheid. Wijkt die af van de vastgelegde eenheid, dan weigert de database (0161, SQLSTATE 23514, HTTP 422); er wordt niets omgezet of geraden. Dit maakt de bestaande schermcontrole een databaseregel (D9). Een capaciteit in een andere eenheid vraagt eerst expliciet wissen en daarna nieuw vastleggen. Broncodes van historische schaalbronnen volgen de gekozen definitie (samengestelde FK); afwijkende historische codes worden niet automatisch vertaald.

## D118 – Storingsnotities na herbeoordeling (#116.4, 28 november 2026)

Opdrachtgever kiest: bestaande eindnotities bij processtapstilstand (0027, #31, D65) blijven onveranderd leesbaar als historie, met de oorspronkelijke persoon (`beeindigd_door`). Het huidige invoerscherm vraagt bij het beëindigen van een processtapstilstand geen notitie meer; herstelnotities horen bij de middelstilstand (0149, online). De API en de database blijven een notitie van oudere invoerschermen met een wachtrij aannemen en bewaren (D18); geen databaseweigering, geen gegevensverlies en geen automatische overzetting naar middelen (historische gegevens niet gokken). Gevolg: een processtapstilstand die offline wordt beëindigd, krijgt geen notitie meer; de middelstilstand werkt alleen online. Herzien als de offline vastlegging van herstel in de praktijk nodig blijkt (Windows-praktijktest).

## D119 – Gecombineerde Windows-praktijkacceptatie fasen 4–6 (28 november 2026)

Opdrachtgever akkoord: [PR #13](https://github.com/Gertjun/Manufacturing-Execution-System/pull/13#issuecomment-7244897755). Fase 4 technisch geaccepteerd op be7a0d7e357f9d32fa49f4291b2a7a4106b83440, schema 0161; technisch gemerged naar 3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869 met inhoudelijk identieke tree. Integrale CI 46182163208, diagramcontrole 46182163090 en documentatiecontrole 46182143224 geslaagd. Alleen de handmatige Windows-praktijkacceptatie wordt uitgesteld tot na fase 6. Afzonderlijke PR, audit, integrale automatische regressie en technische acceptatie per fase blijven verplicht. Beoordeel intrekking tijdens wachten op replay-lock (#115) vóór afhankelijke ontwikkeling; bij uitsluitend op Windows onderzoekbare blokkade uitstel heroverwegen. DOC6 na praktische validatie; gezamenlijke officiële release alleen na afzonderlijk akkoord; fase 7 pas na gezamenlijke acceptatie. D111/D112 aangevuld, geen pilotvrijgave. Officiële versie blijft 0.64.0.

## D120 – Bestaande dagplanning naast nieuwe werkvrijgave in fase 5 (28 november 2026)

Opdrachtgever akkoord met besluitpunt B4 uit het ontwerpcontract #117 (`docs/mes/PLANNING-DISPATCHING.md`). ISA-95 en ISA-88 blijven architectuuruitgangspunt. Gedetailleerde productieplanning (dag-, lot- en batchplanning) en werkvrijgave (dispatch) horen beide bij de MES-scope, maar zijn functioneel en technisch afzonderlijke activiteiten; een volledig ERP- of APS-systeem valt buiten de pilotscope.

- De bestaande dagplanning en plannerfunctionaliteit (`stapplanning`, plannerbatches, lotvoorstellen, `planning.ts`) blijven in fase 5 werken. Geen verwijdering van gebruikersfunctionaliteit zonder afzonderlijke toestemming.
- De nieuwe werkvrijgave wordt gebouwd volgens de scope van fase 5 (#117–#119) en is de enige vrijgavelogica: geen tweede of tegenstrijdige vrijgaveroute in de oude planning.
- De oude plannerroute mag verplichte werkvrijgavecontroles niet omzeilen zodra die van toepassing zijn. Concreet: een batch of job order die onder de nieuwe werkvrijgave valt, kan niet via legacy-functies worden aangemaakt, gestart, verplaatst, vervallen verklaard of in een lot gezet buiten de vrijgavefuncties om; dit wordt in de database afgedwongen en met negatieve regressies getest.
- Bestaande planningsgegevens en historische traceerbaarheid blijven ongewijzigd behouden; geen automatische omzetting of verzonnen koppeling van legacy-planning naar productieorders of job orders.
- De uiteindelijke integratie en harmonisatie van de dagplanning met het nieuwe model is vervolgwerkpakket #147 in de ROADMAP. (Aanvulling 29 november 2026, D124/C5: plannerbatches zonder job order zijn alleen tijdelijk startbaar; D120 geldt pas als opgelost wanneer geen nieuwe batch zonder werkvrijgave kan starten; #147 is verplicht vóór de pilot.)
- De samenhang tussen planning, werkvrijgave en productie-uitvoering valt onder de regressietests van fase 5 en de gecombineerde Windows-praktijkacceptatie (D119).

Besluitpunten B1, B2, B3 en B5 blijven open tot een afzonderlijk besluit; DDL die daarvan afhangt wacht daarop. (Stand 29 november 2026: B1–B3 besloten in D121, B5 in D122.)

## D121 – Omvang job order, bevoegdheden en herauthenticatie werkvrijgave (28 november 2026)

Opdrachtgever akkoord met besluitpunten B1, B2 en B3 uit `docs/mes/PLANNING-DISPATCHING.md`. ISA-88 en ISA-95 blijven leidend; geen onnodige uitbreiding van de pilotscope en geen ERP-, APS- of aanvullende gereguleerde compliancefunctionaliteit.

**B1 – omvang.** Eén work request per toekomstig lot, één job order per batch. Processtappen blijven onderdeel van de batchspecifieke recept- en uitvoeringsstructuur (ISA-88). Het variabele aantal batches per lot en verschillende receptversies van hetzelfde product binnen één lot blijven ondersteund, tenzij expliciet incompatibel. Vrijgave, status, voortgang en traceerbaarheid worden per job order vastgelegd. Geen job order per processtap nu; het model sluit die uitbreiding niet uit (job order verwijst naar recept, niet naar stappen).

**B2 – bevoegdheden.** Shift Supervisor geeft standaard werk vrij en trekt vrijgave in. Production Planner geeft uitsluitend vrij met de afzonderlijke rol `work_release_delegate`. Manufacturing Manager trekt in en geeft alleen vrij met diezelfde afzonderlijke rol. Technische beheerders krijgen geen operationele productierechten. Receptvrijgave (`recipe.release`), werkvrijgave (`dispatch.release`/`dispatch.revoke`) en kwaliteitsvrijgave blijven strikt gescheiden permissions. Alles server-side afgedwongen. Spoedvrijgave omzeilt geen productie-, recept-, kwaliteits- of veiligheidsvoorwaarden. Intrekking bij gestart werk onderbreekt de uitvoering niet ongecontroleerd en wist geen uitvoeringsgegevens; daarvoor zijn de gecontroleerde uitvoeringsprocessen (holds, fase 6/8).

**B3 – herauthenticatie.** Persoonlijke wachtwoordbevestiging verplicht bij normale werkvrijgave, spoedvrijgave, intrekking en annulering van reeds vrijgegeven werk. Reden verplicht bij spoedvrijgave, intrekking en annulering. Reguliere planningshandelingen en conceptwijzigingen zonder wachtwoord. Materiële wijziging van vrijgegeven werk alleen na intrekking en een nieuwe geldige vrijgave. Collectieve vrijgave met één herauthenticatie waar praktisch, mits iedere batch afzonderlijk gevalideerd en in de audit vastgelegd; blijkt dat substantiële scope-uitbreiding, dan als vervolgwerkpakket registreren.

Motivatie: per-batch job orders houden traceerbaarheid en vrijgave op het niveau van de batch, zonder een tweede procedurele structuur naast het recept; aparte permissions voorkomen dat recept-, werk- en kwaliteitsbesluiten in één bevoegdheid samenvallen; herauthenticatie alleen op besluiten die productie in gang zetten of stoppen houdt reguliere planning licht.

Uitwerking: 0163 (rollen en permissions, persoonlijke order- en schedulefuncties), 0164 (work requests en job orders). B5 (moment van batchnummeruitgifte) blijft open en raakt alleen de werkvrijgave (#119). (Stand 29 november 2026: B5 besloten in D122.)

## D122 – Batchnummer bij eerste werkvrijgave en collectieve vrijgave (28 november 2026)

Opdrachtgever akkoord met besluitpunt B5: het officiële batchnummer wordt bij de eerste succesvolle werkvrijgave toegekend, niet pas bij de start op het invoerscherm. ISA-88/95 blijven leidend.

- Iedere job order heeft vanaf aanmaak een interne, stabiele identiteit (`JO-` code en UUID); middelen, personeel, capaciteit, receptversie en planningsgegevens worden vóór vrijgave gekoppeld. Geplande job orders zijn zonder batchnummer zichtbaar in de planning.
- Statussen: gepland, vrijgegeven, in uitvoering, afgerond en geannuleerd (bestaand job-ordermodel 0164). Werkvrijgave is geen productiestart en geen kwaliteitsvrijgave; de batch staat na vrijgave als `gepland` met `bron = planner`.
- Nummering: bestaande notatie `B-JJJJ-NNNN` en systematiek (zelfde reeks per jaar en dezelfde lock als de bestaande planning), centraal in de database. Uitgifte en vrijgave in één transactie; uniek en onveranderlijk. Het nummer blijft bij intrekking, herplanning en hervrijgave van dezelfde batch; geannuleerde batches vervallen met hun nummer en dat nummer wordt nooit opnieuw uitgegeven. Een nummer uit een teruggedraaide transactie is niet uitgegeven (er bestaat geen batch mee).
- Herhaalde verzoeken met hetzelfde verzoek-ID geven de vastgelegde uitkomst terug zonder nieuwe uitgifte.
- Collectieve vrijgave: meerdere job orders met één persoonlijke wachtwoordbevestiging; iedere job order afzonderlijk gevalideerd, eigen nummer, eigen vrijgaverecord met persoon en tijd. Gedeeltelijke vrijgave alleen als de vooraf getoonde controle (welke wel, welke niet) nog exact klopt; wijkt die af, dan gebeurt er niets.
- D120-uitwerking: oude planner- en operatorroutes kunnen een batch onder werkvrijgave niet laten vervallen, verplaatsen naar een andere dag, van product wisselen, verwijderen of starten zonder geldige vrijgave; databasebewaking voor iedere gebruiker. Bij de daadwerkelijke start worden de actuele voorwaarden opnieuw getoetst (actieve vrijgave, niet verlopen, recept niet ingetrokken). Bestaande batches zonder job order, gestarte en historische batches blijven ongewijzigd werken; de bestaande dagplanning blijft (D120).
- Geen ERP-, APS- of aanvullende nummeringsfunctionaliteit.

Motivatie: een nummer bij vrijgave maakt vrijgegeven werk direct herkenbaar en traceerbaar voor de vloer en sluit aan op de bestaande plannerbatch, zonder dat planning nummers verbruikt voor werk dat nooit wordt vrijgegeven.

Uitwerking in 0165. Gevolg: tests die een job order als vrijgegeven simuleren, moeten een batch meegeven.

## D123 – Officiële batchnummers onafhankelijk van vrij ingevoerde nummers (29 november 2026)

Opdrachtgever akkoord met het oplossen van R-F5-01 vóór de rest van fase 6. Dit wijzigt het onderdeel "dezelfde reeks per jaar" uit D122.

- De werkvrijgave geeft het volgende nummer na het hoogste officieel uitgegeven nummer van het jaar (batches met een job order, ook geannuleerde) en slaat ieder nummer over dat al bestaat. Notatie `B-JJJJ-NNNN`, batchnummerlock, uitgifte in dezelfde transactie, uniciteit, nummerbehoud bij hervrijgave en geen hergebruik blijven zoals in D122. Het jaar volgt de fabriekstijd.
- Een via de tijdelijke operatorroute of de bestaande dagplanning vrij ingevoerd of hoog nummer blokkeert de werkvrijgave daardoor niet meer. Tijdens de overgang kan een officieel nummer eenmalig een gat in oude, nooit officieel uitgegeven nummers opvullen; een bestaand nummer wordt nooit opnieuw gebruikt.
- De oude routes zelf blijven tot #120 ongewijzigd (D98, D120); hun eigen telling (hoogste nummer + 1) valt buiten deze correctie.

Uitwerking in 0171.

## D124 – Control Recipe en batchuitvoering: besluitpunten C1–C7 (29 november 2026)

Opdrachtgever akkoord met de voorstellen C1–C7 uit het ontwerpcontract #120.1, onder aanvullende voorwaarden die onderdeel zijn van de functionele acceptatiecriteria. Volledige voorwaarden in [docs/mes/CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §13; hier de kern.

- Algemeen: ISA-88/95 leidend; MES op Level 3, geen PLC/DCS-besturing, procesregeling of veiligheidsfuncties; bestaande besluiten, MOC, autorisaties, receptrevisies, job orders, work requests en lotstructuur blijven; één job order per batch; geen dubbele bronnen of alternatieve uitvoeringsroutes; scope beperkt tot roadmap en betrouwbare pilot.
- C1: Control Recipe ontstaat bij werkvrijgave met berekening en validatie; onveranderlijke vrijgavebaseline en startbaseline; startvoorwaarden opnieuw bij start; onderscheid vrijgegeven, bij start en uitgevoerd; relevante wijziging vóór start → herbeoordeling of nieuwe vrijgave; transactioneel en bestand tegen dubbele verzoeken.
- C2: vaste koppeling per receptrevisie tussen receptstappen, processtappen, parameters en invoervelden op stabiele identiteit; versies vastgelegd; volledigheid en consistentie bij receptvrijgave, blokkade bij ontbrekend, inconsistent of niet ondersteund; Control Recipe leidend voor batchspecifieke instructies, parameters, doelwaarden, procesgrenzen en geplande hoeveelheden; invoerscherm behouden; geen tweede recept- of parameterbeheer; wijzigingen aan vrijgegeven koppelingen via MOC.
- C3: uitsluitend vast en lineair; SI-dimensies en gevalideerde conversies; expliciete afronding en precisie; reproduceerbaar; niet-ondersteunde regels mogen in concept, blokkeren productievrijgave, geen fallback; nooit herberekenen.
- C4: oude operatorroute in één keer sluiten, server-side, ook voor oude API's, URL's, clients en offline synchronisatie; offlinegegevens behouden in een geautoriseerd conflictproces met originele payload, gebruiker, batch, registratie- en ontvangsttijd en reden; geen dubbele verwerking; niets stil verwijderen; expliciete omzeilingstests.
- C5: plannerbatches uit de dagplanning tijdelijk startbaar (overgang, geen architectuurbesluit); zoveel mogelijk dezelfde centrale controles; geen tweede permanent startmechanisme; D120 pas opgelost als geen nieuwe batch zonder werkvrijgave kan starten; #147 verplicht vóór de pilot; gedragswijziging dagplanning alleen met afzonderlijke toestemming.
- C6: blokkeren zonder geldige, niet verlopen, niet ingetrokken kwalificatie; afwijking van de geplande persoon alleen waarschuwen en in de audit; controle bij persoonswisseling en per stap als het recept dat vraagt; geen generieke override; geen terugwerkende ongeldigheid; geen HR- of LMS-functionaliteit.
- C7: vijf wijzigingsklassen (uitvoeringskeuze binnen recept; niet-kritische instructie; procesparameter of materiaalhoeveelheid; kwaliteitsimpact of materiaalvervanging; niet wijzigbaar/veiligheidsgrens) met autorisatiematrix binnen bestaande rollen, functiescheiding, geen zelfgoedkeuring, exacte goedkeuring, nieuwe versie of onveranderlijk event, geen retrospectieve wijziging; afwijking registreren is geen receptwijziging; nooit de Master Recipe wijzigen; EBR-gegevens borgen zonder EBR naar voren te halen.
- ISA-documentatie onderscheidt normmodellen, eigen besluiten, interne beheersmaatregelen, tijdelijke beperkingen en geplande functionaliteit; geen volledige conformiteitsclaim.

Uitwerking per werkpakket #120.2 e.v.; tijdelijke uitzondering C5 geregistreerd bij D120 en #147.

## D125 – Klasse 1 en 2 van C7 (#149) verplicht vóór de pilot (29 november 2026)

Opdrachtgever akkoord (29 november 2026): #149 wordt vóór de productiepilot gebouwd. Tot dan blijven klasse 1 (uitvoeringskeuze binnen vooraf goedgekeurde receptmogelijkheden) en klasse 2 (niet-kritische instructie, alleen als het recept dat toestaat) gesloten, zoals in de uitwerking van #120.6 ([CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §15, 0179).

- Het masterrecept legt per revisie onder MOC vast welke uitvoeringskeuzes vooraf zijn goedgekeurd en welke instructies na start door de Shift Supervisor mogen worden aangepast; meegenomen in vergelijking, beoordeling, vrijgave en de Control Recipe.
- Pas daarna openen klasse 1 en 2 in de matrix van §15, met dezelfde eisen als C7: reden, wachtwoord waar aangewezen, nieuwe revisie of onveranderlijk event, geen retrospectieve wijziging.
- Onderdeel van fase 6; geen pilot zonder #149.

## D126 – Uitwerking klasse 1 en 2 (#149) (29 november 2026)

Uitwerking van D125 binnen het mandaat; volledige regels in [docs/mes/CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §17. Geen nieuwe rollen of permissions.

- Klasse 1 = vooraf goedgekeurde keuze per numerieke parameter met volledige waarden voor doelwaarde, bedieningstolerantie en procesgrens, in dezelfde vorm als het recept; specificatie- en regelgrenzen horen er niet bij. Alternatieve materialen en procedurepaden niet in deze stap (vervanging blijft klasse 4).
- Klasse 1 kiest de uitvoerder met `execution.start` en de kwalificaties die de Control Recipe voor die receptfase eist; persoonlijk ingelogd, geen wachtwoord, geen goedkeuring. Al vanaf de werkvrijgave tot de start van de stap (anders kan de eerste stap nooit een keuze hebben); de startbaseline neemt de laatste revisie sinds de actieve vrijgave over. Een nieuwe werkvrijgave begint weer bij het recept.
- Klasse 2 = aanpasbare instructie bij een receptfase, gemarkeerd in het masterrecept; alleen de tekst, door de Shift Supervisor met reden en wachtwoord, alleen bij een gestarte batch en zolang de stap niet gestart is; geen goedkeuring.
- Beide direct actief als revisie `change` in dezelfde aanvraagtabel als klasse 3/4; niet zolang een aanvraag van klasse 3/4 openstaat.
- Herzien als de pilot andere soorten keuzes nodig blijkt te hebben.

## D127 – Receptberekeningen #142: besluitpunten R1–R7 (29 november 2026)

Opdrachtgever (29 november 2026) op het ontwerpcontract [CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §18:

- R1: alle vier invoersoorten in de pilot (batchhoeveelheid, constante, doelwaarde van een andere parameter, eigenschap van het ene toegewezen middel van de vereiste klasse met een geldige waarde bij vrijgave).
- R2: afwijkend van het voorstel **wel** omzetting massa ↔ volume en massa ↔ stofhoeveelheid, uitsluitend met een versiegebonden dichtheid of molmassa van de materiaalversie (met eenheid en condities); ontbrekende of ongeldige eigenschap blokkeert. Overige conversies alleen via de vastgelegde conversieversie (factor en verschuiving; verschuiving alleen bij absolute waarden).
- R3: exacte decimalen; eindresultaat half weg van nul op 6 decimalen; daarna toetsen tegen de overige grenzen.
- R5: alleen rekenen bij de werkvrijgave, volledig herleidbaar vastgelegd; nooit herberekenen (ook niet bij batchstart of na C7-wijzigingen).
- R4, R6 en R7 volgens voorstel (doelwaarden van andere parameters zonder kring; vrijgaveblokkade alleen bij onvolledige of ongeldige regel; geen scripts of procesbesturing).

## D128 – Procedure-uitvoering #121: besluitpunten U1–U4 (29 november 2026)

Opdrachtgever (29 november 2026) op het ontwerpcontract [CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §19:

- U1: afronden van een stap blokkeren zolang een bevestigingsplichtige instructie niet bevestigd is. Uitwerking: instructies van de receptfase én de hogere niveaus (operatie, unit procedure, procedure) gelden per stap en worden per stapregistratie bevestigd met de getoonde tekst; nagelevering van papier is uitgezonderd (het papier is het bewijs).
- U2: middelenblokkade bij iedere stap, niet alleen bij de batchstart (middel toegewezen aan de receptfase of een hoger niveau).
- U3: aparte operationele blokkade (vasthouden) naast de kwaliteitsbeoordeling. Uitwerking binnen het mandaat: hergebruik van de bestaande permission `execution.hold` (Shift Supervisor, Manufacturing Manager), geen nieuwe rol of permission; reden en wachtwoord bij vasthouden en vrijgeven.
- U4: job order `completed` na de laatste verplichte gekoppelde receptfase (of bij lotvorming); afkeur van de batch = `cancelled` met reden (vervangend werk is een nieuwe job order). Een gestarte job order eindigt alleen via de uitvoering. Zonder persoonlijk bewijs blijft de job order staan; de afgeleide status toont wel voltooid.

## D129 – Offline geldigheid en Production Execution #122: besluitpunten V1–V5 (29 november 2026)

Opdrachtgever (29 november 2026) op het ontwerpcontract [CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §20, alle punten volgens voorstel:

- V1: offline werkpakket per vrijgegeven of gestarte batch binnen de scope van de ingelogde persoon (Control Recipe-revisie, receptwaarden, instructies, middelen, offline-geldig-tot), bewaard op de pc gekoppeld aan persoon en pc, gewist bij afmelden.
- V2: offline-geldig maximaal 12 uur (het vroegste van einde vrijgave, 12 uur na ophalen en einde persoonlijke sessie).
- V3: offline alleen starten binnen het werkpakket, meten, grondstoffen, instructies bevestigen, afronden, stilstand en overdracht; uitvoeringskeuze, vasthouden, wijzigingen, besluiten en correcties alleen online.
- V4: bij synchronisatie beslist het tijdstip: een actie van vóór het centrale besluit (intrekking, vasthouden, middelblokkade, receptintrekking) wordt verwerkt; een actie daarna wordt een zaak ter beoordeling met behoud van de feiten.
- V5: geen apart portaal; het invoerscherm wordt het Production Execution-portaal (status, offline-geldigheid, instructies en middelen, eigen wachtrij en zaken).
- Aanvulling V4 (opdrachtgever, 29 november 2026): bij intrekking van de vrijgave, annulering en receptintrekking wordt een offline start nooit automatisch verwerkt (dat zou het centrale besluit terugdraaien); die start wordt altijd een zaak ter beoordeling. De tijdstipregel geldt voor vasthouden, middelblokkade en het verlopen van de werkvrijgave.

## D130 – Route, lotvorming en dagplanning #104/#105/#147: besluitpunten L1–L4 (29 november 2026)

Opdrachtgever (29 november 2026) op het ontwerpcontract [CONTROL-RECIPE-EXECUTION.md](docs/mes/CONTROL-RECIPE-EXECUTION.md) §21, alle punten volgens voorstel:

- L1: een batch met Control Recipe volgt de stappen van zijn eigen Control Recipe (vast bij de vrijgave); batches zonder Control Recipe volgen de productroute.
- L2: lot = work request; de operator vormt het lot in de lotstap uit alle voltooide batches van het work request; open job orders eerst voltooien of annuleren; afwijking van de norm met reden en, als het recept dat eist, goedkeuring van de ploegleider met wachtwoord; eigen onveranderlijke lot-Control Recipe.
- L3: lotstappen volgen de productroute; de lot-Control Recipe legt vast welke golden; een lotprocedure in het MBR volgt later.
- L4 (functie-uitfasering, toestemming gegeven): nieuwe batches alleen via werkvrijgave; Batches plannen en lotvoorstellen maken geen nieuw werk meer, bestaande blijven zichtbaar en afrondbaar; Stappen plannen en capaciteit per stap blijven; "precies 4 batches" alleen nog voor bestaande plannerbatches.


## D131 – Uitwerking #147, #148 en DOC6 (29 november 2026)

Binnen het mandaat van D130/L4 en de opdracht voor #148 en DOC6; geen nieuw besluit van de opdrachtgever nodig, wel vastgelegd voor volgende sessies.

- **#147 plaats van de regel:** `plan_batches` en `bewaar_lot_voorstel` weigeren (55000) iedere sessie die niet de eigenaar van het schema `fabriek` is of die een andere rol heeft aangenomen (`SET ROLE`). Getoetst: de API draait nooit als eigenaar (D24-startcontrole) en `mes_app` heeft geen directe schrijfrechten op batch en lotvoorstel. Fixtures, `tools/genereer_testdata.py` en `db/seed_demo.sql` maken als eigenaar nog bestaande dagplanning.
- **#147 omvang:** ook de samenstelling van een open lotvoorstel wijzigen is dicht (geen nieuw werk, geen andere batches); gebruiken, in Stappen plannen zetten en laten vervallen blijven. De API-routes blijven bestaan en geven 409 met uitleg (D18). De menunaam "Batches plannen" blijft (D68); hernoemen is een open voorstel (#154).
- **#148 vorm:** één API-ketenregressie via de beperkte verbinding en persoonlijke sessies, met eigenaarfixture alleen voor stamgegevens, plus twee Chrome-scenario's in `planning.mjs`. Andere regressies blijven fixtures gebruiken (A02).
- **DOC6:** de handleidingen staan als concept in `docs/manuals/` (D116). Afsluiting van DOC6 vraagt praktijkvalidatie per rol (Windows-praktijkacceptatie fasen 4–6, D119), de gevalideerde versie, screenshots, PDF en geïntegreerde hulp uit dezelfde bron.

## D132 – Na fase 6: Weekplanning en representatieve testdata (30 november 2026)

- **#154 (besluit Geert):** het scherm "Batches plannen" heet **Weekplanning**. Dit vervangt alleen de naam uit D68; de inhoud blijft zoals D130/L4 die heeft gemaakt (bestaande batches per dag, starts tegen de capaciteit, verschuiven of laten vervallen). De databasemelding uit 0186 noemt nog "Batches plannen" voor oudere schermen; migraties worden niet achteraf aangepast.
- **#151 (besluit Geert):** representatieve MES-testdata in de hele applicatie, ook in het laptoppakket voor de Windows-praktijktest. Geert maakt in die test ook zelf gegevens aan om ze met de bedoeling te vergelijken. Keuzes van Geert (30 november): (1) tijd nabootsen door live maken via de echte API-routes en daarna terugzetten; (2) schermtests en laptoppakket laden één vaste dataset (`tools/pakket/testdata.sql`); (3) alleen MES-gegevens, geen ongeplande batches, nieuwe lotvoorstellen of PoC-lots meer in de testdata; (4) een herkenbare referentieset REF- met vergelijkingslijst voor de Windows-praktijktest. Uitwerking in [docs/mes/TESTDATA.md](docs/mes/TESTDATA.md).

## D133 – Uitwerking #151 testdatagenerator (30 november 2026)

- **Wie de gegevens maakt (D103):** de testdata wordt gemaakt door de actuele MES-demo-identiteiten, zodat de gegevens in het laptoppakket op naam staan van mensen die kunnen inloggen. Voor representatieve patronen per persoon zijn fictieve collega's toegevoegd: `mes.operator.b` t/m `g` en `mes.supervisor.b` (MES-rol operator, resp. shift_supervisor plus operator). Het demo-identiteitenblok in `db/seed_accounts_demo.sql` is opnieuw uitvoerbaar: het laptoppakket zet na het laden alle accounts uit en activeert met dat blok alleen de MES-demo-identiteiten. De historische PoC-accounts blijven als inactieve referentie (in de schermtests blijven ze actief).
- **Opgegeven tijdstippen in een aparte reeks:** waarden die de generator zelf opgeeft (gepland begin en eind, gereed op, ingangsmoment van een receptvrijgave) liggen tijdens het maken ruim na het echte moment (nagebootste tijd + vast verschil) en gaan bij het terugzetten met dat verschil terug. Zo gelden de regels die zulke waarden met het echte "nu" vergelijken. Wat al in de database stond vóór de eerste handeling (configuratie, accounts) gaat naar één dag vóór de eerste handeling. Sessies worden niet meegenomen.
- **Keuring en herbewerking volgens de huidige regels:** een keuring kent via de API alleen vrijgeven of afkeuren; herbewerken is een afzonderlijke opdracht van Kwaliteit. De natte week levert daarom te hoge vochtgehaltes op die Kwaliteit meestal na overleg vrijgeeft en soms afkeurt (lot geblokkeerd); herbewerkingen ontstaan als Kwaliteit een batchstap met temperatuur buiten de receptgrens opnieuw laat doen.
- **Stamgegevens als eigenaarfixture:** eenheden, gebied, middelen, capaciteit, kwalificaties en het referentieproduct REF-PRD (route PS1, PS3, PS9, PS16, PS18) worden als eigenaar vastgelegd, zoals in #148: de beheerroutes daarvoor vragen rollen die geen demo-identiteit heeft.
- **Nog niet in de dataset (bewust uitgesteld, zie TESTDATA.md §8):** ingetrokken en opnieuw vrijgegeven batch, geannuleerde job order, spoedvrijgave, vastgehouden batch, wijzigingen na de start, offline invoer met zaken ter beoordeling, pilotoverzicht (geweigerde invoer), een kwalificatie die verloopt.

**Uitvoeringsstand D133 (30 november):** de oorspronkelijk uitgestelde scenario's zijn inmiddels opgenomen: hervrijgave, annulering, intrekking, spoedvrijgave, hold, geactiveerde receptwijziging, twee offline zaken, technische pilotweigeringen en eindige demonstratiekwalificatie. Pilotrapportage blijft geblokkeerd (D99/D101). Zie TESTDATA §8 voor bewijs en beperkingen; dit is geen nieuw besluit of formele acceptatie.

## D134 – Fase 6.1: integrale stabilisatie en praktijkoptimalisatie (1 december 2026)

Opdrachtgever akkoord met onderbreken van Windows-praktijkacceptatie ronde 1 bij W46-03 en gebundelde afhandeling van alle 14 bevindingen, inclusief integrale demoautorisatieaudit. Zie ROADMAP fase 6.1 en PRAKTIJKTESTS. Fase 7 blijft buiten scope. Nieuwe Windows-kandidaat moet bestaande fictieve database vanaf schema 0186 behouden; geen reset, geen productiegrants, geen verzwakking van functiescheiding. Gerichte fysieke hertest vóór hervatting bij W46-03; uitgestelde controles blijven open. Geen formele acceptatie, merge of publicatie zonder expliciete toestemming. Gebruiker bevestigt veiligstelchecklist voor data en instellingen; feitelijke back-upintegriteit nog niet technisch gecontroleerd.

## D135 – WP5.0: migraties als enige SQL-bron (1 december 2026)

Opdrachtgever akkoord met structurele preventie van beschadigde SQL-dollarquoting. Migraties zijn leidend; schema.sql wordt deterministisch uit de genummerde bestanden gegenereerd, met één installatie-transactie en automatisch versieregister. Letterlijke byteconcatenatie, uitsluitend expliciete behandeling van de basis-transactie. Generator en exacte vergelijking in lichte documentatie-CI, ook op concept-PRs; PostgreSQL-equivalentie, upgrade, security en integrale regressie blijven verplicht. Geen wijziging van historische migraties of gegevens. Invoering pas technisch gevalideerd na geslaagde PostgreSQL-tests. Geen release.

**D135-aanvulling:** vergelijking van alleen databaseobjecten bleek onvoldoende: migratie 0033 bevat upgradegebonden roosterinserts die niet in het historische installatieschema staan. Bevroren installatiebaseline 0186 (broncommit `1594e4a7df73f0e2fd3b0353dee710d09f2ba217`, blob `d9640abf2e3d69cdaf8fee01d9123b94d2d35338`) blijft onveranderd; generator voegt uitsluitend latere migraties toe en actualiseert het versieregister. Herimport van vaste dataset en gegevensvergelijking blijven verplicht. Geen historische migratie herschreven.

## D136 – WP5.0: snelle voorcontrole vóór zware schematests (1 december 2026)

Opdrachtgever akkoord met structurele preventie van verouderde testdata en afgeleide bestanden. **Schemavoorcontrole:** voer vóór een database-baseline, integrale acceptatie of laptoppakketbeveiliging `python3 tools/schema_preflight.py` uit. Bij een achterlopende fictieve dataset eerst echt regenereren met `tools/testdata/maak.sh` (geen handmatige versieheader). Tijdens conceptontwikkeling mogen migraties worden gebundeld; de zware CI-tests blijven geblokkeerd totdat de voorcontrole slaagt. Classificeer nieuwe tabellen in `tools/schema_plaatje.py`, controleer rechten en regressies en genereer afgeleide documentatie vóór acceptatie. De voorcontrole vervangt geen PostgreSQL-installatie-, upgrade-, ACL-, API- of hersteltests. De bestaande D135-generator blijft leidend. De snelle CI-poort controleert bronintegriteit en de versieheader van de vaste dataset; de werkelijke inhoud, ERD-classificatie en databasecompatibiliteit worden aanvullend in de bestaande tests bewezen. Geen release of acceptatie op basis van alleen deze poort.

## D137 – Engelstalige technische naamgevingsharmonisatie (2 december 2026)

Opdrachtgever akkoord met [6.1-WP7 / #28](https://github.com/Gertjun/Manufacturing-Execution-System/issues/28): nieuwe technische identifiers Engels, ISA-88/95-terminologie waar toepasselijk; SQL snake_case. Nederlandse UI en gebruikershandleidingen behouden. Bestaande identifiers pas gecontroleerd harmoniseren na WP5/WP6 en vóór integrale technische faseacceptatie. Inventarisatie en semantische mapping vooraf; migratie- en compatibiliteitsontwerp afzonderlijk beoordelen. Geen wijziging van historische migraties, gegevens, auditbewijs, procescodes of bedrijfssemantiek; bestaande autorisaties, offline replay, herstel en upgrades vanaf 0186 behouden. D135/D136 en integrale regressie verplicht. Geen nieuwe functionele scope of vervroegde W46. Akkoord op standaard en planning, niet op concrete brede hernoeming.

## D138 – Centrale teststrategie en documentatieharmonisatie (concept, #29)

Opdrachtgever heeft uitvoering van #29 goedgekeurd, inclusief verwijdering van achterhaalde documentatie en aantoonbaar redundante tests. [TEST-STRATEGY.md](docs/project/TEST-STRATEGY.md) centraliseert de geldende uitvoeringsregels. D87/D90/D115 blijven tijdens de transitie van toepassing; D135/D136, veiligheids-, ISA-88/95- en fase-/releasepoorten blijven behouden. Historische besluiten en bewijs blijven herkenbaar als historie; geen automatische testvrijstelling of gewijzigde acceptatie vóór expliciete acceptatie van #29.

## D139 – Gecontroleerde overgang naar de vrijgegeven lotprocedure (3 december 2026, #32)

De opdrachtgever kiest voor overgang per open work request dat al vrijgegeven of gestart werk heeft en waarvan de oorspronkelijke vrijgave geen expliciete lotprocedure bevat. Een bevoegde persoon legt de procedure expliciet vast, met herkomst en auditbewijs. Tot die vastlegging blijft lotvorming geblokkeerd bij toepassing van het nieuwe contract. De oorspronkelijke vrijgave, batchrevisies en gevormde lots blijven historisch bewijs. Nieuwe work requests gebruiken de vrijgegeven lotprocedure volgens [WP5.3](docs/mes/WP5-ROUTE-LOT-MATERIAL.md#wp53--procedurebron-en-overgang-voor-open-werk). Dit besluit legt de overgang vast. De technische uitvoering en haar regressiebewijs volgen in #32.

## D140 – Lotgebonden schaalgrondslag (3 december 2026, #32)

De opdrachtgever keurt per Master Recipe en schaalregel drie expliciete grondslagen goed: vast, lineair op het werkelijke aantal deelnemende batches ten opzichte van het nominale aantal, of lineair op werkelijk gemeten massa ten opzichte van een vastgelegde referentiemassa. De receptbeheerder wijst de gezaghebbende meting aan via een versiegebonden toepassing en parameter- of veldidentiteit. Leg exacte eenheid, beschikbaarheid vóór start, aggregatie over unieke geldige pogingen en herkomst vast. Een tijdens lotvorming gemeten massa kan pas voor volgende toepassingen gelden. Massaschaling tijdens vorming vereist eerder meetbewijs. De bestaande grenswaarden en PS16/S16.2 leveren geen aanwijzing of impliciete conversie. Voor regressies worden expliciete fictieve bronnen gebruikt zolang geen productieveld is aangewezen. [Opdrachtgeverakkoord](https://github.com/Gertjun/Manufacturing-Execution-System/pull/33#issuecomment-7393715370).

## D141 – Inhoudelijke begrenzing van de D139-overgang (3 december 2026, #32)

Een nieuwe persoonlijk vrijgegeven MBR-revisie mag alleen de ontbrekende lotprocedure aanvullen voor een open work request waarvoor een bevoegde persoon de specifieke kandidaat persoonlijk bevestigt. De oorspronkelijke release, uitgevoerde en vrijgegeven batchprocedures en hun Control Recipes blijven het gezaghebbende batchbewijs. Aantoonbare verenigbaarheid van batchinhoud en relevante afhankelijkheden is vereist. Ontbrekend bewijs, inhoudelijke afwijking, een verouderde kandidaat of expliciete incompatibiliteit blokkeert. Er is geen impliciete vervanging, selectie op nieuwste revisie of historische aanvulling. De grens tussen aanvullende lotinhoud en bestaande batchsemantiek is onderdeel van het ontwerp en de regressies. [Opdrachtgeverakkoord](https://github.com/Gertjun/Manufacturing-Execution-System/pull/33#issuecomment-7393715370).

D140 en D141 zijn ontwerpbesluiten. Technische validatie, faseacceptatie en bestaande vrijgavepoorten behouden hun afzonderlijke voorwaarden.

## D142 – Beveiligde lotvormingsinterface en duurzame activering (4 december 2026, #32)

De opdrachtgever kiest optie B. Lotvorming volgens het bevroren lotcontract krijgt een afzonderlijke, smalle, beveiligde database-interface. Per work request legt de server duurzaam vast welk contractpad geldt. De server bepaalt de route aan de hand van dat kenmerk en het vastgelegde contract. Bestaande UI- en API-aanvragen blijven waar mogelijk compatibel. Uitsluitend het noodzakelijke EXECUTE-recht op de nieuwe interface komt na expliciete beveiligingstoets in aanmerking. Directe tabelmutaties en bredere eigenaarhelpers blijven afgeschermd.

Persoonlijke autorisatie en bevestiging, de exacte D139-overgang, D140-bronmetingen en het meetvenster, D141-semantiek, locks, atomariteit, exacte replay en rollback blijven voorwaarden voor uitvoering. Een geblokkeerde, ontbrekende of onzekere nieuwe contractidentiteit blokkeert lotvorming. Nieuwe work requests gebruiken de vastgelegde vrijgegeven procedure. Bestaand open werk volgt de gecontroleerde D139-overgang. Legacycompatibiliteit geldt binnen de bewezen historische scope. Historische feiten blijven behouden en activering gebeurt zonder impliciete backfill. D137, ISA-88/95 en vrijgavepoorten 0188 en 0201 blijven gelden.

Dit is ontwerpgoedkeuring. Technische acceptatie, integratie, publicatie en W46 behouden hun eigen poorten. [Formeel opdrachtgeverakkoord](https://github.com/Gertjun/Manufacturing-Execution-System/pull/33#issuecomment-7411743465)

## D143 – Productkeuze in structuurblauw en orders per product (5 december 2026, W46-01-A, W46-02-E)

Besluit opdrachtgever: de productkeuze in de filterbalk is niet meer geel maar structuurblauw (`--mes-structuur-vlak` met blauwe rand, voller `--mes-structuur` met witte tekst als er een product gekozen is). In de B+-huisstijl betekent geel "wacht of knelpunt" (docs/mes/VISUAL-STYLE.md); een filter is geen status. De rest van D82 blijft: één bouwsteen `productKeuze()`, in de filterbalk, onthouden op deze computer. Productieorders en werkvrijgave gebruikt dezelfde bouwsteen, met status en zoeken (W46-01-A); filteren verbergt alleen kaarten, gekozen batches blijven gekozen.

## D144 – MES-route blijft; pilot later per portaal in een aparte pilotapplicatie (5 december 2026)

Besluit opdrachtgever na een kritische terugblik van Claude (advies: eerder een kleinere pilot). De opdrachtgever houdt de huidige route aan: het volledige MES volgens ISA-88/95 en de bestaande fasering. Later wordt afgesproken om per pilot één portaal te testen in een aparte pilotapplicatie, waarin de andere portalen zijn afgebakend of afgeschermd. Uitwerking als ROADMAP #156; nog geen bouw.

## D145 – Eén leesbare bron per databasefunctie (5 december 2026)

Besluit opdrachtgever: een migratie wijzigt een databasefunctie alleen nog door de hele functie opnieuw uit te schrijven (`CREATE OR REPLACE FUNCTION`), nooit meer door tekst in de bestaande functie te vervangen (`pg_get_functiondef` + `replace`). Migratie 0241 schrijft de 29 functies die eerder zo zijn aangepast volledig uit, letterlijk zoals ze na 0240 werkten: geen gedragswijziging, aangetoond doordat definities, rechten, eigenaren en commentaar van alle functies vóór en na 0241 identiek zijn, en een schone installatie dezelfde vingerafdruk geeft. `tools/function_sources.py` leidt uit `db/schema.sql` per functie een leesbaar bestand af in `db/functions/` (niet met de hand bewerken). De documentatiecontrole toetst dat de map actueel is en dat nieuwe migraties geen functietekst vervangen; de database-baseline toetst dat elke functie in de database gelijk is aan haar bestand. Dit gaat vóór de Engelse hernoeming (WP7), zodat die op leesbare bronnen werkt. Migraties blijven de enige SQL-bron (D135).

## D146 – Startblokkade melden en doorgaan op papier (5 december 2026, #157)

Besluit opdrachtgever: blokkades over wie en welke gegevens (bevoegdheid, juiste batch, dubbele invoer) blijven hard en hebben nooit een uitweg. Voor een blokkade door de receptinstellingen geldt: (1) wat een start kan blokkeren, blokkeert al bij de receptvrijgave (0242: `no_batch_phase`, `binding_level_unknown`); (2) iedereen met uitvoeringsrecht kan op het invoerscherm een blokkade melden (`start_block_report`, alleen aanvullen); (3) alleen de ploegleider (`execution.correct`) kan bij een blokkade door instellingen "Doorgaan op papier" vastleggen, met reden en persoonlijk bewijs (`paper_fallback`, één per melding); de database beslist of het een blokkade door instellingen is en of die nog bestaat; (4) nainvoeren van het papier doorloopt dezelfde receptcontrole en kan dus pas als Process Engineering het recept van de batch heeft hersteld: de uitwijk opent geen achterdeur; (5) Beheer → Startblokkades telt meldingen en uitwijken per reden, product en stap.

## D147 – Regelkaarten per doel van de meting (5 december 2026, W46-12-A)

Besluit opdrachtgever na de Windows-test (W46-12-A): regelkaarten worden ingedeeld naar het **doel van de meting**, niet naar wie meet. Een procesmeting stuurt het proces en staat als **Procesregelkaart** in Process Engineering; een productmeting beoordeelt het product en staat als **Productregelkaart** in Kwaliteit. (1) Het doel staat per veld (`veld.measurement_purpose`, `process` of `product`) en stel je in bij Beheer → Stappen en velden en in het Excel-sjabloon (kolom Doel). Een nieuw veld zonder keuze krijgt in de database het voor de hand liggende doel: een keuringsstap of meting door Kwaliteit is product, de rest proces; 0245 deelt de bestaande velden één keer zo in. (2) Leesrecht per doel en per domein (`spc.<doel>.read.<domein>`), gecontroleerd met `spc_read_allowed`: Process Engineering, Kwaliteit, Manufacturing Manager, ploegleider en analist lezen beide soorten; Maintenance Technician alleen procesregelkaarten, voor nu zonder beperking per middel omdat metingen nog niet aan een middel gekoppeld zijn; operator, planner, systeem- en securitybeheer en wandscherm lezen geen regelkaarten (gedragswijziging: operator en planner zagen ze eerder wel). (3) Een productgebonden recht geeft alleen regelkaarten met dat gekozen product. (4) Wie beide mag lezen, kiest in beide portalen met **Soort** de andere soort; links blijven in het eigen portaal. (5) Regelgrenzen (statistiek), receptgrenzen en productspecificaties blijven gescheiden; de berekening en signalering veranderen niet. Filters per middel of receptrevisie volgen pas als die context in de metingen betrouwbaar vastligt (#158).

## D148 – Eén werkende lotketen volgens het vrijgegeven recept (6 december 2026, WP5)

Besluit opdrachtgever: lotvorming wordt als één werkende keten gebouwd in plaats van verder met afgeschermde bouwstenen. Omdat alle gegevens fictief zijn (D97), is er geen overgangsregeling voor bestaand open werk uit oude testgegevens nodig: de testgegevens worden opnieuw gemaakt. De D139/D141-overgang blijft technisch aanwezig maar wordt niet gebruikt; een voorstel om ongebruikte delen te verwijderen volgt na deze keten en vraagt eerst akkoord. (1) Een recept met lotfasen legt de vormingsfase (de eerste verplichte lotfase) en per lotgrens de grondslag vast: vast, per aantal batches of per gemeten batchmassa (D140). Zonder die keuzes kan het recept niet worden vrijgegeven. Process Engineering doet dit in onderdeel 7 van de receptinhoud. (2) Een work request met zo'n recept vormt het lot via het bevroren lotcontract, met dezelfde aanvraag als voorheen (D18). (3) Lotstappen lopen via de bestaande schermen en API. De server koppelt iedere registratie van zo'n lot aan haar exacte lottoepassing en poging; een stap buiten het lotcontract wordt geweigerd. (4) Toegepaste lotgrenzen: in de vormingsfase de bij vorming berekende grenzen (aantal of gemeten batchmassa), in latere lotfasen vast of per aantal batches. De meting bewaart de toegepaste grenzen. (5) Een veld zonder receptparameter volgt dezelfde regel als bij batches: de huidige veldgrenzen. Dit is minder streng dan het eerdere WP5-voorstel (geen enkele terugval) en houdt batch en lot gelijk. (6) Nog geblokkeerd bij vorming: instructies, middelen, personeel, afhankelijkheden en materialen in lotfasen, en massaschaling na de vormingsfase; die volgen in de keten. (7) Een recept zonder lotfasen vormt het lot nog op de oude manier tot het opruimvoorstel is beoordeeld. (8) Een batch is klaar met haar Control Recipe zonder de lotfasen; die voert het lot uit. Migratie 0246. Aanvulling 6 december (0247–0248): (9) massaschaling op de som van de deelnemende batches geldt in alle lotfasen, omdat die massa vóór de vorming vaststaat; massa op een meting tijdens het lot blokkeert de vrijgave. (10) Instructies en kwalificaties in lotfasen zijn uitvoerbaar zoals bij batches; middelen in lotfasen blokkeren de vorming nog. (11) Vereisten die alleen lotfasen raken, worden niet per job order gepland.

## D149 – Materialen: het recept bepaalt, de operator registreert (6 december 2026, WP5.4)

Besluit opdrachtgever: het recept zegt per receptfase welk materiaal en hoeveel; de operator legt per materiaal de partij en de werkelijk gebruikte hoeveelheid vast. (1) Bron: een materiaal is via `material_definition.raw_material_id` aan één grondstof gekoppeld. Die koppeling wordt bij het aanmaken van het materiaal expliciet vastgelegd, nooit automatisch op naam of code. (2) Bevat een Control Recipe-revisie of een lotcontract materialen, dan is het recept de enige bron voor die registratie. Het invoerscherm toont dan de ingaande materialen van precies deze receptfase met de receptmaat: geschaald in de Control Recipe, of vast in het lotcontract. Een andere grondstof wordt geweigerd, de hoeveelheid is verplicht en afronden kan pas als elk ingaand materiaal is vastgelegd. Zonder materialen in het recept blijft de stapkoppeling van Beheer gelden; dat geldt voor oudere recepten en voor batches zonder Control Recipe. (3) Een materiaal telt mee in de fase waaraan het hangt; materialen op een hoger niveau of zonder fase horen bij de formule (bijvoorbeeld voor schaalregels) en worden niet per stap geregistreerd. (4) De vrijgave blokkeert een ingaand materiaal in een uitvoerbare fase zonder gekoppelde grondstof, en een niet-vaste hoeveelheid in een lotfase. (5) Er is geen tolerantie op de hoeveelheid: de werkelijke hoeveelheid wordt vastgelegd naast de receptmaat. Voorraad, verbruik per partij over lots heen, genealogie en massabalans blijven fase 9 (#143). (6) Uitgaande materialen worden getoond maar niet geregistreerd. Migratie 0249.

## D150 – Opruimen van de lotketen (6 december 2026, #159)

Besluit Geert: (A) de D139/D141-overgang voor open werk van vóór de nieuwe lotvorming wordt verwijderd: overgangsbewijs, activering via een overgang, de vergelijkingsfuncties en de kolommen die ernaar verwijzen. Er is geen echt open werk (D97); een migratie weigert te draaien als er toch overgangsbewijs in de database staat. De bestaande contracttests die op een overgang leunen, krijgen eerst een eigen fixture met lotfasen in het recept vanaf de vrijgave. (B) De oude lotvorming zonder recept (4 batches via de lotknop, voor recepten zonder lotfasen) blijft voorlopig; besluit na de Windows-hertest.

## D151 – Lotketen compleet: middelen, materialen, lotweging en herhaalde lotstappen (6 december 2026, #159)

Besluiten Geert, vóór de Windows-hertest: (1) Middelen in een lotstap kiest de operator bij de start. Het scherm toont alleen middelen van de juiste klasse, in het gebied van het work request, met voldoende capaciteit, niet geblokkeerd en niet bezet. De keuze wordt per poging bewaard en afronden kan pas met het gevraagde aantal. Afhankelijkheden in lotfasen moeten de receptvolgorde volgen; een tegengestelde afhankelijkheid blokkeert de vrijgave. (2) Een materiaal in een lotfase krijgt dezelfde grondslagen als een lotgrens: vast, per aantal batches of naar de gemeten massa. De receptschaling van zo'n materiaal is vast; de lotgrondslag bepaalt de hoeveelheid. (3) Een grens of hoeveelheid die meeschaalt met een weging tijdens het lot (een parameter van een eerdere lotfase) wordt bij de start van de latere stap vastgezet. De server gebruikt de actuele waarde uit de laatst afgeronde poging van de bronfase; een latere correctie verandert een gestarte stap niet en zonder weging start de stap niet. (4) Dezelfde lotstap mag meer dan eens in een recept staan. Het systeem neemt automatisch de eerstvolgende openstaande toepassing en het scherm toont "PS17 (2e)". Een herbewerking gaat naar de laatst doorlopen toepassing van die stap; daarna moeten de latere toepassingen opnieuw. Een registratie van een lot met contract draagt haar toepassing en haar poging telt per toepassing. Herhaalde batchstappen blijven geblokkeerd. Migraties 0251–0254.

## D152 – Recept kopiëren (6 december 2026, W46-02-I)

Keuze Geert: vóór de Windows-hertest recept kopiëren afmaken. De databasefunctie uit 0187 had nog geen scherm en nam de lotinstellingen van 0246/0247/0252 niet mee. Besluit: (1) Process Engineering kopieert een revisie, ongeacht haar status, als volgende conceptrevisie van hetzelfde recept of als nieuw recept met een eigen code binnen hetzelfde product. (2) Alle receptinhoud gaat mee met nieuwe interne verwijzingen, ook lotvorming, lotgrenzen en lotmaterialen per grondslag. Besluiten, vrijgave, MOC-dossier en geschiedenis gaan niet mee; de kopie is een concept dat opnieuw wordt gecontroleerd en beoordeeld. (3) De herkomst (bronrevisie, wijzigingsteller en wie kopieerde) wordt vastgelegd en staat bij de kopie. Een nieuwe inhoudstabel van een recept hoort voortaan ook in de lijst van `recipe_duplicate`. Migratie 0255.

## D153 – Leesbare dossiers, namen en meldingen (6 december 2026, W07-UX09/10/11, W12-UX01)

Keuze Geert: vóór de Windows-hertest. (1) Schermen tonen personen bij gebruikersnaam en receptrevisies als "CODE revisie N"; de server levert die namen mee (`labels` in beoordelingsdossier en MOC-dossier, via `recipe_display_labels` binnen de functies die de toegang al controleren). Interne ID's blijven beschikbaar, maar ingeklapt onder Technische gegevens. (2) Een vrijgaveblokkade krijgt een leesbaar onderdeel (`subject`, via `recipe_record_label`); de code en record-ID staan ingeklapt. (3) Het beoordelingsdossier begint met de actuele status, dan de beoordelingsmatrix en de besluitenhistorie; de vastgezette receptinhoud is per onderdeel uitklapbaar en toont alleen wat in de snapshot staat, niet de huidige stamgegevens. (4) Meldingen: sluitknop, pauze bij muis of focus, bevestiging 5 s, informatie 10 s, fout 15 s. Een aparte kritieke soort die blijft staan tot sluiten komt er pas als een scherm die nodig heeft. Correctieaanvragen in het dossier volgen met W07-UX08. Migratie 0256; de nieuwe velden komen erbij, oudere schermen merken er niets van.

## D154 – Regelkaarten: elke soort in zijn eigen portaal, geen Trend per veld meer (7 december 2026, W46-12, herziet D147 punt 4)

Besluit Geert na de Windows-hertest fase 6.1 (voorstel 8): (1) Kwaliteit toont alleen productregelkaarten, Process Engineering alleen procesregelkaarten. De keuze **Soort** vervalt; wie beide mag lezen, krijgt een link naar het andere portaal. De leesrechten per doel (D147) blijven ongewijzigd en worden door de server afgedwongen. (2) Een regelkaart die vanuit het verkeerde portaal wordt geopend (bijvoorbeeld vanuit Afwijkingen), gaat door naar het juiste portaal als de gebruiker die soort mag lezen; anders een duidelijke melding. (3) Bij een procesparameter is er één kaart met de keuze **Verschil met instelling** (de regelkaart, met regelgrenzen en signalen) of **Gemeten waarde** (de meting zelf met de grenzen van het veld, zonder regelgrenzen of signalen, omdat de instelling per batch kan verschillen). De API levert daarvoor per punt optioneel gemeten waarde, instelling en markering; oudere schermen negeren die velden (D18). (4) **Trend per veld** vervalt: Afwijkingen en het kwaliteitsoverzicht linken naar de regelkaart; oude links `#/kwaliteit/trend/<veld>` komen bij de regelkaart uit. Het API-eindpunt `/analyse/trend` blijft voorlopig bestaan voor oudere schermen. Gevolg: wie alleen kwaliteitsleesrecht heeft en geen regelkaartrecht, ziet bij Afwijkingen geen grafieklink meer.

Ook vastgelegd na dezelfde hertest: bevinding 30 (koppelingen van recepten van vóór migratie 0195) wordt niet in code opgelost; het betreft alleen oude fictieve gegevens (D97). De upgrade-instructie in het pakket noemt het.

## D155 – Planner en productieleiding controleren de werkvrijgave (7 december 2026, #160a)

Besluit Geert na de review van 7 december (bevinding 16, optie B). De planner en de productieleiding mogen "Gekozen batches controleren": ze zien per batch of hij vrijgegeven kan worden en waarom niet, zonder zelf vrij te geven. Nieuw leesrecht `dispatch.preview` voor `production_planner` en `manufacturing_manager`, met dezelfde scope (gebied en product) als de werkvrijgave. De blokkadelijst blijft één bron (`work_release_findings`); `work_release_blockers` en dus de vrijgave zelf zijn ongewijzigd. Per batch zegt `may_release` of deze persoon hem ook zelf kan vrijgeven; het scherm toont dan "Klaar voor vrijgave door de ploegleider". Vrijgeven blijft bij de ploegleider of iemand met `work_release_delegate` (D121/B2 ongewijzigd). Test F5-119-N07 "planner zonder delegatie: geen controle" vervalt; "geen vrijgave" blijft. De vraag naar de hiërarchie en de naam "vrijgeven" (voorstel 1) volgt na de hertest. Migratie 0259.

## D156 – Middelstilstand: het middel aan de pc bepaalt (7 december 2026, #160b)

Besluit Geert (bevinding 7, optie C). Middelstilstand melden kan op een pc met een actieve koppeling aan dat middel; de processtap is alleen de context van de melding en hoeft niet aan de pc gekoppeld te zijn. Een lege stapkoppeling geeft dus geen extra rechten: "leeg = alles" bestaat hier niet (anders dan het oude wandscherm in D30). Herziet de eis van een stapkoppeling uit 115.5 (0149, 0152); bevoegdheid, persoonlijk sessiebewijs en de koppeling pc ↔ middel blijven hard. Het scherm zegt waarom er niets te melden is. D118 (middelstilstand alleen online) en de vraag naar één stilstandmelding (voorstel 4) blijven tot na de hertest. Migratie 0259.

## D157 – Doorklik bij een vastgehouden batch (7 december 2026, #160)

Besluit Geert (voorstel 9, optie A). Op het invoerscherm staat bij een vastgehouden batch de knop "Naar Batchuitvoering", alleen voor wie die batch mag vasthouden en vrijgeven (`execution.hold`). Het portaal toont dan alleen die batch (`#/productie/uitvoering/<batchnummer>`). Opheffen gebeurt daar, met reden en wachtwoord (D128/U3); niet op het invoerscherm. Geen API-wijziging.

## D158 – Minder werk vóór de pilot (7 december 2026)

Besluiten Geert na de review van 7 december (punten 12–14):

1. **Herziet D125.** Uitvoeringskeuzes en aanpasbare instructies (klasse 1 en 2, #149) blijven gebouwd, maar zijn geen voorwaarde meer voor de pilot. De testdata krijgt wel een recept met een uitvoeringskeuze, zodat de functie getest kan worden (bevinding 34).
2. **Herziet de planning in D137.** Nieuwe technische namen blijven Engels (AGENTS.md, `check_new_identifiers.py`). De brede hernoeming van bestaande namen (6.1-WP7, #28) hoort niet meer bij de eindpoort van fase 6.1 en volgt na de pilot.
3. **Besluit D150 deel B en rondt D130/L4 af.** Na de Windows-hertest worden Weekplanning, Lotvoorstellen en de oude lotvorming zonder recept ingetrokken. Eerst volgt een verwijderingsvoorstel met de gevolgen voor gebruikers, gegevens en tests; historische gegevens blijven bewaard (D11). Stappen plannen en capaciteit per stap blijven tot het besluit over het capaciteitsmodel.

## D159 – Voortgang standaard op GitHub, zodat elke AI kan overnemen (7 december 2026)

Besluit Geert: op elk moment moet het werk kunnen overgaan tussen Claude en ChatGPT (bijvoorbeeld als het gebruikersbudget op is). Daarom legt de AI die schrijft de voortgang standaard vast als commentaar op GitHub, niet alleen in de chat of in een Claude- of ChatGPT-project:

1. **Windows-praktijktest:** na elk afgerond testblok, en zodra Geert uitkomsten of resultaten in de chat deelt, een tussenverslag op PR #18: stand per test, nieuwe bevindingen met hun nummer, testobjecten en de volgende stap. Uitkomsten van schermafbeeldingen in tekst; geen afbeeldingen.
2. **Bouwen:** na elke afgeronde stap een taakrapport op de taak-PR: head, wat gebouwd is, tests met uitkomst, wat open is en de volgende stap (zoals WORKFLOW.md al vraagt).
3. **Adviezen en besluitrondes:** de opties en het advies voor punten die nog open staan, als commentaar bij de taak-PR; genomen besluiten blijven in DECISIONS.md, taken in ROADMAP.md.
4. Elk commentaar eindigt met **"Volgende stap"**, zodat een nieuwe AI daar kan beginnen. Eerdere commentaren worden niet gewijzigd; een nieuw commentaar vervangt de stand.
5. Commentaren zijn verslag, geen besluit, acceptatie of registratie volgens het registratievoorschrift; de formele eindregistratie op PR #18 blijft na akkoord van Geert. Alleen fictieve gegevens, geen wachtwoorden.
6. Het commentaar op GitHub is leidend; een kopie in een Claude- of ChatGPT-project is alleen een gemak (D41).

## D160 – Integraal herstelprogramma: eigenaarbesluiten K1–K13 (11 december 2026)

Opdrachtgever heeft [expliciet gekozen](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7621044970) op basis van [ontwerpvoorstel](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7620931883). Uitvoering binnen fase 6.1 op bestaande herstel-PR #35; geen wijziging in acceptatie-, release- of mergeautorisatie. De ontwerpuitwerking in [herstelcontract](docs/project/RECOVERY-6.1.md) is technisch concept, geen afzonderlijk geaccepteerd detailontwerp. De volgende keuzes zijn bindend:

| Keuze | Besluit | Bestaande grenzen |
| --- | --- | --- |
| K1 | Werkuitgifte als gebruikerstaal; bestaande rechten | D121/D155, technische codes behouden; recept- en kwaliteitsvrijgave blijven onderscheiden |
| K2 | Ploegleider haalt werk binnen eigen dienst naar voren, reden én persoonlijk wachtwoord | Actuele hercontrole, geen stille wijziging van vrijgegeven plan of CR, D122; online |
| K3 | Configureerbare rollen nu implementeren, niet uitstellen | D89 P01–P05, D101, onafhankelijke goedkeuring, geen zelftoekenning, apart persoonlijk securitykanaal, functiescheiding en scope behouden; geen automatische grants |
| K4 | Eén ingang voor stap- en middelstilstand; middelstilstand uitsluitend online | D118/D156/D129; bestaande offline stapstilstand behouden |
| K5 | Eigen middelkaart | Bestaande geautoriseerde inzage, geen CMMS of onderhoudswerkorders |
| K6 | Taakgerichte meldingen op recht én scope | D99; geen broadcast of nieuwe leesrechten |
| K7 | Eerst nader bespreken | Geen aanvullende modelwijziging geautoriseerd; bestaande D148/D151-contracten herstellen |
| K8 | Lotnummer per product, doorlopende teller | D121/B1 één work request per toekomstig lot; centraal bij work request; uniek, geen hergebruik of hernummering, geen Exact nu |
| K9 | Middel en recept leidend voor capaciteit; stapcapaciteit indicatief | D158; stapplanning behouden, geen tweede harde capaciteitspoort |
| K10 | Onbekende middelstatus veilig blokkeren; gecontroleerd fictief herstel; alleen bekende geplande/werkelijke duur | Geen automatische productiegrants of verzonnen duur |
| K11 | Gecontroleerde offline lifecycle/persoonswissel volgens advies | D124/C4, D129, D151; originele actor/payload/idempotentie behouden; nooit replay door ander, geen nieuwe offline beslisrechten |
| K12 | Kwaliteitscorrectie en herbewerking volgens advies | Originele meting bewaren, persoonlijke geautoriseerde correctie, functiescheiding, opnieuw beoordelen waar vereist; geen fase 7/9 uitbreiden |
| K13 | Gecontroleerd uitfaseren conform D158 | Eerst concrete impact/verwijderingsvoorstel; historische gegevens behouden; geen ongecontroleerde verwijdering |

K3 wijzigt de eerder voorgestelde fasering: configureerbare rollen zijn onderdeel van de technische eindpoort van deze herstelronde. Het detailontwerp behoudt bestaande beveiligingsgrenzen; uitbreiding buiten die grenzen vereist afzonderlijk akkoord. De integrale UI/UX-eis blijft onverminderd gelden, inclusief de nieuwe securitybediening. Geen formele acceptatie van nog niet gebouwd of getest gedrag. Voorstellen 7–10: bestaande visuele norm, D154/D157 en Nederlands tot na pilot blijven gelden.

## D161 – Receptgebonden uitvoeringsniveau en rechtstreekse lotproductie (11 december 2026, #160/K7)

Opdrachtgever heeft bevestigd dat dezelfde fysieke processtap voor verschillende producten op batch- of lotniveau kan worden uitgevoerd, en dat er producten zijn waarvoor uitsluitend lotwerk bestaat, zonder batches. Opdrachtgever accepteert K7-A en K7-B in [het ontwerpvoorstel](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7621349216) en opname in fase 6.1 vóór de volgende Windows-kandidaat. Hiermee is K7 uit D160 besloten. De uitvoeringsrichting is bindend; de exacte schema-/API-contracten en overgang moeten eerst technisch worden uitgewerkt en beoordeeld.

- K7-A: de vrijgegeven recepttoepassing bepaalt het uitvoeringsniveau, niet een globale eigenschap van de fysieke processtap. Dezelfde werkplek kan geautoriseerd batch- en lotwerk tegelijk tonen; selectie op exacte toepassing/poging, productfilter is geen bevoegdheid, geen vrije niveaukeuze door operator. Bestaande batchuitvoering en batch→lotketen behouden. Geen afzonderlijke nieuwe orderafsluitingsvariant voor batch-only zonder toekomstige lotgroepering afleiden.
- K7-B: directe lotproductie zonder batches vanaf planning/werkuitgifte tot uitvoering, keuring, herwerk en traceerbaarheid. Eén work request per toekomstig lot blijft (D121/B1); de job order kan ook één direct lot vertegenwoordigen. Daarmee wordt de exclusief batchgebonden job-ordergranulariteit van D121/B1 herzien. Geen hulpbatch, geen batchnummer, geen fictieve batchnorm. K8/D160 reservering lotnummer per product bij work request; bij werkuitgifte lotidentiteit en bevroren uitvoeringscontract, geen start zonder geldige persoonlijke uitgifte. D121/B2–B3, D122, D124, D129, D155 en D160/K1–K2 gelden overeenkomstig; geen omzeiling van bestaande rechten, kwalificaties, holds, revisies, middelen, idempotentie of persoonlijke audit.
- D130/L2, D148–D151: verzamelen van voltooide batches en batchafhankelijke schaling gelden alleen voor recepten met echte batchleden. Direct lot heeft uitsluitend lottoepassingen; batchafhankelijke grondslagen blokkeren vrijgave. Vaste grondslag of expliciete lotgrondslag (bevroren geplande lothoeveelheid, respectievelijk eerdere gemeten lotweging volgens D151); ontbrekende bron blokkeert, geen 0/1-fallback. Historische batch-/lotgegevens en bevroren contracten blijven ongewijzigd.
- Product-/gebiedscontext bij directe lots uit gezaghebbende order en contract, ook vóór eerste registratie; lege historische lots zonder bewezen context niet als directe lots interpreteren. Geen verruiming van bestaande lees- of schrijfrechten. Directe lotuitvoering offline uitsluitend na bewezen equivalent pakket-/actor-/replaycontract binnen D129, geen nieuwe offline beslisrechten.
- Integrale technische en UI/UX-poort, 0188/0201, D89/D101 en oorspronkelijke 132 bevindingen blijven. Alleen fictieve gegevens, nieuwe migraties via generator, geen fase 7/9, geen merge/release/versieverhoging. Detailcontract, impactmatrix, risicobeoordeling en testplan vóór schema-activering. Zie [herstelcontract §7](docs/project/RECOVERY-6.1.md#7-k7--receptgebonden-uitvoeringsniveau-en-directe-lots-d161).

## D162 – Vastgelegd controlemoment van de 0210-herwerkschrijver (13 december 2026, #160/H3a-B10)

Opdrachtgever heeft na G-H3a-B9 gekozen voor keuze A: de grens voor de herwerkgeschiedenis is het moment waarop de schrijver de bron controleerde, niet de transactiestart van de opdracht en niet de pc-tijd.

- De database legt dat moment vast in de onveranderlijke tabel `rework_order_check`: bij de opdracht (na de 0210-controle) en bij de vervolgstart, met `clock_timestamp()` via triggers. Geen API-, scherm- of rechtenwijziging; oudere invoerschermen blijven werken (D18).
- De lotgenealogie telt alleen pogingen, inclusief de bron, waarvan de server de start vóór dat moment had ontvangen; de bronafronding is vóór de opdrachtcontrole ontvangen. Een pc-afronding na de start van de opdrachttransactie is geldig.
- Opdrachten zonder vastgelegd moment (vóór 0272; alleen fictieve gegevens, D97) gelden in de genealogie als niet eenduidig; er wordt niets bijgeschat.
- Restrisico: commitvolgorde van gelijktijdige transacties kan afwijken van tijdstempels, in beide richtingen (onterechte afwijzing of acceptatie van een spoor dat niet kon ontstaan); dit valt onder de bestaande race-achterstand in ROADMAP #160.
- Aanvulling H3a-B11 (0273): alle onderdelen van `done` (poginghistorie, onopgeloste pogingen, keuring, ongeldig makend herwerk) worden per vastgelegd moment bewezen uit ontvangst- en besluittijden; pc-tijden moeten alleen eindig zijn. De matrix staat in de bouwstand 0273 van RECOVERY-6.1.

## D163 – Wat de lotgenealogie achteraf bewijst en wat een operationele poort is (14 december 2026, #160/H3a-B12)

Besluit Geert na G-H3a-B11, getoetst aan de afgesproken H3a-scope (82/98/101: begrensde leesweergave van opgeslagen feiten met exacte identiteiten, zonder afgeleide conclusies) en aan de opzet van ISA-88 deel 4 en ISA-95 (geen formele normclaim, D89):

- **Achteraf bewezen door de genealogie:** de herwerkketen zelf. Welke bron, poging en occurrence herwerkt zijn, de poginghistorie van die occurrence, onopgeloste pogingen van die stap, de keuring van de bron en ongeldig makend herwerk, per vastgelegd controlemoment (D162). Daarnaast tegenstrijdigheden binnen de vastgelegde gegevens (identiteiten, route, MOC, tijden die niet eindig of niet causaal zijn).
- **Operationele poort, niet achteraf opnieuw bewezen:** schrijfregels die de database op het moment zelf afdwingt en die `mes_app` niet kan omzeilen. Dat zijn een open stap of open keuring elders in de batch bij de vervolgstart, autorisatie en scope, persoonlijke operator en bewijs, reden, actuele stapstatus en toewijzing, batchstatus en de actuele revisie op het controlemoment. De genealogie toont `recorded` als "de vastgelegde keten is consistent", niet als "elke poort is achteraf aangetoond".
- De indeling per schrijfregel staat in de matrix van de bouwstand 0273 (RECOVERY-6.1). Een nieuwe schrijfregel wordt bij invoering ingedeeld. Een verschuiving van operationele poort naar achteraf bewezen vraagt een nieuw besluit.
- Integriteit van operationele poorten rust op databasehandhaving, beperkte rechten (D24) en onveranderlijke vastlegging. Directe eigenaarswijzigingen vallen daarbuiten en blijven onder de bestaande race-, beheer- en auditachterstand van ROADMAP #160.

## D164 – Geweigerde offline invoer: de pc houdt vast; alleen een bevestigde centrale zaak telt (14–15 december 2026, #161)

Besluit Geert (keuze A) bij de schermregressies op PR #35. Aangescherpt na drie onafhankelijke beoordelingen:
- G-161-B1: keuze A geldt voor alle wachtrijhandelingen.
- G-161-B2: de pc wist niets meer zelf.
- G-161-B3: akkoord op serialiseren, verzenden alleen met Web Locks, blokkade voor de hele pc en de afbakening van vervolgbeoordelingen.

Een handeling uit de offline wachtrij die de server weigert, wordt centraal een zaak ter beoordeling (D124/C4, D129 V5). Op de pc geldt:

- **Bevestiging.** Een geweigerde actie blijft staan. Alleen een zaak die de server bevestigt, telt. De pc vraagt per actie of er een eigen centrale zaak bestaat voor exact dat verzoek: pad, verzoeksleutel en moment van invoer. Daarbij moet ook de opgeslagen inhoud gelijk zijn (`execution_input_case_lookup`, migraties 0276–0278, route `POST /conflicten/offline-invoer/status`). De server antwoordt alleen over zaken van de ingelogde gebruiker zelf, zonder tijdvenster. Een ongeldig moment treft alleen dat ene verzoek. Per ronde gaan hoogstens 100 regels mee; volgende rondes schuiven door.
- **Open.** De regel staat onder "Centraal ter beoordeling", zonder verwijderknop. De statusbalk toont rustig "Verbonden · n ter beoordeling".
- **Afgewezen of afgehandeld.** De regel wordt gearchiveerd op de pc ("Afgehandeld op de server", ingeklapt). Dat is definitief. De regel wordt nooit opnieuw verstuurd en nooit automatisch gewist.
  - `acties()` geeft alleen actuele acties. Het archief telt daarom in geen scherm mee als lopende of geschreven wijziging; alleen het wachtrijscherm toont het (`archivedActions()`).
  - Een afgewezen of afgehandelde wijziging maakt een optimistische lokale kopie (`lokaal`) van die registratie ongeldig (`staleAfterRejection`). Dat gebeurt in dezelfde opslagtransactie als het archiveren; gaat de koppeling niet door, dan blijft de kopie ongemoeid. Een bevestigde serverkopie blijft bruikbaar.
  - Een ongeldige kopie wordt pas weer gebruikt na een nieuwe serverversie. Offline geeft de registratie dan een melding in plaats van een oude waarde.
  - Een lezing toetst kopie en wachtrij op één momentopname (één leestransactie). Daarna volgt een tweede momentopname: alleen als die exact hetzelfde exemplaar toont, wordt dat exemplaar teruggegeven, getoetst op die laatste stand; anders wordt de nieuwe stand opnieuw beoordeeld. De laatste toets geldt dus altijd de kopie die wordt teruggegeven. Ze geeft nooit een exemplaar van vóór de servervraag.
  - Nieuwe optimistische invoer past alleen de eigen wijziging toe op de actuele lokale kopie, in dezelfde opslagtransactie als het bijzetten in de wachtrij. Ontbreekt het betrokken onderdeel daar (veld, grondstof, middel) of is het inhoudelijk anders (instructietekst), of geeft de actuele kopie geen recht, dan wordt de hele invoer geweigerd: er komt geen wachtrijregel zonder bijbehorende wijziging. Is de kopie ongeldig, dan wordt de invoer ook geweigerd. Een open formulier schrijft dus nooit zijn oude stand weg.
  - Eén sleutel per registratie en persoon: het registratie-ID in kleine letters. Lezen, schrijven en ongeldig maken gebruiken alle drie precies die sleutel. **Besluit Geert na G-161-B9:** oude kopieën onder een andere schrijfwijze van het ID worden bewust niet ondersteund en niet samengevoegd of opgeruimd. Reden: ID's ontstaan altijd in kleine letters (pc en PostgreSQL), en er zijn geen pilotgegevens; D97 vraagt geen compatibiliteitslaag voor fictieve data. Het variantenonderdeel uit B6–B8 is daarom weer verwijderd.
  - Registratie-ID's in de context- en padcontrole worden in kleine letters vergeleken.
- **Blokkade.** Een geweigerde of gearchiveerde start of lotvorming blokkeert alle verdere invoer op die registratie, op de hele pc en voor elke operator. Dat geldt ook voor directe correcties, keuringsbesluiten, conflictoplossing en oudere regels zonder `registratieId`. UUID's worden in kleine letters vergeleken. Van een andere operator wordt geen reden getoond.
- **Niet bevestigd.** Geldt bijvoorbeeld bij een serverfout, een andere eigenaar, andere inhoud, nog geen antwoord, of een eerdere bevestiging die niet meer klopt. De regel blijft rood. Een regel die ooit aan een zaak gekoppeld was, en elke start of lotvorming, is niet lokaal te verwijderen. **Uitzondering:** een gewone geweigerde handeling (geen start of lot) die nooit centraal is bevestigd, mag de eigen operator bewust verwijderen met de knop "Verwijderen".
- **Veiligheid.**
  - Verzenden en het bijwerken van zaken lopen, inclusief de servervraag, onder één Web Lock voor de hele pc. Elke servervraag onder het slot heeft een termijn (20 seconden, inclusief het lezen van het antwoord). Een afgebroken of stokkend antwoord geldt als geen verbinding: de regel blijft wachten.
  - Zonder Web Locks wordt niets verstuurd. De statusbalk meldt dan "Browser niet ondersteund: niets verstuurd" en de invoer blijft veilig op de pc.
  - Elke schrijfbeslissing op basis van een zaakopvraag, en elke handmatige verwijdering, controleert in één opslagtransactie de geldige persoonlijke sessie en de ongewijzigde regel.
  - Na een verzending legt de pc de uitkomst vast op de exact verzonden versie (`writeIfCurrent`). Bij succes wordt die versie verwijderd en bij een weigering als geweigerd voor de eigen operator bewaard, ook als de sessie intussen wisselde. De server heeft het verzoek dan al met het token van die operator beoordeeld; de regel laten staan zou bij paden zonder id tot een dubbele verzending leiden. Na een sessiewissel stopt de ronde direct (G-161-B4 Q01).
  - Lokale regels met exact hetzelfde verzoek (ook als één ervan nog wacht) worden over de hele eigen wachtrij geteld, en bij het schrijven opnieuw gecontroleerd; ze worden nooit gekoppeld. Een zaak hoort bij hoogstens één lokale regel.
  - Een periodieke verzendtik slaat een lopende ronde over; alleen nieuwe invoer of een expliciet verzoek vraagt een volgende ronde aan.
  - Afwijkende of ongevraagde antwoorden veranderen niets.
  - Andere tabbladen tonen de nieuwe stand.
- **Verzoeksleutel.** Volgorde: het id in de inhoud, anders een eigen UUID van de pc (kop `x-batchgui-request-key`), anders de bestaande hash. Oudere pc's sturen geen kop en blijven werken (D18).
- **Opruimen van gearchiveerde regels** is een apart, nog te nemen besluit (#162).
- **Afbakening van beoordelingen** (G-161-B3, akkoord Geert): een vervolgbeoordeling deelt elke bevinding in als "veroorzaakt door deze wijziging" of "bestaand gedrag". Alleen het eerste blokkeert een GO voor #161. Bestaand gedrag gaat met een eigen nummer naar `ROADMAP.md`.

## D165 – Middel kiezen in een lotstap alleen met verbinding (15 december 2026, #163)

Besluit Geert (optie A): de operator kiest een middel in een lotstap (D151) alleen met verbinding. De keuze gaat nooit in de offline wachtrij.

- **Waarom:** of een middel vrij, geschikt en niet geblokkeerd is, weet alleen de server op dat moment. Een offline keuze zou pas worden getoetst nadat het werk is gedaan. Dit volgt K11 en het herstelcontract H1c: geen nieuw offline keuzerecht.
- **Gevolg:** zonder verbinding kan een lotstap die nog een middel vraagt niet worden afgerond. Andere invoer voor die stap blijft offline mogelijk. Een eerder bevestigde keuze blijft offline zichtbaar.
- **Bevestiging:** de keuze telt pas na het antwoord van de server en wordt niet vooraf getoond. Van de lokale kopie veranderen dan alleen de middelen. Een antwoord dat ouder is dan een intussen bevestigde keuze wist die niet: de server trekt een keuze nooit in (G-163-B1 V03). Is er tijdens het wachten geen keuze bevestigd, dan is de server altijd leidend, op elk antwoordpad; zo verdwijnt na het terugzetten van een back-up een keuze die niet meer bestaat (G-163-B2 N03). Is de kopie intussen door een ander serverantwoord bijgewerkt (elk serverantwoord telt, ook met dezelfde middelen), dan is niet te zeggen welk antwoord nieuwer is. Dan wordt niets samengevoegd: de middelen op de pc blijven staan en de kopie krijgt een markering en een nieuwe revisie. Zo ziet een opvraag die al liep dat er intussen iets is veranderd, en kan zij de markering niet wissen (G-163-B7 X01). Opslaan doet nooit zelf een servervraag; de wachtrij verstuurt dus gewoon door. Alleen een scherm dat het antwoord toont, haalt de middelen daarna opnieuw op, buiten elk slot en met een tijdslimiet per poging. Die opvraag telt alleen als de kopie intussen niet weer is veranderd. Verse middelen worden alleen overgenomen in één opslagtransactie die ook sessie, persoon, markering en revisie toetst. Daarna toetst het scherm de actuele kopie samen met de wachtrij, zoals D164, met precies dezelfde toets als elke andere leesroute voor een kopie op de pc: ook een keuring die op de pc nog wacht en eigen invoer ter beoordeling of voor een keuring houden de kopie tegen. Het scherm toont die kopie of een melding (sessie gewisseld, kopie ongeldig, start geweigerd, keuring of invoer ter beoordeling op deze pc; G-163-B7 W02). Staat er nog eigen open of geweigerde invoer, dan worden bij elk geldig antwoord bij het openen alleen de middelen bijgewerkt, ook zonder markering, mits de revisie van vóór de opvraag nog geldt. Is de revisie intussen veranderd, dan krijgt de kopie de markering en volgt een nieuwe opvraag. Die invoer, andere lokale velden en de wachtrij blijven ongemoeid (G-163-B3 V01, G-163-B4 R01, G-163-B5 T01–T03, G-163-B6 U01, U02, G-163-B7 W01). Wie intrekken later mogelijk maakt, past deze regel mee aan.
- **Volgorde:** eerdere invoer voor dezelfde stap moet eerst verstuurd zijn, van wie die ook is. Invoer die op de pc is tegengehouden (bijvoorbeeld na een persoonswissel) is niet verstuurd en houdt de keuze op die pc dus ook dicht, tot een ploegleider een uitzondering maakt (D166); invoer die de server heeft geweigerd niet (G-163-B1 V04).
- **Onzekere uitkomst (G-163-B1 V01, V02):** het verzoek staat vóór verzending vast op de pc, per persoon en registratie. Het is geen wachtrijregel en wordt nooit vanzelf verstuurd. Blijft het antwoord uit, dan kan voor die registratie alleen dezelfde keuze worden gecontroleerd, met hetzelfde verzoek-id; ook in een ander tabblad, na opnieuw inloggen en na herladen. Een ander middel kan pas na een vaste uitslag (hieronder). Dat de server de keuze nog niet toont, is geen bewijs dat die is mislukt.
- **Vaste uitslag (G-163-B2 N01, N02):** de server geeft elk verzoek-id één uitslag: gekozen, of geweigerd met reden. Een weigering wordt bewaard (0280); komt hetzelfde verzoek later nog eens binnen, dan legt het niets vast. Een middel dat in de stap al voor een andere eis is gekozen, is een weigering. Elk ander foutantwoord telt alleen als uitslag als het verzoek precies één keer is verstuurd; anders blijft de keuze onzeker.
- **Eén verzending per pc (G-163-B2 N01, N04):** een middelkeuze en de wachtrij gebruiken over alle tabbladen hetzelfde slot. De controle op eerdere invoer en het vastleggen van het verzoek gebeuren in één opslagtransactie; invoer die daarna wordt bewaard, is later dan de keuze.
- **Server:** de route voor de keuze, haar rechten en databaseregels zijn niet gewijzigd.

## D166 – Uitzondering door de ploegleider bij niet-verzonden invoer (16 december 2026, #163)

Besluit Geert: een ploegleider moet een uitzondering kunnen maken. Productie mag niet stilvallen omdat er in het systeem iets wordt tegengehouden.

- **Wanneer:** in een lotstap waar niet-verzonden invoer op de pc de middelkeuze tegenhoudt (D165, Volgorde). Wie invoert, ziet dat en waarom; een ander ziet nooit inhoud of naam.
- **Wie en hoe:** wie het recht `execution.correct` heeft voor alle producten in het lot, op die pc en met verbinding, met een reden en zijn wachtwoord. De server toetst dit en het is geen besluit dat offline kan (K11).
- **Werking:** de uitzondering geldt precies voor de regels die er op dat moment staan; latere tegengehouden invoer vraagt een nieuwe. Daarna kan iedereen met uitvoeringsrecht een middel kiezen. De ploegleider hoeft dat niet zelf te doen. Alle controles op het middel zelf blijven gelden.
- **Achtergebleven invoer:** blijft ongewijzigd op de pc, wordt niet verstuurd en komt niet op een andere naam (D94, D164). Ontbrekende waarden voert men opnieuw in; het afronden van de stap blijft die eisen.
- **Vastlegging:** als open zaak bij Invoer ter beoordeling, met persoon, pc, lot, stap, moment, reden en aantal regels (0279). Een ander dan de maker sluit haar na controle. Zo blijft zichtbaar dat er nog invoer ligt.
- **Geldigheid (G-163-B2 N06):** de pc stuurt bij de keuze mee op welke uitzonderingen zij steunt. Kent de server er een niet (meer), bijvoorbeeld na het terugzetten van een back-up, dan weigert hij de keuze en houdt de achtergebleven invoer haar weer tegen. Een nagekeken uitzondering blijft geldig.
- **Alleen nakijken (G-163-B2 N07, N08):** een uitzondering hoort bij precies één persoon en pc en wordt alleen als nagekeken afgesloten, niet afgewezen.
- **Wachtwoord (G-163-B2 N05, B01):** een geweigerd verzoek met een wachtwoord of token erin wordt nooit als zaak bewaard, op geen enkele route en ongeacht wat de pc meestuurt. Een uitzondering loopt nooit via de wachtrij en geeft dus ook geen offline zaak. Nieuwe invoerschermen sturen ook een middelkeuze rechtstreeks; een oudere pc kan nog een middelkeuze in de wachtrij hebben, en een weigering daarvan wordt zoals vroeger één offline zaak (D18, D124; G-163-B3 V02).
- **Bredere regel:** een blokkade in het systeem moet een uitweg hebben voor een bevoegde persoon, met vastlegging. Dit besluit opent alleen de uitweg hierboven; andere blokkades worden in ROADMAP #169 beoordeeld en niet stilzwijgend versoepeld.

## D167 – Uitwegen bij blokkades op de werkvloer (17 december 2026, #169)

Besluit Geert, als uitwerking van de bredere regel in D166. Drie pakketten, in deze volgorde en elk apart beoordeeld:

1. **Achtergebleven invoer van een collega.** De oorspronkelijke persoon kan zijn invoer na inloggen bekijken, met zijn wachtwoord bevestigen en op eigen naam versturen. Is hij er niet, dan stuurt een ploegleider de invoer met reden naar Invoer ter beoordeling. Die waarden tellen niet vanzelf mee en komen nooit op naam van een ander. **Wijziging op D94 en D166:** alleen hiervoor mag de ploegleider de inhoud en de naam van de collega zien; een gewone operator niet.
2. **Geweigerde start.** De operator kan zelf opnieuw starten, zonder ploegleider. Het wordt een nieuwe start die de server volledig toetst; de geweigerde start blijft bewaard en geblokkeerd (D164). Eerder ingevoerde waarden staan klaar om te controleren en over te nemen, en worden niet vanzelf verstuurd.
3. **Lotstap zonder verbinding.** De operator meldt "Werk klaar" met het gebruikte middel; de pc bewaart dat met de echte tijd. Met verbinding toetst de server het middel en rondt de operator de stap af. Klopt het middel niet, dan beoordeelt de ploegleider het. **Aanvulling op D165:** dit is een melding van wat is gebruikt, geen offline middelkeuze. Of de volgende stap offline mag starten, volgt uit het ontwerp.

Geblokkeerde middelen, ontbrekende bevoegdheden en vastgehouden batches blijven blokkeren. De bouw start na een GO op #163/#164 en de acceptatie daarvan door Geert, en na #171 (D168).

## D168 – Volgorde na G-163-B8: Z01, acceptatie, #171, #169, #170 (19 december 2026)

Besluit Geert, na de GO in G-163-B8:

1. **Eerst Z01.** Een strenge test legt vast wat D165 belooft: na een conflict haalt de pc met verbinding zelf de actuele middelen op. Alleen testcode; een gerichte controle beoordeelt alleen dat verschil, geen volledige herbeoordeling.
2. **Daarna technische acceptatie van #163 en #164** op de head met Z01, als die controle GO geeft. Geen merge of release. Uitgevoerd: G-163-B9 gaf GO voor Z01; #163 en #164 zijn technisch geaccepteerd op `ceb734b` (19 december 2026).
3. **#171 bouwen, vóór #169.** Een regel die de server heeft aangenomen, mag op de pc nooit als geweigerd verschijnen: anders kan een meting dubbel of tegenstrijdig in het dossier komen (juiste vastlegging van productiegegevens, ISA-95; integriteit, D110). #169 pakket 1 bouwt op deze statussen. Uitwerking: zodra de server de regel heeft aangenomen, maakt een fout bij het bewaren of weghalen op de pc er nooit een weigering van; lukt het weghalen niet, dan gaat de regel niet nog eens naar de server (geen blinde herhaling) en stopt de ronde. Die markering staat in het tabblad, in de browseropslag die alle tabbladen van de pc delen en die herladen overleeft (`localStorage`, los van de wachtrij), en in een bericht aan de andere tabbladen (G-171-B1 V01). Werkt de opslag weer, dan haalt de volgende ronde zo'n regel alsnog weg, zonder te versturen; tot dan houdt hij als niet-verzonden invoer de middelkeuze voor die stap tegen (veilige kant, D165). Een lokale fout vóór het versturen is ook geen weigering: niets verstuurd, de regel blijft wachten. De balk meldt "Opslaan op deze pc mislukt", met het aantal geweigerde regels erbij. Grens: werken zowel de wachtrijopslag als `localStorage` niet, en wordt het tabblad daarna herladen of werkt een ander tabblad zonder het bericht, dan kan de regel nog één keer gaan; dat is zonder enige werkende opslag op de pc niet uit te sluiten.
4. **Dan #169** volgens D167.
5. **#170 vóór de pilot met echte gegevens**, na #169. Het is een beveiligingspunt (alleen bekende velden bewaren); wachtwoorden en tokens worden al geweerd (D166) en er zijn nog geen echte gegevens (D97). Geldige oude wachtrijinvoer mag niet verloren gaan (D18).

## D169 – Acceptatie #171 en volgorde #172–#175 (19 december 2026)

Besluit Geert, na de GO in G-171-B3:

1. **#171 is technisch geaccepteerd op `e5c6fea`** (G-171-B1 NO-GO, B2 en B3 GO). De grens uit D168 blijft: zonder enige werkende opslag op de pc kan een aangenomen regel na herladen nog één keer gaan. Geen merge of release.
2. **#172 en #175 samen bouwen, vóór #169.** Een weigering die de pc niet kan wegschrijven, mag niet ongemerkt steeds opnieuw naar de server gaan: de server zou haar later alsnog kunnen aannemen, op een onverwacht moment (juiste vastlegging van productiegegevens, ISA-95; integriteit, D110). Zelfde aanpak als #171. #175 hoort bij dezelfde melding. Uitwerking: zelfde markering op drie plekken als bij #171 (tabblad, `localStorage`, bericht aan de andere tabbladen), met de status en de servertekst (begrensd tot 500 tekens, nooit de inhoud van het verzoek). Een ronde schrijft de weigering alsnog weg zodra de opslag werkt; tot dan gaat de regel niet opnieuw en houdt hij als niet-verzonden invoer de middelkeuze tegen (veilige kant, D165). De melding gaat pas uit als er in de wachtrij geen wachtende regel met zo'n uitkomst meer staat; een tabblad vergeet een markering zodra de regel is bijgewerkt, ook door een ander tabblad (G-172-B1 V02). Een start met een open weigering telt overal als geweigerde start, dus vervolginvoer blijft tegengehouden; en lukt het bijwerken aan het begin van een ronde niet, dan gaat er in die ronde niets naar de server (G-172-B1 V01). Grens als in D168: zonder enige werkende opslag kan de regel na herladen nog één keer gaan.
3. **Dan #169** volgens D167.
4. **#170, #173 en #174 vóór de pilot met echte gegevens**, als bundel "veilig bijwerken en bewaren", na #169.
5. **Aanvulling 20 december 2026 (akkoord Geert, na G-172-B2 GO):** #172 en #175 zijn technisch geaccepteerd op `e52e096` (G-172-B1 NO-GO, B2 GO). Grens (G-172-B2 N01): werkt de opslag op de pc maar half (weghalen lukt, bijwerken niet), dan verstuurt de pc ook geen nieuwe invoer voor andere registraties tot de opslag weer werkt; er gaat niets verloren of dubbel. De oplossing hoort bij #176, in de bundel vóór de pilot met #170, #173 en #174. Daarna start #169.

## D170 – Uitwerking #169 pakket 1: achtergebleven invoer van een collega (20 december 2026)

Uitwerking van D167 punt 1 (akkoord Geert: eigen taakbranch op PR #35, migratie 0281).

- **Eigen invoer bevestigen.** Werkte er na iemand anders op de pc, dan staat diens invoer op "Persoonlijke herkomst niet bevestigd" (D94) en gaat zij nooit vanzelf verder. Logt de oorspronkelijke persoon weer in, dan ziet hij bij Verzenden "Jouw invoer van een eerdere keer". Met verbinding en zijn wachtwoord bevestigt hij die invoer (`POST /conflicten/offline-invoer/eigen-bevestigen`, functie `leftover_input_confirm`). Daarna wacht de invoer weer en gaat zij op zijn eigen naam naar de server, die elk verzoek gewoon opnieuw toetst. De server legt bij het bevestigen niets vast; een onjuist wachtwoord telt als poging, zoals bij andere bevestigingen.
- **Doorsturen door een ploegleider.** Wie `execution.correct` heeft, ziet bij Verzenden de niet verstuurde invoer van collega's met inhoud en naam (wijziging op D94 en D166, alleen hiervoor). Met verbinding, een reden en zijn wachtwoord stuurt hij die naar Invoer ter beoordeling (`POST /conflicten/offline-invoer/achtergebleven`, functie `leftover_input_case_record`, reden `leftover_input`). Dat geeft per regel een open zaak met de oorspronkelijke inhoud, persoon, pc en moment, en wie haar stuurde (`submitted_by`). De bevoegdheid geldt per product van de registratie uit het pad; voor een start, batch, lot, stilstand of overdracht is een bevoegdheid voor alle producten nodig. De inhoud van de pc bepaalt de bevoegdheid nooit, en alleen de paden die een pc in de wachtrij zet zijn toegestaan (G-169-B1 V02). Op de pc ziet alleen wie bevoegd is voor alle producten de inhoud en naam van een collega, omdat het product daar niet betrouwbaar bekend is (V04). Wat de server al aannam of weigerde (#171, #172), is geen achtergebleven invoer (V01). Eigen invoer stuur je niet door, en inhoud met een wachtwoord of token wordt nooit bewaard (D166).
- **Herkomst (G-169-B1 V03, G-169-B2 N01 en N02).** De persoon in zo'n zaak komt van de pc. De server legt vast of hij kan bevestigen dat die persoon rond het tijdstip van de invoer op deze pc werkte (`origin_verified`): een geslaagde inlog met deze pc tot 12 uur vóór dat tijdstip (de langste sessie), of een sessie aan deze pc die toen liep, met 15 minuten speling voor de klok van de pc, en zonder inlog van iemand anders op deze pc tussen die inlog en het tijdstip (G-169-B3 N04). Een oudere inlog, een tijdstip in de toekomst of zonder tijdstip, een gedeeld account (G-169-B3 N05) en een naam zonder eigen account bevestigen niets. Invoer ter beoordeling toont dan "Herkomst volgens de pc"; bij een bevestiging staat er dat deze persoon rond dat tijdstip op deze pc was ingelogd en dat de inhoud van de pc komt. Een naam zonder eigen account (zoals bij het oude gedeelde account, D53) of zonder meegestuurde persoon gaat als onbevestigde zaak door; alleen een onbekende naam of een naam van het account van een ander wordt geweigerd, en een eigen naam blijft eigen invoer. Een koppeling via `/auth/pc` telt bewust niet als inlog (D94); daarom is dit een markering en geen weigering, zodat de uitweg blijft. Wie doorstuurde en of de herkomst bevestigd is, zijn net als de rest van de zaak onveranderlijk (V06).
- **Op de pc** blijft een doorgestuurde regel staan, gekoppeld aan zijn zaak. Hij wordt nooit verstuurd en kan niet meer zelf worden bevestigd. Zoals bij een D166-uitzondering houdt hij de middelkeuze daarna niet meer tegen: de ploegleider heeft het vastgelegd en de zaak blijft zichtbaar. Na afhandeling wordt de regel bij de oorspronkelijke persoon gearchiveerd (D164).
- **Beoordelen.** De waarden tellen niet vanzelf mee. Een ander dan wie de zaak doorstuurde, sluit haar af (vier ogen, naast de bestaande regel dat niemand zijn eigen invoer beoordeelt).
- **Niet in dit pakket:** een geweigerde start (pakket 2) en "Werk klaar" zonder verbinding (pakket 3).
- **Aanvulling 20 december 2026 (akkoord Geert, na G-169-B2 GO):** N01–N03 uit G-169-B2 worden vóór de technische acceptatie van pakket 1 hersteld (zie Herkomst hierboven; N03 zijn extra tests). #177 komt in de bundel vóór de pilot, met #170, #173, #174 en #176.
- **Acceptatie 20 december 2026 (akkoord Geert, na G-169-B3 GO):** pakket 1 is technisch geaccepteerd op `b378fe1` (G-169-B1 NO-GO, B2 en B3 GO). Geen merge of release. Twee kleine punten uit G-169-B3 worden de eerste stap van pakket 2, met de beoordeling daarvan: N04 ("bevestigd" blijft staan als na die persoon iemand anders op de pc inlogde; alleen de laatste inlog op deze pc vóór het tijdstip moet tellen) en N05 (invoer van het gedeelde account zonder naam kan "bevestigd" krijgen; bij een gedeeld account altijd onbevestigd).

## D171 – Uitwerking #169 pakket 2: opnieuw starten na een geweigerde start (20 december 2026)

Uitwerking van D167 punt 2 (keuzes Geert: alleen met verbinding, waarden klaar in het formulier, zelfde taakbranch en PR #36).

- **Wie en waar.** Alleen de operator die de geweigerde start deed, ziet die batch weer in de werkvoorraad van de stap, met "Start geweigerd" en de knop "Opnieuw starten". Een andere operator ziet de batch niet (D94), zoals nu. Geldt voor een start van een stap (`POST /registraties`); een geweigerde lotvorming valt hier buiten.
- **Alleen met verbinding.** Opnieuw starten gaat direct naar de server, niet via de wachtrij. Het is een nieuwe start met een nieuwe registratie, en de server toetst die volledig, net als elke start. Weigert de server, dan ziet de operator meteen de reden en ontstaat er geen tweede reeks geblokkeerde invoer. Valt de verbinding weg terwijl de start onderweg is, dan is de uitkomst onzeker: de pc onthoudt het nieuwe registratie-ID en probeert opnieuw met hetzelfde ID (de server neemt een start met hetzelfde ID maar één keer aan). Dat geldt ook bij een serverfout, drukte of geen antwoord binnen 20 seconden; alleen een zekere weigering geeft het ID vrij (G-169-B4 P03, P06). Het ID wordt pas vastgelegd na de eigen controles van de pc (P05). Lukt de start terwijl de sessie wisselt, dan legt de pc de nieuwe start toch vast (P02). Ook scannen of een gewone start kan niet om deze weg heen: voor een batch met een eigen geweigerde start weigert de pc een gewone start (P01).
- **Acceptatie 20 december 2026 (akkoord Geert, na G-169-B5 GO):** pakket 2 is technisch geaccepteerd op `5774916` (G-169-B4 NO-GO, B5 GO). Geen merge of release. Drie kleine punten uit G-169-B5 worden de eerste stap van pakket 3, met de beoordeling daarvan: Q01 (een weigering telt alleen als zeker als het ID precies één keer is verstuurd, zoals D165), Q02 (de test voor "Bezig" moet ook de reden bewijzen) en Q03 (een test voor scannen met verbinding).
- **De geweigerde start blijft.** Zij en de invoer die erop wachtte, blijven op de pc bewaard en geblokkeerd, en de centrale zaak blijft voor de ploegleider staan (D164). Er wordt niets gewist, verstuurd of op een andere registratie gezet.
- **Eerder ingevoerde waarden.** Lukt de nieuwe start, dan staan de meetwaarden die op de geweigerde start wachtten, klaar in het formulier van de nieuwe registratie, gemarkeerd als "eerder ingevoerd". Ze gaan pas mee als de operator zelf opslaat; dan is het gewone nieuwe invoer op de nieuwe registratie.

## D172 – Uitwerking #169 pakket 3: "Werk klaar" in een lotstap zonder verbinding (20 december 2026)

Uitwerking van D167 punt 3 (keuzes Geert: vanzelf via de wachtrij, toets op het moment van de melding, ploegleider met Akkoord of Niet akkoord, nieuwe migratie 0282). Aanvulling op D165: dit is een melding van wat is gebruikt, geen offline middelkeuze.

- **Melden.** Zonder verbinding staat in een lotstap bij Middelen, naast de uitgeschakelde knop Kiezen, de knop "Werk klaar melden". De operator kiest het middel dat hij heeft gebruikt (uit de lijst zoals de pc die kent) en bevestigt. De pc zet de melding in de wachtrij met de tijd van dat moment (`POST /registraties/{id}/middelen/gemeld`, recht `execution.record`). Het middel telt op de pc niet als gekozen: de regel toont "gemeld als gebruikt, nog niet verstuurd" en afronden blijft uit. Met verbinding is de knop er niet; dan kies je gewoon.
- **Toets door de server** (`lot_contract_equipment_report_record`, migratie 0282). Zodra de wachtrij verstuurt, toetst de server het middel op het gemelde moment: soort, gebied en capaciteit zoals nu vastgelegd, en of het middel toen geblokkeerd was of in een andere open lotstap was gekozen. Een lopende job order met dit middel, een moment in de toekomst of ver vóór de start van de stap, een onbekend middel of een eis die al vol is: niet zeker. Klopt alles, dan staat het middel vast als gekozen, op naam van de melder en met de tijd van de melding. Anders wordt de melding een open zaak "Gebruikt middel gemeld zonder verbinding" bij Invoer ter beoordeling, en wordt er niets vastgelegd. Beide geven een gewoon antwoord; de regel verdwijnt uit de wachtrij. Elke melding krijgt één vaste uitkomst; hetzelfde ID nog eens verandert niets. Een stap die niet meer open is, of geen bevoegdheid: een gewone weigering (D164).
- **Ploegleider.** Een ander dan de melder, met `execution.correct` voor alle producten van het lot, kiest met reden en wachtwoord Akkoord of Niet akkoord. Akkoord legt het middel vast als gebruikt, op naam van de melder met de tijd van de melding; daarna kan de stap worden afgerond. Niet akkoord legt alleen het besluit vast; de stap blijft open en het invoerscherm toont "geen akkoord", waarna met verbinding gewoon een middel kan worden gekozen. Een middel dat op het gemelde moment geblokkeerd was, een onbekend middel of een eis die al vol is, kan nooit Akkoord krijgen (D167: geblokkeerde middelen blijven blokkeren).
- **Op de pc** houdt een melding die wacht of wordt beoordeeld de plaats van dat middel vast: Kiezen wordt voor die eis niet aangeboden tot er een uitkomst is.
- **Afronden en de volgende stap.** Afronden gebeurt door de operator met verbinding, nadat het middel vaststaat. De volgende lotstap start dus ook pas met verbinding: zonder verbinding is de stap nog niet af.
- **Achtergebleven melding.** Een melding van een collega die niet is verstuurd, kan net als andere invoer worden bevestigd of doorgestuurd (D170); het pad is daarvoor toegevoegd aan 0281 (nog niet uitgebracht).
- **Grenzen.** Soort, gebied en capaciteit worden getoetst zoals ze nu zijn vastgelegd, niet zoals ze toen waren. "Elders in gebruik" volgt uit wat de server weet (kopie, tijd van de keuze, afronden). De pc biedt alleen middelen aan die bij het laatste ophalen beschikbaar waren. De tijd komt van de pc, met de bestaande correctie voor het verschil in klok.
- **Herstel na G-169-B6 (NO-GO, S01–S04).**
  - S01: "geblokkeerd" wordt altijd eerst en apart getoetst, vóór elke andere reden (`lot_contract_equipment_blocked_at`). Is het gemelde moment niet te gebruiken, dan telt elke blokkade sinds de start van de stap. Akkoord toetst dat opnieuw, los van de reden bij de zaak.
  - S02: ook Niet akkoord vraagt `execution.correct` voor alle producten van het lot (`lot_contract_equipment_report_permission`). In de praktijk houdt de algemene toets een ploegleider met alleen een productgebonden recht al tegen; dit is een tweede laag.
  - S03: weigert de server na een onzekere poging, dan vraagt de pc of de registratie met dat ID bestaat. Bestaat zij, dan is de start aangenomen; bestaat zij niet (404), dan komt het ID vrij. Anders: "Niet zeker … Laat de ploegleider kijken". Grens: een eerste poging die pas ná die opvraag bij de server aankomt, is niet uit te sluiten; dan weigert de server een tweede start van dezelfde stap.
  - S04: een weigering geeft het ID alleen vrij als de teller in dezelfde opslagtransactie nog gelijk is (geen poging van een ander tabblad ertussen).
- **Eerste stap van dit pakket: Q01–Q03 uit G-169-B5.** Opnieuw starten telt per gereserveerd ID hoe vaak het is verstuurd (`restartAttempts`, in dezelfde opslagtransactie als het reserveren); alleen na precies één verzending geeft een 4xx het ID vrij (zoals D165). De offline-test voor "Bezig" bewijst nu ook de reden (met een wachtende meetwaarde en leesrecht), en scannen mét verbinding gaat aantoonbaar via Opnieuw starten direct naar de server.
- **Acceptatie 20 december 2026 (akkoord Geert, na G-169-B7 GO):** Q01–Q03 en pakket 3 zijn technisch geaccepteerd op `6f8f130` (G-169-B6 NO-GO, S01–S04 hersteld; G-169-B7 GO). Geen merge of release. Het kleine punt S05 uit G-169-B7 (bij Akkoord wordt de bruikbaarheid van het gemelde moment getoetst met de klok van nu, niet die van de melding; een melding net te ver vooruit met een korte blokkade daarna kan zo nog Akkoord krijgen) wordt de eerste stap van het volgende werk, met een gerichte controle (ROADMAP #178).

## D173 – Gemeld middel: Akkoord toetst met het moment van ontvangst (#178, 20 december 2026)

Uitwerking van S05 uit G-169-B7 (keuze Geert: de eerste optie uit #178). Aanvulling op D172.

- **Wat er mis kon gaan.** Bij Akkoord bepaalde de blokkadetoets met de klok van nu of het gemelde moment bruikbaar was (vanaf de start van de stap tot nu, beide met 15 minuten speling). Een melding die bij ontvangst net te ver vooruit lag (reden "tijd"), werd bij een later Akkoord wél bruikbaar. De toets keek dan alleen naar dat ene moment en zag een korte blokkade daarvóór niet.
- **Besluit.** De grens "niet verder vooruit dan 15 minuten" geldt vanaf het moment waarop de server de melding ontving (`recorded_at`), ook bij Akkoord. Was het moment bij ontvangst onbruikbaar, dan blijft het onbruikbaar: dan telt elke blokkade sinds de start van de stap (G-169-B6 S01). Bij ontvangst verandert er niets: het ontvangstmoment is daar nu.
- **Uitvoering (migratie 0283).** Nieuwe functie `lot_contract_equipment_blocked_at` met het ontvangstmoment als vierde invoer (niet voor de app). De bestaande functie met drie invoerwaarden roept haar aan met de klok van nu. `lot_contract_equipment_report_accept` geeft `recorded_at` mee; de rest is gelijk aan 0282.
- **Waarom niet de andere optie.** Bij reden "tijd" altijd elke blokkade sinds de start toetsen is strenger dan nodig voor meldingen die bij ontvangst wel bruikbaar waren en komt op hetzelfde neer voor meldingen die dat niet waren. Het ontvangstmoment geeft dezelfde uitkomst als bij ontvangst, en houdt de vloer niet onnodig stil.
- **Test.** Schermtest S05 in `portaal/e2e/lotvorming.mjs`: melding 15 minuten en 4 seconden vooruit (naar de ploegleider om de tijd), korte blokkade, wachten tot de klok het moment heeft ingehaald, Akkoord geweigerd, Niet akkoord mogelijk. Met de Akkoordfunctie van 0282 faalt die test (lokaal nagegaan). Databasetest: de nieuwe functie is niet voor de app of iedereen, en Akkoord geeft het ontvangstmoment mee.
- **Grenzen.** Ongewijzigd ten opzichte van D172: soort, gebied en capaciteit zoals nu vastgelegd; de tijd komt van de pc met de bestaande klokcorrectie.
- **Aanvulling na G-178-B1 (T01, migratie 0284).** Bij ontvangst lezen de blokkadetoets en de tijdtoets de klok iets eerder dan het moment waarop `recorded_at` wordt ingevuld. Een melding net na de grens (tot en met precies `recorded_at` + 15 minuten) kreeg daardoor reden "tijd", maar was bij Akkoord met `recorded_at` nog bruikbaar. Daarom geeft Akkoord bij reden "tijd" geen moment mee: dan telt elke blokkade sinds de start van de stap, net als bij ontvangst. Voor de andere redenen was het moment bij ontvangst bruikbaar en blijft dat. Alleen `lot_contract_equipment_report_accept` verandert; `problem_at`, `report_record` en de functie met drie invoerwaarden blijven gelijk, rechten ook. Databasetest in `tests/test_regels.py` op een vaste tijdlijn: reden "tijd", gemeld precies op `recorded_at` + 15 minuten, korte blokkade tijdens de stap → Akkoord geweigerd, niets vastgelegd, Niet akkoord mogelijk; tegenproef met een andere reden op hetzelfde moment → Akkoord. Met de Akkoordfunctie van 0283 faalt de test. In S05 kiest de schermtest alleen een lijn die nu niet geblokkeerd is (T02).
- **Acceptatie 21 december 2026 (akkoord Geert, na G-178-B2 GO met punten):** #178 is technisch geaccepteerd op `715055b` (schema 0284; CI: Tests 50697961030, Diagramcontrole 50697960749, Documentatiecontrole 50697960808, alle groen). Geen merge of release. De punten uit G-178-B2 (T02 tot en met T05, geen blokkade) gaan naar #179, met de verduidelijking van dit besluit: alleen de bruikbaarheid van het gemelde moment ligt vast bij ontvangst, en "de andere redenen" zijn de redenen die de tijdtoets doorstonden.
- **Verduidelijking (G-178-B2 T03, #179).** Bij ontvangst ligt alleen vast of het gemelde moment bruikbaar is. Wat er daarna in de geschiedenis van het middel bijkomt, kan de uitkomst bij Akkoord nog veranderen: een latere blokkade die het gemelde moment omvat, telt alsnog. "De andere redenen" in de aanvulling hierboven zijn de redenen die de tijdtoets doorstonden (`in_use`, `capacity` en dergelijke); reden `blocked` komt vóór de tijdtoets en geeft bij Akkoord altijd een harde weigering.

## D174 – Bundel vóór de pilot: veilig bijwerken en bewaren (#170, #173, #174, #176, #177, met #179 en #180; 21 december 2026)

Keuzes Geert (21 december 2026): alle punten tegelijk, als één bundel, op een eigen taakbranch met een eigen concept-PR die op PR #36 voortbouwt.

- **#170 – alleen bekende velden bewaren.** Van een geweigerd wachtrijverzoek bewaart de server als zaak alleen de velden die de route kent (het inhoudsschema van die route, ook in geneste lijsten en objecten; `api/src/bekendevelden.ts`). Bekende velden blijven zoals ze binnenkwamen, ook met een foute waarde, zodat de ploegleider ziet wat er is ingevoerd; alleen een object of lijst op een plek waar de route dat niet kent, valt weg. Een route zonder inhoudsschema kent geen enkel veld: dan wordt een lege inhoud bewaard (G-170-B1 V01; zo `/registraties/:id/afronden`, waar de pc geen inhoud stuurt). Een veld dat het schema als willekeurig noemt (`Type.Unknown`), blijft staan; geen wachtrijpad gebruikt dat. Doorgestuurde achtergebleven invoer (D167) wordt op de route van elke regel begrensd; een pad dat de server niet kent, krijgt een lege inhoud. De sleutel van de zaak komt nog uit de volledige inhoud, zoals de pc hem berekent. De pc koppelt een zaak aan zijn regel als de bewaarde inhoud de eigen inhoud zonder onbekende velden is (elk teruggegeven veld precies gelijk, lijsten even lang). Geldige oude wachtrijinvoer gaat niet verloren (D18): de pc houdt zijn regel; een oudere pc zonder deze vergelijking koppelt zo'n zaak niet en houdt de regel als geweigerd.
- **#173 – onleesbaar antwoord is een onzekere uitkomst.** De server antwoordt altijd met leesbare inhoud. Een antwoord dat niet te lezen is (een geslaagd antwoord of een foutpagina van een tussenstation), zegt niet of de server de invoer aannam. Hetzelfde geldt voor een leeg antwoord of `null` op een wachtrijpad, voor 502, 503 en 504, en voor een fout die niet de vaste vorm `{ fout }` van de API heeft (G-170-B1 V02); een onbekend adres antwoordt daarom ook met `{ fout }`, zodat een pad dat na een update niet meer bestaat een gewone weigering blijft (D18). Het telt nooit als weigering maar als geen verbinding: de regel blijft wachten en gaat later met dezelfde sleutel opnieuw, die de server maar één keer aanneemt. Grens: zolang een tussenstation zo antwoordt, staat de balk op "Geen verbinding".
- **#174 – oude tabbladen stoppen.** Elke bouw van het invoerscherm heeft een eigen versie-aanduiding. Een tabblad schrijft bij het laden zijn versie en een oplopend volgnummer in `localStorage`. Ziet een tabblad daar een andere versie met een hoger volgnummer, dan is het verouderd: het verstuurt niets uit de wachtrij, vraagt geen zaken op, kiest geen middel en bevestigt of stuurt geen achtergebleven invoer door; de balk en het scherm Verzenden vragen om herladen. Rechtstreekse handelingen met verbinding blijven mogelijk; de server toetst die. Een volgnummer in plaats van een klok. Grenzen (G-170-B1 V06): het laatst geladen tabblad bepaalt de versie, ook als dat een oudere bouw is (herladen lost dat op); werkt `localStorage` niet of is het vol, dan kan een nieuwe versie zich niet aanmelden en is er geen controle; een verouderd tabblad kan de wachtrij lokaal nog wijzigen (een regel verwijderen, nieuwe invoer bewaren), maar verstuurt niets. Tabbladen met code van vóór #174 (versie 0.64.0) kennen deze controle niet; bij de eerste update na deze bundel alle tabbladen herladen (geen echte gegevens, D97).
- **#176 – half werkende opslag.** Werkt de opslag maar half (weghalen lukt, bijwerken niet), dan wachten alleen de getroffen regels en de latere regels van dezelfde registratie (de volgorde per registratie blijft); andere invoer gaat door. Is ook de markering van een vaststaande uitkomst niet buiten het tabblad te bewaren (`localStorage`), dan stopt elke ronde, zolang zo'n markering alleen in het tabblad staat, zoals vóór #176 (D168/D169; G-170-B1 V03: niet alleen de eerste ronde). Het scherm Verzenden zegt wat te doen: ruimte vrijmaken of de pc opnieuw starten, anders de ploegleider en verder op papier.
- **#177 – zaken van een collega.** De pc vraagt met de sessie van wie er is alleen de status van zaken die op deze pc zijn vastgelegd (nieuw pad `/conflicten/offline-invoer/zaakstatus`, functie `execution_input_case_pc_status`, migratie 0285; geen inhoud, naam of reden). Een afgesloten zaak archiveert de pc zelf, zoals een eigen zaak, en de optimistische kopie van die collega wordt ongeldig. Een open zaak houdt het keuringsbesluit tegen, met de melding dat het bij de ploegleider ligt.
- **#180 – afronden nog eens (G-170-B1 V05, migratie 0286).** Een afronding heeft geen eigen id in de inhoud. Kwam het antwoord niet aan, dan gaf de tweede keer "al afgerond": de pc toonde een weigering en de ploegleider kreeg een valse zaak. Nu doet een tweede afronding niets als dezelfde operator de stap op dezelfde pc al afrondde, vóór de status- en bevoegdheidstoets in de database (er verandert niets). De API toetst daarvóór nog wel `execution.complete` (G-170-B2): wie die bevoegdheid intussen kwijt is, krijgt een weigering, ook bij dezelfde afronding. Afgebroken, of afgerond door een ander of op een andere pc: nog steeds geweigerd.
- **Acceptatie 22 december 2026 (akkoord Geert, na G-170-B2 GO met punten, alle punten hersteld):** de bundel (#170, #173, #174, #176, #177, #179, #180) is technisch geaccepteerd op `b438320` (schema 0286; CI: Tests 50895459715, Diagramcontrole 50895525426, Documentatiecontrole 50895608262, alle groen). Geen merge of release. Volgorde bij integratie: eerst PR #36, dan PR #37.
- **PR en CI.** PR #37 heeft als basis de integratiebranch `feature/windows-acceptance-4-6`, zoals elke taak-PR; de CI draait alleen daarvoor (vast beleid, `tests/ci-evidence.test.mjs`). Zolang PR #36 niet is geïntegreerd, toont PR #37 ook de commits van #36; eerst #36 integreren. Het eigen werk van deze bundel is `0a55d54..` de head van #37.
- **#179 – vervolgpunten G-178-B2.** T02: S05 eist de blokkademelding bij de weigering. T03: verduidelijking in D173. T04: de databasetest D173 T01 draait alleen terug bij de verwachte fout, en de brontekstcontrole zoekt de hele aanroep. T05: een taakrapport noemt bij aantallen uit de testdata welke telling het is.

## D175 – Rest van H1 met #165, #166, #167 en #168: het invoerscherm volgt de server (22 december 2026)

Akkoord Geert (22 december 2026) op het voorstel: eerst een overzicht van H1–H6, daarna de rest van H1 samen met #165, #166 en #168; #167 is meegenomen. Geen nieuwe rechten en geen soepeler blokkades. Migratie 0287 voegt alleen leesgegevens toe.

- **Na verzending de stand van de server (47, 77, 84).** Een eigen registratie of een open lijst ververst vanzelf zodra de server alles heeft verwerkt, voor iedereen die mag lezen (eerst alleen met kwaliteitsrecht). Staat er getypte invoer, een gekozen middel of een open venster, dan ververst niets; de medewerker blijft op dezelfde plek en in hetzelfde veld.
- **Achterhaald "niet gevonden".** Ging de vraag naar een registratie weg vóór de start bij de server aankwam, dan kon het scherm "Registratie niet gevonden" tonen terwijl de start gewoon was aangenomen (bestaand gedrag, gevonden bij het testen). Is de start intussen bevestigd, dan vraagt de pc het één keer opnieuw.
- **Lotstap: geen invoer zonder receptgegevens (128).** De pc kent het bevroren lotcontract niet. Tot de server de start bevestigt, toont het scherm daarom geen invoervelden, en ook de opslag weigert invoer. Zonder verbinding blijft de start bewaard en verwijst het scherm naar het lege formulier. Dit is strenger dan voorheen: toen kon je invoeren op de algemene grenzen. De API meldt dit met een eigen veld (`lot_contract_required`), want een ouder invoerscherm leest `recipe_application_required` bij een lot als blokkade (D18). Lots in het werkpakket opnemen is een aparte keuze (#182).
- **Wat niet kan starten, staat apart (80, 122).** Vastgehouden batches, batches zonder eenduidige receptfase en (zonder verbinding) een verlopen werkpakket staan onder "Kan nu niet starten". De tegel telt ze apart, met dezelfde toets. De tegel van de lotvormingsstap telt de lots die nu gevormd kunnen worden en noemt de incomplete apart.
- **Zonder verbinding herladen (59, 70).** Het stappenoverzicht komt dan uit het werkpakket van dezelfde persoon op dezelfde pc, met de stappen van die pc. Een open herbewerking blijft herkenbaar, met de reden.
- **Zaken in gewone woorden (54).** Een zaak noemt batch of lot, stap, receptfase en wat de medewerker deed, in het invoerscherm en bij Invoer ter beoordeling. De server leidt dat af bij het lezen (`execution_input_case_context`); de vastgelegde zaak verandert niet. Het pad komt van de pc: buiten het leesbereik van de lezer blijft de context leeg.
- **Geschiedenis (127).** Per registratie staat de receptfase erbij en telt de poging binnen die fase: een stap die vaker in het recept voorkomt, is geen nieuwe poging. Een lot staat op volgorde van uitvoering.
- **#165 – nieuwere invoer blijft staan.** De toets op openstaande invoer en het schrijven van het serverantwoord gebeuren in één opslagtransactie. Komt er tijdens het antwoord invoer bij, dan blijft de kopie met die invoer staan; het antwoord daarop brengt later de volledige serverstand. Geldt voor de wachtrij, het openen van een registratie en een rechtstreekse correctie of besluit. Grens: na zo'n correctie toont het scherm haar pas als de nieuwere invoer is verstuurd.
- **#166 – ander tabblad.** Inloggen in een ander tabblad van dezelfde pc heft "Opnieuw inloggen nodig" ook hier op en de wachtrij gaat verder. Eigenaarschap blijft: elke regel gaat alleen op de naam van wie haar invoerde. Staat er getypte invoer, dan blijft die staan. Wat er daarna met opslaan gebeurt, staat in D177: dezelfde persoon kan gewoon opslaan, een ander niet.
- **#167.** De keuzelijst bij Middelen krijgt de breedte van het invoervak; op een telefoon valt zij niet meer buiten het scherm.
- **#168 – server hangt.** Na 1 seconde verschijnt een melding, na 5 seconden zonder antwoord op de rechtenvraag gaat het scherm verder op de laatst bekende stand. Andere vragen hebben een limiet van 10 seconden, en na een overschrijding 2 seconden tot er weer een antwoord komt. Een limiet telt als geen verbinding, nooit als weigering. Blijft een antwoord op stappen of bevoegdheden uit, dan blijft staan wat al bewaard was; een weigering van de server wist het wel.

## D176 – Open herbewerking is niet voltooid; lots in het werkpakket (#181, #182; 22 december 2026)

Akkoord Geert (22 december 2026) op beide adviezen. Migratie 0288. Geen nieuwe bevoegdheden; de server toetst elke handeling zoals voorheen.

- **Herbewerking open (#181, matrix 107).** Een batch met een lopende herbewerking heet niet meer "Voltooid" maar "Herbewerking open", met stap, reden en stand: nog te starten, bezig, of wacht op Kwaliteit. Dat geldt tot alle verplichte stappen opnieuw zijn gedaan en gekeurd, met dezelfde maatstaf als de lotvorming (`batch_rework`). Vasthouden gaat voor. Eerdere besluiten en registraties blijven in de geschiedenis. De status is afgeleid en wordt niet opgeslagen; de job order blijft wat hij was. Aanvulling op D128/U4.
- **Herbewerking na voltooiing kan weer starten.** Was de job order al voltooid, dan ontbrak de batch in Batchuitvoering en in het werkpakket. Het invoerscherm vroeg dan om een werkpakket dat er niet kwam (bestaand gedrag). Zo'n batch staat nu in beide zolang de herbewerking loopt. Het einde van de werkvrijgave telt daarbij niet: dat geldt voor de start van een batch.
- **Lots in het werkpakket (#182).** Het pakket bevat de lots die op een lotstap wachten, met de receptgegevens van precies die stap: grenzen, instructies, materialen en mogelijke middelen, uit hetzelfde bevroren lotcontract als na de start. Een grens op een eerdere weging wordt berekend zoals bij de start, op de weging van het moment waarop het pakket is opgehaald. Daarmee kan invoeren zonder verbinding met receptgrenzen; verandert de weging daarna, dan geldt D177. Is iets niet aantoonbaar, is het pakket verlopen, of is de receptfase bij een herbewerking niet eenduidig, dan blijft D175 gelden: starten kan, invoeren wacht op de server.
- **Start hoort bij de getoonde receptfase.** De pc stuurt mee voor welke receptfase de gegevens golden (`lot_application_id`). Is het lot intussen bij een andere receptfase, dan weigert de server de hele start. Dit zegt niets over een latere poging van dezelfde fase of over een intussen gecorrigeerde weging; dat regelt D177. Een ouder invoerscherm stuurt het veld niet mee en werkt zoals voorheen (D18).
- **Ongewijzigd.** Een middel kiezen kan alleen met verbinding (D165); melden van een gebruikt middel volgens D172. De volgende lotstap start pas nadat de vorige op de server is afgerond.
- **Bewijs.** Voor alle lotregistraties in de testdata zijn de gegevens vóór de start gelijk aan die van de registratie zelf (schermtest `portaal/e2e/lotvorming.mjs`). API-test: herbewerking na voltooiing, van opdracht tot weer voltooid.

## D177 – Herstel na de beoordeling van H1 (G-H1-B1; 22 december 2026)

G-H1-B1 gaf GO op PR #39 met twaalf punten (vijf belangrijk, geen blokkerend); alle twaalf zijn in één bundel hersteld. Migratie 0289. Geen nieuwe bevoegdheden. Twee keuzes staan in het rapport als besluit van Geert: een start met verouderde grenzen aannemen met een melding (01), en vasthouden bij een open herbewerking na voltooiing (07).

- **Verouderde grenzen (01).** Wordt een lotweging gecorrigeerd nadat de pc de gegevens ophaalde, dan rekent de pc zonder verbinding nog met de oude grenzen. De start wordt aangenomen, niet geweigerd: het werk is al gedaan. De pc noemt op welke weging de getoonde gegevens berusten (`weighing_basis`); de server vergelijkt die met de weging die hij bij de start vastlegt. Verschilt er iets, dan toont de registratie per veld en materiaal de oude en de nieuwe waarde. De server keurt op de nieuwe grenzen. De melding staat ook bij de stap en blijft tot iemand met invoerrecht bevestigt dat de waarden zijn gecontroleerd; wie en wanneer ligt vast (`lot_start_context_notice`). Afronden wordt er niet door tegengehouden. Hetzelfde geldt als de weegstap zelf opnieuw is gedaan. Een weging die niet bij het lot hoort, wordt geweigerd.
- **Start hoort bij wat er te doen was (02).** De pc stuurt mee de hoeveelste keer de stap wordt gestart en welke herbewerkingsopdracht hij zag, of geen. Klopt dat niet meer, dan weigert de server de start en blijft de opdracht open. Het geldt voor batches en lots, met en zonder werkpakket. Het aantal wordt over de hele stap geteld, omdat de kolom `poging` soms per receptfase telt. Dezelfde start opnieuw versturen geeft de bestaande registratie. Een ouder invoerscherm of een ouder werkpakket stuurt niets mee en werkt zoals voorheen (D18). Uit welke bron de verwachting zonder verbinding komt, staat in D178; in dit besluit won ten onrechte altijd de lijst.
- **Aanmelding in een ander tabblad (03, 04).** Dezelfde persoon: de pc haalt de bevoegdheden opnieuw op zonder het scherm te wissen, en Opslaan van metingen werkt. Voor besluiten, middelstilstand en middelkeuze is dat pas met D178 zo. Iemand anders: elk scherm en elk venster onthoudt wie het opende; opslaan op naam van een ander wordt geweigerd met uitleg, ook buiten de wachtrij om. De getypte waarden blijven staan.
- **Nooit stil mislukken (03).** Een actie op het invoerscherm die mislukt met een fout zonder eigen melding, geeft een melding. Handelingen die zonder fout stopten, vielen daar niet onder; zie D178. Zijn de metingen wel en de grondstoffen niet opgeslagen, dan zegt de melding dat.
- **Verversen (06, 09, 10).** Een gewijzigde keuzelijst en een open venster tellen als werk; is dat klaar, dan ververst de lijst alsnog. Een lijst blijft staan en bruikbaar zolang alleen de vraag naar de bevoegdheden hangt. Invoer van een collega voor dezelfde registratie houdt het verversen niet tegen. Een ouder antwoord overschrijft geen nieuwer werkpakket.
- **Vasthouden bij een herbewerking na voltooiing (07).** De ploegleider kan zo'n batch vasthouden en vrijgeven in Batchuitvoering, met dezelfde bevoegdheid, reden en bevestiging. Zonder open herbewerking blijft vasthouden na voltooiing geweigerd. Is de herbewerking klaar terwijl de batch nog vaststaat, dan blijft hij "Vastgehouden" en gaat hij niet in een lot tot hij is vrijgegeven. Bij intrekken van de herbewerking verviel dit nog; hersteld in D178.
- **Tekst en snelheid (08, 11).** Bij een lopende herbewerking staat nu dat alle verdere stappen volgen, ook die al eens zijn gedaan. Batchuitvoering berekent de herbewerking alleen voor batches die er een hebben.
- **Bewijs.** Proeven 01 en 02 met de testdata via de API (`portaal/e2e/lotvorming.mjs`, lot met weging 1639 → 1475 kg), 03, 04, 06, 09 en 10 in het echte invoerscherm met een nagebootste server (`invoer/e2e/execution-context.mjs`), 07 in de databaseregels en in Batchuitvoering. De beschermingen zonder test (05) hebben er nu een; per bescherming is de fout teruggezet en werd de test rood. G-H1-B2 vond nog vijf beschermingen zonder test; zie D178.

## D178 – Herstel na de herbeoordeling van H1 (G-H1-B2; 23 december 2026)

G-H1-B2 gaf NO-GO op `707d70e` met drie belangrijke en drie kleine punten. Alle zes zijn in één bundel hersteld. Migratie 0290. Geen nieuwe bevoegdheden en geen wijziging in wat de pc naar de server stuurt.

- **Nieuwste bron zonder verbinding (B2-01).** De pc onthoudt wanneer de lijst van een stap en het werkpakket zijn opgevraagd. Zonder verbinding geldt per batch of lot de nieuwste. Is het werkpakket nieuwer, dan komen de getoonde opdracht en de verwachting die met de start meegaat daaruit; wat daar elders klaarstaat, staat hier niet meer, en wat de oude lijst nog "Bezig" noemt maar het pakket als klaar om te starten, is weer te starten. Is de lijst nieuwer, dan voegt het pakket niets toe en krijgt een lotstap alleen receptgegevens uit het pakket als die bij dezelfde opdracht horen; anders wacht de invoer op de server. Staat een lot niet in het nieuwere pakket (bijvoorbeeld omdat de stap twee keer in het recept staat), dan blijft de regel uit de lijst staan en beslist de server.
- **Bevestigd is bevestigd (B2-02).** Een handeling hoort bij de persoon, niet bij één aanmelding. Logt dezelfde persoon opnieuw in terwijl een venster openstaat, dan gaat bevestigen door op de nieuwe aanmelding. Zijn de bevoegdheden daarvan nog onderweg, dan wacht de pc daarop. Is het iemand anders, dan volgt de weigering van D177. Nagelopen: keuringsbesluit, batchbesluit, middelstilstand melden en beëindigen, middel kiezen en melden, uitzondering, opnieuw starten, eigen invoer bevestigen, invoer van een collega doorsturen, verwijderen en alles wat via de wachtrij gaat. Lezen op de achtergrond stopt nog wel bij een nieuwe aanmelding.
- **Vasthouden tot vrijgeven (B2-03).** Vasthouden dat ná de voltooiing is begonnen, geldt tot de ploegleider vrijgeeft, ook als de herbewerking wordt ingetrokken. De batch blijft in Batchuitvoering en in het werkpakket staan en gaat niet in een lot. Voor vasthouden van vóór de voltooiing verandert niets.
- **Bevoegdheden op een open registratie (B2-04).** Is er weer verbinding, dan vraagt ook dit scherm de bevoegdheden opnieuw op, hoogstens elke 10 seconden. Staat er iets getypt, dan wordt alleen de melding "Gewijzigde grenzen" bijgewerkt. Grenzen in die melding worden afgerond zoals bij het veld; zouden oud en nieuw daardoor gelijk lijken, dan staan ze voluit.
- **Middel kiezen (B2-05)** toetst eerst van wie het scherm is, met dezelfde uitleg als de andere handelingen.
- **Bewijs.** Elke fout van B2-01 tot en met B2-05 is eerst nagespeeld en is nu hersteld (`invoer/e2e/execution-context.mjs`, `portaal/e2e/lotvorming.mjs`, `tests/test_regels.py`). De vijf beschermingen uit B2-06 hebben elk een test. Per punt is de fout teruggezet en werd de test rood.

## D179 – Kleine punten na G-H1-B3 (23 december 2026)

G-H1-B3 gaf GO met punten op `fa337d2`. Akkoord Geert om ze in één bundel te herstellen. Geen migratie, geen nieuwe bevoegdheden en geen wijziging in wat de pc naar de server stuurt.

- **Bevoegdheden terug langs elke weg (B3-01).** Een registratie die zonder verbinding is getekend, volgt zodra de bevoegdheden er weer zijn: door de vraag van het scherm zelf of door opnieuw inloggen in een ander tabblad. Eén keer per getekend scherm; getypte invoer blijft staan.
- **Tests voor negen beschermingen (B3-02).** Per bescherming is de fout teruggezet en werd de test rood (`invoer/e2e/execution-context.mjs`).
- **Gevonden bij het maken van die tests.** Een uitgesteld verversen van Verzenden hoort bij het scherm dat erom vroeg en tekent niet over een ander scherm. De uitkomst van Opnieuw starten wordt ook gemeld als het scherm intussen is vernieuwd.
- **Niet hersteld:** een net gestarte batch die na het wegvallen van de verbinding opnieuw als klaar om te starten staat; zie ROADMAP #184.

## D180 – Uitkomst hoort bij het scherm en de persoon (G-H1-B4; 23 december 2026)

G-H1-B4 gaf GO met punten op `9f7b814`. Akkoord Geert om de vier punten in één bundel te herstellen. Geen migratie, geen nieuwe bevoegdheden en geen wijziging in wat de pc naar de server stuurt.

- **Niet over een ander scherm (B4-04).** Een handeling legt vooraf vast welk scherm openstaat en tekent na het antwoord alleen als dat er nog staat (`keepScreen` in `invoer/src/unsaved.ts`). De melding over de uitkomst komt ook als het scherm is verlaten (bij starten en middel kiezen pas sinds D181). Is hetzelfde scherm door opnieuw inloggen vernieuwd, dan wordt alleen getekend voor dezelfde persoon en als er niets is getypt. Dezelfde opbouw stond op meer plekken; ook die zijn aangepast: besluiten, correcties, keuze bij dubbele invoer, instructies, opslaan, afronden, waarden bevestigen, stilstand, uitvoeringskeuze, papier, overdracht en meldingen. Stilstand melden en papier waren hier nog niet volledig hersteld en lot maken ontbrak; zie D181.
- **Gewijzigde grenzen bij getypte invoer (B4-01).** Is eerder opgeslagen eigen invoer verstuurd terwijl er nog iets getypt staat, dan haalt de pc de registratie één keer op en werkt hij alleen de melding met de knop bij. Opnieuw inloggen als dezelfde persoon stopt dit niet.
- **Opnieuw starten en een ander die inlogt (B4-02).** Wie daarna inlogt, krijgt uitleg en niet de uitkomst die voor de eerste was bedoeld. Staat de stap nog open, dan wordt de lijst opnieuw opgehaald.
- **Test voor Verzenden (B4-03).** Verzenden laadt, de wachtrij verandert, weg en meteen terug.
- **Bewijs.** Negen controles in `invoer/e2e/execution-context.mjs`; acht waren rood op `9f7b814`, die van B4-03 wordt rood zodra de bescherming wordt verzwakt.

## D181 – Vastleggen vóór het eerste wachten, en getypte waarden blijven (G-H1-B5; 23 december 2026)

G-H1-B5 gaf GO met negen punten op `63d03dc`. Akkoord Geert om ze in één bundel te herstellen. Geen migratie, geen nieuwe bevoegdheden en geen wijziging in wat de pc naar de server stuurt.

- **Vergeten plekken (B5-01, B5-09).** Lot vormen, lot samenstellen en wachtwoord wijzigen gaan na het antwoord alleen verder als hun scherm nog openstaat. Anders komt alleen de melding.
- **Vóór het eerste wachten (B5-02).** `keepScreen` wordt vastgelegd voordat de pc iets ophaalt, niet pas bij het venster. Is er nog niets bevestigd en is het scherm verlaten, dan komt er geen venster meer (stilstand melden, lot samenstellen, herbewerken). Een blokkade is dan al gemeld: het venster voor doorgaan op papier komt wel.
- **Getypt is wat afwijkt (B5-03).** Wat het scherm zelf had ingevuld, zoals het nummer bij Zoeken, telt niet als werk van de medewerker.
- **Lijst van een stap (B5-04).** Alleen de nieuwste opvraag wordt getekend (voor de lotstap pas sinds D182). Mislukt die, dan komt er een uitleg met "Opnieuw proberen" en blijft het scherm niet laden.
- **Blijven op hetzelfde scherm (B5-07).** Na een instructie, correctie, keuze bij dubbele invoer, besluit of opslaan houdt een registratie wat verder nog getypt is (sinds D183 ook een gekozen middel), en blijft de cursor in het veld. Is een veld intussen door een collega ingevuld, dan kan de getypte waarde niet blijven staan; dat wordt sinds D183 gemeld. Logt een ander in, dan tekent de uitkomst van de eerste niets meer: de getypte waarden blijven staan om op te schrijven.
- **Nooit stil (B5-08).** Starten en middel kiezen melden de uitkomst ook als het scherm is verlaten. Een ander die intussen inlogde, krijgt bij een start uitleg in plaats van de uitkomst.
- **Wachtwoord en een ander die inlogt (gevonden bij het bouwen, bestond al).** Het antwoord op een wachtwoordwijziging zette de eerste persoon weer op de pc, ook als intussen een ander was ingelogd. Die blijft nu ingelogd.
- **Bewijs (B5-05).** 33 controles in `invoer/e2e/leave-screen.mjs`. Zeventien waren rood op `63d03dc`; de andere bewaken bescherming die er al was. Zeven keer is een deel van de bescherming weggehaald: steeds werd een test rood.

## D182 – Een handeling hoort bij wie haar bevestigde (G-H1-B6; 24 december 2026)

G-H1-B6 gaf GO met acht punten op `a82da45`. Akkoord Geert om ze in één bundel te herstellen. Geen migratie, geen nieuwe bevoegdheden en geen andere inhoud van de verzoeken naar de server.

- **Naam (B6-02, B6-03).** De pc legt vast wie er is ingelogd vóór het eerste wachten, en controleert dat vlak voor het versturen (`assertStillPerson`). Is het intussen een ander, dan stopt de handeling met uitleg. Opnieuw inloggen als dezelfde persoon mag. Twee uitzonderingen en een paar onduidelijke meldingen zijn in D183 hersteld. Dit geldt voor alle invoer en besluiten van een registratie, voor Opnieuw starten en voor het bevestigen of doorsturen van achtergebleven invoer; de beoordeling noemde een deel daarvan.
- **Meer stappen achter elkaar (B6-02).** Bij meer uitvoeringskeuzes controleert de pc vóór elke keuze; de melding zegt hoeveel er zijn vastgelegd. Doorgaan op papier wordt alleen gevraagd aan wie de blokkade meldde.
- **Lotstap (B6-01).** Ook na het ophalen van de lots die gevormd kunnen worden, tekent alleen de nieuwste opvraag van een scherm dat nog openstaat.
- **Inloggen (B6-05).** Wie het eerst is ingelogd, blijft ingelogd. Een antwoord op een eerdere, trage aanmelding neemt de pc niet over.
- **Eerder ingevoerd (B6-04).** Label en uitleg blijven bij een waarde van een geweigerde start tot zij is opgeslagen.
- **Later antwoord (B6-06).** Is een registratie tijdens een rechtstreekse handeling opnieuw getekend, dan haalt de pc haar eerst opnieuw op (`keepAnswer`). Tijdens dat ophalen kon het nog misgaan; zie D183.
- **Aanpassen tijdens opslaan (B6-07).** Alleen wat is bevestigd, wordt opgeslagen. Een latere aanpassing gaat niet mee en wordt gemeld; in twee gevallen ontbrak die melding nog (D183).
- **Bewijs.** 21 nieuwe controles in `invoer/e2e/leave-screen.mjs`; achttien waren rood op `a82da45`. De andere drie (Vrijgeven, Herbewerken en Opnieuw starten) bewaken wat al goed ging.

## D183 – Het scherm toont wat vastligt, of zegt dat het dat niet weet (G-H1-B7; 24 december 2026)

G-H1-B7 gaf GO met acht kleine punten op `22e6bae`. Akkoord Geert om ze in één bundel te herstellen. Geen migratie, geen nieuwe bevoegdheden en geen andere inhoud van de verzoeken naar de server. G-H1-B7 is met toestemming van Geert door Claude zelf gedaan, omdat er geen budget was voor een andere AI; dat staat in de beoordeling.

- **Later antwoord (B7-01, B7-02).** `keepAnswer` haalt een registratie opnieuw op tot er tijdens het ophalen niets meer is getekend. Lukt het ophalen niet, dan zegt de melding dat de handeling is vastgelegd en dat de actuele stand niet kon worden opgehaald.
- **Aanpassen tijdens opslaan (B7-03).** De pc vergelijkt met wat in het venster ter bevestiging stond en zoekt het veld op naam op. De melding komt ook als het scherm intussen opnieuw is getekend, of als de metingen wel en de grondstoffen niet zijn opgeslagen.
- **Ingevuld en gekozen (B7-04).** `redrawKeepingInput` houdt ook een gekozen middel vast. Kan iets niet blijven staan, dan noemt de melding het veld en de waarde. Staat precies die waarde al vast, dan komt er geen melding.
- **Zelfde persoon (B7-05, B7-06).** De eigen wachtrij en het reserveren bij Opnieuw starten kijken naar de persoon, niet naar de aanmelding. "0 regels bevestigd" bestaat niet meer.
- **Meldingen (B7-07).** Een handeling die stopt omdat een ander inlogde, geeft overal dezelfde uitleg. Is er niemand meer ingelogd, dan staat dat er. "Er is niets opgeslagen" is vervangen door "Wat hier nog staat, is niet opgeslagen", want eerdere metingen kunnen al wel zijn opgeslagen. Is een middelkeuze al verstuurd, dan zegt de pc niet dat er niets is vastgelegd.
- **Bewijs (B7-08).** 24 nieuwe controles in `invoer/e2e/leave-screen.mjs`; veertien waren rood op `22e6bae`. De andere tien bewaken wat al goed ging. De controle op de persoon is weggehaald bij "Waarden gecontroleerd", bij Opnieuw starten na het reserveren en bij het doorsturen van invoer van een collega: steeds werd een test rood.

## D184 – Receptmateriaal dat de operator niet kan vastleggen, houdt de vrijgave tegen (H2, bevindingen 17, 27 en 62; 24 december 2026)

Eerste bundel van H2. Akkoord Geert om met H2 te beginnen en duidelijke fouten te herstellen; een regelwijziging wordt eerst voorgelegd (#186). Migratie 0291, geen nieuwe bevoegdheden, geen wijziging voor oudere invoerschermen.

- **Materiaal bij de vrijgave (62).** D149 zegt dat het recept per receptfase bepaalt welk materiaal wordt toegevoegd. Drie gevallen glipten door de vrijgave en geven nu een blokkade met uitleg: een ingaand materiaal zonder receptfase (geen enkele operator ziet het), hetzelfde materiaal twee keer in één receptfase (er is maar één hoeveelheid vast te leggen) en een materiaal in een andere eenheid dan de grondstof. Er wordt niets stil omgerekend of samengevoegd. Een materiaal zonder gekoppelde grondstof werd al tegengehouden.
- **Bereik.** Alleen nieuwe vrijgaven. Al vrijgegeven recepten en lopende batches veranderen niet; dat zijn uitsluitend fictieve gegevens (D97).
- **Leeg lot annuleren (17).** De planner annuleert een lot zonder open batches apart, met reden. De order en andere lots blijven staan. De server kon dit al.
- **Tijd wijzigen (27).** De planner verplaatst nog niet uitgegeven werk in tijd. Recept, hoeveelheid, middelen en personeel blijven staan. Uitgegeven werk wijzigt alleen na intrekken (D122). Naar voren halen door de ploegleider (D160/K2) is hiermee nog niet gebouwd.
- **Blokkades in gewone woorden.** Vijf blokkades van het recept stonden bij de werkuitgifte als "Onbekende blokkade".

## D185 – Een grens geldt alleen als een engineer hem heeft vastgelegd (H2, bevinding 86, #186; 24 december 2026)

- **Besluit (Geert):** grenzen worden expliciet vastgelegd en hangen niet standaard aan een stap. Een grens kan voor een stap gelden, maar dan geeft een engineer dat expliciet op.
- **Aanleiding.** Een meetveld dat niet in het recept stond, kreeg stil de algemene grens uit Beheer. Die hoort bij 400 kg. Een batch van 800 kg stond daardoor bij 800 kg op "Buiten grens".
- **Uitvoering.** Bij werk volgens een recept geldt de stapgrens niet meer vanzelf, ook niet zonder verbinding. Alleen grenzen uit het recept tellen, plus een productspecificatie die Kwaliteit heeft vastgesteld: die is ook een bewust besluit. Zonder grens staat er "Geen grens" en niet "Binnen grenzen".
- **Recept (uitwerking Claude).** Per receptfase en meetveld legt de engineer één keuze vast: stapgrens overnemen (wordt een kopie in het recept), eigen grens (vast of meeschalend met de batchgrootte), of bewust geen grens met reden. Zonder keuze blokkeert de vrijgave (`field_limit_missing`). "Geen grens" kan niet als er een vastgestelde productspecificatie voor dat veld is. In een lotfase schaalt een grens via de lotgrondslag (D140).
- **Certificaat.** Toont de grenzen van de meting zelf. Verschillen die per batch, dan staat er geen enkele grens; de beoordeling blijft per meting.
- **Meetveld zonder eenheid** (bijvoorbeeld pH) kan nu in het recept, met een vaste grens of zonder grens.
- **Kopiëren** van een recept met een meeschalende grens mislukte, omdat de grenzen vóór de referentieformule werden gezet. Hersteld.
- **Bereik.** Nieuwe metingen en nieuwe vrijgaven. Vastgelegde metingen houden hun grenzen en beoordeling; registraties zonder recept veranderen niet. Migratie 0292, geen nieuwe bevoegdheden. Oudere invoerschermen blijven werken: de server beoordeelt (D18). Bij al vrijgegeven recepten hebben meetvelden buiten het recept vanaf nu geen grens, tot een nieuwe revisie die vastlegt.
- **Wijzigt** D55 en D124/C2 voor werk volgens een recept. Regelkaarten en hun Cpk gebruiken nog de algemene grens (#187).

## D186 – Werk naar voren halen, en meldingen per taak en product (H2, bevindingen 13, 27 en 40; 25 december 2026)

Uitwerking van D160/K2 en K6. Akkoord Geert (24 december) om door te bouwen tot en met H6, behalve waar een besluit nodig is. Migratie 0293, geen nieuwe rollen of bevoegdheden.

- **Naar voren halen (K2).** Uitgegeven werk van een latere dag stond pas op die dag klaar. De ploegleider maakt het nu direct startbaar, met reden en eigen wachtwoord. Dat geldt tot het eind van de dienst die dan loopt; daarna staat het werk weer op zijn eigen dag.
- **Wat niet verandert.** Plan, uitgifte en receptgegevens van de batch blijven gelijk (D122). Het besluit staat apart en is niet te wijzigen. Trekt iemand de uitgifte in, dan vervalt het.
- **Controle op dit moment.** Recept, vasthouden, middelen in gebruik, blokkades en kwalificaties worden opnieuw bekeken. Kan het niet, dan staat er waarom.
- **Eigen dienst.** Het systeem weet niet welke ploegleider in welke ploeg zit. "Eigen dienst" is daarom de dienst die op dat moment loopt.
- **Alleen met verbinding.** Het offline werkpakket noemt zulk werk niet als startklaar.
- **Grens.** De schermen tonen werk van een latere dag niet; de server weigert een rechtstreekse start ervan nog niet. Dat bestond al (#188).
- **Meldingen (K6).** Wie een recht heeft op één product, krijgt nu meldingen van dat product; dat was niemand. Alleen meelezen (analyse) geeft geen meldingen meer: dat is geen taak.
- **Afgewezen recept (13).** De engineer van dat product krijgt een melding met de reden en een knop naar het recept.

## D187 – Eén ingang voor stilstand, en een middelkaart (H2, bevindingen 8 en 11; 25 december 2026)

Uitwerking van D160/K4 en K5. Migratie 0294 (alleen lezen), geen nieuwe bevoegdheden.

- **Eén knop.** Op het invoerscherm vraagt "Stilstand melden" wat er stilstaat: de hele stap of een middel van deze pc. Oorzaak en toelichting vul je één keer in. De stap kan ook zonder verbinding; een middel alleen met verbinding. Het venster zegt het als er geen verbinding of geen gekoppeld middel is.
- **Lopende middelstilstand** staat apart op het scherm, met Beëindigen. Staat de stap al stil, dan is een middel nog steeds te melden.
- **Middelkaart.** In Maintenance staat per middel alles bij elkaar: plaats, status, klasse, eigenschappen en capaciteit, stilstand, statushistorie, gekoppelde machines en pc's. Met een periode en sorteren en filteren per tabel.
- **Inzage.** Dezelfde rechten als de bestaande schermen. Een onderdeel zonder recht zegt dat er geen inzage is; het lijkt dus niet leeg.
- **Niets geschat (K10).** Een nooit vastgelegde status heet "Onbekend"; een lopende stilstand heeft geen duur.
- **Gemeten duur bij het plannen (18).** Kiest de planner een recept, dan staat er hoe lang eerdere batches met dat recept meestal duurden, en over hoeveel batches dat gaat. Is er niets gemeten, dan staat dat er. Het vult niets in.
- **Capaciteit per stap (K9)** heet nu op het scherm indicatief; recept en middelen bepalen of werk uitgegeven kan worden. De controle bij de uitgifte keek al alleen daarnaar.
- **Grens.** Geen werkorders, onderhoudsplanning of storingsanalyse.

## D188 – Een batch hoort bij een productieorder; het lot mag later komen en wisselen (25 december 2026)

- **Besluit (Geert):** vaak wordt pas later duidelijk welke batches samen een lot worden, als de productieorder al lang bestaat. Ook moet een batch soms naar een ander lot. Batches uit verschillende productieorders mogen samen in één lot. De planner en de ploegleider delen in, de operator niet. Dit is voor alle producten hetzelfde.
- **Herziet** D121/B1 (batch altijd onder een lot) en vult D130/L2 aan. Ongewijzigd: de operator vormt het lot in de lotstap uit alle voltooide batches die ervoor zijn ingedeeld; afwijken van de norm met reden en, als het recept dat eist, goedkeuring.
- **Uitwerking.** De batch heeft een eigen order en gebied (`job_order.production_order_id`, `hierarchy_id`), vast vanaf het plannen. Het lot (`work_request_id`) mag leeg zijn. Plannen, uitgeven en maken kunnen zonder lot.
- **Indelen** kan tot het lot gevormd is, ook als de batch al loopt of klaar is. Zit de batch al in een lot, dan is een reden verplicht. Wie, wanneer, van, naar en waarom staan onveranderlijk vast (`job_order_lot_assignment`). Plan, uitgifte, recept en teller van de batch veranderen niet.
- **Bewaking in de database:** zelfde product, geen uitgesloten recepten samen, niet in of uit een gevormd lot, geen afgekeurde of geannuleerde batch in een lot. Een afgekeurde batch kan er wel uit; in een lot met lotfasen moet dat vóór het vormen.
- **Recht:** nieuw recht `planning.lot.assign` voor planner en ploegleider, in het gebied van de batch én van het lot. Een lot aanmaken blijft bij de planner.
- **Lot en order.** Het lot blijft aangemaakt onder één order. Per batch is te zien van welke order hij komt, ook bij de lotsamenstelling. Een order met een open lot vol batches van een andere order kan niet dicht.
- **Zichtbaar.** Voltooide batches zonder lot staan bij hun order en in de lotstap.
- **Terugdraaien:** het lot weer verplicht maken vóór de uitgifte is een kleine regelwijziging. Lots met batches uit meerdere orders blijven dan bestaan.
- Migratie 0295. Bestaande batches krijgen de order en het gebied van hun lot. Oudere schermen kunnen batches blijven plannen met alleen een lot.

## D189 – Lotnummers per product, los van de productcode (H2, bevindingen 81 en 83, D160/K8; 25 december 2026)

- **Besluit (Geert):** productcode en lotnummer staan los van elkaar. De productcode zit niet in het lotnummer. De vorm van beide ligt nog niet vast.
- **Uitwerking.** De vorm is daarom een instelling per product (Planning → Producten → Lotnummers): beginletters, aantal cijfers en volgend nummer. Wijzigen geldt voor nieuwe lots. Fictief voorbeeld: product 300010201 met lots XTZ000001, XTZ000002.
- **Toekenning.** Het lot krijgt zijn nummer bij het aanmaken in de planning, doorlopend per product. Een nummer komt nooit terug, ook niet van een geannuleerd lot. Tegelijk aangemaakte lots krijgen elk een eigen nummer.
- **Zonder instelling** blijft het zoals het was: de operator typt `L-jaar-volgnummer`. Bestaande nummers blijven geldig. Bij de eerste instelling krijgen open lots van dat product meteen een nummer.
- **Grenzen aan de vorm:** begint met een letter, eindigt vóór de cijfers niet op een cijfer, 3 tot 10 cijfers, beginletters zijn van één product. `B-` en `L-` zijn bezet door batchnummers en oude lotnummers. Is een andere vorm nodig, dan is dat een kleine aanpassing.
- **Recht:** wie producten beheert (Process Engineering). Batchnummers veranderen niet. Geen koppeling met Exact.
- Migratie 0296. Oudere schermen die zelf een ander nummer typen bij een lot dat al een nummer heeft, krijgen de vraag het scherm opnieuw te laden.

## D190 – Afwijkend lot goedkeuren met twee personen (#189, bevinding 88; 25 december 2026)

- **Besluit (Geert, volgens advies):** vraagt het recept akkoord bij een ander aantal batches, dan vormt de operator het lot en keurt de ploegleider in hetzelfde venster goed met eigen naam en wachtwoord. Het systeem legt beide personen vast.
- **Uitwerking.** De ploegleider hoeft niet in te loggen. De server controleert naam, wachtwoord en het recht om goed te keuren (`execution.correct`) voor dit product en gebied. Een fout wachtwoord telt als inlogpoging; na vijf keer wacht de ploegleider even, net als bij inloggen.
- **Wie zelf mag goedkeuren** en het lot vormt, bevestigt zoals voorheen met alleen het eigen wachtwoord. Oudere schermen blijven zo werken.
- **Herziet** D130/L2 op één punt: de goedkeurder hoeft niet meer dezelfde persoon te zijn als de vormer. De lotgenealogie toont beide; ontbreekt de goedkeurder, dan staat dat er als tegenspraak.
- Migratie 0297, geen nieuwe rollen of rechten. Alleen met verbinding.

## D191 – De oude lotvorming en lotvoorstellen zijn weg (bevinding 79; 25 december 2026)

- **Besluit (Geert, volgens advies):** rondt D130/L4, D150-B en D158 punt 3 af. Weg: het scherm Lotvoorstellen en het samenstellen van een lot uit 4 batches zonder recept. **Weekplanning blijft**, tot er een beter weekoverzicht is; dat wijzigt D158 op dat punt.
- **Blijft bewaard:** alle lots, batches, voorstellen en hun historie. Open voorstellen zijn bij de overgang op vervallen gezet.
- **Ook weg, omdat het dezelfde oude manier was:** een lot vormen bij Nainvoeren van papier en het papieren formulier daarvoor, en een lotvoorstel inplannen in de lotstap. Andere stappen van papier nainvoeren blijft.
- **Oudere schermen (D18).** Een oud lotverzoek uit een wachtrij wordt geweigerd met uitleg en gaat naar de ploegleider. Was het lot al vastgelegd, dan krijgt dezelfde operator het gewoon terug.
- **Batches zonder recept** kunnen geen lot meer worden. In de testdata zijn die er niet; nieuwe ontstaan niet (D98, D130).
- De databasefuncties `maak_lot` en `bewaar_lot_voorstel` blijven alleen voor de eigenaar van het schema, om historie in tests na te bouwen. Migratie 0298.

## D192 – Een tikfout in een meting van Kwaliteit herstel je met twee personen (bevinding 92, #191; 25 december 2026)

- **Besluit (Geert, volgens advies; uitwerking van D160/K12):** de meter meldt een tikfout met de juiste waarde en een reden. Iemand anders met beslisrecht van Kwaliteit keurt goed of wijst af, met zijn wachtwoord. Pas dan verandert de waarde; de oude waarde, de meter en de reden blijven bewaard. De melder kan zijn melding intrekken.
- **Geen vrijgave zolang er iets openstaat:** een gemelde tikfout of een dubbele invoer houdt de vrijgave tegen. Afkeuren en herbewerken kan wel.
- **Na het keuringsbesluit verandert de waarde niet meer**, ook niet via een dubbele invoer. Dan blijft een toelichting of herbewerken over. Een melding die nog openstond, kan alleen worden afgewezen of ingetrokken.
- **Dubbele invoer:** wie de tweede waarde invoerde, kan haar niet zelf kiezen. Een ander (ook de eerste meter, als die beslisrecht heeft) wel; zo zijn er altijd twee personen bij een andere waarde.
- **Waarom:** aangetoond was dat één persoon twee waarden kon invoeren, vrijgeven en daarna de andere waarde kon kiezen, terwijl de vrijgave bleef staan (#191).
- **Gevolg:** er moeten twee mensen van Kwaliteit zijn om een tikfout te herstellen. Alleen met verbinding.
- Corrigeren van metingen van Productie blijft zoals het was (ploegleider). Migratie 0299; geen nieuwe rollen of rechten.

## D193 – Een toelichting bij een afwijking mag, maar hoeft niet (bevindingen 78 en 95; 25 december 2026)

- **Besluit (Geert, volgens advies):** wie mag invoeren of corrigeren, kan bij een opgeslagen waarde buiten de grens een toelichting geven, ook later en ook na het besluit. Het is nooit verplicht, zodat een afwijking altijd wordt opgeslagen.
- Een toelichting verandert niets aan de meting, de grens of de beoordeling en is geen vrijgave. Hij blijft bij de waarde staan waarvoor hij is geschreven; is die waarde later gecorrigeerd, dan staat dat erbij.
- Productie licht geen meting van Kwaliteit toe, en andersom.
- De lijst Afwijkingen toont het recept met revisie, de stand van de beoordeling en de toelichting, ook in Excel. Migratie 0299.

## D194 – De regelkaart gebruikt de grens die bij de meting is vastgelegd (bevindingen 41 en 104, #187; 25 december 2026)

- **Besluit (Geert, volgens advies):** de grenslijn komt uit de metingen zelf, niet uit de stap- of productinstelling van nu. Bij "Verschil met instelling" gaat de instelling van die meting eraf.
- **Verschillen de grenzen** binnen de gekozen metingen, dan toont de kaart ze per meting en staat er geen Cpk. Zijn ze gelijk, dan is het één lijn en rekent de Cpk ermee. Is er niets vastgelegd, dan staat er geen grens.
- Dit wijzigt D55 op één punt: "alle producten" geeft wel een Cpk als alle metingen dezelfde vastgelegde grens hebben.

## D195 – Vaste afspraken voor de schermen na H4 (bevindingen 20–25, 45, 46, 55, 56, 60, 63, 85, 99, 114, 120, 121, 124, 129; 25 december 2026)

- **Bezet is zichtbaar, niet verboden.** Bij Bezetting staat achter een middel of persoon wanneer die al ander werk heeft. Kiezen mag nog; de bestaande controle bij de werkuitgifte blijft beslissen. Een batch waarvan de geplande tijd voorbij is, geeft een waarschuwing en geen blokkade.
- **Geel betekent: iemand moet iets doen.** Gewoon wachten, nog niet verstuurd en een oudere stand zijn neutraal grijs. Een status naast knoppen is tekst zonder kader.
- **Woorden:** werk dat je kunt starten heet "beschikbaar". Een grens staat overal als "150 tot 350", "maximaal 4" of "minimaal 5"; het certificaat houdt ≤ en ≥.
- **Voorschrift één keer.** Staat het recept al volledig bij de grondstof waar je invult, dan komt er geen tweede blok. Is er iets niet eenduidig, dan blijft het aparte blok met de melding staan (D149 blijft: elk voorgeschreven materiaal is te zien).
- **Uitleg van begrippen** staat in één lijst (`gedeeld/explain.ts`) en verschijnt met de knop Uitleg naast de titel, ook zonder verbinding. Waarschuwingen en redenen van een blokkade blijven gewoon op het scherm. De uitgebreide hulp per rol blijft fase 10 (D99).
- De teller bij Capaciteit telt alleen voor wie de capaciteit mag invullen.
- Migratie 0300 voegt alleen leesfuncties toe.

## D196 – Middel zonder technische status krijgt geen nieuw werk (bevinding 6, uitwerking van K10; 25 december 2026)

- **Besluit K10 (Geert, 11 december 2026), nu uitgewerkt.** Is voor een middel nog nooit een technische status vastgelegd, dan is die onbekend. Onbekend telt niet als beschikbaar.
- **Werkuitgifte** van een batch met zo'n middel wacht. De planner ziet dat al bij Bezetting en bij de controle.
- **Lotstap:** de operator kan zo'n middel niet kiezen. Is het zonder verbinding toch gebruikt en gemeld, dan beoordeelt de ploegleider dat; hij mag het goedkeuren.
- **De productie valt niet stil door een upgrade:** werk dat al is uitgegeven, start en loopt gewoon door.
- Het systeem zet nooit zelf een status. Maintenance controleert het middel en legt de status vast, met een reden. De verse fictieve testdata heeft voor elk middel een status.
- Migratie 0301.

## D197 – Pakket, testdata en handleidingen na H5 (bevindingen 1, 5, 9, 34, 68, 116, 123 en 132; 25 december 2026)

- **Uitpakken:** het pakket bevat alleen nog wat de server nodig heeft. Geen pad in de zip is langer dan 130 tekens. Is het pakket niet volledig uitgepakt, dan start het niet en zegt het wat te doen.
- **Fictieve stapnamen** heten "Processtap 1" tot en met "Processtap 18" (wijzigt de voorbeeldnaam uit D1). Bestaande databases houden hun eigen namen.
- **Testdata:** REF-RECEPT heeft een berekende hoeveelheid (regel DOSERING) en een uitvoeringskeuze (Rustig of Vlot). Order SCN-KEUZE heeft twee uitgegeven batches om die te proberen (D158).
- **Handleidingen:** stilstand melden en beëindigen gebeurt op de vloer; Maintenance leest mee. De vier handleidingen blijven concept tot de Windows-test.

## D198 – Zelf rollen samenstellen blijft uit tot de echte server wordt ingericht (K3, #192; 25 december 2026)

- **Besluit (Geert, volgens advies):** het beheer van eigen rollen is als proef gebouwd (0261, `tools/security-gui`) en blijft uit. De vaste rollen werken gewoon.
- **Wanneer dan wel:** bij het inrichten van de echte server, samen met het beheerprogramma, de beveiligde verbinding, de herstelproef en de beveiligingsreview (SEC-R01 t/m R11).
- **Gevolg:** het is geen onderdeel meer van fase 6.1 en houdt de Windows-test niet tegen. De keuze uit D160/K3 om het ooit te willen, blijft staan.

## D199 – Een recept kan rechtstreeks een lot maken, zonder batches (uitwerking van D161/K7; 25 december 2026)

- **De engineer kiest per receptversie** (onderdeel 7 van de receptinhoud): met batches, of rechtstreeks een lot. Het product en de processtap leggen dat niet vast. Bij een rechtstreeks lot loopt elke gekoppelde stap per lot, ook een stap die bij andere producten per batch loopt.
- **Grenzen en hoeveelheden:** per grens en per materiaal kiest de engineer vast, met de geplande lothoeveelheid mee, of naar een eerdere weging van hetzelfde lot. Een grondslag op batches, een schaalregel of een uitvoeringskeuze houdt de vrijgave tegen; er wordt nooit iets stil ingevuld.
- **Planning:** één opdracht per lot, met het lotnummer uit de nummering van het product. Zonder ingestelde nummering kan het niet worden uitgegeven. Geen hulpbatch, geen batchnummer, geen lotnorm.
- **Uitgifte:** bij de eerste uitgifte ontstaat het lot en worden recept, hoeveelheden en grenzen vastgezet. Intrekken kan tot de start; opnieuw uitgeven geeft hetzelfde lot. Recept en hoeveelheid veranderen dan niet meer, de tijd wel. Annuleren vóór de start laat lot en nummer vervallen.
- **Uitvoering:** het lot start niet vóór de geplande dag, tenzij de ploegleider het naar voren haalt (D186). Hij kan een lopend lot vasthouden en vrijgeven, met reden en wachtwoord. Is het laatste werk gedaan en gekeurd, dan is de opdracht klaar. Keurt Kwaliteit af, dan is het lot geblokkeerd en sluit de opdracht.
- **Alleen met verbinding.** Zulke lots zitten niet in het werkpakket en papier nainvoeren kan nog niet (#193).
- **Wijzigt het ontwerp uit [RECOVERY-6.1-K7-BOUNDARY.md](docs/project/RECOVERY-6.1-K7-BOUNDARY.md) op één punt:** dat ontwerp wilde aparte tabellen voor lots, registraties, metingen en keuringen. Gekozen is om de bestaande te gebruiken; een rechtstreeks lot is herkenbaar aan zijn eigen product (`lot.direct_product_id`).
  - **Waarom:** alle bewaking op metingen, keuringen, herbewerking en vastgezette recepten geldt dan meteen ook hier. Met aparte tabellen moest elke regel dubbel worden gemaakt en bijgehouden.
  - **Prijs:** functies die "een lot heeft batches" aannamen, moesten worden aangepast. Rechten volgen daarom overal het product van het lot (`lot_scope_products`). Een los leeg lot kan niet ontstaan: de database eist uitgifte en vastgezet recept.
- Migratie 0302. Geen nieuwe rollen of rechten. Bestaande recepten, batches en lots veranderen niet.

## D200 – Het recept bepaalt per stap of die per batch of per lot loopt (uitwerking van D161/K7-A; 26 december 2026)

- **Besluit (Geert, 11 december 2026, D161), nu gebouwd.** De engineer kiest dit per receptfase, in Procedure en afhankelijkheden. De instelling van de stap in Beheer is alleen nog het voorstel bij het koppelen. De operator kiest niets.
- **Volgorde:** stappen per batch staan vóór de stap waarin het lot ontstaat, stappen per lot erna. Klopt dat niet, dan kan het recept niet worden vrijgegeven. De stap die batches samenvoegt, loopt altijd per lot.
- **Wisselen:** gaat een fase van lot naar batch, dan vervallen haar lotgrondslagen. Andersom kiest de engineer ze zelf (D185 blijft: niets wordt stil ingevuld).
- **Eén werkplek, beide soorten werk:** een stap kan voor het ene product batches tonen en voor het andere lots. Werklijst, werkpakket, planning per stap, herbewerking, papier nainvoeren en aantallen per week volgen het recept.
- **Blijft zoals het was:** bestaande recepten, batches en lots, en batches zonder recept. De productroute in Planning houdt haar eigen volgorde.
- **Beperking:** de capaciteit van een stap rekent nog met het gewicht dat bij de instelling in Beheer hoort (een lot telt als vier batches). Het is een indicatie (K9), dus dit houdt niets tegen (#193).
- Migratie 0303. Geen nieuwe rollen of rechten.

## D201 – Laatste bouwpunten van fase 6.1 (#157, #188, #190, #193, #194, #195; 26 december 2026)

Akkoord van Geert op 26 december 2026: eerst deze punten afmaken, daarna pas het Windows-pakket.

- **Invoer op een geweigerde start (#195, wijzigt D164 en D171).** Sluit de ploegleider de zaak van een geweigerde start, dan gaan de metingen die de pc daarop vasthield mee naar "Afgehandeld op de server". Ze blijven op de pc leesbaar, met de ingevoerde waarden, en worden nooit verstuurd. Alleen invoer die de pc zelf tegenhield; invoer met een eigen zaak houdt haar eigen afhandeling.
- **Werk van een latere dag (#188).** De server start een geplande batch pas op zijn plandag, tenzij de ploegleider hem naar voren haalde (D186). Dit geldt ook voor papier nainvoeren. Voor een start zonder verbinding telt het moment van de handeling.
- **Lots zonder batches (#193, wijzigt D199).** Ze staan in het werkpakket en kunnen dus ook na opnieuw laden zonder verbinding starten, behalve als ze naar voren zijn gehaald. Papier nainvoeren kan, vanaf het moment van uitgifte. Een vastgehouden lot staat in de werklijst als Vastgehouden. Het werkpakket geeft die apart door (`held_lots`), zodat een ouder scherm ze niet als startbaar leest (D18).
- **Capaciteit per stap (#193, wijzigt D200)** volgt het niveau en de lotnorm uit het nu geldende recept. Zonder recept blijft een lot vier batches. Het blijft een indicatie (K9).
- **Knop Herbewerken bij een keuring (#194)** is van het invoerscherm weg; de server weigerde hem altijd. Een herbewerking maak je in het portaal Kwaliteit. Hoe een open keuring en een herbewerking het best samengaan, hoort bij fase 8 (#125).
- **Startblokkades (#157).** Alle startcontroles zijn nagelopen; zie [de lijst](docs/mes/CONTROL-RECIPE-EXECUTION.md#startcontroles-en-waar-ze-eerder-worden-gemeld). Eén ontbrak: heeft niemand een geldige kwalificatie voor een lotfase, dan houdt dat nu de werkuitgifte tegen.
- **Verversen van een stap (#190).** De lijst blijft staan tot de nieuwe er is. Voorheen was het scherm dan even leeg; dat verklaart de wisselvallige proef B4-04.

Migratie 0304. Geen nieuwe rollen of rechten.

## D202 – Nacontrole van fase 6.1: toetsenbord, notatie en woorden (26 december 2026)

Op de vraag van Geert of alles uit fase 6.1 er is, zijn de bevindingen nog eens langs alle schermen gelegd. Geen enkele werkregel, bevoegdheid of opgeslagen gegeven verandert.

- **Toetsenbord (H4-T08).** Tekent een scherm zichzelf opnieuw, dan houdt wie met het toetsenbord werkt zijn plek; ook na het sluiten van een venster. Voor muis en scanner verandert er niets. Een veld komt niet achter de knoppenbalk te staan. Langs de punten van een regelkaart loop je met de pijltjes.
- **Getallen (125).** Elk getalveld in het recept, de eenheden, de middelen en de planning toont een komma en neemt komma of punt aan. "1.500" kan twee dingen betekenen en wordt geweigerd, met uitleg.
- **Fouten bij het veld (131)** staan altijd in het Nederlands, ook als de browser in een andere taal staat.
- **Woorden.** Werkuitgifte heet nu ook in de meldingen van de server zo (K1; migratie 0305, alleen teksten). Liter staat overal als L (76). Aantallen kloppen met het woord (112). Doorlooptijden staan in dagen, uren en minuten (37). Het logboek gebruikt gewone namen.
- **Lotgenealogie (51, 67).** Tijden zijn plaatselijk en leesbaar; kenmerken die alleen het systeem gebruikt, staan achter een uitklapper. Op papier en in Excel blijven alle gegevens staan.
- **Bewaking.** `portaal/e2e/keyboard.mjs` loopt elk scherm na op bediening zonder muis en op zulke teksten. Alle schermen staan één keer in `tests/screen-routes.mjs`; de controle op schermformaten gebruikt dezelfde lijst en neemt nu ook registratie, Bezetting, Meldingen, middelkaart en etiketten mee.

## D203 – Windows-eindtest fase 6.1: schermstijl en vervolgkeuzes (28 december 2026)

Besluit van Geert na de Windows-eindtest op schema 0305 (40 goed, 10 fout, 2 niet gedaan; [overzicht](https://github.com/Gertjun/Manufacturing-Execution-System/pull/49#issuecomment-8152032829)). Nog niet gebouwd; zie ROADMAP #196 t/m #199.

- **Schermen.** De voorbeelden van Weekplanning, invulscherm, meten en besluiten, regelkaart en lotpaspoort zijn goedgekeurd als norm voor alle schermen, iedere gebruiker en ieder onderdeel. Ze staan in [docs/mes/voorbeelden](docs/mes/voorbeelden/README.md); de regels staan in [VISUAL-STYLE.md](docs/mes/VISUAL-STYLE.md#schermregels-na-de-windows-eindtest-d203).
- **Vaste balk bovenaan** in alle portalen, met naam, Meldingen, Hulp en Afmelden.
- **Regelkaart (wijzigt D114).** De gekleurde zones vervallen; de achtergrond is grijs. Rood betekent alleen: buiten de grens.
- **Te beoordelen.** De knoppen heten Vrijgeven en Afkeuren. Groen is alleen voor een uitslag.
- **Stilstand.** Een stap start niet terwijl er voor die stap een stilstand loopt. Eén knop beëindigt de stilstand en start.
- **Certificaat.** Afwijkingen in het proces komen niet standaard op het certificaat voor de klant. Kwaliteit ziet ze en geeft bewust akkoord vóór de uitgifte (fase 7).
- **Afwijkingen (#158).** Eén pagina met de keuze Proces, Product of Alles; rechten blijven gelijk. Filters per receptrevisie en middel volgen in fase 11.
- **Offline invoer (#162).** Afgehandelde regels gaan na 90 dagen van de pc, na bevestiging door de server. Browsers zonder Web Locks blijven niet ondersteund. De server herkent ook geslaagde verzoeken die dubbel binnenkomen, vóór de pilot.

## D204 – Akkoord op deel 1, meldingen voor Kwaliteit en het invoerscherm (28 december 2026)

- **Akkoord Geert (28 december 2026):** deel 1 van de schermen (vaste balk en bouwstenen) is goed. Deel 2 is het invoerscherm; de weekplanning is deel 3.
- **Meldingen voor `mes.quality` (besluit Geert).** Wie mag meten (`inspection.record`) krijgt meldingen over metingen, zonder extra rechten: een keuring staat klaar, een meting wacht te lang, of de productie staat stil met de oorzaak "Wachten op Kwaliteit". Zo'n melding is een taak: zij blijft staan zolang het werk openstaat, ook na 30 dagen, en verdwijnt als het is gedaan (migratie 0306).
- **Te laat na één uur** was een keuze bij het bouwen; vervangen door D205.
- **Starten tijdens een stilstand (D203, migratie 0307).** De database weigert een start zolang er voor die stap een stilstand loopt. Uitzonderingen: een start van meer dan twee minuten geleden die nu pas binnenkomt, en nainvoer van papier; dat werk is al gedaan (D18). Een stilstand van alleen een machine houdt de stap niet tegen.
- **Werklijsten op de pc.** Lijsten met werk blijven na verversen zonder verbinding staan: alleen voor dezelfde aanmelding, hoogstens 12 uur, gewist bij afmelden.
- **Getoonde grens.** Staan er twee harde grenzen in het recept, dan toont het scherm de strengste; alle grenzen staan bij "Meer over deze stap". De beoordeling zelf verandert niet.

## D205 – Akkoord op deel 2, en de wachttijd van een keuring is instelbaar (28 december 2026)

- **Akkoord Geert (28 december 2026):** deel 2 van de schermen (invoerscherm) is goed. Daarna volgt deel 3, Planning.
- **Wachttijd (besluit Geert).** Na hoeveel tijd een meting van Kwaliteit te laat is, verschilt per product en soort keuring en is daarom een instelling van de keuring (tabel `inspection_wait_limit`, migratie 0308). Dit vervangt het vaste uur uit D204.
- **Gekozen bij het bouwen:** wie over keuringen van het product mag besluiten (`inspection.decide`), stelt de tijd in; er komt geen recht bij. Zonder eigen instelling geldt 1 uur. Toegestaan is 5 minuten tot 7 dagen. De tijd geldt ook voor een productiestap waarin Kwaliteit meet.
- **Vanaf wanneer de tijd telt:** een keuring die klaarstaat, vanaf het klaarstaan; is de meting al aan Kwaliteit gegeven, vanaf dat moment. Wordt de tijd langer gezet, dan verdwijnt een melding die nog niet te laat is.

## D206 – Planning volgens het voorbeeld (deel 3; 29 december 2026)

Gebouwd volgens D203; akkoord van Geert op 29 december 2026. Geen werkregel of bevoegdheid verandert. Migratie 0309 voegt alleen leesfuncties toe.

- **Weekplanning.** Het adres bevat de open dag en eventueel de batch (`#/planning/week/<dag>/<batch>`). Het scherm toont eerst de laatst opgehaalde week en ververst die meteen. De volste stap bepaalt hoe vol een dag heet.
- **Te vol.** De berekening blijft die van D55 en D69. Nieuw is de uitleg: het deel van de dag per product, en welke producten niet meetellen omdat hun capaciteit ontbreekt. De tekst "nog ruimte voor" is weg: die telde elk product alsof de andere er niet waren.
- **Verplaatsen van meer batches** gaat één voor één. Lukt er een niet, dan stopt het en meldt het scherm wat wel en niet is verplaatst.
- **Productieorders.** Orders met werk dat nog moet gebeuren staan bovenaan, daarna op gereeddatum. Een uitgegeven en weer ingetrokken batch heet op het scherm Ingetrokken; in de database blijft de status gepland.
- **Uitleg bij blokkades** (`planning_finding_details`) beslist niets; dat blijft `planning_resource_findings`. Het nummer van ander werk staat er alleen als de persoon dat werk mag zien.
- **Knop Meer** (`moreMenu` in `gedeeld/ui.ts`) is de vaste vorm voor minder gebruikte handelingen op een regel.

## D207 – Kwaliteit en regelkaarten volgens het voorbeeld (deel 4; 29 december 2026)

Akkoord van Geert op deel 3 en, na het terugzetten van de tegels, op deel 4 (29 december 2026).

- **Lotpaspoort (besluit Geert).** Het bovenste blok heet "Waar bestaat dit lot uit?", niet "Waar komt dit lot uit?" zoals in het voorbeeld. Eén regel per batch, met recept, afwijkingen en per grondstof de hoeveelheid en de partij.
- **Kentallen (besluit Geert).** Op Overzicht en Herbewerkingen en afkeur staan de kentallen als tegels, niet als regel met links. Voor één stijl geldt dit ook voor de lijst met regelkaarten en Grondstoffen terugzoeken (keuze bij de bouw). Alleen op één regelkaart staan ze op één regel, zoals in het goedgekeurde voorbeeld.
- **Een lot met een open herbewerking** heet op het scherm "Gereed, maar herbewerking open". De status in de database verandert niet.
- **Technische gegevens** (de lotgenealogie) staan achter één uitklapper en komen niet mee op papier; daarvoor is er een eigen knop. Het bewijs zelf verandert niet.
- **Regelkaart.** Kleur zegt hoe de meting is beoordeeld (rood buiten de grens, oranje buiten de tolerantie), vorm zegt of er een signaal is. Wisselt de grens vaak, bijvoorbeeld met alle producten samen, dan staat zij niet op de kaart. Het adres kan product en registratie bevatten (`#/engineering/regelkaarten/S5.1/PRD-C/<registratie>`); de periode wordt zo nodig langer tot die meting erop staat.
- **Te beoordelen.** Een batch in beoordeling met een open keuring is één zaak en telt één keer.
- **Meldingen (migratie 0310, vult D204 aan).** Een melding over open werk verdwijnt als het werk is gedaan en blijft tot die tijd staan, ook na 30 dagen. Dat geldt nu ook voor: in beoordeling, herbewerking, waarde buiten de grens (zolang de batch of het lot loopt en de waarde geldt) en een afgewezen recept (tot het opnieuw is ingediend). Niemand krijgt een melding van zijn eigen besluit of herbewerking. Oude afwijkingen staan bij Afwijkingen.
- **Tijden in Excel** zijn plaatselijke tijd, zoals op het scherm. In het genealogiebestand staat de exacte tijd (UTC) er als tekst naast. Lange codes staan in de laatste kolom.
- **Afwijkingen (#158A).** Keuze Alles, Proces of Product; de rechten zijn gelijk gebleven.

## D208 – Manufacturing Operations en Process Engineering volgens het voorbeeld (deel 5; 29 december 2026)

Akkoord van Geert op deel 4 en op deel 5 (29 december 2026). Deel 5 is gebouwd volgens D203. Geen migratie, geen andere bevoegdheden en geen andere werkregels.

- **Eén woord per stand** (`WORK_STATE` in `portaal/src/productie/direct-lot.ts`), voor batches en lots. Een batch die Kwaliteit beoordeelt heet "In beoordeling bij Kwaliteit", ook als het werk is uitgegeven. De stand in de database verandert niet.
- **Batchuitvoering** is een lijst; het adres `#/productie/uitvoering/<batch>` toont één batch met de stappen. Tijd en persoon per stap komen van de laatste registratie van die stap en alleen voor batches die de persoon al mocht zien.
- **Invoer om na te kijken** is de nieuwe naam van Invoer ter beoordeling. De regels voor wie wat mag afhandelen zijn gelijk gebleven.
- **Doorlooptijd per week** komt ook in hele minuten van de server. De oude velden in uren blijven bestaan (D18).
- **Recepten.** Eén pagina per revisie: `#/engineering/recepten/<revisie-ID>`. Onderdelen links, het gekozen onderdeel rechts; na opslaan blijft hetzelfde onderdeel staan. Een vrijgegeven recept staat in tabellen, een concept houdt per regel zijn formulier.
- **Controle vóór indienen** en de verschillen met de vorige revisie laden vanzelf. Een punt dat de vrijgave tegenhoudt, verhindert het indienen nog steeds niet; de vrijgave wel.
- **Receptbeoordelingen.** Eén pagina per ronde: `#/engineering/beoordelingen/<ronde-ID>`. Afgeronde rondes staan pas in de lijst na "Ook afgeronde tonen". Het ingangsmoment van een vrijgave kies je nu in plaatselijke tijd in plaats van UTC; de server krijgt nog steeds het exacte tijdstip.
- **Woorden.** Meting (parameter), rekenregel (schaalregel), middel (equipment), referentiehoeveelheid (referentieformule), samenvoegen (lotvorming), aantal batches (lotnorm). De namen in de database en de ISA-88-begrippen Master Recipe, Control Recipe en receptfase blijven.

## D209 – Maintenance, Beheer, startpagina en hulp volgens het voorbeeld (deel 6; 29 december 2026)

Deel 6 is gebouwd volgens D203. Akkoord van Geert op 29 december 2026; daarmee zijn alle zes delen akkoord. Migratie 0312. Geen andere bevoegdheden en geen andere werkregels.

- **Middelen en status** vervangt de aparte onderdelen Technische middelenstatus en Middelkaart: één lijst, wat aandacht vraagt bovenaan, en één pagina per middel waar je de status ook wijzigt. Het oude adres `#/maintenance/status` komt op de lijst uit. Wie alleen de middelen beheert en de status niet mag zien, krijgt de lijst zonder status.
- **Woorden.** Middel (functioneel middel), machine (fysieke asset), locatie (knooppunt), pc bij een middel (werkstationkoppeling), rechten per gebied en middel (scopemapping). De namen in de database en de ISA-95-niveaus blijven.
- **Capaciteit aanwijzen (166).** Bij het toevoegen van een waarde moet je zeggen of het de capaciteit is. Middelen zonder capaciteit staan bovenaan met een melding. De regel in de database is gelijk gebleven: niets wordt vanzelf aangewezen.
- **Formulier in een venster** (`formDialog` in `gedeeld/ui.ts`): sluit pas als het opslaan is gelukt; bij een weigering blijft staan wat is ingevuld, met de reden erbij.
- **Lange lijst** (`longList` in `portaal/src/long-list.ts`): schuift in haar eigen vak, zodat titel, knoppen en kolomkoppen in beeld blijven. Niet op een telefoon en niet op papier.
- **Startpagina.** Te doen staat links en zegt ook als er niets te doen is. Lukt een bron niet, dan staat erbij dat de lijst niet compleet is. De telling van nog uit te geven werk is het geplande werk van vandaag of eerder in vrijgegeven orders.
- **Hulp** kiest het blad op wat iemand mag, niet alleen op de oude rol. Nieuw: onderhoud, recepten en autorisatiebeheer. Dit vervangt niet de rolhandleidingen van fase 9 (D99).
- **Uitleg (29, 115).** De knop Uitleg begint op elke pagina van de portalen met wat je daar ziet en doet (`portaal/src/page-about.ts`); de begrippen staan eronder.
- **Server.** Een opgeruimde back-up verdwijnt uit de lijst (`onderhoud_log.removed_at`); de regel zelf blijft in de database. Alle testaccounts worden genoemd: `demo_account_names` heeft geen eigen vaste lijst meer.
- **Back-ups op de laptop (162).** De laatste 5 en daarnaast de nieuwste van elke dag van de laatste 7 dagen met een back-up. De server bewaarde al één per dag (`tools/rotatie.mjs`).
- **Verkeerd wachtwoord bij een bevestiging (132)** zegt overal "Het wachtwoord klopt niet. Er is niets vastgelegd."
- **Geannuleerd lot (85).** `planning_overview` geeft wie, wanneer en waarom mee; een extra veld (D18).
