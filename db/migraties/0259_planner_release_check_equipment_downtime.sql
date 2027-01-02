-- 0259 (Windows-hertest 6.1, besluiten D155 en D156, #160 a en b).
-- D155: de planner en de productieleiding mogen de werkvrijgave controleren (welke batches wel en niet
-- vrijgegeven kunnen worden en waarom), zonder zelf vrij te geven. Nieuw leesrecht dispatch.preview;
-- vrijgeven blijft dispatch.release (D121/B2). De blokkadelijst zelf blijft één bron: work_release_findings.
-- D156: middelstilstand volgt het middel. Een actieve koppeling pc ↔ middel is de enige toegang; de
-- processtap is alleen context van de melding en hoeft niet aan de pc gekoppeld te zijn. Een lege
-- stapkoppeling geeft geen extra rechten ("leeg = alles" bestaat niet).
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES ('dispatch.preview','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('production_planner','dispatch.preview'),('manufacturing_manager','dispatch.preview');

-- Blokkades van één job order, zonder bevoegdheidscontrole. Alleen intern; de aanroepers controleren
-- vooraf het recht en de scope (0170: buiten de eigen bevoegdheid geen planningsinformatie).
CREATE FUNCTION work_release_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    -- 0175: de Control Recipe moet afleidbaar zijn (geen terugval, D124/C3).
    RETURN b||planning_resource_findings(p_job,true)||control_recipe_blockers(p_job);
END $$;
REVOKE ALL ON FUNCTION work_release_findings(uuid) FROM PUBLIC;

-- Ongewijzigd gedrag: zonder vrijgaverecht in de scope alleen no_permission. De vrijgave zelf
-- (work_release_confirmed) blijft hierop leunen.
CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid, p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; o production_order%ROWTYPE; j job_order%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    RETURN work_release_findings(p_job);
END $$;

-- Controle vooraf: met vrijgaverecht of met alleen het controlerecht (D155). Per batch zegt
-- may_release of deze persoon hem ook zelf kan vrijgeven; oudere schermen negeren dat veld (D18).
CREATE OR REPLACE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[]; area text; product uuid; may_release boolean;
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN work_request w ON w.id=j.work_request_id
                     JOIN production_order o ON o.id=w.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL)
                       OR authorization_permits(actor,'dispatch.preview',planning_area_code(w.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om de werkvrijgave te controleren; vrijgeven doet de ploegleider' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        SELECT planning_area_code(w.hierarchy_id),o.product_id INTO area,product
          FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=w.production_order_id
         WHERE j.id=jid;
        IF NOT FOUND THEN
            b:=ARRAY['unknown_job']; may_release:=false;
        ELSE
            may_release:=coalesce(authorization_permits(actor,'dispatch.release',area,product,NULL),false);
            IF may_release THEN
                b:=work_release_blockers(jid,actor);
            ELSIF authorization_permits(actor,'dispatch.preview',area,product,NULL) IS TRUE THEN
                b:=work_release_findings(jid);
            ELSE
                b:=ARRAY['no_permission'];
            END IF;
        END IF;
        result:=result||jsonb_build_object('job_order_id',jid,
            'code',CASE WHEN b=ARRAY['no_permission'] OR b=ARRAY['unknown_job'] THEN NULL ELSE (SELECT code FROM job_order WHERE id=jid) END,
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b),'may_release',may_release);
    END LOOP;
    RETURN jsonb_build_object('items',result);
END $$;

-- D156: keuzelijst voor middelstilstand. Toegang via de actieve koppeling pc ↔ middel; de stap moet
-- een actieve processtap zijn, maar hoeft niet aan de pc gekoppeld te zijn.
CREATE OR REPLACE FUNCTION resource_downtime_choices(p_pc uuid,p_step uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE
       OR NOT EXISTS(SELECT 1 FROM operator WHERE gebruiker_id=actor AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    IF NOT EXISTS(SELECT 1 FROM processtap s WHERE s.id=p_step AND s.actief AND s.soort='proces') THEN
        RAISE EXCEPTION 'Geen actieve processtap als context' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,
        'open_downtime_id',d.id) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment_workstation w JOIN equipment e ON e.id=w.equipment_id
    LEFT JOIN stilstand d ON d.equipment_id=e.id AND d.eind_op IS NULL
    WHERE w.pc_id=p_pc AND w.closed_at IS NULL;
    RETURN result;
END $$;

CREATE OR REPLACE FUNCTION resource_downtime_open(p_id uuid,p_pc uuid,p_step uuid,p_equipment uuid,p_reason uuid,p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE; target uuid;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF p_id IS NULL OR p_pc IS NULL OR p_step IS NULL OR p_equipment IS NULL OR p_reason IS NULL
       OR length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige middelstilstandcontext' USING ERRCODE='22023';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    -- Serialiseer dezelfde clientidentiteit binnen deze interface.
    PERFORM pg_advisory_xact_lock(hashtextextended('resource-downtime:'||p_id::text,0));
    -- Revalidate after the advisory lock, including the replay path.
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT * INTO existing FROM stilstand WHERE id=p_id;
    IF FOUND THEN
        IF (existing.gemeld_door,existing.pc_id,existing.processtap_id,existing.equipment_id,existing.oorzaak_id,existing.toelichting)
           IS DISTINCT FROM (actor,p_pc,p_step,p_equipment,p_reason,v_note) THEN
            RAISE EXCEPTION 'Dit id hoort bij een andere stilstandmelding' USING ERRCODE='23505';
        END IF;
        RETURN p_id;
    END IF;
    -- De pc komt overeen met het persoonlijk sessiebewijs.
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    -- D156: de koppeling pc ↔ middel is de toegang; geen stapkoppeling van de pc vereist.
    PERFORM id FROM equipment_workstation
        WHERE pc_id=p_pc AND equipment_id=p_equipment AND closed_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actieve werkstation-middelenkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM processtap WHERE id=p_step AND actief AND soort='proces' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve processtap vereist' USING ERRCODE='23514';
    END IF;
    PERFORM id FROM stilstand_oorzaak WHERE id=p_reason AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve stilstandoorzaak vereist' USING ERRCODE='23514';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    INSERT INTO stilstand(id,processtap_id,oorzaak_id,toelichting,begin_op,pc_id,operator_id,gemeld_door,equipment_id)
        VALUES (p_id,p_step,p_reason,v_note,clock_timestamp(),p_pc,v_operator,actor,p_equipment)
        RETURNING id INTO target;
    RETURN target;
END $$;
