# Control Recipes en productie-uitvoering — ontwerpcontract fase 6 (#120.1)

Status: besloten, 29 november 2026 (D124). Besluitpunten C1–C7 (§12) geaccepteerd met de aanvullende voorwaarden in §13; die voorwaarden zijn functionele acceptatiecriteria. Leidend: D89 (A06, A07, P05, P06, P07, P11, P12, R04, R05, R07, R11, T05, M04, M11, M12), D98, D99, D106, D110, D119–D123. ISA-88 en ISA-95 zijn architectuurkader; de keuzes hieronder zijn projectbesluiten, geen letterlijke normverplichtingen. Geen conformiteitsclaim.

Fase-6-scope (ROADMAP): #120 Control Recipes, revisies, batchstart en geautoriseerde wijzigingen; #142 receptberekeningen en eenheidsconversie; #121 procedure-uitvoering, instructies, kwalificaties, middelen en ISA-88-statussen; #122 offline geldigheid, synchronisatie en Production Execution-portaal; #104 routeversies en lotvorming; #147 integratie dagplanning; #105 productafhankelijke lotgrootte; #148 ketenregressie MBR → uitvoering; DOC6 handleidingen. Dit contract ontwerpt #120 en de raakvlakken met #121, #122, #142 en #147; die krijgen elk een eigen ontwerpstap.

## 1. Gap-analyse (schema 0171)

| Onderwerp | Nu | Gat |
|---|---|---|
| Werkvrijgave | `job_dispatch` legt exacte receptvrijgave, hoeveelheid, eenheid en venster vast; batchnummer bij eerste vrijgave (D122/D123) | Geen Control Recipe; geen afgeleide parameters, materialen of middelen per batch |
| Masterrecept | Procedure (4 niveaus), parameters met vijf voorwaardecategorieën, referentieformule, materiaalvereisten fixed/linear, schaalregels en -expressies (definitie, geen evaluatie), middel-, personeels- en instructievereisten, lotregel, compatibiliteit; MOC en formele vrijgave (fase 2) | Inhoud wordt nergens per batch toegepast |
| Uitvoering | Oude route per product (`product_stap`, PS1–PS18), `stapregistratie` per processtap, `waarde` per `veld` met grenzen uit `veld_product`, `grondstof_gebruik` | Geen koppeling tussen procedure-elementen/parameters van het recept en processtappen/velden (T05, M04) |
| Startroutes | (a) batch uit werkvrijgave, bewaakt (D120); (b) plannerbatch uit de dagplanning zonder job order (`execution_plan_legacy_batches`); (c) ongeplande batch door operator of ploegleider (`execution_create_legacy_batch`, permission `execution.batch.create`, ook vanuit de offline wachtrij `POST /batches`) | (b) en (c) starten zonder werkvrijgave en zonder Control Recipe (D98) |
| Start | Toetst actieve, niet verlopen vrijgave en niet ingetrokken recept | Geen kwalificatie- of toewijzingstoets (R-F5-02) |
| Lot | `work_request` = toekomstig lot; status `lot_formed` geweigerd tot fase 6; lotvorming via oude lotfuncties | Geen lot-Control Recipe, geen lotvorming vanuit het work request (#104/#105) |
| Offline | Wachtrij op het invoerscherm; server valideert bij ontvangst; oudere wachtrijen blijven geldig (D18) | Geen vooraf vastgelegde geldigheid per batch (R11, P12, #122) |

## 2. Uitgangspunten

- Iedere nieuwe batch uit werkvrijgave krijgt een eigen Control Recipe (A06), afgeleid uit exact de vrijgegeven MBR-revisie van de job order. Een nieuwe MBR-revisie verandert een bestaande Control Recipe niet (A07).
- Afleiden bij werkvrijgave, definitief vastleggen bij batchstart (R04): tussen vrijgave en start kan intrekking en hervrijgave een nieuwe revisie opleveren; na start alleen gecontroleerde wijziging (R05).
- Alle regels in de database (D9, M12); `mes_app` zonder tabelrechten, alleen smalle SECURITY DEFINER-functies met persoonlijke actor.
- Geen verzonnen historische koppelingen: bestaande batches, registraties en metingen krijgen géén Control Recipe achteraf (M05, D99).
- Uitvoering blijft feitelijk vastleggen wat gebeurde; de Control Recipe zegt wat moest. Afwijking is een feit, geen fout in de opslag.

## 3. Voorgestelde entiteiten (concept, cardinaliteiten vóór DDL definitief)

| Entiteit | Betekenis | Kern | Relaties |
|---|---|---|---|
| `control_recipe` | Identiteit van de Control Recipe van één batch | UUID, code `CR-JJJJ-NNNN`, `job_order_id` (uniek), `batch_id` (uniek, zodra bekend) | 1:1 job order; 1..n revisies |
| `control_recipe_revision` | Onveranderlijke inhoudsstand | revisienummer, bron (`dispatch`, `change`), `job_dispatch_id` of `control_recipe_change_id`, `recipe_release_id`, geschaalde basis (hoeveelheid + eenheid), aangemaakt door/op, `fixed_at` (bij start) | Precies één actieve revisie per Control Recipe; vorige revisies blijven |
| `control_recipe_parameter` | Parameter met voorwaarden zoals toegepast | `recipe_parameter_id`, datatype, eenheid, vijf voorwaardecategorieën als exacte waarden, bron per waarde (vast, geschaald, regel) | n per revisie |
| `control_recipe_material` | Materiaalvereiste zoals toegepast | `recipe_material_requirement_id`, materiaalversie, richting, geschaalde hoeveelheid + eenheid, toegepaste regel/conversieversie | n per revisie |
| `control_recipe_equipment` | Middelen zoals toegewezen | `recipe_equipment_requirement_id`, toegewezen equipment uit `job_order_equipment_plan` op het vrijgavemoment | n per revisie |
| `control_recipe_personnel` | Personeelsvereiste en toewijzing | `recipe_personnel_requirement_id`, kwalificatiecode, aantal, toegewezen personen uit `job_order_personnel_plan` | n per revisie |
| `control_recipe_calculation` | Reproduceerbare berekening (#142) | regel- en conversieversies, invoerwaarden met eenheid, afronding, uitkomst | n per revisie |
| `control_recipe_change` | Gecontroleerde wijziging na start | reden, type, aanvrager, beoordelaar, wachtwoordbevestiging, toepassingsmoment, status | 0..n per Control Recipe; levert een nieuwe revisie |
| `control_recipe_execution_link` | Welke revisie gold bij welke registratie | `stapregistratie_id` / meting, `control_recipe_revision_id` | Historische koppeling vanaf start (M06) |

Lot-Control Recipe (#104/#105) volgt in een eigen ontwerpstap: toegepaste lotnorm, werkelijk aantal, afwijkingsreden en gemengde revisies (R07, R08).

## 4. Statusovergangen

- `control_recipe_revision`: aangemaakt bij vrijgave (`provisional`) → vastgelegd bij start (`fixed`); bij intrekking vóór start `superseded` en bij hervrijgave een nieuwe revisie; na start alleen `control_recipe_change` → nieuwe revisie `fixed` met toepassingsmoment.
- Job order: `dispatched → in_execution` bij start (fase 5), `in_execution → completed` bij afronding van de batchroute (#121); job response blijft projectie op batch en historie tot een eigen ontwerp (#121).
- ISA-88-batchstatus (P07) voor de batch: idle/running/held/complete/aborted afgeleid van bestaande batch- en stapstatussen; hold als operationele blokkade (P09) in #121. Geen procesbesturing.

## 5. Afleiding en schaling (#142)

- Basis: geplande hoeveelheid van de job order ten opzichte van de referentieformule van de MBR-revisie, in dezelfde eenheid (fase 5 dwingt gelijke eenheid af).
- Fixed blijft vast; linear schaalt exact met de verhouding (`numeric`, geen float); overige regels alleen als de vrijgegeven regelversie en de invoer volledig en dimensioneel geldig zijn (D106). Ontbrekende invoer, cyclus, buitenbereik of ongedefinieerde uitkomst → geen vrijgave (blokkade), geen stille terugval.
- Afronding expliciet per regel; resultaat en alle invoer reproduceerbaar opgeslagen; nooit achteraf herberekenen.

## 6. Koppeling met de bestaande uitvoering (T05, M04)

Het invoerscherm registreert per processtap (PS1–PS18) en per veld. Het recept kent procedure-elementen en parameters. Zonder koppeling kan de Control Recipe niet bepalen welke grens bij welke meting hoort. Zie besluitpunt C2.

## 7. Omschakeling oude routes (#120, D98, D120)

- Operatorroute (c): sluiten voor nieuwe ongeplande batches; spoedwerk via spoedvrijgave (fase 5). Oudere offline wachtrijen met `POST /batches` (D18) vragen een overgangsregel (C4).
- Plannerbatches uit de dagplanning (b): starten nu zonder werkvrijgave. Afschaffen van die start raakt de dagplanning (D120) en hoort bij #147 (C5).
- Historische en gestarte batches blijven ongewijzigd werken en zichtbaar; geen automatische omzetting naar job orders (D120, M05).

## 8. Startvoorwaarden

Bij start (server, database) aanvullend op fase 5: Control Recipe-revisie aanwezig en geldig; toegewezen middelen beschikbaar (status, niet geblokkeerd); operator voldoet aan de kwalificatie (R-F5-02, C6); eerste stap volgens de route. Na start wordt de revisie `fixed` en gekoppeld aan de eerste registratie.

## 9. Wijzigingen tijdens uitvoering (R05, P11)

Wijziging van een vastgelegde Control Recipe alleen via `control_recipe_change`: reden, wie, wanneer, toepassingsmoment (vanaf welke stap of registratie), persoonlijke bevestiging. Geen wijziging van feitelijke registraties; eerdere registraties blijven aan hun revisie gekoppeld. Rollen en vierogen: C7.

## 10. Rechten, transacties en historie

- Nieuwe permissions (voorstel): `control_recipe.read`, `control_recipe.change.request`, `control_recipe.change.approve`. Geen nieuwe rechten voor technische beheerrollen (P03). Afleiding draait binnen `work_release_confirmed` (zelfde transactie, zelfde lockvolgorde); geen afzonderlijke app-functie.
- Alle Control Recipe-tabellen onveranderlijk na insert, behalve `fixed_at`/status via één gecontroleerde overgang; audit via bestaande `config_log`-triggers.
- Leesprojecties per gebied en product (zoals 0167/0170); buiten scope geen inhoud.

## 11. Acceptatiecriteria (voorgestelde test-ID's)

- F6-120-A: vrijgave maakt exact één Control Recipe met revisie 1 uit de juiste MBR-revisie; fixed/linear exact; blokkade bij ontbrekende of ongeldige schaalinvoer; hervrijgave levert nieuwe revisie, oud blijft; start legt revisie vast; nieuwe MBR-revisie verandert niets.
- F6-120-N: geen directe tabeltoegang; geen Control Recipe buiten scope; geen wijziging na start zonder change; operatorroute gesloten (C4); geen start zonder Control Recipe voor nieuw werk; kwalificatie-/middeltoets bij start (C6).
- F6-120-C: gelijktijdige vrijgave en start; teruggedraaide transactie laat geen Control Recipe achter.
- F6-120-H: historische batches zonder Control Recipe onveranderd; upgrade 0035/0129 → nieuw schema zonder verzonnen koppelingen.
- F5-119-I blijft groen en wordt uitgebreid met Control Recipe en uitvoering; #148 ketenregressie van masterrecept tot traceerbaarheid.
- Windows-praktijkacceptatie fasen 4–6 (D119).

## 12. Besluitpunten

| # | Vraag | Opties | Voorstel |
|---|---|---|---|
| C1 | Wanneer ontstaat de Control Recipe? | (a) bij werkvrijgave, definitief bij start (R04); (b) pas bij start | (a): de vloer ziet bij vrijgave al wat moet, blokkades (schaling) komen vóór de start aan het licht |
| C2 | Hoe hangt de uitvoering (PS1–PS18, velden) aan het recept? | (a) expliciete koppeltabel procedure-element ↔ processtap en parameter ↔ veld per MBR-revisie, onderdeel van de vrijgavevalidatie; (b) uitvoering volledig vervangen door procedure-elementen (nieuw invoerscherm); (c) Control Recipe zonder koppeling, alleen ter informatie | (a): behoudt het werkende invoerscherm (M11), maakt grenzen per batch uit de Control Recipe mogelijk, (b) later per stap |
| C3 | Welke schaalregels in fase 6? | (a) fixed en linear, overige regels blokkeren vrijgave tot ondersteund; (b) ook de bestaande expressies (D106) evalueren | (a) eerst, (b) als vervolgstap binnen #142 met eigen tests |
| C4 | Operatorroute voor ongeplande batches sluiten | (a) direct bij de migratie: nieuwe `POST /batches` geweigerd, behalve wachtrij-invoer die aantoonbaar vóór het omschakelmoment is aangemaakt (apparaattijd + pc, D18); (b) direct en volledig, wachtrij-invoer als conflict ter beoordeling; (c) via instelling per fabriek | (b): veilig en eenvoudig; conflicten zijn zichtbaar en beoordeelbaar, er gaat niets stil verloren |
| C5 | Plannerbatches uit de dagplanning (zonder job order) | (a) blijven startbaar tot #147; (b) starten alleen nog na werkvrijgave (dagplanning maakt dan job orders); (c) dagplanning stopt met nieuwe batches | (a) in #120, (b) uitwerken in #147 met afzonderlijke toestemming (raakt D120) |
| C6 | Kwalificatie en toewijzing bij start (R-F5-02) | (a) blokkeren als de operator de vereiste kwalificatie mist; toewijzing uit de personeelsplanning alleen waarschuwen; (b) beide blokkeren; (c) alleen waarschuwen | (a): veilig zonder dat elke ploegwissel een herplanning vraagt |
| C7 | Wie wijzigt een gestarte Control Recipe? | (a) aanvraag door ploegleider, goedkeuring door Quality of Process Engineering (vierogen), beide met wachtwoord; (b) ploegleider alleen, met wachtwoord en reden | (a) voor parameters en materialen; (b) alleen voor niet-kritische instructies, als het recept dat toestaat |

## 13. Geaccepteerde voorwaarden (D124, functionele acceptatiecriteria)

**Algemeen.** ISA-88/95 leidend; MES op ISA-95 Level 3; geen PLC/DCS-besturing, automatische procesregeling of fysieke veiligheidsfuncties. Bestaande besluiten, MOC-procedures, autorisaties, receptrevisies, job orders, work requests en lotstructuur blijven; één job order per batch. Geen dubbele gegevensbronnen, dubbele functionaliteit of alternatieve uitvoeringsroutes die controles omzeilen. Implementatie beperkt tot roadmap en betrouwbare pilot.

**C1 — ontstaan.** Bij werkvrijgave vastleggen: batchnummer, job order, exacte vrijgegeven MBR-revisie, geplande batchhoeveelheid en batchspecifieke Control Recipe, met de benodigde berekeningen en validaties; vrijgavebaseline onveranderlijk. Bij batchstart startvoorwaarden opnieuw controleren en een onveranderlijke startbaseline vastleggen. Gecontroleerde wijzigingen na vrijgave of start versiegebonden en volledig traceerbaar; relevante wijzigingen vóór start leiden tot herbeoordeling of nieuwe werkvrijgave. Nieuwe MBR-revisies wijzigen bestaande vrijgegeven of gestarte Control Recipes niet; intrekking of blokkering van een MBR-revisie volgens MOC-besluiten. Onderscheid oorspronkelijk vrijgegeven, bij start en uitgevoerd. Vrijgave en start transactioneel en bestand tegen dubbele verzoeken. Baselines nooit overschrijven.

**C2 — koppeling.** Vaste koppeling per receptrevisie tussen receptstappen, processtappen, parameters en invoervelden; stabiele identificaties en expliciete revisies, niet op naam, label of positie. Relevante versies van procesroute, velddefinities en koppelingen vastleggen. Volledigheid en consistentie bij receptvrijgave valideren; iedere uitvoerbare verplichte receptstap en parameter moet uitvoerbaar of registreerbaar zijn; blokkade bij ontbrekende, inconsistente of niet-ondersteunde koppelingen. Control Recipe leidend voor batchspecifieke instructies, parameters, doelwaarden, procesgrenzen en geplande materiaalhoeveelheden. Operatorinvoerscherm behouden waar mogelijk. Onderscheid receptwaarden en geregistreerde proceswaarden, en receptgebonden procesgrenzen, productspecificaties, statistische regelgrenzen en technische veiligheidsgrenzen. Historische batches veranderen niet door gewijzigde velddefinities of routes. Wijzigingen aan vrijgegeven koppelingen met invloed op uitvoering via MOC. Geen tweede onafhankelijk recept- of parameterbeheersysteem.

**C3 — omrekening.** Alleen vast en lineair. Bestaande SI-dimensies, eenheden en gevalideerde conversies; dimensionele compatibiliteit; referentiehoeveelheden, invoerwaarden en grenzen valideren; afronding en precisie eenduidig; geen stille afrondings- of conversiefouten; reproduceerbaar en herleidbaar. Niet-ondersteunde rekenregels mogen in concepten, maar leiden niet tot productievrijgave; geen fallback naar lineair. Gebruikte regels, bronwaarden en resultaten in de Control Recipe. Architectuur voorbereid op #142 zonder die uitbreiding nu. Geen herberekening van historische Control Recipes of registraties.

**C4 — oude operatorroute.** In één keer sluiten: gebruikersinterface én onderliggende uitvoeringsmogelijkheden; server-side; geen omzeiling via oude API's, directe URL's, verouderde clients of offline synchronisatie. Gecontroleerde overgang voor gestarte batches. Alle niet-gesynchroniseerde offlinegegevens behouden; ongeldige of conflicterende registraties via een gecontroleerd conflictproces met oorspronkelijke payload, gebruiker, batchreferentie, registratie- en ontvangsttijd en reden; geen dubbele verwerking; niets stil verwijderen; beoordeling en afhandeling geautoriseerd en geregistreerd. Expliciete test dat de oude route Control Recipe-validatie, kwalificatiecontrole of andere productievoorwaarden niet omzeilt.

**C5 — dagplanning (tijdelijk).** Plannerbatches uit de bestaande dagplanning tijdelijk startbaar; overgangssituatie, geen architectuurbesluit; geregistreerd bij D120 en #147. Ook tijdens de overgang zoveel mogelijk dezelfde centrale Control Recipe-, kwalificatie- en autorisatiecontroles; geen tweede permanent batchstartmechanisme; verschil gepland/vrijgegeven/gestart zichtbaar; productie- en kwaliteitsvrijgave gescheiden. D120 niet opgelost zolang starten zonder werkvrijgave mogelijk is; #147 verplicht vóór de productiepilot; eindsituatie: geen nieuwe batch zonder geldige werkvrijgave. Gedragswijziging dagplanning alleen met afzonderlijke toestemming.

**C6 — kwalificatie.** Blokkeren bij ontbrekende vereiste kwalificatie, waarschuwing bij alleen afwijkende geplande persoon. Geldigheid, verloopdatum en intrekking controleren; geplande en werkelijk uitvoerende personen onderscheiden; afwijking in de audit; andere gekwalificeerde en bevoegde operator toegestaan; opnieuw controleren bij persoonswisseling; aanvullende eisen per processtap als het recept die stelt, gecontroleerd bij die handeling; blokkeren als de kwalificatie niet betrouwbaar vast te stellen is; geen generieke supervisor-override; eisen en controleresultaten traceerbaar; geen terugwerkende ongeldigheid door later verlopen kwalificaties. Geen HR- of LMS-functionaliteit.

**C7 — wijzigingen na start.** Klassen: (1) uitvoeringskeuze binnen vooraf goedgekeurde receptmogelijkheden — gekwalificeerde operator; (2) niet-kritische instructie — Shift Supervisor met reden en wachtwoord, alleen als het recept dat toestaat; (3) procesparameter of geplande materiaalhoeveelheid — aanvraag Shift Supervisor, onafhankelijke goedkeuring Process Engineering; (4) kwaliteitsimpact, materiaalspecificatie of -vervanging — goedkeuring Quality, plus Engineering bij procesinhoudelijke impact; (5) veiligheidsgrenzen en niet-wijzigbare voorwaarden — niet via deze functie. Onduidelijke classificatie: geen automatische goedkeuring. Expliciete grants en functiescheiding; geen zelfgoedkeuring; binnen bestaande rollen. Per wijziging: oude en nieuwe waarde met eenheid, reden, classificatie, aanvrager en goedkeurder(s), wachtwoord bij aangewezen handelingen, tijdstippen, batch, receptrevisie, Control Recipe-revisie en processtap; goedkeuring op exact de aanvraag; gewijzigde aanvraag opnieuw goedkeuringsplichtig; geen gelijktijdige of conflicterende wijzigingen; activering pas na volledige autorisatie met hercontrole van de uitvoeringsstatus; nieuwe versie of onveranderlijk event; baselines behouden; geen retrospectieve aanpassing; alleen nog niet uitgevoerde onderdelen herberekenen; operator ziet actuele versie. Onderscheid afwijking registreren ↔ doelwaarde/grens wijzigen, en werkelijk materiaalgebruik ↔ geplande hoeveelheid/specificatie wijzigen; afwijkende waarden blijven registreerbaar zonder automatische receptwijziging. Nooit automatisch de Master Recipe wijzigen; structurele verbetering via MOC. EBR-gegevens borgen zonder EBR naar voren te halen.

**ISA en documentatie.** Toetsen aan ISA-88 Part 1, 2 (voor zover relevant) en 4, ISA-95 Part 1, 3 en 4; onderscheid normmodellen, eigen besluiten, interne beheersmaatregelen, tijdelijke beperkingen en geplande functionaliteit; geen volledige conformiteitsclaim.

**Verplichte testscenario's.** Control Recipe bij vrijgave; foutieve omrekening blokkeert vrijgave; dubbele vrijgave of start geeft geen dubbele batch; nieuwe MBR-revisie verandert bestaande batches niet; ongeldige recept-veldkoppeling blokkeert receptvrijgave; correcte vaste en lineaire omrekening; niet-ondersteunde rekenregel blokkeert receptvrijgave; ongeldige dimensies of eenheden geweigerd; omzeiling via oude operatorroute en API's geblokkeerd; offlinegegevens behouden en niet dubbel verwerkt; ongekwalificeerde, verlopen of ingetrokken kwalificatie geblokkeerd; andere gekwalificeerde operator met waarschuwing; controle bij persoonswisseling; ongeautoriseerde wijziging, zelfgoedkeuring en onjuiste goedkeuringsdiscipline geweigerd; gewijzigde aanvraag opnieuw goedkeuren; goedgekeurde wijziging traceerbaar; baselines behouden; historische uitvoeringsgegevens ongewijzigd; afwijkingen registreerbaar; tijdelijke uitzondering dagplanning begrensd en gedocumenteerd.

## 14. Werkpakketvolgorde #120

1. 120.2 Koppeling recept ↔ uitvoering (C2): koppeltabellen met momentopname, conceptbeheer onder MOC, scherm in Process Engineering; daarna vrijgaveblokkade (eigen migratie, zodat bestaande vrijgavetests en fixtures in dezelfde stap meegaan).
2. 120.3 Control Recipe bij werkvrijgave (C1, C3): tabellen, afleiding en vaste/lineaire omrekening in `work_release_confirmed`, vrijgavebaseline, blokkade bij foutieve omrekening. Gebouwd in 0175: afrondingsregel `linear_round_half_away_from_zero_6` (resultaat = round(bron × gepland / referentie, 6)); eenheid van de batch gelijk aan de referentie-eenheid (database-constraint); afleidbaarheid getoetst in de controle vooraf (`control_recipe_*`-blokkades). Uitgevoerde Control Recipe (C1) = laatste revisie met de gekoppelde registraties (#120.4–120.7).
3. 120.4 Batchstart (C1, C6): startbaseline, startvoorwaarden en kwalificatie, persoonswisseling, idempotent. Gebouwd in 0176: kwalificatie-eisen gelden voor de processtap waaraan de receptfase gekoppeld is (eisen zonder fase voor de hele batch); toets bij start en bij afronding door een andere persoon; uitvoerder = gekoppeld account van de operator van de registratie (ook bij offline of papieren invoer); toets op het tijdstip van de handeling. Batches zonder Control Recipe (oude routes, C5) ongewijzigd.
4. 120.5 Oude operatorroute sluiten met conflictproces (C4); dagplanninguitzondering begrensd (C5). 120.5a gebouwd in 0177: zaak per geweigerd wachtrijverzoek (herkenning aan de apparaattijd-kop, sleutel = actie-ID of hash van inhoud), afhandeling door een ander met `execution.correct`, reden en wachtwoord. 120.5b: route sluiten tegelijk met het invoerscherm en de flowtest (die nu nog ongeplande batches aanmaakt).
5. 120.6 Gecontroleerde wijzigingen (C7). Uitwerking en autorisatiematrix in §15; gebouwd in 0179.
6. 120.7 Invoerscherm toont actuele Control Recipe-waarden; API, portalen en schermtests; #148 ketenregressie in de fase-afronding. Uitwerking in §16; gebouwd in 0180.

## 15. Uitwerking #120.6: gecontroleerde wijzigingen na start (C7)

Vastgelegd vóór de DDL (29 november 2026). Afgeleid uit C7 en de bestaande rollen (0043, D121); geen nieuwe rollen.

**Permissions** (nieuw, alleen expliciete grants, geen afleiding uit rolnamen):

| Permission | Domein | Rol | Handeling |
|---|---|---|---|
| `control_recipe.change.request` | operations | `shift_supervisor` | Wijziging aanvragen, aanvraag aanpassen (wordt nieuwe aanvraag) of intrekken |
| `control_recipe.change.approve.engineering` | engineering | `engineering_approver` | Onafhankelijke goedkeuring of afwijzing namens Process Engineering |
| `control_recipe.change.approve.quality` | quality | `quality_approver` | Goedkeuring of afwijzing namens Quality |

Scope zoals de werkvrijgave: gebied van het work request en product van de productieorder (`authorization_permits`). `process_engineer` (conceptbeheer MBR), operators, planners, managers en technische beheerders krijgen geen wijzigingsrecht.

**Klassen.** De database bepaalt de klasse uit wat er verandert; de aanvrager geeft de klasse ook op. Wijkt die af, dan wordt de aanvraag geweigerd (geen automatische goedkeuring bij onduidelijke classificatie).

| Wat verandert | Klasse | Aanvraag | Goedkeuring (allemaal vereist) |
|---|---|---|---|
| Keuze binnen vooraf goedgekeurde receptmogelijkheden | 1 | Gekwalificeerde operator | Geen. Uitgewerkt in §17 (#149) |
| Instructietekst | 2 | Shift Supervisor, reden + wachtwoord | Geen, alleen als het recept dat per instructie toestaat. Uitgewerkt in §17 (#149) |
| Doelwaarde, bedieningstolerantie of procesgrens van een niet-kritische parameter; geplande materiaalhoeveelheid | 3 | Shift Supervisor, reden + wachtwoord | `engineering_approver` + wachtwoord |
| Specificatiegrens of statistische regelgrens | 4 | Shift Supervisor, reden + wachtwoord | `quality_approver` + wachtwoord |
| Doelwaarde, bedieningstolerantie of procesgrens van een kritische parameter; vervanging van het materiaal (andere materiaalversie) | 4 | Shift Supervisor, reden + wachtwoord | `quality_approver` én `engineering_approver` (procesinhoudelijke impact), elk + wachtwoord |
| Al het andere: eenheden, datatype, structuur, stappen, verplicht/kritisch, geplande batchhoeveelheid, personeel, middelen, veiligheidsgrenzen | 5 | Niet via deze functie | — |

Klasse 1 en 2 waren tot #149 dicht; het masterrecept legt ze nu onder MOC vast en ze zijn open volgens §17 (migratie 0181).

**Regels.**
- Alleen bij een gestarte batch met Control Recipe (job order `in_execution`). Vóór de start: intrekken en opnieuw vrijgeven (C1).
- Eén open aanvraag per Control Recipe (database-index plus rij-lock); geen gelijktijdige of conflicterende wijzigingen.
- Per aanvraag één onderdeel (één grenscategorie van één parameter, of één materiaal). Vastgelegd: batch, job order, MBR-revisie, Control Recipe-basisrevisie, receptfase en processtap, oude en nieuwe waarde met eenheid, reden, klasse, aanvrager en tijd. Inhoud onveranderlijk; een vingerafdruk (SHA-256 over de inhoud) bewijst wat is goedgekeurd.
- Goedkeuring alleen op exact die vingerafdruk. Geen zelfgoedkeuring; twee goedkeuringen door twee verschillende personen. Aanpassen = nieuwe aanvraag die de oude vervangt; eerdere goedkeuringen gaan niet mee.
- Activering in dezelfde transactie als de laatste goedkeuring, na hercontrole: batch nog in uitvoering, basisrevisie nog actueel, onderdeel nog niet uitgevoerd. Mislukt de hercontrole, dan vervalt de aanvraag (`expired`) en verandert er niets.
- Niet uitgevoerd betekent: geen afgeronde stapregistratie voor de processtap van de receptfase en geen meetwaarde in het gekoppelde veld (onderdelen zonder receptfase: nog geen afgeronde stap in de batch). Afgeronde stappen en metingen worden nooit aangepast.
- Resultaat: nieuwe revisie met baseline `change`, een volledige kopie van de geldende revisie met alleen het goedgekeurde onderdeel gewijzigd. Vrijgave- en startbaseline blijven; volgende registraties koppelen aan de nieuwe revisie (0176).
- Een gewijzigde grens krijgt in de Control Recipe de nieuwe waarde. De bronwaarde uit het masterrecept blijft vastgelegd; de afwijking daarvan is via de aanvraag herleidbaar. Geen herberekening van andere onderdelen (de geplande batchhoeveelheid verandert niet).
- Een afwijkende meetwaarde of afwijkend werkelijk materiaalgebruik registreren blijft gewoon mogelijk en is geen receptwijziging. De Master Recipe verandert nooit: structurele verbetering via MOC.
- Wachtwoord bij aanvragen, goedkeuren en afwijzen; reden bij aanvragen, afwijzen en intrekken. Audit via `config_log`.

**Statussen aanvraag:** `requested` → `activated` | `rejected` | `withdrawn` | `superseded` | `expired`. Gedeeltelijk goedgekeurd blijft `requested` met de vastgelegde goedkeuringen.

**Testscenario's (F6-120-G):** ongeautoriseerde aanvraag of goedkeuring, zelfgoedkeuring, één persoon voor twee goedkeuringen, verkeerde klasse, klasse 1/2/5 geweigerd, goedkeuring op oude vingerafdruk, aangepaste aanvraag opnieuw goedkeuren, tweede open aanvraag, wijziging vóór start, wijziging van een uitgevoerd onderdeel, hercontrole bij activering, nieuwe revisie met behouden baselines, registratie na activering gekoppeld aan de nieuwe revisie, Master Recipe ongewijzigd, afwijkende meting zonder receptwijziging, geen directe tabeltoegang.

## 16. Uitwerking #120.7: invoer met Control Recipe-waarden (C2)

- **Welke revisie.** Een meting gebruikt de revisie die bij de start van de stapregistratie gold (koppeling uit 0176). Een latere wijziging (C7) raakt alleen stappen die nog niet gestart zijn (§15), dus voor een lopende stap is dat ook de actuele inhoud. Het invoerscherm toont de geldende revisie en, als die afwijkt, de actuele.
- **Welke velden.** Alleen invoervelden die in de receptrevisie aan een parameter gekoppeld zijn (0172). Andere velden en batches zonder Control Recipe houden de bestaande grenzen (veld, product, productspecificatie); dat is de afgesproken overgang (C2: invoerscherm behouden), geen tweede parameterbeheer voor recepten.
- **Receptwaarden apart.** Per meting legt de database in `control_recipe_measurement` vast: revisie, parameter, eenheid, doelwaarde en alle grenssoorten (bedieningstolerantie, procesgrens, specificatiegrens, statistische regelgrens). Onveranderlijk. De geregistreerde instelling en meetwaarde blijven wat de operator invoert; de doelwaarde wordt nooit als registratie overgenomen.
- **Markering** (database leidend, het scherm rekent hetzelfde voor tijdens het typen): buiten procesgrens of specificatiegrens = *buiten grens*; buiten bedieningstolerantie = *buiten tolerantie*; statistische regelgrenzen worden vastgelegd maar niet gemarkeerd (regelkaarten, fase 11). `waarde.grens_min/max` = procesgrens, anders specificatiegrens; veldtolerantie en productspecificatiekoppeling gelden dan niet. Technische veiligheidsgrenzen vallen buiten het MES.
- **Correcties** houden de receptwaarden van de oorspronkelijke meting.
- **Offline.** Een registratie die nog alleen op de pc bestaat, kent de Control Recipe nog niet en toont de bestaande grenzen; de server markeert bij ontvangst volgens de Control Recipe. Vooraf vastgelegde geldigheid offline volgt in #122.
- **API.** `GET /registraties/:id` geeft `control_recipe` (code, revisie, baseline, actuele revisie) en per gekoppeld veld `recept`; oudere invoerschermen negeren die extra velden (D18).

**Testscenario's (F6-120-M):** grens en markering uit de Control Recipe; receptwaarden vastgelegd en apart van de instelling; bedieningstolerantie; correctie houdt receptwaarden; ongekoppeld veld ongewijzigd; projectie per registratie, leeg zonder Control Recipe; onveranderlijk; geen directe tabeltoegang. API-test en Chrome-test planning (invoerscherm toont revisie en receptwaarden, markering tijdens typen, opgeslagen meting).


## 17. Uitwerking #149: vooraf goedgekeurde uitvoeringskeuzes en aanpasbare instructies (C7 klasse 1 en 2)

Vastgelegd vóór de DDL (29 november 2026, D125/D126). Bouwt op §15; dezelfde aanvraagtabel, vingerafdruk, audit en revisieregels. Geen nieuwe rollen of permissions.

**In het masterrecept (onder MOC).** Twee nieuwe soorten receptinhoud per revisie, alleen in concept wijzigbaar (zelfde slot, wijzigingsteller en audit als de overige inhoud), opgenomen in de MOC-vergelijking en, zodra ze bestaan, in de beoordelingsmomentopname (revisies zonder deze inhoud houden exact dezelfde momentopname):
- *Aanpasbare instructie* (`recipe_instruction_adjustment`): markering per instructie dat de Shift Supervisor de tekst na vrijgave van de batch mag aanpassen (niet-kritische instructie). Zonder markering is een instructie niet aanpasbaar. Vergelijking onder Instructies.
- *Uitvoeringskeuze* (`recipe_execution_option`): een vooraf goedgekeurd alternatief voor een numerieke parameter, met code, naam en volledige waarden voor doelwaarde, bedieningstolerantie en procesgrens. Een keuze heeft precies dezelfde grenssoorten (en binnen een grenssoort dezelfde ingevulde waarden) als de parameter; specificatie- en statistische regelgrenzen horen niet bij een keuze en blijven gelijk. Vergelijking onder Procesparameters.

**Vrijgaveblokkades** (receptvrijgave): keuze bij een niet-numerieke parameter of een parameter zonder receptfase met processtap; keuze die niet (meer) dezelfde vorm heeft als de grenzen van de parameter; ondergrens boven bovengrens; doelwaarde buiten de eigen procesgrens of bedieningstolerantie; waarde buiten de specificatiegrens van de parameter; geheel getal vereist maar niet gegeven. De guard geeft dezelfde fouten direct bij het opslaan.

**In de Control Recipe.** Bij iedere vrijgavebaseline legt de database vast welke instructies aanpasbaar zijn (`adjustable` per instructie) en welke keuzes er zijn (`control_recipe_execution_option`: bronwaarden uit het masterrecept en de omgerekende waarden, met dezelfde omrekening als de grenssoort van de parameter, vast of lineair). Start- en wijzigingsrevisies nemen dit ongewijzigd over. Onveranderlijk.

**Klasse 1 — uitvoeringskeuze.**
- Wie: de uitvoerder van de stap, met `execution.start` in de scope van de batch en met geldige kwalificaties die de Control Recipe voor die receptfase (en de hele batch) eist, op het moment van de keuze. Geen wachtwoord; wel persoonlijk ingelogd. Opmerking optioneel.
- Wanneer: vanaf de werkvrijgave (job order vrijgegeven of in uitvoering), zolang de stap van de receptfase nog niet gestart is en het gekoppelde veld geen meting heeft. Een keuze vóór de batchstart komt mee in de startbaseline (de startbaseline neemt de laatste revisie sinds de actieve vrijgave over). Een nieuwe werkvrijgave begint opnieuw bij het recept.
- Wat: de doelwaarde, bedieningstolerantie en procesgrens van de parameter krijgen de waarden van de keuze (bronwaarde en omgerekende waarde). Alleen keuzes uit de Control Recipe; geen vrije invoer. Een andere keuze maken mag zolang de stap niet gestart is (nieuwe revisie per keuze).
- Vastgelegd als activated aanvraag in `control_recipe_change` (klasse 1, `execution_option`, geen goedkeuringen) met oude en nieuwe waarden, keuzecode, uitvoerder en tijd; nieuwe revisie `change`.

**Klasse 2 — aanpasbare instructie.**
- Wie: Shift Supervisor (`control_recipe.change.request`), met reden en wachtwoord. Geen goedkeuring.
- Wanneer: bij een gestarte batch (zoals C7: na start), alleen voor een instructie die in de Control Recipe als aanpasbaar is vastgelegd, zolang de stap van de receptfase nog niet gestart is. Alleen instructies bij een receptfase kunnen als aanpasbaar worden gemarkeerd.
- Wat: alleen de tekst; bevestigingsplicht, volgorde en element blijven. Nieuwe revisie `change`; de oorspronkelijke tekst blijft in het masterrecept en in de aanvraag.
- Zichtbaar maken van instructies in het invoerscherm hoort bij #121; de API levert de actuele instructies al in de Control Recipe.

**Gemeenschappelijk.** Geen keuze of aanpassing zolang er een open aanvraag (klasse 3/4) voor dezelfde Control Recipe loopt (geen gelijktijdige wijzigingen). Klasse 2, 3 en 4 alleen bij een gestarte batch; klasse 1 al vanaf de werkvrijgave, omdat de keuze vóór de start van de stap valt (ook bij de eerste stap). Klasse 5 blijft dicht. Een keuze of wijziging en de start van een stap kruisen elkaar niet: de wijzigingsfuncties nemen een exclusief slot op job order en Control Recipe (in die volgorde); een stapstart wacht daarop via de job order (batchstatus) en neemt daarnaast expliciet een gedeeld slot op de Control Recipe, zodat dit niet van de batchtrigger afhangt. Test F6-149-E05 met twee verbindingen. Afwijkende meetwaarden blijven gewone registraties.

**Niet in deze stap.** Alternatieve materialen als vooraf goedgekeurde keuze (nu klasse 4); keuzes zonder parameter (bijvoorbeeld alternatieve procedurepaden); tonen van instructies in het invoerscherm (#121).

**Testscenario's (F6-149).** Markering en keuze alleen in concept, in vergelijking en momentopname (en revisies zonder deze inhoud ongewijzigd); vorm-, grens- en specificatieblokkades; Control Recipe legt aanpasbaarheid en keuzes vast, ook lineair omgerekend; klasse 1 door gekwalificeerde uitvoerder vóór en na batchstart, startbaseline neemt de keuze over, registratie gebruikt de gekozen grenzen; geweigerd zonder bevoegdheid, zonder kwalificatie, na start van de stap, met onbekende of gelijke keuze, bij open aanvraag; klasse 2 door Shift Supervisor met reden en wachtwoord, geweigerd voor niet-aanpasbare instructie, door operator, met verkeerd wachtwoord en na start van de stap; idempotent bij herhaald verzoek-ID; slot tussen keuze en stapstart; Master Recipe ongewijzigd; geen directe tabeltoegang.

## 18. Ontwerpcontract #142: gecontroleerde receptberekeningen (D106; besluit D127)

Stand (29 november 2026): het masterrecept kent sinds #141 complexe schaalregels (soort niet-lineair, parameterafhankelijk of equipmentafhankelijk) met getypeerde invoer (batchhoeveelheid, parameter, equipment-eigenschap, constante), exacte conversieversies, uitvoerkoppeling aan een grens of materiaalhoeveelheid en een begrensde formule (postfix, grammatica v1: optellen, aftrekken, vermenigvuldigen, delen, macht) met statische dimensiecontrole. Zulke regels blokkeren nu altijd de receptvrijgave (`complex_scaling_unproven`) en de werkvrijgave (`control_recipe_unsupported_scaling`); de Control Recipe kent alleen vast en lineair (C3). Hieronder de voorstellen. **Besluit (D127, 29 november 2026):** R1, R3, R4, R5, R6 en R7 volgens voorstel; R2 volgens het alternatief: massa ↔ volume en massa ↔ stofhoeveelheid wél, uitsluitend met een versiegebonden dichtheid of molmassa van de materiaalversie.

| Punt | Voorstel | Alternatief |
|---|---|---|
| R1 Omvang pilot | Alle vier invoersoorten; equipment-eigenschap alleen als de job order precies één toegewezen middel van de vereiste klasse heeft met een vastgelegde, geldige waarde van die eigenschap op het moment van vrijgave. | Alleen batchhoeveelheid en constanten (geen parameter- of equipmentafhankelijkheid) in de pilot. |
| R2 Eenheden | Iedere invoer naar de eenheid van de invoer via precies de vastgelegde conversieversie (factor en verschuiving; verschuiving alleen bij absolute waarden, nooit bij verschillen); uitkomst exact in de uitvoereenheid en die moet gelijk zijn aan de eenheid van de gekoppelde grens of hoeveelheid. Geen omzetting massa ↔ volume of massa ↔ stofhoeveelheid in de pilot (blokkade). | Dichtheid of molmassa als versiegebonden materiaaleigenschap toevoegen. |
| R3 Rekenen | Exacte decimalen (PostgreSQL numeric); delen op 20 decimalen, macht alleen met een geheel getal als exponent (−10 tot 10); delen door nul, ongedefinieerde uitkomst, te groot getal of overloop = blokkade. Eindresultaat afronden half weg van nul op 6 decimalen (zoals lineair), daarna controleren tegen de overige grenzen van de parameter (doel binnen procesgrens en specificatie; hoeveelheid groter dan nul). | Afronden op het aantal decimalen van het gekoppelde invoerveld. |
| R4 Parameterafhankelijkheid | Een parameterinvoer gebruikt de doelwaarde van die parameter in dezelfde Control Recipe-afleiding (na diens eigen omrekening); volgorde uit de afhankelijkheden, een kring is een blokkade (bestaat al bij het opslaan, nu ook bij afleiding). Alleen doelwaarden, geen grenzen of metingen. | Ook gemeten waarden van eerdere stappen (dat is procesregeling tijdens uitvoering; past niet bij C3/Level 3). |
| R5 Moment | Alleen bij de werkvrijgave (afleiding Control Recipe). Vastgelegd per resultaat: regelcode en MBR-revisie, alle invoer met bron, oorspronkelijke waarde en eenheid, gebruikte conversieversie en omgerekende waarde, middel en eigenschapsversie, tussenresultaat vóór afronding, afronding en eindwaarde. Nooit herberekenen: een nieuwe vrijgave levert een nieuwe revisie; wijzigingen na start (C7) rekenen afhankelijke waarden niet mee om. | Herberekenen bij batchstart als het middel wisselt. |
| R6 Receptvrijgave | De algemene blokkade vervalt alleen voor regels die volledig zijn: formule aanwezig, iedere invoer gebruikt, dimensies kloppen, uitvoereenheid gelijk aan de koppeling, geen kring, exponenten en invoersoorten binnen R1–R4. Verder blijft de bestaande beoordeling (MOC, Engineering en Quality) gelden. In Process Engineering een proefberekening op de referentiehoeveelheid ter controle (geen vrijgavebewijs). | Verplichte vastgelegde proefberekening per regel als vrijgavevoorwaarde. |
| R7 Grenzen van de rekenfunctie | Geen scripts, geen vrije tekst als formule, geen procesbesturing, geen massabalans (#143). | — |

Testscenario's na akkoord: vaste en lineaire regels ongewijzigd; correcte niet-lineaire, parameter- en equipmentafhankelijke berekening met vastgelegde herleiding; conversie met factor en verschuiving, geen verschuiving bij verschil; blokkades bij ontbrekende invoer, ontbrekend of meervoudig middel, ontbrekende eigenschapswaarde, verkeerde eenheid, context­afhankelijke omzetting, kring, deling door nul, niet-gehele exponent, overloop en uitkomst buiten de grenzen; geen herberekening van bestaande Control Recipes.

### 18.1 Technische uitwerking na D127 (vastgelegd vóór de DDL; gebouwd in 0182)

- **Rekenen in samenhangende SI-eenheden.** De catalogus kent per eenheid alleen een code en een grootheid; voor vermenigvuldigen en delen met verschillende eenheden (bijvoorbeeld g × kg/L) is de schaal van iedere eenheid nodig. Daarom krijgt iedere eenheid die in een complexe regel voorkomt een versiegebonden *SI-factor* (`measurement_unit_coherent_factor`: waarde in de samenhangende SI-eenheid = waarde × teller / noemer + verschuiving; verschuiving alleen bij absolute grootheden), beheerd met dezelfde bevoegdheid als de eenhedencatalogus. Evaluatie: bronwaarde → (vastgelegde conversieversie naar de eenheid van de invoer, als die is opgegeven) → SI → formule → terug naar de uitvoereenheid. Een invoer met verschuiving (zoals °C) mag niet in een complexe formule (gebruik K); de uitvoer mag wel. Ontbrekende SI-factor = blokkade.
- **Dichtheid en molmassa (R2).** Versiegebonden eigenschap per materiaalversie (`material_property_value`: soort dichtheid of molmassa, waarde, eenheid met de juiste dimensie, condities, bron), onveranderlijke revisies, beheer met `material.definition.manage`. In een regel als nieuwe invoersoort *materiaaleigenschap* van een materiaalvereiste van dezelfde receptrevisie; de formule laat de omzetting dus zichtbaar zien (bijvoorbeeld hoeveelheid ÷ dichtheid). De laatste revisie op het moment van vrijgave telt; die wordt vastgelegd.
- **Middel (R1).** Een equipment-invoer gebruikt het enige actief toegewezen middel van de job order met een capaciteits- of eigenschapswaarde voor die eigenschapsdefinitie (laatste revisie bij vrijgave). Geen of meer dan één = blokkade.
- **Uitvoer.** Een regel levert één waarde: de doelwaarde van een gekoppelde doelwaardegrens of de geplande hoeveelheid van een gekoppelde materiaalvereiste. Een regel gekoppeld aan een grens met onder- en bovengrens is in de pilot niet uitvoerbaar (blokkade).
- **Macht.** Alleen met een constante, gehele exponent van −10 tot 10 als rechteroperand.
- **Vastlegging.** `control_recipe_calculation` per resultaat met regel, invoer (bron, waarde, eenheid, conversieversie, SI-waarde, eigenschaps- of middelrevisie), tussenresultaat in SI, onafgeronde en afgeronde waarde; in de Control Recipe `scaling = 'rule'` met de bronwaarde uit het masterrecept.
- **Blokkades.** Receptvrijgave: `complex_scaling_unproven` alleen nog voor een onvolledige regel, met de reden (formule of koppeling ontbreekt, grens met onder- en bovengrens, ongebruikte invoer, ongekoppelde middeleigenschap, eenheid zonder SI-factor, macht buiten −10..10), plus een uitvoeringskeuze op een berekende parameter (`execution_option_invalid`). Werkvrijgave: `control_recipe_unsupported_scaling` voor een onvolledige regel, `control_recipe_calculation_failed` als de proefberekening mislukt (reden zichtbaar in Bezetting batch).

## 19. Ontwerpcontract #121: procedure-uitvoering, instructies, middelen en ISA-88-statussen (besloten, D128; gebouwd in 0183)

Stand (29 november 2026, schema 0182): receptfasen zijn gekoppeld aan processtappen (#120.2), de stap van een fase is de eenheid van uitvoering; bij de start van iedere stap gelden kwalificaties (0176) en bij de batchstart de middelenblokkade. Instructies staan in de Control Recipe (met `confirmation_required` en, sinds #149, `adjustable`) maar zijn in het invoerscherm niet zichtbaar. De batch kent de PoC-statussen `gepland`, `in_productie`, `in_beoordeling`, `in_lot`, `afgekeurd`, `vervallen`; de job order `planned → dispatched → in_execution → completed | cancelled`, maar `completed` wordt nergens gezet. Geen procesbesturing (Level 2) — het MES legt vast wat moet en wat gebeurde.

| Punt | Voorstel | Alternatief |
|---|---|---|
| U1 Instructies | Het invoerscherm toont bij een gestarte stap de instructies van de receptfase uit de geldende revisie (ook een aangepaste tekst, klasse 2). Instructies met bevestigingsplicht vinkt de uitvoerder af; de bevestiging wordt vastgelegd (instructiecode, revisie, tekst zoals getoond, wie, wanneer, pc). **Afronden van de stap kan pas als alle bevestigingsplichtige instructies bevestigd zijn**; offline bevestigen gaat mee in de wachtrij met de afronding. | Ontbrekende bevestiging niet blokkeren, maar als afwijking vastleggen (zichtbaar voor de ploegleider). |
| U2 Middelen | Bij de start van iedere stap (niet alleen de batchstart) controleert de database dat het toegewezen middel voor die receptfase niet geblokkeerd is (status van fase 4); het invoerscherm toont welk middel is toegewezen. Een ander middel dan gepland kan niet in deze stap (wijziging van de toewijzing blijft planning, vóór de start). | Alleen bij de batchstart controleren (zoals nu). |
| U3 Vasthouden (hold, P09) | Nieuwe operationele blokkade naast de kwaliteitsbeoordeling: de ploegleider zet een gestarte batch *vast* met reden en wachtwoord; dan start geen nieuwe stap (lopende stappen mogen worden afgerond), en *vrijgeven* heft het op. Onafhankelijk van `in_beoordeling` (Kwaliteit). Historie vastgelegd. | Geen nieuwe blokkade: `in_beoordeling` blijft de enige manier om een batch stil te zetten. |
| U4 Einde batch en job order | ISA-88-status als afgeleide projectie per batch: *klaar voor start* (vrijgegeven), *actief*, *vastgehouden*, *voltooid*, *afgebroken*. *Voltooid* = alle verplichte gekoppelde receptfasen afgerond (of batch in een lot); dan zet de database de job order op `completed`. *Afgebroken* = batch afgekeurd; de job order gaat dan naar `cancelled` met reden (vervangend werk is een nieuwe job order). | Job order pas `completed` bij lotvorming (#104); afgekeurde batch laat de job order `in_execution` tot de planner beslist. |

Overig volgens bestaande besluiten, geen keuze nodig: instructies en bevestigingen onveranderlijk en per revisie (A07, M06); oudere invoerschermen zonder bevestigingsfunctie kunnen een stap met bevestigingsplichtige instructies niet afronden en krijgen een duidelijke melding (D18: weigeren is toegestaan voor een nieuwe functie, de wachtrij blijft bewaard en komt in het conflictproces van #120.5); Production Execution-portaal en offline geldigheid zijn #122.

Testscenario's na besluit: instructies van de juiste fase en revisie zichtbaar; bevestiging vastgelegd met getoonde tekst; afronden zonder bevestiging volgens U1; geblokkeerd middel bij een latere stap volgens U2; vasthouden en vrijgeven met rechten, reden, historie, geen nieuwe stap tijdens vasthouden, wel afronden; statusprojectie en job-orderovergangen volgens U4; batches zonder Control Recipe ongewijzigd.

**Besluit (D128):** U1, U2, U3 en U4 volgens voorstel. Uitwerking in 0183:

| Onderdeel | Regel |
|---|---|
| Instructies van een stap | Uit de revisie die bij de start van de stap gold (`control_recipe_execution_link`): de gekoppelde receptfase(n) en alle hogere niveaus. Instructies van een hoger niveau gelden in iedere stap daaronder. |
| Bevestigen | `control_recipe_instruction_confirm` met verzoek-ID, alleen bij een open stap, alleen bevestigingsplichtige instructies van die stap, met `execution.record` binnen de scope van de job order; de getoonde tekst moet gelijk zijn aan de revisietekst (anders 409, opnieuw laden). Vastgelegd: instructie, receptfase, getoonde tekst, gebruiker, operator, pc, apparaattijd, ontvangsttijd, revisie; onveranderlijk. Hetzelfde verzoek-ID of een tweede bevestiging levert geen tweede regel. Offline toegestaan (`/registraties/:id/instructies`). |
| Afronden | Geweigerd (409) zolang een bevestigingsplichtige instructie van die stap niet bevestigd is; nagelevering is uitgezonderd. Oudere invoerschermen krijgen dezelfde melding (D18: weigeren mag voor een nieuwe functie); een afronding uit de wachtrij wordt een conflictzaak (#120.5). |
| Middel | Bij iedere stapstart: geen geblokkeerd middel dat aan de receptfase of een hoger niveau is toegewezen (`control_recipe_step_equipment`). Het invoerscherm toont het middel. |
| Vasthouden | `batch_hold_set` / `batch_hold_release`, permission `execution.hold`, reden (3–2000 tekens) en wachtwoord, verzoek-ID. Alleen een gestarte batch (`in_execution`, batch in productie of in beoordeling) of een voltooide batch met een open herbewerking (D177); in dat laatste geval geldt vasthouden tot vrijgeven, ook als de herbewerking wordt ingetrokken, en is er zolang geen lotvorming (D178); één open vasthouden per batch; exclusief slot op de Control Recipe (dezelfde volgorde als de batchstart), zodat vasthouden en een stapstart elkaar niet kruisen. Tijdens vasthouden start geen stap (ook geen herbewerking of nalevering); afronden van een lopende stap mag. Historie onveranderlijk. |
| ISA-88-status | Afgeleid, niet opgeslagen: *afgebroken* (batch afgekeurd), *geannuleerd*, *voltooid* (job order completed, batch in lot, of alle verplichte gekoppelde fasen afgerond zonder open herbewerking), *vastgehouden*, *actief*, *klaar voor start*. Loopt er een herbewerking, dan *herbewerking open* in plaats van actief of voltooid (D176). |
| Einde job order | Na de afronding van de laatste verplichte gekoppelde receptfase: `completed` op naam van wie afrondde. Bij afkeur (batchbesluit van Kwaliteit): `cancelled` met reden "Batch afgekeurd: …" op naam van de beslisser. Bij lotvorming: `completed`. Een gestarte job order kan niet handmatig eindigen. Zonder persoonlijk bewijs (bijvoorbeeld beheertaken) blijft de job order staan. |

Beperkingen: een registratie die alleen lokaal bestaat (offline gestart) toont nog geen instructies; na synchronisatie wel. Na voltooiing zijn geen uitvoeringskeuzes of wijzigingen meer mogelijk (job order niet meer `in_execution`). Production Execution-portaal en offline geldigheid zijn #122.

## 20. Ontwerpcontract #122: offline geldigheid, synchronisatie en Production Execution (besloten, D129)

Stand (29 november 2026, schema 0183). Het invoerscherm (Production Execution) bewaart de wachtrij op de pc; de server toetst iedere actie bij ontvangst en legt een geweigerde actie vast als zaak ter beoordeling (#120.5). Persoonlijke gegevens (werkvoorraad, registraties van de server) staan alleen in het geheugen en zijn na herladen zonder verbinding weg; het persoonlijke token en de uitvoeringssessie gelden 12 uur. Een registratie die offline start, kent de Control Recipe niet (grenzen van het veld, geen instructies), dus een stap met bevestigingsplichtige instructie wordt bij synchronisatie een zaak. Een ingetrokken vrijgave of een vastgehouden batch is offline niet zichtbaar. D89: R11 (offline alleen vooraf vrijgegeven werk binnen geldigheidsvoorwaarden), P12 (offline bevoegdheid tijdgebonden en beperkt), MBR-EBR-ontwerp (lokaal vastgelegde Control Recipe, unieke acties, server valideert revisie en autorisatie; procedure voor urgente blokkade).

| Punt | Voorstel | Alternatief |
|---|---|---|
| V1 Offline werkpakket | Bij verbinding haalt de pc per vrijgegeven of gestarte batch binnen de scope van de ingelogde persoon een **werkpakket**: batch, job order, Control Recipe-revisie met stappen, receptwaarden per veld, instructies en middelen, plus een **offline-geldig-tot** = het vroegste van: einde vrijgave (`valid_until`), 12 uur na ophalen, einde persoonlijke sessie. Bewaard op de pc (IndexedDB, gekoppeld aan persoon en pc, gewist bij afmelden). Offline start en invoer alleen voor batches met een geldig werkpakket; het scherm toont "Offline geldig tot …". | Geen pakket: offline alleen doorgaan met wat in het geheugen staat (zoals nu). |
| V2 Duur | Offline-geldig maximaal **12 uur** (één persoonlijke sessie). Daarna geen nieuwe offline start; lopende invoer blijft bewaard en gaat als zaak ter beoordeling. | Korter: één ploeg (8 uur). |
| V3 Wat offline mag | Starten (binnen werkpakket), meten, grondstoffen, instructies bevestigen, afronden, stilstand en overdracht (bestaand). **Niet offline:** uitvoeringskeuze (klasse 1), vasthouden/vrijgeven, wijzigingen, kwaliteitsbesluiten, correcties (zoals nu). | Uitvoeringskeuze ook offline (in de wachtrij, server weigert als intussen ongeldig). |
| V4 Urgente blokkade | Centraal ingrijpen (intrekken vrijgave, vasthouden, middel blokkeren, recept intrekken) werkt direct op de server; de vloer wordt mondeling/telefonisch geïnformeerd (procedure in de handleiding). Bij synchronisatie wordt een actie die **na** het centrale besluit is ontvangen of op het apparaat is gedaan, geweigerd en een zaak ter beoordeling (feiten blijven bewaard); acties van vóór het besluit worden gewoon verwerkt. | Iedere offline actie na een centrale blokkade altijd ter beoordeling, ongeacht het tijdstip. |
| V5 Production Execution | Geen nieuw los portaal: het invoerscherm wordt het Production Execution-portaal met per stap de ISA-88-status van de batch (vastgehouden, voltooid), offline-geldigheid, instructies en middelen uit het werkpakket, en een lijst "Mijn wachtrij en zaken" (eigen geweigerde acties met reden). | Apart Production Execution-portaal in de portaalomgeving naast het invoerscherm. |

Overig volgens bestaande besluiten: unieke verzoek-ID's en apparaattijd met klokcorrectie (D43); server blijft leidend en toetst revisie, autorisatie, kwalificatie, vasthouden en middelen opnieuw bij ontvangst; oudere invoerschermen blijven werken (D18), maar zonder werkpakket geen offline start van werk met Control Recipe; geen persoonlijke wachtwoorden of tokens in de wachtrij; geen procesbesturing.

Testscenario's na besluit: werkpakket alleen binnen scope en met juiste revisie; offline start en invoer met receptwaarden en instructies; verlopen pakket weigert offline start; intrekking/vasthouden/middelblokkade vóór en na een offline actie volgens V4; herhaalde synchronisatie zonder dubbele feiten; afmelden wist het pakket; schermtest offline met herladen.

**Besluit (D129):** V1–V5 volgens voorstel; aanvulling V4: intrekking, annulering en receptintrekking worden nooit teruggedraaid. Uitwerking in 0184:

| Onderdeel | Regel |
|---|---|
| Werkpakket | `production_execution_package()` / `GET /werkvoorraad/werkpakket`: per batch met Control Recipe (job order vrijgegeven of gestart, batch gepland, in productie of in beoordeling) waarvoor de persoon `execution.start` of `execution.record` heeft: status, vasthouden, stappen waarin de batch nu klaarstaat, Control Recipe-code en revisie, per gekoppelde stap de receptwaarden per veld, instructies (receptfase en hogere niveaus) en middelen. `offline_valid_until` = het vroegste van 12 uur na ophalen en einde van de persoonlijke uitvoeringssessie; per batch ook het einde van de vrijgave. |
| Op de pc | Bewaard in de pc-opslag onder één sleutel met persoon, operator en pc, samen met de stappenconfiguratie; vernieuwd bij elk stapscherm met verbinding; gewist bij afmelden. Zonder verbinding: stappen en klaarstaande batches uit het pakket (ook na herladen), start alleen binnen de geldigheid en niet bij een vastgehouden batch; de lokale registratie krijgt receptwaarden, instructies en middelen, zodat bevestigen offline kan. |
| Tijdstipregel (V4) | Apparaattijd telt binnen 12 uur (`execution_offline_moment`); ouder telt als servertijd. Vasthouden en middelblokkade weigeren een stapstart alleen als ze vóór het moment van de start golden; het verlopen van de werkvrijgave telt op het moment van de batchstart. Intrekking, annulering en receptintrekking: altijd geweigerd en zaak ter beoordeling (#120.5). |
| Eigen zaken (V5) | `execution_input_case_mine()` / `GET /conflicten/offline-invoer/mijn`: eigen geweigerde acties (open, of de laatste 14 dagen) met reden en afhandeling, zonder inhoud; in het invoerscherm onder Verzenden → "Mijn zaken ter beoordeling". |
| Production Execution | Het invoerscherm: "Zonder verbinding verder werken kan tot" per stapscherm, labels Vastgehouden en Werkpakket verlopen per batch, instructies en middel per stap (#121), eigen zaken. |

Beperkingen: een pakket wordt alleen vernieuwd als een stapscherm met verbinding opent; een lot-stap en batches zonder Control Recipe vallen buiten het pakket (bestaand offline gedrag, server beslist); een stap van een al gestarte batch die na herladen zonder verbinding verder moet, verschijnt alleen als het pakket hem als klaarstaand kende. Praktijktest op een echte Windows-pc met netwerkuitval nog niet uitgevoerd.


## 21. Ontwerpcontract #104, #105 en #147: route, lotvorming en dagplanning (besloten, D130)

Stand (29 november 2026, schema 0184). Een batch met Control Recipe loopt nu door de **actuele productroute** (`route()`, `werkvoorraad`), niet door de stappen van zijn Control Recipe; een routewijziging tijdens de uitvoering verandert dus de volgorde van lopend werk. Lotvorming is de PoC-functie `maak_lot`: precies 4 batches (D55), los van work requests; `work_request.status = lot_formed` wordt nog geweigerd (0A000). De lotnorm staat per MBR-revisie (`recipe_lot_rule`: 1–50, afwijkingsreden altijd, goedkeuring optioneel) en wordt bij het work request vastgelegd. De dagplanning (Batches plannen, Stappen plannen, lotvoorstellen van 4 batches, capaciteit per stap) bestaat naast de werkvrijgave; plannerbatches zonder werkvrijgave zijn tijdelijk startbaar (D124/C5). D89: A06, A09, P06, R04, MBR-EBR-ontwerp (lot eigen Control Recipe, norm en werkelijk aantal historisch vast, 1–50, gemengde MBR-versies tenzij expliciet incompatibel, afwijkingsreden en MBR-afhankelijke goedkeuring).

| Punt | Voorstel | Alternatief |
|---|---|---|
| L1 Route van een batch (#104) | Een batch met Control Recipe volgt de **stappen van zijn Control Recipe** in procedurevolgorde (vast bij de vrijgave); een latere wijziging van de productroute raakt lopend werk niet. Batches zonder Control Recipe blijven de productroute volgen. | Productroute blijft leidend; routewijziging alleen als er geen lopend werk is. |
| L2 Lotvorming (#104/#105) | Lot = work request. In de lotstap kiest de operator het work request; alle **voltooide** batches gaan erin. Een open job order moet eerst voltooid of geannuleerd zijn. Wijkt het aantal af van de norm, dan is een reden verplicht en, als het recept dat eist, goedkeuring door de ploegleider met wachtwoord. Lot krijgt een eigen lot-Control Recipe: samenstelling, norm en werkelijk aantal, en de Control Recipe-revisies van de batches, onveranderlijk. | Lot automatisch vormen zodra de laatste job order voltooid is. |
| L3 Lotstappen | Na lotvorming volgen lotstappen de productroute zoals nu (het MBR kent nog geen procedure op lotniveau); de lot-Control Recipe legt vast welke route-stappen golden. Een lotprocedure in het MBR volgt later (fase 7/EBR of apart punt). | Nu al een procedure op lotniveau in het MBR bouwen. |
| L4 Dagplanning (#147) | Nieuwe batches alleen via werkvrijgave: **Batches plannen** (plannerbatches) en **lotvoorstellen** maken geen nieuw werk meer; bestaande plannerbatches en lotvoorstellen blijven zichtbaar en kunnen worden afgerond (historie blijft). **Stappen plannen** blijft, voor vrijgegeven batches. Capaciteit per stap blijft als hulpmiddel. De PoC-regel "precies 4 batches" geldt alleen nog voor bestaande plannerbatches. | Dagplanning ongewijzigd naast de werkvrijgave laten bestaan tot na de pilot. |

Overig volgens bestaande besluiten: gemengde receptrevisies binnen een lot alleen als ze niet expliciet incompatibel zijn (al bij planning en opnieuw bij lotvorming); batchen van één product (D55); norm en werkelijk aantal historisch vast; geen automatische omzetting van bestaande plannerbatches naar job orders; offline lotvorming alleen voor bestaande PoC-lots, lotvorming van een work request vereist verbinding (centrale samenstelling).

Testscenario's na besluit: batch volgt zijn Control Recipe ook na routewijziging; lot uit precies de voltooide batches van het work request; afwijking van de norm met reden en zo nodig goedkeuring; incompatibele revisies geweigerd; open job order blokkeert lotvorming; lot-Control Recipe onveranderlijk; geen nieuwe plannerbatch of lotvoorstel meer, bestaande blijven afrondbaar.

**Besluit (D130):** L1–L4 volgens voorstel. Uitwerking L1–L3 in 0185 (L4 volgt apart):

| Onderdeel | Regel |
|---|---|
| Route (L1) | `batch_route(batch)`: bij een Control Recipe met minstens één gekoppelde stap de gekoppelde stappen van de geldende revisie, gesorteerd op de procedureboom; anders de productroute. Startvolgorde (`controleer_stapregistratie`), werkvoorraad, herbewerking, eerste stap van de batchstart en "klaar voor een lot" gebruiken deze route. De vorige stap is de vorige **verplichte** stap; een facultatieve fase mag, maar houdt niets tegen. Een Control Recipe zonder gekoppelde stap (recept van vóór de koppelplicht) volgt de productroute. |
| Lotvorming (L2) | `work_request_form_lot` / `POST /lots/work-requests/:id`, met verbinding, permission `execution.lot.create` in de scope van het work request. Voorwaarden: work request open, geen job order meer gepland, vrijgegeven of in uitvoering, minstens één voltooide batch, alle voltooide (niet afgekeurde) batches klaar voor een lot, revisies niet expliciet incompatibel. Afwijking van de norm: reden (3–2000 tekens); eist het recept goedkeuring, dan alleen door iemand met `execution.correct` (ploegleider) en wachtwoord. Het lot, de batches (`in_lot`), het work request (`lot_formed`, met historie) en de registratie van de lotstap ontstaan in één transactie; herhaald lot-ID geeft de vastgelegde uitkomst. PoC-`maak_lot` weigert batches met Control Recipe. |
| Lot-Control Recipe | `lot_control_recipe`: norm, werkelijk aantal, reden, of goedkeuring vereist was en door wie, samenstelling (batch, job order, Control Recipe en revisie, MBR-versie) en lotroute (lotstappen van de productroute op dat moment); onveranderlijk; leesbaar via `lot_control_recipe_read`. |
| Lotstappen (L3) | Volgen de productroute zoals voorheen. |


**Uitwerking L4 (#147, migratie 0186):**

| Onderdeel | Regel |
|---|---|
| Plaats van de regel | In de databasefuncties zelf (`plan_batches`, `bewaar_lot_voorstel`), niet alleen in de API of het scherm (D9). Een gedeelde controle `legacy_planning_retired_guard` weigert met 55000 (API 409) tenzij de sessie de **eigenaar** van het schema `fabriek` is en geen andere rol heeft aangenomen (`SET ROLE`). |
| Waarom de eigenaar | De applicatie kan nooit als eigenaar draaien: de API weigert bij het starten een login met eigendom of extra rollen (D24, `controleerRuntimeRechten`). Directe tabelrechten op `batch`, `lot_voorstel` en `lot_voorstel_batch` heeft `mes_app` niet (0077/0084). Testfixtures, `tools/genereer_testdata.py` en `db/seed_demo.sql` draaien als eigenaar en blijven werken. Omdat ook `SET ROLE mes_app` binnen een eigenaarsessie geweigerd wordt, is de weigering ook in `tests/test_regels.py` aantoonbaar. |
| Batches plannen | `POST /planning/batches` blijft bestaan voor oudere schermen (D18) maar geeft altijd 409 met uitleg. Bestaande plannerbatches: verschuiven, andere dag, opmerking, laten vervallen, starten en afronden blijven zoals ze waren. De werkvrijgave maakt haar batches zelf (0165/0175) en raakt deze regel niet. |
| Lotvoorstellen | `POST` en `PUT /planning/lotvoorstellen` geven 409: geen nieuw voorstel en ook geen andere samenstelling van een open voorstel. Een open voorstel kan nog in Stappen plannen (lotstap), in de lotstap worden gebruikt (exact of met reden afwijkend) of laten vervallen. De historie blijft zichtbaar. |
| Later | Sinds D191 (schema 0298) zijn lotvoorstellen en de lotvorming zonder recept helemaal weg; de tabel hierboven en hieronder beschrijft de stand van 0186. Goedkeuren met twee personen: D190 (0297). |
| Blijft | Stappen plannen (ook de lotstap voor bestaande voorstellen), Dagoverzicht, Batchroute, capaciteit per stap en afwijkende dagen, etiketten. PoC-lotvorming met precies 4 batches alleen nog voor batches zonder Control Recipe (al in 0185). |
| Schermen | Portaal Planning: knoppen "Batches plannen" (kop en per dag) en "Nieuw lotvoorstel" en "Aanpassen" weg; uitleg verwijst naar Productieorders en werkvrijgave en naar de lotstap. Menunaam "Batches plannen" blijft (D68); hernoemen is een open voorstel. Hulpteksten bijgewerkt. |
| Tests | API- en Chrome-tests die plannerbatches of lotvoorstellen via API of scherm maakten, maken ze nu als eigenaarfixture; per pad blijft een weigeringstest (planner 409, operator/kwaliteit/engineer 403). De bedrijfsregels van bestaande plannerbatches en voorstellen (nummering, volgorde, vervallen, vrijgave voor PS1, afwijken met reden, gebruikt, capaciteit) blijven getest. |

## 22. Ontwerp #148: geïntegreerde ketenregressie MBR → productie-uitvoering (A02)

Stand (29 november 2026, schema 0186). Alle fase-6-regels zijn per onderdeel getest, met vrijgegeven recepten als eigenaarfixture. A02 vraagt één regressie die de hele keten door de echte, persoonlijke paden loopt. Niet iedere test hoeft de keten te doorlopen.

| Onderdeel | Keuze |
|---|---|
| Vorm | Eén API-regressie `#148 ketenregressie` in `api/test/api.test.ts` (API met de beperkte `mes_app`-verbinding, persoonlijke sessies en wachtwoordbevestiging), plus twee Chrome-scenario's in `portaal/e2e/planning.mjs`. Geen nieuwe testsuite of CI-label. |
| Eigenaarfixture (alleen stamgegevens) | Fictieve accounts met rollen, eenheid kg, gebied met middel, middelklasse en capaciteitseigenschap, kwalificatie van de operator, een invoerveld in de tweede processtap. Dat zijn stamgegevens uit fase 2 en 4; geen receptinhoud, vrijgave, planning of uitvoering. |
| Keten via de API | Masterrecept met procedure (twee receptfasen, gekoppeld aan PS1 en PS2), parameter met doel en procesgrens gekoppeld aan het invoerveld, bevestigingsplichtige instructie, middelen- en personeelsvereiste, formule, lotnorm 3 met goedkeuring; MOC met impact; beoordeling door Engineering, Production en Quality; formele vrijgave. Productieorder, vrijgave voor planning, work request (lot) en drie job orders; middel en uitvoerder per job order; waarschuwingen; werkvrijgave met wachtwoord en batchnummer; Control Recipe. Start van twee batches in PS1 (instructie bevestigen, startbaseline, kwalificatie), meting in PS2 met receptgrens; derde job order geannuleerd. Lot uit het work request in de lotstap: afwijking (2 van 3) met reden, operator geweigerd, ploegleider met wachtwoord. |
| Controle traceerbaarheid en audit | Lot-Control Recipe (samenstelling met batch, job order, Control Recipe-revisie en MBR-versie); lotpaspoort met de batches; job order- en work request-historie op persoonlijke naam; vrijgave op naam van de ploegleider; receptbeoordeling en vrijgave op naam; persoonlijke audit in `config_log` voor de receptinhoud; registraties gekoppeld aan de startbaseline. |
| Chrome-scenario 1 | Lot uit een work request in het invoerscherm (lotstap): kaart met het work request, afwijking van de norm, reden verplicht, goedkeuring door de ploegleider met wachtwoord; resultaat in de database. |
| Chrome-scenario 2 | Bezetting batch met een complexe schaalregel: proefberekening vóór de vrijgave en de herleiding na de vrijgave. |

Test-ID's: F6-148-K01–K12 (API) en F6-148-C1/C2 (Chrome). Bestaande regressies blijven ongewijzigd.

## D161 – recepttoepassing bepaalt uitvoeringsniveau (K7)

**Gebouwd voor lots zonder batches (D199, migratie 0302).** De receptversie legt vast dat ze rechtstreeks een lot maakt (`recipe_direct_lot`); het lot gebruikt hetzelfde vastgezette lotcontract als een gevormd lot, zonder batchleden. Per receptfase kiezen tussen batch en lot is gebouwd in D200 (migratie 0303): `recipe_step_binding.execution_level` is leidend, `batch_execution_route` geeft de stappen die een batch zelf doorloopt. Proeven: `api/test/step-level.test.ts` en `portaal/e2e/step-level.mjs`.

De eerdere globale stap-/lotvormingsaannames gelden niet voor toekomstige directe lots zonder batches. De vrijgegeven recepttoepassing bepaalt batch/lot; dezelfde fysieke processtap mag verschillende producten op beide niveaus uitvoeren. Direct lot heeft één bevroren uitvoeringscontract bij geldige werkuitgifte en geen batchleden; batchafhankelijke grondslag is niet toegestaan. Bestaande batch→lotcontracten, exacte toepassingsidentiteit, D151, 0188/0201 en D129 blijven. Zie [herstelcontract §7](../project/RECOVERY-6.1.md#7-k7--receptgebonden-uitvoeringsniveau-en-directe-lots-d161). Nog geen schema- of API-activering; historische contracten niet wijzigen.

## Startcontroles en waar ze eerder worden gemeld

Nagelopen op schema 0304 (#157, D201). Een instelling die een start zeker tegenhoudt, moet al bij de receptvrijgave of de werkuitgifte worden gemeld.

| Wat de start tegenhoudt | Waar het eerder wordt gemeld |
| --- | --- |
| Fase niet eenduidig aan een stap gekoppeld, geen niveau, geen fase per batch, verkeerde volgorde van batch en lot | Receptvrijgave (0242, D200) |
| Stap niet in de productroute, stap of invoerveld gewijzigd sinds het koppelen | Receptvrijgave en werkuitgifte |
| Dezelfde stap meer dan eens per batch | Receptvrijgave |
| Materiaal niet vast te leggen, grens niet vastgelegd, lotgrondslag ontbreekt | Receptvrijgave (D184, D185, D148) |
| Berekening voor deze hoeveelheid lukt niet | Werkuitgifte |
| Middel ontbreekt, is geblokkeerd, heeft geen technische status of te weinig capaciteit (batchfasen en lots zonder batches) | Werkuitgifte (D196) |
| Geplande medewerker mist de kwalificatie (batchfasen en lots zonder batches) | Werkuitgifte |
| Niemand heeft de kwalificatie voor een lotfase | Werkuitgifte (nieuw in 0304) |
| Recept ingetrokken, uitgifte verlopen of ingetrokken, werk van een latere dag | Niet startbaar in de werklijst; de server zegt waarom |
| Batch of lot vastgehouden, keuring of herbewerking open | Apart in de werklijst of als melding; hoort bij het moment zelf |
| Middel geblokkeerd na de uitgifte, middel voor een lotstap bezet | Pas op het moment zelf bekend; melding noemt het middel |
| Persoon niet bevoegd of niet gekwalificeerd, verkeerde batch, dubbele invoer | Blijft altijd een harde controle bij de start |

Blokkade melden en Doorgaan op papier (D146) gelden voor batches. Een processtap kan niet uit de app worden uitgezet, dus dat kan een uitgegeven batch niet laten vastlopen.
