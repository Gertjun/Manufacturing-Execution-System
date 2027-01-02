-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_control_recipe_read(p_lotnummer text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb:=lot_genealogy_read(p_lotnummer); data jsonb:=evidence#>'{sections,formation,data}';
BEGIN
 IF evidence#>>'{sections,formation,status}' IS DISTINCT FROM 'recorded' THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('work_request_code',data->'work_request_code','nominal_batch_count',data->'nominal_batch_count',
 'actual_batch_count',data->'actual_batch_count','deviation_reason',data#>'{deviation_reason,value}',
 'approval_required',data->'approval_required','approved_by',data#>'{approved_by,identifier}',
 'formed_by',data#>'{formed_by,identifier}','formed_at',data->'formed_at','lot_route',data->'lot_route',
 'composition',(SELECT composition FROM lot_control_recipe WHERE lot_id=(data->>'lot_id')::uuid));
END $$;
