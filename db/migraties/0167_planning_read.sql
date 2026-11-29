-- Migratie 0167: beveiligde leesprojecties planning en werkvrijgave (#117.4, #119).
-- Alleen lezen, actuele scope per order/work request. Job responses zijn een projectie op
-- bestaande feiten (job-statushistorie en batch), geen tweede bron van uitvoeringsgegevens.
SET search_path = fabriek, public;

CREATE FUNCTION planning_can_read(p_actor uuid,p_hierarchy uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(authorization_permits(p_actor,'planning.read',
        CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL),false)
$$;

CREATE FUNCTION planning_job_json(p_job uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
     WHERE j.id=p_job
$$;

-- Overzicht: open orders (en desgewenst afgesloten), met work requests en job orders binnen scope.
-- Geplande job orders zijn zichtbaar zonder batchnummer.
CREATE FUNCTION planning_overview(p_include_closed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $$;

CREATE FUNCTION planning_schedule_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'hierarchy_id',s.hierarchy_id,'hierarchy_code',h.code,
            'period_from',s.period_from,'period_until',s.period_until,'revision',s.revision,'supersedes_id',s.supersedes_id,
            'description',s.description,'status',s.status,'change_no',s.change_no) ORDER BY h.code,s.period_from,s.revision)
        FROM work_schedule s JOIN equipment_hierarchy h ON h.id=s.hierarchy_id
       WHERE planning_can_read(actor,s.hierarchy_id,NULL)),'[]');
END $$;

-- Keuzelijsten voor planning: vrijgegeven receptrevisies van een product en planbare gebieden.
CREATE FUNCTION planning_references(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF NOT planning_can_read(actor,NULL,p_product) AND NOT EXISTS (SELECT 1 FROM resource_area_scope sc
         WHERE planning_can_read(actor,sc.hierarchy_id,p_product)) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor dit product' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object(
        'releases',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'recipe_code',m.code,'revision',v.revision,
                'effective_from',r.effective_from,'withdrawn',EXISTS(SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=r.id),
                'nominal_batch_count',l.nominal_batch_count,'reference_quantity',f.reference_quantity::text,
                'measurement_unit_id',f.reference_unit_id,'unit',u.symbol) ORDER BY m.code,v.revision)
            FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
            LEFT JOIN recipe_lot_rule l ON l.recipe_version_id=v.id LEFT JOIN recipe_formula f ON f.recipe_version_id=v.id
            LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id
           WHERE m.product_id=p_product),'[]'),
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name,'level',h.level) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level IN ('area','cell') AND planning_can_read(actor,h.id,p_product)),'[]'));
END $$;

-- Detail van één batch: vereisten, bezetting, kandidaten, waarschuwingen, vrijgavehistorie
-- en responses (projectie op batch en statushistorie).
CREATE FUNCTION planning_job_detail(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; ctx record;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    RETURN jsonb_build_object('job',planning_job_json(p_job),
        'warnings',to_jsonb(planning_resource_findings(p_job,false)),
        'equipment_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'description',q.description,
                'equipment_class_id',q.equipment_class_id,'required_count',q.required_count,'minimum_capacity',q.minimum_capacity::text,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'equipment_id',p.equipment_id,'equipment_code',e.code))
                    FROM job_order_equipment_plan p JOIN equipment e ON e.id=p.equipment_id
                   WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                   WHERE planning_equipment_in_area(e.id,w.hierarchy_id)),'[]')) ORDER BY q.code)
            FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id),'[]'),
        'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'qualification_code',q.qualification_code,
                'qualification_description',q.qualification_description,'required_count',q.required_count,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'user_name',g.gebruikersnaam))
                    FROM job_order_personnel_plan p LEFT JOIN gebruiker g ON g.id=p.user_id
                   WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.gebruikersnaam) ORDER BY g.gebruikersnaam)
                    FROM gebruiker g WHERE planning_qualified(g.id,q.qualification_code,j.planned_start)),'[]')) ORDER BY q.code)
            FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id),'[]'),
        'history',coalesce((SELECT jsonb_agg(jsonb_build_object('change_no',h.change_no,'from_status',h.from_status,'to_status',h.to_status,
                'changed_at',h.changed_at,'changed_by',h.changed_by,'changed_by_name',g.gebruikersnaam,'reason',h.reason) ORDER BY h.change_no)
            FROM job_order_status_history h JOIN gebruiker g ON g.id=h.changed_by WHERE h.job_order_id=j.id),'[]'),
        'dispatches',coalesce((SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'request_id',d.request_id,'released_at',d.released_at,
                'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until,
                'revoked_at',x.revoked_at,'revoked_by_name',gx.gebruikersnaam,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
            FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
            LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id LEFT JOIN gebruiker gx ON gx.id=x.revoked_by
           WHERE d.job_order_id=j.id),'[]'),
        'responses',CASE WHEN j.batch_id IS NULL THEN '[]'::jsonb ELSE (SELECT jsonb_build_array(jsonb_build_object(
                'batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'started_at',b.gestart_op,'lot_id',b.lot_id))
            FROM batch b WHERE b.id=j.batch_id) END);
END $$;

-- Correctie op 0164: ook een wijziging zonder inhoudelijk verschil op vrijgegeven werk weigeren,
-- zodat de teller van vrijgegeven werk alleen door werkvrijgave en uitvoering verandert.
CREATE OR REPLACE FUNCTION planning_job_update(p_id uuid,p_expected integer,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION planning_can_read(uuid,uuid,uuid), planning_job_json(uuid), planning_overview(boolean),
    planning_schedule_list(), planning_references(uuid), planning_job_detail(uuid) FROM PUBLIC;
