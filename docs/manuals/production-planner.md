# Handleiding Production Planner

DOC6 · concept, bijgewerkt op schema 0305 · nog niet praktijkgevalideerd (zie [README](README.md)). Lees eerst [Begrippen](gedeeld/begrippen.md) en [Werken in het MES](gedeeld/werken-in-het-mes.md).

## Doel en toepassingsgebied

Je zet de vraag om in uitvoerbaar werk in **Planning → Productieorders en werkuitgifte**: productieorder, lot (work request) met de lotnorm van een vrijgegeven recept, batches (job orders) met hoeveelheid, tijd, middelen en personeel. De ploegleider geeft de batches uit; dan krijgen ze hun batchnummer en Control Recipe. Daarnaast plan je per dag en stap (Stappen plannen) en houd je de capaciteit bij.

Sinds D130/L4 (#147) ontstaan nieuwe batches **alleen** bij de werkuitgifte. De Weekplanning (vroeger Batches plannen) toont per dag de batches; nieuwe maken kan daar niet meer. Lotvoorstellen bestaan niet meer (D191): welke batches bij elkaar horen, kies je bij Productieorders en werkuitgifte.

## Rol en bevoegdheden

| Mag | Mag niet |
|---|---|
| Productieorders, lots en batches aanmaken, wijzigen en annuleren zolang ze niet uitgegeven zijn | Werk uitgeven (ploegleider, of iemand met een delegatie daarvoor) |
| Middelen en personeel per batch plannen (Bezetting) | Uitgegeven werk intrekken (Manufacturing Manager) of gestart werk wijzigen |
| Stappen plannen, capaciteit per stap en afwijkende dagen | Recepten of routes wijzigen (Process Engineer) |

## Voorbereiding

Een vrijgegeven receptrevisie voor het product (zie [Process Engineer](process-engineer.md)), het gebied, de middelen met capaciteit (zie [Maintenance](maintenance-technician.md)) en wie gekwalificeerd is.

## Stappen

| Stap | Wat je doet | Klaar als |
|---|---|---|
| 1 | **Nieuwe productieorder**: product, gevraagde hoeveelheid (met een komma, bijvoorbeeld 82,5), eenheid, gereed op, prioriteit. Daarna **Vrijgeven voor planning**. | De order staat als "Vrij voor planning". |
| 2 | Weet je al welke batches samen een lot worden? **Lot toevoegen**: gebied en lotnorm (receptrevisie met het normale aantal batches). | Het lot (WR-…) toont "Lotnorm … batches · gepland 0". Zijn de lotnummers van het product ingesteld (Planning → Producten), dan staat het lotnummer er meteen bij. |
| 3 | **Batch toevoegen** bij het lot, of **Batch toevoegen zonder lot** als het lot nog niet bekend is (kies dan zelf het gebied). Per batch: receptrevisie, hoeveelheid, begin en eind. Het recept moet op het geplande begin de effectieve vrijgave zijn. | De batch (JO-…) staat met "Nog geen nummer · Gepland". |
| 3a | Heeft het product een recept zonder batches (D199)? Kies **Lot zonder batches toevoegen**: gebied, receptrevisie, hoeveelheid van het lot, begin en eind. Bezetting, controle en uitgifte gaan daarna net als bij een batch. Na de eerste uitgifte staan recept en hoeveelheid vast; de tijd kan nog wijzigen na intrekken. | Het lot staat er meteen met zijn lotnummer. |
| 4 | **Bezetting** per batch: per middelenvereiste een middel kiezen en Toevoegen; per personeelsvereiste een gekwalificeerde persoon (of zonder naam). Achter een middel of persoon staat wanneer die al ander werk heeft; kiezen mag nog. In het orderoverzicht zie je per batch of de bezetting rond is. Controleer **Waarschuwingen** (ontbrekend middel of personeel, technische status of capaciteit onbekend, te weinig capaciteit, overlap, kwalificatie) en **Berekeningen** (proefberekening van complexe schaalregels; zonder of met meer dan één middel lukt die niet en noemt de reden). | Geen waarschuwingen; de proefberekening toont een uitkomst binnen de procesgrens. |
| 5 | Vink de batches aan en kies **Gekozen batches controleren** (D155). Je ziet per batch waarom hij niet uitgegeven kan worden, of "Klaar voor uitgifte door de ploegleider". Uitgeven zelf doet de ploegleider ("Bevestig uitgifte van …" met wachtwoord). Is de geplande tijd al voorbij, dan staat er een waarschuwing. | Na de uitgifte staat het batchnummer erbij en status "Uitgegeven". |
| 6 | Na de uitgifte: Bezetting toont de **Control Recipe** (revisie 1, vrijgavebaseline) en de vastgelegde herleiding van berekeningen. Wijzigen kan alleen na intrekking door de Manufacturing Manager; het batchnummer blijft bij intrekken en opnieuw uitgeven. | — |
| 7 | Wijzigen en annuleren: een batch die nog niet is uitgegeven, verplaats je met **Tijd wijzigen**; controleer hem daarna opnieuw. Een geplande batch annuleer je met reden; een lot zonder open batches met **Lot annuleren**. Met **Lot kiezen** of **Ander lot** deel je een batch in of om, ook als hij al loopt of klaar is en ook bij een lot van een andere order met hetzelfde product. Wisselen vraagt een reden en kan tot het lot is gevormd; de ploegleider mag dit ook. Een lot vormt pas een lot als geen batch meer gepland, uitgegeven of in uitvoering is. | De batch staat als geannuleerd. |
| 8 | **Stappen plannen** per dag en stap: Toevoegen, volgorde, opmerking. Een ⚠ betekent dat de vorige stap niet op tijd is, niet bij de route hoort of de stap te vol is; plannen mag dan toch. In de lotstap plan je niets apart. | De operator ziet de planning bovenaan in het invoerscherm. |
| 9 | **Capaciteit**: per product en stap wat een stap aankan (kg per uur, dag of maand) en afwijkende dagen. Of een stap per batch of per lot telt en hoeveel batches in een lot gaan, komt uit het vrijgegeven recept. | Geen "nog invullen" meer voor de stappen die je plant. |

## Uitgewerkt voorbeeld (fictief)

Order 3000 kg PRD-A, lot WR-… in KET-HAL met lotnorm 3 (goedkeuring bij afwijking), drie batches van 1000 kg. Batch 1 en 2 krijgen mixer KET-MIX-1 en KET-MIX-2 en operator A; de controle toont dat batch 3 zonder middelen niet uit te geven is. De ploegleider geeft batch 1 en 2 uit (B-2026-0001 en -0002); jij annuleert batch 3 met reden "grondstof op". Na de uitvoering vormt de operator in de lotstap het lot uit 2 batches met reden; de ploegleider keurt dat in hetzelfde venster goed met eigen naam en wachtwoord.

## Controle (validatiecriteria)

- Elke uitgegeven batch heeft een batchnummer, een Control Recipe CR-<batchnummer> en een historie met wie wat deed.
- De Weekplanning toont per dag de starts tegen de capaciteit; er is geen knop meer om daar batches te maken.

## Veelgemaakte fouten en meldingen

| Melding | Oorzaak | Oplossing |
|---|---|---|
| Receptrevisie is op het geplande begin niet de effectieve vrijgave | Begin vóór de vrijgave of na intrekking | Begin later zetten of een geldige revisie kiezen |
| lotregel / aantal past niet | Lotnorm wijkt af van het recept | De lotnorm van de receptrevisie overnemen |
| Middel hoort niet bij de vereiste middelklasse / ligt buiten het gebied | Verkeerd middel | Een kandidaat uit de lijst kiezen |
| Niemand heeft een geldige kwalificatie voor een lotfase van dit recept | De lotfase vraagt een training die nu niemand heeft | Laat Kwaliteit of de beheerder de kwalificatie regelen, of laat Process Engineering het recept nakijken |
| Dit product heeft geen lotnummering | Lot zonder batches, maar de nummering ontbreekt | Stel de lotnummers in bij Planning → Producten |
| De samenstelling van een gevormd lot ligt vast | Het lot is al gevormd | Wisselen kan niet meer; overleg met Kwaliteit |
| De batch is intussen anders ingedeeld | Een collega was je voor | Vernieuw het scherm en kijk opnieuw |
| Batches plannen maakt geen nieuwe batches meer (D130) | Oud scherm of oude koppeling | Werk via Productieorders en werkuitgifte |
| Technische status van een middel onbekend | Maintenance heeft het middel nog niet gecontroleerd | Vraag Maintenance de status vast te leggen, of kies een ander middel |
| Middelen van vrijgegeven werk wijzigen alleen na intrekking | Batch is al uitgegeven | Laat de Manufacturing Manager intrekken |

## Blokkades en escalatie

Kan een batch niet uitgegeven worden door een blokkade (middel geblokkeerd, recept ingetrokken, berekening buiten grens): los de oorzaak op bij de Maintenance Technician of Process Engineer; werk er niet omheen met een ander product of een vervangend middel zonder overleg.

## Versie

| Datum | Wijziging | Gevalideerde MES-versie |
|---|---|---|
| 29 november 2026 | Eerste concept (DOC6) | nog niet gevalideerd |
| 25 december 2026 | Werkuitgifte als woord, bezetting en tijd, onbekende middelstatus (D196) | nog niet gevalideerd |
