-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.control_recipe_blockers(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_blockers(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; b text[]:='{}';
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    IF NOT FOUND OR f.reference_quantity IS NULL OR f.reference_quantity<=0 OR f.reference_unit_id IS NULL THEN
        b:=array_append(b,'control_recipe_no_reference');
    ELSIF f.reference_unit_id IS DISTINCT FROM j.measurement_unit_id THEN
        b:=array_append(b,'control_recipe_unit_mismatch');
    END IF;
    -- 0182 (#142): alleen onvolledige regels zijn niet-ondersteund; volledige regels worden proef berekend.
    IF EXISTS (SELECT 1 FROM recipe_scaling_rule s WHERE s.recipe_version_id=ver AND recipe_scaling_rule_problem(ver,s.id) IS NOT NULL) THEN
        b:=array_append(b,'control_recipe_unsupported_scaling');
    ELSIF EXISTS (SELECT 1 FROM recipe_scaling_rule WHERE recipe_version_id=ver)
          AND NOT (control_recipe_rule_results(p_job,j.planned_quantity)->>'ok')::boolean THEN
        b:=array_append(b,'control_recipe_calculation_failed');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_blockers(ver) x WHERE x.code IN
        ('unbound_required_phase','unbound_required_parameter','binding_step_repeated_unsupported','binding_step_not_in_route','binding_step_changed','binding_field_changed','binding_parameter_inconsistent')) THEN
        b:=array_append(b,'control_recipe_binding_invalid');
    END IF;
    IF cardinality(b)=0 THEN
        BEGIN
            PERFORM control_recipe_scale(l.target_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.lower_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.upper_value,l.scaling,j.planned_quantity,f.reference_quantity)
              FROM recipe_parameter_limit l WHERE l.recipe_version_id=ver;
            IF EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=ver
                        AND control_recipe_scale(m.quantity,m.scaling,j.planned_quantity,f.reference_quantity)<=0) THEN
                b:=array_append(b,'control_recipe_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            b:=array_append(b,'control_recipe_calculation_failed');
        END;
    END IF;
    RETURN b;
END $function$;
