-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alle regels van de receptrevisie in afhankelijkheidsvolgorde (R4); {"ok":false,"error":...} bij een blokkade.
CREATE FUNCTION control_recipe_rule_results(p_job uuid,p_planned numeric) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE ver uuid; f recipe_formula%ROWTYPE; pending uuid[]; rid uuid; progress boolean; targets jsonb:='{}'; results jsonb:='[]'; one jsonb; x jsonb;
BEGIN
    SELECT r.recipe_version_id INTO ver FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id WHERE j.id=p_job;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    pending:=ARRAY(SELECT id FROM recipe_scaling_rule WHERE recipe_version_id=ver ORDER BY code);
    WHILE cardinality(pending)>0 LOOP
        progress:=false;
        FOREACH rid IN ARRAY pending LOOP
            IF EXISTS (SELECT 1 FROM recipe_scaling_input i JOIN recipe_parameter_limit l ON l.recipe_version_id=ver AND l.parameter_id=i.parameter_id AND l.category='target'
                         JOIN recipe_scaling_binding b ON b.recipe_version_id=ver AND b.parameter_limit_id=l.id
                        WHERE i.recipe_version_id=ver AND i.rule_id=rid AND i.source_kind='parameter' AND NOT targets ? i.parameter_id::text) THEN
                CONTINUE;
            END IF;
            one:=control_recipe_rule_evaluate(p_job,ver,rid,p_planned,f.reference_quantity,f.reference_unit_id,targets);
            FOR x IN SELECT value FROM jsonb_array_elements(one) LOOP
                IF x->>'target_kind'='parameter_limit' THEN targets:=targets||jsonb_build_object(x->>'parameter_id',x->>'value'); END IF;
                results:=results||x;
            END LOOP;
            pending:=array_remove(pending,rid); progress:=true;
        END LOOP;
        IF NOT progress THEN RAISE EXCEPTION 'Kringafhankelijkheid tussen schaalregels' USING ERRCODE='23514'; END IF;
    END LOOP;
    RETURN jsonb_build_object('ok',true,'results',results);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('ok',false,'error',SQLERRM);
END $$;
