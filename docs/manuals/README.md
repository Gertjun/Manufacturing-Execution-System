# Handleidingen MES (D116)

Eén centrale, versiebeheerde Markdown-bron voor de gebruikershandleidingen per rol. Hieruit komen later ook de afdrukbare PDF en de geïntegreerde hulp in de schermen; er is geen tweede, handmatige bron. Alle namen, nummers en waarden in voorbeelden zijn fictief.

## Status

| Documentatiepoort | Inhoud | Stand |
|---|---|---|
| DOC6 (fase 6) | Process Engineer, Engineering Approver, Maintenance Technician, Production Planner; engineer-stappenplan van nieuw product tot vrijgegeven Master Recipe | **Concept**, op 25 december 2026 bijgewerkt voor schema 0301 (bevindingen 9 en 116 uit W46-14). Inhoud gecontroleerd tegen de schermen en de geautomatiseerde regressies (API #148, Chrome planning en engineering). **Nog niet praktijkgevalideerd per rol**; geen gevalideerde MES-versie. |
| DOC9, DOC10, DOC12 | Zie ROADMAP en D116 | Nog niet gestart |

Wat voor DOC6 nog open staat (ROADMAP DOC6): praktijkvalidatie per rol tijdens de Windows-praktijkacceptatie fasen 4–6 (D119), daarna de gevalideerde MES-versie per handleiding invullen, screenshots van de gevalideerde applicatie, en de PDF en de geïntegreerde hulp uit deze bron. Tot die overgang blijft de bestaande korte rolhulp in de schermen (`gedeeld/hulp.ts`, D59) de hulp in de applicatie.

## Opbouw

| Bestand | Voor wie |
|---|---|
| [gedeeld/begrippen.md](gedeeld/begrippen.md) | Iedereen: begrippen (ISA-88/95) en hoe ze in de schermen heten |
| [gedeeld/werken-in-het-mes.md](gedeeld/werken-in-het-mes.md) | Iedereen: inloggen, persoonlijke sessie, bevestigen met wachtwoord, meldingen en wat te doen bij een weigering |
| [process-engineer.md](process-engineer.md) | Process Engineer: van nieuw product tot vrijgegeven Master Recipe (stappenplan) |
| [engineering-approver.md](engineering-approver.md) | Engineering Approver: beoordelen, formeel vrijgeven, intrekken, wijzigingen van een gestarte Control Recipe goedkeuren |
| [maintenance-technician.md](maintenance-technician.md) | Maintenance Technician: middelen, klassen, eigenschappen en capaciteit, technische status en stilstand |
| [production-planner.md](production-planner.md) | Production Planner: productieorders, lots (work requests), batches (job orders), bezetting, aanbieden voor werkvrijgave, dagplanning |

Elke handleiding volgt de inhoudsstandaard van D116: doel, rol en bevoegdheden, voorbereiding, stappen, invoervelden, een uitgewerkt voorbeeld, controle (validatiecriteria), veelgemaakte fouten en meldingen, blokkades en escalatie, versie.

## Bijhouden

Tijdens de ontwikkeling alleen functioneel noodzakelijke aanpassingen (D116). Verandert een scherm of een regel die hier beschreven staat, dan noteer je het wijzigingspunt in ROADMAP bij DOC6 (of de volgende documentatiepoort). Bij de praktijkvalidatie per rol: bevindingen per stap vastleggen in `docs/PRAKTIJKTESTS.md` en hier verwerken, daarna de gevalideerde versie invullen.

## Versie

| Datum | Wijziging |
|---|---|
| 29 november 2026 | Eerste concept DOC6 (schema 0186) |
| 25 december 2026 | Bevindingen 9 en 116 verwerkt; knopnamen vergeleken met de broncode van de schermen (schema 0301) |
| 25 december 2026 | Lots zonder batches toegevoegd bij Process Engineer en Production Planner (D199, schema 0302) |
| 26 december 2026 | Per receptfase batch of lot toegevoegd bij Process Engineer (D200, schema 0303) |
| 26 december 2026 | Planner: capaciteit volgens het recept en de melding over kwalificaties voor een lotfase (D201, schema 0304) |
| 26 december 2026 | Getallen met een komma en werkuitgifte in alle handleidingen (D202, schema 0305) |
