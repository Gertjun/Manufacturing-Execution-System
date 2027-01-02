# Representatieve MES-testdata (#151, D132)

Ontwerp, 30 november 2026. Besluiten van Geert (D132): representatieve MES-testdata in de hele applicatie, ook in het laptoppakket; tijd nabootsen door **live maken en daarna terugzetten**; schermtests en laptoppakket laden **één vaste dataset**; **alleen MES-gegevens**; een **herkenbare referentieset met vergelijkingslijst** voor de Windows-praktijktest. Alle gegevens zijn fictief.

## 1. Doel

- Elk scherm van elke rol toont gegevens zoals de pilot ze zal opleveren: recepten met revisies en MOC, orders, lots, batches met werkvrijgave en Control Recipe, uitvoering, lots uit work requests, kwaliteit, stilstand en analyses over 90 dagen.
- De analyses houden hun ingebouwde patronen (S5.1 loopt op, een operator weegt te zwaar in PS9, een natte week met herbewerkingen, beoordelingen en afkeur, stilstand en overdrachten, een pc die soms offline is).
- Bij de Windows-praktijktest maakt Geert zelf gegevens aan en legt ze naast de referentieset: dezelfde stappen, dezelfde uitkomst.

## 2. Hoe de gegevens ontstaan

| Onderdeel | Keuze |
|---|---|
| Generator | Nieuwe generator in TypeScript (`tools/testdata/genereer.ts`, gestart met `tsx` vanuit `api/`). Alle MES-handelingen gaan **via de echte API-routes** (in hetzelfde proces, `app.inject`), met de beperkte `mes_app`-verbinding, persoonlijke sessies en wachtwoordbevestiging, zoals de schermen ze doen. Zo gelden alle regels en rechten. De Python-generator vervalt. |
| Eigenaar alleen voor | Stamgegevens zonder API-pad of met een beheerroute buiten de rollen (eenheden met SI-factor, gebied, middelen en capaciteit, kwalificaties) en serverlogs zonder invoerroute (geweigerde invoer, offline vertraging in het pilotoverzicht). Dat is gelijk aan de eigenaarfixtures van #148. |
| Tijd | Iedere handeling ("gebeurtenis") gebeurt op het echte moment; de generator noteert per gebeurtenis het echte venster en het bedoelde moment in de nagebootste tijd. Aan het eind worden alle tijdstippen in die vensters in één keer omgezet (alle tijdkolommen van alle tabellen, met de databaseregels tijdelijk uit, zoals nu). Waarden die de generator zelf opgeeft (gepland begin en eind, gereed op, ingangsmoment) staat al in de nagebootste tijd. |
| Scheiding echte en nagebootste tijd | De nagebootste periode eindigt 30 dagen vóór het echte moment van maken en loopt hoogstens 21 dagen vooruit. Daardoor ligt iedere opgegeven waarde vóór het eerste venster en is de omzetting eenduidig. Het laptoppakket en de schermtests schuiven daarna alles naar vandaag (bestaande `verschuifNaarNu`, uitgebreid zodat geplande toekomst niet als "laatste moment" telt). |
| Wat op het moment van maken wordt getoetst | Een paar regels kijken naar "nu": de geldigheid van een sessie, een kwalificatie en een receptvrijgave. Die worden getoetst op het moment van maken, niet op het historische moment. De generator werkt chronologisch (een nieuwe receptrevisie pas als de nagebootste tijd daar is), dus de uitkomst is gelijk. Het batchnummer krijgt het jaar van het moment van maken (D-regel 0165); rond de jaarwisseling kan dat één jaar afwijken van de nagebootste datum. |
| Opgegeven tijdstippen | Uitgewerkt in D133: ze liggen tijdens het maken in een aparte reeks ver na het echte moment, zodat "de receptvrijgave geldt pas vanaf het vrijgeven" en gelijksoortige regels gelden; bij het terugzetten gaat het vaste verschil eraf. |
| Wie | De actuele MES-demo-identiteiten (D103), aangevuld met fictieve collega's `mes.operator.b` t/m `g` en `mes.supervisor.b` (D133). |

## 3. Inhoud van de dataset

| Domein | Inhoud |
|---|---|
| Stamgegevens | Eenhedencatalogus met SI-factoren; site, hallen en cellen; middelklassen (menger, droger, pers) met capaciteit; assets; technische status en stilstand; kwalificaties per operator (ook één die verloopt). |
| Process Engineering | Per product (PRD-A t/m PRD-C; daarnaast REF-PRD en, zonder batches, REF-DIR en, met eigen stapniveau, REF-NIV) een Master Recipe met procedure: één receptfase per batchstap van de route (keuringen bij PRD-C als fase van Kwaliteit), parameters met doel en grenzen uit de huidige productgrenzen, gekoppeld aan de velden, instructies (enkele met bevestigingsplicht), middelen- en personeelsvereisten, formule, lotnorm 4 met goedkeuring bij afwijking, één complexe schaalregel (REF-RECEPT: regel DOSERING, batchgrootte × 30 %) en een uitvoeringskeuze (REF-RECEPT, tweede stap: Rustig of Vlot). MOC, beoordeling door drie domeinen en formele vrijgave. Voor één product halverwege een tweede revisie (MOC met impact, vergelijking), voor één een afgekeurde ronde en een concept. |
| Planning | Productieorders per week en product; per lot een work request (norm 4); per batch een job order met middel en uitvoerder; werkvrijgave door de ploegleider met batchnummer en Control Recipe. Order SCN-KEUZE (mengers REF-MIX-3 en -4) heeft twee uitgegeven, nog niet gestarte referentiebatches om die keuze te proberen. Order SCN-DIRECT (product REF-DIR, recept REF-DIR-RECEPT, mengers REF-MIX-5 t/m -7) heeft drie lots zonder batches (D199): één gereed, één bezig en één uitgegeven voor vandaag. Omdat zo'n lot niet vóór zijn geplande dag start, krijgen begin en receptingang hier de echte klok in plaats van de aparte reeks; bij het terugzetten gaan ze mee. Order SCN-NIVEAU (product REF-NIV, recept REF-NIV-RECEPT, D200) laat PS17 per batch en PS9 per lot lopen: één lot wacht op PS18, van het tweede lot lopen de batches nog. Ook: een ingetrokken en opnieuw vrijgegeven batch, een geannuleerde batch, spoedvrijgave, vooruitplanning voor 5 werkdagen, Stappen plannen voor vandaag, capaciteit en afwijkende dagen. |
| Uitvoering | Iedere batch volgt de stappen van zijn Control Recipe; instructies bevestigd; metingen met receptgrenzen (de patronen uit §1); grondstofpartijen; enkele uitvoeringskeuzes en goedgekeurde wijzigingen na de start; een vastgehouden batch; offline invoer met een paar zaken ter beoordeling. Op "vandaag": vrijgegeven maar niet gestart, lopende stappen, open zaken. |
| Lot en kwaliteit | Lots uit work requests in de lotstap (meestal 4, soms met reden en goedkeuring minder); lotstappen; keuringen (TK, EK), beoordelingen, afkeur, herbewerkingen; specificaties en certificaten. |
| Overig | Ploegoverdrachten, meldingen, stilstand, pilotoverzicht (offline pc, geweigerde invoer). |
| Niet meer | Ongeplande batches, nieuwe lotvoorstellen, PoC-lots van 4 batches zonder recept. Oude functies houden hun eigen fixtures in de tests (#147). |

## 4. Referentieset voor de Windows-praktijktest

- Herkenbare codes met voorvoegsel **REF-**: product REF-PRD met route, recept REF-RECEPT (de keten uit de handleidingen en #148), middelen REF-MIX-1/2, order, lot en batches.
- De handleidingen (`docs/manuals/`) gebruiken in hun uitgewerkte voorbeelden precies deze referentie.
- De vergelijkingslijst staat bij de praktijktests fasen 4–6 in [`docs/PRAKTIJKTESTS.md`](../PRAKTIJKTESTS.md): per rol wat Geert zelf aanmaakt (met eigen codes, bijvoorbeeld WIN-…) en welke kenmerken overeen moeten komen met REF- (status, revisies, koppelingen, grenzen, batchnummer en Control Recipe, lotsamenstelling, audit op naam). Een hulpscript (`tools/testdata/vergelijk.ts`) zet die kenmerken van twee codes naast elkaar.

## 5. Vaste dataset in tests en pakket

| Onderdeel | Keuze |
|---|---|
| Bestand | `tools/pakket/testdata.sql` (bestaat al): data-only dump van de gegenereerde database, zonder `schema_versie`, `onderhoud_log` en `inlogpoging`, met de schemaversie in de kop. |
| Schermtests | `tests/test_schermen.sh` laadt deze dump in plaats van de generator te draaien (productie, formaten, nalevering en de andere selecties op verse testdata). Sneller en gelijk aan wat Geert in het pakket ziet. |
| Actualiteit | Een test vergelijkt de schemaversie in de dump met de laatste migratie en laadt de dump op het actuele schema; na iedere migratie moet de vaste dump conform D136 opnieuw worden gegenereerd met `tools/testdata/maak.sh`; volg de [centrale teststrategie](../project/TEST-STRATEGY.md). |
| Generator zelf | `tests/test_tools.sh` draait de generator kort (enkele dagen) op CI, zodat hij blijft werken. |

## 6. Testverwachtingen

Tests die nu uitgaan van PoC-testdata (aantallen, lotvoorstellen, ongeplande batches) worden per test beoordeeld: verwachtingen op bedrijfsregels blijven; vaste aantallen worden vervangen door verwachtingen die uit de dataset volgen of door eigen fixtures. Niets wordt versoepeld; afwijkingen worden per test vastgelegd in ACCEPTANCE-CRITERIA.

## 7. Bouwvolgorde

1. Raamwerk: generator, sessies per persoon, gebeurtenissen en omzetting van tijden; stamgegevens; recepten met MOC, beoordeling en vrijgave.
2. Planning en werkvrijgave; uitvoering van batchstappen met de patronen; lots uit work requests; lotstappen en kwaliteit.
3. Overige domeinen (stilstand, overdracht, meldingen, pilotoverzicht), vandaag en vooruit.
4. Referentieset REF- en vergelijkingshulp; handleidingen en vergelijkingslijst.
5. Dump, laden in schermtests en pakket, testreview; daarna gericht CI-bewijs en acceptatie op een eigen concept-PR.

## 8. Historische stand en bewijs (30 november 2026)

De onderstaande resultaten zijn momentopnamen op de vermelde commits/dumps, geen actuele openstaande opdrachten of bewijs voor latere schema's. De actuele roadmap en centrale teststrategie zijn leidend.

Gebouwd in `tools/testdata/` (`kern.ts` tijd en API, `stam.ts`, `recept.ts`, `productie.ts` met een gebeurtenissenagenda, `overig.ts`, `genereer.ts`, `vergelijk.ts`, `maak.sh`) en `tools/pakket/naar_nu.sql`. Inhoud bij 90 dagen: drie producten met Master Recipe (PRD-A revisie 2 halverwege, PRD-B een afgekeurde ronde), weekorders met work requests van vier batches, middel en uitvoerder per batch, dagelijkse werkvrijgave door de ploegleider, uitvoering van alle Control Recipe-stappen met bevestigde instructie, grondstofpartijen en meetpatronen, keuringen TK1/TK2/S18.3/EK, beoordelingen en afkeur (lot met minder batches, reden en goedkeuring), herbewerkingen, lots met lotstappen, stilstand (PS7 vaker), overdrachten en gelezen meldingen; vooruitplanning van een week; op de laatste dag lopende en vrijgegeven maar niet gestarte batches. Referentieset: REF-PRD, REF-RECEPT, REF-MIX-1/2, order REF-ORDER met één lot van vier batches.

Aanvullingen 151-B–E zijn opgenomen: afzonderlijke orders SCN-WERKVRIJGAVE en SCN-UITVOERING, hervrijgave, annulering, intrekking, spoedvrijgave, hold, geactiveerde receptwijziging, twee offline zaken en eindige demonstratiekwalificatie. Technische pilotweigeringen worden vastgelegd; pilotrapportage blijft geblokkeerd (D99/D101). Alleen tijdkolommen in niet-ondertekende configuratie-JSON worden verschoven; ondertekende momentopnamen blijven ongewijzigd.


### Regeneratie en controle (30 november)
De eerste CI-generatie ([run](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46398313908)) stopte met 422 doordat reeds geplande handelingen na de eindbeoordeling doorliepen. Generatorcorrectie `37fa4df` stopt deze handelingen voor vastgezette batches; database- en API-regels blijven ongewijzigd. De tweede generatie ([run](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46401805076), bron `21f9ae5`) slaagde: 544 batches, 8029 stappen, 134 lots, 37 herbewerkingen, 7 afgekeurde keuringen, 16 beoordelingen, 6 afgekeurde batches, 134 stilstanden en 14 correcties. Dump schema 0186, herladen in lege database en aanwezigheid lot-Control Recipes gecontroleerd; SHA-256 `c2073e62526654668f5a57fb51ecc693e9dce53dec0b9cccf79078b8ade52c07`, dumpcommit `00e0f24`. Tijdelijke generatieworkflow verwijderd in `621ac54`. Schermsuite en laptoppakketregressie op de nieuwe dump blijven verplicht; geen technische acceptatie. De bekende beperkingen en nog niet opgenomen scenario's hierboven blijven gelden.


### Tweede datasetcorrectie en verificatie (30 november)
Baseline inclusief laptoppakket geslaagd ([run 46404690027](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46404690027)); schermregressie ([run 46404689850](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46404689850)) faalde bij herbewerkingsstanden, lotpaspoort S18.3 en ploegoverdracht. Generator gebruikt nu het nagebootste moment via de overdracht-API, maakt een natte lot-herbewerking en twee open herbewerkingen (waarvan één gepland) aan via de API. Bij verschuiven van de dump worden ploeg en dag opnieuw afgeleid van geschreven_op. Vijf verplichte scenario-controles zijn toegevoegd voor 90 dagen. De eerste nieuwe generatie (run 46407194671) voltooide alle vijf controles maar de restore faalde door een SQL-afsluitfout; hersteld op 305973f. [Run 46410086482](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46410086482) op 7223c56 is volledig geslaagd, inclusief dump, herladen, verschuiven en lot-Control Recipes. Datasetcommit 739dd7e, schema 0186, SHA-256 `2841619d550488067906856a5606e4ade66103e828c783227dfc736744a867ab`. 544 batches, 8049 stappen, 134 lots, 47 herbewerkingen, 6 afgekeurde keuringen, 20 beoordelingen, 7 afgekeurde batches, 134 stilstanden, 19 correcties. Tijdelijke workflow verwijderd op 4fa145e. Schermregressie op de nieuwe inhoud en finale acceptatie blijven open; eerdere beperkingen blijven gelden.

### Uitgebreide dataset (30 november)
[Run 46418895805](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46418895805) op b6682f7 slaagde na correctie van de planning van de uitzonderingsbatches. Alle twaalf verplichte controles waar; de API-scenarioasserties, dump, restore op schema 0186 en verschuiving geslaagd, 134 lot-Control Recipes na restore. 529 s generatie, 544 reguliere batches, 8049 stappen, 134 lots, 47 herbewerkingen, 6 afgekeurde keuringen, 20 beoordelingen, 7 afgekeurde batches, 134 stilstanden, 19 correcties; daarnaast 4 werkvrijgavescenariojobs, 2 begonnen uitvoeringsscenario's, 2 offline zaken en 4 getelde pilotweigeringen. Dumpcommit `8c849fc`, SHA-256 `4b71098ca39d779ca01312d86f29d47bdb305a9a72785db7483256cf51f34cf6`. Tijdelijke workflow verwijderd op f611059. De eerdere volledige Chrome-schermregressie (run 46413042777 op 26df73b) slaagde op de vorige dump; geen acceptatiebewijs voor deze nieuwe dump. Finale regressie en technische acceptatie blijven open. Verbeterpunt: afzonderlijke korte scenariovalidatie vóór de dure 90-dagengeneratie; de bestaande korte generatortest doorloopt nog niet alle uitzonderingen.

### Volledige regressie op uitgebreide dataset (30 november)
Volledige regressie [46421133759](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46421133759) op `21fd9a14bb70d3ffd1b423612498df2d918e4e8c` (base `dc5955dc625c0d30428c470674a2676b3496dd83`): Node 26 en Node 22 groen, inclusief database/migraties, beperkte API-verbinding, security, Chrome-schermen en Linux-laptoppakket. Diagramcontrole [46421133810](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46421133810) en documentatiecontrole [46420867573](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46420867573) groen. De hierboven als open vermelde finale regressie is daarmee uitgevoerd. De aparte auditverificatie en formele technische acceptatie blijven open, evenals fysieke Windows-acceptatie en praktijkvalidatie per rol. De korte generatortest omvat nog niet alle uitzonderingsscenario's; dit blijft een verbeterpunt.
