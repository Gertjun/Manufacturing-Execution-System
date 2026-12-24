-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geen hernummering, verplaatsing of verwijdering buiten een toekomstig
-- gecontroleerd lifecyclecontract; de eigenaar kan de naam corrigeren.
CREATE FUNCTION equipment_hierarchy_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Middelenhiërarchie mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.code,NEW.level,NEW.parent_id) IS DISTINCT FROM
       (OLD.id,OLD.code,OLD.level,OLD.parent_id) THEN
        RAISE EXCEPTION 'Middelenhiërarchie-identiteit en ouder zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION equipment_hierarchy_identity_guard() FROM PUBLIC;
