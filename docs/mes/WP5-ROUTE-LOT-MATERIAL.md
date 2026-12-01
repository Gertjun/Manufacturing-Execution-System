# Fase 6.1 WP5 — Route, lot en materialen

Status 1 december 2026: bronanalyse en ontwerpvoorstel, geen technische of fysieke acceptatie. Basis `e790d8877ed456cae48c58bf80cb8443fac049f4`, schema 0187, PR #18. Bevindingen W46-02-B/C/D/F/G. W46-02-A blijft WP6.

## Vastgestelde beperkingen

- B/C: 0172/0173 koppelen receptfase aan processtap en parameter aan veld; 0172 heeft UNIQUE(recipe_version_id, veld_id). 0185 batch_route groepeert op processtap_id, waardoor herhaalde toepassingen samenvallen. Batchroute gebruikt procedurepositie uit de MBR en CR-stappen, maar batch_route_vorige/eerste en batch_klaar_voor_lot gebruiken actuele processtap.niveau. Zonder gekoppelde CR-stappen valt batch_route terug op productroute. Dit is geen volledige bevriezing. Historische legacy-batches expliciet onderscheiden van nieuwe MES-uitvoering.
- D: 0185 work_request_form_lot legt lot_route als codes uit actuele productroute vast; controleer_stapregistratie gebruikt voor lotregistratie nog in_route/route_vorige op product. Lot-Control Recipe is onveranderlijk, maar geen afdwingbare bron voor de lotroute. Werkelijke lotgewichtgrenzen nog niet geverifieerd; geen bewijs dat een vaste vier-batchgrens altijd wordt toegepast.
- F/G: tools/testdata/stam.ts bouwt eenhedencatalogus, middelen en kwalificaties, maar geen materiaalcatalogus; recept.ts vulVersie maakt een referentieformule 400 kg zonder materiaalvereisten. Geen bewijs van materiaalafhankelijkheden in de referentieketen. Bestaande legacy-grondstoffen niet automatisch identificeren met materiaaldefinities op basis van naam/code.

## Normkader en scope

ISA-88 onderscheidt procedure, unit procedure, operation en phase, Master Recipe en batchspecifieke Control Recipe; ISA-95 onderscheidt materiaaldefinities, resources en operations-context. Zie https://www.isa.org/standards-and-publications/isa-standards/isa-88-standards en bestaand ISA-CONFORMANCE.md. De onderstaande relationele modellering, work request als toekomstig lot en Lot-Control Recipe zijn projectkeuzes, geen letterlijke normeisen. Geen formele normconformiteitsclaim.

## Ontwerpcontract (voorgesteld op basis van akkoord W46-02-C)

1. Processtap is herbruikbare definitie, niet uitvoeringsidentiteit. Receptfase/toepassing heeft stabiele eigen ID, positie, expliciet batch- of lotniveau, en eventueel functie lotvorming. Velddefinitie mag in meerdere toepassingen terugkomen; parameterbinding is toepassingsgebonden. Herhaling is geen herbewerking; poging blijft afzonderlijk.
2. Vrijgegeven MBR bevat procedure en toepassingsniveau; werkvrijgave bevriest uitvoerbare batch- en toekomstige lotprocedure met identiteit, volgorde, vereisten, veldkoppelingen en toepasselijke grenzen. Geen stille fallback voor nieuwe MES-recepten. Wijzigingen alleen via bestaande gecontroleerde revisieprocedures; uitgevoerde stappen en records behouden.
3. Bij lotvorming controleer compatibiliteit van batchrevisies en lotprocedure; tegenstrijdige lotroutes blokkeren tot expliciet goedgekeurde oplossing. Lot-Control Recipe bevat afdwingbare lottoepassingen, daadwerkelijke samenstelling, norm, afwijkingsreden, actor en herkomst. Geen actuele productroute als uitvoeringsbron voor gevormd MES-lot.
4. Administratieve groepering en fysieke samenvoeging niet gelijkstellen. Schaling van lotparameters expliciet per parameter: fixed, werkelijk aantal, werkelijke massa of andere bewezen regel met eenheid. Geen generieke vermenigvuldiging van alle grenzen met aantal batches. Ontbrekende benodigde massa/regel blokkeert betreffende uitvoering; geen stilzwijgende nominale fallback.
5. Materiaaldefinitie/revisie en eenheid expliciet aan toepasselijke receptfase/formule koppelen. Alleen vereisten die procesinhoud nodig heeft verplicht; geen kunstmatige materiaalplicht voor elke fase. Voor materiaalgebonden uitvoering vastgelegde identiteit, hoeveelheid, richting en afhankelijkheid nodig; feitelijke lotverbruikregistratie, volledige genealogie, voorraad en massabalans blijven fase 9 (#143). Geen automatische legacy-mapping; expliciete gecontroleerde mapping en rapportage van ontbrekende koppelingen.
6. Uitbreiding representatieve fictieve testdata via persoonlijke API: materiaalclassificatie, RAW/ADD/FIN, revisies, SI-massa, formule en toepasselijke fasevereisten. Bestaande vaste dataset niet herschrijven of historische vrijgavebewijzen aanpassen; nieuwe fixture apart genereren/valideren en pakketupgrade vanaf 0186 bewaren.

## Implementatievolgorde en poorten

| Deel | Werk | Verificatie |
|---|---|---|
| WP5.1 | Inventarisatie alle route-/niveau-/veldgebruikers (DB, API, offline, werkvoorraad, planning, kwaliteit, certificaten) en bestaande regressies | Volledige call-site-matrix, legacy-/MES-grens |
| WP5.2 | Expliciete recepttoepassingen en bevroren uitvoeringsidentiteit; migratie en gecontroleerde koppelingen | PS3 tweemaal onafhankelijk; PS14 batch/lot per recept; upgrade zonder historische mutatie |
| WP5.3 | Lotprocedure afdwingen en grenzen op juiste grondslag | Routewijziging na vrijgave/vorming; incompatibele lotroutes geweigerd; afwijkende aantallen en massa, vaste grens onveranderd |
| WP5.4 | Materiaalfixture en toepasselijke materiaalafhankelijkheden | Materiaalrevisie, eenheden, ontbrekende mapping/vereisten; geen impliciete materiaalkeuze |
| WP5.5 | Integrale regressie en fysieke hertest | SQL/API/Chrome/offline, planning/kwaliteit/lot, Windows upgrade 0186, W46-02 en W46-10 |

Geen nieuwe schemawijziging in deze ontwerpcommit. Nog open: volledige call-site-inventarisatie, exacte migratiestrategie voor bestaande CR/lotrecords, lotgrensbron per veld en concrete API-/UI-contracten. Geen fase 7 of 9 vooruitbouwen, geen reset, merge of release.
