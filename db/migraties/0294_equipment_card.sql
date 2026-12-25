-- H2, bevindingen 11 en 18 (D187, D160/K5 en K10): middelkaart en gemeten duur bij het plannen. Alleen lezen, met de bestaande inzagerechten; geen onderhoudsbeheer.
SET search_path=fabriek,public;

-- De middelen waarvan deze persoon een kaart mag openen.
CREATE FUNCTION resource_card_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,'location',h.code) ORDER BY e.code),'[]'::jsonb) INTO result
      FROM equipment e LEFT JOIN equipment_hierarchy h ON h.id=e.hierarchy_id
     WHERE resource_status_visible(actor,e.id) IS TRUE OR resource_catalog_visible(actor,NULL,e.id) IS TRUE;
    IF jsonb_array_length(result)=0 THEN RAISE EXCEPTION 'Geen actuele middeleninzage' USING ERRCODE='42501'; END IF;
    RETURN result;
END $$;

-- Eén middel. Een onderdeel zonder inzagerecht is NULL, niet leeg. Historie binnen de periode, hoogstens 500 regels, nieuwste eerst.
CREATE FUNCTION resource_card_read(p_equipment uuid,p_from timestamptz,p_until timestamptz) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; may_status boolean; may_catalog boolean; may_downtime boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    may_status:=resource_status_visible(actor,p_equipment) IS TRUE;
    may_catalog:=resource_catalog_visible(actor,NULL,p_equipment) IS TRUE;
    IF NOT may_status AND NOT may_catalog THEN RAISE EXCEPTION 'Geen actuele inzage in dit middel' USING ERRCODE='42501'; END IF;
    IF p_from IS NOT NULL AND p_until IS NOT NULL AND p_until<=p_from THEN RAISE EXCEPTION 'Het einde van de periode ligt voor het begin' USING ERRCODE='22023'; END IF;
    may_downtime:=authorization_permits(actor,'downtime.read',NULL,NULL,NULL) IS TRUE OR authorization_permits(actor,'maintenance.downtime.read',NULL,NULL,NULL) IS TRUE;
    SELECT jsonb_build_object('id',e.id,'code',e.code,'name',e.name,
        'location',(WITH RECURSIVE up AS (SELECT h.id,h.parent_id,h.code,h.name,1 AS n FROM equipment_hierarchy h WHERE h.id=e.hierarchy_id
                      UNION ALL SELECT h.id,h.parent_id,h.code,h.name,up.n+1 FROM equipment_hierarchy h JOIN up ON h.id=up.parent_id)
                    SELECT jsonb_agg(up.name ORDER BY up.n DESC) FROM up),
        'status',CASE WHEN may_status THEN coalesce((SELECT jsonb_build_object('status',s.status,'reason',s.reason,'created_at',s.created_at,'created_by_name',g.gebruikersnaam)
                    FROM equipment_status_history s JOIN gebruiker g ON g.id=s.created_by WHERE s.equipment_id=e.id ORDER BY s.revision DESC LIMIT 1),jsonb_build_object('status','unknown')) END,
        'classes',CASE WHEN may_catalog THEN coalesce((SELECT jsonb_agg(jsonb_build_object('code',c.code,'name',c.name) ORDER BY c.code)
                    FROM equipment_class_assignment a JOIN equipment_class c ON c.id=a.equipment_class_id WHERE a.equipment_id=e.id),'[]'::jsonb) END,
        'properties',CASE WHEN may_catalog THEN coalesce((SELECT jsonb_agg(jsonb_build_object('code',d.code,'name',d.name,'value',r.value::text,'unit',u.symbol,'reason',r.reason,'created_at',r.created_at,
                    'capacity',EXISTS (SELECT 1 FROM equipment_capacity x WHERE x.capability_id=c.id)) ORDER BY d.code)
                    FROM equipment_capability c JOIN equipment_property_definition d ON d.id=c.property_definition_id JOIN measurement_unit u ON u.id=d.measurement_unit_id
                    LEFT JOIN LATERAL (SELECT value,reason,created_at FROM equipment_capability_revision WHERE capability_id=c.id ORDER BY revision DESC LIMIT 1) r ON true
                   WHERE c.equipment_id=e.id),'[]'::jsonb) END,
        'assets',CASE WHEN may_catalog THEN coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'valid_from',a.valid_from,'valid_until',a.valid_until) ORDER BY a.valid_from DESC)
                    FROM equipment_asset_assignment a JOIN physical_asset p ON p.id=a.physical_asset_id WHERE a.equipment_id=e.id),'[]'::jsonb) END,
        'workstations',CASE WHEN may_catalog THEN coalesce((SELECT jsonb_agg(jsonb_build_object('name',p.naam,'opened_at',w.opened_at,'closed_at',w.closed_at) ORDER BY w.opened_at DESC)
                    FROM equipment_workstation w JOIN pc p ON p.id=w.pc_id WHERE w.equipment_id=e.id),'[]'::jsonb) END,
        'status_history',CASE WHEN may_status THEN coalesce((SELECT jsonb_agg(x.j ORDER BY x.created_at DESC) FROM (
                    SELECT s.created_at,jsonb_build_object('revision',s.revision,'status',s.status,'reason',s.reason,'created_at',s.created_at,'created_by_name',g.gebruikersnaam) AS j
                      FROM equipment_status_history s JOIN gebruiker g ON g.id=s.created_by
                     WHERE s.equipment_id=e.id AND (p_from IS NULL OR s.created_at>=p_from) AND (p_until IS NULL OR s.created_at<p_until)
                     ORDER BY s.created_at DESC LIMIT 500) x),'[]'::jsonb) END,
        -- Een stilstand telt mee als hij de periode raakt. De duur alleen als hij is beëindigd: niets wordt geschat (K10).
        'downtime',CASE WHEN may_downtime THEN coalesce((SELECT jsonb_agg(x.j ORDER BY x.begin_op DESC) FROM (
                    SELECT d.begin_op,jsonb_build_object('id',d.id,'started_at',d.begin_op,'ended_at',d.eind_op,'minutes',round(extract(epoch FROM d.eind_op-d.begin_op)/60)::int,
                        'step_code',s.code,'reason_name',o.naam,'category',o.categorie,'note',d.toelichting,'end_note',d.eind_notitie,'operator',op.naam) AS j
                      FROM stilstand d JOIN processtap s ON s.id=d.processtap_id JOIN stilstand_oorzaak o ON o.id=d.oorzaak_id LEFT JOIN operator op ON op.id=d.operator_id
                     WHERE d.equipment_id=e.id AND (p_until IS NULL OR d.begin_op<p_until) AND (p_from IS NULL OR coalesce(d.eind_op,'infinity')>=p_from)
                     ORDER BY d.begin_op DESC LIMIT 500) x),'[]'::jsonb) END)
      INTO result FROM equipment e WHERE e.id=p_equipment;
    RETURN result;
END $$;

-- Bevinding 18: hulp bij de geplande tijd uit werkelijke metingen.
CREATE OR REPLACE FUNCTION planning_references(p_product uuid) RETURNS jsonb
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
                'measurement_unit_id',f.reference_unit_id,'unit',u.symbol,
                -- D187 (K10): alleen gemeten duur van voltooide batches zonder herbewerking; zonder metingen NULL, nooit een schatting.
                'measured_duration',(SELECT jsonb_build_object('batches',count(*),'median_minutes',round(percentile_cont(0.5) WITHIN GROUP (ORDER BY d.minutes))::int)
                    FROM (SELECT extract(epoch FROM max(s.afgerond_op)-min(s.gestart_op))/60 AS minutes FROM job_order j JOIN stapregistratie s ON s.batch_id=j.batch_id
                           WHERE j.recipe_release_id=r.id AND j.status='completed' AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=j.batch_id)
                           GROUP BY j.id HAVING bool_and(s.afgerond_op IS NOT NULL)) d HAVING count(*)>0)) ORDER BY m.code,v.revision)
            FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
            LEFT JOIN recipe_lot_rule l ON l.recipe_version_id=v.id LEFT JOIN recipe_formula f ON f.recipe_version_id=v.id
            LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id
           WHERE m.product_id=p_product),'[]'),
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name,'level',h.level) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level IN ('area','cell') AND planning_can_read(actor,h.id,p_product)),'[]'));
END $$;

REVOKE ALL ON FUNCTION resource_card_list(),resource_card_read(uuid,timestamptz,timestamptz) FROM PUBLIC;
