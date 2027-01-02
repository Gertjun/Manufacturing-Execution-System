-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION rework_order_confirmed(p_actor uuid,p_session bigint,p_number text,p_step text,p_reason text,p_id uuid,p_password text)
RETURNS TABLE(status text,order_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_batch uuid; v_lot uuid; v_id uuid;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor AND session_version=p_session
 AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT id INTO v_batch FROM batch WHERE batchnummer=p_number FOR UPDATE;
 IF NOT FOUND THEN SELECT id INTO v_lot FROM lot WHERE lotnummer=p_number FOR UPDATE; END IF;
 IF NOT rework_order_permission(p_actor,v_batch,v_lot) THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 v_id:=maak_herbewerking(p_number,p_step,p_reason,p_actor,p_id);
 RETURN QUERY SELECT 'created'::text,v_id;
END $$;

ALTER FUNCTION rework_order_confirmed(uuid,bigint,text,text,text,uuid,text) SET search_path=pg_catalog,fabriek,public,pg_temp;
