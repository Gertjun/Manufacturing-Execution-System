-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION step_start_downtime_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_cause text; v_step text;
BEGIN
    IF NEW.nageleverd_door IS NOT NULL OR NEW.gestart_op < now()-interval '2 minutes' THEN RETURN NULL; END IF;
    SELECT o.naam, s.naam INTO v_cause, v_step
      FROM stilstand x JOIN stilstand_oorzaak o ON o.id=x.oorzaak_id JOIN processtap s ON s.id=x.processtap_id
     WHERE x.processtap_id=NEW.processtap_id AND x.equipment_id IS NULL AND x.eind_op IS NULL AND x.begin_op<=NEW.gestart_op;
    IF FOUND THEN
        RAISE EXCEPTION '% staat stil (%). Beëindig eerst de stilstand; daarna kan de stap starten.', v_step, v_cause USING ERRCODE='55000';
    END IF;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION step_start_downtime_guard() FROM PUBLIC;
