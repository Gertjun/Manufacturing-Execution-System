# Handleiding Maintenance Technician

DOC6 · concept, bijgewerkt op schema 0301 · nog niet praktijkgevalideerd (zie [README](README.md)). Lees eerst [Begrippen](gedeeld/begrippen.md) en [Werken in het MES](gedeeld/werken-in-het-mes.md).

## Doel en toepassingsgebied

Je houdt de middelen van de fabriek bij in het portaal **Maintenance**: de hiërarchie (bedrijf, site, gebied, cel, eenheid), de functionele middelen en hun klassen, de fysieke assets, eigenschappen en technische capaciteit, de technische status en de middelstilstand. Recepten vragen een middelklasse met een minimale capaciteit; planners wijzen een middel toe; bij de start van een stap controleert het systeem of dat middel niet geblokkeerd is. Een middel waarvan de technische status nog nooit is vastgelegd, is **onbekend** en krijgt geen nieuw werk.

## Rol en bevoegdheden

| Mag | Mag niet |
|---|---|
| Middelen, klassen, assets en hun koppelingen beheren binnen je scope (globaal of per gebied, via scopemapping door security) | Scopes zelf toekennen (Security Administrator, Beheer → Scopemapping middelen) |
| Eigenschappen definiëren, waarden vastleggen en een eigenschap als technische capaciteit aanwijzen | Recepten, planning of werkuitgifte wijzigen |
| Technische status vastleggen (beschikbaar / geblokkeerd) en middelstilstand bekijken; melden en beëindigen gebeurt in het invoerscherm | Een geblokkeerd middel "even" vrijgeven zonder technische reden |

De primaire rol Maintenance Technician alleen is niet voldoende voor catalogus- en statusbeheer. Daarvoor zijn de afzonderlijke rollen Resource Catalog Manager en Resource Status Manager nodig, met passende scope. De nieuwe fictieve bootstrap bevat deze voor mes.maintenance (W46-03-A). Scopemapping geeft geen recht op middelenbeheer; technisch accountbeheer staat hier los van.

Alleen lezen is er ook: technische status en stilstand zijn zichtbaar voor wie die leesrechten heeft (D118).

Met de rol Maintenance Technician lees je ook de procesregelkaarten (Process Engineering → Procesregelkaarten), voor alle middelen; productregelkaarten niet (W46-12-A, D147).

## Voorbereiding

Codes en namen van gebieden en middelen, welke klasse een middel heeft (bijvoorbeeld mixer, pers), welke eigenschap de capaciteit is en met welke eenheid uit de Eenhedencatalogus (die beheert de Process Engineer).

## Stappen

| Stap | Scherm | Wat je doet | Klaar als |
|---|---|---|---|
| 1 | Middelenbeheer → Locaties en installaties | **Knooppunt toevoegen**: code, naam, niveau en het bovenliggende knooppunt. | Het gebied staat op de goede plek in de boom. |
| 2 | Middelenbeheer → Middelklassen en Functionele middelen | **Klasse toevoegen** (code en naam), daarna **Middel toevoegen** in een gebied en **Klasse koppelen**. | Het middel heeft de klasse die het recept vraagt. |
| 3 | Middelenbeheer → Fysieke assets | **Asset toevoegen**: het echte apparaat met zijn eigen nummer. Dat moet bestaan voordat je het kunt koppelen. Daarna bij Assettoewijzingen en historie **Asset toewijzen** aan het functionele middel, met begintijd. Vervang je het apparaat, dan sluit je de oude koppeling met **Afsluiten** en een eindtijd na de begintijd. De historie blijft. | Assettoewijzingen en historie kloppen. |
| 4 | Eigenschappen en capaciteit | **Eigenschap definiëren** (code, naam, grootheid, eenheid), **Eigenschap aan middel toevoegen** met de exacte waarde en reden, en **Als technische capaciteit aanwijzen**. Een nieuwe waarde is een nieuwe revisie. | De capaciteit staat met eenheid en revisie bij het middel. |
| 5 | Technische middelenstatus | Controleer het middel en kies **Status wijzigen**: beschikbaar of geblokkeerd, met reden. Middelen zonder status staan bovenaan als "Onbekend"; een nieuw middel begint zo. | De status staat er met jouw naam, en in de historie. |
| 6 | Actuele middelstilstand | Alleen kijken: welke middelen nu stilstaan, sinds wanneer en waarom. Melden en beëindigen gebeurt op de vloer in het invoerscherm, in de stap onder **Stilstand melden** (alleen met verbinding); bij het beëindigen schrijft de medewerker op wat er is hersteld. | Na het beëindigen staat de stilstand niet meer in de lijst, wel op de middelkaart. |
| 6a | Middelkaart | Kies een middel: status, eigenschappen, stilstand en historie bij elkaar, met een periode. Alleen lezen (D187). | Je ziet wat er met het middel is gebeurd. |
| 7 | Werkstationkoppelingen | Welke pc bij welk middel hoort (voor stilstand vanaf de vloer). | De koppeling staat met begintijd. |

## Gevolgen voor de uitvoering en planning

- Een middel is alleen in te plannen als het de vereiste klasse heeft en in het gebied van het lot ligt.
- Eist het recept een minimale capaciteit, dan moet het middel een aangewezen technische capaciteit hebben in dezelfde eenheid; anders meldt de planning "capaciteit onbekend" of "onvoldoende" en blokkeert de werkuitgifte.
- Een complexe schaalregel kan een eigenschap van het toegewezen middel gebruiken; de waarde en revisie worden bij de werkuitgifte vastgelegd en daarna niet opnieuw berekend.
- Een middel met status **onbekend** houdt nieuwe werkuitgifte tegen, en de operator kan het niet kiezen in een lotstap. Werk dat al is uitgegeven, loopt door. Is zo'n middel zonder verbinding toch gebruikt en gemeld, dan beoordeelt de ploegleider dat.
- Een **geblokkeerd** middel houdt de start tegen van iedere stap van een batch waarvoor dat middel bij die receptfase is toegewezen (D128). Een lopende stap mag worden afgerond.

## Uitgewerkt voorbeeld (fictief)

Gebied KET-HAL met twee mixers KET-MIX-1 en KET-MIX-2, klasse KET-MIXER, eigenschap KET-CAP in kg met waarde 2000, aangewezen als technische capaciteit. Het recept vraagt minimaal 1000 kg: beide mixers zijn geschikt. Blokkeer je KET-MIX-1 met reden "lekkage", dan kan de operator de stap van de batch met KET-MIX-1 niet starten tot je hem weer beschikbaar zet.

## Controle (validatiecriteria)

- Bij Bezetting batch staat het middel als kandidaat, zonder waarschuwing over klasse of capaciteit.
- Na een blokkade weigert het invoerscherm de start met de reden; na vrijgeven start de stap weer.

## Veelgemaakte fouten en meldingen

| Melding | Oorzaak | Oplossing |
|---|---|---|
| Middel hoort niet bij de vereiste middelklasse | Klasse niet gekoppeld | Klasse koppelen (stap 2) |
| Middel ligt buiten het gebied van het lot | Verkeerde plek in de hiërarchie | Middel in het juiste gebied, of het lot in een ander gebied |
| Technische capaciteit vereist een positieve eindige actuele waarde | Geen of nulwaarde | Eerst een geldige waarde vastleggen, dan aanwijzen |
| Technische status van een middel onbekend | Nog nooit een status vastgelegd, bijvoorbeeld bij een nieuw middel of na een upgrade | Middel controleren en status vastleggen (stap 5) |
| Geen actuele middelenbeheerbevoegdheid | Buiten je scope | Scopemapping laten aanpassen door Security |

## Blokkades en escalatie

Twijfel over de veiligheid van een middel: blokkeren, niet wachten. Moet een gestarte batch stilgezet worden, vraag dan de ploegleider de batch vast te houden (Batchuitvoering).

## Versie

| Datum | Wijziging | Gevalideerde MES-versie |
|---|---|---|
| 29 november 2026 | Eerste concept (DOC6) | nog niet gevalideerd |
| 25 december 2026 | Bevindingen 9 en 116 verwerkt: stilstand melden op de vloer, onbekende status (D196), Afsluiten van een assetkoppeling | nog niet gevalideerd |
