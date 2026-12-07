-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION rework_cancel_confirmed(p_actor uuid,p_session bigint,p_id uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_order herbewerking%ROWTYPE;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor AND session_version=p_session
 AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO v_order FROM herbewerking WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR NOT rework_order_permission(p_actor,v_order.batch_id,v_order.lot_id) THEN RETURN 'denied'; END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 PERFORM trek_herbewerking_in(p_id,p_reason,p_actor);
 RETURN 'cancelled';
END $$;

ALTER FUNCTION rework_cancel_confirmed(uuid,bigint,uuid,text,text) SET search_path=pg_catalog,fabriek,public,pg_temp;
