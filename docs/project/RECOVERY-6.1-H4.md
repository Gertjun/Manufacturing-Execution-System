# H4 · route, toestemming en uitvoerbare proeven

Bron `7734628`, voor Inventaris-F03. De rolnaam beschrijft een proefpersona. Toegang volgt de concrete guard en actuele serverrechten per object. Voor iedere rij log je in als een fictieve gebruiker met de vermelde guard en herhaal je directe navigatie zonder die guard en met onjuist product waar toepasselijk. Leg screenshots, focuspad en waargenomen respons vast per route op dezelfde kandidaat. Uitvoering staat open.

- `R` omvat laden, leeg, gevuld, serverfout, geen toegang en sessieverval. `M` voegt ongeautoriseerde/stale mutatie, bevestiging, dubbele actie en validatiefout toe. `O` voegt offline/reload, geweigerde actie en persoonswissel toe.
- Alle rijen krijgen acht D64-formaten (390×844, 844×390, 820×1180, 1180×820, 1280×800, 1440×900, 1920×1080 en 3840×2160), keyboard/focus en controle dat geen pagina-overloop optreedt. Native GUI toetst dezelfde beschikbare vensterformaten. Fysieke Windows-schaling is afzonderlijk bewijs.
- H4-T01 kop/context, T02 validatie/focus, T03 status/melding en 5/10/15 s, T04 tabel/details, T05 notatie, T06 contextuele hulp, T07 actuele projectie, T08 toegankelijkheid en formaat. Alle rijen toetsen T01/T03/T08. T02/T07 worden toegevoegd bij mutaties, T04/T05 bij tabel/waarden, T06 bij hulp en interactieve formuliervelden. Bij A4 of Excel vergelijkt de proef inhoud, scope en notatie met het scherm.

| Route uit basis.ts | Proefpersona en guard | Toestanden | Extra H4-tests en varianten |
|---|---|---|---|
| `#/maintenance/middelen` | Maintenance, `magMiddelenbeheer` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/maintenance/capaciteiten` | Maintenance, `magMiddelenbeheer` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/maintenance/status` | Maintenance, `magMiddelenstatus` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/maintenance/werkstations` | Maintenance, `magWerkstationbeheer` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/maintenance/middelstilstand` | Maintenance, `magMiddelstilstand` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/engineering/overzicht` | engineeringbeheer/beoordelaar, `() => magMateriaalstamdata() &#124;&#124; magReceptconcept() &#124;&#124; magReceptbeoordeling()` | R | T04/T05; teller/detail |
| `#/engineering/materialen` | engineeringbeheer/beoordelaar, `magMateriaalstamdata` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/engineering/eenheden` | engineeringbeheer/beoordelaar, `magMateriaalstamdata` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/engineering/recepten` | engineeringbeheer/beoordelaar, `magReceptconcept` | R/M | T02/T04/T05/T06/T07; editor en bevroren dossier |
| `#/engineering/beoordelingen` | engineeringbeheer/beoordelaar, `magReceptbeoordeling` | R/M | T02/T04/T05/T06/T07; historische ronde en beslissing |
| `#/engineering/receptwijzigingen` | engineeringbeheer/beoordelaar, `() => !!rechten()?.personal && heeftProductRecht("control_recipe.change.approve.engineering")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/engineering/regelkaarten` | engineeringbeheer/beoordelaar, `magProcesregelkaarten` | R | T04/T05; grafiek en filter |
| `#/kwaliteit/overzicht` | kwaliteitsmeter/-beslisser, `kwaliteitLees` | R | T04/T05; teller/detail |
| `#/kwaliteit/beoordelen` | kwaliteitsmeter/-beslisser, `() => heeftRecht("inspection.read")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/kwaliteit/lotpaspoort` | kwaliteitsmeter/-beslisser, `kwaliteitLees` | R | T04/T05; A4 + Excel |
| `#/kwaliteit/grondstoffen` | kwaliteitsmeter/-beslisser, `kwaliteitLees` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/kwaliteit/regelkaarten` | kwaliteitsmeter/-beslisser, `magProductregelkaarten` | R | T04/T05; grafiek en filter |
| `#/kwaliteit/afwijkingen` | kwaliteitsmeter/-beslisser, `kwaliteitLees` | R | T04/T05; routecontext en actuele rechten |
| `#/kwaliteit/herbewerkingen` | kwaliteitsmeter/-beslisser, `() => lees() && heeftRecht("inspection.read","operations.rework.order")` | R/M | T02/T04/T05/T06/T07; opdracht, poging en besluit |
| `#/kwaliteit/specificaties` | kwaliteitsmeter/-beslisser, `kwaliteitLees` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/kwaliteit/receptwijzigingen` | kwaliteitsmeter/-beslisser, `() => !!rechten()?.personal && heeftProductRecht("control_recipe.change.approve.quality")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/productie/overzicht` | operator/ploegleider/analist volgens guard, `() => heeftRecht("execution.read","analysis.execution.read")` | R | T04/T05; teller/detail |
| `#/productie/doorlooptijden` | operator/ploegleider/analist volgens guard, `() => heeftRecht("execution.read","analysis.execution.read")` | R | T04/T05; routecontext en actuele rechten |
| `#/productie/week` | operator/ploegleider/analist volgens guard, `() => heeftRecht("execution.read","analysis.execution.read")` | R | T04/T05; routecontext en actuele rechten |
| `#/productie/correcties` | operator/ploegleider/analist volgens guard, `() => heeftRecht("execution.correct","analysis.execution.read")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/productie/offline-invoer` | operator/ploegleider/analist volgens guard, `() => heeftRecht("execution.correct")` | R/M | T02/T04/T05/T06/T07; eigen/open/afgehandeld |
| `#/productie/receptwijzigingen` | operator/ploegleider/analist volgens guard, `() => !!rechten()?.personal && heeftProductRecht("control_recipe.change.request")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/productie/uitvoering` | operator/ploegleider/analist volgens guard, `() => !!rechten()?.personal && heeftProductRecht("execution.hold")` | R/M | T02/T04/T05/T06/T07; hold en batchdetail |
| `#/productie/overdracht` | operator/ploegleider/analist volgens guard, `() => heeftRecht("handover.read")` | R/M | T02/T04/T05/T06/T07; dienst en historie |
| `#/productie/stilstand` | operator/ploegleider/analist volgens guard, `() => lees() && heeftRecht("downtime.read","maintenance.downtime.read")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/productie/middelstilstand` | operator/ploegleider/analist volgens guard, `() => lees() && magMiddelstilstand()` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/planning/week` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; routecontext en actuele rechten |
| `#/planning/dag` | planner en bevoegd toezichthouder, `planningLees` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/planning/overzicht` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; teller/detail |
| `#/planning/route` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; routecontext en actuele rechten |
| `#/planning/lots` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; routecontext en actuele rechten |
| `#/planning/producten` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; routecontext en actuele rechten |
| `#/planning/capaciteit` | planner en bevoegd toezichthouder, `planningLees` | R | T04/T05; routecontext en actuele rechten |
| `#/planning/werkvrijgave` | planner en bevoegd toezichthouder, `magWerkplanning` | R/M | T02/T04/T05/T06/T07; detail en batchbezetting |
| `#/beheer/stappen` | technisch beheer volgens deelrecht, `() => lees() && heeftRecht("process.parameter.manage")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/accounts` | technisch beheer volgens deelrecht, `() => heeftRecht("account.read")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/scopemapping` | technisch beheer volgens deelrecht, `magScopemapping` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/operators` | technisch beheer volgens deelrecht, `() => heeftRecht("personnel.read")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/grondstoffen` | technisch beheer volgens deelrecht, `() => heeftRecht("material.definition.manage")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/ploegen` | technisch beheer volgens deelrecht, `() => heeftRecht("shift.manage")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/oorzaken` | technisch beheer volgens deelrecht, `() => heeftRecht("downtime.reason.manage")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/pcs` | technisch beheer volgens deelrecht, `() => heeftRecht("workstation.manage")` | R/M | T02/T04/T05/T06/T07; routecontext en actuele rechten |
| `#/beheer/logboek` | technisch beheer volgens deelrecht, `() => heeftRecht("system.read")` | R | T04/T05; routecontext en actuele rechten |
| `#/beheer/startblokkades` | technisch beheer volgens deelrecht, `() => heeftRecht("system.read")` | R | T04/T05; routecontext en actuele rechten |
| `#/beheer/server` | technisch beheer volgens deelrecht, `() => heeftRecht("system.read")` | R/M | T02/T04/T05/T06/T07; onderhoud en herstel |

## Details, alias en afzonderlijke ingangen

| Route en bron | Proefpersona en guard | Toestanden | Extra proeven |
|---|---|---|---|
| `#/engineering/recepten`, editor, kopie, procedure en bevroren dossier via `engineering/recepten.ts` en `procedure.ts` | Engineer met `magReceptconcept`; editor/commit met actuele recept- en productscope | R/M | T02/T04/T05/T06/T07; concept, vrijgegeven, historische revisie en readonly |
| `#/engineering/beoordelingen`, geschiedenis en actie via `engineering/beoordelingen.ts` | Receptbeoordelaar met `magReceptbeoordeling`; aparte beslisbevoegdheid | R/M | T02/T04/T05/T07; vorige ronde, eigen indiening, historische afwijzing |
| `#/engineering/regelkaarten/:context` via `engineering/schermen.ts:39` | `magProcesregelkaarten`, zelfde product/uitvoeringsscope als meting | R | T04/T05; dieplink, schaal en filters |
| `#/productie/stap/:id`, `batch/:id`, `lot/:id` via alias overzicht | `execution.read` of `analysis.execution.read`, daarna objectscope | R | T04/T05/T07; ongeldige alias, detail en teller |
| `#/kwaliteit/batch/:id` en `certificaat/:id` | Alias beoordelen met `inspection.read` resp. lotpaspoort met `kwaliteitLees`, objectscope | R/M | T02/T04/T05; print en certificaatconcept |
| `#/kwaliteit/trend/:context` → Regelkaarten | Redirect, daarna productregelkaartguard | R | T04/T07; geen oude Trendweergave |
| `#/planning/batch/:id` en dag/route met parameters | `magWerkplanning` voor batch, `planningLees` voor dag/route | R/M | T02/T04/T05/T07; stale datum/versie en personeel/middel |
| `#/beheer/stappen/:context`; server detail | `process.parameter.manage` resp. `system.read`; mutatie afzonderlijk | R/M | T02/T04/T06/T07; integriteitsfout en herstelstatus |
| Portaalstart/login/wachtwoord, overdracht naar invoer | `portaal/src/main.ts route`, persoonlijke sessie, scope bij bestemming | R/M | T02/T06/T07; overdracht, verlopen wachtwoord en terugkeer |
| `#/meldingen/alle`, `#/hulp/:rol` | `heeftMeldingen`, respectievelijk rolhulp | R | T04/T06/T07; hulp A4, geen vreemde inhoud |
| `#/wandscherm` | Niet-persoonlijke displaysessie én actuele `magDisplay()`; `portaal/src/main.ts` niet-persoonlijke routebranch | R | T04/T07/T08; positieve displaypersona, donker 4K; persoonlijke sessie naar #/, niet-persoonlijk zonder displayrecht geen scherm; display met andere route/onderdeel terug naar #/wandscherm |
| `#/etiketten/:soort/:id`, `#/nainvoeren/formulier/:id` | Persoonlijke sessie, `magEtiketten` respectievelijk `magNalevering`, objectscope | R/M | T02/T05/T06; printer, A4 en Code 128 |
| Invoer pc/login/overstap/stappen | `invoer/src/main.ts`, pc en geldig persoonlijk recht via `magInvoer` | R/O | T02/T06/T07; pc-keuze, offline reload en afmelding |
| Invoer stap/detail/zoeken, `#/stap/:code`, `#/reg/:id`, `#/zoek/:query` | `magInvoer` en toegepaste productie-/inspectierechten per object | R/M/O | T02/T04/T05/T06/T07; scanner, hold, herwerk en contract |
| Invoer `#/wachtrij` | Pc gekozen, geldige persoonlijke benoemde sessie en geslaagde rechtenvernieuwing (bestaande offline fallback waar toepasselijk); uitzondering op algemene `magInvoer()`; alleen eigen herleidbare acties, overige uitsluitend aantal | R/M/O | T02/T04/T06/T07; zonder invoerrecht eigen wachtrij bereikbaar; andere actor, onbekende herkomst, gesloten zaak, offline |
| Invoer `#/overdracht` | Pc, geldige persoonlijke benoemde sessie, rechtenvernieuwing, `magInvoer()` én `handover.read`; zonder extra recht redirect stappen | R/M/O | T02/T04/T06/T07; afzonderlijk beide rechten ontbreken, directe route en objectscope |
| Invoer `#/meldingen` | Pc, geldige persoonlijke benoemde sessie, rechtenvernieuwing, `magInvoer()` én `heeftMeldingen()`; zonder extra recht redirect stappen | R/M/O | T02/T04/T06/T07; afzonderlijke guards, taak en scope, verouderde rechten |
| Invoer `#/wachtwoord` | Pc, geldige persoonlijke benoemde sessie en rechtenvernieuwing; uitzondering op `magInvoer()`; eigen wachtwoord, servervoorwaarden voor wijziging | R/M/O | T02/T06/T07; geen invoerrecht, andere/gedeelde sessie, offline mutatie niet suggereren als geslaagd |
| Invoer `#/hulp` | Vóór pc-/sessie-/rechtencontrole in `invoer/src/main.ts route()`; pakketinhoud, geen persoonlijke productiedata | R/O | T04/T06/T08; zonder pc, vóór login, offline, rolhulp en A4; geen recht op beschermde routes |
| Security GUI Verbinden | Persoonlijke DB-login, binding en TLS | R/M | T02/T06/T07; verlopen binding, fout certificaat en idle |
| Security GUI Rollen en versieverschil | Persoonlijke rolprojectie; conceptmaker met securityrecht | R/M | T02/T04/T05/T06/T07; protected permission readonly |
| Security GUI Aanvragen en beoordelen | Persoonlijke securityactor; maker en beslisser verschillend | R/M | T02/T04/T06/T07; onafhankelijke beslissing, stale versie en retirement |
| Security GUI Persoonsgrants en Audit | Persoonlijk grant-/inzagerecht, scope en vier ogen | R/M | T02/T04/T05/T06/T07; intrekking, herstelbewijs en geen payload na logout |

De specifieke routecorrecties voor Inventaris-F03 zijn op 11 december toegevoegd op basis van [herreview 7623352645](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7623352645). Nog gericht beoordelen en later werkelijk uitvoeren; geen H4-acceptatie of nieuwe rechten. 


### Broncontrole op 070f58c

`portaal/src/main.ts:236–245` toetst het niet-persoonlijke sessietype vóór de displayguard en stuurt een persoonlijke aanvraag naar de startpagina. `invoer/src/main.ts:201–252` plaatst hulp vóór pc en sessie, vernieuwt rechten vóór routerdispatch, maakt uitsluitend voor wachtrij en eigen wachtwoord een uitzondering op `magInvoer` en toetst afzonderlijk `handover.read` en `heeftMeldingen`. De bovenliggende en specifieke guards staan daarom op afzonderlijke proefrijen. Voor T04/T07 registreert de proef per route de uiteindelijke URL, afwezigheid van vreemde gegevens en getoonde beperking. Voor T06/T08 van hulp: zonder pc en zonder login openen, daarna verbinding verbreken en printvoorbeeld opvragen. Broncontrole groen; uitvoering per persona, formaten, Windows en onafhankelijke acceptatie blijven NOT RUN.

### Eerste gedeelde H4-correctie: zaken ter beoordeling

Bevindingen 50/51/75: neutrale menu- en paginatitel Invoer ter beoordeling; expliciete tekststatus open, afgewezen, afgehandeld met teken; native `disclosure` in gedeeld/ui.ts en componenten.css voor herkenbare technische details met toetsenbord, focus, 44 px en smalle weergave. Oorspronkelijke payload en technische route blijven zichtbaar na openen, geen nieuwe autorisatie of gegevensmutatie. Bij bestaande zaken is online/offline-ontstaan niet betrouwbaar vastgelegd; geen inferentie uit tijd/HTTP-code. Echte classificatie blijft open bij H1/H4, evenals ontbrekende context (54) en brede componentuitrol. Gerichte regressie in portaal/e2e/productie.mjs gebruikt uitsluitend fictieve readprojectie; daadwerkelijke browser-, rol-, formaat- en integrale tests nog NOT RUN.

### H2b/K1 en H4-T07 – selectiegebonden werkuitgifte

Gebruikerstermen in planning, weekplanning, invoerhulp en bijbehorende navigatie: Werkuitgifte, Werk uitgeven, Uitgegeven, Uitgifte intrekken. Recept-/kwaliteitsvrijgave en technische routes/API/DB/statuscodes behouden; historische Control Recipe-baselinebenaming niet hernoemd. Preview is geen uitgegeven werk: expliciet bevestiging nodig. Wijziging selectie invalideert preview, ook bij late respons of open bevestigingsdialoog. Nieuwe sessietoken wist selectie; vervallen/ontbrekende job-ID's worden niet meegenomen. Onder de orderlijst is bij selectie een knop die de controleknop focus geeft. D155 bestaande bevoegdheden en serverhercontrole blijven. Bevindingen 16/23/71: gedeeltelijke bouw, planningtest aangepast en uitgebreid, NOT RUN. Resterende applicatiebrede terminologie, bezettingsgereedheid en visuele acceptatie open.
