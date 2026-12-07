-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_registration_parameters(p_reg uuid)
RETURNS SETOF control_recipe_parameter
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT p.*
    FROM control_recipe_execution_link l
    JOIN stapregistratie a ON a.id=l.stapregistratie_id
    JOIN control_recipe_parameter p ON p.revision_id=l.revision_id
    LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
    LEFT JOIN control_recipe_step s ON s.id=e.control_recipe_step_id
    WHERE l.stapregistratie_id=p_reg AND p.veld_id IS NOT NULL
      AND p.veld_processtap_id=a.processtap_id
      AND (e.execution_link_id IS NULL OR p.element_code=s.element_code)
$$;

REVOKE ALL ON FUNCTION control_recipe_registration_parameters(uuid) FROM PUBLIC;
