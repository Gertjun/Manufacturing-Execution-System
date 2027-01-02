# Gerichte herreview H0/H1

Lees uitsluitend de dertien onderstaande correctierijen opnieuw, behoudens aantoonbare regressie op een eerder PASS-criterium. Bron is de [onafhankelijke review](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7622756445) op `96efd866`. De oorspronkelijke uitkomst blijft FAIL tot herreview. `Review` betekent ontwerpcorrectie voorgelegd. `Grens` vraagt expliciet oordeel over resterende leemte. Geen van deze aanduidingen is een uitvoerings-PASS.

| ID | Oude bron en tekort | Nieuwe bron en gerichte ontwerpassertie | Status / nog nodig |
|---|---|---|---|
| K7-F01 | DESIGN 22–33; `work_request_guard` 20–61. Status en nummerregister open | [K7-F01](RECOVERY-6.1-K7.md#k7-f01--identiteit-nummer-en-transities). `lot_issued`, typed FKs, transitie- en beslismomenten en permanente lotnummerclaim; vormingsstatus alleen legacy | Review; gecontroleerde beëindiging op direct lot blijft geblokkeerd totdat equivalente bestaande overgang is bewezen |
| K7-F02 | DESIGN 30–36. Geen vaste locks/race-uitkomsten | [K7-F02](RECOVERY-6.1-K7.md#k7-f02--concurrentie-en-volgorde). Idempotentieslot plus ouder-/doel-/recept-/middelsloten, uitslag per race en reversibele transactie | Review; niet-bewezen helper met omgekeerde lockvolgorde blijft uitgesloten; T04 bouwbewijs |
| K7-F03 | DESIGN 14–16/26 en RECOVERY 134. Objectscope per callsite ontbreekt | [Impactmatrix](RECOVERY-6.1-IMPACT.md#k7-f03f04-en-inventaris-f02). Bind product/gebied/pc en scope vóór projectie, write en aggregatie | Review; effectieve ACL en alle dynamische takken nog aantonen op bouw |
| K7-F04 | DESIGN 15–17/34. Oude clientgrens en upgrade onvoldoende | [K7-F03/F04](RECOVERY-6.1-K7.md#k7-f03f04--binding-en-compatibiliteit). Typed serverroute en DB-guards, legacy read/write-grens, 0188/0201 en bewezen upgrade-identiteit | Review; T08/T09 na bouw |
| K3-F01 | DESIGN 42–51; `authorization_decide` 20–42. Pending grants en uitfasering | [K3-F01](RECOVERY-6.1-K3.md#k3-f01--rolversie-en-schrijvers). Zelfde versieslot, racewinnaar, immutable catalogus en atomaire grantvervanging per kanaal | Review; catalogus- en lockbewijs SEC-R07–R09 na bouw |
| K3-F02 | RECOVERY 80–82 en DESIGN eerdere CLI-variant | [K3-F02](RECOVERY-6.1-K3.md#k3-f02--grafische-bediening-in-fase-61). Afzonderlijke desktopbediening, persoonlijke verbinding, TLS, reauthenticatie en lifecycle | Review; SEC-R10/R11 en H4-integrale UI-poort |
| H1-F01 | `execution_input_case_record` 12–20 en `execution_input_case_mine` 9–13 | [H1-F01](RECOVERY-6.1-H1.md#h1-f01--identiteit-en-persoonlijke-raadpleging). Exacte canonieke identiteit, antwoordmatrix met vreemd/onbekend gelijk, read-only eigen bewijs | Review; ouder dan 14 dagen blijft vereiste |
| H1-F02 | `app.ts` 92–116, `registraties.ts` postcommit-detail; 5xx-zaak kan bestaan na start | [H1-F02](RECOVERY-6.1-H1.md#h1-f02--gezaghebbende-transactie). Commituitkomst, savepoint voor bewezen weigering, onzeker/conflict apart, bewijsprioriteit | Grens; casus 52 op 0259 blijft zonder bewijs geblokkeerd. Beoordeel gecontroleerde tombstone-optie en compleetheid historische writergrens |
| H1-F03 | `opslag.ts` 40–58, `wachtrij.ts` 200–263. Tab-slot en losse writes | [H1-F03](RECOVERY-6.1-H1.md#h1-f03--lokale-verwerking-over-tabs). Gedeelde epoch/CAS, atomair queue/cache, gemengde clientgrens | Review; T06b inclusief twee tabs en oude client |
| H1-F04 | `werk.ts` 15–35. Filtering op stap en nummer | [H1-F04](RECOVERY-6.1-H1.md#h1-f04--projectie-en-nieuwe-start). Exacte occurrence en alle bewijs-UUID's; verse projectie plus expliciete actie | Review; T02a/b echte browser–API–DB, inclusief hervatten zonder opschoning |
| Inventaris-F01 | MATRIX 1–132, H6-placeholders en 123–125 zonder stap | [Bevindingenmatrix](RECOVERY-6.1-MATRIX.md). 132 specifieke proefhandelingen en toekomstige bewijsplaatsen; primaire detailbron voor 121–125 | Grens; overige rijen met alleen blokbewijs blijven als zodanig gemarkeerd |
| Inventaris-F02 | SOURCES 3–311. Zoekankers zonder bindende impact | [Impactmatrix](RECOVERY-6.1-IMPACT.md) en K3-kanaalmatrix. Schrijver/lezer, autorisatie, overgang en proef per groep, plus H1 request→cacheketen | Grens; dynamische paden en indirecte transities nog niet uitputtend bewezen |
| Inventaris-F03 | DESIGN 55–57. Generieke varianten | [H4-matrix](RECOVERY-6.1-H4.md). 50 menu-ingangen, details, delegatie, aparte ingangen en securitybediening met proefpersona/guard en T01–08 | Review; verdere schermdetails toetsen bij bron- en GUI-uitwerking |

## Bestaande tien PASS-criteria

| Cluster | Behouden criteria |
|---|---|
| K7 (3) | Getypeerde job/dispatch/response; drie productiewijzen en exacte toepassing; schaalgrondslagen en offlinegrens |
| K3 (3) | Immutable rolversies/vier ogen/geen zelftoekenning; beschermde domeinen/vaste grants/één scope; persoonlijk securitykanaal |
| H1 (2) | Exacte eigen gesloten zaak ouder dan 14 dagen; originele acties en afhankelijkheden behouden en geen andere actor |
| Inventaris/H4 (2) | 132 bevindingen en 12 voorstellen als index; begrensde scherminventaris |

## Vier oorspronkelijke NOT RUN-criteria

K7-T01–T10 op werkende code, SEC-R01–R11 op werkende code, H1 echte browser–API–DB-keten, integrale H4 UI/UX-acceptatie. Eerdere lokale runtimecijfers blijven bewijs voor de eerdere Codex-bundel. Deze ontwerpbundel levert statische en read-only cataloguscontroles. De drie ontwerp-NO-GO's blijven gelden.

## Uitkomst gerichte herbeoordeling v0.5 (11 december 2026)

[Onafhankelijke herreview 7623352645](https://github.com/Gertjun/Manufacturing-Execution-System/pull/35#issuecomment-7623352645) op fcebdd7: zeven volledig PASS, vijf FAIL, één gesplitst H1-F02. Tien eerdere PASS behouden, vier runtime NOT RUN. Deze nieuwe uitkomst gaat vóór de oorspronkelijke statuskolom, die historische correctieopdracht blijft.

| ID | Oordeel en vervolg |
|---|---|
| K7-F01/F04 | PASS; behoud scope. |
| K7-F02/F03 | FAIL: concrete helperlockketen, directe DB-lezers/ACL; vóór directe-lotbouw. |
| K3-F01/F02 | PASS; GO begrensde implementatie, activering pas na bewijs. |
| H1-F01/F04 | PASS ontwerp. |
| H1-F02 | PASS nieuwe serverkern; FAIL historische 0259-afhandeling. Gescheiden gates. |
| H1-F03 | FAIL; lookupclaim toegevoegd als correctievoorstel in H1, nog herreview. |
| Inventaris-F01 | PASS met open brontracering; afzonderlijk historisch bewijs 52/74. |
| Inventaris-F02 | FAIL voor betrokken K7-paden; niet blokkeren H1-server/K3. |
| Inventaris-F03 | FAIL voor H4-aftekening; concrete routecorrecties toegevoegd in H4, nog herreview/uitvoering. |

Geen nieuwe runtime-PASS of wijziging D160/D161. 


## Bouwcyclus en gerichte herreview

| Resterend criterium | Nieuwe bron | Wat de volgende beoordeling nog vereist |
|---|---|---|
| H1-F03 | [H1-lookupclaim en T06b](RECOVERY-6.1-H1.md#lookupclaimproef-t06b-voor-gerichte-herreview) | Beoordeel exclusieve claim van hetzelfde UUID en actor/pc, lease en late GET/POST. Clientimplementatie blijft dicht. |
| H1-F02 historisch | [Historische bewijsgrens](RECOVERY-6.1-H1.md#historische-bewijsgrens) | Heropen alleen bij nieuw sluitend bewijs. Server-T06a bewijst nieuwe ledgerverbinding, geen oude browserreconciliatie. |
| K7-F02/F03 en Inventaris-F02 | [Concrete callgraph en relationele grens](RECOVERY-6.1-K7-BOUNDARY.md) | Beoordeel slotvolgorde, gesegregeerde directe feiten, gedeelde planrelaties en modeguards voor legacy-lezers. Geen K7-runtimebouw in deze bundel. |
| Inventaris-F03 | [H4-broncontrole](RECOVERY-6.1-H4.md#broncontrole-op-070f58c) | Gerichte herreview per displaysessie en aparte invoerroute. Latere H4-uitvoering apart beoordelen. |

K3 en H1-server waren begrensd GO voor bouw. Migraties 0260–0262 en lokale proeven voegen implementatiebewijs toe binnen die grens. Geen nieuwe eigenaaracceptatie, browseractivering, productieactivering of directe-lotarchitectuur.
