-- Beheer, Server (D209): testaccounts volledig noemen (punt 2) en opgeruimde back-ups uit de lijst halen (punt 61). Planning: reden bij een geannuleerd lot (punt 85).
SET search_path=fabriek,public;

-- De aanroeper geeft de namen; hier geldt alleen nog dat het fictieve MES-accounts zijn. Een tweede vaste lijst liep achter.
CREATE OR REPLACE FUNCTION demo_account_names(p_names text[]) RETURNS TABLE(gebruikersnaam text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT g.gebruikersnaam FROM fabriek.gebruiker g
      WHERE g.actief AND NOT g.gedeeld AND lower(g.gebruikersnaam)=ANY(p_names) AND lower(g.gebruikersnaam) LIKE 'mes.%'
        AND g.wachtwoord_hash=public.crypt('demo',g.wachtwoord_hash)
      ORDER BY g.gebruikersnaam
$$;
REVOKE ALL ON FUNCTION demo_account_names(text[]) FROM PUBLIC;

-- De regel blijft bestaan; alleen het bestand is weg.
ALTER TABLE onderhoud_log ADD COLUMN removed_at timestamptz;
COMMENT ON COLUMN onderhoud_log.removed_at IS 'Moment waarop het back-upbestand volgens het bewaarschema is verwijderd; leeg zolang het bestand er is.';

-- Punt 85: wie het lot annuleerde, wanneer en waarom. Alleen een extra veld; oudere schermen negeren het.
CREATE OR REPLACE FUNCTION planning_overview(p_include_closed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            -- D188: batches van deze order die (nog) geen lot hebben of in een lot van een andere order zitten.
            'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code)
                FROM job_order j LEFT JOIN work_request w ON w.id=j.work_request_id
               WHERE j.production_order_id=o.id AND w.production_order_id IS DISTINCT FROM o.id
                 AND planning_can_read(actor,j.hierarchy_id,o.product_id)),'[]'),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,
                    'cancelled',CASE WHEN w.status='cancelled' THEN (SELECT jsonb_build_object('reason',s.reason,'by',g.gebruikersnaam,'at',s.changed_at)
                        FROM work_request_status_history s JOIN gebruiker g ON g.id=s.changed_by WHERE s.work_request_id=w.id AND s.to_status='cancelled' ORDER BY s.change_no DESC LIMIT 1) END,
                    'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,'production_mode',w.production_mode,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released') OR EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
                 WHERE j.production_order_id=o.id AND j.work_request_id IS NULL AND j.status='completed' AND b.lot_id IS NULL AND b.status<>'afgekeurd'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id))
                OR EXISTS (SELECT 1 FROM job_order j WHERE j.production_order_id=o.id AND planning_can_read(actor,j.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $function$;
REVOKE ALL ON FUNCTION planning_overview(boolean) FROM PUBLIC;
