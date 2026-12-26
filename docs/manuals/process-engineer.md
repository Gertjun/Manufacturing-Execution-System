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
| 3 | Process Engineering → Materiaalstamgegevens | Materiaalklasse en -definitie met eerste versie en eenheid. Kies bij een grondstof die operators invullen de **gekoppelde grondstof**; dat kan alleen bij het aanmaken (D149). Voor een berekening via materiaal: **Nieuwe dichtheid of molmassa** met waarde, eenheid van de juiste dimensie, condities (bijvoorbeeld de temperatuur) en de **bron** van de waarde. Zoek een bestaand materiaal met het zoekveld boven de lijst; revisies en eigenschappen staan onder "Revisies, dichtheid en wijzigen". | De materiaalversie staat met eenheid in de lijst. |
| 4 | Process Engineering → Eenhedencatalogus | Alleen als ze nog ontbreken: dimensie, grootheid, eenheid, conversie. Een conversie heeft een **teller** en **noemer** (samen de factor), een **offset** (een vaste waarde die erbij komt, bijvoorbeeld 273,15 van °C naar K; meestal 0) en een **bron**. Voor complexe schaalregels heeft **iedere** eenheid in die regel (invoer én uitvoer) een SI-factor nodig. | Eenheden en SI-factoren staan erin; een factor is onveranderlijk, een nieuwe waarde is een nieuwe revisie. |
| 5 | Process Engineering → Master Recipes → Nieuwe Master Recipe | Kies eerst bovenaan het **product**; daarna verschijnen zijn recepten. Vul bij **Recept aanmaken** code en naam in. De eerste conceptrevisie ontstaat meteen. Open de revisie en kies **Receptinhoud laden / vernieuwen**. Bovenaan staat een overzicht van acht genummerde onderdelen met wat er al is en wat nog ontbreekt (⚠); klik een onderdeel om het te openen, of kies **Onderdelen openklappen**. Bij een vrijgegeven revisie heet die knop **Alles openklappen** en toont hij meteen alle gegevens. | Je ziet de lege revisie in concept. |
| 6 | Procedure | **Knooppunt toevoegen** in vier niveaus: procedure, deelprocedure, bewerking, receptfase. Positie en verplicht/facultatief per knooppunt; afhankelijkheden alleen vooruit. | Elke receptfase die op de vloer gebeurt, bestaat. |
| 7 | Koppeling met de uitvoering | Per receptfase de **processtap** (alleen stappen van de route) en per parameter het **invoerveld** (alleen velden van die stap, met dezelfde eenheid). Een batch met Control Recipe volgt straks precies deze gekoppelde stappen in procedurevolgorde (D130). | Elke verplichte fase en verplichte parameter is gekoppeld. |
| 8 | Formule en materialen | **Referentieformule aanmaken**: referentiehoeveelheid en eenheid uit de catalogus; materiaalvereisten met hoeveelheid, richting en schaling. Hang elk ingaand materiaal aan de **receptfase** waarin het wordt toegevoegd, één keer per receptfase en in dezelfde eenheid als de gekoppelde grondstof; anders houdt de vrijgavecontrole het recept tegen (D184); in een lotfase alleen met een vaste hoeveelheid (D149). | De formule staat opgeslagen; geen melding "geen gekoppelde grondstof". |
| 9 | Parameters en grenzen | Onderdeel **2. Procesparameters** toont de parameters per receptfase in de volgorde van de procedure, met doelwaarde, grenzen en invoerveld al in de regel; "⚠ geen invoerveld" betekent dat een verplichte parameter nog niet gekoppeld is. **Nieuwe parameter** bij een receptfase: datatype, eenheid (uit de catalogus), frequentie, verplicht, kritisch. Dan per categorie een **voorwaarde**: doelwaarde, bedrijfstolerantie, procesgrens, specificatiegrens, statistische regelgrens; schaling vast of lineair. **Meetvelden en grenzen** (bovenaan hetzelfde onderdeel) toont elk meetveld van de gekoppelde stappen. Kies per veld: **Stapgrens overnemen**, **Eigen grens vastleggen** (vast, of meeschalend met de batchgrootte) of **Bewust geen grens** met een reden (D185). De grens uit Beheer geldt niet vanzelf. | Elke numerieke parameter heeft een eenheid uit de catalogus; ondergrens ≤ bovengrens. Geen meetveld met "⚠ nog geen keuze gemaakt". |
| 10 | Schaalregels (alleen als nodig) | **Geavanceerde schaalregels**: regel met uitvoereenheid, **Schaalinvoer toevoegen** (batchhoeveelheid, constante, doelwaarde van een andere parameter, eigenschap van het enige toegewezen middel, dichtheid of molmassa), de **Formule** in gewone notatie met de codes van de invoer en + − × ÷ ^ en haakjes (bijvoorbeeld `BATCH * AANDEEL / DICHT`; het scherm meldt meteen wat er niet klopt), en **Uitvoerkoppeling toevoegen** (doelwaarde of geplande hoeveelheid). Daarna **Proefberekening** met een geplande hoeveelheid: die rekent met dezelfde regels als de werkuitgifte en slaat niets op. | De proefberekening geeft een uitkomst in de uitvoereenheid, of de reden waarom de regel nog niet uit te rekenen is (dezelfde reden als bij de vrijgave). |
| 11 | Vereisten | **Equipmentvereiste toevoegen** met middelklasse en capaciteitseigenschap uit de catalogus en minimale capaciteit; **Personeelsvereiste toevoegen** met kwalificatie; **Instructie toevoegen** (tekst, positie, bevestigingsplicht); specificatiekoppeling; compatibiliteit met andere revisies. | Vereisten staan bij de juiste receptfase. |
| 12 | Uitvoeringskeuzes en aanpasbare instructies (optioneel) | Per numerieke parameter vooraf goedgekeurde keuzes (volledige doelwaarde, tolerantie, procesgrens); instructies van een receptfase die de ploegleider na de start mag aanpassen (D125/D126). | De keuzes staan in de lijst. |
| 13 | Lotnorm | **Lotnorm vastleggen**: aantal batches per lot (1–50) en of een afwijkend aantal goedkeuring van de ploegleider vraagt. De reden bij afwijken is altijd verplicht. | De lotnorm staat erin. |
| 13a | Lotvorming (D148) | Heeft het recept lotfasen (bijvoorbeeld PS16–PS18 in een deelprocedure "Lot maken")? Kies in onderdeel 7 de **vormingsfase** (de eerste lotfase) en per lotgrens de **grondslag**: vast, per aantal batches of per gemeten batchmassa. | Geen melding "Vormingsfase ontbreekt" of "zonder grondslag"; anders kan het recept niet worden vrijgegeven. |
| 13b | Lotstappen (D151) | Middelen in een lotfase: koppel de middelklasse; de operator kiest het middel bij de start. Materialen in een lotfase: receptschaling vast en in onderdeel 7 per materiaal de grondslag (vast, per aantal, per gemeten massa). Een grens kan ook meeschalen met een weging in een eerdere lotfase (kies die parameter als massa). Dezelfde lotstap mag twee keer voorkomen, met een eigen fasecode. | Geen melding "zonder grondslag"; geen vrijgaveblokkade over lotmaterialen of afhankelijkheden. |
| 13c | Stap per batch of per lot (D200) | Open de receptfase in Procedure. Er staat "Loopt per batch" of "Loopt per lot"; bij het koppelen is dat het voorstel uit Beheer. Met **Per lot laten lopen** of **Per batch laten lopen** wijk je daarvan af. Fasen per batch staan vóór de vormingsfase, fasen per lot erna. | De procedureboom toont per fase "per batch" of "per lot", zonder vrijgaveblokkade over de volgorde. |
| 13d | Zonder batches (D199) | Maakt dit product geen batches? Kies in onderdeel 7 **Zonder batches: rechtstreeks een lot** en bevestig. Lotnorm en vormingsfase zijn dan niet nodig; elke gekoppelde stap loopt per lot. Kies per grens en per materiaal opnieuw de **grondslag voor dit lot**: vast, met de lothoeveelheid mee, of naar een weging in een eerdere stap. Schaalregels en uitvoeringskeuzes kunnen hier nog niet. | Onderdeel 7 zegt "rechtstreeks een lot" en geeft geen melding "zonder grondslag". |
| 14 | MOC-dossier | **MOC-dossier aanmaken** (reden, impact, eventueel de vorige revisie als basis) en per gewijzigd onderdeel **Impact toevoegen**. | Er is een MOC-dossier met minstens één impact. |
| 15 | Controle vóór indienen | Bekijk de vrijgavecontrole: staat er "Inhoudelijke vrijgave geblokkeerd", los dan elke genoemde reden op (bijvoorbeeld ontbrekende koppeling, geen enkele receptfase per batch gekoppeld, eenheid niet gekoppeld, onvolledige schaalregel, ontbrekende formule). Bekijk de vergelijking met de vorige revisie. | Geen blokkades meer. |
| 16 | Formeel indienen ter beoordeling | Vink "Ik heb de vergelijking en beoordelingsvereisten gecontroleerd" aan en bevestig met je wachtwoord. De revisie gaat naar **ter beoordeling**; de inhoud is nu bevroren. | De beoordelingsronde staat bij Receptbeoordelingen. |
| 17 | Beoordeling en vrijgave | Engineering, Production en Quality beoordelen; de Engineering Approver geeft formeel vrij (zie [Engineering Approver](engineering-approver.md)). Bij afkeur gaat de revisie terug naar concept: pas aan en dien opnieuw in. | De revisie staat als vrijgegeven, met ingangsmoment. |

Een volgende wijziging begint met **Kopiëren als nieuwe revisie** bij de vrijgegeven revisie (alle receptinhoud, ook de lotinstellingen, gaat mee; besluiten, vrijgave en MOC-dossier niet) of met **Nieuwe lege conceptrevisie** (zonder inhoud). Bij de kopie staat "Kopie van … revisie …". Daarna weer stap 6–17, met de vrijgegeven revisie als basis in het MOC-dossier. Een nieuw recept op basis van een bestaand: **Kopiëren als nieuw recept**, met een eigen receptcode.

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
| Gegevens zijn ondertussen gewijzigd | Iemand anders werkte tegelijk aan dezelfde revisie | Vernieuw (Receptinhoud laden / vernieuwen) en doe het opnieuw |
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
