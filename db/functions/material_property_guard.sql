-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_property_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT material_property_unit_ok(NEW.property_kind,NEW.unit_id) THEN
        RAISE EXCEPTION 'Eenheid past niet bij % (dichtheid: massa per volume, molmassa: massa per stofhoeveelheid)',
            CASE NEW.property_kind WHEN 'density' THEN 'dichtheid' ELSE 'molmassa' END USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
