# Handleiding Engineering Approver

DOC6 · concept, bijgewerkt op schema 0301 · nog niet praktijkgevalideerd (zie [README](README.md)). Lees eerst [Begrippen](gedeeld/begrippen.md) en [Werken in het MES](gedeeld/werken-in-het-mes.md).

## Doel en toepassingsgebied

Je beoordeelt een ingediende revisie van een Master Recipe namens Engineering, geeft een goedgekeurde revisie formeel vrij met een ingangsmoment, trekt een vrijgave zo nodig in, en keurt aangevraagde wijzigingen van een gestarte Control Recipe goed of af als Process Engineering moet besluiten.

## Rol en bevoegdheden

| Mag | Mag niet |
|---|---|
| Beoordelen in het domein Engineering | Een revisie van jezelf beoordelen of je eigen aanvraag goedkeuren |
| Formeel vrijgeven en intrekken (na goedkeuring door alle domeinen) | Receptinhoud wijzigen (Process Engineer) |
| Wijzigingen Control Recipe goedkeuren of afwijzen (Process Engineering) | Een gestarte batch aanpassen zonder aanvraag |

Production (bijvoorbeeld de Manufacturing Manager) en Quality (Quality Approver) beoordelen in hun eigen domein; welke domeinen nodig zijn, staat bij de revisie (beoordelingsvereisten).

## Voorbereiding

Open Process Engineering → **Receptbeoordelingen**, en open het recept waarbij "Jij beoordeelt" of "Jij kunt vrijgeven" staat. Lees bij Inhoud van het recept de reden en gevolgen en de onderdelen die je beoordeelt. De beoordeling geldt voor precies de momentopname die is ingediend.

## Stappen

| Stap | Wat je doet | Klaar als |
|---|---|---|
| 1 | Open de ronde uit de lijst. Bekijk de inhoud en in de tabel Beoordelingen wat anderen al besloten. | Je weet wat er verandert en waarom. |
| 2 | Kies onder **Jouw besluit** goedkeuren of afwijzen, geef een reden en bevestig met je wachtwoord (**Besluit vastleggen**). Afwijzen zet de revisie terug naar concept; een oude ronde is daarna niet meer te gebruiken. | Je besluit staat bij de ronde met je naam. |
| 3 | Als alle domeinen hebben goedgekeurd: onder **Recept vrijgeven** kiezen vanaf wanneer (meteen of op een later moment), reden en wachtwoord. Is het recept nog niet compleet, dan staat er wat er ontbreekt. | Melding "Recept vrijgegeven"; de revisie is vrijgegeven. |
| 4 | Intrekken (zo nodig): open de vrijgegeven ronde (vink **Ook afgeronde tonen** aan), **Recept intrekken**, reden en wachtwoord. Een ingetrokken toekomstige vervanging valt niet vanzelf terug op een andere revisie; de planner kan dan geen nieuwe batches op die revisie plannen. | De intrekking staat bij de ronde. |
| 5 | Wijzigingen Control Recipe: open de aanvraag van de ploegleider (oude en nieuwe waarde, eenheid, klasse, processtap, reden). Keur goed of af met je wachtwoord. Na de laatste vereiste goedkeuring ontstaat een nieuwe revisie van de Control Recipe; het Master Recipe verandert niet. | Melding "Geactiveerd: nieuwe revisie …" of de afwijzing staat in de historie. |

## Uitgewerkt voorbeeld (fictief)

Ronde van KET-RECEPT revisie 1 (MOC "nieuw product in de keten"). Engineering keurt goed, daarna Production en Quality. Je geeft direct vrij met reden "Fictieve vrijgave keten". De planner ziet de revisie bij Lot toevoegen met lotnorm 3. Later vraagt de ploegleider voor batch B-2026-0001 de procesgrens DRUK 70–90 bar → 72–88,5 bar (klasse 3); jij keurt goed en de Control Recipe krijgt revisie 3, terwijl vrijgave- en startbaseline blijven.

## Controle (validatiecriteria)

- Je besluit en de vrijgave staan op jouw naam met reden; de vrijgave heeft het verwachte ingangsmoment.
- Bij twee goedkeuringen op één wijzigingsaanvraag zijn het twee verschillende personen.

## Veelgemaakte fouten en meldingen

| Melding | Oorzaak | Oplossing |
|---|---|---|
| Geen geldige bevoegdheid | Ander domein of product buiten je scope, of je eigen indiening | Laat de juiste beoordelaar besluiten |
| Gegevens zijn ondertussen gewijzigd | De ronde is intussen vervangen of al besloten | Vernieuw; beoordeel de actuele ronde |
| Geen formele vrijgaveactie beschikbaar | Nog niet alle domeinen goedgekeurd | Wacht op de andere beoordelaars |

## Blokkades en escalatie

Twijfel over veiligheid of kwaliteit: afkeuren met reden, niet "voorwaardelijk goedkeuren". Een fout in een vrijgegeven revisie herstel je met een nieuwe revisie onder MOC, niet door intrekken alleen.

## Versie

| Datum | Wijziging | Gevalideerde MES-versie |
|---|---|---|
| 29 november 2026 | Eerste concept (DOC6) | nog niet gevalideerd |
| 25 december 2026 | Knopnamen vergeleken met de broncode van de schermen; geen inhoudelijke wijziging | nog niet gevalideerd |
