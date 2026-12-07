-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_control_recipe_read(p_lotnummer text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('work_request_code',w.code,'nominal_batch_count',x.nominal_batch_count,'actual_batch_count',x.actual_batch_count,
        'deviation_reason',x.deviation_reason,'approval_required',x.approval_required,'approved_by',(SELECT gebruikersnaam FROM gebruiker WHERE id=x.approved_by),
        'composition',x.composition,'lot_route',x.lot_route,'formed_by',(SELECT gebruikersnaam FROM gebruiker WHERE id=x.formed_by),'formed_at',x.formed_at)
      FROM lot l JOIN lot_control_recipe x ON x.lot_id=l.id JOIN work_request w ON w.id=x.work_request_id
     WHERE l.lotnummer=p_lotnummer AND authorization_read_lot(execution_transaction_actor(),l.id)
$$;
