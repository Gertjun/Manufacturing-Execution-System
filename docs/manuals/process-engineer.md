# Handleiding Process Engineer

DOC6 · concept, bijgewerkt op schema 0303 · nog niet praktijkgevalideerd (zie [README](README.md)). Lees eerst [Begrippen](gedeeld/begrippen.md) en [Werken in het MES](gedeeld/werken-in-het-mes.md).

## Doel en toepassingsgebied

Je legt vast hoe een product gemaakt wordt: de route, de velden die op de vloer worden ingevuld, en het Master Recipe met procedure, parameters en grenzen, schaalregels, middelen- en personeelsvereisten, instructies en lotnorm. Je bereidt elke nieuwe revisie voor onder MOC en dient haar in ter beoordeling. Vrijgeven doet de Engineering Approver.

## Rol en bevoegdheden

| Mag | Mag niet |
|---|---|
| Producten en hun route, stappen en velden, materiaalstamgegevens, eenhedencatalogus (binnen je productscope) | Een recept formeel vrijgeven of intrekken (Engineering Approver) |
| Conceptrevisies van Master Recipes maken en wijzigen, MOC-dossier, formeel indienen | Je eigen indiening goedkeuren |
| Wijzigingen van een gestarte Control Recipe goedkeuren als Engineering Approver dat vraagt (alleen met die rol) | Plannen, werk uitgeven of uitvoeren |
| Procesregelkaarten en productregelkaarten lezen (Process Engineering → Procesregelkaarten; de productregelkaarten via de link naar Kwaliteit → Productregelkaarten; W46-12-A, D147, D154) | Het doel van een meting (proces of product) wijzigen zonder recht op Beheer → Stappen en velden |

## Voorbereiding

- Productcode en naam, de route (welke processtappen, in welke volgorde; de lotstap PS16 hoort erin).
- De velden per stap die op de vloer worden ingevuld, met eenheid en decimalen.
- Materialen met hun eenheid; voor berekeningen ook dichtheid of molmassa met condities.
- Eenheden met hun SI-factor als je complexe schaalregels gebruikt (zie stap 4).
- Middelklassen en capaciteitseigenschappen: die beheert de Maintenance Technician (zie [Maintenance](maintenance-technician.md)); vraag ze vooraf aan.
- Kwalificaties die een receptfase vraagt (Beheer → Personeel).
- De reden en de impact van de wijziging voor het MOC-dossier.

## Stappenplan: van nieuw product tot vrijgegeven Master Recipe

| Stap | Scherm | Wat je doet | Klaar als |
|---|---|---|---|
| 1 | Planning → Producten → Product toevoegen | Code en naam. Daarna **Route wijzigen**: stappen weghalen of in een andere volgorde zetten, Route opslaan. Een nieuw product begint met alle processtappen; keuringen (TK, EK) staan erbuiten. | De productregel toont de route als samenvatting. |
| 2 | Beheer → Stappen en velden | Per stap de velden met soort (procesparameter, gewicht, …), eenheid, decimalen en of ze verplicht zijn. Kies ook: **wie meet** (Productie of Kwaliteit), het **doel van de meting** (proces sturen of product beoordelen; dat bepaalt in welke regelkaart hij komt), of de meting **op het certificaat** staat, en zo nodig andere grenzen per product. | Elk veld dat een receptparameter krijgt, bestaat in de juiste stap met dezelfde eenheid als de parameter. |
| 3 | Process Engineering → Materialen | Onder **Nieuw materiaal**: code, naam, soort en eenheid. Vullen operators dit materiaal in, kies dan meteen de **gekoppelde grondstof**; dat kan alleen bij het aanmaken (D149). Klik op een materiaal in de lijst voor zijn gegevens. Voor een berekening van gewicht naar volume: **Nieuwe dichtheid of molmassa** met waarde, eenheid, waarbij gemeten (bijvoorbeeld de temperatuur) en de **bron**. | Het materiaal staat met eenheid in de lijst. |
| 4 | Process Engineering → Eenheden | Alleen als ze nog ontbreken: onder **Alle eenheden** een nieuwe eenheid, onder **Omrekenen** een nieuwe omrekening. Een omrekening is: vermenigvuldigen met, delen door, en zo nodig optellen (bijvoorbeeld 273,15 van °C naar K), met een **bron**. Grootheden, factoren voor rekenregels en de opbouw in basiseenheden staan onderaan, ingeklapt. In een rekenregel heeft **iedere** eenheid een factor nodig. | Bij de eenheid staat "Klaar" onder Voor rekenregels. Een nieuwe waarde is een nieuwe revisie. |
| 5 | Process Engineering → Master Recipes → **Nieuw recept** | Kies het product en vul code en naam in. De eerste conceptrevisie opent meteen. **Links** staan de onderdelen van het recept, met wat er al is en wat nog ontbreekt (⚠); **rechts** het gekozen onderdeel. Alles laadt vanzelf. Een vrijgegeven revisie toont dezelfde onderdelen als tabel. | Je ziet het lege concept. |
| 6 | Onderdeel Stappen | Vier niveaus: procedure, deelprocedure, bewerking, receptfase. Klap een regel open en kies Nieuwe … of … wijzigen. Volgorde en verplicht of niet per regel. Met **Volgorde vastleggen** zeg je wat pas na iets anders mag beginnen. | Elke receptfase die op de vloer gebeurt, bestaat. |
| 7 | Stappen, en Metingen en grenzen | Per receptfase de **processtap** (alleen stappen van de route) en per meting het **invoerveld** (alleen velden van die stap, met dezelfde eenheid). Een batch volgt straks precies deze stappen in deze volgorde (D130). | Links staat geen "zonder processtap" of "zonder invoerveld" meer. |
| 8 | Onderdeel Materialen | **Referentiehoeveelheid vastleggen**: voor hoeveel product de hoeveelheden gelden. Daarna **Materiaal toevoegen**: receptfase, materiaal, of het erin gaat of eruit komt, hoeveelheid, en of de hoeveelheid meeschaalt. Hang elk ingaand materiaal aan de **receptfase** waarin het wordt toegevoegd, één keer per receptfase en in dezelfde eenheid als de gekoppelde grondstof; anders kan het recept niet worden vrijgegeven (D184). In een lotstap alleen met een vaste hoeveelheid (D149). | De tabel toont de materialen in de volgorde van de stappen. |
| 9 | Onderdeel Metingen en grenzen | Per receptfase staan de metingen met doel, grenzen en invoerveld in de regel. **Nieuwe meting**: wat je invult, eenheid, hoe vaak, door wie, verplicht, kritisch. Klap een meting open en kies **Doel of grens toevoegen**: doelwaarde, bedrijfstolerantie, procesgrens, specificatiegrens of statistische grens; vast of meeschalend. Bovenaan staan de **metingen zonder grens**. Kies per veld: **Stapgrens overnemen**, **Eigen grens vastleggen** of **Bewust geen grens** met een reden (D185). De grens uit Beheer geldt niet vanzelf. | Links staat bij dit onderdeel geen ⚠ meer. |
| 10 | Onderdeel Rekenregels (alleen als nodig) | **Nieuwe rekenregel** met soort en eenheid van de uitkomst. Voeg toe wat er in de formule komt (geplande hoeveelheid, vast getal, meting, eigenschap van het middel of het materiaal), schrijf de **formule** met de codes en + − × ÷ ^ en haakjes (bijvoorbeeld `BATCH * AANDEEL / DICHT`) en kies waarvoor de uitkomst wordt gebruikt. Daarna **Proefberekening**; die slaat niets op. | Bovenaan de regel staat de hele formule, met daaronder wat elke code betekent. De proefberekening geeft een uitkomst. |
| 11 | Middelen en mensen, Werkinstructies, Specificaties | Middel met middelklasse, aantal en minimale capaciteit; kwalificatie die iemand nodig heeft; instructie met tekst, volgorde en of bevestigen verplicht is; specificatie die bij een grens hoort. | Alles staat bij de juiste receptfase. |
| 12 | Onderdeel Keuzes tijdens het werk (als nodig) | **Nieuwe keuze**: vooraf goedgekeurde waarden waaruit de operator er één kiest. Per instructie: mag de ploegleider haar tijdens het werk aanpassen (D125/D126)? | De keuzes staan in de lijst. |
| 13 | Onderdeel Lot | **Aantal batches vastleggen**: hoeveel batches normaal samen één lot worden (1–50) en of een ander aantal goedkeuring vraagt. Een reden is altijd verplicht. | Links staat "… batches per lot". |
| 13a | Onderdeel Lot: samenvoegen (D148) | Heeft het recept stappen per lot? Kies in welke stap de batches worden **samengevoegd** (de eerste verplichte lotstap) en per grens **hoe die meeschaalt**: vast, per aantal batches of per gemeten massa. | Geen melding "Stap van samenvoegen ontbreekt" of "zonder keuze hoe ze meeschalen". |
| 13b | Onderdeel Lot: lotstappen (D151) | Middelen in een lotstap: kies de middelklasse; de operator kiest het middel bij de start. Materialen in een lotstap: vaste hoeveelheid, en hier hoe die meeschaalt. Een grens kan ook meeschalen met een weging in een eerdere lotstap. Dezelfde lotstap mag twee keer voorkomen, met een eigen code. | Geen ⚠ meer bij Lot. |
| 13c | Stap per batch of per lot (D200) | Open de receptfase bij Stappen. Er staat "Loopt per batch" of "Loopt per lot"; bij het koppelen is dat het voorstel uit Beheer. Met **Per lot laten lopen** of **Per batch laten lopen** wijk je daarvan af. Fasen per batch staan vóór de stap van samenvoegen, fasen per lot erna. | Stappen toont per fase "per batch" of "per lot", zonder vrijgaveblokkade over de volgorde. |
| 13d | Zonder batches (D199) | Maakt dit product geen batches? Kies bij Lot **Zonder batches: rechtstreeks een lot** en bevestig. Een aantal batches en een stap van samenvoegen zijn dan niet nodig; elke gekoppelde stap loopt per lot. Kies per grens en per materiaal opnieuw **hoe die meeschaalt**: vast, met de lothoeveelheid mee, of naar een weging in een eerdere stap. Rekenregels en keuzes tijdens het werk kunnen hier nog niet. | Bij Lot staat "rechtstreeks een lot" zonder ⚠. |
| 14 | Onderdeel Controleren en indienen | **Reden en gevolgen vastleggen** (en met welke eerdere revisie je vergelijkt; dat ligt daarna vast). Per gewijzigd onderdeel **Toelichting toevoegen**. | In de tabel met verschillen staat nergens meer "Nog geen toelichting". |
| 15 | Controleren en indienen: wat houdt de vrijgave nog tegen? | De controle staat bovenaan en ververst vanzelf na elke wijziging. Los elk punt op; **Naar het onderdeel** brengt je erheen. Bekijk de verschillen met de vorige revisie. | Er staat "Niets. De inhoud is compleet." |
| 16 | **Indienen ter beoordeling** (knop bovenaan) | Vink "Ik heb de verschillen gecontroleerd" aan en bevestig met je wachtwoord. De inhoud ligt nu vast. | De stand is Ter beoordeling, met wie aan de beurt is. |
| 17 | Beoordeling en vrijgave | Engineering, Production en Quality beoordelen; de Engineering Approver geeft formeel vrij (zie [Engineering Approver](engineering-approver.md)). Bij een afwijzing wordt het weer een concept; bovenaan staat wie het afwees en waarom. Pas aan en dien opnieuw in. | De revisie staat als vrijgegeven. |

Een volgende wijziging begint met **Kopiëren om te wijzigen** bij de vrijgegeven revisie (alle receptinhoud, ook de lotinstellingen, gaat mee; besluiten, vrijgave en MOC-dossier niet) of met **Meer → Nieuwe lege revisie** (zonder inhoud). Bij Technische gegevens staat "Kopie van … revisie …". Daarna weer stap 6–17, met de vrijgegeven revisie om mee te vergelijken. Een nieuw recept op basis van een bestaand: **Meer → Kopiëren als nieuw recept**, met een eigen receptcode.

## Uitgewerkt voorbeeld (fictief)

Product PRD-A, recept KET-RECEPT: procedure P → deelprocedure UP → bewerking OP met receptfasen MENGEN (gekoppeld aan PS1) en DRUKKEN (PS2). Parameter DRUK (bar, verplicht, kritisch) bij DRUKKEN met doelwaarde 80 en procesgrens 70–90, gekoppeld aan veld KET-DRUK in PS2. MENGEN heeft een instructie "menger leeg controleren" met bevestigingsplicht, een middelenvereiste klasse mixer met minimaal 1000 kg capaciteit en een personeelsvereiste kwalificatie "mengtraining". Formule 1000 kg; lotnorm 3 batches met goedkeuring bij afwijking. MOC-dossier "nieuw product in de keten" met impact op de kop. Na indienen keuren Engineering, Production en Quality goed en geeft de Engineering Approver vrij. Dit is precies de keten die de geautomatiseerde regressie #148 doorloopt.

## Controle (validatiecriteria)

- De vrijgavecontrole toont geen blokkade; de vergelijking toont alleen bedoelde verschillen.
- Elke verplichte receptfase en parameter is gekoppeld; eenheden van parameter en veld zijn gelijk.
- Na vrijgave kan de planner de revisie kiezen bij Lot toevoegen, met de juiste lotnorm.
- Bij een batch toont Bezetting batch de Control Recipe met de verwachte grenzen en, bij een schaalregel, de proefberekening.

## Veelgemaakte fouten en meldingen

| Melding of situatie | Oorzaak | Oplossing |
|---|---|---|
| Numerieke parametereenheid niet expliciet gekoppeld | Parameter zonder eenheid uit de catalogus | Kies de eenheid in de catalogus (stap 9) |
| Verplichte receptfase of parameter niet gekoppeld | Stap 7 overgeslagen | Koppel fase en parameter |
| Stap hoort niet bij de route / veld hoort bij een andere stap / afwijkende eenheid | Koppeling buiten de route of verkeerd veld | Pas de route (stap 1) of het veld (stap 2) aan, of kies het goede veld |
| Schaalregel … niet uitvoerbaar | Onvolledige regel, macht buiten −10..10 of ontbrekende SI-factor | Maak de regel compleet of voeg de SI-factor toe (stap 4) |
| Gegevens zijn ondertussen gewijzigd | Iemand anders werkte tegelijk aan dezelfde revisie | Laad de pagina opnieuw en doe het opnieuw |
| Wijzigen kan niet meer | De revisie is ingediend of vrijgegeven | Maak een nieuwe revisie |

## Blokkades, uitzonderingen en escalatie

- Een vrijgegeven revisie wijzig je nooit; ook niet "even snel". Afwijken tijdens een lopende batch gaat via **Wijzigingen Control Recipe** (aanvraag door de ploegleider, goedkeuring door Engineering en/of Quality).
- Ontbreekt een middelklasse, eigenschap of kwalificatie: vraag die aan bij de Maintenance Technician of de beheerder; maak geen tijdelijke vervanger.
- Twijfel over een grens die veiligheid raakt: veiligheidsgrenzen staan buiten het MES; leg niets vast zonder akkoord van Quality.

## Versie

| Datum | Wijziging | Gevalideerde MES-versie |
|---|---|---|
| 29 november 2026 | Eerste concept (DOC6) | nog niet gevalideerd |
| 25 december 2026 | Bevinding 116 verwerkt: wie meet, doel, certificaat, bron, teller/noemer/offset, eerst product kiezen; knopnamen vergeleken met de broncode | nog niet gevalideerd |
| 29 december 2026 | Schermen van Process Engineering vernieuwd (D208): één pagina per revisie met links de onderdelen, andere namen voor onderdelen en knoppen | nog niet gevalideerd |
