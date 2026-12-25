-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Uitgifte en receptbewijs van een rechtstreeks lot, voor het lotpaspoort. NULL: geen rechtstreeks lot of geen inzage.
CREATE FUNCTION direct_lot_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); l lot%ROWTYPE;
BEGIN
    SELECT * INTO l FROM lot WHERE lotnummer=p_number;
    IF l.direct_product_id IS NULL OR authorization_read_lot(actor,l.id) IS NOT TRUE THEN RETURN NULL; END IF;
    RETURN (SELECT jsonb_build_object('lot_number',l.lotnummer,'lot_status',l.status,'work_request_code',w.code,'job_order_code',j.code,'job_status',j.status,
            'production_order_code',o.code,'external_reference',o.external_reference,'area_code',h.code,'planned_quantity',j.planned_quantity::text,'unit',u.symbol,
            'recipe_code',m.code,'recipe_revision',v.revision,'recipe_name',v.name,
            'dispatches',(SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',g.gebruikersnaam,
                    'revoked_at',x.revoked_at,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
                FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id WHERE d.job_order_id=j.id),
            'hold',(SELECT jsonb_build_object('id',x.id,'reason',x.reason,'held_at',x.held_at,'held_by',g.gebruikersnaam) FROM lot_execution_hold x JOIN gebruiker g ON g.id=x.held_by
                WHERE x.lot_id=l.id AND x.released_at IS NULL),
            'may_hold',control_recipe_change_permits(actor,'execution.hold',j.id),
            'state',CASE WHEN l.status='vervallen' THEN 'cancelled' WHEN l.status='geblokkeerd' THEN 'aborted'
                WHEN EXISTS (SELECT 1 FROM lot_execution_hold x WHERE x.lot_id=l.id AND x.released_at IS NULL) THEN 'held'
                WHEN l.status='gereed' THEN 'complete' WHEN j.status='completed' THEN 'rework'
                WHEN j.status='in_execution' THEN 'running' WHEN j.status='dispatched' THEN 'ready' ELSE 'not_released' END,
            'steps',(SELECT jsonb_agg(jsonb_build_object('position',p.position,'step_code',s.code,'step_name',s.naam,'element_code',e.code,'element_name',e.name,
                    'state',p.state,'attempt_no',p.attempt_no) ORDER BY p.position)
                FROM lot_contract_progress(l.id) p JOIN processtap s ON s.id=p.step_id JOIN recipe_procedural_element e ON e.id=p.occurrence_id))
        FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=j.production_order_id
        JOIN equipment_hierarchy h ON h.id=j.hierarchy_id JOIN measurement_unit u ON u.id=j.measurement_unit_id
        JOIN recipe_release r ON r.id=j.recipe_release_id JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
       WHERE j.lot_id=l.id);
END $$;

REVOKE ALL ON FUNCTION direct_lot_read(text) FROM PUBLIC;
