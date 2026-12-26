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
| V8 | Ploegwissel: stap overnemen | Operator A start een stap op PC-01 en meldt af. Operator B logt in op PC-02, kiest de stap bij Bezig ("Verder invullen") en rondt af. Daarna hetzelfde, maar PC-01 is offline als A start; B start dezelfde batch op PC-02. | Eerste keer: "gestart door A, afgerond door B op PC-02". Tweede keer: bij het versturen van PC-01 een melding wie de stap al startte; de ploegleider ziet dat in de wachtrij. |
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

### W64 – Testlijst voor één Windows-laptop (schema 0305, hele fase 6.1)

Vervangt W63, die niet is uitgevoerd. Reken op anderhalf uur; je mag tussen de tests stoppen. Alleen fictieve gegevens. Elk wachtwoord is `demo`. W64-01 tot en met W64-14 zijn op 26 december 2026 vooraf doorlopen met Chrome op het Linux-pakket van dezelfde bron. Op Windows is dat nog niet gebeurd; dat doet deze lijst.

**Klaarzetten**

1. Sluit een oudere testversie, als die nog draait. Bewaar de oude map.
2. Pak de zip `batch-gui-laptop-0.64.0-windows.zip` uit naar een **nieuwe** korte map, bijvoorbeeld `C:\MES64`. Niet in OneDrive.
3. Dubbelklik op `START.bat`. Er opent een zwart venster en daarna de browser.
4. Maak twee "pc's" op je laptop. **Pc A** is je gewone browservenster. **Pc B** is een InPrivate-venster (Edge) of incognitovenster (Chrome): Ctrl+Shift+N. Ga in beide naar `http://localhost:3000/invoer/`, kies in A PC-01 en in B PC-02.

**Goed om te weten**

- **Zonder verbinding** maak je zo: sluit het zwarte venster en wacht tot bovenin "Geen verbinding" staat (tot een halve minuut). Weer verbinden: `START.bat`, en wacht op "Verbonden". Er opent dan een extra tabblad; dat mag dicht. Wifi uitzetten heeft op één laptop geen effect.
- Laat venster B open staan tot je klaar bent met een test. Sluit je het, dan is niet-verstuurde invoer van B weg. Dat hoort bij een privévenster.
- Inloggen als iemand anders doe je met **Afmelden**. Je komt dan op de startpagina; het invoerscherm open je daar met **Production Execution**.
- Doe de tests op volgorde: ze gebruiken elkaars batches. Staat een genoemde batch er niet, kies dan een andere bij dezelfde stap en noteer dat.
- Noteer per test **Goed**, **Fout** of **Niet gedaan**. Bij Fout: wat je deed, wat je zag en een foto van het scherm.

**Deel 1: invoerscherm**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W64-01 Start | Log in het portaal in als `mes.system` en open Beheer → Server. | Versie 0.64.0 en schemaversie 305. |
| W64-02 Zonder verbinding | Pc A, `mes.operator`: open stap 3, batch B-2026-0541, **Verder invullen**. Verbreek de verbinding. Vul in: temperatuur 80 en 80,5, gewicht 400, druk 5 en 5,02. **Opslaan**, dan **Stap afronden**. Verbind weer. | Zonder verbinding staat er bovenin hoeveel er wacht. Na verbinden wordt alles vanzelf verstuurd en staat de batch bij stap 4 klaar. |
| W64-03 Twee pc's, één start | Pc B: log in als `mes.operator.b`. Open op A en B stap 4. Verbreek de verbinding. Klik op A én op B **Start** bij B-2026-0541. Verbind weer. | Eén start is aangenomen. De andere pc zegt "Start geweigerd" en noemt wie er al bezig is. |
| W64-04 Zelfde veld door twee mensen | Log op A in als `mes.supervisor`. Open op A en B stap 4, B-2026-0541. Vul op A temperatuur 80 en 79 in en sla op. Typ op A gewicht 410, **niet opslaan**. Vul op B gewicht 400 in en sla op. Klik op A **Corrigeer** bij de temperatuur, vul 80 en 81 en een reden in en sla op. | A meldt dat jouw 410 niet is opgeslagen. Het scherm toont 81 en 400. |
| W64-05 Van persoon wisselen | Pc A, `mes.operator`: open stap 1, B-2026-0550, en typ gewicht 402, **niet opslaan**. Open in hetzelfde venster een tweede tabblad met het invoerscherm. Meld je daar af, log in als `mes.operator.c` en kies **Production Execution**. Ga terug naar het eerste tabblad en klik **Opslaan**. | Het eerste tabblad zegt dat iemand anders is ingelogd en slaat niets op. De 402 blijft staan. |
| W64-06 Starten terwijl de batch vaststaat | Rond op B stap 4 van B-2026-0541 af en open op B stap 5. Verbreek de verbinding, klik op B **Start** en verbind weer. Laat B openstaan. Log op A in het portaal in als `mes.supervisor`: Manufacturing Operations → Batchuitvoering, **Vasthouden** bij B-2026-0541. Vul op B stap 5 in (80, 80 en 400) en rond af. Kijk op B bij stap 6. Klik daarna op A **Vrijgeven** en open op B stap 6 opnieuw. | De stap die al was gestart, mag je afronden. Stap 6 toont **Vastgehouden** en start pas na het vrijgeven. |
| W64-07 Opnieuw starten | Pc B: open stap 6 en druk op F12. Kies in het paneel **Netwerk** en zet "Geen beperking" op **Offline** (paneel open laten). Houd op A B-2026-0541 weer vast. Klik op B **Start**, vul gewicht 400 in en sla op. Zet het netwerk op B terug op "Geen beperking". Geef de batch op A vrij en open op B stap 6 opnieuw. Klik **Opnieuw starten**. | Eerst "Start geweigerd" met de reden. Na het vrijgeven staat er **Opnieuw starten**; dat geeft één nieuwe start. |
| W64-08 Ploegleider ruimt op | Portaal als `mes.supervisor`: Manufacturing Operations → Invoer ter beoordeling. Wijs de twee geweigerde starts van B-2026-0541 af met een reden. Kijk op B bij Verzenden en vouw "Afgehandeld op de server" open. | De starts staan daar, met de meting: "Ingevoerd: S6.2: 400", "Niet verstuurd". Bovenin staat niets meer in het rood. |
| W64-09 Herbewerking | Portaal als `mes.quality.approver`: Kwaliteit → Te beoordelen, **OK** bij B-2026-0539. Bekijk de batch als `mes.supervisor` bij Batchuitvoering. Rond daarna op A als `mes.operator` stap 5 van B-2026-0539 af (80, 80,4 en 405). | Er staat "Herbewerking open" met stap en reden. Afronden lukt. |
| W64-10 Lotstap zonder verbinding | Pc A, `mes.operator`: open stap 17. Verbreek de verbinding. Klik **Start** bij L-2026-0133, vul 80, 81 en 1600 in, sla op en rond af. Verbind weer. | De receptgrenzen staan er ook zonder verbinding. Daarna staat bij Verzenden "Alles is verstuurd". |

**Deel 2: planning en lots zonder batches**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W64-11 Werk uitgeven en naar voren halen | Portaal als `mes.supervisor`: Planning → Productieorders en werkuitgifte. Zoek JO-2026-0553, vink hem aan, kies **Gekozen batches controleren**, dan **Bevestig uitgifte van 1 batch**. Kijk als `mes.operator` bij stap 1. Klik daarna als `mes.supervisor` bij dezelfde opdracht op **Naar voren halen**. Kijk weer als `mes.operator` bij stap 1 en klik **Start**. | De opdracht krijgt een batchnummer. De operator kan de batch eerst niet starten, want hij is voor een latere dag. Na het naar voren halen wel. |
| W64-12 Batch in een ander lot | Als `mes.supervisor` op hetzelfde scherm: zoek JO-2026-0556, kies **Ander lot**, lot WR-2026-0147 (3 van 4 batches), met een reden. | De opdracht staat onder WR-2026-0147. |
| W64-13 Lot zonder batches | Pc A, `mes.operator`: open stap 1. Verbreek de verbinding, **ververs de pagina (F5)** en klik **Start** bij D-00003. Verbind weer. | De lijst staat er ook na het verversen. Het scherm toont het lot, het recept en de grenzen. Na verbinden is de start aangenomen. |
| W64-14 Lot vasthouden | Portaal als `mes.supervisor`: Manufacturing Operations → Batchuitvoering, Lots zonder batches, **Vasthouden** bij D-00002. Kijk als `mes.operator` bij stap 3. Geef het lot daarna weer vrij. | Het lot staat bij "Kan nu niet starten" als **Vastgehouden**, zonder startknop. Na vrijgeven kan het starten. |

**Deel 3: kijken en oordelen**

Deze verbeteringen zijn alleen op schermbeeld nagekeken en hebben geen eigen vaste proef. Jouw oordeel telt hier het zwaarst. Het nummer tussen haakjes is je eigen bevinding.

| Nr | Waar | Goed als |
|---|---|---|
| W64-15 Invoerscherm | Een open registratie, bijvoorbeeld stap 1, B-2026-0550. | Instructies, metingen en grondstoffen staan duidelijk apart (44). "Optioneel" staat er hooguit eenmaal en liter is L (76). In de lijst van stap 1 staan product, recept en order bij elke batch (60). |
| W64-16 Verbinding en kleur | Tijdens W64-02 en W64-08. | De verbindingsstatus staat altijd links bovenin (58). Geel betekent: er is iets nodig of de verbinding is weg. Een afgehandelde zaak is niet opvallend gekleurd (56, 75). |
| W64-17 Werkuitgifte | Het scherm van W64-11. | Kolommen staan recht onder elkaar (69). Een waarschuwing is geel, een blokkade rood, allebei met tekst (21). "1 batch" en "4 batches" kloppen (112). |
| W64-18 Uitklappers en tijden | Batchuitvoering en Invoer ter beoordeling. | Je ziet aan elke uitklapper dat hij open kan, en technische gegevens zitten daaronder (51). Datums en tijden zien er overal hetzelfde uit (67). |
| W64-19 Onderhoud | `mes.maintenance`: Maintenance → Middelkaart, kies M-01; ook Middelenbeheer. | Van een middel kom je zo bij de klasse en de capaciteit (10). |
| W64-20 Recepteenheden | `mes.engineer`: Process Engineering → Eenhedencatalogus. | Eenheden staan als kg·m⁻³ en getallen met een komma (118). |
| W64-21 Kwaliteit | `mes.quality`: Kwaliteit → Overzicht, Te beoordelen, en een lotpaspoort. | De indeling past bij het werk van Kwaliteit (90). Kan een herbewerking niet, dan zegt het scherm waarom (106). |

**Deel 4: alleen op jouw laptop te bewijzen**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W64-22 Afdrukken | Druk een etiket af (invoerscherm, **Etiket printen**) en een lotpaspoort. Een PDF mag ook. | Alles staat op het papier en is leesbaar. |
| W64-23 Upgrade | Bewaar je een map van een eerdere testversie? Kopieer dan `data` en `instellingen.json` daaruit naar een derde map met de nieuwe versie en start die. Laat maar één versie tegelijk draaien. | Je eerdere batches zijn er nog. |
| W64-24 Handscanner | Als je er een hebt: scan een batchnummer in het veld bij Zoeken. | De batch opent. |
| W64-25 Tweede apparaat | Zie "Laten meekijken vanaf een tablet of andere pc" in het README.md van het pakket. | Invoeren werkt. Zonder verbinding werken kan daar nog niet; dat vraagt een beveiligd adres. |

**Bekend, hoeft niet gemeld:** werk dat naar voren is gehaald, start alleen met verbinding. Blokkade melden en Doorgaan op papier zijn er voor batches, niet voor lots.

<!-- einde W64 -->

### W65 – Tweede testlijst: de overige bevindingen (schema 0305)

Vult W64 aan met de bevindingen die daar niet in zitten. Reken op anderhalf uur; je mag stoppen wanneer je wilt en de delen los doen. Doe W65 **na** W64. Sluit eerst het zwarte venster en dubbelklik op `TESTDATA OPNIEUW.bat`: dan begin je met verse fictieve gegevens en kloppen de nummers hieronder. Elk wachtwoord is `demo`. Het nummer tussen haakjes is je eigen bevinding. Noteer Goed, Fout of Niet gedaan.

De schermen en knoppen zijn op 26 december 2026 vooraf nagelopen met Chrome op Linux. Niet vooraf doorlopen: het openen in Excel, de afdruk, de back-up en alles met een los apparaat.

**Deel 1: recepten** (`mes.engineer`)

| Nr | Wat je doet | Goed als |
|---|---|---|
| W65-01 Overzicht | Process Engineering → Master Recipes, product REF-PRD, revisie 1, **Receptinhoud laden / vernieuwen**. | Acht genummerde onderdelen met een korte samenvatting; elk klapt apart open (3, 117). Bij onderdeel 8 staat de rekenregel DOSERING met formule en eenheid (4, 5). |
| W65-02 Afgewezen recept | Zelfde scherm, product PRD-B, revisie 2 (concept). Daarna Receptbeoordelingen, product PRD-B. | Bij de revisie staat dat Kwaliteit ronde 1 afwees, met de reden (12, 14). Bij de beoordeling staat wie nu aan de beurt is (15). |
| W65-03 Getal met komma | PRD-B, revisie 2, Receptinhoud laden. Onderdeel 1, GS-A, **Materiaalvereiste wijzigen**: maak van 120 eerst `honderd` en sla op, dan `120,5` en sla op. Zet het terug op 120. | Bij `honderd` staat de melding bij het veld, in gewoon Nederlands (131). 120,5 wordt aangenomen en zo getoond (125). Liter staat als L (76). |
| W65-04 Meldingen | Open Meldingen als `mes.engineer` en als `mes.supervisor`. | Ieder ziet meldingen voor zijn eigen werk en producten (13, 40). |

**Deel 2: planning**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W65-05 Planner controleert | `mes.planner`: Planning → Productieorders en werkuitgifte. Zoek JO-2026-0517, vink hem aan, **Gekozen batches controleren**. | Er staat dat de ploegleider het werk uitgeeft; de planner krijgt geen knop om uit te geven (16, 23, 25). |
| W65-06 Tijd en bezetting | Zelfde opdracht: **Tijd wijzigen**, een uur later, opslaan. Dan **Bezetting**; haal het middel weg met × en kies een ander. | Na de tijd blijven middel en personeel staan (27). Bij een middel dat al ander werk heeft, staat dat in de keuzelijst (20). In het overzicht zie je of de bezetting rond is (19, 22). |
| W65-07 Leeg lot | Zoek PO-2026-0041, **Lot toevoegen**, kies gebied en lotnorm, opslaan. Dan **Lot annuleren** met een reden. | Alleen dat lot vervalt; de rest van de order blijft staan (17). |
| W65-08 Lotnummers | `mes.engineer`: Planning → Producten, PRD-A, **Lotnummers**. Kies beginletters `TST`, 4 cijfers, volgend nummer 1. | Open lots van PRD-A krijgen meteen een nummer, elk een ander (81, 83). De route staat in de echte volgorde (114). |
| W65-09 Weekplanning en capaciteit | `mes.planner`: Weekplanning, en Capaciteit met product PRD-A. | Je begrijpt hoeveel er past en waarom een dag te vol is (121). Er is geen oude knop meer om lots voor te stellen (79). |

**Deel 3: invoerscherm** (`mes.operator`, PC-01)

| Nr | Wat je doet | Goed als |
|---|---|---|
| W65-10 Stappen | Bekijk Kies een stap en open stap 1. | Tegels zeggen "bezig" en "beschikbaar" (129). Bij stap 16 staat apart wat nog niet compleet is (80). Bij werk van een collega staat "Overname van een andere medewerker" (126). |
| W65-11 Registratie | Start B-2026-0551 in stap 1. | Bovenaan staan recept, revisie, fase en middel (45, 47). De grondstof heeft de hoeveelheid uit het recept (62). De stap is rustig en past goed op het scherm (46, 55). |
| W65-12 Afmelden met wachtende invoer | Sluit het zwarte venster. Vul bij B-2026-0541, stap 3, gewicht 400 in en sla op. Klik **Afmelden**. | Het venster noemt wat er nog wacht en wat het veiligst is (63). Kies Ingelogd blijven en start het pakket weer. |
| W65-13 Stilstand | Stap 2: **Stilstand melden**, Schoonmaken. Beëindig hem weer. | Je ziet de lopende stilstand met tijd (8). Er staat ook of er een middel aan deze pc hangt (7). |
| W65-14 Pc met één middel | `mes.maintenance`: Maintenance → Werkstationkoppelingen, koppel M-01 aan PC-01. Meld daarna als operator in stap 1 stilstand voor dat middel, ook een keer zonder verbinding. | Met verbinding kun je het middel kiezen. Zonder verbinding zegt het scherm dat dit niet kan (57). |
| W65-15 Hulp | Open **Hulp** en **Uitleg**, ook zonder verbinding. | Je vindt ze zonder zoeken en ze passen bij je werk (120, 132). |
| W65-16 Toetsenbord | Doe een stap zonder muis: Tab, pijltjes, Enter, Escape. | Je ziet steeds waar je bent en komt overal bij (115). |

**Deel 4: kwaliteit**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W65-17 Meten | `mes.quality` in het invoerscherm: L-2026-0134, **Meten**, vochtgehalte 3,2, opslaan. | Meten en besluiten zijn duidelijk gescheiden; er staat wie nu aan de beurt is (89, 91, 93). |
| W65-18 Besluiten | `mes.quality.approver`: zelfde lot, **Vrijgeven**. Typ eerst een fout wachtwoord, daarna het goede. | De melding over het wachtwoord is duidelijk; daarna staat er wie wanneer vrijgaf (88, 94). |
| W65-19 Afwijking naar regelkaart | `mes.quality`: Kwaliteit → Afwijkingen, bij B-2026-0534 **Regelkaart**. Wissel bij Weergave. Loop met Tab en de pijltjes langs de punten. | Je komt bij het juiste veld (43, 95). Verschil en gemeten waarde zijn duidelijk (41, 103, 104). Trend per veld bestaat niet meer (35, 39). |
| W65-20 Batch | Kwaliteit → batch B-2026-0539. | Keuring, besluit, herbewerking en metingen staan apart en zijn te volgen (92, 96). |
| W65-21 Lotpaspoort en Excel | Lotpaspoort L-2026-0131: bekijk Lotgenealogie, open het certificaat en klik **Naar Excel** bij de afwijkingen. Filter een tabel een paar keer. | Samenstelling, recept, keuringen en wie wat wanneer mat kloppen met elkaar (82, 97, 98, 101). Het certificaat heet concept (102). In Excel zijn getallen echte getallen (105). Er blijft één stel knoppen (100). Grenzen zijn overal gelijk geschreven (99). |

**Deel 5: productieleiding, onderhoud en beheer**

| Nr | Wat je doet | Goed als |
|---|---|---|
| W65-22 Batchuitvoering | `mes.supervisor`: Manufacturing Operations → Batchuitvoering, B-2026-0541, klap de receptfasen open. Bekijk Doorlooptijden en Stilstand. | De fasen staan in volgorde (32, 127). Duur staat overal als dagen, uren en minuten (37, 113). |
| W65-23 Uitgifte intrekken | `mes.manager`: Productieorders en werkuitgifte, zoek PO-2026-0041, bij B-2026-0545 **Intrekken** met reden. | De reden, wie en wanneer staan in de historie bij Bezetting (71). De tabel leest rustig (72). |
| W65-24 Startpagina | Log in als `mes.supervisor`, `mes.quality` en `mes.security.b`. | Bij Te doen staat wat voor die rol telt (66). `mes.security.b` leest waarom er geen portaal is (36). |
| W65-25 Middel met onbekende status | `mes.maintenance`: Technische middelenstatus, zet M-05 op geblokkeerd. Controleer als `mes.supervisor` JO-2026-0553. Zet M-05 terug. | De controle houdt de uitgifte tegen en zegt waarom (6). Op de middelkaart staat de historie (11). |
| W65-26 Back-up | `mes.system`: Beheer → Server. Kijk vóór en na een back-up volgens het README.md van het pakket. | Vooraf staat er "nog nooit"; daarna naam, tijd en grootte (108, 109). De tabel is leesbaar (111). Een hersteltest staat nooit op groen zonder bewijs. |
| W65-27 Handleiding | Volg voor één rol de handleiding uit `docs/manuals`. | Elke stap klopt met wat je ziet (9, 116). |

**Niet op het scherm te testen, of al gedaan**

- Al in W64: 10, 21, 28, 29, 44, 48, 49, 51, 52, 53, 54, 56, 58, 59, 60, 64, 65, 67, 69, 70, 73, 74, 75, 77, 84, 85, 90, 106, 107, 112, 118, 122, 128, 130.
- Installeren, bijwerken en terugzetten (1, 2, 30, 38, 110, 123): bij W64-23 en met het README.md van het pakket.
- Alleen met de automatische proeven: 18, 24, 26, 31, 33, 34, 50, 61, 68, 78, 86, 87, 119, 124. Zie je er onderweg iets van dat niet klopt, meld het dan.
- Engels (42): na de pilot.

<!-- einde W65 -->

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
