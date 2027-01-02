-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_procedure_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_structure jsonb;
    batch_structure jsonb;
    requirements jsonb;
    parameters jsonb;
    materials jsonb;
    blockers text[];
BEGIN
    norm_structure:=lot_procedure_structure(p_norm_release,NULL);
    batch_structure:=lot_procedure_structure(p_batch_release,p_revision);
    requirements:=lot_procedure_requirements_compare(p_norm_release,p_batch_release,p_revision);
    parameters:=lot_procedure_parameters_compare(p_norm_release,p_batch_release,p_revision);
    materials:=lot_procedure_materials_compare(p_norm_release,p_batch_release,p_revision);

    blockers:=array_remove(ARRAY[
        CASE WHEN p_revision IS NULL THEN 'missing_control_recipe_revision' END,
        CASE WHEN norm_structure->'blockers' IS DISTINCT FROM '[]'::jsonb
               OR batch_structure->'blockers' IS DISTINCT FROM '[]'::jsonb THEN 'unproven_structure' END,
        CASE WHEN norm_structure->'structure' IS DISTINCT FROM batch_structure->'structure' THEN 'structure_differs' END,
        CASE WHEN requirements->>'status' IS DISTINCT FROM 'requirements_match'
             THEN coalesce(requirements->>'status','unproven_requirements') END,
        CASE WHEN parameters->>'status' IS DISTINCT FROM 'parameters_match'
             THEN coalesce(parameters->>'status','unproven_parameters') END,
        CASE WHEN materials->>'status' IS DISTINCT FROM 'materials_match'
             THEN coalesce(materials->>'status','unproven_materials') END
    ],NULL);

    RETURN jsonb_build_object(
        'status',CASE WHEN cardinality(blockers)=0 THEN 'projections_match' ELSE 'blocked' END,
        'formation_authorized',false,'blockers',to_jsonb(blockers),
        'structure',jsonb_build_object('norm',norm_structure,'batch',batch_structure),
        'requirements',requirements,'parameters',parameters,'materials',materials);
END $$;

COMMENT ON FUNCTION lot_procedure_compare(uuid,uuid,uuid) IS
'Internal comparison of the 0214 and 0217–0219 projections for exact release and revision IDs. A projection match does not establish a formation function, lot scaling or runtime authorization.';
REVOKE ALL ON FUNCTION lot_procedure_compare(uuid,uuid,uuid) FROM PUBLIC;
