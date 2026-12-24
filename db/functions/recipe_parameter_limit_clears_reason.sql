-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een grens en "geen grens" sluiten elkaar uit; de laatst vastgelegde keuze geldt.
CREATE FUNCTION recipe_parameter_limit_clears_reason() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.category IN ('operating_tolerance','process_limit','specification_limit') THEN
        UPDATE recipe_parameter SET no_limit_reason=NULL WHERE id=NEW.parameter_id AND no_limit_reason IS NOT NULL;
    END IF;
    RETURN NEW;
END $$;
