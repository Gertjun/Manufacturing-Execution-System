-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION qualification_issue_confirmed(p_user uuid,p_code text,p_from timestamptz,p_until timestamptz,
 p_requester uuid,p_approver uuid,p_evidence text,p_requester_password text,p_approver_password text)
RETURNS TABLE(status text,qualification_id uuid)
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_name text; v_login record; v_id uuid;
BEGIN
 IF current_user<>pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.personnel_qualification'::regclass)) THEN
   RAISE EXCEPTION 'Kwalificatietoekenning vereist database-eigenaar';
 END IF;
 IF p_user IS NULL OR p_requester IS NULL OR p_approver IS NULL
   OR p_user=p_requester OR p_user=p_approver OR p_requester=p_approver
   OR p_from IS NULL OR NOT isfinite(p_from) OR p_until IS NULL OR NOT isfinite(p_until)
   OR p_until<=p_from OR p_until<=clock_timestamp() OR btrim(coalesce(p_evidence,''))='' THEN
   RAISE EXCEPTION 'Onafhankelijke identiteiten, eindige geldigheid en bewijs vereist';
 END IF;
 PERFORM id FROM gebruiker WHERE id IN(p_user,p_requester,p_approver) ORDER BY id FOR UPDATE;
 LOCK TABLE activity_qualification IN SHARE MODE;
 PERFORM id FROM operator WHERE gebruiker_id=p_user AND actief FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM gebruiker WHERE id=p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen) THEN
   RAISE EXCEPTION 'Actief persoonlijk gekoppeld doelaccount vereist';
 END IF;
 IF NOT qualification_is_operations(p_code) THEN RAISE EXCEPTION 'Geen geclassificeerde operationele kwalificatie'; END IF;
 IF NOT authorization_permits(p_requester,'qualification.issue',NULL,NULL,NULL)
   OR NOT authorization_permits(p_approver,'qualification.approve',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Onafhankelijke inhoudelijk bevoegde beoordelaars vereist';
 END IF;
 IF EXISTS(SELECT 1 FROM personnel_qualification WHERE user_id=p_user AND qualification_code=p_code
   AND revoked_at IS NULL AND tstzrange(valid_from,valid_until,'[)') && tstzrange(p_from,p_until,'[)')) THEN
   RAISE EXCEPTION 'Overlappende kwalificatie';
 END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_requester;
 SELECT * INTO v_login FROM inloggen(v_name,p_requester_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_requester THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_approver;
 SELECT * INTO v_login FROM inloggen(v_name,p_approver_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_approver THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 INSERT INTO personnel_qualification(user_id,qualification_code,valid_from,valid_until)
 VALUES(p_user,p_code,p_from,p_until) RETURNING id INTO v_id;
 INSERT INTO qualification_issue(qualification_id,requested_by,approved_by,evidence)
 VALUES(v_id,p_requester,p_approver,p_evidence);
 RETURN QUERY SELECT 'issued'::text,v_id;
END $$;
