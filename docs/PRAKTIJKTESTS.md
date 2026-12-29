# Praktijktests – wat de automatische tests niet bewijzen

> **Dit bestand:** welke tests met echte apparaten, echte pc's en het netwerk van de fabriek nodig zijn, hoe je ze doet en wanneer ze goed zijn (roadmap #33, poort B).
> **Uitkomsten:** leg per test de uitvoerder, datum, kandidaatversie/herkomst, uitkomst en afwijking vast in het bijbehorende acceptatiebewijs en de [acceptatiecriteria](mes/ACCEPTANCE-CRITERIA.md). Het oudere externe invulblad is geen verplichte actuele bewijsbron. Bestaande historische resultaten blijven behouden. Open afwijkingen horen in [ROADMAP.md](../ROADMAP.md).

Automatische tests volgen de [centrale teststrategie](project/TEST-STRATEGY.md); zij vervangen deze praktijkprotocollen niet. Scenario-ID's T1 en T2 hieronder zijn geen testniveaus T1–T4. Ze bewijzen niet dat een handscanner, een printer, een tv, een tablet, een echte Windows-pc of het netwerk in de fabriek werkt. Daarvoor zijn deze tests.

**Zo werk je:**
- Gebruik het voor deze praktijkronde expliciet vrijgegeven kandidaatpakket of de bijbehorende release (voor W46 geldt de afzonderlijke eindpoort) en **alleen fictieve gegevens**: de testdata van het pakket, of zelf verzonnen batches. Geen echte batchnummers, namen of meetwaarden.
- Doe een test, leg in het acceptatiebewijs vast wie, wanneer en met welke versie, en kies **Goed**, **Fout** of **Niet gedaan**. Bij Fout: wat je deed, wat je zag (een foto van het scherm helpt) en wat je had verwacht.
- Een test die niet kan (bijvoorbeeld omdat er nog geen server is) blijft op Niet gedaan, met de reden.
- **Poort B is gehaald** als elke test een uitkomst heeft en wat fout ging is opgelost of bewust geaccepteerd.

## L – Op de laptop

Fase-1 Windows-acceptatie W1–W8: zie [ACCEPTANCE-CRITERIA.md](mes/ACCEPTANCE-CRITERIA.md). Onderstaande bredere praktijkchecks blijven relevant voor de toekomstige pilot.

| Nr | Test | Hoe | Goed als |
| --- | --- | --- | --- |
| L1 | Eerste start | Zip uitpakken naar een vaste map buiten OneDrive (bijv. `C:\batch-gui`), `START.bat` dubbelklikken. | De browser opent op de startpagina; inloggen met `mes.operator` / `demo` lukt; binnen een minuut klaar. |
| L2 | Stoppen en weer starten | Een stap starten in het invoerscherm. Stoppen met Ctrl+C en **J**. Opnieuw `START.bat`. Daarna nog eens, nu door het zwarte venster te sluiten. | Beide keren start alles weer; de gestarte stap staat er nog. |
| L3 | Nieuwe versie | Nieuwe zip naar een nieuwe map, `data` en `instellingen.json` meekopiëren, starten (tools/pakket/README.md, "Nieuwe versie"). | Beheer → Server toont de nieuwe versie; de batches van daarvoor staan er nog. |
| L4 | Back-up terugzetten | Een batch starten, stoppen, `BACKUP TERUGZETTEN.bat`, de back-up van vóór die batch kiezen, starten. | De batch is weg; de rest staat er; de oude database staat nog in de map `data`. |
| L5 | Lege fabriek | Uitsluitend aparte fictieve testmap: LEGE FABRIEK.bat, drie persoonlijke bootstrapidentiteiten en afzonderlijke wachtwoorden. | Geen batches of testaccounts; System Administrator kan technisch accountbeheer uitvoeren, maar geen inhoudelijk beheer zonder afzonderlijke grant. |
| L6 | Hersteldiagnose | BEHEERDER HERSTELLEN.bat op bestaande fictieve administratie. | Oude noodsleutel geblokkeerd; diagnose wijzigt geen accounts; regulier herstel alleen via onafhankelijke bevestigingen. |
| L7 | Offline op de laptop | Invoerscherm open als `mes.operator`. Applicatie stoppen (Ctrl+C). Een stap afronden met waarden. Applicatie weer starten. | Tijdens het stoppen gaat de invoer door en toont de balk het aantal wachtende acties; na het starten zijn ze verstuurd, met de tijd van invoer (niet van versturen). |
| L8 | Accounts voor de pilot | Bij Beheer → Accounts een fictief persoonlijk account toevoegen met tijdelijk wachtwoord. Met dat account inloggen op het invoerscherm. | Geen Excel-import van accounts; bij de eerste inlog eerst een eigen wachtwoord; geen toegang zonder afzonderlijk toegekende MES-grants. |

## A – Apparaten

| Nr | Test | Hoe | Goed als |
| --- | --- | --- | --- |
| A1 | Handscanner | Een scanner die als toetsenbord werkt (USB). Etiketten printen (A2). In het invoerscherm, in een stap, buiten een invoerveld scannen: een batch die bezig is, een batch die klaarstaat, een lot in een lotstap, en een batch in stap 16. | Bezig: de stap opent. Klaar: de stap start ("gestart"). Stap 16: de batch wordt aangevinkt. Niet in deze stap: een duidelijke melding. Scannen in een invoerveld typt gewoon de tekst. Geen dubbele of halve scans. |
| A2 | Etiketprinter 100 × 50 mm | Planning → Etiketten, formaat etiketprinter, afdrukken via de browser (marges op Geen, schaal 100%). | Eén etiket per batch, niets afgesneden; de streepjescode scant (A1). |
| A3 | A4-vel 3 × 7 | Hetzelfde met een A4-vel etiketten. | De etiketten vallen binnen de vakjes, ook op de laatste rij. |
| A4 | Tv als wandscherm | Een pc of stick aan de tv, inloggen als `mes.display`, volledig scherm (F11). Laten staan van begin tot einde van een dienst. Ook eens met "Stappen kiezen". | Leesbaar vanaf 5 meter; ververst vanzelf; na een dag nog ingelogd; geen scrollbalken. |
| A5 | Tablet via het netwerk | Laptop open zetten voor het netwerk (tools/pakket/README.md, "Laten meekijken"). Op een tablet het adres van de laptop openen, inloggen, een stap invoeren. | Alles is met de vinger te bedienen; het toetsenbord dekt het actieve veld niet af. (Offline werkt hier niet: dat kan alleen via https, test S2.) |
| A6 | Telefoon staand en liggend (D64) | Op een telefoon (iPhone en Android) via het netwerk het invoerscherm openen, inloggen, een stap starten, invullen en afronden; daarna een portaal (Lotpaspoort, Afwijkingen, Planning → Batches plannen). Telefoon draaien. | Navigatie onderaan bereikbaar met de duim, niet achter de thuisbalk; Opslaan en Stap afronden blijven in beeld; het toetsenbord dekt het actieve veld niet af; tabellen zijn kaartjes; nergens opzij schuiven behalve bij Batchroute, Dagoverzicht, grafieken en het certificaat. Liggend: de balk scrolt weg, invoer blijft mogelijk. |
| A7 | Tablet staand en liggend (D64) | Op een tablet beide standen: invoerscherm en de vier portalen, ook het menu openen en sluiten. | Staand klapt het menu dicht achter de knop "Menu"; liggend staat het menu links. Niets valt buiten het scherm; alles met de vinger te bedienen. |

## V – Op de vloer met meerdere pc's

Vraagt minstens twee apparaten aan dezelfde laptop of server (A5, of later S2).

| Nr | Test | Hoe | Goed als |
| --- | --- | --- | --- |
| V1 | Twee pc's op dezelfde batch | Op twee pc's tegelijk dezelfde batch in dezelfde stap starten. Daarna op allebei dezelfde waarde invullen. | De tweede krijgt een duidelijke melding; er staat maar één start en één waarde. |
| V2 | Twee pc's op hetzelfde lot | Op twee pc's tegelijk een lot samenstellen met (deels) dezelfde batches. | Eén lot; de tweede pc krijgt een melding en geen batch zit in twee lots. |
| V3 | Offline bij het begin van een dienst | Verbinding van een pc los vóórdat de nieuwe ploeg inlogt. Inloggen proberen. Daarna: iemand die nog was ingelogd werkt door. | Nieuw inloggen lukt niet, met een duidelijke melding (D53). Wie al was ingelogd kan doorwerken. Afspreken wat de ploeg dan doet (papier, andere pc); dat wordt een punt voor de training (#74). |
| V4 | Lang offline | Een pc een hele dienst zonder verbinding, met meerdere stappen en een stilstand. Dan weer verbinden. | Alles komt aan, in de goede volgorde, met de tijd van invoer en de naam van wie het invoerde. |
| V5 | Persoonswissel met wachtrij | Offline invoeren als `mes.operator`, afmelden (de vraag over wachtende acties bevestigen), inloggen als `mes.supervisor` met verbinding. | Acties van de andere identiteit blijven bewaard voor gecontroleerde beoordeling; worden niet namens de vorige gebruiker verstuurd (D94/D101). |
| V6 | Lab-pc offline | Kwaliteit meet op de lab-pc zonder verbinding en geeft vrij. Daarna verbinden. | Meting en vrijgave komen aan; de batch gaat daarna pas door (D58). |
| V7 | Scherm vergeten | Een pc een nacht laten staan met het invoerscherm open en ingelogd. | De volgende ochtend vraagt hij om opnieuw in te loggen; er gaat geen invoer verloren. |
| V8 | Ploegwissel: stap overnemen | Operator A start een stap op PC-01 en meldt af. Operator B logt in op PC-02, kiest de stap bij Bezig ("Overnemen") en rondt af. Daarna hetzelfde, maar PC-01 is offline als A start; B start dezelfde batch op PC-02. | Eerste keer: "gestart door A, afgerond door B op PC-02". Tweede keer: bij het versturen van PC-01 een melding wie de stap al startte; de ploegleider ziet dat in de wachtrij. |
| V9 | Terugval op papier | Lege formulieren afdrukken (Nainvoeren (papier), Lege formulieren). Een paar stappen en een lot op papier bijhouden alsof de invoer stilligt, daarna als ploegleider nainvoeren. | Formulieren leesbaar en goed in te vullen op A4; alles staat daarna in het systeem met de tijden van het papier en "van papier". Hoe lang het nainvoeren duurde, noteren. |

## T – Tijd

| Nr | Test | Hoe | Goed als |
| --- | --- | --- | --- |
| T1 | Nachtploeg rond de klokwissel | Valt in de pilot: de zomertijd begint op **zondag 28 maart 2027** (02:00 wordt 03:00). Die nacht een stap starten vóór 02:00 en afronden na 03:00; de dag erop de ploegoverdracht en de doorlooptijden bekijken. | De bewerkingstijd is één uur korter dan de klok aan de muur lijkt te zeggen, en klopt; de batch hoort bij de goede ploeg en dag. |
| T2 | Pc met verkeerde klok | Op een pc de klok 10 minuten verzetten, offline een stap invoeren, verbinden. | De tijd van de stap is gecorrigeerd naar de servertijd (D43); niets staat in de toekomst. Klok daarna terugzetten. |

## S – Fabrieksserver (met IT, na #10)

Volgt [`docs/SERVER.md`](SERVER.md); eerst op een testmachine, dan op de echte server.

| Nr | Test | Hoe | Goed als |
| --- | --- | --- | --- |
| S1 | Installatie | Eerste installatie volgens SERVER.md, stap 1 tot en met 11, op een echte Windows Server. | `https://<servernaam>/gezondheid` geeft `ok`; Beheer → Server zonder waarschuwingen. |
| S2 | Offline op een fabrieks-pc via https | Op een fabrieks-pc het invoerscherm via https openen en inloggen. Netwerkkabel eruit, een stap invoeren, kabel erin. | Werkt zoals L7, maar nu op een pc in de hal. Ook na herstarten van de pc zonder netwerk opent het invoerscherm (de inlog zelf niet: V3). |
| S3 | Herstart van de server | De server herstarten (Windows-update nabootsen). | De service start vanzelf; de invoerschermen sturen hun wachtrij daarna door. |
| S4 | Back-up en hersteltest | Een dag wachten; Beheer → Server bekijken. Hersteltest met de hand draaien. | Elk uur een back-up, ook opgehaald door de NAS; de hersteltest staat erbij. |
| S5 | Update en terugdraaien | Update naar een nieuwere versie en daarna terugdraaien volgens SERVER.md. | Beide lukken binnen het afgesproken onderhoudsmoment; geen invoer verloren. |
| S6 | Herstel na een storing | Een back-up terugzetten volgens "Herstel na een storing". | De database staat op het moment van de back-up; invoer van de pc's daarna komt alsnog binnen. |
| S7 | Netwerk in de hal | Op elke pc in hal 1 de server openen; ook op de plek met het slechtste wifi. | Elke pc bereikt de server; bij wegvallen werkt de pc offline door (S2). |


## F1 – Operationele securityacceptatie

Uitsluitend geïsoleerde fictieve testomgeving; leg head/pakketversie, uitvoerders, datum en resultaat vast zonder credentials.

| Test | Goed als |
|---|---|
| F1.1 persoonlijke PostgreSQL-login en TLS | Vertrouwd certificaat werkt; verkeerde hostnaam/onvertrouwde CA en onbeveiligde verbinding geweigerd; geen eigenaarsecret beschikbaar aan securitypersoon. |
| F1.2 binding en privileges | Ongebonden login geweigerd; gebonden login alleen kanaalfuncties; geen directe tabelwrites of andere rollen. |
| F1.3 onafhankelijke aanvraag en besluit | Twee verschillende personen; zelftoekenning en fout wachtwoord geweigerd; exacte scope en audit zichtbaar. |
| F1.4 intrekking en vervanging | Oude binding en sessie niet bruikbaar; nieuwe login alleen na expliciete registratie. |
| F1.5 herstel | Securitykanaal na restore afgeschermd tot IT-reconciliatie; intrekkingen van na backup niet stilzwijgend ongedaan maken. |
| F1.6 kwalificatie en personeelskoppeling | Onafhankelijke bevestiging, bewijsreferentie, geldigheid, intrekking; onbevoegde acties geweigerd. |

D102/0094: goedgekeurde eenmalige initialisatie van bestaande persoonlijke identiteiten zonder MES-rechtenhistorie, via eigenaar en drie persoonlijke bevestigingen. Geen automatische legacy-grants; drie exact afgebakende grants, sessiegeneratie verhoogd, onveranderlijk bootstraprecord. Schone bootstrap blijft voorkeur voor fictieve pre-pilot. Gerichte DB- en toolregressies toegevoegd; uitvoeringsbewijs open.

F1.7: op een afzonderlijke gemigreerde fictieve database de eenmalige overgang uitvoeren, exact drie grants en ingetrokken oude sessies aantonen; herhaling weigeren.

## Fase 2 + 3 – Schermresolutie en Windows-schaling (D64/D111)

Uitsluitend fictieve gegevens en kandidaatpakket. Leg fysieke resolutie, Windows-schaling, browserzoom, werkelijke CSS-viewport (breedte/hoogte), pakketversie en resultaat vast. Test Full HD (1920 × 1080) en 4K UHD (3840 × 2160) bij 100%, 125%, 150% en 200% Windows-schaling voor zover de hardware beschikbaar is. Browserzoom eerst 100%; test afzonderlijk 200% browserzoom. Controleer navigatie, formulieren, tabellen, grafieken, focus, dialogen, werkstationbediening en wandscherm (F11, leesbaarheid op afgesproken kijkafstand). Geen onbedoelde horizontale overflow of afgesneden bediening; tekst en status herkenbaar; grafieken niet vervormd. Bewuste scrollvakken toegestaan. Ontbrekende hardware/schaalcombinatie expliciet als niet uitgevoerd registreren en aan opdrachtgever voorleggen; viewport-emulatie is geen fysiek Windows-bewijs. Geen uitgebreide displayfunctionaliteit vooruitbouwen: huidige D99-displaybeperking blijft gelden.


## D115 – Vast Windows-basisprotocol per fase
Gebruik het kandidaatpakket op exact de technisch geteste bron/tree, in een geïsoleerde fictieve administratie. Noteer pakketversie/commit, datum, apparaat, Windows-versie, browser, uitvoerder, resultaat en afwijkingen. Geen echte gegevens. Iedere fase: B01 start en persoonlijke aanmelding; B02 verwachte starttegels en menu, representatieve toegestane route; B03 representatieve toepasselijke registratie of veilige fictieve wijziging, opslaan en teruglezen; B04 afmelden, geen vorige identiteit; B05 stoppen/herstarten, eerder opgeslagen gegevens behouden. Hergebruik bewijs alleen voor aantoonbaar identieke kandidaatinhoud; afwijkingen afzonderlijk vastleggen.

Fasespecifiek: toets nieuwe/gewijzigde functies en relevante afhankelijkheden; niet automatisch alle historische handmatige tests opnieuw. Bij UI-wijzigingen: visuele leesbaarheid, focus, toetsenbord, dialogen, grafieken, relevante beschikbare schermformaten en schaling; fase 2+3 behoudt bovenstaande acht-formaten-/schalingsafspraken en MBR/MOC-praktijkacceptatie. Bij meldingswijzigingen: tijdens normaal gebruik een fictieve melding aanmaken en controleren dat de normale achtergrondverversing zichtbaar werkt, zonder kunstmatige klok. Bij relevante print/export: leesbaarheid van werkelijk afdrukbeeld en openen in beschikbaar Excel, naast automatische PDF-/bestandsinhoudscontrole. Bij ontbrekende apparatuur: niet uitgevoerd + reden; geen geslaagd oordeel op basis van emulatie. L/A/V/T/S/F1 blijven toepasselijk bij hun bestaande scope en pilotpoort. Geen handmatige vervanging van database-, API-, security- of integriteitsbewijzen. Geen publicatie vóór expliciete acceptatie.

## 140.3 – gecombineerd uitvoeringsblad fase 2 en 3

Aanvulling op B01–B05, D111, D115 en [acceptatiecriteria](mes/ACCEPTANCE-CRITERIA.md); geen vervanging van bestaande eisen. Windows-kandidaat: [build 45847472975](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45847472975) groen, buildcommit `ce71ca6534160798c9cb1948d08db097ccf80fdf`; bron exact `33b7a91fd6dcfd323148bd1505fb34c7bdc11f37` met bovenstaande tree. Artifact [MES-fase2-3-Windows-33b7a91](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/45847472975/artifacts/15130988657), ID 15130988657, vervalt 10 december 2026. ZIP-test, verplichte bestanden, SHA256-bestand en herkomstbestand geslaagd in build; fysieke uitvoering en lokale checksumcontrole nog open. Interne versie 0.63.0, schema 0129, uitsluitend fictief, geen release.

Noteer per controle ID, uitvoerder, datum, Windows-versie, browser, pakketcommit, resultaat (geslaagd / gefaald / niet uitgevoerd), afwijking en bewijsreferentie. Geen wachtwoorden, instellingen.json of echte gegevens delen. A: bestaande integrale CI bewijst DB-regels, migratiegelijkheid, API/security, berekeningen, back-up/herstel en Node 22/26; niet handmatig vervangen. B: fysiek Windows-bewijs. C: bestaande CI plus onderstaande praktijkcontrole.

| ID | Type | Uitvoering en verwacht resultaat |
| --- | --- | --- |
| W01 / B01 | B/C | Download artifact; pak buiten OneDrive in nieuwe map uit. Controleer ZIP-SHA256 tegen SHA256SUMS.txt en HERKOMST.txt; start START.bat, ingebouwde PostgreSQL en fictieve data, localhost bereikbaar. Log persoonlijk in, wijzig tijdelijk wachtwoord indien gevraagd; oud wachtwoord werkt niet meer. |
| W02 / B02 | C | Doorloop alle 14 testaccounts uit pakket-README. Vergelijk voor elk starttegels en menu; toegestane route werkt, onbevoegde directe route geweigerd. mes.quality heeft Kwaliteit en Production Execution; display beperkt; geen extra rechten toekennen. |
| W03 / B03–B04 | C | Operator PC-01: fictieve stap starten, waarde opslaan, afwijkende waarde signaleren, afronden; overstap tussen portalen en werkstation controleren. Afmelden vanuit invoer, andere gebruiker aanmelden; vorige identiteit niet zichtbaar, werkstationbehoud volgens bestaand gedrag. |
| W04 | C | Stop server tijdens open invoerscherm; registreer offline, controleer wachtrij, herstart en controleer éénmalige verwerking. Herhaal persoonswissel volgens V5: acties vorige identiteit blijven ter beoordeling, nooit verzonden namens andere gebruiker. |
| W05 / B05 | C | Stop en start pakket; opgeslagen registraties teruglezen, beheer/server en back-upstatus bekijken. Houd afzonderlijke fictieve map voor eventuele herstelproef. |
| W06 | C | Process Engineering: materiaalstamdata, Master Recipe/MBR-concept, procedurehiërarchie, stappen, parameters/formules, vereisten en lotregels bekijken en veilige fictieve revisie aanmaken; opslaan en teruglezen, historische versie ongewijzigd. |
| W07 | C | MOC op exacte revisie/ronde; drie onafhankelijke bevoegde domeinbeoordelingen volgens geldende matrix; zelfbeoordeling/onbevoegde actie geweigerd. Vrijgave en intrekking uitvoeren, status, audit en historische rondes controleren; vrijgegeven inhoud alleen-lezen. Geen rechten omzeilen. |
| W08 | C | Kwaliteit: fictieve meting, status, specificaties, regelkaart/trend (grenzen, legenda, historische zones), lotpaspoort en certificaat; bestaande bevoegdheden en blokkades blijven gelden. |
| W09 | C | Planning: fictieve dagplanning, lotvoorstellen en capaciteit; Manufacturing Operations: werkvoorraad, doorlooptijden en analyse; Beheer en display met eigen toegestane accounts. |
| W10 | B/C | Alle relevante portalen: B+ hoofdbalk, tegels, kaarten, formulieren, tabellen, dialogen, fout/lege toestanden, grafieken, contrast, toetsenbord en zichtbare focus; status niet alleen kleur. Volg volledige D64/D111-schaling hierboven inclusief 200% browserzoom en werkelijk beschikbare fysieke resoluties. |
| W11 | B/C | Afdrukvoorbeeld en werkelijke PDF/afdruk van certificaat, lotpaspoort en relevante formulieren; leesbaarheid, paginering, geen afsnijding. Exports in beschikbaar Excel openen en inhoud controleren; ontbrekende software of printer noteren. |
| W12 | C | Maak tijdens normaal gebruik met mes.operator in een afzonderlijke browsersessie een fictieve afwijkende meting buiten de grens aan; ontvang als mes.quality.approver met Meldingen-menu. Controleer normale 60s achtergrondverversing zonder handmatig herladen of kunstmatige klok; teller, toast, Gelezen en behoud onder Alle. mes.quality (technician) is geen geschikte ontvanger voor deze test. |

L/A/V/T/S/F1 blijven gelden waar toepasselijk volgens bestaande scope; ontbrekende fysieke apparatuur of organisatievoorwaarden expliciet niet uitgevoerd, met reden en beoordeling door opdrachtgever. Geen vrijgave bij onbeoordeelde afwijkingen. Werkpakket 140.4 uitsluitend na expliciete praktijkacceptatie en afzonderlijke releasetoestemming.


Uitkomsten W01–W12 op 27 november 2026: [acceptatiebewijs 140.3](mes/ACCEPTANCE-CRITERIA.md). Beperkingen en oorspronkelijke mislukte W12-test behouden; geen formeel akkoord.

## Fasen 4–6 – vergelijking met de referentieset (#151, D132)

Maak in het laptoppakket zelf een product-, recept- en orderketen met eigen codes (bijvoorbeeld WIN-RECEPT en een order met externe referentie WIN-ORDER) volgens de handleidingen, en leg die naast de referentieset REF- (REF-RECEPT, REF-ORDER, mengers REF-MIX-1/2). Vergelijk met `cd api && npx tsx ../tools/testdata/vergelijk.ts <eigenaar-url> REF-RECEPT WIN-RECEPT REF-ORDER WIN-ORDER`. Moet overeenkomen: receptfasen en gekoppelde stappen (bij dezelfde route), procesgrenzen, instructie met bevestigingsplicht, middelen- en personeelsvereiste, lotnorm, beoordeling door drie domeinen, orderstatus, work request, job orders met middel, uitvoerder, batchnummer en Control Recipe per batch, lotstatus en aantal batches in het lot. Namen (wie vrijgaf) mogen verschillen. Noteer afwijkingen met reden.

## Gecombineerd Windows-uitvoeringsblad fasen 4–6 (D119, D115)

Kandidaatbron: `1594e4a7df73f0e2fd3b0353dee710d09f2ba217`, schema 0186, uitsluitend fictief. Gebruik het afzonderlijke kandidaatartifact, niet de officiële release 0.64.0. Controleer HERKOMST.txt en SHA256SUMS.txt. Uitkomsten nog open. Registreer per ID uitvoerder, datum, Windows-versie, browser, pakketcommit, resultaat, afwijking en bewijs. B01–B05 zijn hieronder geïntegreerd. L/A/V/T/S/F1 blijven gelden waar toepasselijk; ontbrekende apparatuur expliciet registreren.

| ID | Rol / uitvoering | Verwacht resultaat |
|---|---|---|
| W46-01 | Installatie in nieuwe map buiten OneDrive; SHA256 controleren; START.bat, Beheer → Server, persoonlijke login; REF-RECEPT en REF-ORDER zoeken. | Herkomst klopt, schema 0186, fictieve dataset beschikbaar; oude PoC-accounts geweigerd. |
| W46-02 | Process Engineer: volg de handleiding, maak eigen WIN-product, route en recept op basis van REF; eenheden, materialen, procedure, velden, formule, instructies, middelen en lotnorm. | Opslaan en teruglezen; verplichte ontbrekende koppeling blokkeert vrijgave; historische revisie ongewijzigd. |
| W46-03 | Maintenance Technician: volg handleiding; middelen, capaciteit, technische status en stilstand; blokkeer een afzonderlijk fictief middel. | Middel en capaciteit zichtbaar; blokkade verhindert toepasselijke vrijgave/start; herstel met reden zichtbaar. |
| W46-04 | Engineer en drie bevoegde domeinbeoordelaars: MOC, indiening, beoordeling, afwijzing/herindiening en vrijgave; probeer onbevoegde actie. | Onafhankelijke besluiten op exacte revisie, persoonlijke audit; vrijgegeven inhoud alleen-lezen. |
| W46-05 | Planner: maak WIN-ORDER, work request en job orders met dezelfde lotnorm als REF, middelen, uitvoerder, tijd en hoeveelheid; probeer ontbrekende/ontoereikende bezetting. | Voorcontrole verklaart blokkades; complexe schaalberekening herleidbaar; nog geen batchnummer; Weekplanning maakt geen nieuwe batches. |
| W46-06 | Ploegleider: controleer en geef meerdere batches vrij; apart scenario voor fout wachtwoord, spoed met reden, intrekken/hervrijgeven door bevoegde rol en annuleren. | Per batch uniek nummer en Control Recipe; hervrijgave behoudt nummer, nieuwe revisie; onbevoegde acties geweigerd. |
| W46-07 | Operator: start vrijgegeven batch, controleer instructies, middelen, receptwaarden; probeer afronden zonder bevestiging, registreer afwijking, rond af; herhaal persoonswissel. | Geldende revisie en grenzen zichtbaar; bevestiging verplicht; audit op werkelijke identiteit; geen ongeplande batchstart. |
| W46-08 | Ploegleider en beoordelaar: hold en vrijgave, uitvoeringskeuze, instructiewijziging en gecontroleerde wijziging na start volgens bevoegdheden; gebruik aparte scenariojobs. | Nieuwe revisie waar toegestaan; uitgevoerde onderdelen en Master Recipe onveranderd; hold blokkeert volgende start. |
| W46-09 | Operator: laad werkpakket, onderbreek lokale serververbinding, registreer en bevestig offline, herstel; afzonderlijk offline conflict en persoonswissel. | Eén verwerking met oorspronkelijke identiteit/tijd; geweigerde actie als zaak, andere bevoegde persoon handelt af; geen stil verlies. Echte fabrieksnetwerkproef afzonderlijk registreren. |
| W46-10 | Voltooi WIN-keten, vorm lot uit work request; aparte afwijkende lotnorm met reden en bevoegde goedkeuring, waar mogelijk gemengde receptrevisies in één lot. | Lot-Control Recipe, samenstelling en revisies zichtbaar; dubbele of onvoltooide batches geweigerd. |
| W46-11 | Kwaliteitsmedewerker en beoordelaar: keuring, afwijking, herbewerkingsopdracht, lotpaspoort, certificaat en regelkaart; vergelijk REF. | Bevoegdheden, procesgrenzen, traceerbaarheid en historie kloppen; PDF/Excel indien beschikbaar. |
| W46-12 | Manager, analist, beheer, display: werkvoorraad, trends, stilstand, meldingen, autorisaties en relevante schermformaten; fase 4: catalogus, conversies en revisies controleren. | Juiste tegels/routes, geen onbevoegde toegang; leesbare schermen; pilotrapportage blijft geblokkeerd. |
| W46-13 | Afmelden/herstarten; teruglezen, back-up en herstel in aparte fictieve map; REF/WIN vergelijken via schermen. | Gegevens blijven behouden; vergelijkingskenmerken uit voorgaande sectie vastgelegd, verschillen verklaard; geen credentials delen. |
| W46-14 | DOC6: vier handleidingen per rol stap voor stap beoordelen; afwijkingen, screenshots zonder gevoelige gegevens en beschikbare fysieke apparatuur registreren. | Iedere stap beoordeeld; geen gevalideerde versie/PDF/geïntegreerde hulp claimen vóór verwerking van bevindingen. |

### Aanvulling hertest fase 6.1 (D149–D153, 7 december 2026)

Nieuw sinds de vorige kandidaat; toets naast W46-01–14 met hetzelfde registratievoorschrift. Kandidaatbron en schema (0256) staan in HERKOMST.txt van het nieuwe kandidaatartifact.

| ID | Rol / uitvoering | Verwacht resultaat |
|---|---|---|
| W61-01 | Process Engineer: kies bij een vrijgegeven recept **Kopiëren als nieuwe revisie**, daarna bij een ander recept **Kopiëren als nieuw recept** met een eigen code (D152). | Beide kopieën zijn concept met alle inhoud, ook lotvorming, lotgrenzen en lotmaterialen; "Kopie van … revisie …" zichtbaar; geen besluiten of vrijgave overgenomen; bron ongewijzigd. |
| W61-02 | Process Engineer: in een concept een vereiste weghalen of leeg laten en **Vrijgavecontrole** openen (D153). | Elke blokkade in gewone woorden met "Onderdeel: …"; code en ID alleen onder Technische gegevens; "Naar het onderdeel" opent de juiste plek. |
| W61-03 | Beoordelaars: open een dossier in Receptbeoordelingen, ook een historische ronde (D153). | Status bovenaan met namen en leesbare tijden; beoordelingsmatrix en besluitenhistorie; Vastgezette receptinhoud per onderdeel uitklapbaar; geen interne ID's buiten Technische gegevens. Ook op tablet-/telefoonbreedte leesbaar. |
| W61-04 | Operator: grondstofinvoer in een receptstap met "Recept: …" (D149). | Recepthoeveelheid zichtbaar; hoeveelheid verplicht; grondstof buiten het recept geweigerd met duidelijke melding. |
| W61-05 | Operator: start lotstap PS18 (verpakken) en kies bij **Middelen** een verpakkingslijn V-01–V-03; probeer eerst afronden zonder keuze (D151). | Zonder gekozen middel geen afronding; keuze blijft bewaard; lotgewicht in PS18 schaalt op de lotweging uit PS16, vastgezet bij de start. |
| W61-06 | Ploegleider/operator: lot van PRD-B door PS17 en daarna PS17-NA; let op "(2e)" (D151). | Tweede keer heet "PS17 (2e)" en volgt automatisch; volgorde volgens recept; geen dubbele registratie op dezelfde toepassing. |
| W61-07 | Process Engineer: Lotmaterialen bij een lotrecept (bijvoorbeeld HS-C-LOT, GS-B-LOT) bekijken en wijzigen in een concept (D151). | Grondslag vast, per aantal batches of naar gemeten massa; ontbrekende of ongeldige instelling blokkeert vrijgave. |
| W61-08 | Elke rol: lok een bevestiging, een informatiemelding en een fout uit (bijvoorbeeld fout wachtwoord bij een besluit) (D153). | Sluitknop werkt met muis en toetsenbord; melding blijft staan zolang de muis erop staat; daarna verdwijnt hij na ongeveer 5 / 10 / 15 s. |
| W61-09 | Operator en ploegleider: **Hulp** openen (invoerscherm: Hulp in de bovenbalk; portaal: Hulp linksonder) en afdrukken. | Operator ziet receptmaat, Middelen en "(2e)"; ploegleider "(2e)"; elk blad op één A4. |

### Aanvulling hertest fase 6.1, ronde 2 (D164–D174, 22 december 2026)

Nieuw sinds de kandidaat van W61. Toets naast W46-01–14 en W61-01–09, met hetzelfde registratievoorschrift. Kandidaatbron en schema (0286) staan in HERKOMST.txt van het artifact `MES-Windows-fase6-1-hertest-0286`. Begin met een upgrade: bestaande map `data` en `instellingen.json` uit de vorige kandidaat meenemen (L3), niet opnieuw beginnen. "Zonder verbinding" betekent hier: netwerkkabel los of wifi uit op de pc met het invoerscherm, terwijl de server blijft draaien.

| ID | Rol / uitvoering | Verwacht resultaat |
|---|---|---|
| W62-01 | Beheer: na de upgrade Beheer → Server openen; daarna een batch en een lot uit de vorige ronde opzoeken. | Nieuwe versie en schema 0286 zichtbaar; eerdere fictieve gegevens zijn er nog. |
| W62-02 | Operator, zonder verbinding: een meting invoeren die de server zal weigeren (bijvoorbeeld op een al afgeronde stap), verbinding herstellen, daarna als ploegleider **Invoer ter beoordeling** openen (D164). | De regel wordt rood op de pc; bij de ploegleider staat één zaak met de ingevoerde velden; na Afhandelen of Afwijzen verdwijnt de rode regel van de pc. |
| W62-03 | Operator: zonder verbinding een middel kiezen; daarna met verbinding een middel dat bezet is; ploegleider gebruikt de uitzondering (D165/D166). | Zonder verbinding: duidelijke melding dat het alleen met verbinding kan; bezet middel geweigerd met reden; uitzondering van de ploegleider werkt met wachtwoord en reden. |
| W62-04 | Operator A voert zonder verbinding iets in en logt uit; operator B logt in op dezelfde pc; ploegleider stuurt de achtergebleven invoer van A door (D167/D170). | B ziet geen inhoud van A; de ploegleider kan die invoer met reden naar Invoer ter beoordeling sturen; daar staat hij onder de naam van A. |
| W62-05 | Operator: zonder verbinding een start invoeren die de server bij het versturen weigert; daarna met verbinding **Opnieuw starten** (D171). | De geweigerde start blijft zichtbaar als geweigerd; opnieuw starten geeft één nieuwe registratie, geen dubbele. |
| W62-06 | Operator in een lotstap (PS18), zonder verbinding: **Werk klaar** en een verpakkingslijn melden; met verbinding daarna als ploegleider beoordelen (D172/D173). | De melding komt als zaak bij de ploegleider; Akkoord legt het middel vast op het gemelde moment; was de lijn toen geblokkeerd, dan weigert Akkoord met die reden. |
| W62-07 | Operator, zonder verbinding: een stap **Afronden**; daarna de verbinding herstellen terwijl het scherm openstaat. | De stap is één keer afgerond; geen rode regel en geen zaak bij de ploegleider. |
| W62-08 | Twee tabbladen met het invoerscherm open; daarna in één tabblad op F5 drukken na de upgrade (#174). Herhaal met een tabblad uit de vorige versie als dat nog open staat. | Een tabblad met een oudere versie toont "Nieuwe versie: herlaad dit scherm" en verstuurt niets; na herladen werkt het weer. Tabbladen van vóór deze versie kennen de melding nog niet: herlaad die zelf. |
| W62-09 | Ploegleider: een zaak van een collega afhandelen terwijl die collega is uitgelogd; daarna als Kwaliteit een keuringsbesluit nemen op die registratie (#177). | Na afhandelen houdt de invoer van de collega het besluit niet meer tegen; staat de zaak nog open, dan zegt de melding dat de invoer bij de ploegleider ligt. |

Niet fysiek te testen zonder hulpmiddelen en daarom alleen in de geautomatiseerde tests: een volle schijf of half werkende opslag (#171, #172, #175, #176) een onleesbaar antwoord van een tussenstation (#173), en een afronding waarvan het antwoord onderweg verloren gaat (#180).

### W66 – Hertest op Windows: de nieuwe schermen (schema 0312)

Controleert wat bij W64 en W65 fout ging of niet kon, en wat er sindsdien nieuw is. Reken op anderhalf uur; je mag tussen de delen stoppen. Alleen fictieve gegevens. Elk wachtwoord is `demo`. De stappen zijn op 29 december 2026 vooraf doorlopen met Chrome op het Linux-pakket van dezelfde bron, behalve waar "alleen op jouw laptop" staat.

**Klaarzetten**

1. Sluit een oudere testversie, als die nog draait. Bewaar de oude map: die gebruik je bij W66-24.
2. Pak `batch-gui-laptop-0.64.0-windows.zip` uit naar een **nieuwe** korte map, bijvoorbeeld `C:\MES66`. Niet in OneDrive.
3. Dubbelklik op `START.bat`. Er opent een zwart venster en daarna de browser.
4. **Pc A** is een **nieuw Chrome-profiel** (rechtsboven op je profielfoto, Toevoegen). Dat is nodig: in je gewone profiel kan nog invoer van de vorige test staan. **Pc B** is een incognitovenster (Ctrl+Shift+N). Ga in beide naar `http://localhost:3000/invoer/` en kies in A PC-01 en in B PC-02.

**Goed om te weten**

- **Zonder verbinding** maak je zo: sluit het zwarte venster en wacht tot linksboven "Geen verbinding" staat (tot een halve minuut). Weer verbinden: `START.bat`, en wacht op "Verbonden". Het extra tabblad dat opent, mag dicht.
- Laat venster B open tot je klaar bent met een test. Sluit je het, dan is niet-verstuurde invoer van B weg.
- "Portaal als …" betekent: afmelden, op de startpagina inloggen met die naam en het portaal kiezen.
- Doe de tests op volgorde. Staat een genoemde batch er niet, kies dan een andere bij dezelfde stap en noteer dat.
- Noteer per test **Goed**, **Fout** of **Niet gedaan**. Bij Fout: wat je deed, wat je zag en een foto van het scherm.
- Achter het nummer staat tussen haakjes de oude test die je hiermee overdoet.

**Deel 1: invoerscherm**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W66-01 Start | Portaal als `mes.system`: Beheer → Server. Klap onderaan Technische gegevens open. | Versie 0.64.0 en schemaversie 312. Er zijn 21 testaccounts. |
| W66-02 Eén scherm (W65-11) | Pc A, `mes.operator`: stap 1, **Start** bij B-2026-0543. | Instructie, metingen, grondstof en de knoppen onderaan staan samen in beeld, zonder scrollen. Onderaan staat wat je nog moet doen. |
| W66-03 Stilstand | Ga terug naar stap 1. **Stilstand melden**, eerst zonder oorzaak, dan met Schoonmaken. Klik daarna bij B-2026-0544 op **Stilstand beëindigen en starten**. | Zonder oorzaak kun je niet verder. Tijdens de stilstand staat nergens een gewone startknop. De ene knop beëindigt de stilstand en start de batch. |
| W66-04 Verversen zonder verbinding (W64-16) | Pc A, stap 1: verbreek de verbinding en druk op F5. | "Geen verbinding" is goed leesbaar: donkere letters op geel. De lijst met lopende batches staat er nog. Bij de stap staat geen stilstand die er niet is. |
| W66-05 Start geweigerd (W64-16) | Open op B stap 1 als `mes.operator.b`. Verbreek de verbinding. Klik eerst op B op **Start** bij B-2026-0552 en daarna op A ook. Verbind weer. | Op één van de twee staat "Start geweigerd: B-2026-0552" met wie er al bezig is. Bovenin staat geel "1 ter beoordeling". |
| W66-06 Opruimen (W64-16) | Portaal als `mes.supervisor`: Manufacturing Operations → Invoer om na te kijken. **Afwijzen** bij de start van B-2026-0552, met reden en wachtwoord. Kijk op de geweigerde pc bij Verzenden. | Binnen een halve minuut verdwijnt het geel. De regel staat bij Afgehandeld, zonder opvallende kleur. |
| W66-07 Hulp en uitleg (W65-15) | Pc A: open **Hulp** en, bij stap 1, **Uitleg**. Doe het ook zonder verbinding. | De knoppen in de hulp bestaan echt en staan waar de hulp zegt. Je begrijpt de tekst zonder navraag. |

**Deel 2: planning**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W66-08 Te volle dag (W65-09) | Portaal als `mes.planner`: Planning → Weekplanning, dag van vandaag. | Je ziet waarom de dag te vol is: welke stap, welke producten en hoeveel elk vraagt. Er staat ook welke batches nog niet meetellen en waarom. |
| W66-09 Blokkade | Portaal als `mes.maintenance`: Maintenance → Middelen en status, klik op M-05, **Status wijzigen** naar Geblokkeerd. Dan als `mes.supervisor`: Planning → Productieorders en werkuitgifte, zoek JO-2026-0553, vink hem aan en kies **Gekozen batches controleren**. Zet M-05 daarna weer op Beschikbaar. | De controle noemt M-05 en zegt dat het geblokkeerd is. |
| W66-10 Uitgeven en intrekken | Als `mes.supervisor`: controleer JO-2026-0553 opnieuw en geef hem uit. Klik bij die regel op **Meer**. Zoek dan PO-2026-0041 en kies bij B-2026-0545 **Meer → Uitgifte intrekken**. | De batch krijgt een nummer. Na het intrekken staat er "Ingetrokken" en dat hij opnieuw moet worden uitgegeven. Handelingen die je zelden gebruikt, zitten onder Meer. |

**Deel 3: kwaliteit**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W66-11 Herbewerking (W64-21) | Portaal als `mes.quality.approver`: Kwaliteit → Te beoordelen, open B-2026-0539. Klik **Herbewerken** en daarna **Terug**. | Je ziet in één oogopslag waarom de batch wacht, wat er afwijkt en dat er al een herbewerking loopt. De drie besluiten hebben duidelijke woorden. |
| W66-12 Wachttijd en melding | Zelfde gebruiker: Kwaliteit → Wachttijd keuringen, **Wijzigen** bij PRD-A. Maak er 2 uur van. Kijk daarna als `mes.quality` bij Meldingen. | De nieuwe tijd staat er. `mes.quality` heeft een melding over L-2026-0134, dat op een meting wacht. Die melding kan nog "meer dan 1 uur" zeggen: ze is gemaakt vóór je de tijd wijzigde. |
| W66-13 Meten en vrijgeven | Pc B als `mes.quality`: stap 18, L-2026-0134, **Meten**, vochtgehalte 3,2, opslaan. Dan als `mes.quality.approver`: **Beoordelen**, **Vrijgeven** en bevestigen met je wachtwoord. | Bovenaan staat steeds wie aan de beurt is. Na de meting is de melding van W66-12 weg. |
| W66-14 Regelkaart (W65-19) | Portaal als `mes.quality`: Kwaliteit → Afwijkingen, klik bij B-2026-0539 op de meting. Wissel bij Weergave. | De kaart opent op dit product en deze batch, met een blauwe cirkel om de meting. Cijfers en grafiek staan bovenaan. Je begrijpt de grafiek. |
| W66-15 Lotpaspoort | Kwaliteit → Lotpaspoort, L-2026-0131. | Product en stand staan bovenaan. "Waar bestaat dit lot uit?" laat per batch het recept en de grondstoffen zien. |
| W66-16 Afdrukken (W64-22), alleen op jouw laptop | Druk dit lotpaspoort af, het liefst op papier. | Rechts valt niets weg. De kolomkoppen staan op elke bladzijde. |
| W66-17 Excel | Kwaliteit → Afwijkingen, **Naar Excel**. Open het bestand. | De tijden zijn gelijk aan die op het scherm (eerst scheelde het een uur). |

**Deel 4: productie, recepten, onderhoud en beheer**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W66-18 Batchuitvoering (W64-18) | Portaal als `mes.supervisor`: Manufacturing Operations → Batchuitvoering. Klik op B-2026-0541. | Wat aandacht vraagt, staat bovenaan met de reden. Uitklappers zien er overal hetzelfde uit, net als datums en tijden. |
| W66-19 Recept | Portaal als `mes.engineer`: Process Engineering → Master Recipes, revisie 2 van MR-PRD-B. | Alles laadt vanzelf. Je ziet wie het recept afwees, waarom, en waar je het opnieuw indient. |
| W66-20 Onderhoud en handleiding (W65-27) | Portaal als `mes.maintenance`: volg stap 4 en 5 uit `HANDLEIDING-onderhoud.md`. Voeg bij V-01 de eigenschap Capaciteit toe, 500 kg. Zet daarna een middel op geblokkeerd en weer terug. | De woorden in de handleiding zijn die op het scherm. Het venster vraagt of de waarde de capaciteit is. |
| W66-21 Startpagina (W65-24) | Log in als `mes.supervisor`, `mes.maintenance` en `mes.security.b`. | Te doen laat zien wat op die persoon wacht, of zegt dat er niets is. `mes.security.b` begrijpt waar hij rechten geeft. |
| W66-22 Rustig en gelijk | Kijk terug op alle schermen van deze test. | Dezelfde balk bovenaan en dezelfde knoppen. Geen gekleurde randen zonder betekenis. De meeste schermen passen zonder scrollen. Noteer welk scherm nog onrustig is. |

**Deel 5: alleen op jouw laptop**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W66-23 Back-up terugzetten | Portaal als `mes.maintenance`: zet M-06 op Geblokkeerd. Stop de applicatie, dubbelklik op `BACKUP TERUGZETTEN.bat` en kies de nieuwste back-up (nummer 1). De applicatie start daarna vanzelf. | M-06 is weer Beschikbaar. De rest staat er nog. |
| W66-24 Bijwerken | Stop de applicatie. Pak de zip nog eens uit, naar een derde map. Kopieer daarheen `data` en `instellingen.json` uit de map van de vorige test. Start die. | Het zwarte venster meldt een back-up en "bijgewerkt van versie 305 naar 312". Je eerdere batches staan er nog. |
| W66-25 Handscanner (W64-24) | Als je er een hebt: open stap 1 en scan het etiket van een batch die daar bezig is. | De batch opent vanzelf. |
| W66-26 Tweede apparaat (W64-25) | Alleen als IT het goedvindt. Zie "Laten meekijken vanaf een tablet of andere pc" in het README.md van het pakket. | De portalen werken op het andere apparaat. Het invoerscherm zegt daar dat het niets verstuurt; dat klopt. |

**Bekend, hoeft niet gemeld:** Diensten en ploegen, Stilstand, Doorlooptijden en de pagina van één batch in de uitvoering passen niet helemaal op één scherm. Op het invoerscherm legt Uitleg alleen begrippen uit. Bij de zaak van B-2026-0547 staat een oude datum; dat komt door de testgegevens. Wijzigen van de opbouw van regelkaarten volgt in fase 7.

<!-- einde W66 -->

De vergelijkingshulp `vergelijk.ts` vereist een ontwikkelomgeving met broncode en databaseverbinding; het zelfstandige laptoppakket bevat die niet. Vergelijk daarom tijdens de Windows-test via de schermen; eventuele technische vergelijking alleen in een afzonderlijke gecontroleerde fictieve omgeving. Geen database-eigenaarcredentials delen. Fysieke scanner, wandscherm, 4K en fabrieksnetwerk die ontbreken blijven niet uitgevoerd. Geen functionele acceptatie, release of pilotvrijgave zonder expliciet besluit.

### W46-01 eerste poging (30 november 2026)
Download geslaagd; uitpakken via Verkenner faalde met 0x80010135 (pad te lang), vervolgens Windows tar met onleesbare bestandsnamen en ongeldige koppelingen in server/node_modules/.bin (pino, safe-regex2, mime, yaml, semver). Start en databasecontrole niet uitgevoerd. Kandidatenbuild 46431688780 / artifact 15385380447 niet gebruiken. Herstel: geen Linux npm-binlinks in Windows-pakket, Windows ZIP-padcontrole en fysieke uitpakcontrole op GitHub Windows-runner; nieuwe kandidaat en nieuwe checksum vereist. Applicatiebasis blijft 1594e4a; pakketbouw wijzigt. Hertest open.

Hertest CI 46435897809: build en checksum groen; Windows tar geeft nog twee onleesbare bestandsnamen, geen eerdere .bin-fouten. Runtimecontrole niet bereikt. Tweede correctie: Windows-ZIP via Python zipfile met expliciete UTF-8-vlag voor niet-ASCII-namen, controle van die vlag en tar-lijstcontrole. Oorzaak van de resterende namen nog niet definitief bewezen; hertest vereist.

Hertest 46436487920: Windows tar faalt reeds bij de lijst van ZIP-namen. Buildlog toont precies twee niet-ASCII-paden: `@fastify/send/test/fixtures/snow ☃` en het onderliggende `index.html`; UTF-8-vlag correct maar niet afdoende voor Windows tar. Gerichte uitsluiting van uitsluitend deze upstream testfixture uit Windows-distributie, geen verwijdering van runtimecode. ZIP- en Windows-uitpakcontroles blijven ongewijzigd; resultaat nog open.

### Ronde 1 onderbroken — 1 december 2026

Opdrachtgever besluit fase 6.1 – Integrale stabilisatie en praktijkoptimalisatie in te voegen. W46-01 geslaagd op artifact 15387283072 (build 46436854716), W46-02 configuratie doorlopen onder voorbehoud, W46-03 geblokkeerd door ontbrekende demoautorisaties; W46-04–14 niet uitgevoerd. Voortgang 14,3% is een gelijkgewogen indicatie van doorlopen blokken, geen acceptatie. Alle 14 bevindingen en oorspronkelijke bewijsregistraties in [PR #18](https://github.com/Gertjun/Manufacturing-Execution-System/pull/18). Werkpakketmapping in ROADMAP fase 6.1. Uitgestelde controles blijven open, inclusief numerieke schaling, conversies, uitvoeringskeuzes, veldmutaties, materiaalafhankelijkheden en servervalidatie. WIN-RECEPT en WIN-SCALE blijven concept. Nieuwe kandidaat moet bestaande fictieve database vanaf 0186 upgraden zonder gegevensverlies, inclusief gecontroleerd herstel demoautorisaties. Bewaar data en instellingen.json uitsluitend na volledige stop en lokaal beveiligd; geen credentials delen. De voorwaarden voor hervatting staan hieronder. Formele acceptatie, merge, release en fase 7 blijven open.


### Ronde 2 — hervatting na technische afronding (2 december 2026)

W46 blijft onderbroken tot fase 6.1 volledig technisch is afgerond, inclusief UX en geslaagde integrale CI. Vóór hervatting is een definitief kandidaatpakket vereist met een gecontroleerde upgrade van de bestaande fictieve database vanaf schema 0186 zonder reset. Zie de [eindpoort in WORKFLOW.md](project/WORKFLOW.md#eindpoort) en de [faseplanning](../ROADMAP.md#fase-61--integrale-stabilisatie-en-praktijkoptimalisatie).

Verifieer vóór installatie de definitieve pakketbron, het artifact, de SHA-256 en het testbewijs. Stop de installatie volledig, bewaar de originele pakketmap en kopieer `Data` en `instellingen.json` naar de kandidaat. Het expliciete W46-demoherstel geldt uitsluitend voor de bestaande fictieve database op 0186 vóór de upgrade. Als herstel nodig is, voer dat uit vóór de eerste normale start. Laat `--opnieuw` weg. Stop bij afwijkende grants, afwijkende identiteiten of een herstelweigering en leg de diagnose vast.

Controleer na herstel en upgrade de versie, het schema, de persoonlijke aanmelding, de WIN-objecten en de historie. Hertest daarna W46-01/02 waar geraakt, hervat W46-03 en werk de overige open blokken af. Leg eventueel uitgestelde controles vast als open. De nieuwe kandidaat en de fysieke acceptatie blijven open.
