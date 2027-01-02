-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De gewone applicatierol mag geen papieren herkomst achteraf fabriceren.
CREATE FUNCTION execution_paper_metadata_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND pg_has_role(current_user,'mes_app','MEMBER') THEN
   IF TG_OP='INSERT' THEN
     IF NEW.nageleverd_door IS NOT NULL OR NEW.nageleverd_reden IS NOT NULL OR NEW.nageleverd_op IS NOT NULL THEN
       RAISE EXCEPTION 'Papieren herkomst uitsluitend via gecontroleerde nalevering' USING ERRCODE='42501';
     END IF;
   ELSIF (NEW.nageleverd_door,NEW.nageleverd_reden,NEW.nageleverd_op)
        IS DISTINCT FROM (OLD.nageleverd_door,OLD.nageleverd_reden,OLD.nageleverd_op) THEN
     RAISE EXCEPTION 'Papieren herkomst mag niet achteraf wijzigen' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
