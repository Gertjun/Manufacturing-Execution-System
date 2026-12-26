-- H5 (bevinding 6, K10, D196): een middel zonder vastgelegde technische status is onbekend en telt niet als beschikbaar.
-- Nieuwe werkuitgifte en een nieuwe middelkeuze in een lotstap wachten tot Maintenance een status vastlegt. Werk dat al is
-- uitgegeven, loopt gewoon door. Achteraf gemeld gebruik zonder verbinding gaat naar de ploegleider, die het mag goedkeuren.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION planning_resource_findings(p_job uuid,p_dispatch boolean) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; f text[]:='{}'; r record; s jsonb; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN '{}'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    at:=greatest(j.planned_start,clock_timestamp());
    IF EXISTS (SELECT 1 FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND NOT recipe_element_lot_only(q.procedural_element_id)
                AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'equipment_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND NOT recipe_element_lot_only(q.procedural_element_id)
                AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'personnel_missing');
    END IF;
    FOR r IN SELECT p.equipment_id,q.equipment_class_id,q.minimum_capacity,q.capacity_unit_id,q.capacity_property_definition_id
               FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
              WHERE p.job_order_id=j.id AND p.removed_at IS NULL LOOP
        IF (SELECT status FROM equipment_status_history WHERE equipment_id=r.equipment_id ORDER BY revision DESC LIMIT 1)='blocked'
           AND NOT 'equipment_blocked'=ANY(f) THEN
            f:=array_append(f,'equipment_blocked');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM equipment_status_history WHERE equipment_id=r.equipment_id) AND NOT 'equipment_status_unknown'=ANY(f) THEN
            f:=array_append(f,'equipment_status_unknown');
        END IF;
        IF r.minimum_capacity IS NOT NULL THEN
            IF r.capacity_property_definition_id IS NULL THEN
                s:=jsonb_build_object('status','unknown');
            ELSE
                s:=equipment_suitability(r.equipment_id,r.equipment_class_id,r.capacity_property_definition_id,
                    r.capacity_unit_id,'minimum',r.minimum_capacity,true);
            END IF;
            IF s->>'status'='unsuitable' AND NOT 'capacity_insufficient'=ANY(f) THEN f:=array_append(f,'capacity_insufficient');
            ELSIF s->>'status'='unknown' AND NOT 'capacity_unknown'=ANY(f) THEN f:=array_append(f,'capacity_unknown');
            END IF;
        END IF;
        -- Overlap: bij planning met al het open werk; bij vrijgave alleen met vrijgegeven of lopend werk.
        IF EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status IN ('dispatched','in_execution')) AND NOT 'equipment_conflict'=ANY(f) THEN
            f:=array_append(f,'equipment_conflict');
        ELSIF NOT p_dispatch AND EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status='planned') AND NOT 'equipment_overlap'=ANY(f) THEN
            f:=array_append(f,'equipment_overlap');
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL
                  AND NOT planning_qualified(p.user_id,q.qualification_code,at)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    RETURN f;
END $$;


-- Zelfde redenen en volgorde als lot_contract_equipment_problem, voor een lotstap die nog geen registratie heeft.
CREATE OR REPLACE FUNCTION lot_equipment_problem_before_start(p_equipment uuid,p_area uuid,p_requirement jsonb) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s jsonb;
BEGIN
    IF p_area IS NULL OR NOT planning_equipment_in_area(p_equipment,p_area) THEN RETURN 'area'; END IF;
    IF p_requirement->>'minimum_capacity' IS NOT NULL THEN
        IF p_requirement->>'capacity_property_definition_id' IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,(p_requirement->>'equipment_class_id')::uuid,(p_requirement->>'capacity_property_definition_id')::uuid,
            (p_requirement->>'capacity_unit_id')::uuid,'minimum',(p_requirement->>'minimum_capacity')::numeric,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    IF (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1)='blocked' THEN RETURN 'blocked'; END IF;
    IF NOT EXISTS (SELECT 1 FROM equipment_status_history h WHERE h.equipment_id=p_equipment) THEN RETURN 'status_unknown'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id WHERE u.equipment_id=p_equipment AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN RETURN 'in_use'; END IF;
    RETURN NULL;
END $$;


-- Is dit middel op dit moment bruikbaar voor deze vereiste? NULL = ja, anders de reden.
CREATE OR REPLACE FUNCTION lot_contract_equipment_problem(p_reg uuid,p_requirement text,p_equipment uuid)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE q record; area uuid; s jsonb; state text;
BEGIN
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RETURN 'requirement_unknown'; END IF;
    IF q.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment a
            WHERE a.equipment_id=p_equipment AND a.equipment_class_id=q.equipment_class_id) THEN
        RETURN 'class';
    END IF;
    SELECT w.hierarchy_id INTO area FROM stapregistratie r JOIN lot_control_recipe l ON l.lot_id=r.lot_id
      JOIN work_request w ON w.id=l.work_request_id WHERE r.id=p_reg;
    IF area IS NULL OR NOT planning_equipment_in_area(p_equipment,area) THEN RETURN 'area'; END IF;
    IF q.minimum_capacity IS NOT NULL THEN
        IF q.capacity_property_definition_id IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,q.equipment_class_id,q.capacity_property_definition_id,
            q.capacity_unit_id,'minimum',q.minimum_capacity,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    SELECT h.status INTO state FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1;
    IF state='blocked' THEN RETURN 'blocked'; END IF;
    IF state IS NULL THEN RETURN 'status_unknown'; END IF;
    -- Bezet: gekozen in een andere open lotstap of gepland op een lopende job order.
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $$;


-- Kon dit middel op het gemelde moment voor deze vereiste worden gebruikt? NULL = ja, anders de reden.
-- Geblokkeerd gaat vóór elke andere reden (D167, G-169-B6 S01). Soort, gebied en capaciteit zoals nu vastgelegd (die
-- veranderen niet met de tijd van het werk); gekozen in een andere open lotstap op het gemelde moment. Een lopende job
-- order met dit middel nu: niet zeker.
CREATE OR REPLACE FUNCTION lot_contract_equipment_problem_at(p_reg uuid,p_requirement text,p_equipment uuid,p_at timestamptz)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE now_ text; started timestamptz;
BEGIN
    IF lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at) THEN RETURN 'blocked'; END IF;
    IF p_at IS NULL OR NOT isfinite(p_at) OR p_at>clock_timestamp()+interval '15 minutes' THEN RETURN 'time'; END IF;
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF started IS NULL OR p_at<started-interval '15 minutes' THEN RETURN 'time'; END IF;
    now_:=lot_contract_equipment_problem(p_reg,p_requirement,p_equipment);
    IF now_ IN ('requirement_unknown','class','area','capacity','capacity_unknown','status_unknown') THEN
        RETURN CASE WHEN now_='requirement_unknown' THEN 'other_requirement' ELSE now_ END;
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg
                 AND coalesce(u.device_at,u.recorded_at)<=p_at
                 AND (r.status='open' OR (r.afgerond_op IS NOT NULL AND r.afgerond_op>p_at)))
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $$;


CREATE OR REPLACE FUNCTION lot_contract_equipment_problem_text(p_problem text,p_equipment_code text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE p_problem
        WHEN 'unknown_equipment' THEN 'Middel '||p_equipment_code||' is onbekend'
        WHEN 'other_requirement' THEN 'Middel '||p_equipment_code||' is in deze stap al gekozen voor een andere eis'
        WHEN 'enough' THEN 'Voor deze eis zijn al genoeg middelen vastgelegd'
        WHEN 'time' THEN 'Het gemelde moment klopt niet met de stap'
        WHEN 'class' THEN 'Middel '||p_equipment_code||' is niet van de gevraagde soort'
        WHEN 'area' THEN 'Middel '||p_equipment_code||' staat niet in het gebied van dit lot'
        WHEN 'capacity' THEN 'Middel '||p_equipment_code||' heeft te weinig capaciteit'
        WHEN 'capacity_unknown' THEN 'De capaciteit van middel '||p_equipment_code||' is niet vastgelegd'
        WHEN 'blocked' THEN 'Middel '||p_equipment_code||' was geblokkeerd tijdens deze stap'
        WHEN 'status_unknown' THEN 'De technische status van middel '||p_equipment_code||' is niet vastgelegd'
        WHEN 'in_use' THEN 'Middel '||p_equipment_code||' was op dat moment (mogelijk) elders in gebruik'
        ELSE 'Middel '||p_equipment_code||' kon niet worden bevestigd' END
$$;


-- Middel kiezen voor een open lotstap (persoonlijk, idempotent per verzoek-ID).
CREATE OR REPLACE FUNCTION lot_contract_equipment_select(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
    p_device_at timestamptz,p_operator uuid,p_pc uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; r stapregistratie%ROWTYPE; q record; eq uuid; problem text; prev lot_contract_equipment_use%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    SELECT * INTO prev FROM lot_contract_equipment_use WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_id,prev.selected_by)
           IS DISTINCT FROM (p_reg,p_requirement,eq,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Middelen kiezen kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    IF eq IS NULL THEN RAISE EXCEPTION 'Onbekend middel %', p_equipment_code USING ERRCODE='23503'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq) THEN
        RETURN jsonb_build_object('status','already_chosen');
    END IF;
    IF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
        RAISE EXCEPTION 'Voor % zijn al genoeg middelen gekozen', p_requirement USING ERRCODE='23514';
    END IF;
    -- Andere keuzes voor hetzelfde middel wachten op elkaar.
    PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
    problem:=lot_contract_equipment_problem(p_reg,p_requirement,eq);
    IF problem IS NOT NULL THEN
        RAISE EXCEPTION '%', CASE problem
            WHEN 'class' THEN 'Middel '||p_equipment_code||' is niet van de gevraagde soort'
            WHEN 'area' THEN 'Middel '||p_equipment_code||' staat niet in het gebied van dit lot'
            WHEN 'capacity' THEN 'Middel '||p_equipment_code||' heeft te weinig capaciteit'
            WHEN 'capacity_unknown' THEN 'De capaciteit van middel '||p_equipment_code||' is niet vastgelegd'
            WHEN 'blocked' THEN 'Middel '||p_equipment_code||' is geblokkeerd'
            WHEN 'status_unknown' THEN 'De technische status van middel '||p_equipment_code||' is onbekend. Vraag Maintenance om die vast te leggen'
            WHEN 'in_use' THEN 'Middel '||p_equipment_code||' is bezet'
            ELSE 'Middel '||p_equipment_code||' kan niet worden gekozen' END USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','chosen','id',p_id);
END $$;
