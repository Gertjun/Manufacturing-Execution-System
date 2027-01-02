-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_parameter_binding_occurrence_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE phase_id uuid;
BEGIN
    -- Serialiseer alle conceptmutaties van dezelfde versie zoals de lifecycleguard.
    PERFORM 1 FROM master_recipe_version WHERE id=NEW.recipe_version_id FOR UPDATE;
    SELECT procedural_element_id INTO STRICT phase_id FROM recipe_parameter
      WHERE recipe_version_id=NEW.recipe_version_id AND id=NEW.parameter_id;
    IF EXISTS (
        SELECT 1 FROM recipe_parameter_binding b
        JOIN recipe_parameter p ON p.id=b.parameter_id AND p.recipe_version_id=b.recipe_version_id
        WHERE b.recipe_version_id=NEW.recipe_version_id AND b.veld_id=NEW.veld_id
          AND p.procedural_element_id=phase_id AND b.id<>NEW.id
    ) THEN
        RAISE EXCEPTION 'Invoerveld is al gekoppeld binnen deze receptfase' USING ERRCODE='23505';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_parameter_binding_occurrence_guard(),recipe_parameter_bound_phase_guard() FROM PUBLIC;
