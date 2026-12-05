-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_transition_control_recipe_structure_check(p_release uuid,p_revision uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH exact_source AS (
        SELECT r.recipe_version_id
        FROM recipe_release r JOIN control_recipe_revision c ON c.recipe_release_id=r.id
                                                           AND c.recipe_version_id=r.recipe_version_id
        WHERE r.id=p_release AND c.id=p_revision
    ), expected AS (
        SELECT e.id,e.code,e.name,e.required,b.processtap_id,b.processtap_code,b.processtap_naam,b.execution_level
        FROM exact_source x JOIN recipe_procedural_element e ON e.recipe_version_id=x.recipe_version_id
        LEFT JOIN recipe_step_binding b ON b.recipe_version_id=x.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.kind='phase'
    ), snapshot AS (
        SELECT procedural_element_id,element_code,element_name,required,processtap_id,
               processtap_code,processtap_naam,execution_level
        FROM control_recipe_step WHERE revision_id=p_revision
    )
    SELECT EXISTS (SELECT 1 FROM expected WHERE execution_level='batch')
       AND NOT EXISTS (SELECT 1 FROM expected WHERE execution_level IS NULL)
       AND NOT EXISTS ((TABLE expected EXCEPT ALL TABLE snapshot) UNION ALL (TABLE snapshot EXCEPT ALL TABLE expected))
$$;

COMMENT ON FUNCTION lot_transition_control_recipe_structure_check(uuid,uuid) IS
'Check exact release and CR phase identity, bindings and levels. Other frozen CR content requires its own validation.';
REVOKE ALL ON FUNCTION lot_transition_control_recipe_structure_check(uuid,uuid) FROM PUBLIC;
