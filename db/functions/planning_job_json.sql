-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.planning_job_json(p_job uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'batch_status',b.status,'direct_lot',coalesce(w.production_mode='direct_lot',false),'lot_id',j.lot_id,'lot_status',(SELECT l.status FROM lot l WHERE l.id=j.lot_id),'work_request_id',j.work_request_id,'work_request_code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'work_request_status',w.status,
        'production_order_id',j.production_order_id,'production_order_code',o.code,'hierarchy_id',j.hierarchy_id,'hierarchy_code',h.code,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id),
        -- D186: later gepland, uitgegeven en nog niet gestart: naar voren te halen; en het laatste besluit daarover.
        'can_advance',j.status='dispatched' AND CASE WHEN j.lot_id IS NULL THEN b.status='gepland' AND b.geplande_dag>current_date
            ELSE (j.planned_start AT TIME ZONE fabriekstijdzone())::date>current_date END,
        'advance',(SELECT jsonb_build_object('advanced_at',a.advanced_at,'advanced_by_name',ga.gebruikersnaam,'reason',a.reason,'valid_until',a.valid_until,'shift_name',a.shift_name)
                    FROM job_order_advance a JOIN gebruiker ga ON ga.id=a.advanced_by WHERE a.dispatch_id=(job_order_active_dispatch(j.id)).id
                   ORDER BY a.advanced_at DESC LIMIT 1))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
      JOIN production_order o ON o.id=j.production_order_id JOIN equipment_hierarchy h ON h.id=j.hierarchy_id
      LEFT JOIN work_request w ON w.id=j.work_request_id
     WHERE j.id=p_job
$function$;
