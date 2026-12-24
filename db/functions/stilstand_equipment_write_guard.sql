-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Legacy schrijvers blijven beperkt tot stapniveau; de eigenaarinterface
-- hieronder valideert zelf de persoonlijke identiteit en bevoegdheid.
CREATE FUNCTION stilstand_equipment_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.equipment_id IS NOT NULL
       AND current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
        RAISE EXCEPTION 'Middelstilstand vereist de gecontroleerde interface' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION stilstand_equipment_write_guard() FROM PUBLIC;
