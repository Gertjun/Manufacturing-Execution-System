# Fase 5 — Planning & Dispatching: ontwerpcontract 117.1

Historische ontwerpbaseline 117.1 (schema 0161; vóór DDL/API/runtime). Latere implementatie en bewijs staan onder de afzonderlijke historische mijlpalen; raadpleeg ROADMAP en ACCEPTANCE-CRITERIA voor actuele scope. Basis feature/mes-phase-5 `e47dcd8645ceeac04b14d8cddda218808c84fb20`, base main `3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869`, schema 0161 (108 tabellen, 229 verbanden). Leidende besluiten: D89 (A06/A09, M01–M12, P06, R04/R11), D98, D99, D101, D106, D109, D110, D115, D117–D119. ROADMAP blijft enige planning, DATA-MODEL het conceptuele model. Geen formele ISA-conformiteitsclaim: de vertaling hieronder is een ontwerpbeoordeling op basis van openbare ISA-95/OPC UA-modellen.

## 1. Gap-analyse (schema 0161)

| Bestaand | Rol vandaag | Behandeling in fase 5 |
|---|---|---|
| `batch` (`bron` operator/planner, `status` gepland…vervallen, `geplande_dag`, `volgorde`, `gepland_door`) | Legacy batchidentiteit, planner- en operatorbatches | Blijft de enige batchidentiteit en uitvoeringsanker. Nieuwe koppeling uitsluitend additief (expand, D18/D23). Geen hernummering of backfill. |
| `lot`, `lot_voorstel`, `lot_voorstel_batch` | Legacy lot en voorstel (vaste combinatie batches, D55 één product) | Lot blijft feitelijke identiteit. Lotplanning (#118) verwijst ernaar; voorstel blijft tijdelijke PoC-route. |
| `stapplanning`, `capaciteit_stap`, `rooster`, `ploeg` | Dagplanning per processtap, capaciteit per stap/product, rooster | Tijdelijke PoC-planning. Geen uitbreiding (D99). Lezen voor overgang en vergelijking; zie besluitpunt B4. |
| `planning.manage` (production_planner), `execution.batch.create` / `execution.lot.create` (operator, shift_supervisor) | Legacy planner- en operatorroutes onder MES-permissions (D101) | Blijven werken tot fase 6 #120 (D98). Nieuwe permissions apart, geen verruiming. |
| `master_recipe`, `recipe_release`, `recipe_effective_release(recipe, at, known_at)`, `recipe_lot_rule`, `recipe_compatibility_rule` | Vrijgegeven MBR-revisies met ingangsdatum, lotnorm 1–50, gericht incompatibiliteitsverbod | Planning kiest altijd een exact vrijgegeven revisie via de bestaande selectiefunctie; geen eigen selectielogica. |
| `equipment*`, `equipment_capability*`, `equipment_capacity`, `equipment_status_history`, `equipment_workstation`, `resource_*_scope` | Fase-4-middelen, eigenschappen, capaciteit, status, werkstations en scope | #118 leest deze; geen kopie. Dispatch toetst status; planning waarschuwt alleen. |
| `qualification`, `personnel_qualification`, `recipe_personnel_requirement` | Kwalificaties en receptvereisten | #118 toetst vereisten bij dispatch; rooster is geen bewijs van inzet (D32/D76). |
| `quantity_kind`, `measurement_unit` | Eenhedencatalogus (#141) | Alle geplande hoeveelheden met expliciete cataloguseenheid, exacte numeric. Geen conversie (D106/D117). |

Conclusie: het ISA-95-planningsdomein (production_order, work_schedule, work_request, job_order, job_dispatch, job_response) ontbreekt volledig. Het wordt nieuw opgebouwd in Engelse namen (D89); legacy blijft beschermd en ongewijzigd tot de afgesproken omschakeling.

## 2. Entiteiten, relaties en cardinaliteiten

Vertaling naar het ISA-95 operations-schedulemodel (projectkeuze):

| Entiteit | Betekenis | Belangrijkste velden | Cardinaliteit |
|---|---|---|---|
| `production_order` | Vraag van niveau 4 of handmatig: wat, hoeveel, wanneer gereed | UUID, stabiele code `PO-JJJJ-NNNN`, `product_id`, gevraagde hoeveelheid (numeric > 0) + `measurement_unit_id`, `due_at`, optionele externe referentie (tekst, geen koppeling), prioriteit, status, `change_no` | 1 product; 0..n work requests |
| `work_schedule` | Gepubliceerde planning voor een periode en gebied | UUID, code, `hierarchy_id` (area of cell uit `equipment_hierarchy`), halfopen periode `[period_from, period_until)`, status, revisienummer | 0..n work requests; per gebied geen overlappende gepubliceerde periodes (GiST-exclusie, zoals 0132) |
| `work_request` | Eén lot-eenheid binnen een order: wat samen één lot wordt | UUID, `production_order_id`, `work_schedule_id`, gepland aantal batches (1–50), toegepaste lotnorm-bron, afwijkingsreden, status | Precies 1 order, precies 1 schedule; 1..n job orders |
| `job_order` | Eén planbaar werkpakket = één batch op één MBR-revisie | UUID, code, `work_request_id`, `recipe_release_id` (exacte vrijgave), geplande hoeveelheid + eenheid, gepland venster `[planned_start, planned_end)`, volgorde, status, `change_no` | Precies 1 work request; 0..n middel-/personeelsaanwijzingen (#118); 0..1 actieve dispatch (#119); 0..1 batch |
| `job_order_equipment_plan` (#118) | Voorlopige middelaanwijzing per receptvereiste | `job_order_id`, `recipe_equipment_requirement_id`, `equipment_id`, venster | Per vereiste ≤ benodigd aantal; geen overlap per middel bij gepubliceerde planning (waarschuwing, geen blokkade, zie §5) |
| `job_order_personnel_plan` (#118) | Voorlopige kwalificatiebehoefte en optioneel persoon | `job_order_id`, `recipe_personnel_requirement_id`, optioneel `gebruiker_id` | Geen bewijs van werkelijke inzet |
| `job_dispatch` (#119) | Werkvrijgave: onveranderlijk feit | `job_order_id`, persoonlijke actor, `released_at`, `valid_until`, werkstation-/gebiedsscope, reden bij spoed, `request_id` (idempotentie) | Meerdere per job order in tijd, maximaal één niet-ingetrokken |
| `job_dispatch_revocation` (#119) | Intrekking als afzonderlijk feit | `job_dispatch_id` uniek, actor, tijd, reden | 0..1 per dispatch |
| `job_response` (#119) | Terugmelding: wat feitelijk gebeurde | `job_order_id`, `batch_id`, status (started/completed/aborted), tijdstip, bron | 0..n per job order, append-only |
| `*_status_history` | Statushistorie per order, request en job | van, naar, actor, tijd, reden | Append-only |

Lot (#118): een `work_request` met n job orders wordt bij lotvorming één feitelijk `lot`. De koppeling `work_request.lot_id` ontstaat pas bij lotvorming, niet bij planning. Gemengde MBR-revisies van hetzelfde product binnen één work request zijn toegestaan, tenzij `recipe_compatibility_rule` in één van beide richtingen een verbod bevat (bestaand uitgangspunt R11/0107). Een work request bevat uitsluitend job orders van het product van de order (D55).

Batchidentiteit (D98): `batch` krijgt een nullable `job_order_id` (uniek, FK). Een batch met `job_order_id` ontstaat uitsluitend via de dispatchfunctie (#119); het systeem geeft het batchnummer uit. Bestaande batches blijven NULL; geen verzonnen koppelingen.

## 3. Stabiele identiteiten

- UUID is de technische identiteit; codes (`PO-`, `WS-`, `WR-`, `JO-` + jaar + volgnummer) worden door de database uitgegeven, uniek en onveranderlijk. Geen hergebruik na annulering.
- Product, receptvrijgave, middel, eenheid en gebied worden met ID vastgelegd, nooit als tekst. Weergavenamen worden bij lezen opgehaald; besluitbewijs bewaart de exacte ID's.
- Batchnummer blijft het bestaande formaat `B-JJJJ-NNNN` uit dezelfde reeks, zodat oudere invoerschermen en lijsten werken.

## 4. Statusovergangen

Alle overgangen via expliciete databasefuncties met persoonlijke actor, verwachte `change_no`, reden waar aangegeven en historierecord in dezelfde transactie. Geen directe tabelrechten voor `mes_app`.

| Entiteit | Overgangen |
|---|---|
| production_order | `draft → released` (planbaar); `released → closed` (handmatig na afronding of annulering resterend werk); `draft/released → cancelled` (reden verplicht; alleen zonder actieve dispatch). Voortgang (gepland/vrijgegeven/gereed) is afgeleid, niet opgeslagen. |
| work_schedule | `draft → published → superseded`; nieuwe revisie vervangt de vorige expliciet. Gepubliceerde inhoud is bevroren; wijzigen = nieuwe revisie. |
| work_request | `planned → lot_formed` (#118, koppeling lot) of `cancelled` (reden). |
| job_order | `planned → dispatched` (#119) `→ in_execution → completed` (afgeleid uit job_response, fase 6 vult in); `dispatched → planned` alleen via intrekking zonder gestarte batch; `planned → cancelled` (reden). Na batchstart geen intrekking meer via planning; dat wordt een operationele hold (fase 6/8). |

## 5. Recept- en productversies

- Bij aanmaken van een job order wordt de effectieve vrijgave gekozen met `recipe_effective_release(recipe, planned_start, now())`. Kiest de planner een andere vrijgegeven revisie, dan moet die op `planned_start` effectief zijn; anders weigering. Geen terugval naar een ingetrokken of vervangen revisie.
- Bij dispatch wordt opnieuw getoetst op het dispatchmoment en het geplande begin: ingetrokken of niet meer effectief = dispatch geweigerd met gestructureerde code; de job order blijft bewaard ter herplanning. Geen stilzwijgende vervanging door een nieuwere revisie.
- Een nieuwe MBR-revisie verandert bestaande job orders niet. Control Recipe-afleiding is fase 6 (#120); fase 5 legt alleen de exacte `recipe_release_id` vast.
- Geplande hoeveelheid in de eenheid van de referentieformule van die revisie; een andere eenheid wordt geweigerd (D117, geen conversie). Schaalberekening volgt #142.

## 6. Autorisatie en functiescheiding

Nieuwe permissions (domein operations), geen automatische grants, geen uitbreiding van bestaande rollen behalve de hieronder voorgestelde roltoewijzing (zie B2):

| Permission | Voorstel rol | Scope |
|---|---|---|
| `planning.order.manage` | production_planner | product |
| `planning.schedule.manage` / `planning.schedule.publish` | production_planner | area (via bestaande `resource_area_scope`) |
| `dispatch.release` | shift_supervisor; `work_release_delegate` (afzonderlijk toe te kennen aan planner of manager, D121) | area + product |
| `dispatch.preview` | production_planner, manufacturing_manager (controle vooraf zonder vrijgeven, D155, 0259) | area + product |
| `planning.lot.assign` | production_planner, shift_supervisor (batches indelen in een lot, D188, 0295) | area + product, van de batch én van het lot |
| `dispatch.revoke` | shift_supervisor, manufacturing_manager | area + product |
| `planning.read` | planner, supervisor, manager (operatorprojectie volgt #119) | area/product |

Functiescheiding: technische en securityrollen krijgen geen planningsrechten (bestaande policy). Spoed (D98) gebruikt dezelfde dispatchfunctie met verplichte spoedreden; geen omweg. Herbevestiging van identiteit (wachtwoord, zoals 0120/0123) bij dispatch, intrekking en annulering van een order met vrijgegeven werk; voorstel in B3.

## 7. Transactiegrenzen en concurrentie

- Eén transactie per handeling, via `execution_bind_transaction` (0129) met exclusieve accountlock.
- Vaste lockvolgorde om deadlocks te voorkomen: production_order → work_schedule → work_request → job_order → receptidentiteit (`master_recipe` rij, gelijk aan 0123) → equipment (oplopende UUID).
- Optimistische `change_no` per order, schedule en job order; verouderde teller = 409, geen wijziging.
- Dispatch is idempotent op `request_id` (uniek); herhaling met dezelfde inhoud geeft hetzelfde resultaat, met andere inhoud 409.
- Uitgifte batchnummer en dispatchrecord in dezelfde transactie; rollback laat geen gat dat als batch zichtbaar is (nummergaten zijn toegestaan en worden niet hergebruikt).
- Gelijktijdige dispatch van dezelfde job order: exact één slaagt (gedeeltelijke unieke index op niet-ingetrokken dispatch), zoals de bestaande release-racetests.

## 8. Historische traceerbaarheid

Statushistorie append-only; dispatch en intrekking onveranderlijk; gepubliceerde schedulerevisies bevroren; audit via bestaande `log_config` met persoonlijke actor. Geen delete op gebruikte identiteiten. Planning op peilmoment reproduceerbaar uit revisie + historie. Legacy batches, stapplanning en lotvoorstellen blijven ongewijzigd en leesbaar.

## 9. Aansluiting op bestaande planning en PoC

- D191 (schema 0298): lotvoorstellen en de lotvorming zonder recept zijn weg; historie blijft. Weekplanning, Stappen plannen en capaciteit blijven.
- D120: legacy `planning.ts`, `stapplanning`, plannerbatches en lotvoorstellen blijven werken in fase 5 (D99, geen voortijdige verwijdering). Geen nieuwe functies erop en geen tweede vrijgavelogica. Detailplanning en werkvrijgave blijven gescheiden activiteiten.
- Omzeilingsguard (D120): legacy batch-, planning- en lotfuncties weigeren mutaties op batches met `job_order_id` en op job orders buiten de vrijgavefuncties om (aanmaken, starten, verplaatsen, vervallen, lotvorming). Afgedwongen in de database, getest als F5-119-N (legacyomzeiling). Bestaande batches zonder `job_order_id` blijven ongewijzigd werken.
- Integratie en harmonisatie van de dagplanning met het nieuwe model: vervolgwerkpakket #147.
- Nieuwe planning schrijft niet in `stapplanning`. Het Planning-portaal krijgt een nieuw blok "Productieorders en werkvrijgave" naast de bestaande dagplanning (centrale portaalregistratie, B+).
- Operatorroute zonder werkopdracht blijft tot fase 6 #120 bestaan; die sluit de route bij omschakeling. In fase 5 toont het invoerscherm vrijgegeven werk als extra keuze (alleen lezen + starten van een dispatch-batch via bestaande startfunctie), niet als vervanging. Oudere offline wachtrijen blijven geldig.
- W09-UX02 (openstaande staptoewijzingen, planbaar versus nog niet gereed) wordt ontwerpinput voor het nieuwe overzicht; W09-UX01 alleen voor zover het nieuwe model de bron levert.

## 10. Uitvoeringsvolgorde

| Stap | Inhoud |
|---|---|
| 117.1 | Dit ontwerpcontract en besluitpunten B1–B5 |
| 117.2 | Migratie: intern fundament production_order, work_schedule, work_request, job_order + historie; geen app-grants |
| 117.3 | Persoonlijke mutatiefuncties, permissions, ACL, audit; SQL-regressies |
| 117.4 | API `/planning/orders…` en OpenAPI; API-regressies |
| 117.5 | Planning-portaal: orders, schedules, job orders (B+); Chrome-regressie |
| 118.1–118.5 | Lotplanning en lotnorm, middel- en personeelsaanwijzing, capaciteitstoets (waarschuwingen), regressies |
| 119.1–119.5 | Dispatch, intrekking, batchuitgifte, job response, orderhistorie, invoerscherm-keuze, regressies |
| 5.A | Integrale audit, testreview, databasedocumentatie, acceptatie-test, diagramcontrole |

## 11. Acceptatiecriteria (voorgestelde test-ID's)

Positief: F5-117-A01 order met exacte hoeveelheid/eenheid; A02 codes uitgegeven en onveranderlijk; A03 schedule-periode en publicatie; A04 job order op effectieve vrijgave; A05 statusovergangen met historie en audit; A06 persoonlijke scope; A07 schone installatie en upgrade 0161 → nieuw.

Negatief: F5-117-N01 andere eenheid of niet-eindige/≤0 hoeveelheid geweigerd; N02 niet-vrijgegeven, ingetrokken of nog niet effectieve revisie geweigerd; N03 product van job ≠ product order; N04 overlappende gepubliceerde schedule in hetzelfde gebied; N05 wijziging gepubliceerde schedule; N06 verouderde `change_no` (409, niets gewijzigd); N07 zonder grant, verkeerde product-/gebiedsscope, ingetrokken grant tijdens wachten op lock (zoals F4-115-E06); N08 directe tabelmutatie als `mes_app`; N09 annuleren met actieve dispatch; N10 geen automatische koppeling van legacy batches.

#118: F5-118-A/N gemengde revisies toegestaan, incompatibel verbod beide richtingen geweigerd, lotnorm 1–50 met verplichte afwijkingsreden en goedkeuring waar receptregel dat eist, capaciteit/beschikbaarheid alleen waarschuwing bij planning, onbekende capaciteit blijft onbekend (geen nul).

Samenhang (D120): F5-119-I planning → werkvrijgave → start in het invoerscherm als één gezamenlijke regressie, naast de ongewijzigde legacy-dagplanning; ook onderdeel van de gecombineerde Windows-praktijkacceptatie. Uitgevoerd in `portaal/e2e/planning.mjs` (afsluiting 29 november 2026): planning, collectieve hervrijgave, nummerbehoud, start door de operator op het invoerscherm en geen intrekking na start.

#119: F5-119-A/N dispatch geeft één batch met systeemnummer; geen dispatch bij ingetrokken recept, technische blokkade middel of ontbrekende kwalificatie; gelijktijdige dispatch exact één winnaar; idempotente herhaling; intrekking vóór start, geweigerd na start; spoed zonder reden geweigerd; operator kan geen batch op niet-vrijgegeven job order maken; legacy-operatorroute blijft werken (regressie tot #120); legacy planning-, batch- en lotfuncties kunnen een batch of job order onder werkvrijgave niet aanmaken, starten, verplaatsen, laten vervallen of in een lot zetten (D120).

## 12. Besluitpunten (B1–B3 D121, B4 D120, B5 D122; alle besloten)

- **B1 — Granulariteit:** besloten in D121: één job order per batch, één work request per toekomstig lot; geen job order per processtap (uitbreiding niet uitgesloten).
- **B2 — Rollen:** besloten in D121: Shift Supervisor geeft vrij en trekt in; Manufacturing Manager trekt in; planner en manager geven alleen vrij met de afzonderlijke rol `work_release_delegate`.
- **B3 — Herbevestiging:** besloten in D121: wachtwoord bij normale en spoedvrijgave, intrekking en annulering van vrijgegeven werk; reden bij spoed, intrekking en annulering; collectieve vrijgave met één herauthenticatie waar praktisch.
- **B4 — Legacy dagplanning:** besloten in D120: de bestaande dagplanning blijft in fase 5 naast het nieuwe model; de werkvrijgave is de enige vrijgavelogica en de oude route kan haar niet omzeilen. Integratie en harmonisatie volgen in #147.
- **B5 — Batchnummer bij dispatch:** besloten in D122: officieel batchnummer bij de eerste succesvolle werkvrijgave; batch zichtbaar als `gepland` met `bron = planner`.

## 117.2 — intern fundament 0162

0162 (onafhankelijk van open besluitpunten B1/B2/B3/B5): `production_order`, `work_schedule`, beide statushistories en `planning_code_counter`. Codes `PO-`/`WS-` + jaar (Europe/Amsterdam) + volgnummer door de database uitgegeven, eigen code geweigerd, maximaal 9999 per jaar. Hoeveelheid exact (eindig, > 0) met verplichte cataloguseenheid; product en hoeveelheid vast na `released`. Statushistorie is een aaneengesloten keten (vorige naar volgende stand, teller gelijk aan de order) en wordt bij commit afgedwongen; annuleren vereist een reden. Schedule: alleen area/cell (samengestelde FK op niveau), halfopen periode, geen overlap van gepubliceerde schedules per gebied (GiST), gepubliceerd = bevroren, nieuwe revisie verwijst expliciet naar de gepubliceerde vorige, vervangen alleen met gepubliceerde opvolger; een geannuleerd concept blokkeert geen latere opvolger. Geen delete, geen app-rechten, geen persoonlijke actorbinding of audit via `log_config` (volgt 117.3 met de mutatiefuncties). Overlap tussen een area en een onderliggende cell wordt niet geweigerd; beoordelen bij 117.3. Lokaal PostgreSQL 16: 1893/1893 databaseregels (70 nieuwe F5-117-controles), schema = migraties. CI: baseline [944](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46186926526), job 141108838702, head `b64475f2bcaaf7bcbd86588982c82db2f35153e5`, base `3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869`, PostgreSQL 18.7: 1893/1893 databaseregels, schema = migraties 0001–0162, security 16/16, autorisatie 11/11, 133/133 API, OpenAPI, upgrade 0035→162 en 0129→162, Linux-laptoppakket groen. Geen Chrome-, Node22- of integrale acceptatie op deze head.

## 117.3 — rechten en persoonlijk beheer 0163

Nieuwe rol `work_release_delegate` en permissions `planning.read`, `planning.order.manage`, `planning.schedule.manage`, `dispatch.release`, `dispatch.revoke` volgens D121; geen automatische grants. Persoonlijke functies voor aanmaken, wijzigen, vrijgeven voor planning, afsluiten en annuleren van orders en voor aanmaken, wijzigen, herzien, publiceren en annuleren van schedules. Scope: product van de order; gebied via de expliciete area-scopemapping (0136) boven het knooppunt. Reguliere planning zonder wachtwoord. Actor uit persoonlijk transactiebewijs, verwachte `change_no`, statushistorie en `log_config`-audit in dezelfde transactie. Publiceren van een revisie vervangt de voorganger in één transactie (lockvolgorde voorganger, opvolger). Correctie op 0162: de uitgestelde historiecontrole draait bij commit onder de applicatierol en kreeg daarom eigenaarrechten (`SECURITY DEFINER`, alleen-lezen controle); 0162 zelf is niet gewijzigd.

## 118.1 — work requests en job orders 0164

Ontwerpverfijning: een work request legt order, gebied (area/cell) en expliciete lotnorm vast; het schedulelidmaatschap volgt uit gebied en periode van gepubliceerde schedules, zodat een nieuwe schedulerevisie geen work requests hoeft te kopiëren. Lotnorm: verplicht exact de lotregel (0107) van een gekozen, niet-ingetrokken vrijgave van hetzelfde product; afwijkingsreden vastlegbaar, afdwinging van norm en goedkeuring bij lotvorming (fase 6). Job order: één batch op exacte `recipe_release_id`, product gelijk aan order, revisie effectief op het geplande begin (bestaande selectiefunctie, kennisgrens nu), eenheid exact die van de referentieformule (D117), positieve eindige hoeveelheid, halfopen venster, unieke volgorde per lot (geannuleerde vrijgegeven). Incompatibiliteit in beide richtingen geweigerd onder rijlock op het work request; gemengde revisies en receptidentiteiten van hetzelfde product toegestaan. Statussen na `planned` alleen via werkvrijgave/uitvoering; materiële wijziging alleen in `planned` (D121); annuleren van vrijgegeven werk via intrekking (#119). Order of work request niet afsluiten/annuleren met open batches. Lotvorming (`lot_formed`) geblokkeerd tot fase 6. Lokaal PostgreSQL 16: 2014/2014 databaseregels. CI: baseline [948](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46189063491), job 141115514280, head `bfe3a28ff1aa2eb0f6b7bcc1f5636d77fe8eb3d4`, base `3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869`, PostgreSQL 18.7: 2014/2014 databaseregels, schema = migraties 0001–0164, security 16/16, autorisatie 11/11, 133/133 API, OpenAPI, beheertools, upgrade 0035→164 en 0129→164, Linux-laptoppakket groen.

## 119 — werkvrijgave 0165

`job_order.batch_id` (uniek, eenmalig bij eerste vrijgave). Tabellen `work_release_request` (verzoek-ID, persoon, spoed, reden, geldigheid, selectie), `job_dispatch` (vrijgavenummer per job, exacte vrijgegeven inhoud, persoon, tijd), `job_dispatch_revocation` en `work_release_request_item` (uitkomst per batch, ook blokkades); alle onveranderlijk. Functies: `work_release_preview` (controle vooraf, geen wachtwoord, geen wijziging), `work_release_confirmed` (één of meer batches, één wachtwoord, verwachte set moet exact kloppen, idempotent op verzoek-ID), `work_release_revoke_confirmed` en `work_release_cancel_confirmed` (wachtwoord en reden; gestart werk geweigerd). Blokkadecodes: `no_permission`, `not_planned`, `order_not_released`, `request_not_planned`, `release_withdrawn`, `recipe_not_effective` (op gepland begin of nu als dat voorbij is), `unit_mismatch`. Lockvolgorde orders → work requests → job orders (oplopend), daarna de bestaande batchnummerlock. Batchbewaking (D120) als trigger op `batch` voor iedere gebruiker; bij start: job naar `in_execution` met persoonlijke actor. Middelen-/personeelsblokkades sluiten aan zodra 118.2 die koppelingen levert. Lokaal PostgreSQL 16: 2091/2091 databaseregels, waarvan 77 F5-119 inclusief twee echte gelijktijdigheidsscenario's en een teruggedraaide transactie. CI: baseline [951](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46191078207), job 141121820196, head `8b45b76487a4fc7665931ba9fc175e122a7062aa`, base `3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869`, PostgreSQL 18.7: 2091/2091 databaseregels (incl. gelijktijdigheid), schema = migraties 0001–0165, security 16/16, autorisatie 11/11, 133/133 API, beheertools, upgrade 0035→165 en 0129→165, Linux-laptoppakket groen.

## 118.2–118.4 — middelen, personeel en capaciteit 0166

`job_order_equipment_plan` en `job_order_personnel_plan`: koppeling per receptvereiste van de exacte receptversie van de batch; verwijderen alleen als markering (persoon, tijd), historie blijft; iedere wijziging verhoogt de teller van de job order, zodat het vrijgavebewijs (`job_change_no`) de exacte bezetting aanwijst. Hard geweigerd bij koppelen: middel buiten de vereiste klasse, middel buiten het gebied van het lot, meer dan het vereiste aantal, benoemd persoon zonder geldige kwalificatie op het geplande begin, elke wijziging aan vrijgegeven werk. Planningswaarschuwingen (`planning_job_warnings`, recht `planning.read`): `equipment_missing`, `personnel_missing`, `equipment_blocked`, `capacity_insufficient`, `capacity_unknown`, `equipment_overlap` (met gepland werk), `equipment_conflict` (met vrijgegeven/lopend werk), `qualification_missing`. Capaciteit via de bestaande vergelijking `equipment_suitability` (0143); onbekend blijft onbekend. Werkvrijgave blokkeert op al deze punten behalve overlap met nog niet vrijgegeven werk. Geen fysieke reservering of rooster als bewijs van inzet. Lokaal PostgreSQL 16: 2126/2126 databaseregels (97 F5-118).

## 117.4 — API en leesprojecties 0167

0167 (alleen lezen, actuele scope per order/work request): `planning_overview` (orders met lots en batches, ook zonder batchnummer, exacte hoeveelheden als tekst, actieve vrijgave), `planning_schedule_list`, `planning_references` (vrijgegeven revisies met lotnorm en eenheid, planbare gebieden) en `planning_job_detail` (vereisten, bezetting, kandidaten, waarschuwingen, statushistorie, vrijgaven met intrekkingen en de job response als projectie op de batch). Correctie op 0164: `planning_job_update` weigert ook een wijziging zonder inhoudelijk verschil op vrijgegeven werk. API onder `/work-planning` (bestaande `/planning` ongewijzigd, D120): lezen, orders, schedules, requests, jobs, middel-/personeelsplanning, `release-preview`, `releases`, `jobs/:id/revoke` en `jobs/:id/cancel-released`. Geen actor/scope uit de body (onbekende velden 400), decimale waarden als tekst (JSON-number 400), wachtwoordweigering 403/429 na commit van de inlogpoging, 40001/55000/0A000/54000 als 409 en databaseregels (23514 zonder constraint, 55000) met de Nederlandse uitleg uit de database. OpenAPI opnieuw gegenereerd (240 paden). Lokaal: 2139/2139 databaseregels, 134/134 API. CI (0166/0167 gebundeld): baseline [955](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46192870406), job 141127475466, head `3b57fa02ee213947f806ffe9578dd710acec3f03`, base `3b5d6d460a6c6a85f0bdd90ac2c7ecb8e1167869`, PostgreSQL 18.7: 2139/2139 databaseregels, schema = migraties 0001–0167, security 16/16, autorisatie 11/11, 134/134 API, OpenAPI, beheertools, upgrade 0035→167 en 0129→167, Linux-laptoppakket groen.

## 117.5 — Planning-portaal 0168

Nieuw onderdeel "Productieorders en werkvrijgave" in het Planning-portaal (centrale registratie, B+), naast de ongewijzigde dagplanning. Orders aanmaken (eenheid alleen uit vrijgegeven recepten van het product), vrijgeven voor planning, annuleren; lots met lotnorm en afwijkingsreden; batches met receptrevisie, exacte hoeveelheid en venster; selectie, controle vooraf per batch met leesbare blokkades, één wachtwoordbevestiging (spoed met reden), intrekken en annuleren van vrijgegeven werk; batchdetail met bezetting (middelen, personeel), waarschuwingen, historie en vrijgaven. Geplande batches zijn zichtbaar zonder batchnummer. 0168: `planning_access` (menusignaal `workPlanning` in `/auth/permissions`, ook voor gebiedsgrants) en `planning_products`. De UI is geen beveiligingsgrens. Lokaal: Chrome `planning`-schermtest (inclusief deze flow) en formatentest groen. CI: baseline [958](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46199064147) (2141/2141 SQL, 134/134 API, upgrade 0035→168, Linux-pakket) en Chrome `scherm-planning-test` [959](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46199069238) op `d5b6b4e` groen.

## 119 — invoerscherm 0169

De werkvoorraad van de eerste batchstap toont een batch onder werkvrijgave alleen als die geldig is vrijgegeven (actief, niet verlopen, recept niet ingetrokken), via `work_release_startable` (eigenaarrechten, geeft alleen ja/nee). De operator start met het toegekende batchnummer via de bestaande invoerroute; de databasebewaking (0165) blijft de echte poort, ook voor offline wachtrijen. Batches zonder job order ongewijzigd. Het veilige zoekpad van `werkvoorraad` (0075) is na de herdefinitie opnieuw vastgezet; de bestaande beveiligingsregressie ving het verlies. Lokaal: 2145/2145 SQL, 134/134 API (start via `/registraties`: ingetrokken 409, na hervrijgave 201 met hetzelfde nummer, daarna geen intrekking meer).

## Historische open grenzen op schema 0169

Dit is de toenmalige tussenstand vóór fase 6, niet de actuele scope. Offline: een pc met een oude werkvoorraad kan een ingetrokken batch nog tonen; de server weigert de start bij synchronisatie (bestaande conflictafhandeling); offline geldigheid volgt fase 6 (#122). Integrale audit, testreview en faseacceptatie volgen; job responses voorlopig als projectie, afronding/terugmelding in fase 6. Datamodeldiagrammen en `docs/DATABASE.md` worden volgens D115 vóór faseacceptatie gegenereerd; generatorclassificatie is bijgewerkt. Geen Control Recipe, uitvoering, offline geldigheid of synchronisatie (fase 6). Geen ERP-koppeling (#6, fase 12). Geen formele ISA-conformiteit. Geen verdere runtime-, merge- of releaseclaim vanuit deze toenmalige tussenstand.

## Technische afsluiting — review A01–A04 (29 november 2026)

Implementatie en geregistreerde audit komen overeen; geen correctie in de database of de schermen nodig. A01 opgenomen in de bestaande Chrome-regressie (F5-119-I). Twee nieuwe risico's voor fase 6: officiële nummeruitgifte telt door vanaf het hoogste bestaande nummer, zodat een vrij ingevoerd hoog nummer uit de tijdelijke operatorroute de vrijgave voor de rest van het jaar blokkeert (R-F5-01); de start toetst nog geen kwalificatie of toewijzing van de operator (R-F5-02). Beide verplicht in #120; ketenregressie MBR → uitvoering in #148. Details en bewijs in ACCEPTANCE-CRITERIA. De granulariteit (work request per lot, job order per batch), rolverdeling, wachtwoordbevestiging en het moment van nummeruitgifte zijn projectbesluiten (D121/D122), geen letterlijke ISA-verplichtingen.

## D161 – uitbreiding van de planbare doelsoort (K7)

**Gebouwd voor lots zonder batches (D199, migratie 0302).** Eén werkverzoek (`production_mode = direct_lot`) met precies één opdracht, die na de eerste uitgifte naar het lot wijst (`job_order.lot_id`, `job_dispatch.lot_id`, status `lot_issued`). Heruitgifte houdt hetzelfde lot. Proeven: `api/test/direct-lot.test.ts` en `portaal/e2e/direct-lot.mjs`.

De eerdere uitsluitend batchgebonden job order in §2/B1 is voor toekomstige directe lotproductie herzien: één work request per lot, voor direct lot één lot-job order zonder batch. Bestaande batch-job orders en batch→lotvorming blijven. D161 en [herstelcontract §7](../project/RECOVERY-6.1.md#7-k7--receptgebonden-uitvoeringsniveau-en-directe-lots-d161) zijn leidend voor de ontwerpuitwerking; schema-/API-contract nog niet vastgesteld. D160/K8 reserveert lotnummer per product bij work request, ook direct; D121 persoonlijke uitgifte en functiescheiding ongewijzigd. Geen tweede planning-/uitgifteroute of fictieve batch. Eerdere beschrijvingen blijven historische implementatiebasis.
