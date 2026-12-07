-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: een lotgrondslag van een materiaal betekent ook een lotcontract.
CREATE OR REPLACE FUNCTION work_request_lot_activate_new() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Before cutover, existing planning clients can still create work on
    -- historical unconfigured norms. Configured norms always require D142.
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=NEW.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id))
    ) THEN
        INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
        VALUES (NEW.id,NEW.norm_recipe_release_id,NEW.norm_recipe_release_id,NEW.created_by);
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION work_request_lot_activate_new() FROM PUBLIC;
