# K3 · configureerbare rollen en gescheiden beheer

Detailcontract voor K3-F01/F02 op bron `7734628`, ter herreview. Gebruik dezelfde runtimecatalogus en grants voor vaste en configureerbare rollen. Eén volledig passende grant, actief account, actuele scope en bestaande kwalificaties en functiescheiding blijven vereist. Technische, security- en displayrollen blijven beschermd.


## Gebouwde proefgrens 0261

Installatie laat de testschakelaar leeg. De build registreert geen rol of grant voor een bestaande installatie. De nieuwe desktopbediening is een afzonderlijk native Python/Tk-programma op Windows met rechtstreekse libpq-TLS. Persoonlijke kanaalwrappers delen één transactioneel securitykanaalslot vóór account-/versielocks. Dit is een bewuste seriële startvariant voor het kleine administratieve verkeer en vermijdt omgekeerde lockvolgordes met de vaste CLI. Persoonlijke accountslots delen de bestaande controlepunten voor deactivation en herbinding. Conceptinvoer blijft in het formuliervenster tot exacte indiening; de server bewaart immutable versies vanaf indiening. De GUI is als proefbron te verpakken volgens [beheerinstructie](../../tools/security-gui/README.md). De lokale proeven bevestigen de databaseketen en echte TLS-clientverbinding, CA- en hostnaamweigering. Fysieke Windows-lifecycle, reproduceerbaar geïnstalleerd pakket, integrale H4 en onafhankelijke SEC-R11 blijven open.

## K3-F01 · rolversie en schrijvers

Een custom rolfamilie heeft stabiele ID en domein. Elke ingediende versie bevat immutable versie-ID, voorganger, canoniek gesorteerde permissions, catalogusversies van die definities, auteur en reden. Een uniek afgeleid role_code verwijst na activering naar precies één versie. Eén actieve versie per familie voor nieuwe aanvragen. Een opvolgerversie vraagt expliciete uitfasering van de vorige in dezelfde activeringstransactie. Bestaande grants blijven op de toegewezen versie. Geen rechten door rolgoedkeuring alleen. Concept mag worden bewerkt door maker met change_no. Ingediend payload is immutable. Overgangen zijn ingediend → actief/afgewezen en actief → uitgefaseerd. Aparte immutable statusfeiten bevatten acteur, tijd, verwachte versie, reden en beslisbewijs. Herhaalde actie met gelijk command-ID, actor en payload leest eerder bewijs, anders conflict.

Nieuwe schrijvers nemen actuele persoonlijke accountproof en benodigde actor-/doelaccountslots in oplopende UUID-volgorde, vervolgens families/versies in ID-volgorde, dan aanvraag, betrokken grants en catalogusreferenties. Voor een bestaande aanvraag mogen lookup-reads vóór de slots, maar herlees na alle slots en vergelijk verwachte immutable identiteit. De huidige `authorization_decide` neemt aanvraag vóór doelaccount. Daarom moeten de openbare kanaalwrappers voor custom requests én legacy signatures vóór de bouw op dezelfde volgorde worden gebracht. De compatibiliteitsbranch voor een vaste rol mag de oude volgorde alleen houden als zij exclusief vaste aanvragen verwerkt en geen later custom versieslot neemt. Een oudere wrapper die een custom aanvraag niet eenduidig herkent, weigert die. Verifieer lockvolgorde met wachtwoordverificatie, deactivation en revoke; geen extra accountlock na versie- of aanvraaglock.

| Opdracht | Gezamenlijke afdwinging |
|---|---|
| Indiening rolversie | Persoonlijke securityactor; versieslot, bestaand domein en uitsluitend bekende operationele permissions in datzelfde domein. Canonieke set vastzetten. |
| Rolbesluit | Andere securityactor dan maker, actuele binding, reauthenticatie en exact payloadbewijs. Voeg rol en permissionlinks atomair toe met statusfeit. Afwijzing voegt geen catalogusrij toe. |
| Grant aanvragen | Versieslot op actieve versie én doelaccount; voorstel bevat exact versie/role_code, volledige scope, geldigheid en doel. Geen aanvrager gelijk doel. |
| Grant besluiten | Vergrendel dezelfde versie en account, herlees verzoek. Actieve status verplicht voor goedkeuren. Als retirement eerst commit: expliciete afwijzing mogelijk met audit, geen vervanging of automatische grant. Eerst goedgekeurd: bestaand grantfeit blijft geldig. Beoordelaar verschilt van maker en doel. |
| Uitfaseren | Versieslot en persoonlijk bevoegde bevestiging; append-only retirement sluit toekomstige toekenning. Open aanvragen blijven leesbaar met afwijsreden. Historische grants blijven evalueerbaar. |
| Intrekken/vervangen | Vergrendel oude en eventuele nieuwe versie, doelaccount en grants. Vervanging is afzonderlijke aanvraag met exact oud grant-ID plus scopeverschil en gewenste nieuwe grant. Alleen actieve nieuwe versie. Beoordeel overlap, SoD, tijd en scope op de hypothetische eindset. In één transactie oude intrekking + nieuwe grant + audit, of rollback van alle drie. |
| Catalogus wijzigen | Links van actieve en uitgefaseerde versie immutable. Nieuwe of inhoudelijk gewijzigde permissions vereisen nieuwe catalogusidentiteit en expliciete rolversie, nooit stil bijwerken van historische grants. |

### Effectieve ACL-doelmatrix

Nieuwe SECURITY DEFINER-functies worden gehouden door dezelfde vertrouwde schema-eigenaar, met vast search_path, gekwalificeerde objectverwijzingen en expliciet ingetrokken PUBLIC EXECUTE. Tabelmutaties uitsluitend via deze functies in runtime. Controleer `has_*_privilege` inclusief rol-erfenis en function owner via catalogus. De database-eigenaar behoudt zijn bestaande beheerautoriteit en blijft buiten normale productieruntimes.

| Bron/kanaal | Recht op rollen, links, requests, beslissingen, grants en statusrecords | Afdwinging, audit en test |
|---|---|---|
| PUBLIC, gewone mes_app, portaal/API | Geen rechtstreekse SELECT/I/U/D voor nieuwe private objecten. Geen EXECUTE op securitywrites of private helpers. Bestaande effectieve rights-projecties behouden | SEC-R01/R07. Test geërfde privileges en directe SQL, niet alleen routezichtbaarheid. |
| Persoonlijke `mes_security_channel`-login, nieuwe GUI | Alleen EXECUTE op expliciet getypeerde rol- en grantfuncties en beperkte auditprojecties. Geen tabelwrites of uitvoerrecht op interne helpers | `authorization_channel_actor` controleert SESSION_USER/OID actuele binding én bestaande permission afzonderlijk per commando. SEC-R03–R07/R10. |
| `tools/security.mjs`, bestaande public signatures in 0060 | Bestaande vaste rollen ondersteund. Custom mutatie alleen via dezelfde nieuwe checks met expliciete versie en versie-lock | Geen alternatieve schrijvers of fallback naar ongetypeerde custom grant. SEC-R07/R09. |
| Technische beheerder, accountsroutes en `tools/beheerder.mjs` | Alleen bestaand account-/beheercontract. Geen mutatie van custom rol, links, grant of binding | Accountdeactivation kan bestaand recht doen vervallen, nooit toekennen. SEC-R04/R07. |
| Schema-eigenaar, migratie/bootstrap, `db/seed_accounts_demo.sql`, fixturegenerator | Geautoriseerde installatiefase bouwt schema en vaste catalogus; fictieve rollen alleen in geïsoleerde fixture via dezelfde functies. Geen productiewriter met eigenaarcredentials | Diff effectieve vaste rechten en grantstatus, registreer migratie-/fixturehash. SEC-R01/R09. |
| Restore en herbinding (0061/0093, installatiebeheer) | Herstel immutable catalogus en audit, valideer DB-rol-OID en actuele binding opnieuw. Normale runtimeverbinding krijgt geen bindrechten | Fail closed bij afwijkende OID, privelege of gebruiker. Hersteltests SEC-R07/R09/R11. |

## K3-F02 · grafische bediening in fase 6.1

Kies een afzonderlijke native desktopbediening op de beheerwerkplek, verpakt als eigen lokaal proces. Ze gebruikt dezelfde PostgreSQL-kanaalfuncties rechtstreeks via een ingelogde persoonlijke databaseverbinding. Geen lokale HTTP-listener, geen generieke portaal/API-pool, geen overname van portaalcookie. Configureer alleen geautoriseerde database-endpoint en vertrouwde CA buiten gebruikersinvoer. TLS met hostnaam- en certificaatvalidatie, geen fallback bij fout. Per proces één persoonlijke verbinding met individuele login en DB-binding. Bewaar wachtwoord alleen tijdens invoer en handeling in procesgeheugen, wis invoervelden bij sluiten/afbreken, schrijf geen credentials naar instelling, browseropslag of log. Voor kritieke acties afzonderlijke herauthenticatie volgens huidig contract. Sluit verbinding bij logout, venstersluiting, sessieverlies, vergrendelde werkplek en idle timeout van vijf minuten, absoluut maximum dertig minuten waarna opnieuw inloggen. Ook op nog open verbinding controleert de server binding/actor bij elke opdracht. Herstel en provisioning blijven langs bestaande persoonlijke bind/unbindprocedures. GUI-startpunt is uitsluitend beheerwerkplek, serverinterface blijft achter bestaande toegang en TLS. Maak pakket met versiebewijs en compatibiliteitscheck tegen ondersteunde migratieversie na ontwerp-GO. CLI blijft voor ontwikkeling en beheerfallback.

Schermen volgen B+-stijl met duidelijke actuele actor en connectiestatus, toetsenbordbediening, zichtbare focus, tekststatus en serverbevestiging. Start met persoonlijke verbinding, vervolgens Rollen, Vergelijken/aanvragen, Onafhankelijk beoordelen, Persoonsgrants en Audit. Toon maker, exacte verschillen, scope, verval en beschermde onderdelen. Een afgebroken sessie toont geen oude gevoelige projectie. Geen automatisch opnieuw versturen van een onbevestigde opdracht; herlees commandobewijs. Conflicterende aanvraag, verouderde versie en fout bij TLS krijgen elk een veilige herstelroute. Gebruik [H4-matrix](RECOVERY-6.1-H4.md) voor de routes en hun varianten.

## SEC-R01–R11 na GO

Draai database en API als fictieve accounts met gescheiden rollen in dezelfde kandidaat, met catalogusuitvoer per case en GUI-bewijs voor R10. Noteer oude/nieuwe effectieve rechten en audit-ID.

| ID | Fixture, handeling, verwacht bewijs |
|---|---|
| SEC-R01 | Snapshot effectieve vaste rechten over scope/kwalificatie. Upgrade en laad CLI; rechten zijn exact gelijk en er is geen custom grant ontstaan. |
| SEC-R02 | Dien naast geldige rechten een beschermd, onbekend of ander domeinrecht in. Geen gedeeltelijke versie, role of link. |
| SEC-R03 | Wijzig een ingediende versie, besluit een stale versie en herhaal command-ID met afwijkende payload. Geen activering uit onjuist bewijs. |
| SEC-R04 | Maker keurt eigen versie goed, aanvrager/goedkeurder is doelaccount of accountbinding is ingetrokken. Weigering; lockout en audit blijven. |
| SEC-R05 | Twee grants met elk onvolledige scope, verlopen grant of ontbrekende kwalificatie. Geen effectieve operatie, ook niet via GUI of oude tokenprojectie. |
| SEC-R06 | Conflicterende domeinen en taakgebonden SoD bij planning, kwaliteit en receptbeheer. Weigering bij aanvraag/besluit én runtime. |
| SEC-R07 | Test SELECT/I/U/D en EXECUTE als PUBLIC, mes_app, technisch beheer, persoonlijke security en oude CLI met custom payload. Alleen toegestane combinatie krijgt de gewenste write. |
| SEC-R08 | Laat uitfasering en grant-goedkeuring beurtelings eerst committen. Alleen reeds gecommitteerde grant blijft. Verval/intrekking en offline D129-grens worden apart getest. |
| SEC-R09 | Forceer rollback tussen revoke/insert in replacement, test exacte commandoreplay, herstel/herbinding en twee parallelle besluiten. Geen halve vervanging, foutrol of ontbrekende audit. |
| SEC-R10 | GUI met twee persoonlijke logins, fout certificaat, geannuleerde bevestiging, idle/logout, toetsenbord en afgescheiden sessies. Geen persistente credentials, juiste actor en alleen serverbevestigde status. |
| SEC-R11 | Onafhankelijke beveiligingsreview op exacte gebouwde kandidaat, inclusief catalogus, herstel, transport en aantoonbare uitsluiting van privilegeverbreding. |
