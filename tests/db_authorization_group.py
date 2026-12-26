"""Session, role and authorization regressions on the shared fictitious fixture."""


def run_db_authorization(con, one, val, faalt, check, ROOT, rechten_sql):
    print("\nDatabase-uitgegeven sessiebewijs")
    con.execute("SET ROLE mes_app")
    try:
        faalt("Sessieregister niet leesbaar","SELECT proof_hash FROM execution_session",bevat="permission denied")
        faalt("Sessieregister niet schrijfbaar","UPDATE execution_session SET expires_at=now() WHERE false",bevat="permission denied")
        faalt("Sessieregister niet direct op te ruimen","SELECT execution_session_cleanup()",bevat="permission denied")
        check("Onbekend sessiebewijs geweigerd",val("SELECT execution_session_actor(%s)",("0"*64,)) is None)
        check("Leeg sessiebewijs geweigerd",val("SELECT execution_session_actor(NULL)") is None)
        faalt("Transactie zonder bewijs geweigerd","SELECT execution_transaction_actor()",bevat="Geldig persoonlijk")
        faalt("Vervalst bewijs bindt geen transactie","SELECT execution_bind_transaction(%s,NULL)",("0"*64,),bevat="ongeldig")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,false)",("0"*64,))
        try:
            faalt("Zelf ingestelde GUC bewijst geen identiteit","SELECT execution_transaction_actor()",bevat="Geldig persoonlijk")
        finally:
            con.execute("RESET fabriek.execution_proof")
        faalt("Directe stapregistratie geweigerd","INSERT INTO stapregistratie DEFAULT VALUES",bevat="permission denied")
        faalt("Directe afronding geweigerd","UPDATE stapregistratie SET status='afgerond' WHERE false",bevat="permission denied")
        faalt("Oude startfunctie eigenaar-only","SELECT start_stap(NULL,NULL,NULL,NULL,NULL,NULL)",bevat="permission denied")
        faalt("Oude afrondfunctie eigenaar-only","SELECT rond_stap_af(NULL,NULL,NULL)",bevat="permission denied")
        faalt("Start zonder bewijs geweigerd","SELECT execution_step_start(NULL,NULL,NULL,NULL,NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Afronding zonder bewijs geweigerd","SELECT execution_step_complete(NULL,NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Herbewerking zonder bewijs geweigerd","SELECT execution_step_rework(NULL,NULL,NULL,NULL,NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Directe meetinvoer zonder bewijs geweigerd","INSERT INTO waarde DEFAULT VALUES",bevat="Geldig persoonlijk")
        faalt("Directe grondstofinvoer zonder bewijs geweigerd","INSERT INTO grondstof_gebruik DEFAULT VALUES",bevat="Geldig persoonlijk")
        faalt("Direct conflict zonder bewijs geweigerd","INSERT INTO invoerconflict DEFAULT VALUES",bevat="Geldig persoonlijk")
        faalt("Direct conflictbesluit geweigerd","UPDATE invoerconflict SET status='bestaand' WHERE false",bevat="permission denied")
        faalt("Oude conflictfunctie eigenaar-only","SELECT los_invoerconflict_op(NULL,'nieuw',NULL,'test')",bevat="permission denied")
        faalt("Conflictbesluit zonder sessiebewijs geweigerd","SELECT execution_resolve_conflict(NULL,'nieuw','test')",bevat="Geldig persoonlijk")
        faalt("Oude papieren naleverfunctie eigenaar-only","SELECT lever_stap_na(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL)",bevat="permission denied")
        faalt("Papieren nalevering zonder bewijs geweigerd","SELECT execution_paper_entry(NULL,NULL,NULL,NULL,NULL,NULL,NULL,'test',NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Directe lotcreatie geweigerd","INSERT INTO lot DEFAULT VALUES",bevat="permission denied")
        faalt("Directe batchcreatie geweigerd","INSERT INTO batch DEFAULT VALUES",bevat="permission denied")
        faalt("Configuratie zonder sessiebewijs geweigerd","UPDATE veld SET naam=naam WHERE code='S1.1'",bevat="Geldig persoonlijk")
        for tabel in ("stilstand","overdracht","stapplanning"):
            faalt(f"D101 {tabel}: geen operationele insert zonder bewijs",f"INSERT INTO {tabel} DEFAULT VALUES",bevat="Geldig persoonlijk")
        for tabel in ("lot_voorstel","lot_voorstel_batch"):
            check(f"D101 {tabel}: geen directe insert",not val("SELECT has_any_column_privilege(current_user,%s,'INSERT')",("fabriek."+tabel,)))
            check(f"D101 {tabel}: geen directe update",not val("SELECT has_any_column_privilege(current_user,%s,'UPDATE')",("fabriek."+tabel,)))
            check(f"D101 {tabel}: geen directe delete",not val("SELECT has_table_privilege(current_user,%s,'DELETE')",("fabriek."+tabel,)))
        faalt("Oude lotvoorstelfunctie eigenaar-only","SELECT bewaar_lot_voorstel(NULL,NULL,NULL,NULL)",bevat="permission denied")
        check("D191 lotvoorstel opslaan bestaat niet meer",val("SELECT to_regprocedure('fabriek.planning_save_legacy_proposal(uuid,uuid[],text)')") is None)
        check("D191 lotvoorstel annuleren bestaat niet meer",val("SELECT to_regprocedure('fabriek.planning_cancel_legacy_proposal(int)')") is None)
        proof = val("SELECT session_proof FROM execution_session_login('mes.operator','demo',NULL)")
        check("Persoonlijk operationeel bewijs beschikbaar",bool(proof))
        con.execute("SELECT set_config('fabriek.execution_proof',%s,false)",(proof,))
        try:
            faalt("Operator kan geen planning schrijven","INSERT INTO stapplanning DEFAULT VALUES",bevat="MES-operationele bevoegdheid")
            faalt("D191 oude lotvorming geweigerd","SELECT execution_create_lot('L-2026-9999',NULL,NULL,NULL,NULL,NULL,NULL)",bevat="deelt batches in een lot in")
            faalt("Stilstand kan niet op andermans naam","INSERT INTO stilstand(gemeld_door) VALUES ((SELECT id FROM gebruiker WHERE gebruikersnaam='mes.system'))",bevat="Ongeldige persoonlijke")
            faalt("Overdracht kan niet op andermans naam","INSERT INTO overdracht(gebruiker_id) VALUES ((SELECT id FROM gebruiker WHERE gebruikersnaam='mes.system'))",bevat="Ongeldige persoonlijke")
        finally:
            con.execute("RESET fabriek.execution_proof")
        faalt("Directe systeemmelding geweigerd","INSERT INTO melding DEFAULT VALUES",bevat="permission denied")
        faalt("Leesregistratie zonder bewijs geweigerd","INSERT INTO melding_gelezen DEFAULT VALUES",bevat="Geldig persoonlijk")
        check("Geen directe meldingsinsert via kolomgrant",not val("SELECT has_any_column_privilege(current_user,'fabriek.melding','INSERT')"))
        check("Configuratieguard niet rechtstreeks uitvoerbaar",not val("SELECT has_function_privilege(current_user,'fabriek.configuration_write_guard()','EXECUTE')"))
        proof = val("SELECT session_proof FROM execution_session_login('mes.engineer','demo',NULL)")
        check("Persoonlijk engineeringbewijs beschikbaar",bool(proof))
        con.execute("SELECT set_config('fabriek.execution_proof',%s,false)",(proof,))
        try:
            con.execute("UPDATE veld SET naam=naam WHERE code='S1.1'")
            check("Engineeringwijziging persoonlijk geaudit",val("""SELECT actor_origin='personal' AND actor_user_id=(SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer')
              FROM config_log WHERE tabel='veld' AND record_id=(SELECT id FROM veld WHERE code='S1.1') ORDER BY id DESC LIMIT 1"""))
            faalt("Engineer heeft geen accountbeheer","INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash,wachtwoord_wijzigen) VALUES ('test-engineer-account','pending',wachtwoord_hash('demo-test'),true)",bevat="MES-configuratiebevoegdheid")
        finally:
            con.execute("RESET fabriek.execution_proof")
        for tabel in ("specificatie", "specificatie_regel", "certificaat", "instelling", "terugmelding"):
            for recht in ("INSERT", "UPDATE"):
                check(f"D101 {tabel}: geen {recht} via tabel- of kolomgrant",
                      not val("SELECT has_any_column_privilege(current_user,%s,%s)",("fabriek."+tabel,recht)))
            check(f"D101 {tabel}: geen DELETE",
                  not val("SELECT has_table_privilege(current_user,%s,'DELETE')",("fabriek."+tabel,)))
        faalt("Legacy-specificatiecreatie eigenaar-only","SELECT nieuwe_specificatie(NULL,NULL,NULL)",bevat="permission denied")
        faalt("Legacy-specificatievaststelling eigenaar-only","SELECT stel_specificatie_vast(NULL,NULL)",bevat="permission denied")
        faalt("Meetwaarden niet rechtstreeks wijzigbaar","UPDATE waarde SET gemeten=0 WHERE false",bevat="permission denied")
        faalt("Grondstofhistorie niet rechtstreeks wijzigbaar","UPDATE grondstof_gebruik SET partij='test' WHERE false",bevat="permission denied")
        faalt("Lotmetadata niet rechtstreeks wijzigbaar","UPDATE lot SET lotnummer='L-2000-0001' WHERE false",bevat="permission denied")
        faalt("Keuring niet rechtstreeks aanmaken","INSERT INTO keuring DEFAULT VALUES",bevat="permission denied")
        faalt("Auditregels niet rechtstreeks aanmaakbaar","INSERT INTO config_log (tabel,record_id,actie) VALUES ('test',gen_random_uuid(),'INSERT')",bevat="permission denied")
        check("Geen audit-insert via kolomgrant",not val("SELECT has_any_column_privilege(current_user,'fabriek.config_log','INSERT')"))
        check("Geen audit-update via kolomgrant",not val("SELECT has_any_column_privilege(current_user,'fabriek.config_log','UPDATE')"))
        check("Audittrigger niet rechtstreeks uitvoerbaar",not val("SELECT has_function_privilege(current_user,'fabriek.log_config()','EXECUTE')"))
        check("Audittrigger draait met eigenaarrechten",val("SELECT prosecdef FROM pg_proc WHERE oid='fabriek.log_config()'::regprocedure"))
        faalt("Auditregels niet rechtstreeks wijzigbaar","UPDATE config_log SET gewijzigd_door='test' WHERE false",bevat="permission denied")
        check("Persoonlijke sessiebewijzen niet leesbaar",not val("SELECT has_any_column_privilege(current_user,'fabriek.execution_session','SELECT')"))
        check("Securitybinding niet leesbaar",not val("SELECT has_any_column_privilege(current_user,'fabriek.authorization_channel_identity','SELECT')"))
        check("Intrekking securitybinding niet leesbaar",not val("SELECT has_any_column_privilege(current_user,'fabriek.authorization_channel_identity_revocation','SELECT')"))
        check("Wachtwoordhash niet leesbaar",not val("SELECT has_column_privilege(current_user,'fabriek.gebruiker','wachtwoord_hash','SELECT')"))
        check("Sessiegeneratie blijft leesbaar",val("SELECT has_column_privilege(current_user,'fabriek.gebruiker','session_version','SELECT')"))
        check("Actuele meetwaarden blijven leesbaar",val("SELECT has_table_privilege(current_user,'fabriek.waarde_actueel','SELECT')"))
        check("Meetinvoer blijft beschikbaar",val("SELECT has_table_privilege(current_user,'fabriek.waarde','INSERT')"))
        check("Geen rechtstreeks wijzigingsrecht op meldingen",not val("SELECT has_table_privilege(current_user,'fabriek.melding','UPDATE')"))
        faalt("Tijdelijke batchcreatie zonder bewijs geweigerd","SELECT execution_create_legacy_batch(NULL,NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Oude planningfunctie eigenaar-only","SELECT plan_batches(1,current_date,NULL,NULL,NULL)",bevat="permission denied")
        faalt("Batchplanning zonder bewijs geweigerd","SELECT execution_plan_legacy_batches(1,current_date,NULL,NULL)",bevat="Geldig persoonlijk")
        faalt("Direct batchbesluit geweigerd","INSERT INTO batch_besluit DEFAULT VALUES",bevat="permission denied")
        faalt("Oude lotsamenstelling eigenaar-only","SELECT maak_lot(NULL,NULL,NULL,NULL,NULL,NULL,NULL)",bevat="permission denied")
        faalt("Blokkade zonder bewijs geweigerd","SELECT execution_batch_hold(NULL,'test')",bevat="Geldig persoonlijk")
        faalt("Planning annuleren zonder bewijs geweigerd","SELECT execution_cancel_planned_batch(NULL,'test')",bevat="Geldig persoonlijk")
        faalt("Oude loginwrapper eigenaar-only","SELECT login_with_session(NULL,NULL,NULL)",bevat="permission denied")
        faalt("Oude login eigenaar-only","SELECT inloggen(NULL,NULL,NULL)",bevat="permission denied")
        check("Gecontroleerde startfunctie beschikbaar",val("SELECT has_function_privilege(current_user,'fabriek.execution_step_start(text,uuid,uuid,uuid,uuid,uuid)','EXECUTE')"))
        check("Geen impliciete PUBLIC-uitvoerrechten",val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
          CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
          WHERE n.nspname='fabriek' AND a.grantee=0 AND a.privilege_type='EXECUTE'""")==0)
        faalt("Onderhoudsfunctie niet beschikbaar voor app","SELECT ruim_inlogpogingen_op()",bevat="permission denied")
        faalt("Oude wachtwoordbevestiging eigenaar-only","SELECT change_password_confirmed(NULL,NULL,NULL)",bevat="permission denied")
        check("Alle fabriekfuncties hebben expliciet veilig tijdelijk zoekpad",val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
          WHERE n.nspname='fabriek' AND p.prokind='f' AND NOT EXISTS
          (SELECT 1 FROM unnest(coalesce(p.proconfig,ARRAY[]::text[])) c WHERE c LIKE 'search_path=%' AND c LIKE '%pg_temp')""")==0)
        faalt("Oude wachtwoordwrapper eigenaar-only","SELECT change_password_session(NULL,1,NULL,NULL)",bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    print("\nMES rollenregister en demo-bootstrap (D95)")
    con.execute("SET ROLE mes_app")
    try:
        faalt("Oude kwaliteitsfunctie niet direct toegankelijk","SELECT beslis_keuring(NULL::uuid,'vrijgegeven',NULL,NULL::uuid,NULL)",bevat="permission denied")
        faalt("Directe keuringupdate geweigerd","UPDATE keuring SET status='vrijgegeven' WHERE false",bevat="permission denied")
        faalt("Directe besluitupdate geweigerd","UPDATE batch_besluit SET reden='test' WHERE false",bevat="permission denied")
        check("Onbekende actor kan geen kwaliteitsbesluit nemen",val("SELECT quality_decision_confirmed(NULL,1,'batch',NULL,'vrijgegeven','test',NULL,'demo')")=="denied")
    finally:
        con.execute("RESET ROLE")
    demo_operator = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.operator'")
    con.execute((ROOT / "db/rechten.sql").read_text())
    con.execute("SET ROLE mes_app")
    try:
        faalt("Directe opdrachtinvoer geweigerd","INSERT INTO herbewerking(reden) VALUES ('test')",bevat="permission denied")
        faalt("Directe opdrachtwijziging geweigerd","UPDATE herbewerking SET reden='test' WHERE false",bevat="permission denied")
        faalt("Onbevestigde oude opdrachtfunctie geweigerd","SELECT maak_herbewerking('test','PS1','test',NULL::uuid)",bevat="permission denied")
        faalt("Onbevestigde oude intrekking geweigerd","SELECT trek_herbewerking_in(NULL::uuid,'test',NULL::uuid)",bevat="permission denied")
        check("Operator zonder opdrachtbevoegdheid geweigerd",one("SELECT * FROM rework_order_confirmed(%s,1,'test','PS1','test',NULL,'demo')",(demo_operator,))[0]=="denied")
    finally:
        con.execute("RESET ROLE")
    check("Operator heeft uitvoeringsrecht", val("SELECT authorization_permits(%s,'execution.record',NULL,NULL,NULL)", (demo_operator,)))
    check("Operator heeft geen correctierecht", not val("SELECT authorization_permits(%s,'execution.correct',NULL,NULL,NULL)", (demo_operator,)))

    check("Achttien MES-rollen inclusief afzonderlijke statusinzage en werkvrijgavedelegatie",
          val("SELECT count(*) FROM authorization_role") == 18 and
          val("SELECT domain FROM authorization_role WHERE code='work_release_delegate'")=="operations" and
          val("SELECT count(*) FROM authorization_grant WHERE role_code='work_release_delegate'")==0 and
          val("SELECT domain FROM authorization_role WHERE code='resource_status_reader'")=="maintenance" and
          val("SELECT count(*) FROM authorization_grant WHERE role_code='resource_status_reader'")==0 and
          val("SELECT domain FROM authorization_role WHERE code='resource_status_manager'")=="maintenance" and
          val("SELECT domain FROM authorization_role WHERE code='resource_catalog_manager'")=="maintenance" and
          val("SELECT domain FROM authorization_role WHERE code='resource_scope_administrator'")=="security")
    check("Twee persoonlijke security-identiteiten", val("SELECT count(DISTINCT g.user_id) FROM authorization_grant g JOIN gebruiker u ON u.id=g.user_id WHERE g.role_code='security_administrator' AND u.actief AND NOT u.gedeeld AND NOT u.wachtwoord_wijzigen") == 2)
    check("Security-identiteit heeft geen legacy beheerdersrol", val("SELECT count(*) FROM gebruiker WHERE gebruikersnaam IN ('mes.security.a','mes.security.b') AND rol='beheerder'") == 0)
    check("Supervisor met twee afzonderlijke grants", val("SELECT count(*) FROM authorization_grant g JOIN gebruiker u ON u.id=g.user_id WHERE u.gebruikersnaam='mes.supervisor'") == 2)
    sec_demo = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.security.a'")
    check("Security heeft expliciet aanvraagrecht", val("SELECT authorization_permits(%s,'authorization.request',NULL,NULL,NULL)", (sec_demo,)))
    check("Security heeft geen onbekend productierecht", not val("SELECT authorization_permits(%s,'execution.record',NULL,NULL,NULL)", (sec_demo,)))
    # Simuleer een inconsistent gemigreerd account: beide beheerdomeinen weigeren.
    conflicting = val("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'system_administrator') RETURNING id", (sec_demo,))
    check("Gemengd beheer weigert securityrecht", not val("SELECT authorization_permits(%s,'authorization.request',NULL,NULL,NULL)", (sec_demo,)))
    check("Gemengd beheer weigert technisch recht", not val("SELECT authorization_permits(%s,'account.manage',NULL,NULL,NULL)", (sec_demo,)))
    con.execute("DELETE FROM authorization_grant WHERE id=%s", (conflicting,))
    check("Afzonderlijk securityrecht blijft beschikbaar", val("SELECT authorization_permits(%s,'authorization.request',NULL,NULL,NULL)", (sec_demo,)))

    print("\\nMES autorisaties (uitbreidingsmodel)")
    con.execute((ROOT / "db/rechten.sql").read_text())
    con.execute("SET ROLE mes_app")
    try:
        faalt("App mag bootstrap niet uitvoeren", "SELECT authorization_bootstrap_empty('test.sys','test-pass1','test.sec.a','test-pass2','test.sec.b','test-pass3','test')", bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    faalt("Bootstrap op bestaande database geweigerd", "SELECT authorization_bootstrap_empty('test.sys','test-pass1','test.sec.a','test-pass2','test.sec.b','test-pass3','test')", bevat="lege identiteitsadministratie")
    auth_user = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'ploegleider1'")
    check("Geen automatische MES-bevoegdheid", not val("SELECT authorization_permits(%s,'execution.record',NULL,NULL,NULL)", (auth_user,)))
    con.execute("INSERT INTO authorization_role VALUES ('test_operator','operations'), ('test_technical','technical')")
    con.execute("INSERT INTO authorization_permission VALUES ('execution.record','operations') ON CONFLICT DO NOTHING")
    con.execute("INSERT INTO authorization_role_permission VALUES ('test_operator','execution.record')")
    con.execute("INSERT INTO authorization_grant (user_id,role_code,area_code) VALUES (%s,'test_operator','A')", (auth_user,))
    check("Recht binnen scope", val("SELECT authorization_permits(%s,'execution.record','A',NULL,NULL)", (auth_user,)))
    check("Recht buiten scope geweigerd", not val("SELECT authorization_permits(%s,'execution.record','B',NULL,NULL)", (auth_user,)))
    check("Ontbrekende scope geweigerd", not val("SELECT authorization_permits(%s,'execution.record',NULL,NULL,NULL)", (auth_user,)))
    con.execute("INSERT INTO qualification VALUES ('test_training','Fictieve training')")
    con.execute("INSERT INTO activity_qualification VALUES ('execution.record','test_training')")
    check("Ontbrekende kwalificatie geweigerd", not val("SELECT authorization_permits(%s,'execution.record','A',NULL,NULL)", (auth_user,)))
    con.execute("INSERT INTO personnel_qualification (user_id,qualification_code) VALUES (%s,'test_training')", (auth_user,))
    check("Geldige kwalificatie", val("SELECT authorization_permits(%s,'execution.record','A',NULL,NULL)", (auth_user,)))
    con.execute("INSERT INTO authorization_grant (user_id,role_code) VALUES (%s,'test_technical')", (auth_user,))
    check("Functiescheiding bij gecombineerde rollen", not val("SELECT authorization_permits(%s,'execution.record','A',NULL,NULL)", (auth_user,)))
    con.execute("SET ROLE mes_app")
    try:
        faalt("Applicatie kan geen oude rol bij accountcreatie toekennen", "INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_wijzigen) VALUES ('test-legacy-role','beheerder',true)", bevat="gecontroleerde roltoekenning")
        faalt("Applicatie kan geen oude rol wijzigen", "UPDATE gebruiker SET rol='beheerder' WHERE id=%s", (auth_user,), "Oude rol")
        faalt("Applicatie kan account niet gedeeld maken", "UPDATE gebruiker SET gedeeld=true WHERE id=%s", (auth_user,), "Oude rol")
        check("Accountcreatie heeft begrensd kolomrecht", val("SELECT has_column_privilege(current_user,'fabriek.gebruiker','gebruikersnaam','INSERT')"))
        check("Geen tabelbreed accountschrijfrecht", not val("SELECT has_table_privilege(current_user,'fabriek.gebruiker','UPDATE')"))
        check("Sessiegeneratie niet direct schrijfbaar", not val("SELECT has_column_privilege(current_user,'fabriek.gebruiker','session_version','UPDATE')"))
        check("Personeelskoppeling niet direct schrijfbaar", not val("SELECT has_column_privilege(current_user,'fabriek.operator','gebruiker_id','UPDATE')"))
        faalt("Accountcreatie zonder persoonlijk bewijs geweigerd", "INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash,wachtwoord_wijzigen) VALUES ('test-pending','pending',wachtwoord_hash('demo-test'),true)", bevat="Geldig persoonlijk")
        proof = val("SELECT session_proof FROM execution_session_login('mes.system','demo',NULL)")
        check("Persoonlijk technisch bewijs beschikbaar", bool(proof))
        con.execute("SELECT set_config('fabriek.execution_proof',%s,false)",(proof,))
        try:
            pending = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash,wachtwoord_wijzigen) VALUES ('test-pending','pending',wachtwoord_hash('demo-test'),true) RETURNING id")
            faalt("Technisch account heeft geen procesparameterbeheer","UPDATE veld SET naam=naam WHERE code='S1.1'",bevat="MES-configuratiebevoegdheid")
        finally:
            con.execute("RESET fabriek.execution_proof")
        check("Nieuw account heeft geen beheerrecht", not val("SELECT authorization_permits(%s,'account.manage',NULL,NULL,NULL)", (pending,)))
        faalt("Applicatie kan geen directe grant toevoegen", "INSERT INTO authorization_grant (user_id,role_code) VALUES (%s,'test_operator')", (auth_user,), "permission denied")
        faalt("Applicatie kan geen kwalificaties wijzigen", "UPDATE personnel_qualification SET revoked_at=now()", bevat="permission denied")
    finally:
        con.execute("RESET ROLE")

    print("\nMES vierogencontrole (eigenaar-only)")
    sec_a = val("SELECT id FROM gebruiker WHERE gebruikersnaam='beheerder1'")
    sec_b = val("SELECT id FROM gebruiker WHERE gebruikersnaam='planner1'")
    target = val("SELECT id FROM gebruiker WHERE gebruikersnaam='operator.a'")
    con.execute("INSERT INTO authorization_role VALUES ('test_security','security')")
    con.execute("INSERT INTO authorization_role_permission VALUES ('test_security','authorization.request'), ('test_security','authorization.approve')")
    con.execute("INSERT INTO authorization_grant (user_id,role_code) VALUES (%s,'test_security'),(%s,'test_security')", (sec_a,sec_b))
    submit = "SELECT authorization_submit(%s,%s,'test_operator','A',NULL,NULL,now(),NULL,'Testaanvraag')"
    decide = "SELECT authorization_decide(%s,%s,true,'Testbesluit')"
    faalt("Geen eigen bevoegdheid aanvragen", submit, (sec_a,sec_a), "Geen bevoegdheid")
    faalt("Onbevoegde aanvrager", submit, (target,sec_a), "Geen bevoegdheid")
    req = val(submit, (sec_a,target))
    faalt("Aanvrager mag niet zelf goedkeuren", decide, (sec_a,req), "Onafhankelijke")
    faalt("Doelaccount mag niet goedkeuren", decide, (target,req), "Onafhankelijke")
    con.execute("SET ROLE mes_app")
    try:
        faalt("App mag geen aanvraagfunctie uitvoeren", submit, (sec_a,target), "permission denied")
        faalt("App mag geen besluitfunctie uitvoeren", decide, (sec_b,req), "permission denied")
        faalt("App mag aanvraaginhoud niet wijzigen", "UPDATE authorization_request SET reason='gewijzigd'", bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    grant = val(decide, (sec_b,req))
    check("Onafhankelijk besluit verleent exacte aangevraagde rol en scope",
          val("SELECT count(*) FROM authorization_grant WHERE id=%s AND user_id=%s AND role_code='test_operator' AND area_code='A'", (grant,target)) == 1)
    check("Aanvraag en besluit zijn gekoppeld", val("SELECT grant_id FROM authorization_decision WHERE request_id=%s", (req,)) == grant)
    faalt("Geen tweede besluit", decide, (sec_b,req), "al beoordeeld")
    conflict = val(submit, (sec_a,sec_b))
    faalt("Functiescheiding: doelaccount kan niet goedkeuren", decide, (sec_b,conflict), "Onafhankelijke")
    denied = val(submit, (sec_a,target))
    check("Afwijzing maakt geen grant", val("SELECT authorization_decide(%s,%s,false,'Afgewezen')", (sec_b,denied)) is None)

    # D89: technische app-login mag security-identiteiten niet overnemen.
    con.execute("SET ROLE mes_app")
    try:
        faalt("Applicatie kan geen wachtwoordhash lezen", "SELECT wachtwoord_hash FROM gebruiker", bevat="permission denied")
        faalt("Productieaccount kan niet worden overgenomen", "UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash('nieuw-test') WHERE id=%s", (demo_operator,), "Kritisch account")
        faalt("Technisch account kan niet worden uitgezet", "UPDATE gebruiker SET actief=false WHERE gebruikersnaam='mes.system'", bevat="Kritisch account")
        faalt("Security-wachtwoordreset geblokkeerd", "UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash('nieuw-test') WHERE id=%s", (sec_a,), "Kritisch account")
        faalt("Security-rolwijziging geblokkeerd", "UPDATE gebruiker SET rol='analist' WHERE id=%s", (sec_a,), "Oude rol")
        faalt("Security-account hernoemen geblokkeerd", "UPDATE gebruiker SET gebruikersnaam='andere-naam' WHERE id=%s", (sec_a,), "Kritisch account")
        faalt("App mag bevestigde besluitfunctie niet uitvoeren", "SELECT * FROM authorization_decide_confirmed(%s,%s,true,'Test','demo')", (sec_b,req), "permission denied")
    finally:
        con.execute("RESET ROLE")
    channel_a = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.security.a'")
    channel_b = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.security.b'")
    channel_target = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-channel','pending',wachtwoord_hash('demo-test')) RETURNING id")
    channel_submit = "SELECT * FROM authorization_channel_submit(%s,'operator',NULL,NULL,NULL,now(),NULL,'Testkanaal',%s)"
    con.execute("SET ROLE mes_app")
    try:
        faalt("Gewone app mag securitykanaal niet aanroepen",channel_submit,(channel_target,'demo'),"permission denied")
        faalt("Gewone app mag bindingen niet lezen","SELECT * FROM authorization_channel_identity",bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    con.execute("SET ROLE mes_security_channel")
    try:
        faalt("Groepsrol zonder persoonlijke login is onvoldoende",channel_submit,(channel_target,'demo'),"Geen gebonden")
        faalt("Securitykanaal mag geen directe grants schrijven","INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(channel_target,),"permission denied")
        faalt("Securitykanaal mag geen actor opgeven","SELECT * FROM authorization_channel_submit(%s,%s,'operator',NULL,NULL,NULL,now(),NULL,'Test','demo')",(channel_a,channel_target),"permission denied")
    finally:
        con.execute("RESET ROLE")
    # Uitsluitend fictieve rollen; SET SESSION AUTHORIZATION simuleert de oorspronkelijke login.
    # De eigenaar is in deze tijdelijke testdatabase superuser.
    import uuid
    suffix = uuid.uuid4().hex[:12]
    role_a, role_b, role_c = "mes_test_sec_a_"+suffix, "mes_test_sec_b_"+suffix, "mes_test_sec_c_"+suffix
    try:
        for role, actor in [(role_a,channel_a),(role_b,channel_b)]:
            con.execute(f"CREATE ROLE {role} LOGIN IN ROLE mes_security_channel")
            val("SELECT authorization_channel_bind(%s::name,%s,'Fictieve test')",(role,actor))
        # D100: directe rechten die na binding ontstaan mogen niet ongemerkt blijven.
        for acl_grant_sql, acl_revoke_sql in (
            ("GRANT SELECT(wachtwoord_hash) ON fabriek.gebruiker TO", "REVOKE SELECT(wachtwoord_hash) ON fabriek.gebruiker FROM"),
            ("GRANT EXECUTE ON FUNCTION fabriek.execution_session_login(text,text,text) TO", "REVOKE EXECUTE ON FUNCTION fabriek.execution_session_login(text,text,text) FROM"),
            ("GRANT CREATE ON SCHEMA public TO", "REVOKE CREATE ON SCHEMA public FROM"),
        ):
            con.execute(f"{acl_grant_sql} {role_a}")
            try:
                faalt("D100 installatie weigert extra persoonlijk recht", rechten_sql,
                      bevat="Onveilige persoonlijke MES-databaserol")
                con.execute(f"SET SESSION AUTHORIZATION {role_a}")
                try:
                    faalt("D100 securitykanaal weigert extra persoonlijk recht",
                          "SELECT * FROM authorization_channel_requests()", bevat="Geen gebonden")
                finally:
                    con.execute("RESET SESSION AUTHORIZATION")
            finally:
                con.execute(f"{acl_revoke_sql} {role_a}")
        con.execute(rechten_sql)
        con.execute(f"SET SESSION AUTHORIZATION {role_a}")
        check("Onjuiste herbevestiging weigert aanvraag",one(channel_submit,(channel_target,'onjuist'))[0]=="denied")
        status, channel_request = one(channel_submit,(channel_target,'demo'))
        check("Bevestigde aanvraag via gebonden kanaal",status=="submitted")
        channel_decide = "SELECT * FROM authorization_channel_decide(%s,true,'Testbesluit',%s)"
        faalt("Geen eigen aanvraag goedkeuren",channel_decide,(channel_request,'demo'),"Onafhankelijke")
        con.execute("RESET SESSION AUTHORIZATION")
        con.execute(f"SET SESSION AUTHORIZATION {role_b}")
        check("Exacte aanvraag leesbaar",val("SELECT count(*) FROM authorization_channel_requests() WHERE request_id=%s AND requested_by=%s",(channel_request,channel_a))==1)
        status, channel_grant = one(channel_decide,(channel_request,'demo'))
        check("Onafhankelijk besluit via gebonden kanaal",status=="decided" and channel_grant is not None)
        check("Bevestigde intrekking via gebonden kanaal",val("SELECT authorization_channel_revoke(%s,'Testintrekking','demo')",(channel_grant,))=="revoked")
        check("Ingetrokken grant blijft leesbaar",val("SELECT count(*) FROM authorization_channel_grants() WHERE grant_id=%s AND revoked_at IS NOT NULL",(channel_grant,))==1)
        faalt("Kanaal mag eigen binding niet intrekken","SELECT authorization_channel_unbind(%s::name,'Test')",(role_b,),"permission denied")
        con.execute("RESET SESSION AUTHORIZATION")
        con.execute(f"CREATE ROLE {role_c} LOGIN IN ROLE mes_security_channel")
        faalt("Geen tweede actieve binding","SELECT authorization_channel_bind(%s::name,%s,'Fictieve test')",(role_c,channel_a),"actieve binding")
        val("SELECT authorization_channel_unbind(%s::name,'Fictieve intrekking')",(role_a,))
        con.execute(f"SET SESSION AUTHORIZATION {role_a}")
        faalt("Ingetrokken login kan niet meer lezen","SELECT * FROM authorization_channel_requests()",bevat="Geen gebonden")
        con.execute("RESET SESSION AUTHORIZATION")
        val("SELECT authorization_channel_bind(%s::name,%s,'Fictieve vervanging')",(role_c,channel_a))
        con.execute(f"SET SESSION AUTHORIZATION {role_c}")
        check("Vervangende login kan lezen",val("SELECT count(*) FROM authorization_channel_requests() WHERE request_id=%s",(channel_request,))==1)
        con.execute("RESET SESSION AUTHORIZATION")
        check("Historische binding en intrekking blijven bewaard",val("SELECT count(*) FROM authorization_channel_identity i JOIN authorization_channel_identity_revocation v USING(database_role_oid) WHERE i.user_id=%s",(channel_a,))==1)
    finally:
        con.execute("RESET SESSION AUTHORIZATION")
        con.execute(f"DROP ROLE IF EXISTS {role_a}")
        con.execute(f"DROP ROLE IF EXISTS {role_b}")
        con.execute(f"DROP ROLE IF EXISTS {role_c}")
    personnel_manager = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.manager'")
    personnel_system = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.system'")
    check("Manufacturing Manager heeft personeelsbeheer", val("SELECT authorization_permits(%s,'personnel.manage',NULL,NULL,NULL)",(personnel_manager,)))
    check("Technisch beheer heeft geen personeelsbeheer", not val("SELECT authorization_permits(%s,'personnel.manage',NULL,NULL,NULL)",(personnel_system,)))
    unlinked = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-unlinked','operator',wachtwoord_hash('demo-test')) RETURNING id")
    check("Loginprojectie maakt geen persoon aan", val("SELECT operator_van_account(%s)",(unlinked,)) is None)
    check("Geen nieuwe personeelskoppeling", val("SELECT count(*) FROM operator WHERE gebruiker_id=%s",(unlinked,)) == 0)
    con.execute("SET ROLE mes_app")
    try:
        faalt("App mag personeelskoppeling niet wijzigen", "UPDATE operator SET gebruiker_id=%s WHERE gebruiker_id=%s",(unlinked,demo_operator),"permission denied")
        faalt("App mag gekoppelde persoon niet aanmaken", "INSERT INTO operator(naam,gebruiker_id) VALUES ('test-koppeling',%s)",(unlinked,),"permission denied")
    finally:
        con.execute("RESET ROLE")
    # 0085: eerste personeelskoppeling, onafhankelijke herbevestiging en audit.
    link_person = val("INSERT INTO operator(naam) VALUES ('Test persoonlijke koppeling 0085') RETURNING id")
    link_target = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-link-target','pending',wachtwoord_hash('demo-test')) RETURNING id")
    link_manager = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-link-manager','pending',wachtwoord_hash('demo-test')) RETURNING id")
    link_security = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-link-security','pending',wachtwoord_hash('demo-test')) RETURNING id")
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'manufacturing_manager'),(%s,'security_administrator')",(link_manager,link_security))
    link_sql = "SELECT authorization_link_personnel_confirmed(%s,%s,%s,%s,'Fictieve identiteitscontrole',%s,%s)"
    link_args = (link_person,link_target,link_manager,link_security,'demo-test','demo-test')
    con.execute("SET ROLE mes_app")
    try:
        faalt("App kan gecontroleerde koppeling niet aanroepen",link_sql,link_args,"permission denied")
        faalt("App kan geen koppelbewijs fabriceren","INSERT INTO authorization_personnel_link DEFAULT VALUES",bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    faalt("Personeelskoppeling vereist onafhankelijkheid",link_sql,(link_person,link_target,link_manager,link_manager,'demo-test','demo-test'),"Onafhankelijke")
    faalt("Securitybeheerder vervangt personeelsbeheerder niet",link_sql,(link_person,link_target,link_security,link_manager,'demo-test','demo-test'),"Onafhankelijke bevoegde")
    check("Verkeerde herbevestiging weigert koppeling",val(link_sql,(*link_args[:5],'onjuist'))=="denied")
    check("Geweigerde koppeling laat identiteit en audit intact",val("SELECT gebruiker_id FROM operator WHERE id=%s",(link_person,)) is None and val("SELECT count(*) FROM authorization_personnel_link WHERE personnel_id=%s",(link_person,))==0)
    check("Onafhankelijk bevestigde eerste koppeling slaagt",val(link_sql,link_args)=="linked")
    check("Loginprojectie gebruikt gekoppelde personeels-ID",val("SELECT operator_van_account(%s)",(link_target,))==link_person)
    check("Audit bewaart beide persoonlijke verantwoordelijken",val("SELECT count(*) FROM authorization_personnel_link WHERE personnel_id=%s AND user_id=%s AND requested_by=%s AND approved_by=%s",link_args[:4])==1)
    check("Koppeling verleent geen MES-grants",val("SELECT count(*) FROM authorization_grant WHERE user_id=%s",(link_target,))==0)
    faalt("Bestaande koppeling niet overschrijven",link_sql,link_args,"Uitsluitend eerste")
    faalt("Koppelbewijs onveranderlijk","UPDATE authorization_personnel_link SET reason='gewijzigd' WHERE personnel_id=%s",(link_person,),"onveranderlijk")

    # 0086: operationele kwalificatie, twee inhoudelijke beoordelaars, intrekking.
    qual_manager = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-qual-manager','pending',wachtwoord_hash('demo-test')) RETURNING id")
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'manufacturing_manager')",(qual_manager,))
    con.execute("INSERT INTO authorization_permission VALUES ('test.qualified.activity','operations')")
    con.execute("INSERT INTO authorization_role_permission VALUES ('test_operator','test.qualified.activity')")
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'test_operator')",(link_target,))
    con.execute("INSERT INTO qualification VALUES ('test_0086','Fictieve kwalificatie 0086'),('test_0086_unknown','Niet geclassificeerd')")
    con.execute("INSERT INTO activity_qualification VALUES ('test.qualified.activity','test_0086')")
    issue_sql = "SELECT * FROM qualification_issue_confirmed(%s,%s,now()-interval '1 minute',now()+interval '1 day',%s,%s,'Fictief bewijs',%s,%s)"
    issue_args = (link_target,'test_0086',link_manager,qual_manager,'demo-test','demo-test')
    check("0086 Zonder kwalificatie geen activiteit",not val("SELECT authorization_permits(%s,'test.qualified.activity',NULL,NULL,NULL)",(link_target,)))
    con.execute("SET ROLE mes_app")
    try:
        faalt("0086 App mag kwalificatie niet toekennen",issue_sql,issue_args,"permission denied")
        faalt("0086 App mag geen bewijs fabriceren","INSERT INTO qualification_issue DEFAULT VALUES",bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
    faalt("0086 Geen eigen of dubbele beoordeling",issue_sql,(link_target,'test_0086',link_manager,link_manager,'demo-test','demo-test'),"Onafhankelijke")
    faalt("0086 Security beoordeelt geen vakbekwaamheid",issue_sql,(link_target,'test_0086',link_manager,link_security,'demo-test','demo-test'),"inhoudelijk")
    faalt("0086 Ongeclassificeerde kwalificatie geweigerd",issue_sql,(link_target,'test_0086_unknown',link_manager,qual_manager,'demo-test','demo-test'),"geclassificeerde")
    check("0086 Onjuiste bevestiging geweigerd",one(issue_sql,(*issue_args[:5],'onjuist'))==('denied',None))
    check("0086 Geen kwalificatie na geweigerde bevestiging",val("SELECT count(*) FROM personnel_qualification WHERE user_id=%s AND qualification_code='test_0086'",(link_target,))==0)
    qual_status, qual_id=one(issue_sql,issue_args)
    check("0086 Onafhankelijke toekenning slaagt",qual_status=='issued' and qual_id is not None)
    check("0086 Kwalificatie geeft toegang uitsluitend met grant",val("SELECT authorization_permits(%s,'test.qualified.activity',NULL,NULL,NULL)",(link_target,)))
    check("0086 Bewijs koppelt beide beoordelaars",val("SELECT count(*) FROM qualification_issue WHERE qualification_id=%s AND requested_by=%s AND approved_by=%s",(qual_id,link_manager,qual_manager))==1)
    faalt("0086 Overlap geweigerd",issue_sql,issue_args,"Overlappende")
    revoke_q="SELECT qualification_revoke_confirmed(%s,%s,'Fictieve intrekking',%s)"
    faalt("0086 Geen zelfintrekking",revoke_q,(qual_id,link_target,'demo-test'),"Onafhankelijke")
    check("0086 Verkeerd wachtwoord trekt niet in",val(revoke_q,(qual_id,link_manager,'onjuist'))=='denied')
    check("0086 Intrekking slaagt",val(revoke_q,(qual_id,link_manager,'demo-test'))=='revoked')
    check("0086 Ingetrokken kwalificatie weigert activiteit",not val("SELECT authorization_permits(%s,'test.qualified.activity',NULL,NULL,NULL)",(link_target,)))
    check("0086 Intrekking bewaart oorspronkelijke kwalificatie",val("SELECT count(*) FROM personnel_qualification q JOIN qualification_revocation r ON r.qualification_id=q.id AND r.revoked_at=q.revoked_at WHERE q.id=%s",(qual_id,))==1)
    faalt("0086 Toekenningsbewijs onveranderlijk","UPDATE qualification_issue SET evidence='x' WHERE qualification_id=%s",(qual_id,),"onveranderlijk")
    faalt("0086 Intrekkingsbewijs onveranderlijk","DELETE FROM qualification_revocation WHERE qualification_id=%s",(qual_id,),"onveranderlijk")

    recovery_target = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-recovery','pending',wachtwoord_hash('demo-test')) RETURNING id")
    recovery_a = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.security.a'")
    recovery_b = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.security.b'")
    check("Hersteldiagnose telt onafhankelijke paren", val("SELECT independent_pairs FROM authorization_recovery_readiness(%s)",(recovery_target,)) >= 2)
    check("Doelaccount uitgesloten bij hersteldiagnose", val("SELECT independent_pairs FROM authorization_recovery_readiness(%s)",(recovery_a,)) < val("SELECT independent_pairs FROM authorization_recovery_readiness(%s)",(recovery_target,)))
    con.execute("SET ROLE mes_app")
    try:
        faalt("Gewone app mag hersteldiagnose niet uitvoeren", "SELECT * FROM authorization_recovery_readiness(%s)",(recovery_target,),"permission denied")
    finally:
        con.execute("RESET ROLE")
    recover = "SELECT authorization_recover_confirmed(%s,%s,%s,'Fictief herstel',%s,%s,'tijdelijk-herstel')"
    faalt("Herstel vereist twee verschillende beoordelaars", recover, (recovery_target,recovery_a,recovery_a,'demo','demo'), "Onafhankelijke")
    faalt("Herstel vereist onafhankelijke doelidentiteit", recover, (recovery_a,recovery_a,recovery_b,'demo','demo'), "Onafhankelijke")
    con.execute("SET ROLE mes_app")
    try:
        faalt("App mag herstel niet uitvoeren", recover, (recovery_target,recovery_a,recovery_b,'demo','demo'), "permission denied")
    finally:
        con.execute("RESET ROLE")
    check("Verkeerde herbevestiging weigert herstel", val(recover,(recovery_target,recovery_a,recovery_b,'demo','onjuist')) == "denied")
    check("Geen herstelrecord bij geweigerde herbevestiging", val("SELECT count(*) FROM authorization_recovery WHERE user_id=%s",(recovery_target,)) == 0)
    before_recovery = val("SELECT session_version FROM gebruiker WHERE id=%s",(recovery_target,))
    check("Onafhankelijk herbevestigd herstel slaagt", val(recover,(recovery_target,recovery_a,recovery_b,'demo','demo')) == "recovered")
    check("Herstel trekt sessiegeneratie in", val("SELECT session_version FROM gebruiker WHERE id=%s",(recovery_target,)) == before_recovery+1)
    check("Oude generatie kan wachtwoord niet wijzigen", val("SELECT status FROM change_password_session(%s,%s,'tijdelijk-herstel','persoonlijk-test')",(recovery_target,before_recovery)) == "stale")
    con.execute("SET ROLE mes_app")
    try:
        faalt("Applicatie mag generatie niet terugzetten", "UPDATE gebruiker SET session_version=1 WHERE id=%s",(recovery_target,),"permission denied")
    finally:
        con.execute("RESET ROLE")
    check("Herstel vereist persoonlijk wachtwoord kiezen", val("SELECT wachtwoord_wijzigen FROM gebruiker WHERE id=%s",(recovery_target,)))
    check("Herstelrecord koppelt exacte identiteit en beoordelaars", val("SELECT count(*) FROM authorization_recovery WHERE user_id=%s AND requested_by=%s AND approved_by=%s",(recovery_target,recovery_a,recovery_b)) == 1)
    faalt("Herstelrecord onveranderlijk", "UPDATE authorization_recovery SET reason='gewijzigd' WHERE user_id=%s",(recovery_target,),"onveranderlijk")
    # Ook een nog niet geldige grant beschermt de identiteit.
    future_user = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('test-future','pending',wachtwoord_hash('demo-test')) RETURNING id")
    con.execute("INSERT INTO authorization_grant(user_id,role_code,valid_from) VALUES (%s,'operator',now()+interval '1 day')", (future_user,))
    con.execute("SET ROLE mes_app")
    try:
        faalt("Toekomstige grant beschermt wachtwoord", "UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash('nieuw-test') WHERE id=%s", (future_user,), "Kritisch account")
        generation = val("SELECT session_version FROM gebruiker WHERE id=%s", (future_user,))
        check("Eigen bevestigde wachtwoordwijziging blijft mogelijk", val("SELECT status FROM execution_session_change_password(%s,%s,'demo-test','persoonlijk-test')", (future_user,generation)) == "changed")
    finally:
        con.execute("RESET ROLE")
    temporary_target = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash,wachtwoord_wijzigen) VALUES ('test-temp-grant','pending',wachtwoord_hash('demo-test'),true) RETURNING id")
    temporary_request = val(submit, (sec_a,temporary_target))
    faalt("Geen grant bij tijdelijk wachtwoord", decide, (sec_b,temporary_request), "Ongeldig persoonlijk doelaccount")
    confirm_req = val(submit, (sec_a,target))
    check("Onjuist wachtwoord verleent geen bevoegdheid",
          val("SELECT status FROM authorization_decide_confirmed(%s,%s,true,'Test','onjuist')", (sec_b,confirm_req)) == "denied")
    check("Mislukte herbevestiging heeft geen besluit",
          val("SELECT count(*) FROM authorization_decision WHERE request_id=%s", (confirm_req,)) == 0)
    check("Persoonlijke herbevestiging beslist exacte aanvraag",
          val("SELECT status FROM authorization_decide_confirmed(%s,%s,true,'Test','demo')", (sec_b,confirm_req)) == "decided")
    check("Bevestigd besluit bewaard", val("SELECT count(*) FROM authorization_decision WHERE request_id=%s AND decided_by=%s", (confirm_req,sec_b)) == 1)
    con.execute("INSERT INTO authorization_role_permission VALUES ('test_security','authorization.revoke')")
    revoke = "SELECT authorization_revoke_confirmed(%s,%s,'Testintrekking',%s)"
    faalt("Onbevoegde intrekking geweigerd", revoke, (target,grant,"demo"), "Geen bevoegdheid")
    check("Verkeerd wachtwoord trekt geen grant in", val(revoke,(sec_b,grant,"onjuist")) == "denied")
    check("Grant nog geldig na mislukte herbevestiging", val("SELECT revoked_at FROM authorization_grant WHERE id=%s",(grant,)) is None)
    con.execute("SET ROLE mes_app")
    try:
        faalt("App mag intrekking niet rechtstreeks uitvoeren", revoke,(sec_b,grant,"demo"),"permission denied")
    finally:
        con.execute("RESET ROLE")
    check("Bevestigde intrekking slaagt", val(revoke,(sec_b,grant,"demo")) == "revoked")
    check("Intrekking behoudt grant en auditspoor", val("SELECT count(*) FROM authorization_revocation r JOIN authorization_grant g ON g.id=r.grant_id AND g.revoked_at=r.revoked_at WHERE r.grant_id=%s AND r.revoked_by=%s",(grant,sec_b)) == 1)
    faalt("Dubbele intrekking geweigerd",revoke,(sec_b,grant,"demo"),"al ingetrokken")
    faalt("Besluit kan niet worden gewijzigd","UPDATE authorization_decision SET reason='gewijzigd' WHERE request_id=%s",(req,),"onveranderlijk")
    faalt("Aanvraag kan niet worden verwijderd","DELETE FROM authorization_request WHERE id=%s",(req,),"onveranderlijk")
    faalt("Intrekking kan niet worden gewijzigd","UPDATE authorization_revocation SET reason='gewijzigd' WHERE grant_id=%s",(grant,),"onveranderlijk")
    # Ruim testgrants niet op: trek ze in zodat bestaande regressies niet door
    # fictieve security-rechten worden beïnvloed en het testspoor bewaard blijft.
    con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE role_code='test_security'")


    # W46-12-A / 0245 (D147): regelkaarten per doel van de meting.
    print("\nRegelkaarten per doel van de meting")
    spc = """SELECT string_agg(rp.role_code||':'||rp.permission_code, ',' ORDER BY rp.role_code, rp.permission_code)
               FROM authorization_role_permission rp WHERE rp.permission_code LIKE 'spc.%%'"""
    check("W46-12-A negen leesrechten, elk in het domein van de rol",
          val("SELECT count(*) FROM authorization_permission WHERE code LIKE 'spc.%%'") == 9 and
          val("""SELECT count(*) FROM authorization_role_permission rp JOIN authorization_role r ON r.code=rp.role_code
                 JOIN authorization_permission p ON p.code=rp.permission_code
                 WHERE p.code LIKE 'spc.%%' AND p.domain<>r.domain""") == 0)
    check("W46-12-A rollen: onderhoud alleen proces; operator, planner, systeem, beveiliging en wandscherm niets",
          val(spc) == ",".join([
              "analyst_management:spc.process.read.analysis", "analyst_management:spc.product.read.analysis",
              "engineering_approver:spc.process.read.engineering", "engineering_approver:spc.product.read.engineering",
              "maintenance_technician:spc.process.read.maintenance",
              "manufacturing_manager:spc.process.read.operations", "manufacturing_manager:spc.product.read.operations",
              "process_engineer:spc.process.read.engineering", "process_engineer:spc.product.read.engineering",
              "quality_approver:spc.process.read.quality", "quality_approver:spc.product.read.quality",
              "quality_technician:spc.process.read.quality", "quality_technician:spc.product.read.quality",
              "shift_supervisor:spc.process.read.operations", "shift_supervisor:spc.product.read.operations"]))
    def spc_mag(naam, doel, product=None):
        return val("""SELECT spc_read_allowed((SELECT id FROM gebruiker WHERE gebruikersnaam=%s), %s,
                      (SELECT id FROM product WHERE code=%s))""", (naam, doel, product))
    for naam in ("mes.engineer", "mes.quality", "mes.manager", "mes.supervisor", "mes.analyst"):
        if val("SELECT count(*) FROM gebruiker WHERE gebruikersnaam=%s", (naam,)):
            check(f"W46-12-A {naam} leest proces- en productregelkaarten", spc_mag(naam, "process") and spc_mag(naam, "product"))
    for naam in ("mes.operator", "mes.planner", "mes.system", "mes.security.a", "mes.display"):
        if val("SELECT count(*) FROM gebruiker WHERE gebruikersnaam=%s", (naam,)):
            check(f"W46-12-A {naam} leest geen regelkaarten", not spc_mag(naam, "process") and not spc_mag(naam, "product"))
    if val("SELECT count(*) FROM gebruiker WHERE gebruikersnaam='mes.maintenance'"):
        check("W46-12-A onderhoud leest alleen procesregelkaarten",
              spc_mag("mes.maintenance", "process") and not spc_mag("mes.maintenance", "product"))
    check("W46-12-A onbekend doel geweigerd", not spc_mag("mes.engineer", "anders"))
    # Wie meet kan later wijzigen (de testopzet zet velden terug op Productie); het doel blijft dan staan.
    check("W46-12-A indeling: keuringsvelden en vochtgehalte zijn productmetingen, gewone procesvelden procesmetingen",
          val("""SELECT count(*) FROM veld v JOIN processtap s ON s.id=v.processtap_id
                 WHERE s.soort='keuring' AND v.measurement_purpose<>'product'""") == 0
          and val("SELECT measurement_purpose FROM veld WHERE code='S18.3'") == "product"
          and val("SELECT measurement_purpose FROM veld WHERE code='S1.1'") == "process")
    with con.transaction(force_rollback=True):
        nieuw = [val("""INSERT INTO veld(processtap_id,code,naam,soort,volgnummer,gemeten_door)
                        SELECT s.id,%s,'Fictief','overig',%s,%s FROM processtap s WHERE s.code=%s RETURNING measurement_purpose""", (c, n, d, st))
                 for c, n, d, st in (("W46-TK", 97, "kwaliteit", "TK1"), ("W46-PS", 97, "productie", "PS1"), ("W46-KW", 96, "kwaliteit", "PS1"))]
        expliciet = val("""INSERT INTO veld(processtap_id,code,naam,soort,volgnummer,gemeten_door,measurement_purpose)
                           SELECT id,'W46-EX','Fictief','overig',98,'productie','product' FROM processtap WHERE code='PS1' RETURNING measurement_purpose""")
    check("W46-12-A nieuw veld volgt de regel (keuring of Kwaliteit = product), een gekozen product blijft",
          nieuw == ["product", "process", "product"] and expliciet == "product", str(nieuw))
    faalt("W46-12-A doel alleen proces of product", "UPDATE veld SET measurement_purpose='anders' WHERE code=(SELECT min(code) FROM veld)",
          bevat="check")
    con.execute("SET ROLE mes_app")
    try:
        check("W46-12-A app mag de leescontrole aanroepen", spc_mag("mes.engineer", "process") is not None)
    finally:
        con.execute("RESET ROLE")
