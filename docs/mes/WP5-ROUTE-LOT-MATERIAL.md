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

## WP5.1 — Uitvoeringsidentiteit en migratiecontract

Broninventarisatie op `583fe927d57dc41b421c3b8b550cb6063446464d`. Uitbreiding van het voorstel, geen runtimebewijs.

### Identiteiten en relaties

| Object | Sleutel en invariant |
|---|---|
| Processtapdefinitie | Bestaande processtap.id; veld en werkstationreferenties blijven op definitieniveau. Legacy niveau en is_lot_stap blijven voor oude route beschikbaar. |
| MBR-toepassing | Bestaande recipe_procedural_element.id van een phase, met recipe_step_binding en expliciet uitvoeringsniveau. Geen tweede concurrerende fase-identiteit. De procedurevolgorde is versiegebonden. |
| CR-toepassing | Bestaande control_recipe_step.id is de concrete momentopname per CR-revisie; procedural_element_id blijft de logische identiteit binnen dezelfde batch over CR-revisies heen. Bevries positie, niveau en functie; geen nieuwe ID bij een poging binnen dezelfde toepassing. |
| Lot-toepassing | Afzonderlijke onveranderlijke identiteit per lot en bevroren lotprocedure; herkomst naar MBR-toepassing en vastgelegde bronrevisies. Niet één willekeurige batch als autoritatieve lotprocedure kiezen. |
| Uitvoeringsregistratie | Bestaande stapregistratie.id blijft de registratiesleutel. Nieuwe MES-registraties dragen toepassingsidentiteit, exacte CR-/lotbaseline en poging; combinatie batch/lot + logische toepassing + poging uniek. De huidige unieke indexen op processtap_id, batch_id/lot_id en poging blijven voor legacy gelden. |
| Waarde | Bestaande waarde.stapregistratie_id + veld_id blijft geschikt; de registratie bepaalt de toepassing. CR-parameterselectie moet daarnaast fasegebonden zijn. |

### Afhankelijkhedenmatrix (eerste broninventarisatie)

| Bron | Huidige koppeling | Vereiste wijziging en negatieve test |
|---|---|---|
| 0001, 0018, 0021 | processtap.niveau, product_stap PK, stapreg_uniek_batch/lot, herbewerking, batch_stap_gedaan | Legacy apart houden; herhaling PS3 met twee toepassingen niet verwarren met poging 2. |
| 0172–0174, 0181, 0187 | fasebinding, unieke veldbinding per recept, vrijgaveblokkades, snapshots, duplicatie | Veld per fase; herhaalde toepassing remappen bij duplicatie; vrijgave weigert ambigu veld zonder fase. |
| 0175–0176, 0179 | CR-derivatie, startkopie, wijzigingskopie en execution_link op revisie | Exacte toepassing vastleggen en bij alle baselinekopieën behouden; wijziging toekomstige toepassing mag eerdere toepassing niet wijzigen. |
| 0180 | control_recipe_field en control_recipe_registration selecteren op revision_id/veld_id | Geen eerste-willekeurige match; meting en correctie houden eigen toepassingscontext. |
| 0183–0184 | instructies, equipment, kwalificatie en offline werkpakket op processtap | Toets alleen betreffende toepassing plus geldige voorouders; geen samenvoeging van twee PS3-fasen. |
| 0185 | batch_route groepeert op processtap; lotroute bewaard maar niet afgedwongen | Afzonderlijke routeposities en expliciet niveau; lotroute uit bevroren bron, routewijziging heeft geen effect. |
| API registraties.ts | POST stapcode + batch/lot, replay controleert code en eigenaar | Nieuwe toepassings-ID en baselinecontext; replay met dezelfde UUID maar andere toepassing weigeren; oude client alleen bij ondubbelzinnige compatibiliteit. |
| API werkvoorraad/config/planning/beheer | stapcode, globale stapniveaus, productroute, capaciteitsgroepering | Werkstation mag groeperen op definitie, maar uitvoerbare items en planning behouden toepassings-ID; stamdata niet als uitvoeringsbron. |
| API lots/batches/keuringen/certificaat | stapcode, actuele route en veldconfiguratie | Historie en kwaliteitsbesluit aan registratie; certificaat selecteert expliciet aangewezen toepassingskenmerk, niet stil laatste meting per veld. |
| invoer werk.ts, registratie.ts, werkpakket.ts, wachtrij.ts | stapcode en batchnummer, offline find op stapcode | Cache-/pakketversie verhogen; oude wachtrij behouden, bij ambiguïteit conflict, geen automatische herschrijving. |
| tests/test_regels.py, api/test, portaal/invoer e2e | bestaande SQL/API/Chrome keten | Bestaande regressies behouden, uitbreiden met herhaling, lotniveau, rework, offline en historische upgrade. |

### Historische migratie en uitrolpoorten

- Geen UPDATE van bestaande stapregistratie, waarde, vrijgave- of CR-baselines om historische feiten te reconstrueren. Indien nodig afzonderlijke onveranderlijke herkomstkoppeling met expliciet onderscheid tussen bewezen en onbekend. Bestaande CR-link levert revisie; alleen bij exact één toepassingsmatch kan afgeleide koppeling als zodanig worden getoond. Historisch niveau uitsluitend uit bewijs, niet zonder meer actuele stamdata.
- Historische afgeronde registraties en certificaten blijven leesbaar met hun oorspronkelijke semantiek; bestaande open uitvoeringen blijven in compatibiliteitsmodus zolang geen gecontroleerde overgang is aangetoond. Nieuwe MES-uitvoering op het nieuwe contract mag niet terugvallen op legacy bij ontbrekende identiteit.
- Nieuwe functionaliteit pas activeren als DB, API en invoerscherm gezamenlijk gereed zijn. Geen tussentijdse release met alleen versoepelde unieke indexen. Eerst schema-/contracttest, dan verticale keten van vrijgave tot registratie en afronding, daarna lotroute, offline en kwaliteit.
- Bij gemengde batchrevisies voor een lot: vergelijk semantische lotprocedure en vereisten (niet UUID's van verschillende revisies). Afwijking blokkeert tenzij gecontroleerde besluitvorming is ontworpen; geen impliciete compatibiliteit.
- Lotgrenzen: per parameter expliciete grondslag. Voor gewichtsgrenzen eerst vaststellen welke werkelijke massa of aantal de receptregel vereist; een numerieke waarde van 1520–1760 kg is geen bewijs dat een lineaire regel is bedoeld. Geen automatische schaalregel afleiden uit bestaande grenswaarden.
- Certificaat: huidige query kiest DISTINCT ON eigenaar en laatste poging voor een veld, filtert op actuele route en gebruikt soms actuele grenzen. Bij herhaalde toepassing moet vooraf een expliciet certificaatkenmerk aan de toepassingsidentiteit gekoppeld zijn. Historische certificaatinhoud niet opnieuw interpreteren. Onbekende selectie bij nieuwe route blokkeert certificaatgeneratie in plaats van willekeurige keuze.

### Eerste technische acceptatiegevallen

WP5-A01 legacy upgrade 0186/0187 behoudt aantallen en hashes van registraties, waarden, CR-baselines en besluiten; onbekende historische mapping blijft zichtbaar. A02 PS3–PS9–PS3 levert twee afzonderlijke PS3-registraties met poging 1. A03 rework op eerste PS3 heeft eigen poging en maakt latere toepassingsvoortgang opnieuw te beoordelen. A04 dezelfde velddefinitie krijgt twee verschillende receptgrenzen; meting gebruikt eigen toepassing. A05 PS14 is batch in recept A en lot in B. A06 wijziging productroute na vrijgave en na lotvorming verandert bevroren uitvoering niet. A07 stale en vreemde toepassings-ID, onjuiste scope en replay met afwijkende toepassing worden geweigerd. A08 offline pakket en replay bewaren toepassing/baseline; oude ambigue opdracht wordt conflict. A09 lotnorm 4, werkelijk 3: expliciet geregelde lotgrens; vaste parameter blijft gelijk. A10 certificaat kiest uitsluitend de aangewezen toepassing. A11 receptduplicatie remapt identiteit, zonder vrijgave of historie. A12 instructie-, middelen-, kwalificatie- en wijzigingscontrole blijft per toepassing werken.

### WP5.3 — Procedurebron en overgang voor open werk

**Technische uitwerking voor beoordeling.** Bij werkvrijgave bevat het lotcontract de release van het normrecept uit het work request. Iedere deelnemende batch levert de expliciete lottoepassingen van haar geldende Control Recipe-revisie. Het normrecept levert de gezaghebbende volgorde en toepassingsidentiteit, ook wanneer alle batches een andere, semantisch equivalente receptrevisie hebben. Het bewijs in 0213 legt de exacte batchbronnen vast. De selectie van de productieprocedure zelf volgt nog.

| Onderdeel | Te vergelijken of vast te leggen |
| --- | --- |
| Procedure | Geordende boom met lottoepassingen, niveau, functie lotvorming, vereiste fasen en afhankelijkheden. Eén verplichte lotvormingstoepassing op een positie die de volgorde uitvoerbaar maakt. Vergelijk procesdefinitie en relevante betekenis per positie. Gebruik release- en snapshot-ID’s voor herkomst. |
| Vereisten | Toepassings- en voorouderinstructies, bevestigingsplicht, kwalificatie, equipmentklasse, capaciteit en materiaal-/veldbindingen. Verschillende concrete batchmiddelen of uitvoerders maken gelijkwaardige eisen op zichzelf niet incompatibel. Een gewijzigde instructie in de Control Recipe telt mee wanneer deze op de lottoepassing doorwerkt. |
| Parameters | Vergelijk gebonden veldbetekenis, datatype, exacte eenheid, normwaarden per categorie, schaalregel, benodigde gemeten bron en afronding. Gebruik bronwaarden voor vergelijking van lineaire regels. Bewaar resultaatwaarden eenmalig per vastgelegde lotuitvoering. |
| Controle | Weiger een expliciete incompatibiliteit in beide richtingen, een ontbrekende bron en een inhoudelijk verschil. Geef de reden in de voorvertoning en voer dezelfde validatie uit bij vormen onder de sloten van 0213. Laat onbekende of onbewezen semantiek blokkeren. |
| Uitvoering | Leg per lottoepassing stabiele lotidentiteit, bronrevisie en poging vast vóór registratie. Laat werkvoorraad, persoonlijk startpad, instructies, metingen, lotgereedheid, keuring, herwerk en replay daarna dezelfde toepassingsidentiteit gebruiken. PS14 kan pas op beide niveaus worden gebruikt wanneer beide paden het vrijgegeven niveau afdwingen. |

**Overgang volgens D139.** De 0212-overdrachtsdataset heeft 148 work requests, waarvan 14 nog in planning en 134 al gevormd. Geen van de 148 normreceptverwijzingen of 1096 Control Recipe-revisies bevat een expliciete lottoepassing. Vier open work requests hebben al vrijgegeven, gestarte of voltooide batches. Voor dat open werk legt een bevoegde persoon per work request de procedure en herkomst expliciet vast, met auditbewijs. Tot die vastlegging is lotvorming geblokkeerd onder het nieuwe contract. De bestaande D130-route van gevormde lots blijft leesbaar. Nieuwe work requests worden verbonden aan de volledige vrijgegeven procedure.

**Lotgebonden schaalgrondslag volgens D140.** Leg per Master Recipe en schaalregel vast of de waarde vast blijft, lineair schaalt met `actual_batch_count` gedeeld door het nominale aantal, of lineair schaalt met gemeten massa gedeeld door de referentiemassa. Leg ook de afronding vast. De receptbeheerder wijst voor massaschaling de versiegebonden toepassing en parameter- of veldidentiteit aan. Bewaar de exacte eenheid, de bron en het tijdstip van de meting en de aggregatie over unieke geldige pogingen. De meting moet vóór start van de te schalen toepassing beschikbaar zijn. Een meting tijdens lotvorming kan pas latere toepassingen schalen. Bij ontbrekend eerder meetbewijs blokkeert massaschaling tijdens vorming. Verkeerde eenheid, hergebruik van dezelfde poging en circulaire afhankelijkheid blokkeren. De bestaande velden, waaronder S16.2, en grenzen van 1520–1760 kg blijven historisch bewijs. Zolang geen productiebron is aangewezen gebruikt het technische bewijs expliciete fictieve bronnen.

**Aanvullende lotinhoud volgens D139 en D141.** De persoonlijk bevestigde, persoonlijk vrijgegeven kandidaat levert uitsluitend de ontbrekende lottoepassingen en de eisen en afhankelijkheden die deze toepassingen nodig hebben. Vergelijk daarnaast de bestaande batchprocedures en hun relevante afhankelijkheden semantisch op de exacte oorspronkelijke release, vrijgegeven batchrevisies en snapshots. Toets onder meer procedurevolgorde, veld- en materiaalbindingen, instructies, kwalificaties, equipmentvereisten en de betekenis van afhankelijkheden tussen batch- en lottoepassingen. Een nieuwe lotafhankelijkheid mag geen wijziging aan bestaande batchsemantiek verhullen. Een afwijking, ontbrekende identiteit, stale kandidaat of expliciete incompatibiliteit blokkeert. Gebruik dezelfde controle in de voorvertoning en onder de 0213-sloten. Oorspronkelijke historische bronnen blijven intact. Er is geen automatische revisiekeuze of backfill.

Een positieve fixture voor het volgende deel moet via de persoonlijke MOC-, vrijgave-, werkvrijgave- en lotvormingspaden lopen. Gebruik twee gereviseerde, procedureel equivalente recepten en een revisie met één inhoudelijk verschil. Verifieer een vaste grens en afzonderlijke lineaire regels voor aantal en massa. Neem een ontbrekende bron, verouderde revisie, dubbeltelling, onvoltooide batch en gelijktijdige herwerkstart op.

Open vóór eerste implementatie: volledige actuele SQL-functiedefinities (latere migraties kunnen oudere overschrijven), exacte lotprocedurebron voor bestaande work requests, compatibiliteitsbeleid voor open historische uitvoeringen en keuze van eerste verticale implementatieslice. Geen database- of applicatiecode gewijzigd.

### WP5.2b – Identiteitsfundering (0189)

Afgeleide eigenaarviews `control_recipe_step_occurrence` en `control_recipe_execution_occurrence` maken het onderscheid tussen stabiele batchtoepassing (control_recipe_id + procedural_element_id) en concrete snapshot (revision_id + control_recipe_step_id) expliciet. Historische links uitsluitend resolven bij precies één kandidaat in de werkelijk vastgelegde revisie én passende batchscope; anders expliciet unresolved, ambiguous of scope_mismatch, zonder gekozen ID. Geen mutatie van historie, geen runtimegrant, geen nieuwe uitvoeringsroute. 0188 blijft actief. Volgende stap: echte vastgelegde toepassingskoppeling bij start, per toepassing begrenzing en poging, API/UI en regressies met herhaalde fases; nog niet technisch geaccepteerd.

### WP5.2b – Parameters per uitvoering (0191)

De bestaande meting- en leesprojectie gebruikt één gedeelde selectie van parameters voor de exacte registratiesnapshot. Historische links zonder snapshot blijven compatibel; de correctie bewaart ongewijzigd de oorspronkelijke meetgrenzen. Nog geen vrijgave van dubbele veldbindingen, geen wijziging van de pogingen, routevalidatie of equipment/instructies. 0188 blijft actief. Normscope: receptwaarden en registratie (ISA-88/95), geen machinebesturing. Nieuwe regressie vereist.

### WP5.2b – Veldbinding per receptfase (0192)

De unieke veldbinding per receptrevisie is vervangen door een versiegeserialiseerde controle per receptfase en veld. De bestaande unieke parameterbinding, lifecycle, MOC-momentopname en audit blijven intact; geen nieuwe kolommen in de bestaande bindingstabel. Verplaatsen van een gekoppelde parameter vereist eerst expliciete ontkoppeling. Regressies voor hergebruik in twee fasen, afwijzing binnen één fase en verplaatsing toegevoegd. Vrijgavepoort 0188 blijft actief; geen uitvoeringsvrijgave of normconformiteitsclaim.

### WP5.2b – Toepassingsgebonden start- en uitvoeringsscope (0193)

De bestaande 0190-capture valideert en bevriest de exacte Control Recipe-stap vóór de middelencontrole binnen dezelfde atomaire starttransactie. Middelen, instructies en kwalificaties voor een vastgelegde toepassing gebruiken die fase en de voorouders in de vrijgegeven procedure; geen selectie van een andere fase met dezelfde processtap. Bij een historische link zonder snapshot blijft de oude selectie gelden. Bij een nieuwe start zonder gekoppelde fasen geldt uitsluitend de bestaande 0185-compatibiliteitsroute; geen fictieve snapshot. Een geweigerde start laat geen uitvoeringslink achter. Offline tijdstoets, hold, autorisatie, meetwaarden uit 0191 en vastgelegde revisie blijven behouden. De registratieprojectie deelt de middelencontext. Werkvoorraad en offline pakket vóór de start blijven voorlopig per processtap (0188 blokkeert herhaling); geen vrijgave van herhaalde fasen, wijzigingen aan pogingen of lotuitvoering. Technisch bewijs nog vereist. ISA-88/95: uitvoeringsregistratie en middelenvereisten, geen machinebesturing.

### WP5.2b – Routeposities en poginghistorie (0194)

Interne leesfuncties leveren elke gekoppelde toepassing in de procedurevolgorde van één exacte CR-revisie zonder groepering per processtap, en de poginghistorie uit vastgelegde uitvoeringssnapshots over revisies van dezelfde batchtoepassing. Geen volgende poging bij ontbrekend bewijs of niet-aaneengesloten pogingen; een volgende poging is geen starttoestemming. Geen productroutefallback of reconstructie van historische feiten. De eigenaarfixture test twee toepassingen van dezelfde definitie binnen een teruggedraaide transactie. Bestaande unieke indexen, startvalidatie, 0188 en productroutecompatibiliteit blijven ongewijzigd. Nog open: expliciet bevroren uitvoeringsniveau, afhankelijkheden/parallelle route, atomaire toepassingsgebonden start en unieke pogingindex, herbewerking en kwaliteit, API/offline/UI. Geen nieuwe runtimegrant; geen formele normconformiteitsclaim.

### WP5.2b – Vastgelegd uitvoeringsniveau (0195)

Nullable execution_level op receptbinding en CR-stapsnapshot: onbekende historische waarden blijven NULL zonder backfill. Bestaande persoonlijke API initialiseert nieuwe koppelingen met het definitieniveau; receptduplicatie kopieert de kolom via de bestaande generieke inhoudskopie. MOC-momentopname en vergelijking laten uitsluitend bij NULL de nieuwe sleutel weg, zodat historische beoordelingen niet veranderen. Vrijgave, batchstart en wijzigingsbaseline nemen het niveau over; afwijking van het huidige definitieniveau blijft voorlopig geblokkeerd bij receptvrijgave en batchstart. Geen nieuwe grant, geen geactiveerde keuze voor afwijkend niveau in de UI, geen wijziging van lotroute of pogingindex. Nog vereist: toepassingsgebonden uitvoering en expliciete keuze via API/UI, regressies voor kopie en bevriezing. Technisch bewijs open.


### WP5.2b – Gerichte validatie schema 0195 (1 december 2026)

PR #18, head `21299e81dff2539cda23989bcef44d1e90205f2c`, base `1594e4a7df73f0e2fd3b0353dee710d09f2ba217`: [Tests 46720776656](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46720776656), schemavoorcontrole en PostgreSQL-baseline (job 142905550630) groen. SQL-controles 0189–0194 voor identiteit, snapshot, parameters, veldbinding, scope en poginghistorie groen; API 145/145, overige gerapporteerde suites 16/16 en 11/11 zonder skips. Documentatiecontrole 46720768656 groen. Dit is gericht regressiebewijs, geen bewijs dat herhaalde fases end-to-end uitvoerbaar zijn of dat alle 0195-specifieke kopie- en bevriezingsgevallen zijn afgedekt. Diagramcontrole, volledige Node 26-suite, Node 22 en Chrome niet uitgevoerd in deze run. Volgende implementatieslice: expliciete toepassingsgebonden start en poging, met behoud van 0188-blokkade totdat de volledige keten bewezen is. Geen merge, release of formele ISA-conformiteitsclaim.


### WP5.2b – Contract volgende startbouwsteen (0196, voorbereiding)

Gerichte baseline [46732899689](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46732899689) op `f43544fce16a926b2d90064ea86f10e869914490` groen (schemavoorcontrole en PostgreSQL-job 142949098699), inclusief nieuwe duplicatieregressies. Geen integrale acceptatie.

De nieuwe interne startselectie moet een batch-ID, verwachte actuele CR-revisie en concrete CR-stap-ID ontvangen. Controleer onder hetzelfde batch-/CR-slot dat de snapshot bij die batch, revisie en expliciet batchniveau hoort; historische NULL alleen via bestaande compatibiliteitsroute. Weiger stale of vreemde IDs en niet-eenduidige poginghistorie. Gebruik nooit caller-GUC als zelfstandige autorisatie. De uiteindelijke persoonlijke startfunctie moet alle bestaande controles behouden, inclusief werkvrijgave, hold, autorisatie, actieve PC, kwalificatie, kwaliteitsbesluit, herbewerking en idempotente offline replay. Een positieve interne selectie is geen starttoestemming en mag geen registratie, statuswijziging of runtimegrant veroorzaken. De pogingindex blijft ongewijzigd tot toepassingsidentiteit atomair bij de registratie beschikbaar is. Bij gelijktijdige starts moeten selectie, validatie en insert onder één transactioneel serialisatiecontract vallen. Geen vrijgave van herhaalde toepassingen onder 0188 voordat API, offline en UI dezelfde identiteit doorgeven en de ketenregressies groen zijn. Schema 0196 nog niet geïmplementeerd.


### WP5.2b – Interne startselectie 0196: gericht gevalideerd (1 december 2026)

Migratie `0196_execution_occurrence_start_selection.sql` voegt uitsluitend een interne selectie onder exclusief transactioneel CR-slot toe. Geen registratie, nieuwe runtimegrant of opheffing van 0188. De persoonlijke operatorroute, oude pogingindex en lotuitvoering blijven ongewijzigd. Gegenereerd schema en 90-daagse fictieve dataset: [46736513705](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46736513705), botcommit `0c5b005b12bea5b1a1442619e95ef4d0d73683e3`; tijdelijke workflow verwijderd. Eerste baseline 46738591038 groen maar de positieve selectiegevallen werden niet uitgevoerd wegens ontbrekende fixture. Testcorrectie gebruikt daarom verplicht de expliciet vrijgegeven F104-batch, zonder conditionele skip.

[Baseline 46740569852](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46740569852), job 142976516092, head `7b62472193995937ab64c94700599ec772be8c5e`: 2714/2714 databasecontroles, 145/145 API, 16/16 en 11/11 overige suites zonder skips; schemavoorcontrole en documentatiecontrole 46740554411 groen. Individuele logregels bevestigen bevroren niveau bij werkvrijgave, poging 1, geen registratie, weigering verkeerde revisie en vreemde stap, weigering directe operatoraanroep, onbekende batch en ontbrekende runtimegrant. Nog niet bewezen: concurrentietest met twee sessies, selectie na bestaande poging, onzekere historie, lotniveau en integratie in start/afronding/kwaliteit/offline/UI. Geen integrale acceptatie of ISA-certificering. Volgende slice: atomair vastgelegde toepassingsidentiteit bij daadwerkelijke start; oude index en 0188 behouden totdat downstream-keten gereed is.


### WP5.2b – Aanvullende poginghistorie en concurrentie 0196

[Baseline 46742402596](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46742402596) op `9a3e4a51a3cc230d88811daea03729595bfbda41`, job 142983071797: 2720/2720 databasecontroles, 145/145 API en 16/16 plus 11/11 overige suites. Individuele logregels bevestigen behoud expliciet uitvoeringsniveau bij start, poging 2 na daadwerkelijke registratie, onafhankelijke poging 1 voor andere toepassing, weigering oude vrijgaverevisie en onzekere historie, en herstel van poging 2 na rollback van de eigenaarstestfixture.

[Baseline 46744407016](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46744407016) op `50f926056e4d64a1ad0a62491ccfb06a2e51886a`, job 142990145122: 2724/2724 databasecontroles, 145/145 API en 16/16 plus 11/11 overige suites. Documentatiecontrole 46744403025 groen. Vier extra controles daadwerkelijk uitgevoerd: eerste sessie selecteert poging 2, tweede sessie wacht op transactieslot (lock timeout), na commit opnieuw poging 2 zonder insert, rollback geeft slot vrij. Dit bewijst uitsluitend serialisatie van interne selectie; dubbele werkelijke operatorstarts en atomair vastgelegde identiteit nog niet bewezen. De 0196-selectie blijft intern zonder runtimegrant; 0188 en oude unieke pogingindex blijven actief. Lotniveau, end-to-end integratie, offline, rework en integrale acceptatie blijven open.


### WP5.2b – Atomaire interne start 0197 en concurrentievalidatie

Migratie `0197_execution_occurrence_start.sql` introduceert een interne startfunctie met expliciete CR-revisie en CR-stap, persoonlijke autorisatie, batchslot vóór CR-slot, pogingselectie uit 0196 en postconditie op de vastgelegde uitvoeringsidentiteit. De bestaande persoonlijke startfunctie en triggers blijven leidend. Identiteit, poging, batch, operator, werkstation en actuele revisie moeten overeenkomen; anders rollback. Geen nieuwe runtimegrant, geen opheffing van 0188 of oude pogingindex. Generatie schema en fictieve dataset geslaagd in run 46749852606, commit `af83584e40a86f4f064b607da667eee0bdb57c8a`; tijdelijke workflow verwijderd.

[Baseline 46753829379](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46753829379) op `9e7cb1d9b226da00b7986ceea6701372dcac7f03`: 2731/2731 databasecontroles, 145/145 API, 16/16 en 11/11 overige suites. Alle zeven nieuwe startcontroles uitgevoerd. Eerste concurrentietest op `a372f227a480235c3783c40140f3a622ea49765b` faalde in run 46755680982 vóór de startfunctie doordat beide sessies hetzelfde gebruikersrecord exclusief vergrendelden bij execution_bind_transaction. Correctie: twee onderscheiden persoonlijke operators; beveiligingsslot niet gewijzigd. Eerste trigger op gecorrigeerde commit leverde geen zichtbare gerichte run op; opnieuw aangevraagd.

[Baseline 46762643849](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46762643849), job 143055106287, head `1d17f677060fba9f3bfff1e1e783ef60b5c3a2d5`: 2737/2737 databasecontroles, 145/145 API, 16/16 en 11/11 overige suites, documentatiecontrole 46757986675 groen. Alle zes nieuwe concurrentiecontroles aantoonbaar uitgevoerd: eerste echte start, tweede sessie wacht, verouderde dubbele start na commit geweigerd, precies één registratie, geen registratie van verliezende start, exacte snapshot van winnende start. Dit bewijst de interne batchstart bij gelijktijdige aanroepen met onderscheiden operators en verschillende registratie-ID's; geen bewijs voor offline replay, herhaalde recepttoepassingen, volledige lotroute of volledige end-to-end integratie. De volgende slice is gecontroleerde API-integratie; bestaande vrijgavepoort en runtime-interface blijven van kracht tot verdere validatie. Geen integrale acceptatie of ISA-certificering.


### WP5.2b – Registratieprojectie 0202: gericht gevalideerd (2 december 2026)

[Baseline 46856985537](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46856985537), job 143376351022, head `cbe59e7fd9e749697f133cacd709032f8bdf5b56`, base `1594e4a7df73f0e2fd3b0353dee710d09f2ba217`: schemavoorcontrole groen, 2747/2747 databasecontroles, 145/145 API, 16/16 en 11/11 overige suites zonder skips; documentatiecontrole 46837922307 groen. De log bevestigt expliciet `WP5.2b 0202 registratie toont vastgelegde fase`. Schema en migraties gelijk, beperkte rechten, historische upgrade 0035 naar 0202 en Linux-laptoppakket groen. De migratie voegt de faseprojectie toe aan de actuele registratiefunctie met behoud van de toepassingsgebonden parameter- en middelenprojecties; geen nieuwe uitvoeringsvrijgave. Gegenereerde schema en 90-daagse fictieve dataset zijn opgenomen in de geteste botcommit. Dit is gericht bewijs, geen integrale WP5.2b-acceptatie: volledige Node 26-suite, Chrome en fysieke Windows-acceptatie niet uitgevoerd in deze run. De vrijgavepoort voor herhaalde fasen blijft te bewaken; eerst resterende ketencontracten en negatieve gevallen inventariseren. Geen merge, release of formele ISA-conformiteitsclaim.


### WP5.2b – Offline projectie en volgende structurele uitvoeringsslice (2 december 2026)

[Compatibiliteit 46859350453](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46859350453), job 143384531574, head `5c2fe86d897886f9db87459ac33fd4c28f60b4a2`: alle twaalf WP5.2b-logcontroles groen, inclusief expliciete weigering van ambigue lokale registratieprojectie, behoud van exacte selectie en oorspronkelijke meetwaarde, en blokkade van vervolgacties na geweigerde start. Documentatiecontrole 46859333947 groen. Geen volledige suite of fysieke Windows-acceptatie.

De bestaande 0197-start delegeert nog aan execution_step_start/start_stap; de bestaande batchindex stapreg_uniek_batch gebruikt (processtap_id,batch_id,poging). De interne 0194-route en poginghistorie vervangen dit runtimecontract nog niet. 0201 production_execution_package sluit dubbele processtaptoepassingen uit en levert ready_steps als processtapcodes; het invoerscherm selecteert nog per code. Daarom 0188 niet opheffen. Volgende structurele slice: atomair vastgelegde logische toepassingsidentiteit vóór registratievalidatie, unieke poging per batchtoepassing naast een afzonderlijk legacy-indexcontract, zonder historische backfill. Eerst alle insertpaden en triggers inventariseren (persoonlijke start, keuring, herbewerking, papieren nalevering, lotvorming), inclusief startbaseline/revisiewissel, en alle lezers van poging/route. Geen caller-GUC als zelfstandige identiteit of autorisatie. De oude codegebaseerde route blijft voor legacy; voor nieuwe herhaalde toepassingen moeten start, kwaliteitsblokkade, afronding, werkvoorraad en offline hetzelfde contract gebruiken. Negatieve poorten: verkeerde snapshot, dubbele poging, ongemapte historie, herhaling versus herbewerking, concurrentie, regressie bestaande unieke batch en lot. Pas na bewezen verticale keten vrijgavepoort heroverwegen. Geen schemawijziging of acceptatie in deze documentatiecommit.

### WP5.2b – Atomaire batchpoging 0203 (2 december 2026)

Een expliciete persoonlijke start schrijft `control_recipe_step_id` en het bestaande `procedural_element_id` op de registratie vóór de pogingvalidatie. Bij geplande start wordt de aangevraagde snapshot onder batchslot gevalideerd en in de startbaseline gevolgd via dezelfde logische toepassing. Onder batch-, job-order- en CR-slot valideert de database de volgende poging aan de hand van de rij en de exacte 0190-koppeling. 0199 houdt de oorspronkelijke aanvraag vast voor replay, en 0202 toont de daadwerkelijk gebruikte fase. Oude codegebaseerde batchstarts en lotregistraties houden hun compatibiliteitscontract. Historische rijen worden niet bijgewerkt.

De [call-site-matrix](WP5-ATTEMPT-CALL-SITES.md) beschrijft deze grens en de vereiste vervolgcontracten. PS3–PS9–PS3 is een interne eigenaarfixture. Een herbewerkingsopdracht noemt nog de stapdefinitie, zodat herhaalde routes rework blijven weigeren. 0188 blijft actief en de beperkte 0201-projectie blijft gelden. Verticale integratie, onafhankelijke CI, fase-6.1-acceptatie en Windows W46 blijven open.

Lokaal zijn 2.802 verschillende SQL-controles afgedekt. De brede run voltooide 2.797 controles en stopte bij een ongeldige functieaanroep in de nieuwe indexassertie. De gecorrigeerde afsluiting slaagde 9/9 op dezelfde database. Het werkvrijgaveblok is na de rolcorrectie gericht herhaald met 97/97 controles, inclusief de weigering als `mes_app`. De concurrentietest gebruikte twee persoonlijke sessies en echte inserts.

De beperkte API slaagde 145/145 op Node 22. Op Node 26 slaagden de brede regressie en de gerichte snapshot- en replaytests. De 90-daagse dataset werd via de persoonlijke API gegenereerd. PostgreSQL 18 bevestigde schema-equivalentie en behoud van historische feiten bij upgrade vanaf 0202. De Linux-pakkettest bevestigde de upgrade vanaf 0186 en het herstelpad. De gerichte Chromium- en diagramcontroles slaagden.


### WP5.2b — #24 interne voltooiing (0206, concept)

Uitgangspunt integratiecommit 8b3c6cd81a0dd6bb8d4726d440b7df6859d8f705 (schema 0205). #21 geaccepteerd met identieke tree; CI-routering #25 geïntegreerd. Eerste slice: aparte interne voortgang per toepassing en actuele revisie, laatste bewezen poging en registratiegebonden keuring; conservatieve voltooiingsbooleaan, lot- en herwerkblokkade bij herhaling. Bestaande operationele job-orderafsluiting niet aangesloten; 0188 en 0201 blijven actief. Zie WP5-ATTEMPT-CALL-SITES.md. Schema/dataset en runtimebewijs nog open; geen acceptatieclaim.

### 0207 – onafhankelijk gevalideerd

[Generatie 46959241926](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46959241926): officiële schemagenerator, 90-daagse dataset via PostgreSQL 18.7, preflight en databasedocumentatie geslaagd; botcommit `2b6d910ec99329cfdd0a1b79ee1375ce12b9ac26`. [Tests 46961333766](https://github.com/Gertjun/Manufacturing-Execution-System/actions/runs/46961333766), head `a492969563ea804a2ec3fb5f99e7c015387c1777`, base `8b3c6cd81a0dd6bb8d4726d440b7df6859d8f705`, tree `8a55af89e47c8098fb4914cec3ccefa955c8d531`: 2830/2830 SQL, 145/145 API, 16/16 en 11/11 regressies; alle zes 0207-herwerkcontroles uitgevoerd. Eenduidig herwerk invalideert oudere downstream-afronding tot nieuwe geldige poging; rollback herstelt oorspronkelijke voortgang. De 0206-kwaliteitsproef gebruikt ownerfixtures voor de keuringen en echte persoonlijke beslissingen. Onbekende herwerkidentiteit en gelijke/onbekende tijden zijn conservatieve codepaden zonder afzonderlijk testbewijs. Geen nieuwe runtimegrant, herhaalde routes blijven geblokkeerd (0188/0201). Brede Node 26, afzonderlijke compatibiliteitsjob, Chrome en W46 niet uitgevoerd. Geen integrale faseacceptatie of release.


### WP5.3 – Gedeeltelijke lotsemantiek 0217 (concept)

De interne vergelijking onderscheidt onbewijsbare bron, expliciete incompatibiliteit, verschillende eisen en gelijke eisen. Zij projecteert procedureafhankelijkheden die de lottoepassing of haar voorouders raken, geordende lottoepassingen, instructies, kwalificaties en equipmentvereisten. Instructies en personeel worden bij een CR uit de exacte snapshot gelezen; ontbrekende identiteit blokkeert. Concrete geplande middelen en gebruikers zijn geen semantische eis. Een gelijk resultaat is uitsluitend een gedeeltelijke vergelijking, nooit lotvormingsvrijgave. Parameters, materiaal, schaalgrondslag, expliciete vormingsfunctie en positieve persoonlijke keten volgen. Geen nieuwe appgrant.


### WP5.3 – Gedeeltelijke parametersemantiek 0218 (concept)

Vergelijk de gebonden parameter per lottoepassing op bronwaarden per categorie, exacte veld- en eenheidsidentiteit, frequentie, activiteit, datatype en kriticiteit. De CR-snapshot moet identieke bronidentiteit en geldige toegepaste vaste/lineaire waarden hebben. De lineaire batchreferentie is uitsluitend controlebewijs voor de snapshot, geen bewijs voor lotmassa of lotaantal. Afwijkingen en complexe schaalregels zijn voorlopig onbewezen; geen nieuwe uitvoeringsvrijgave. Veldmetadata die niet apart in de CR is opgeslagen komt uit het exacte vrijgegeven MBR. Materiaal- en lotgebonden schaalgrondslag blijven open.


### WP5.3 – Gedeeltelijke materiaalsemantiek 0219 (concept)

Vergelijk expliciete materiaalvereisten per lottoepassing en voorouders op materiaalversie, input/output, bronhoeveelheid, eenheid, vaste/lineaire schaalregel en referentie. Controleer de exacte CR-snapshot en toegepaste batchhoeveelheden. Ongebonden formulemateriaal wordt niet automatisch aan een lot toegewezen; een vooroudereis die bij meerdere toepassingen zichtbaar is mag niet worden opgeteld als verbruik. Substitutie, gewijzigde bron en complexe schaalregel blijven onbewezen. Geen daadwerkelijke materiaalregistratie of lotmassa-/lotantalomrekening en geen nieuwe uitvoeringsvrijgave.

### WP5.3 — Incompatibiliteit tussen deelnemende revisies (0221)

De interne work-requestdiagnose controleert ook expliciete incompatibiliteit tussen alle gereed bevonden deelnemers. Zij leidt de receptversies af uit de exacte vrijgaven uit het batchbewijs van 0213. Eén regel tussen twee deelnemende versies volstaat om te blokkeren, ongeacht de richting van de regel en ongeacht de normrevisie. Een onvoltooide of onbewijsbare batch krijgt zoals voorheen een afzonderlijke blokkade. De diagnose is alleen beschikbaar voor de eigenaar en blijft een leescontrole buiten het operationele vormingspad.

### WP5.3 — MOC-contract en interne controles (0222–0225)

0222 legt per MBR-versie één expliciete lotvormingstoepassing vast en per lotparametergrens een eigen schaalgrondslag. De vormingstoepassing is de eerste verplichte lottoepassing. De conceptbewerkingen gebruiken het bestaande persoonlijke receptscopebewijs, de wijzigingsteller en de lifecyclelock. De configuratie staat in de MOC-vergelijking, beoordelingsmomentopname en vrijgavevalidatie. Revisies zonder nieuw lotcontract behouden hun bestaande momentopname. De bewerkingen zijn voor intern gebruik.

Een massaregel verwijst naar de vereiste parameter van een eerdere toepassing binnen dezelfde MBR-versie, naar de exacte ratio-eenheid voor massa en naar de aggregatie per deelnemende batch of over één lotpoging. De veldkoppeling is onderdeel van de bevroren receptinhoud. 0224 berekent grenzen voor vorming op de oorspronkelijke normvrijgave, op basis van de gereed bevonden batches en, voor massaschaling, exacte voltooide batchpogingen uit de betreffende CR-revisies. De actuele meetwaarde én afronding moeten vóór het gekozen meetvenster zijn ontvangen. Een ontbrekende, vervangen of dubbel toegerekende meting blokkeert de berekening. De bron-ID's en het gebruikte meetvenster zijn zichtbaar in de interne uitkomst. Lineaire resultaten gebruiken de bestaande afronding op zes decimalen. Een fractie voor een integergrens blokkeert. Massameting tijdens lotvorming kan pas latere toepassingen schalen. Het uitlezen en bevriezen van bewijs uit een latere lotpoging volgt met de toepassingsidentiteit.

0223 vergelijkt bij D141 batch- en gedeelde receptinhoud via de MOC-projectie. Het filtert expliciet lotgebonden inhoud en afhankelijkheden naar lotinhoud weg. Gedeelde eisen en afhankelijkheden die een batchfase raken als opvolger blijven in de vergelijking. De aanvullende toets op de Control Recipe controleert de exacte release, revisie, fases en uitvoeringsniveaus. De inhoudelijke toets op alle CR-snapshots blijft vereist, inclusief per batch aangepaste instructies en overige eisen.

0225 roept dezelfde interne voorvertoning opnieuw aan na actuele scopecontrole en de slotvolgorde work request, batches, jobs. De controle blijft buiten het operationele vormingspad. Voor operationele toepassing zijn ook de volledige D141-toets, opslag van het uitgevoerde lotcontract, exacte lotpogingen en bewijs voor replay, rollback en concurrerende herwerkstart vereist. De operationele transactie moet daarbij vastleggen welke meetwaarden en vrijgaven zijn gebruikt en wijzigingen aan die bronnen tijdens vorming uitsluiten of opnieuw valideren.

### WP5.3 — Bevroren batchinhoud bij een D141-overgang (0226)

De geselecteerde opvolger wordt met de oorspronkelijke normvrijgave en met iedere gereed bevonden batchvrijgave vergeleken. Voor deze overgang levert de opvolger de ontbrekende lotinhoud. De deelnemende CR hoeft daarom zelf geen lottoepassingen te bevatten. De diagnose controleert daarnaast het expliciete vormingscontract van de opvolger.

De interne toets zoekt per deelnemer de eigen, exacte werkvrijgavebaseline via CR-, job-, batch-, dispatch- en release-ID. Hij vergelijkt procedurefasen, parameters en toegepaste grenzen, geschaalde materialen, instructies, kwalificatie-eisen, vooraf goedgekeurde uitvoeringskeuzes en opgeslagen rekenherleiding. Dubbele en ontbrekende bronrijen tellen mee. De toets gebruikt de eerder bevroren rekenuitkomst en herleidingsgegevens. De MBR-vergelijking dekt de procedure, relevante afhankelijkheden en de eisen aan middelen. Concrete personen en middelen zijn batchspecifieke toewijzingen. Voor eerdere registraties is een exact vastgelegde stapsnapshot vereist. Een afwijkende eerder uitgevoerde revisie blokkeert ook wanneer de huidige revisie weer overeenkomt.

De voorvertoning en 0225-hercontrole komen via dezelfde afgeschermde leestoets uit. De bestaande voorwaarde voor één actuele, expliciet aangewezen overgang blijft gelden. Open werk, afwijkingen aan bronbewijs, incompatibiliteit en ongeldige deelneming leveren afzonderlijke blokkades op. De huidige lotvormingsfunctie kiest nog de wereldwijd aangewezen vormingsstap en schrijft stapcodegebonden pogingen. Voor aansluiting moet de nieuwe transactie de vrijgegeven vormingstoepassing, overige lottoepassingen, grenswaarden en bronpogingen eenduidig bevriezen. Bewijs voor meting over equivalente releases, latere lotpogingen, herwerk, replay en rollback volgt binnen M2.


### WP5.3 — Kandidaatprojectie voor bevriezing (0227, concept)
De interne `work_request_lot_contract_candidate_locked` bouwt onder 0225-sloten een exacte kandidaat op vanuit de bevestigde receptbron en huidige deelnemers. Zie [uitvoeringsregister](../project/PHASE-6.1.md). De projectie is geen onveranderlijk opgeslagen feit of vormingsvrijgave. Persistering met de exacte lotpoging en hercontrole van meetbronnen binnen dezelfde vormingstransactie blijven vereist.


### WP5.3 — Afgeschermd opslagfundament (0228, concept)
`lot_contract_snapshot` bewaart de volledige intern geprojecteerde kandidaat bij één lot, één work request en één vormingsregistratie, met relationele verwijzingen naar de exacte vrijgaven, reviewronde, bevestiging en vormingsbinding. De insertguard vergelijkt de opgeslagen kandidaat met de gevormde samenstelling en bronidentiteiten. Geen runtimewriter of automatische reconstructie; een eigenaarfixture bewijst hoogstens opslagcontracten. De toekomstige persoonlijke vorming moet de kandidaat opnieuw onder dezelfde locks bepalen, actuele bronmetingen beschermen en de exacte lotpoging en snapshot atomair schrijven. Zie [uitvoeringsregister](../project/PHASE-6.1.md).


### WP5.3 — Lottoepassingsidentiteit (0229, concept)
De afgeschermde `lot_contract_application` heeft een eigen lotgebonden identiteit, exacte bronbinding en MBR-occurrence, ordinale positie en ongewijzigde toepassing uit het bevroren lotcontract. `lot_contract_application_capture` schrijft de volledige set onder slot op de snapshot; identieke herhaling behoudt IDs en onvolledige sets blokkeren. Geen selectie via actuele productroute, geen historische backfill of operationele schrijfroute. Pogingen, autorisatie, schaalbewijs en uitvoering volgen afzonderlijk.


### WP5.3 — Exact lotpogingbewijs (0230, concept)
`lot_contract_attempt` bewaart onveranderlijk de relatie tussen de stapregistratie en de bevroren lottoepassing; unieke poging per toepassing. Interne vormingscapture gebruikt uitsluitend de exacte registratie van de snapshot; identieke replay behoudt de link. `lot_contract_attempts` geeft geen volgend nummer bij open, onbekende of niet-aaneengesloten historie. Geen nieuwe runtimewriter, indexmigratie of historische reconstructie. De bestaande poorten verhinderen operationele herhaling; latere pogingen, autorisatie, schaalbewijs en herwerk moeten nog in dezelfde uitvoeringsketen worden bewezen.

### WP5.3 — Atomaire contractvorming en scheiding van bestaande vorming (0231–0232)

0231 vormt onder persoonlijk bewijs en de slotvolgorde order → work request → batch → job. De receptidentiteiten zijn geserialiseerd tegen vrijgavewijzigingen. Onder deze sloten projecteert de schrijver hetzelfde exacte contract opnieuw. Hij valideert de vrijgegeven vormingsbinding, deelnemers en lotnorm. Bij afwijkend aantal gelden de vrijgegeven reden- en wachtwoordvoorwaarden. Lot, deelnemers, statushistorie, eerste registratie, snapshot, toepassingen en eerste poging vallen onder één transactie. Identieke replay controleert actor, workstation, aanvraagidentiteiten, afwijkingsreden en meetvenster tegen het eerder vastgelegde resultaat.

0232 bewaakt de bestaande acht-argumenteningang. Een expliciete vormingsconfiguratie of lotgrondslag op de normvrijgave vereist de exacte ingang. Replay van een vastgelegd lotcontract vereist eveneens die ingang. Historische work requests zonder contractconfiguratie behouden hun bestaande ingang. Een fout in de interne schrijver valt terug op rollback.

Aansluiting op de API vereist een expliciet contract voor de bevestigde overgang en het meetvenster. De huidige API-aanvraag heeft daarvoor geen velden. De registratie- en meetpaden voor een lot lezen bovendien nog de globale processtap en veldgrenzen. De interne atomaire schrijver houdt schaalregels en vormingslimieten daarom geblokkeerd en blijft afgeschermd. Voor operationele activering moet vaststaan welke bevroren lotvelden en eisen het registratiescherm en de database afdwingen, inclusief velden waarvoor de lotrevisie geen definitie bevat. Bewijs voor metingen over equivalente releases, latere lotpogingen en gelijktijdige correctie en herwerk blijft vereist. 0188 en 0201 blijven actief.

### WP5.3 — D142-activering en afgeschermde vormingsingang (0233–0235)

0233 legt bij uitgifte van een work request met expliciet geconfigureerde normvrijgave een onveranderlijke activering vast. Voor bestaand open werk vereist de interne activering dezelfde bevestigende persoon, actuele D139-bevoegdheid en nog geldig exact overgangsbewijs. De bestaande vormingsingang weigert geactiveerd werk. De overgang trekt bestaande historische feiten intact door. De invoeringsgrens voor nieuwe aanvragen zonder expliciete normconfiguratie blijft onderdeel van de operationele aansluiting.

0234 laat de interne vormingsingang uitsluitend een enkele exact gebonden vormingstoepassing beproeven zolang geen ongedekte eisen, velden, materialen of schaalregels aanwezig zijn. Generieke registratie, herwerk, metingen, materiaalregistratie en keuring mogen na vorming een geactiveerd contractlot niet muteren. De toepassingsgebonden schrijfpaden moeten de bevroren uitvoeringsvoorwaarden nog volledig afdwingen.

0235 vereist een persoonlijk gebonden transactie, exact workstation, actieve operator en lotvormingsbevoegdheid binnen product en gebied. De server leest de vastgelegde activering en kiest het tijdstip voor het meetvenster. Identieke replay gebruikt het opgeslagen tijdstip. De interne atomaire schrijver hercontroleert D139–D141 en bewaart de eerste poging bij de exacte lottoepassing. De applicatierol heeft geen EXECUTE-recht. Operationele aansluiting vereist aanvullend bewijs voor bevroren eisen en grenzen, reauthenticatie en replay, D140 over equivalente vrijgaven, latere pogingen en gelijktijdige correctie en herwerk. 0188 en 0201 blijven van kracht.


### WP5.3 — definitieve uitvoeringsguard onder slot (0236, concept)

De afgeschermde atomaire writer vergelijkt bij geactiveerde aanvragen de definitief onder master-recipe- en processtapsloten geprojecteerde vrijgave met de duurzame activering. Vóór vorming wordt dezelfde fail-closed uitvoeringsguard toegepast op dit contract. Tijdelijke tabelbrede SHARE NOWAIT-sloten op globale velden en materialen verhinderen ook nieuwe regels tot transactie-einde; bij conflict geen vorming. T1 en afzonderlijk concurrencybewijs vereist, zie [uitvoeringsregister](../project/PHASE-6.1.md). Geen nieuwe runtimebevoegdheid; 0188/0201 blijven actief.


### WP5.3 — exacte bronidentiteit per bevroren lottoepassing (0237, concept)

Per geselecteerde vrijgave wordt de bestaande semantische parameterprojectie gekoppeld aan exacte parameter-, veldbinding-, veld- en grenswaarde-ID's binnen de geordende lottoepassing. Ontbrekende of dubbelzinnige bronidentiteit blokkeert de kandidaat. De atomaire vorming bewaart de nieuwe projectie in het contract; geen historische terugvulling. Bronwaarden zijn geen toegepaste lotgrenzen. De registratiegebonden leestoets, D140 en meetwriter blijven open; geen runtimegrant of verandering van 0188/0201. Zie [uitvoeringsregister](../project/PHASE-6.1.md).


### WP5.3 — registratiegebonden bevroren parameterleestoets (0238, concept)

Nieuwe snapshots verifiëren de exacte vrijgavegebonden parameteridentiteiten, semantische definitie en toepassingsvolgorde. De afgeschermde leestoets volgt de exacte registratie/poging/toepassing naar de immutable snapshot. Ontbrekend of afwijkend bewijs is NULL; een bewezen lege parameterset is []. Geen globaal veld als fallback, geen toegepaste grenswaarden of meetwriter. Zie [uitvoeringsregister](../project/PHASE-6.1.md). 0188/0201 blijven actief.


De gerichte 0238-herstelcontrole is groen (2985/2985 SQL, tien nieuwe regressies); gezamenlijke officiële generatie 0236–0238 aangevraagd, gevolgd door onafhankelijke bundelvalidatie. Zie [uitvoeringsregister](../project/PHASE-6.1.md). Geen operationele vrijgave.


Officiële bundel 0238 gegenereerd; schema, 90-daagse dataset en databasedocumentatie op versie 0238, reproduceerbare diagrammen, preflight groen. Onafhankelijke bundelvalidatie nog open. Zie [uitvoeringsregister](../project/PHASE-6.1.md).


### WP5.3 — interne D140-preview vaste/aantalgrenzen (0239, concept)

Vaste waarden blijven gelijk, batchaantalgrenzen volgen werkelijke/nominale aantallen van het gevormde lot. De exacte bevroren parameter-, grens- en regelidentiteit blijft behouden. Onbewijsbare bron, massa-afhankelijke regel of niet-lege opvolgerschaling blokkeert de preview. Geen toegepaste-grensopslag, uitvoeringstoestemming of runtimegrant. Zie [uitvoeringsregister](../project/PHASE-6.1.md).


### WP5.3 — interne D140-projectie exacte batchmassabronnen (0240, concept)

De nieuwe interne leestoets volgt per expliciete batchmassaregel de oorspronkelijke vrijgave, gereedstaande deelnemers, exacte Control Recipe-revisie, toepassingssnapshot, voltooide poging, parameter en actuele meetwaarde vóór het meetvenster. Eén unieke positieve meting per batch, zonder impliciete eenheid of conversie. De projectie is nog geen duurzame meetbronbevriezing, geen D141-opvolgermapping en geen bewijs voor een latere lotmeting of operationele uitvoering. Zie [uitvoeringsregister](../project/PHASE-6.1.md).

### WP5 — één werkende lotketen (0246, D148)

Koerswijziging 6 december 2026: zie [D148](../../DECISIONS.md#d148--één-werkende-lotketen-volgens-het-vrijgegeven-recept-6-december-2026-wp5). De D139/D141-overgang wordt niet gebruikt; fictieve gegevens worden opnieuw gemaakt. 0246 maakt de vorming en uitvoering van contractlots operationeel met vaste en aantalgrenzen en massagrenzen in de vormingsfase. Afwijkend van het eerdere voorstel volgen velden zonder receptparameter de veldgrenzen, zoals bij batches. Open punten staan in ROADMAP #159.

### WP5.4 — materialen uit het recept (0249, D149)

Uitwerking van ontwerppunt 5 en 6 hierboven. Bron per registratie: `control_recipe_registration_materials(registratie)`; bij een batch de materialen van de exacte Control Recipe-toepassing, bij een lot die van de lottoepassing in het contract. Materialen op een hoger procedureniveau of zonder fase horen bij de formule en worden niet per stap geregistreerd. Geen automatische legacy-mapping: alleen de bij het aanmaken vastgelegde koppeling materiaal → grondstof telt. Werkelijk verbruik wordt per registratie vastgelegd in de bestaande grondstofregistratie (partij, hoeveelheid, correctie door ploegleider). Open: schalende materiaalhoeveelheden in lotfasen, uitgaande materialen registreren, voorraad en massabalans (fase 9).
