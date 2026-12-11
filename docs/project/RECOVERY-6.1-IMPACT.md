# Bindende bron- en impactmatrix H0/H1

Bron `7734628`. Dit document specificeert aanpassingen voor bouw na GO, gegroepeerd waar meerdere callsites dezelfde grens delen. De [zoekindex](RECOVERY-6.1-SOURCES.md) blijft inventaris. Catalogusproeven hieronder betreffen 0259. Voorgestelde rechten zijn ontwerp, geen actuele grants.


De actuele [F02/F03-bron- en afhankelijkheidsmatrix](RECOVERY-6.1-K7-BOUNDARY.md) beslist welke fysieke relaties afgescheiden blijven en welke gedeelde helpers een modeguard krijgen. Geen directe record wordt in een oude leesrelatie gemengd.

## K7-F03/F04 en Inventaris-F02

| Schrijver/lezer op 0259 | Huidige bindende aanname en overgang | Nieuwe autorisatie/compatibiliteit | Proef |
|---|---|---|---|
| `api/src/routes/workPlanning.ts`: requests/jobs, `work_request_guard`, `planning_job_create/update/cancel`, `job_order_guard` | Request batchnorm 1–50, lotbinding status lot_formed, job-batch; laat bestaande contracten staan en voeg typed directe commands toe | Planningrecht op orderproduct en requestgebied, actuele personeelscontext. mes_app alleen aangeroepen functie, geen tabelwrite. Oude commandvorm kan directe variant niet aanmaken/muteren. | T01–T04/T09 |
| `work_release_confirmed`, `work_release_revoke_lock`, request_item, dispatch/revocation, `planning_job_detail/json` | Batch-FK en aggregaties; voeg typed dispatch en response toe, behoud bestaande velden voor bestaande targets. K2 neemt dezelfde slotketen | Actuele D121/D155 actor/scope, typed request/response. Oude read blijft batchprojectie, geen generieke directe write. | T01–T04/T06/T08 |
| `work_request_form_lot_contract`, `work_request_form_lot`, `maak_lot`, `execution_create_lot`, API `lots.ts` | Werkelijke batchleden en snapshot; al deze lotwriters gaan via één nummerbewaker, blijven in vormingspad | Directe reservering kan niet door legacywriter worden geconsumeerd. Bestaande productiepermissies en volledige ledenscope blijven. | T01/T03/T04/T09 |
| `recipe_lot_contract_blockers`, `lot_procedure_*`, `work_request_lot_*limits/quantities/sources` | Vormings- en batchafhankelijke bronnen; splits bevroren directe contractbron naar hoeveelheid/lotweging/vast. Match op exacte toepassing | Receptactie volgt eigen engineeringrecht. Uitgifte leest vastgezette release en weigert batchafhankelijke meting voor direct. Oude release wordt nooit opnieuw geïnterpreteerd. | T03/T05/T09 |
| `execution_occurrence_start`, `execution_step_start`, `lot_contract_attempt_insert_guard`, `lot_contract_block_legacy_execution`, API `registraties.ts`, `nalevering.ts` en `terugmeldingen.ts` | Registratiepad en eerste start; typed target wordt vanuit bronrij en actieve dispatch herleid, ook bij schrijven op registratie-ID | Persoonlijke proof met product/gebied/pc/kwalificatie. Oude start/terugmelding mogen niet via gelijk nummer een directe occurrence aanmaken. | T01–T04/T06/T08 |
| `lot_contract_equipment_select`, `lot_contract_registration_*`, `werk_lotstatus_bij`, `lever_stap_na`, API meting/afronding | Exacte registratie-ID kan ook direct zijn; bestaande scan, materiaal, meting en afronding raken dispatch/lotstatus | DB guard op typed occurrence en toepasselijke scope voor elke write, ouderroute bij direct weigeren. Geen extra API-recht; aanvankelijk online. | T03/T05/T07/T08 |
| `lot_product`, `authorization_read_lot`, `lot_control_recipe_read`, API `werkvoorraad.ts`, `batches.ts`, `lots.ts` | Lid-/registratieafgeleide context wordt voor direct bewezen door binding vóór eerste registratie; lege legacy blijft beperkt | Per object dezelfde context vóór filtering, ophalen, pagineren en tellen. Onbekend is restricted legacy. | T01/T06/T08 |
| API `keuringen.ts`, `herbewerkingen.ts`, `beslis_keuring`, `quality_rework_hold_guard`, `rework_*confirmed` | Bestaande lotkwaliteit en herwerk lezen batchhistorie of registratie; direct gebruikt beweeglijke workflow boven immutable typed productiefact | Kwaliteits- en herwerkrechten + SoD apart, geen uitgifte via kwaliteitsactie. Oude routes weigeren direct totdat typed contract actueel bewezen is. | T06/T07/T09 |
| API `analyse.ts`, `certificaat.ts`, `specificaties.ts`, lotpaspoort, `notification_recipient/read_guard`, `meldingen.ts` | Batchjoins, dynamische filters/sortering, analyses, dossier/export en meldingen kunnen doelrij kwijtraken | Scopepredicate binden vóór aggregatie en export. Meldingsontvanger én leesrecht opnieuw toetsen. Bestaande bewijs-/ontwerpgrens certificering blijft. | T06/T07 |
| `db/rechten.sql`, mes_app en directe DB-paden | Definer functies met vast schema, runtime account krijgt alleen noodzakelijke EXECUTE; inspecteer legacy directe SELECT-paden en effectieve GRANTs | Geen directe DML op typed gegevens. Restricted reads door functie met actorbewijs. Statische cataloguscontrole plus effectieve ACL per exact functie-signature vóór bouwen. | T03/T06/T08/T10 |
| Portaal/invoer: `werk.ts`, `registraties.ts`, `werkpakket.ts`, planning, productie en kwaliteitsdetails | Batchnummer en stapcode zijn onvoldoende. Toon typed werk, revisie, toepassing/poging en correcte respons bij alias/scan | Scope uit server, filters nooit rechten. Oud clientpad houdt huidige batches/lots en geen directe uitvoering/offline. | T01/T06–T09 |
| `tools/testdata`, fixtures, upgradegenerator | Alleen bewezen FK-/snapshotlinks classificeren, immutable historische IDs en nummers | Bootstrap onder eigenaar, gewone runtime-grants apart. Reproduceer oude schema- en clientproef vóór gebruik directe functie. | T09/T10 |

### Ruwe en dynamische querygrenzen

| Anker | Bindende wijziging |
|---|---|
| API analyse- en dossierquery's met geassembleerde filters, onder meer in `analyse.ts` | Vervang batch-gebaseerde context per SQL-tak door typed contextrelatie vóór filters/COUNT/GROUP BY. Statische en dynamische takken, export en detail krijgen dezelfde scope. Parameteriseer bron-ID's en behoud allowlist voor indeling. |
| Werkvoorraadselectie en routeprojectie in `werkvoorraad.ts`, SQL work_release helpers | Geen inner join met batch voor direct lot. Precompute per doel en occurrence, dan rechten en paging. |
| Alle actuele `INSERT INTO lot`-bronnen in de afgeleide functies | `maak_lot`, `work_request_form_lot`, `work_request_form_lot_contract`. Bind claim in hetzelfde transactionele pad. Fixturewrites en toekomstige ownerpaden vallen onder constraint. `beslis_keuring`, `werk_lotstatus_bij` en `lever_stap_na` zijn lotstatuswriters en hebben typed scope nodig. |
| Indirecte triggerpaden | Gebruik `pg_trigger` en `pg_proc` op exact schema om helpers per writer te bevestigen, daarna locktrace met twee sessies. Geen gelijkwaardigheidsclaim vanuit tekstgrep. |

## K3 en H1 · concrete bronketens

K3 per effectief mutatiekanaal en rolstatus staat in [K3](RECOVERY-6.1-K3.md#effectieve-acl-doelmatrix). Te toetsen wrappers zijn `authorization_submit`, `authorization_decide`, `authorization_channel_submit/decide/revoke`, `authorization_channel_bind/unbind`, `authorization_permits` en de accountwrites in `api/src/routes/auth.ts`, `beheer.ts`. Bouwtests vergelijken elke onderliggende grant op actieve revisie en scope onder dezelfde statuslock. Bestaande reads en seeds behouden rechten volgens R01.

| H1-bron | Ontwerpbesluit, grens en proef |
|---|---|
| `api/src/routes/registraties.ts`, `invoerTransactie`, `execution_step_start`, `execution_occurrence_start` | Startcommit vóór detailrespons. Breng typed startuitkomst onder dezelfde transactieautoriteit met uniek slot, inclusief legacy writer. T06a verlies ná commit. |
| `api/src/app.ts` onResponse, `execution_input_case_record`, `execution_input_case_mine`, `api/src/routes/conflicten.ts` | Losse 5xx-zaak is audit. Nieuwe read-only lookup en terminale zaakbinding staan naast bestaande lijst. Geen vreemde lookup of direct tabelrecht. T02b en T06a. |
| `invoer/src/api.ts`, `wachtrij.ts`, `opslag.ts` | Netwerk-/parse-/opslagfouten worden onzeker, CAS op gedeelde epoch, commit/cache/projectie atomair. Oude tabs sluiten of toegang weigeren. T06b. |
| `invoer/src/schermen/werk.ts`, `registratie.ts`, `zoek.ts` en lokale registratiecache | Projectie op typed occurrence, bewijs per UUID, oude afhankelijke acties blijvend quarantainen, verse expliciete kandidaat. T02a/b. |

Het ontwerp sluit deze groepen inhoudelijk aan. Uitputtend bewijs voor impliciete runtimewriters, dynamische branches en exacte lockordening vereist de catalogus- en tweesessieproeven op de toekomstige build. Bij een niet-geclassificeerde writer blijft die directe operatie dicht en is de betreffende rij herreviewplichtig.
