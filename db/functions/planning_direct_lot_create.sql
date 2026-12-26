-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De planner plant een rechtstreeks lot in één keer: werkopdracht (met lotnummer) en de ene uitvoeringsopdracht.
CREATE FUNCTION planning_direct_lot_create(p_order uuid,p_hierarchy uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE request jsonb; job jsonb;
BEGIN
    IF NOT recipe_is_direct_lot((SELECT recipe_version_id FROM recipe_release WHERE id=p_release)) THEN
        RAISE EXCEPTION 'Kies een recept dat rechtstreeks een lot maakt' USING ERRCODE='23514';
    END IF;
    request:=planning_request_create(p_order,p_hierarchy,p_release,NULL,p_description);
    job:=planning_order_job_create(p_order,p_hierarchy,(request->>'id')::uuid,p_release,p_quantity,p_unit,p_start,p_end,1);
    RETURN jsonb_build_object('id',job->'id','code',job->'code','change_no',0,'work_request_id',request->'id',
        'lot_number',(SELECT number FROM lot_number WHERE work_request_id=(request->>'id')::uuid));
END $$;
