-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.control_recipe_start_findings(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_start_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE rev uuid; f text[]:='{}'; moment timestamptz:=execution_offline_moment();
BEGIN
    SELECT r.id INTO rev FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF rev IS NULL THEN RETURN ARRAY['control_recipe_missing']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
               WHERE x.revision_id=rev AND x.execution_level IS NOT NULL AND x.execution_level IS DISTINCT FROM s.niveau) THEN
        f:=array_append(f,'binding_step_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_parameter cp
                 JOIN control_recipe_revision r ON r.id=cp.revision_id
                 JOIN recipe_parameter_binding b ON b.recipe_version_id=r.recipe_version_id AND b.parameter_id=cp.recipe_parameter_id
                 LEFT JOIN veld v ON v.id=b.veld_id
                WHERE cp.revision_id=rev AND (v.id IS NULL OR NOT v.actief OR (v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen) IS DISTINCT FROM
                      (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))) THEN
        f:=array_append(f,'binding_field_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=p_job AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id AND h.created_at<=moment
                      ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $function$;
