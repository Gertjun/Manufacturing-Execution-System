# Handleiding Maintenance Technician

DOC6 · concept, bijgewerkt op schema 0312 · nog niet praktijkgevalideerd (zie [README](README.md)). Lees eerst [Begrippen](gedeeld/begrippen.md) en [Werken in het MES](gedeeld/werken-in-het-mes.md).

## Doel en toepassingsgebied

Je houdt de middelen van de fabriek bij in het portaal **Maintenance**: de locaties (bedrijf, fabriek, gebied, lijn of cel, installatie), de middelen en hun klassen, de machines, de eigenschappen en capaciteit, de technische status en de stilstand. Een **middel** is een vaste plek in de productie, zoals Menger 3; een **machine** is het apparaat dat er nu staat. Recepten vragen een middelklasse met een minimale capaciteit; planners wijzen een middel toe; bij de start van een stap controleert het systeem of dat middel niet geblokkeerd is. Een middel waarvan de technische status nog nooit is vastgelegd, is **onbekend** en krijgt geen nieuw werk.

## Rol en bevoegdheden

| Mag | Mag niet |
|---|---|
| Middelen, klassen, machines en hun koppelingen beheren: overal, of alleen in de gebieden waar je recht voor geldt | Zelf rechten of gebieden toekennen (autorisatiebeheerder, Beheer → Rechten per gebied en middel) |
| Soorten eigenschappen toevoegen, waarden vastleggen en een waarde als capaciteit aanwijzen | Recepten, planning of werkuitgifte wijzigen |
| Technische status vastleggen (beschikbaar / geblokkeerd) en stilstand bekijken; melden en beëindigen gebeurt in het invoerscherm | Een geblokkeerd middel "even" vrijgeven zonder technische reden |

De primaire rol Maintenance Technician alleen is niet voldoende voor catalogus- en statusbeheer. Daarvoor zijn de afzonderlijke rollen Resource Catalog Manager en Resource Status Manager nodig, voor de hele fabriek of voor een gebied. De fictieve testgegevens bevatten deze voor mes.maintenance (W46-03-A). Rechten per gebied en middel geeft zelf geen recht op het beheren van middelen; accounts beheren staat hier los van.

Alleen lezen is er ook: technische status en stilstand zijn zichtbaar voor wie die leesrechten heeft (D118).

Met de rol Maintenance Technician lees je ook de procesregelkaarten (Process Engineering → Procesregelkaarten), voor alle middelen; productregelkaarten niet (W46-12-A, D147).

## Voorbereiding

Codes en namen van gebieden en middelen, welke klasse een middel heeft (bijvoorbeeld mixer, pers), welke eigenschap de capaciteit is en met welke eenheid uit de Eenhedencatalogus (die beheert de Process Engineer).

## Stappen

| Stap | Scherm | Wat je doet | Klaar als |
|---|---|---|---|
| 1 | Middelen beheren → Locaties | **Locatie toevoegen**: code, naam, soort en waar de locatie bij hoort. | Het gebied staat op de goede plek in de boom. |
| 2 | Middelen beheren → Klassen en Middelen | **Klasse toevoegen** (code en naam), daarna **Middel toevoegen** in een gebied en bij dat middel onder **Meer** kiezen voor **Klasse koppelen**. | Het middel heeft de klasse die het recept vraagt. |
| 3 | Middelen beheren → Machines | **Machine toevoegen**: het echte apparaat met zijn eigen nummer. Daarna onder **Meer** kiezen voor **Machine koppelen**, met het moment vanaf wanneer. Vervang je het apparaat, dan kies je eerst **Machine loskoppelen** en koppel je daarna de nieuwe. De geschiedenis blijft. | Bij het middel staat de juiste machine. |
| 4 | Eigenschappen en capaciteit | **Eigenschap toevoegen**: middel, eigenschap, waarde en reden, en de vraag **Is dit de capaciteit van het middel?** Alleen een waarde die je als capaciteit aanwijst, telt mee bij het plannen. Aanwijzen kan ook later, met de knop **Aanwijzen**. Een nieuwe soort eigenschap maak je onderaan. | Het middel staat niet meer in de melding "geen capaciteit". |
| 5 | Middelen en status | Klik op het middel en kies **Status wijzigen**: beschikbaar of geblokkeerd, met reden. Middelen zonder status staan bovenaan met de knop **Status vastleggen**; een nieuw middel begint zo. | De status staat er met jouw naam, en in de geschiedenis. |
| 6 | Stilstand van middelen | Alleen kijken: welke middelen nu stilstaan, sinds wanneer en waarom. Melden en beëindigen gebeurt op de vloer in het invoerscherm, in de stap onder **Stilstand melden** (alleen met verbinding); bij het beëindigen schrijft de medewerker op wat er is hersteld. | Na het beëindigen staat de stilstand niet meer in de lijst, wel in de geschiedenis van het middel. |
| 6a | Middelen en status → een middel | Status, eigenschappen, machine, pc, stilstand en geschiedenis bij elkaar, met een periode (D187, D209). | Je ziet wat er met het middel is gebeurd. |
| 7 | Pc's bij middelen | **Pc koppelen**: bij welk middel een pc staat. Alleen voor die middelen kan een operator op die pc stilstand melden. | De koppeling staat er met begintijd. |

## Gevolgen voor de uitvoering en planning

- Een middel is alleen in te plannen als het de vereiste klasse heeft en in het gebied van het lot ligt.
- Eist het recept een minimale capaciteit, dan moet het middel een aangewezen capaciteit hebben in dezelfde eenheid; anders meldt de planning "capaciteit onbekend" of "onvoldoende" en blokkeert de werkuitgifte.
- Een complexe schaalregel kan een eigenschap van het toegewezen middel gebruiken; de waarde en revisie worden bij de werkuitgifte vastgelegd en daarna niet opnieuw berekend.
- Een middel met status **onbekend** houdt nieuwe werkuitgifte tegen, en de operator kan het niet kiezen in een lotstap. Werk dat al is uitgegeven, loopt door. Is zo'n middel zonder verbinding toch gebruikt en gemeld, dan beoordeelt de ploegleider dat.
- Een **geblokkeerd** middel houdt de start tegen van iedere stap van een batch waarvoor dat middel bij die receptfase is toegewezen (D128). Een lopende stap mag worden afgerond.

## Uitgewerkt voorbeeld (fictief)

Gebied KET-HAL met twee mixers KET-MIX-1 en KET-MIX-2, klasse KET-MIXER, eigenschap KET-CAP in kg met waarde 2000, aangewezen als capaciteit. Het recept vraagt minimaal 1000 kg: beide mixers zijn geschikt. Blokkeer je KET-MIX-1 met reden "lekkage", dan kan de operator de stap van de batch met KET-MIX-1 niet starten tot je hem weer beschikbaar zet.

## Controle (validatiecriteria)

- Bij Bezetting batch staat het middel als kandidaat, zonder waarschuwing over klasse of capaciteit.
- Na een blokkade weigert het invoerscherm de start met de reden; na vrijgeven start de stap weer.

## Veelgemaakte fouten en meldingen

| Melding | Oorzaak | Oplossing |
|---|---|---|
| Middel hoort niet bij de vereiste middelklasse | Klasse niet gekoppeld | Klasse koppelen (stap 2) |
| Middel ligt buiten het gebied van het lot | Verkeerde locatie | Middel in het juiste gebied, of het lot in een ander gebied |
| Technische capaciteit vereist een positieve eindige actuele waarde | Geen of nulwaarde | Eerst een geldige waarde vastleggen, dan aanwijzen |
| Technische status van een middel onbekend | Nog nooit een status vastgelegd, bijvoorbeeld bij een nieuw middel of na een upgrade | Middel controleren en status vastleggen (stap 5) |
| Geen actuele middelenbeheerbevoegdheid | Je recht geldt niet voor dit gebied | Vraag de autorisatiebeheerder |

## Blokkades en escalatie

Twijfel over de veiligheid van een middel: blokkeren, niet wachten. Moet een gestarte batch stilgezet worden, vraag dan de ploegleider de batch vast te houden (Batchuitvoering).

## Versie

| Datum | Wijziging | Gevalideerde MES-versie |
|---|---|---|
| 29 november 2026 | Eerste concept (DOC6) | nog niet gevalideerd |
| 25 december 2026 | Bevindingen 9 en 116 verwerkt: stilstand melden op de vloer, onbekende status (D196), Afsluiten van een assetkoppeling | nog niet gevalideerd |
| 29 december 2026 | Punten 49, 113, 164 en 166 verwerkt: woorden gelijk aan de schermen, capaciteit aanwijzen bij het toevoegen (D209) | nog niet gevalideerd |
