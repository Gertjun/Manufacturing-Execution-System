-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_procedure_requirements_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n jsonb; b jsonb; n_version uuid; b_version uuid; v_status text;
BEGIN
    n:=lot_procedure_requirements(p_norm_release,NULL);
    b:=lot_procedure_requirements(p_batch_release,p_revision);
    SELECT recipe_version_id INTO n_version FROM recipe_release WHERE id=p_norm_release;
    SELECT recipe_version_id INTO b_version FROM recipe_release WHERE id=p_batch_release;
    IF p_revision IS NULL OR n->'blockers' IS DISTINCT FROM '[]'::jsonb OR b->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        v_status:='unproven_source';
    ELSIF EXISTS (SELECT 1 FROM recipe_compatibility_rule c WHERE
        (c.recipe_version_id=n_version AND c.other_recipe_version_id=b_version) OR
        (c.recipe_version_id=b_version AND c.other_recipe_version_id=n_version)) THEN
        v_status:='explicit_incompatibility';
    ELSIF n->'requirements' IS DISTINCT FROM b->'requirements' THEN
        v_status:='requirements_differ';
    ELSE
        v_status:='requirements_match';
    END IF;
    RETURN jsonb_build_object('status',v_status,'scope','requirements_only','formation_authorized',false,
        'norm',n,'batch',b);
END $$;

COMMENT ON FUNCTION lot_procedure_requirements_compare(uuid,uuid,uuid) IS
'Exact norm/batch comparison, partial requirements only. A match never authorizes formation.';
