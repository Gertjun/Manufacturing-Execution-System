-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION rework_history_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Herbewerkingshistorie blijft bewaard'; END IF;
 IF OLD.status<>'open' OR NEW.status NOT IN ('gestart','ingetrokken')
 OR (NEW.id,NEW.batch_id,NEW.lot_id,NEW.processtap_id,NEW.reden,NEW.aangemaakt_door,NEW.aangemaakt_op)
 IS DISTINCT FROM (OLD.id,OLD.batch_id,OLD.lot_id,OLD.processtap_id,OLD.reden,OLD.aangemaakt_door,OLD.aangemaakt_op) THEN
   RAISE EXCEPTION 'Herbewerkingsopdracht is onveranderlijk';
 END IF;
 RETURN NEW;
END $$;

ALTER FUNCTION rework_history_guard() SET search_path=pg_catalog,fabriek,pg_temp;
