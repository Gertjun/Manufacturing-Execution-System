# H6 – Integrale controle van fase 6.1

Stand 26 december 2026, schema 0305, testdata 0305, taakbranch `feature/phase-6-1-remainder` (eerst gedaan op schema 0303, `feature/h6-eindcontrole`). Alleen fictieve gegevens. Dit is technisch bewijs, geen acceptatie: de Windows-test en het akkoord van Geert komen hierna.

De controles zijn door Claude zelf gedaan. Er is geen onafhankelijke beoordeling geweest; Geert heeft daar toestemming voor gegeven (24 december 2026).

## Uitslag

| Onderdeel | Uitslag (lokaal, tenzij anders vermeld) |
| --- | --- |
| 132 bevindingen en 12 voorstellen | Per nummer een proef of een bekeken scherm genoemd in de [matrix](RECOVERY-6.1-MATRIX.md) |
| Databaseregels | 3456 van 3456 |
| Servertests | 170 van 170 |
| Schermproeven, met drie nieuwe onderdelen (zie hieronder) | Alle geslaagd |
| Acht schermformaten, van telefoon tot 4K | Geslaagd |
| Lotgeschiedenis: testdata, oude databasevormen en scherm | Geslaagd (zie hieronder) |
| Bijwerken vanaf schema 0020, 0035, 0129 en 0249 | Geslaagd, gegevens behouden |
| Schema gelijk aan de migraties, beheertools, namen, roadmap | Geslaagd |
| GitHub: Node 22 en 26, laptoppakket (Linux), diagrammen, documentatie | Zie het taakrapport op de PR |
| Windows | **Niet uitgevoerd** |

## Wat H6 opleverde

1. **Weigering op de werkvloer, met de echte server.** De bevindingen 48, 49, 52, 53, 73 en 74 waren alleen met een nagebootste server bewezen. `portaal/e2e/hold-race.mjs` doorloopt nu de hele keten in één browser: zonder verbinding starten terwijl de ploegleider de batch vasthoudt, weigering, zaak, vrijgeven en opnieuw starten.
2. **Eigen afwijzing blijft zichtbaar (12).** Vaste controle toegevoegd in `engineering.mjs`.
3. **Lotgeschiedenis (82, 98, 101).** Deze proeven stonden niet in de vaste reeks en waren voor het laatst op schema 0274 uitgevoerd. Er was niets stuk; alleen de verwachting in `tests/h3a/dataset.py` was verouderd door de lots zonder batches. De proeven op de testdata draaien nu mee in `tests/test_schermen.sh`.
4. **Testdata.** De plandag van batches stond in 2028 en is hersteld.
5. **Verzenden.** De knop Uitleg stond midden in de kop en staat nu naast de titel.

Los uit te voeren, omdat ze een eigen database nodig hebben: `tests/h3a/guard0250.sh`, `upgrade0021.sh` en `historical.sh` (PostgreSQL 16, niet als root), en `portaal/e2e/genealogy.mjs` direct na alleen `api.test.ts`.

## Laatste bouwpunten (D201, schema 0304)

Op verzoek van Geert zijn vóór de Windows-test ook deze punten gebouwd: #157, #188, #190, #193, #194 en #195. Proeven: `api/test/direct-lot.test.ts`, `api/test/step-level.test.ts`, `portaal/e2e/direct-lot.mjs`, `portaal/e2e/hold-race.mjs` en `invoer/e2e/execution-context.mjs`. Daarna is de volledige reeks herhaald; zie het taakrapport op de PR.

## Nacontrole (D202, schema 0305)

De eerste ronde van H6 vond per bevinding een proef of een bekeken scherm. Bij de nacontrole bleek dat dit voor acht bevindingen te dun was: 37, 51, 67, 76, 112, 115, 125 en 131 waren niet overal opgelost. Dat is hersteld en staat nu onder een vaste proef per scherm (`portaal/e2e/keyboard.mjs`) of in `clarity.mjs`. Ook K1 (werkuitgifte) is nu in de servermeldingen doorgevoerd. Nagegaan en in orde: een gewijzigde productroute laat uitgegeven batches en lots ongemoeid (W46-02-B).

De testlijsten W64 en W65 noemen samen alle 132 nummers: op het scherm te toetsen, of met de reden waarom niet.

## K7: batches en lots

| ID | Bewijs | Grens |
| --- | --- | --- |
| K7-T01 | `step-level.test.ts`, `step-level.mjs`, databaseregels | – |
| K7-T02, T04 | `direct-lot.test.ts`, `direct-lot.mjs` | – |
| K7-T03 | `direct-lot.test.ts`, databaseregels; vasthouden in `direct-lot.mjs` | – |
| K7-T05 | `direct-lot.test.ts` en `direct-lot.mjs` (vast, met de lothoeveelheid mee, na een weging) | – |
| K7-T06 | `direct-lot.test.ts` (rechten volgen het product) | – |
| K7-T07 | `direct-lot.test.ts` (keuring, afkeur, herbewerking, paspoort, certificaat) | – |
| K7-T08 | `step-level.mjs` en `hold-race.mjs` (batches), `direct-lot.mjs` (lots zonder batches, ook na opnieuw laden zonder verbinding) | Naar voren gehaald werk alleen met verbinding (D186) |
| K7-T09 | Upgradeproeven en testdata met drie werkwijzen: batches naar lot, rechtstreeks lot, en stapniveau per recept | – |
| K7-T10 | Zelfcontrole | Geen onafhankelijke beoordeling; Windows nog te doen |

## Open, en waarom dat mag

- **#158 en #162:** wensen die eerst samen worden beoordeeld; ze houden de Windows-test niet tegen.
- **Rollen zelf samenstellen (K3):** blijft uit tot de echte server wordt ingericht (D198).
- **Engels (42):** na de pilot.
- **Alleen op de laptop te bewijzen:** installeren en bijwerken op Windows, afdrukken, scanner, een pc met één gekoppeld middel (57), 4K-scherm en fabrieksnetwerk.
