-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_scaling_material_input_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.source_kind='material_property' AND NOT material_property_unit_ok(NEW.material_property_kind,NEW.unit_id) THEN
        RAISE EXCEPTION 'Eenheid van de invoer past niet bij de materiaaleigenschap' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
