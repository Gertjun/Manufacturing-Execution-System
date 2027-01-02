-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Wat de uitgifte van een rechtstreeks lot nog tegenhoudt, naast de gewone controles.
CREATE FUNCTION direct_lot_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; version uuid; b text[]:='{}'; scales jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT EXISTS (SELECT 1 FROM work_request WHERE id=j.work_request_id AND production_mode='direct_lot') THEN RETURN b; END IF;
    SELECT recipe_version_id INTO version FROM recipe_release WHERE id=j.recipe_release_id;
    IF NOT EXISTS (SELECT 1 FROM lot_number WHERE work_request_id=j.work_request_id) THEN b:=array_append(b,'lot_number_missing'); END IF;
    IF NOT recipe_is_direct_lot(version) OR EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(version))
       OR lot_procedure_structure(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_requirements(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_parameters(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_materials(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_parameter_identities(j.recipe_release_id) IS NULL THEN
        b:=array_append(b,'direct_lot_contract_invalid');
    ELSE
        BEGIN
            scales:=direct_lot_scales(version,j.planned_quantity);
            IF EXISTS (SELECT 1 FROM jsonb_array_elements(scales->'quantities') q WHERE NOT (q->>'deferred')::boolean AND coalesce((q->>'quantity')::numeric,0)<=0) THEN
                b:=array_append(b,'direct_lot_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN b:=array_append(b,'direct_lot_calculation_failed');
        END;
    END IF;
    RETURN b;
END $$;
