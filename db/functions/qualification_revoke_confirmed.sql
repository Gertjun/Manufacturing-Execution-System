-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Beperkende maatregel: geen tweede bevestiging nodig om onveilige toegang te stoppen.
CREATE FUNCTION qualification_revoke_confirmed(p_id uuid,p_actor uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_target uuid; v_q personnel_qualification%ROWTYPE; v_name text; v_login record; v_now timestamptz;
BEGIN
 IF current_user<>pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.personnel_qualification'::regclass)) THEN
   RAISE EXCEPTION 'Kwalificatie-intrekking vereist database-eigenaar';
 END IF;
 SELECT user_id INTO v_target FROM personnel_qualification WHERE id=p_id;
 IF NOT FOUND OR p_actor IS NULL OR v_target=p_actor OR btrim(coalesce(p_reason,''))='' THEN
   RAISE EXCEPTION 'Onafhankelijke intrekking en reden vereist';
 END IF;
 PERFORM id FROM gebruiker WHERE id IN(v_target,p_actor) ORDER BY id FOR UPDATE;
 LOCK TABLE activity_qualification IN SHARE MODE;
 SELECT * INTO v_q FROM personnel_qualification WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR v_q.user_id IS DISTINCT FROM v_target OR v_q.revoked_at IS NOT NULL
   OR NOT qualification_is_operations(v_q.qualification_code) THEN
   RAISE EXCEPTION 'Geen intrekbare operationele kwalificatie';
 END IF;
 IF NOT authorization_permits(p_actor,'qualification.revoke',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen inhoudelijke intrekkingsbevoegdheid';
 END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 v_now:=clock_timestamp();
 UPDATE personnel_qualification SET revoked_at=v_now WHERE id=p_id;
 INSERT INTO qualification_revocation(qualification_id,revoked_by,reason,revoked_at)
 VALUES(p_id,p_actor,p_reason,v_now);
 RETURN 'revoked';
END $$;
