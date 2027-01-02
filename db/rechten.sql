-- Rechten voor de applicatie (versie 0.6.0).
-- De applicatie logt in als mes_app: gegevens lezen en invoeren mag, de structuur
-- van de database wijzigen niet. Migraties, back-ups en herstel draaien als beheerder.
-- Dit bestand kan steeds opnieuw worden uitgevoerd (tools/migreer.mjs doet dat na elke migratie).
-- Het wachtwoord zet IT apart:  ALTER ROLE mes_app PASSWORD '...';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mes_app') THEN
    CREATE ROLE mes_app LOGIN;
  END IF;
  EXECUTE format('GRANT CONNECT ON DATABASE %I TO mes_app', current_database());
END $$;

-- D100: weiger afwijkende technische rollen vóór het opnieuw toekennen van ACLs.
-- Alleen de historische batchgui_app -> mes_app relatie is toegestaan.
-- Wijzig geen onbekende rollidmaatschappen of beheerdersinstellingen automatisch.
DO $$
DECLARE v_bad text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=92) THEN
   SELECT string_agg(r.rolname::text, ', ' ORDER BY r.rolname) INTO v_bad
   FROM pg_catalog.pg_roles r
   WHERE r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
     AND (r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls
       OR (r.rolname='mes_security_channel' AND r.rolcanlogin)
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_roles parent
         WHERE parent.oid<>r.oid
           AND NOT (r.rolname='batchgui_app' AND parent.rolname='mes_app')
           AND pg_catalog.pg_has_role(r.oid,parent.oid,'MEMBER')
       )
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_auth_members m
         WHERE m.member=r.oid AND m.admin_option
       ));
   IF v_bad IS NOT NULL THEN
     RAISE EXCEPTION 'Onveilige technische MES-databaserol: %',v_bad;
   END IF;
 END IF;
END $$;

-- D100: herstel de expliciete ACL vanaf een schoon uitgangspunt, ook bij upgrades.
-- Tabel-REVOKE alleen verwijdert niet alle afzonderlijke kolomgrants.
-- CASCADE trekt ook rechten in die via een oude grant-optie zijn doorgegeven.
DO $$
DECLARE login text; grantee text; c record;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=92) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app','mes_security_channel'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee:=CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE ALL PRIVILEGES ON SCHEMA fabriek FROM %s CASCADE',grantee);
       EXECUTE format('REVOKE ALL PRIVILEGES ON ALL ROUTINES IN SCHEMA fabriek FROM %s CASCADE',grantee);
       EXECUTE format('REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA fabriek FROM %s CASCADE',grantee);
       FOR c IN SELECT cl.relname,a.attname FROM pg_attribute a
         JOIN pg_class cl ON cl.oid=a.attrelid JOIN pg_namespace n ON n.oid=cl.relnamespace
         WHERE n.nspname='fabriek' AND cl.relkind IN ('r','p','v','m','f')
           AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
       LOOP
         EXECUTE format('REVOKE ALL PRIVILEGES (%I) ON fabriek.%I FROM %s CASCADE',c.attname,c.relname,grantee);
       END LOOP;
     END IF;
   END LOOP;
 END IF;
END $$;

GRANT USAGE ON SCHEMA fabriek TO mes_app;

-- Lezen en invoeren op alle tabellen en views; nooit tabellen leegmaken of wijzigen.
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA fabriek TO mes_app;
-- Verwijderen alleen waar de regels dat toestaan: de stapkoppeling van een pc.
REVOKE DELETE ON ALL TABLES IN SCHEMA fabriek FROM mes_app;
GRANT DELETE ON fabriek.pc_stap TO mes_app;
-- Planning mag de planner herschikken: de dagplanning per stap en de batches in een open lotvoorstel.
-- (Voorwaardelijk: een teruggezette oudere back-up heeft deze tabellen nog niet tot migreer.mjs draait.)
DO $$
BEGIN
  IF to_regclass('fabriek.stapplanning') IS NOT NULL THEN
    GRANT DELETE ON fabriek.stapplanning, fabriek.lot_voorstel_batch TO mes_app;
  END IF;
END $$;
-- Een route vervangen (sinds 0.28.0) en grenzen per product weghalen (sinds 0.29.0).
DO $$
BEGIN
  IF to_regclass('fabriek.product_stap') IS NOT NULL THEN
    GRANT DELETE ON fabriek.product_stap TO mes_app;
  END IF;
  IF to_regclass('fabriek.veld_product') IS NOT NULL THEN
    GRANT DELETE ON fabriek.veld_product TO mes_app;   -- terug naar de grenzen van het veld (sinds 0.29.0)
  END IF;
  IF to_regclass('fabriek.capaciteit_stap') IS NOT NULL THEN
    GRANT DELETE ON fabriek.capaciteit_stap TO mes_app;   -- capaciteit per stap weghalen (sinds 0.30.0)
  END IF;
  IF to_regclass('fabriek.specificatie') IS NOT NULL THEN
    -- Een concept-specificatie weggooien en regels uit een concept halen (sinds 0.51.0, #80); de database
    -- weigert dat voor een vastgestelde specificatie.
    GRANT DELETE ON fabriek.specificatie, fabriek.specificatie_regel TO mes_app;
  END IF;
END $$;
-- Inlogpogingen alleen vastleggen, niet wijzigen.
DO $$
BEGIN
  IF to_regclass('fabriek.inlogpoging') IS NOT NULL THEN
    REVOKE UPDATE ON fabriek.inlogpoging FROM mes_app;
  END IF;
END $$;
-- Het onderhoudslogboek en de schemaversie zijn alleen te lezen.
REVOKE INSERT, UPDATE ON fabriek.onderhoud_log, fabriek.schema_versie FROM mes_app;

GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA fabriek TO mes_app;
-- Oudere back-ups behouden hun bestaande interface tot de migratie.
-- Vanaf 0076 expliciete signatures, geen automatische overloads.
DO $$
DECLARE sig text; f regprocedure;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=76) THEN
   GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA fabriek TO mes_app;
 ELSE
   REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA fabriek FROM PUBLIC,mes_app;
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='batchgui_app') THEN
     REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA fabriek FROM batchgui_app;
   END IF;
   FOREACH sig IN ARRAY ARRAY[
     'apparaat_moment(timestamptz)',
     'authorization_permits(uuid,text,text,uuid,text)',
     'authorization_read_execution(uuid,uuid)',
     'authorization_read_lot(uuid,uuid)',
     'batch_klaar_voor_lot(uuid)',
     'batch_stap_gedaan(uuid,uuid)',
     'bereken_markering(numeric,numeric,numeric,numeric,numeric,text)',
     'bewaar_lot_voorstel(uuid,uuid[],text,uuid)',
     'capaciteit_afwijking_voor(uuid,uuid,date)',
     'capaciteit_stap_op(uuid,uuid,date)',
     'capaciteit_stap_voor(uuid,uuid)',
     'controleer_lot_voorstel(uuid)',
     'controleer_route(uuid)',
     'demo_account_names(text[])',
     'execution_batch_hold(uuid,text)',
     'execution_bind_transaction(text,uuid)',
     'execution_cancel_planned_batch(text,text)',
     'execution_create_legacy_batch(uuid,text,uuid)',
     'execution_create_lot(text,uuid[],uuid,uuid,uuid,uuid,text)',
     'execution_paper_entry(text,text,text[],uuid,uuid,timestamptz,timestamptz,text,jsonb,jsonb)',
     'start_block_report_create(text,text,text,text,uuid)',
     'paper_fallback_create(uuid,text)',
     'start_block_overview(integer)',
     'recipe_scaling_trial(uuid,uuid,numeric)',
     'spc_read_allowed(uuid,text,uuid)',
     'control_recipe_registration_materials(uuid)',
     'lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid)',
     'lot_contract_progress(uuid)',
     'lot_registration_is_last(uuid)',
     'recipe_set_lot_formation(uuid,integer,uuid)',
     'recipe_set_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text)',
     'recipe_set_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text)',
     'execution_plan_legacy_batches(int,date,uuid,text)',
     'execution_resolve_conflict(uuid,text,text)',
     'execution_session_actor(text)',
     'execution_session_change_password(uuid,bigint,text,text)',
     'execution_session_login(text,text,text)',
     'execution_step_complete(uuid,uuid,uuid)',
     'execution_step_rework(uuid,text,text,uuid,uuid,uuid)',
     'execution_step_start(text,uuid,uuid,uuid,uuid,uuid)',
     'execution_transaction_actor()',
     'fabriekstijdzone()',
     'gewicht_per_item(uuid,uuid)',
     'grenzen_van(uuid,uuid)',
     'handel_terugmelding_af(uuid,uuid,text)',
     'heeft_apparaat_moment()',
     'in_route(uuid,uuid)',
     'leg_grondstofconflict_vast(uuid,uuid,text,numeric,uuid,uuid,uuid)',
     'leg_invoerconflict_vast(uuid,uuid,numeric,numeric,uuid,uuid,uuid)',
     'leg_weigering_vast(uuid,uuid,uuid,text,int,text,text,text)',
     'lot_product(uuid)',
     'lot_execution_route(uuid)',
     'lot_execution_previous(uuid,uuid)',
     'mag_invoeren_namens(uuid,uuid,uuid)',
     'meld_iets(uuid,uuid,uuid,uuid,text,text,text)',
     'nieuwe_specificatie(uuid,uuid,uuid)',
     'operator_van_account(uuid)',
     'plan_stand(uuid)',
     'planning_vorige_stap(uuid,uuid,uuid,date)',
     'ploeg_van(timestamptz)',
     'ploegen_in_dienst(date,text)',
     'productie_uren_per_dag()',
     'quality_decision_confirmed(uuid,bigint,text,uuid,text,text,text,text)',
     'rework_cancel_confirmed(uuid,bigint,uuid,text,text)',
     'rework_order_confirmed(uuid,bigint,text,text,text,uuid,text)',
     'rework_application_choices(text)',
     'occurrence_rework_order_confirmed(text,text,uuid,uuid,uuid,text,uuid,text)',
     'rooster_op(date)',
     'route(uuid)',
     'route_eerste(uuid,text)',
     'route_laatste(uuid,text)',
     'route_vorige(uuid,uuid)',
     'stap_belasting(uuid,date)',
     'stap_meet_kwaliteit(uuid)',
     'stel_specificatie_vast(uuid,uuid)',
     'wachtwoord_hash(text)',
     'werkvoorraad(text)',
     'zet_route(uuid,text[])'
   ] LOOP
     f:=to_regprocedure('fabriek.'||sig);
     IF f IS NULL THEN RAISE EXCEPTION 'Ontbrekende applicatiefunctie: %',sig; END IF;
     EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO mes_app',f);
   END LOOP;
 END IF;
END $$;

-- Tijdelijke compatibiliteit voor bestaande installaties: dezelfde beperkte rechten,
-- zonder wachtwoorden te wijzigen of een oude login automatisch uit te schakelen.
-- De oude login krijgt de rechten van mes_app via lidmaatschap; vanaf 0092
-- worden historische directe objectgrants vooraf ingetrokken.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'batchgui_app') THEN
    GRANT mes_app TO batchgui_app;
  END IF;
END $$;

-- Startblokkades en uitwijk naar papier (#157): alleen aanvullen via de functies, nooit direct.
DO $$
DECLARE t text; login text;
BEGIN
  FOREACH t IN ARRAY ARRAY['start_block_report','paper_fallback'] LOOP
    IF to_regclass('fabriek.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.%I FROM PUBLIC', t);
      FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = login) THEN
          EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.%I FROM %I', t, login);
        END IF;
      END LOOP;
    END IF;
  END LOOP;
END $$;

-- Autorisaties en kwalificaties: geen directe wijzigingen door de applicatie.
DO $$
DECLARE t text; login text;
BEGIN
  FOREACH t IN ARRAY ARRAY['authorization_role', 'authorization_permission', 'authorization_role_permission', 'authorization_grant', 'qualification', 'personnel_qualification', 'activity_qualification', 'authorization_legacy_snapshot', 'authorization_request', 'authorization_decision', 'authorization_revocation', 'authorization_bootstrap','authorization_recovery','authorization_channel_identity','authorization_channel_identity_revocation'] LOOP
    IF to_regclass('fabriek.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.%I FROM PUBLIC', t);
      FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = login) THEN
          EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.%I FROM %I', t, login);
        END IF;
      END LOOP;
    END IF;
  END LOOP;
END $$;

-- De onafhankelijke aanvraag- en besluitprocedures blijven eigenaar-only totdat
-- de persoonlijke herbevestiging en het beveiligde beheerkanaal zijn geaccepteerd.
DO $$
DECLARE login text; f record;
BEGIN
  FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
           WHERE n.nspname='fabriek' AND p.proname IN ('authorization_submit','authorization_decide','authorization_decide_confirmed','authorization_protect_identity','authorization_revoke_confirmed','authorization_audit_immutable','authorization_guard_legacy_role','authorization_bootstrap_empty','authorization_recover_confirmed','authorization_session_version','authorization_recovery_readiness','authorization_personnel_identity_guard','authorization_channel_submit','authorization_channel_decide','authorization_channel_revoke','authorization_channel_actor','authorization_channel_requests','authorization_channel_grants','authorization_channel_role_safe','authorization_channel_bind','authorization_channel_unbind','quality_legacy_decision_guard','beslis_keuring','quality_rework_hold_guard','maak_herbewerking','trek_herbewerking_in','koppel_herbewerking','rework_history_guard','rework_order_permission','execution_session_cleanup','login_with_session','change_password_session','execution_registration_identity_guard','execution_measurement_identity_guard','execution_conflict_insert_guard','los_invoerconflict_op','lever_stap_na','execution_paper_metadata_guard','execution_object_status_guard','start_geplande_batch','werk_lotstatus_bij','maak_lot','plan_batches','execution_batch_metadata_guard','execution_step_permission','start_stap','rond_stap_af','start_herbewerking','inloggen','change_password_confirmed') LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC', f.sig);
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
        EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM %I', f.sig, login);
      END IF;
    END LOOP;
  END LOOP;
END $$;

-- Geen directe toegang tot wachtwoordhashes. Tabelbrede SELECT moet eerst weg;
-- PostgreSQL combineert tabel- en kolomgrants. Geldt ook voor oude login.
DO $$
DECLARE login text;
BEGIN
  IF to_regprocedure('fabriek.demo_account_names(text[])') IS NOT NULL THEN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
        EXECUTE format('REVOKE SELECT ON fabriek.gebruiker FROM %I', login);
        EXECUTE format('REVOKE SELECT (wachtwoord_hash) ON fabriek.gebruiker FROM %I', login);
        EXECUTE format('GRANT SELECT (id,gebruikersnaam,rol,actief,gedeeld,wachtwoord_wijzigen) ON fabriek.gebruiker TO %I', login);
      END IF;
    END LOOP;
    REVOKE SELECT ON fabriek.gebruiker FROM PUBLIC;
    REVOKE SELECT (wachtwoord_hash) ON fabriek.gebruiker FROM PUBLIC;
  END IF;
END $$;

-- D94/D99: alleen de afgeschermde authenticatiefunctie mag inlogpogingen
-- toevoegen. Werkstationbinding mag een blokkade niet kunnen opheffen.
DO $$
DECLARE login text;
BEGIN
  IF to_regprocedure('fabriek.demo_account_names(text[])') IS NOT NULL THEN
    REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.inlogpoging FROM PUBLIC;
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
        EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.inlogpoging FROM %I',login);
      END IF;
    END LOOP;
  END IF;
END $$;

-- Alleen de begrensde authenticatie-interface is beschikbaar voor applicatielogins.
DO $$
DECLARE login text; f record;
BEGIN
  IF to_regprocedure('fabriek.change_password_confirmed(uuid,text,text)') IS NOT NULL THEN
    FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='fabriek' AND p.proname IN ('controleer_login','wijzig_eigen_wachtwoord') LOOP
      EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC',f.sig);
      FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
          EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM %I',f.sig,login);
        END IF;
      END LOOP;
    END LOOP;
  END IF;
END $$;

-- Sessiegeneratie leesbaar, nooit rechtstreeks wijzigbaar. Oudere schemas blijven ondersteund.
DO $$
DECLARE login text;
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='fabriek' AND table_name='gebruiker' AND column_name='session_version') THEN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
      IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
        EXECUTE format('REVOKE UPDATE, INSERT ON fabriek.gebruiker FROM %s', CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
        EXECUTE format('REVOKE UPDATE (session_version), INSERT (session_version) ON fabriek.gebruiker FROM %s', CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
        IF login<>'PUBLIC' THEN
          EXECUTE format('GRANT SELECT (session_version), UPDATE (gebruikersnaam,rol,actief,gedeeld,wachtwoord_hash,wachtwoord_wijzigen), INSERT (gebruikersnaam,rol,actief,gedeeld,wachtwoord_hash,wachtwoord_wijzigen) ON fabriek.gebruiker TO %I',login);
        END IF;
      END IF;
    END LOOP;
  END IF;
END $$;

-- Geen directe wijzigingen aan de koppeling tussen persoon en account.
DO $$
DECLARE login text;
BEGIN
  IF to_regprocedure('fabriek.authorization_personnel_identity_guard()') IS NOT NULL THEN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
      IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
        EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.operator FROM %s', CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
        EXECUTE format('REVOKE INSERT (gebruiker_id,id), UPDATE (gebruiker_id,id) ON fabriek.operator FROM %s', CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
        IF login<>'PUBLIC' THEN
          EXECUTE format('GRANT INSERT (naam,actief,ploeg_id), UPDATE (naam,actief,ploeg_id) ON fabriek.operator TO %I',login);
        END IF;
      END IF;
    END LOOP;
  END IF;
END $$;

-- Bindingen zijn niet zichtbaar voor gewone applicatieaccounts.
DO $$
DECLARE login text;
BEGIN
 IF to_regclass('fabriek.authorization_channel_identity') IS NOT NULL THEN
   REVOKE ALL ON fabriek.authorization_channel_identity FROM PUBLIC;
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','mes_security_channel'] LOOP
     IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE ALL ON fabriek.authorization_channel_identity FROM %I',login);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regclass('fabriek.authorization_channel_identity_revocation') IS NOT NULL THEN
   REVOKE ALL ON fabriek.authorization_channel_identity_revocation FROM PUBLIC;
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','mes_security_channel'] LOOP
     IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE ALL ON fabriek.authorization_channel_identity_revocation FROM %I',login);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.quality_legacy_decision_guard()') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE UPDATE, DELETE, TRUNCATE ON fabriek.keuring, fabriek.batch_besluit FROM %s', CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.rework_history_guard()') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.herbewerking FROM %s',CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

-- Sessiebewijzen en hun hashes zijn geen leesbare applicatiegegevens.
DO $$
DECLARE login text;
BEGIN
 IF to_regclass('fabriek.execution_session') IS NOT NULL THEN
   REVOKE ALL ON fabriek.execution_session FROM PUBLIC;
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','mes_security_channel'] LOOP
     IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE ALL ON fabriek.execution_session FROM %I',login);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.execution_resolve_conflict(uuid,text,text)') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE UPDATE, DELETE, TRUNCATE ON fabriek.invoerconflict FROM %s',CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.execution_batch_hold(uuid,text)') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE INSERT ON fabriek.batch_besluit, fabriek.lot FROM %s',CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.execution_create_legacy_batch(uuid,text,uuid)') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE INSERT ON fabriek.batch FROM %s',CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
DECLARE login text;
BEGIN
 IF to_regprocedure('fabriek.execution_step_complete(uuid,uuid,uuid)') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app','PUBLIC'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON fabriek.stapregistratie FROM %s',CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END);
     END IF;
   END LOOP;
 END IF;
END $$;

-- Vanaf 0077: verwijder de tijdelijke algemene tabelschrijfrechten en
-- herstel alleen expliciet benodigde legacy-writes. Kolomgrants voor
-- gebruiker/operator blijven afzonderlijk begrensd zoals hierboven.
DO $$
DECLARE login text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=77) THEN
   REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON ALL TABLES IN SCHEMA fabriek FROM PUBLIC,mes_app;
   IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='batchgui_app') THEN
     REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON ALL TABLES IN SCHEMA fabriek FROM batchgui_app;
   END IF;
   GRANT INSERT ON fabriek.veld, fabriek.veld_product, fabriek.grondstof, fabriek.stap_grondstof, fabriek.pc, fabriek.pc_stap, fabriek.product, fabriek.stapplanning, fabriek.capaciteit_afwijking, fabriek.capaciteit_stap, fabriek.lot_voorstel, fabriek.lot_voorstel_batch, fabriek.waarde, fabriek.grondstof_gebruik, fabriek.invoerconflict, fabriek.specificatie, fabriek.specificatie_regel, fabriek.stilstand, fabriek.stilstand_oorzaak, fabriek.melding_gelezen, fabriek.overdracht, fabriek.rooster, fabriek.rooster_ploeg, fabriek.certificaat, fabriek.instelling, fabriek.terugmelding, fabriek.geweigerde_invoer, fabriek.product_stap, fabriek.config_log, fabriek.melding TO mes_app;
   GRANT UPDATE ON fabriek.veld, fabriek.veld_product, fabriek.processtap, fabriek.grondstof, fabriek.stap_grondstof, fabriek.pc, fabriek.product, fabriek.batch, fabriek.capaciteit_afwijking, fabriek.capaciteit_stap, fabriek.lot_voorstel, fabriek.specificatie, fabriek.specificatie_regel, fabriek.stilstand, fabriek.stilstand_oorzaak, fabriek.ploeg, fabriek.rooster, fabriek.rooster_ploeg, fabriek.instelling, fabriek.terugmelding TO mes_app;
   -- REVOKE op tabelniveau trekt ook kolomrechten in. Herstel uitsluitend
   -- de eerder begrensde account- en personeelsinterface, niet tabelbrede writes.
   GRANT INSERT (gebruikersnaam,rol,actief,gedeeld,wachtwoord_hash,wachtwoord_wijzigen),
         UPDATE (gebruikersnaam,rol,actief,gedeeld,wachtwoord_hash,wachtwoord_wijzigen) ON fabriek.gebruiker TO mes_app;
   GRANT INSERT (naam,actief,ploeg_id), UPDATE (naam,actief,ploeg_id) ON fabriek.operator TO mes_app;
   GRANT DELETE ON fabriek.pc_stap, fabriek.stapplanning, fabriek.lot_voorstel_batch, fabriek.product_stap, fabriek.veld_product, fabriek.capaciteit_stap, fabriek.specificatie, fabriek.specificatie_regel TO mes_app;
 END IF;
END $$;

-- Vanaf 0078: expliciete tijdelijke leesinterface. Geen automatische toegang tot nieuwe tabellen.
-- Bestaande operationele leesrechten blijven voorlopig behouden; productscope volgt via de API.
DO $$
DECLARE login text; c record; grantee text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=78) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE SELECT ON ALL TABLES IN SCHEMA fabriek FROM %s',grantee);
       FOR c IN SELECT cl.relname, a.attname FROM pg_class cl
         JOIN pg_namespace n ON n.oid=cl.relnamespace
         JOIN pg_attribute a ON a.attrelid=cl.oid
         WHERE n.nspname='fabriek' AND cl.relkind IN ('r','p','v','m','f')
           AND a.attnum>0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
       LOOP
         EXECUTE format('REVOKE SELECT (%I) ON fabriek.%I FROM %s',c.attname,c.relname,grantee);
       END LOOP;
     END IF;
   END LOOP;
   GRANT SELECT ON fabriek.operator, fabriek.pc, fabriek.processtap, fabriek.pc_stap, fabriek.veld, fabriek.config_log, fabriek.lot, fabriek.product, fabriek.product_stap, fabriek.batch, fabriek.batch_besluit, fabriek.veld_product, fabriek.specificatie, fabriek.specificatie_regel, fabriek.stapregistratie, fabriek.herbewerking, fabriek.keuring, fabriek.route_grenzen, fabriek.waarde, fabriek.waarde_actueel, fabriek.lotpaspoort, fabriek.lot_voorstel, fabriek.lot_voorstel_batch, fabriek.stapplanning, fabriek.grondstof, fabriek.stap_grondstof, fabriek.grondstof_gebruik, fabriek.grondstof_gebruik_actueel, fabriek.ploeg, fabriek.rooster, fabriek.rooster_ploeg, fabriek.overdracht, fabriek.melding, fabriek.melding_gelezen, fabriek.stilstand_oorzaak, fabriek.stilstand, fabriek.capaciteit_stap, fabriek.capaciteit_route, fabriek.capaciteit_afwijking, fabriek.instelling, fabriek.certificaat, fabriek.inlogpoging, fabriek.herbewerking_stand, fabriek.schema_versie, fabriek.onderhoud_log, fabriek.terugmelding, fabriek.geweigerde_invoer, fabriek.invoerconflict, fabriek.authorization_role, fabriek.authorization_permission, fabriek.authorization_role_permission, fabriek.authorization_grant, fabriek.qualification, fabriek.personnel_qualification, fabriek.activity_qualification, fabriek.authorization_legacy_snapshot, fabriek.authorization_request, fabriek.authorization_decision, fabriek.authorization_revocation, fabriek.authorization_bootstrap, fabriek.authorization_recovery TO mes_app;
   GRANT SELECT (id,gebruikersnaam,rol,actief,gedeeld,wachtwoord_wijzigen,session_version) ON fabriek.gebruiker TO mes_app;
 END IF;
END $$;

-- Vanaf 0079 geen directe auditwrites, ook niet via oude kolomgrants.
DO $$
DECLARE login text; grantee text; c record;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=79) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON fabriek.config_log FROM %s',grantee);
       EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.log_config() FROM %s',grantee);
       FOR c IN SELECT attname FROM pg_attribute WHERE attrelid='fabriek.config_log'::regclass AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL LOOP
         EXECUTE format('REVOKE INSERT (%I), UPDATE (%I) ON fabriek.config_log FROM %s',c.attname,c.attname,grantee);
       END LOOP;
     END IF;
   END LOOP;
 END IF;
END $$;

-- D99/D101: uitgestelde kwaliteits- en pilotinterfaces zijn read-only voor applicatielogins.
-- Eigenaar behoudt historische fixtures en gecontroleerd technisch onderhoud.
DO $$
DECLARE login text; grantee text; t text; c record;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=81) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       FOREACH t IN ARRAY ARRAY['specificatie','specificatie_regel','certificaat','instelling','terugmelding'] LOOP
         EXECUTE format('REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON fabriek.%I FROM %s',t,grantee);
         FOR c IN SELECT attname FROM pg_attribute WHERE attrelid=to_regclass('fabriek.'||t)
             AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL LOOP
           EXECUTE format('REVOKE INSERT (%I), UPDATE (%I) ON fabriek.%I FROM %s',c.attname,c.attname,t,grantee);
         END LOOP;
       END LOOP;
       EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.nieuwe_specificatie(uuid,uuid,uuid), fabriek.stel_specificatie_vast(uuid,uuid), fabriek.meld_iets(uuid,uuid,uuid,uuid,text,text,text), fabriek.handel_terugmelding_af(uuid,uuid,text) FROM %s',grantee);
     END IF;
   END LOOP;
 END IF;
END $$;

-- D101/0082: alleen vaste eventtriggers schrijven meldingen; leesregistratie
-- blijft INSERT-only met persoonlijk bewijs en actuele ontvangersbevoegdheid.
DO $$
DECLARE login text; grantee text; c record;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=82) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON fabriek.melding FROM %s',grantee);
       EXECUTE format('REVOKE UPDATE,DELETE,TRUNCATE ON fabriek.melding_gelezen FROM %s',grantee);
       FOR c IN SELECT attrelid::regclass AS tabel,attname FROM pg_attribute
         WHERE attrelid IN ('fabriek.melding'::regclass,'fabriek.melding_gelezen'::regclass)
           AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL LOOP
         EXECUTE format('REVOKE UPDATE (%I) ON %s FROM %s',c.attname,c.tabel,grantee);
         IF c.tabel='fabriek.melding'::regclass THEN
           EXECUTE format('REVOKE INSERT (%I) ON %s FROM %s',c.attname,c.tabel,grantee);
         END IF;
       END LOOP;
       EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.notification_read_guard(), fabriek.meld_waarde(), fabriek.meld_besluit(), fabriek.meld_lotvoorstel(), fabriek.meld_stilstand(), fabriek.meld_herbewerking(), fabriek.meld_keuring(), fabriek.meld_invoerconflict() FROM %s',grantee);
       IF login<>'mes_app' THEN
         EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.notification_recipient(uuid,text[]) FROM %s',grantee);
       END IF;
     END IF;
   END LOOP;
   GRANT EXECUTE ON FUNCTION fabriek.notification_recipient(uuid,text[]) TO mes_app;
 END IF;
END $$;

-- 0084: alleen gecontroleerde persoonlijke wrappers wijzigen lotvoorstellen.
DO $$
DECLARE login text; grantee text; t text; c record;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=84) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       FOREACH t IN ARRAY ARRAY['lot_voorstel','lot_voorstel_batch'] LOOP
         EXECUTE format('REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON fabriek.%I FROM %s',t,grantee);
         FOR c IN SELECT attname FROM pg_attribute WHERE attrelid=to_regclass('fabriek.'||t)
             AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL LOOP
           EXECUTE format('REVOKE INSERT (%I), UPDATE (%I) ON fabriek.%I FROM %s',c.attname,c.attname,t,grantee);
         END LOOP;
       END LOOP;
       EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.bewaar_lot_voorstel(uuid,uuid[],text,uuid), fabriek.operations_write_guard(), fabriek.configuration_write_guard() FROM %s',grantee);
       IF login<>'mes_app' AND to_regprocedure('fabriek.planning_cancel_legacy_proposal(int)') IS NOT NULL THEN  -- weg sinds 0298 (D191)
         EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.planning_save_legacy_proposal(uuid,uuid[],text), fabriek.planning_cancel_legacy_proposal(int) FROM %s',grantee);
       END IF;
     END IF;
   END LOOP;
   IF to_regprocedure('fabriek.planning_cancel_legacy_proposal(int)') IS NOT NULL THEN
     GRANT EXECUTE ON FUNCTION fabriek.planning_save_legacy_proposal(uuid,uuid[],text), fabriek.planning_cancel_legacy_proposal(int) TO mes_app;
   END IF;
 END IF;
END $$;

-- 0085: uitsluitend eigenaarprocedure; geen directe app/security-toegang.
DO $$
DECLARE login text; grantee text;
BEGIN
 IF to_regclass('fabriek.authorization_personnel_link') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app','mes_security_channel'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee := CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE ALL ON fabriek.authorization_personnel_link FROM %s',grantee);
       EXECUTE format('REVOKE ALL ON FUNCTION fabriek.authorization_link_personnel_confirmed(uuid,uuid,uuid,uuid,text,text,text) FROM %s',grantee);
     END IF;
   END LOOP;
 END IF;
END $$;

-- 0086: eigenaarprocedures; geen directe audit- of kwalificatiewrites.
DO $$
DECLARE login text; grantee text;
BEGIN
 IF to_regclass('fabriek.qualification_issue') IS NOT NULL THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app','mes_security_channel'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee:=CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE ALL ON fabriek.qualification_issue,fabriek.qualification_revocation FROM %s',grantee);
       EXECUTE format('REVOKE ALL ON FUNCTION fabriek.qualification_is_operations(text),fabriek.qualification_issue_confirmed(uuid,text,timestamptz,timestamptz,uuid,uuid,text,text,text),fabriek.qualification_revoke_confirmed(uuid,uuid,text,text) FROM %s',grantee);
     END IF;
   END LOOP;
 END IF;
END $$;

-- D24/D100: geen directe sequence-interface op het actuele MES-schema.
-- IDENTITY-kolommen genereren hun waarden via INSERT; de enige bigserial
-- (config_log.id) wordt door de eigenaartrigger gevuld. Oudere schemas
-- behouden hun historische interface totdat de migraties toegepast zijn.
DO $$
DECLARE login text; grantee text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=92) THEN
   FOREACH login IN ARRAY ARRAY['PUBLIC','mes_app','batchgui_app','mes_security_channel'] LOOP
     IF login='PUBLIC' OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       grantee:=CASE WHEN login='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(login) END;
       EXECUTE format('REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA fabriek FROM %s CASCADE',grantee);
     END IF;
   END LOOP;
 END IF;
END $$;

-- D100: herbouw uitsluitend het bestaande persoonlijk gebonden securitykanaal.
-- Geen algemene functie-uitvoering of delegatie; oude overloads blijven eigenaar-only.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=92) THEN
   GRANT USAGE ON SCHEMA fabriek TO mes_security_channel;
   GRANT EXECUTE ON FUNCTION
     fabriek.authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
     fabriek.authorization_channel_decide(uuid,boolean,text,text),
     fabriek.authorization_channel_revoke(uuid,text,text),
     fabriek.authorization_channel_requests(),
     fabriek.authorization_channel_grants()
   TO mes_security_channel;
 END IF;
END $$;

-- 0097: uitsluitend de persoonlijk gecontroleerde materiaalinterface.
-- De tabellen en interne autorisatiehelper blijven ontoegankelijk.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=97) THEN
   GRANT EXECUTE ON FUNCTION fabriek.material_create_class(text,text),
     fabriek.material_create_definition(text,text,uuid,text,uuid,uuid),
     fabriek.material_append_version(uuid,integer,text,uuid,text),
     fabriek.material_list() TO mes_app;
 END IF;
END $$;

-- 0098: alleen productgebonden, persoonlijk gecontroleerde MBR-conceptfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=98) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_create(uuid,text,text,text),
     fabriek.recipe_create_next_version(uuid,integer,text,text),fabriek.recipe_list(uuid) TO mes_app;
 END IF;
END $$;

-- 0099: gecontroleerde conceptheaderwijziging; geen directe tabelwrites.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=99) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_update_draft(uuid,integer,text,text) TO mes_app;
 END IF;
END $$;

-- 0101: uitsluitend persoonlijke procedureinterface, interne lock/audit niet toegankelijk.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=101) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_procedure_list(uuid),
     fabriek.recipe_save_element(uuid,integer,uuid,uuid,text,text,text,integer,boolean),
     fabriek.recipe_delete_element(uuid,integer,uuid),fabriek.recipe_add_dependency(uuid,integer,uuid,uuid),
     fabriek.recipe_delete_dependency(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0108: alleen de expliciete persoonlijke parameter-/formulefuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=108) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_content_list(uuid),
     fabriek.recipe_save_parameter(uuid,integer,uuid,uuid,text,text,text,text,text,boolean,text,boolean,uuid),
     fabriek.recipe_delete_parameter(uuid,integer,uuid),
     fabriek.recipe_save_parameter_limit(uuid,integer,uuid,uuid,text,text,numeric,numeric,numeric,text),
     fabriek.recipe_delete_parameter_limit(uuid,integer,uuid),
     fabriek.recipe_save_formula(uuid,integer,uuid,numeric,text,uuid),
     fabriek.recipe_delete_formula(uuid,integer,uuid),
     fabriek.recipe_save_material_requirement(uuid,integer,uuid,uuid,uuid,uuid,text,text,numeric,text,text,uuid),
     fabriek.recipe_delete_material_requirement(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0109: expliciete persoonlijke receptvereisten-/lotregelfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=109) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_requirements_list(uuid),
     fabriek.recipe_save_equipment_requirement(uuid,integer,uuid,uuid,text,text,text,integer,numeric,uuid),
     fabriek.recipe_delete_equipment_requirement(uuid,integer,uuid),
     fabriek.recipe_save_personnel_requirement(uuid,integer,uuid,uuid,text,text,integer),
     fabriek.recipe_delete_personnel_requirement(uuid,integer,uuid),
     fabriek.recipe_save_instruction(uuid,integer,uuid,uuid,text,integer,text,boolean),
     fabriek.recipe_delete_instruction(uuid,integer,uuid),
     fabriek.recipe_save_specification_link(uuid,integer,uuid,uuid,text,text),
     fabriek.recipe_delete_specification_link(uuid,integer,uuid),
     fabriek.recipe_save_lot_rule(uuid,integer,uuid,integer,boolean),
     fabriek.recipe_delete_lot_rule(uuid,integer,uuid),
     fabriek.recipe_save_compatibility_rule(uuid,integer,uuid,uuid,text),
     fabriek.recipe_delete_compatibility_rule(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0110: expliciete persoonlijke catalogusfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=110) THEN
   GRANT EXECUTE ON FUNCTION fabriek.unit_catalog_list(),
     fabriek.unit_catalog_create_dimension(smallint,smallint,smallint,smallint,smallint,smallint,smallint),
     fabriek.unit_catalog_create_kind(uuid,text,text,text),
     fabriek.unit_catalog_create_unit(uuid,text,text,text),
     fabriek.unit_catalog_create_conversion(uuid,uuid,numeric,numeric,numeric,text),
     fabriek.unit_catalog_append_conversion(uuid,integer,numeric,numeric,numeric,text) TO mes_app;
 END IF;
END $$;

-- 0111: uitsluitend de expliciete persoonlijke schaalregelconceptfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=111) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_scaling_list(uuid),
     fabriek.recipe_save_scaling_rule(uuid,integer,uuid,text,text,text,uuid,text,text),
     fabriek.recipe_delete_scaling_rule(uuid,integer,uuid),
     fabriek.recipe_save_scaling_input(uuid,integer,uuid,uuid,text,text,uuid,text,numeric,uuid,uuid),
     fabriek.recipe_delete_scaling_input(uuid,integer,uuid),
     fabriek.recipe_save_scaling_binding(uuid,integer,uuid,uuid,uuid,uuid),
     fabriek.recipe_delete_scaling_binding(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0112: expliciete persoonlijke formuleconceptfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=112) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_save_scaling_expression(uuid,integer,uuid,jsonb),
     fabriek.recipe_delete_scaling_expression(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0114: expliciete materiaal-eenheidsselectie en productgebonden cataloguslezing.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=114) THEN
   GRANT EXECUTE ON FUNCTION fabriek.material_create_definition_with_unit(text,text,uuid,uuid,uuid,uuid),
     fabriek.material_append_version_with_unit(uuid,integer,text,uuid,uuid),
     fabriek.recipe_unit_catalog_list(uuid) TO mes_app;
 END IF;
END $$;

-- 0116: persoonlijke MOC-conceptfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=116) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_change_list(uuid),
     fabriek.recipe_create_change_request(uuid,integer,uuid,text,text),
     fabriek.recipe_update_change_request(uuid,integer,uuid,text,text),
     fabriek.recipe_save_change_impact(uuid,integer,uuid,uuid,text,text),
     fabriek.recipe_delete_change_impact(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

-- 0117: persoonlijke MOC-versievergelijking, geen directe projectietoegang.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=117) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_compare_change(uuid) TO mes_app;
 END IF;
END $$;

-- 0118: uitsluitend persoonlijke preview van beoordelingsvereisten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=118) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_review_requirements(uuid) TO mes_app;
 END IF;
END $$;

-- 0120: persoonlijke besluitgebonden reviewfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=120) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_submit_review_confirmed(uuid,integer,integer,text),
     fabriek.recipe_decide_review_confirmed(uuid,integer,text,text,text,text) TO mes_app;
 END IF;
END $$;

-- 0121: persoonlijke preview van inhoudelijke vrijgaveblokkades.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=121) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_release_validation(uuid) TO mes_app;
 END IF;
END $$;

-- 0123: D109 persoonlijke vrijgave en intrekking.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=123) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_release_confirmed(uuid,uuid,integer,timestamptz,text,text),
     fabriek.recipe_withdraw_confirmed(uuid,text,text) TO mes_app;
 END IF;
END $$;

-- 0124: persoonlijke read-only beoordelingsinterface.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=124) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_review_inbox(uuid),fabriek.recipe_review_dossier(uuid) TO mes_app;
 END IF;
END $$;

-- 0126: persoonlijke productkeuze.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=126) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_products() TO mes_app;
 END IF;
END $$;

-- 0127: uitsluitend beperkte referentielezing via productbevoegdheid.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=127) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_reference_catalog(uuid) TO mes_app;
 END IF;
END $$;

-- 0133: persoonlijke catalogusfuncties, interne actorhelper blijft afgesloten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=133) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_class_create(text,text),
     fabriek.resource_class_rename(uuid,integer,text) TO mes_app;
 END IF;
END $$;

-- 0134: gecontroleerde persoonlijke catalogusmutaties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=134) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_hierarchy_create(text,text,text,uuid),
     fabriek.resource_hierarchy_rename(uuid,integer,text),
     fabriek.resource_equipment_create(text,text,uuid),
     fabriek.resource_equipment_rename(uuid,integer,text),
     fabriek.resource_asset_create(text,text),
     fabriek.resource_asset_rename(uuid,integer,text) TO mes_app;
 END IF;
END $$;

-- 0135: uitsluitend persoonlijke koppelfuncties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=135) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_class_assign(uuid,uuid),
     fabriek.resource_asset_assign(uuid,uuid,timestamptz),
     fabriek.resource_asset_close(uuid,timestamptz) TO mes_app;
 END IF;
END $$;

-- 0137: persoonlijke security-mappinginterface, interne helper afgesloten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=137) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_area_scope_create(text,uuid),
     fabriek.resource_equipment_scope_create(text,uuid) TO mes_app;
 END IF;
END $$;

-- 0138: beperkte persoonlijke leesprojecties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=138) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_catalog_list(),fabriek.resource_scope_list() TO mes_app;
 END IF;
END $$;

-- 0140: persoonlijke capabilitymutaties, geen directe tabelrechten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=140) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_property_create(text,text,uuid,uuid),
     fabriek.resource_capability_create(uuid,uuid,numeric,text),
     fabriek.resource_capability_revise(uuid,integer,numeric,text) TO mes_app;
 END IF;
END $$;

-- 0142: uitsluitend persoonlijke capaciteitsaanwijzing.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=142) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_capacity_designate(uuid,integer) TO mes_app;
 END IF;
END $$;

-- 0145: uitsluitend persoonlijke technische statusmutatie.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=145) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_status_set(uuid,integer,text,text) TO mes_app;
 END IF;
END $$;

-- 0147: uitsluitend persoonlijke werkstationkoppelingen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=147) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_workstation_open(uuid,uuid,text),
     fabriek.resource_workstation_close(uuid,text) TO mes_app;
 END IF;
END $$;

-- 0150: persoonlijk werkstationbewijs, nog geen middelstilstandmutaties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=150) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_session_workstation(text,uuid) TO mes_app;
 END IF;
END $$;

-- 0150: gecontroleerde persoonlijke middelstilstandinterface.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=150) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text),
     fabriek.resource_downtime_close(uuid,text) TO mes_app;
 END IF;
END $$;

-- 0151: afzonderlijke persoonlijke middelenleesprojecties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=151) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_capability_list(),fabriek.resource_status_list(),
     fabriek.resource_status_history(uuid) TO mes_app;
 END IF;
END $$;

-- 0152: persoonlijke werkstation- en middelstilstandprojecties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=152) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_workstation_list(),
     fabriek.resource_downtime_choices(uuid,uuid),fabriek.resource_downtime_list() TO mes_app;
 END IF;
END $$;

-- 0153: beperkte referenties en statusmenusignaal.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=153) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_property_references(),fabriek.resource_status_access() TO mes_app;
 END IF;
END $$;

-- 0159: uitsluitend persoonlijke catalogusgebonden receptmutaties.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=159) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_save_equipment_requirement_linked(uuid,integer,uuid,uuid,text,uuid,text,integer,numeric,uuid),
     fabriek.recipe_save_scaling_input_linked(uuid,integer,uuid,uuid,text,uuid) TO mes_app;
 END IF;
END $$;

-- 0163: persoonlijk planningsbeheer (#117.3); interne helpers blijven afgesloten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=163) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_order_create(uuid,numeric,uuid,timestamptz,integer,text,text),
     fabriek.planning_order_update(uuid,integer,numeric,uuid,timestamptz,integer,text,text),
     fabriek.planning_order_release(uuid,integer),
     fabriek.planning_order_close(uuid,integer,text),
     fabriek.planning_order_cancel(uuid,integer,text),
     fabriek.planning_schedule_create(uuid,timestamptz,timestamptz,text),
     fabriek.planning_schedule_update(uuid,integer,timestamptz,timestamptz,text),
     fabriek.planning_schedule_revise(uuid,integer,timestamptz,timestamptz,text),
     fabriek.planning_schedule_publish(uuid,integer),
     fabriek.planning_schedule_cancel(uuid,integer,text) TO mes_app;
 END IF;
END $$;

-- 0164: persoonlijke planning van work requests en job orders (#118.1).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=164) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_request_create(uuid,uuid,uuid,integer,text),
     fabriek.planning_request_update(uuid,integer,text,text),
     fabriek.planning_request_cancel(uuid,integer,text),
     fabriek.planning_job_create(uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer),
     fabriek.planning_job_update(uuid,integer,uuid,numeric,uuid,timestamptz,timestamptz,integer),
     fabriek.planning_job_cancel(uuid,integer,text) TO mes_app;
 END IF;
END $$;

-- 0165: persoonlijke werkvrijgave, intrekking en annulering (#119); interne helpers afgesloten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=165) THEN
   GRANT EXECUTE ON FUNCTION fabriek.work_release_preview(uuid[]),
     fabriek.work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text),
     fabriek.work_release_revoke_confirmed(uuid,integer,text,text),
     fabriek.work_release_cancel_confirmed(uuid,integer,text,text) TO mes_app;
 END IF;
END $$;

-- 0166: persoonlijke middelen- en personeelsplanning per job order (#118.2).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=166) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_job_assign_equipment(uuid,integer,uuid,uuid),
     fabriek.planning_job_unassign_equipment(uuid,integer),
     fabriek.planning_job_assign_personnel(uuid,integer,uuid,uuid),
     fabriek.planning_job_unassign_personnel(uuid,integer),
     fabriek.planning_job_warnings(uuid) TO mes_app;
 END IF;
END $$;

-- 0167: persoonlijke leesprojecties planning en werkvrijgave.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=167) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_overview(boolean),
     fabriek.planning_schedule_list(),
     fabriek.planning_references(uuid),
     fabriek.planning_job_detail(uuid) TO mes_app;
 END IF;
END $$;

-- 0168: menusignaal en productkeuze werkplanning.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=168) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_access(), fabriek.planning_products() TO mes_app;
 END IF;
END $$;

-- 0169: werkvoorraad (invoker) toetst startbaarheid van vrijgegeven werk; alleen ja/nee.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=169) THEN
   GRANT EXECUTE ON FUNCTION fabriek.work_release_startable(uuid) TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=172) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_execution_bindings_list(uuid),
     fabriek.recipe_save_step_binding(uuid,integer,uuid,uuid,uuid),fabriek.recipe_delete_step_binding(uuid,integer,uuid),
     fabriek.recipe_save_parameter_binding(uuid,integer,uuid,uuid,uuid),fabriek.recipe_delete_parameter_binding(uuid,integer,uuid) TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=175) THEN
   GRANT EXECUTE ON FUNCTION fabriek.control_recipe_read(uuid) TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=177) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_input_case_record(uuid,uuid,uuid,text,integer,text,jsonb,text,text,text,text),
     fabriek.execution_input_case_list(boolean),fabriek.execution_input_case_resolve_confirmed(uuid,text,text,text) TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=179) THEN
   GRANT EXECUTE ON FUNCTION fabriek.control_recipe_change_request_confirmed(uuid,uuid,text,text,text,integer,jsonb,text,uuid,text),
     fabriek.control_recipe_change_approve_confirmed(uuid,text,text,text),fabriek.control_recipe_change_reject_confirmed(uuid,text,text,text,text),
     fabriek.control_recipe_change_withdraw(uuid,text),fabriek.control_recipe_change_list(boolean),
     fabriek.control_recipe_change_batches(),fabriek.control_recipe_change_context(uuid) TO mes_app;
 END IF;
END $$;

-- 0180: verwerk_waarde draait als de invoerende gebruiker en leest de receptwaarden via deze smalle functies.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=180) THEN
   GRANT EXECUTE ON FUNCTION fabriek.control_recipe_field(uuid,uuid),fabriek.control_recipe_markering(numeric,jsonb),
     fabriek.control_recipe_measurement_json(uuid),fabriek.control_recipe_registration(uuid) TO mes_app;
 END IF;
END $$;

-- 0181: uitvoeringskeuzes en aanpasbare instructies (#149): conceptbeheer, keuze door de uitvoerder en keuzelijst voor het invoerscherm.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=181) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_execution_options_list(uuid),fabriek.recipe_set_instruction_adjustable(uuid,integer,uuid,boolean),
     fabriek.recipe_save_execution_option(uuid,integer,uuid,uuid,text,text,jsonb),fabriek.recipe_delete_execution_option(uuid,integer,uuid),
     fabriek.control_recipe_option_select(uuid,uuid,text,text,text),fabriek.control_recipe_options_for_step(text) TO mes_app;
 END IF;
END $$;

-- 0182: receptberekeningen (#142): SI-factoren, materiaaleigenschappen, invoer materiaaleigenschap en herleiding lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=182) THEN
   GRANT EXECUTE ON FUNCTION fabriek.unit_catalog_set_coherent_factor(uuid,integer,numeric,numeric,text),fabriek.unit_catalog_coherent_factors(),
     fabriek.material_property_append(uuid,text,integer,numeric,uuid,text,text),fabriek.material_property_list(),
     fabriek.recipe_save_scaling_input_material(uuid,integer,uuid,uuid,text,uuid,text,uuid),fabriek.control_recipe_calculations_read(uuid) TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=183) THEN
   GRANT EXECUTE ON FUNCTION fabriek.control_recipe_instruction_confirm(uuid,uuid,text,text,timestamptz,uuid,uuid),
     fabriek.batch_hold_set(uuid,uuid,text,text),fabriek.batch_hold_release(uuid,uuid,text,text),
     fabriek.control_recipe_execution_state(uuid),fabriek.control_recipe_execution_overview() TO mes_app;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=184) THEN
   GRANT EXECUTE ON FUNCTION fabriek.production_execution_package(),fabriek.execution_input_case_mine() TO mes_app;
 END IF;
END $$;

-- #161 (D164): eigen offline zaak per verzoek opvragen (0276).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=276) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_input_case_lookup(jsonb) TO mes_app;
 END IF;
END $$;

-- #163 (D166): uitzondering van de ploegleider bij niet-verzonden invoer (0279).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=279) THEN
   GRANT EXECUTE ON FUNCTION fabriek.held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid) TO mes_app;
 END IF;
END $$;

-- #163 (D165, G-163-B2): een middelkeuze gaat alleen via de functie met een vaste uitslag per verzoek (0280).
DO $$
DECLARE login text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=280) THEN
   GRANT EXECUTE ON FUNCTION fabriek.lot_contract_equipment_decide(uuid,uuid,text,text,uuid[],timestamptz,uuid,uuid) TO mes_app;
   FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
     IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
       EXECUTE format('REVOKE ALL ON fabriek.lot_contract_equipment_refusal FROM %I',login);
       EXECUTE format('REVOKE EXECUTE ON FUNCTION fabriek.lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid) FROM %I',login);
     END IF;
   END LOOP;
 END IF;
END $$;

DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=185) THEN
   -- Routehulpen zoals route()/in_route(): de werkvoorraad (invoker) gebruikt ze als de app.
   GRANT EXECUTE ON FUNCTION fabriek.batch_route(uuid),fabriek.batch_has_control_recipe(uuid),fabriek.batch_in_route(uuid,uuid),
     fabriek.batch_route_vorige(uuid,uuid),fabriek.batch_route_eerste(uuid) TO mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.work_request_lot_candidates(),fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid),
     fabriek.lot_control_recipe_read(text) TO mes_app;
 END IF;
END $$;

-- 0187: persoonlijke receptduplicatie en herkomst, zonder rechtstreekse tabelrechten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=187) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_duplicate(uuid,integer,text,integer,text,text),
     fabriek.recipe_duplication_source(uuid) TO mes_app;
 END IF;
END $$;

-- 0198: uitsluitend de persoonlijke toepassingsgebonden startinterface.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=198) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid) TO mes_app;
 END IF;
END $$;

DO $$ BEGIN
 IF to_regprocedure('fabriek.lot_genealogy_read(text)') IS NOT NULL THEN
   GRANT EXECUTE ON FUNCTION fabriek.lot_genealogy_read(text) TO mes_app;
 END IF;
END $$;

-- D100: controleer de geïnstalleerde SECURITY DEFINER-interface, niet alleen broncode.
-- Een afwijkende eigenaar wordt niet automatisch gewijzigd: IT moet dit beoordelen.
DO $$
DECLARE v_bad text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=92) THEN
   SELECT string_agg(p.oid::regprocedure::text,', ' ORDER BY p.oid)
     INTO v_bad
     FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='fabriek' AND p.prosecdef
       AND (p.proowner<>n.nspowner
         OR NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,ARRAY[]::text[])) c
              WHERE replace(c,' ','') IN ('search_path=pg_catalog,fabriek,pg_temp',
                                          'search_path=pg_catalog,fabriek,public,pg_temp'))
         OR EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
                    WHERE a.grantee=0 AND a.privilege_type='EXECUTE'));
   IF v_bad IS NOT NULL THEN
     RAISE EXCEPTION 'Onveilige SECURITY DEFINER-interface: %',v_bad;
   END IF;
 END IF;
END $$;

-- D100/0093: controleer ook persoonlijke leden na herstel van de groeps-ACLs.
-- Onbekende persoonlijke rechten niet automatisch intrekken: IT moet de afwijking oplossen.
DO $$
DECLARE v_bad text;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=93) THEN
   SELECT string_agg(r.rolname::text,', ' ORDER BY r.rolname) INTO v_bad
   FROM pg_catalog.pg_roles r
   WHERE r.oid IN (
     WITH RECURSIVE leden(oid) AS (
       SELECT m.member FROM pg_catalog.pg_auth_members m
       JOIN pg_catalog.pg_roles g ON g.oid=m.roleid
       WHERE g.rolname='mes_security_channel'
       UNION
       SELECT m.member FROM pg_catalog.pg_auth_members m JOIN leden l ON l.oid=m.roleid
     ) SELECT oid FROM leden
   )
     AND NOT fabriek.authorization_channel_role_safe(r.oid);
   IF v_bad IS NOT NULL THEN
     RAISE EXCEPTION 'Onveilige persoonlijke MES-databaserol: %',v_bad;
   END IF;
 END IF;
END $$;

-- D100: public staat in zoekpaden vanwege pgcrypto. Alleen vertrouwde
-- installatie-eigenaren mogen daar objecten maken. Geen automatische ACL-wijziging.
DO $$
DECLARE v_bad boolean;
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=93) THEN
   WITH vertrouwd AS (
     SELECT nspowner AS oid FROM pg_catalog.pg_namespace WHERE nspname='fabriek'
     UNION SELECT datdba FROM pg_catalog.pg_database WHERE datname=current_database()
     UNION SELECT oid FROM pg_catalog.pg_roles WHERE rolsuper OR rolname='pg_database_owner'
   )
   SELECT NOT EXISTS (
     SELECT 1 FROM pg_catalog.pg_namespace n
     WHERE n.nspname='public' AND n.nspowner IN (SELECT oid FROM vertrouwd)
   ) OR EXISTS (
     SELECT 1 FROM pg_catalog.pg_namespace n
     CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) a
     WHERE n.nspname='public' AND a.privilege_type='CREATE'
       AND a.grantee NOT IN (SELECT oid FROM vertrouwd)
   ) OR NOT EXISTS (
     SELECT 1 FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid=e.extnamespace
     WHERE e.extname='pgcrypto' AND n.nspname='public'
       AND e.extowner IN (SELECT oid FROM vertrouwd)
   ) OR EXISTS (
     SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proowner NOT IN (SELECT oid FROM vertrouwd)
   ) INTO v_bad;
   IF v_bad THEN
     RAISE EXCEPTION 'Onvertrouwd public-schema of pgcrypto-eigendom';
   END IF;
 END IF;
END $$;


-- H1 afgeschermde serverkern. Geen inschrijving van werkstations via mes_app.
DO $$
BEGIN
 IF to_regprocedure('fabriek.start_request_lookup(uuid,uuid,uuid)') IS NOT NULL THEN
   GRANT EXECUTE ON FUNCTION fabriek.legacy_start_request_lock(uuid),fabriek.start_request_lookup(uuid,uuid,uuid),
       fabriek.start_request_submit(uuid,uuid,uuid,text,uuid,text,uuid,uuid,integer) TO mes_app;
 END IF;
END $$;

-- K3: begrensde functies, gedeeld met de persoonlijke bindingscontrole.
DO $$
BEGIN
 IF to_regprocedure('fabriek.custom_role_channel_overview()') IS NOT NULL THEN
   GRANT EXECUTE ON FUNCTION fabriek.custom_role_channel_overview(),fabriek.custom_role_channel_command(uuid,text,jsonb,text)
       TO mes_security_channel;
 END IF;
END $$;

-- #169 pakket 1 (D167): achtergebleven invoer bevestigen of met reden laten beoordelen (0281).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=281) THEN
   GRANT EXECUTE ON FUNCTION fabriek.leftover_input_confirm(text) TO mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.leftover_input_case_record(text,text,uuid,jsonb) TO mes_app;
 END IF;
END $$;

-- #169 pakket 3 (D172): gebruikt middel melden in een lotstap zonder verbinding (0282).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=282) THEN
   GRANT EXECUTE ON FUNCTION fabriek.lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid) TO mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.lot_contract_equipment_reports(uuid) TO mes_app;
 END IF;
END $$;

-- #177 (D174): status van zaken van deze pc, zonder inhoud (0285).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=285) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_input_case_pc_status(uuid,jsonb) TO mes_app;
 END IF;
END $$;

-- #160 H1 (D175): receptfase en poging in de geschiedenis van een batch of lot (0287).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=287) THEN
   GRANT EXECUTE ON FUNCTION fabriek.registration_recipe_phases(uuid[]) TO mes_app;
 END IF;
END $$;

-- #181 en #182 (D176): herbewerking bij een batch en controle van de lottoepassing bij de start (0288).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=288) THEN
   GRANT EXECUTE ON FUNCTION fabriek.batch_rework(uuid),fabriek.lot_contract_start_check(uuid,uuid) TO mes_app;
 END IF;
END $$;

-- Herstel G-H1-B1 (D177): verwachting bij de start en melding over gewijzigde receptgegevens (0289).
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=289) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_start_expectation(uuid,uuid,text),fabriek.execution_start_expectation_check(uuid,integer,uuid),
     fabriek.lot_start_context_compare(uuid,uuid[]),fabriek.lot_start_context_open(uuid),fabriek.lot_start_context_notices(text),fabriek.lot_start_context_acknowledge(uuid) TO mes_app;
 END IF;
END $$;

-- 0292 (D185): expliciete grens per meetveld in het recept; de leesfunctie voor grenzen buiten het recept.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=292) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_set_field_limit(uuid,integer,uuid,uuid,text,numeric,numeric,text,text),
     fabriek.registration_field_limits(uuid,uuid),fabriek.registration_by_recipe(uuid) TO mes_app;
 END IF;
END $$;

-- 0293 (D186): werk naar voren halen en meldingen op recht en product. Geen directe toegang tot de besluiten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=293) THEN
   REVOKE ALL ON TABLE fabriek.job_order_advance FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.batch_advanced(uuid),fabriek.work_advance_confirmed(uuid,uuid,integer,text,text),
     fabriek.notification_permits(uuid,text[],uuid),fabriek.notification_reader(uuid) TO mes_app;
 END IF;
END $$;

-- 0294 (D187): middelkaart, alleen lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=294) THEN
   GRANT EXECUTE ON FUNCTION fabriek.resource_card_list(),fabriek.resource_card_read(uuid,timestamptz,timestamptz) TO mes_app;
 END IF;
END $$;

-- 0295 (D188): batches zonder lot plannen en later indelen. Geen directe toegang tot de historie.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=295) THEN
   REVOKE ALL ON TABLE fabriek.job_order_lot_assignment FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.planning_order_job_create(uuid,uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer),
     fabriek.planning_job_lot_options(uuid),fabriek.job_order_assign_lot(uuid,uuid,uuid,text),fabriek.unassigned_lot_batches() TO mes_app;
 END IF;
END $$;

-- 0296 (D189): lotnummers per product. Alleen via de functies; de registers zelf zijn afgesloten.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=296) THEN
   REVOKE ALL ON TABLE fabriek.product_lot_numbering,fabriek.lot_number FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.product_lot_numbering_list(),fabriek.product_lot_numbering_set(uuid,integer,text,integer,bigint) TO mes_app;
 END IF;
END $$;

-- 0297 (D190): lot vormen met goedkeuring door een tweede persoon.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=297) THEN
   GRANT EXECUTE ON FUNCTION fabriek.work_request_form_lot_approved(uuid,uuid,text,text,text,text,uuid,uuid,uuid) TO mes_app;
 END IF;
END $$;

-- 0299 (D192, D193): tikfout in een meting van Kwaliteit en toelichting bij een afwijking. Alleen via de functies.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=299) THEN
   REVOKE ALL ON TABLE fabriek.measurement_correction_request,fabriek.measurement_correction_decision,fabriek.measurement_note FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.measurement_note_add(uuid,uuid,text),fabriek.measurement_correction_report(uuid,uuid,numeric,numeric,text,uuid),
     fabriek.measurement_correction_decide(uuid,text,text,text),fabriek.measurement_correction_withdraw(uuid),
     fabriek.measurement_correction_belongs(uuid,uuid),fabriek.measurement_review(uuid[]) TO mes_app;
 END IF;
END $$;

-- 0300 (H4): product, recept en productieorder bij een batch, alleen lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=300) THEN
   GRANT EXECUTE ON FUNCTION fabriek.batch_work_context(text[]),fabriek.planning_staffing(uuid[]),fabriek.planning_occupancy(uuid) TO mes_app;
 END IF;
END $$;

-- 0302 (D199): rechtstreekse lots. De app kiest, plant en leest alleen via de functies; ontstaan, start en einde horen bij de database.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=302) THEN
   REVOKE ALL ON TABLE fabriek.recipe_direct_lot,fabriek.lot_execution_hold FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.recipe_set_direct_lot(uuid,integer,boolean),
     fabriek.planning_direct_lot_create(uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,text),
     fabriek.direct_lot_startable(uuid),fabriek.lot_scope_products(uuid),fabriek.direct_lot_read(text),fabriek.direct_lot_overview(),
     fabriek.direct_lot_hold_set(uuid,text,text,text),fabriek.direct_lot_hold_release(uuid,uuid,text,text) TO mes_app;
 END IF;
END $$;

-- 0303 (D200): per receptfase batch of lot; de route van een batch lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=303) THEN
   GRANT EXECUTE ON FUNCTION fabriek.recipe_set_step_level(uuid,integer,uuid,text),fabriek.batch_execution_route(uuid),fabriek.batch_own_route_bounds() TO mes_app;
 END IF;
END $$;

-- 0304 (D201): capaciteitsschatting volgens het geldende recept, alleen lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=304) THEN
   GRANT EXECUTE ON FUNCTION fabriek.product_recipe_version(uuid),fabriek.product_step_level(uuid,uuid),fabriek.product_lot_batches(uuid) TO mes_app;
 END IF;
END $$;

-- 0306 (D204): meldingen voor wie meet bij Kwaliteit. De app schrijft geen melding zelf; alleen deze vaste functie doet dat.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=306) THEN
   GRANT EXECUTE ON FUNCTION fabriek.notification_task_open(uuid,text,uuid,uuid),fabriek.quality_notifications_refresh() TO mes_app;
 END IF;
END $$;

-- 0307 (D204): de reden van vasthouden en uitgegeven werk voor een latere dag, alleen lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=307) THEN
   GRANT EXECUTE ON FUNCTION fabriek.execution_hold_reason(text),fabriek.work_planned_later(text) TO mes_app;
 END IF;
END $$;

-- 0308 (D205): wachttijd per product en keuring. Schrijven gaat alleen via de vaste functie, die het recht zelf controleert.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=308) THEN
   REVOKE ALL ON TABLE fabriek.inspection_wait_limit FROM mes_app;
   GRANT EXECUTE ON FUNCTION fabriek.inspection_wait_limit_list(uuid),fabriek.inspection_wait_limit_set(uuid,uuid,integer,integer) TO mes_app;
 END IF;
END $$;

-- 0309 (D206): uitleg bij blokkades in de planning, alleen lezen.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=309) THEN
   GRANT EXECUTE ON FUNCTION fabriek.planning_finding_details(uuid[]),fabriek.planning_candidate_status(uuid),
     fabriek.product_lots_without_number() TO mes_app;
 END IF;
END $$;

-- 0311 (D207): kop van het lotpaspoort, alleen lezen; de API toetst eerst het leesrecht op het lot.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM fabriek.schema_versie WHERE nummer=311) THEN
   GRANT EXECUTE ON FUNCTION fabriek.lot_passport_head(text) TO mes_app;
 END IF;
END $$;
