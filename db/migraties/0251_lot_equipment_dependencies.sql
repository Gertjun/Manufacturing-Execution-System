-- 0251 (D151, #159): middelen en afhankelijkheden in lotfasen.
-- Een lot heeft geen eigen planning. Bij een lotstap met een middelenvereiste kiest de operator bij de start
-- een middel van de juiste klasse, met voldoende capaciteit, in het gebied van het work request, niet
-- geblokkeerd en niet bezet; de keuze wordt per poging bewaard. Afronden kan pas als per vereiste het
-- gevraagde aantal middelen is gekozen. Afhankelijkheden tussen lotfasen zijn uitvoerbaar zolang ze de
-- receptvolgorde volgen (de lotroute loopt in die volgorde); een tegengestelde afhankelijkheid blokkeert de vrijgave.
SET search_path = fabriek, public;

CREATE TABLE lot_contract_equipment_use (
    id uuid PRIMARY KEY,
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    requirement_code text NOT NULL,
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    selected_by uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    pc_id uuid REFERENCES pc(id),
    device_at timestamptz CHECK (device_at IS NULL OR isfinite(device_at)),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (registration_id, equipment_id)
);
CREATE INDEX lot_contract_equipment_use_equipment_idx ON lot_contract_equipment_use(equipment_id);
COMMENT ON TABLE lot_contract_equipment_use IS
'D151: equipment chosen by the operator for one lot registration under a frozen lot contract, per requirement.';
CREATE TRIGGER lot_contract_equipment_use_immutable BEFORE UPDATE OR DELETE ON lot_contract_equipment_use
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
REVOKE ALL ON lot_contract_equipment_use FROM PUBLIC;

-- Bevroren middelenvereisten van de lotfase van een registratie (fase en hogere niveaus).
CREATE FUNCTION lot_contract_step_equipment(p_reg uuid)
RETURNS TABLE(requirement_code text,element_code text,description text,equipment_class_id uuid,equipment_class_code text,
    required_count integer,minimum_capacity numeric,capacity_unit_id uuid,capacity_property_definition_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT q->>'code',q->>'element_code',q->>'description',(q->>'equipment_class_id')::uuid,q->>'equipment_class_code',
           (q->>'required_count')::integer,(q->>'minimum_capacity')::numeric,(q->>'capacity_unit_id')::uuid,
           (q->>'capacity_property_definition_id')::uuid
      FROM jsonb_array_elements(coalesce(lot_contract_registration_requirements(p_reg)->'equipment_requirements','[]'::jsonb)) q
$$;
COMMENT ON FUNCTION lot_contract_step_equipment(uuid) IS
'D151: frozen equipment requirements of the lot phase of one exact lot registration.';

-- Is dit middel op dit moment bruikbaar voor deze vereiste? NULL = ja, anders de reden.
CREATE FUNCTION lot_contract_equipment_problem(p_reg uuid,p_requirement text,p_equipment uuid)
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
    -- Bezet: gekozen in een andere open lotstap of gepland op een lopende job order.
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $$;
COMMENT ON FUNCTION lot_contract_equipment_problem(uuid,text,uuid) IS
'D151: why an equipment cannot be chosen now for a lot requirement (class, area, capacity, blocked, in use); NULL when it can.';

-- Vereisten met keuzes en kandidaten voor het invoerscherm.
CREATE FUNCTION lot_contract_equipment_options(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('requirement_code',q.requirement_code,'element_code',q.element_code,
        'description',q.description,'required_count',q.required_count,
        'chosen',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name)
                ORDER BY e.code) FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id
                WHERE u.registration_id=p_reg AND u.requirement_code=q.requirement_code),'[]'::jsonb),
        'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
                'problem',lot_contract_equipment_problem(p_reg,q.requirement_code,e.id)) ORDER BY e.code)
                FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                WHERE NOT EXISTS (SELECT 1 FROM lot_contract_equipment_use u WHERE u.registration_id=p_reg AND u.equipment_id=e.id)),'[]'::jsonb))
        ORDER BY q.requirement_code),'[]'::jsonb)
      FROM lot_contract_step_equipment(p_reg) q
$$;
COMMENT ON FUNCTION lot_contract_equipment_options(uuid) IS
'D151: per frozen lot equipment requirement the chosen equipment and the candidates with the reason they cannot be chosen.';

-- Middel kiezen voor een open lotstap (persoonlijk, idempotent per verzoek-ID).
CREATE FUNCTION lot_contract_equipment_select(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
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
            WHEN 'in_use' THEN 'Middel '||p_equipment_code||' is bezet'
            ELSE 'Middel '||p_equipment_code||' kan niet worden gekozen' END USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','chosen','id',p_id);
END $$;
COMMENT ON FUNCTION lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid) IS
'D151: personal choice of one equipment for a frozen lot requirement of an open lot registration.';
REVOKE ALL ON FUNCTION lot_contract_step_equipment(uuid),lot_contract_equipment_problem(uuid,text,uuid),
    lot_contract_equipment_options(uuid),lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid) FROM PUBLIC;

-- Middelen en afhankelijkheden in lotfasen zijn uitvoerbaar (D151).
-- Massaschaling op de batchmassa geldt in alle lotfasen (D148).
-- Bij vorming: parameters en schaalregels zijn nu uitvoerbaar. Instructies, middelen, personeel,
-- afhankelijkheden en materialen in lotfasen nog niet; massaschaling alleen in de vormingsfase.
CREATE OR REPLACE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_contract->'lot_applications')=0
       OR p_contract->'lot_applications'->0->>'source_step_id' IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text THEN
        RAISE EXCEPTION 'Exacte vormingstoepassing vereist' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'materials'->'materials'->'applications') a(item)
               WHERE a.item->'materials' IS DISTINCT FROM '[]'::jsonb) THEN
        RAISE EXCEPTION 'Materialen in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
               WHERE r.item->>'basis'='measured_mass'
                 AND r.item->>'aggregation' IS DISTINCT FROM 'sum_participating_batches') THEN
        RAISE EXCEPTION 'Massaschaling op een lotmeting wordt nog niet ondersteund' USING ERRCODE='55000';
    END IF;
END $$;

-- Afronden pas met alle bevestigingen en, in een lotstap, de gekozen middelen (D148, D151).
-- U1: afronden pas met alle bevestigingen. Papier (nalevering) is zelf het bewijs.
CREATE OR REPLACE FUNCTION control_recipe_completion_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE missing text;
BEGIN
    IF NEW.status<>'afgerond' OR OLD.status<>'open' OR NEW.nageleverd_door IS NOT NULL THEN RETURN NEW; END IF;
    -- D148: lotstap volgens het bevroren lotcontract.
    IF NEW.batch_id IS NULL THEN
        SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
          FROM lot_contract_step_instructions(NEW.id) x
         WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation c
                WHERE c.registration_id=NEW.id AND c.instruction_code=x.code);
        IF missing IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
        END IF;
        -- D151: per middelenvereiste het gevraagde aantal gekozen middelen.
        SELECT string_agg(x.requirement_code,', ' ORDER BY x.requirement_code) INTO missing
          FROM lot_contract_step_equipment(NEW.id) x
         WHERE x.required_count>(SELECT count(*) FROM lot_contract_equipment_use u
                                  WHERE u.registration_id=NEW.id AND u.requirement_code=x.requirement_code);
        IF missing IS NOT NULL THEN
            RAISE EXCEPTION 'Nog geen middel gekozen: %', missing USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
      FROM control_recipe_step_instructions(NEW.id) x
     WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation c
            WHERE c.stapregistratie_id=NEW.id AND c.instruction_code=x.code);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

-- Lotstap toont haar bevroren instructies (D148) en de middelenkeuze (D151).
-- control_recipe_registration: ook voor een lotregistratie met bevroren lotcontract (D148).
-- Project immutable batch application identity using the same evidence as attempt history.
-- The captured registration snapshot can differ from the snapshot requested at start.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_registration(p_reg uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    -- D148: een lotregistratie toont het bevroren lotcontract in dezelfde vorm.
    SELECT jsonb_build_object('code','LCR-'||n.lotnummer,'revision',1,'baseline','start',
        'occurrence',jsonb_build_object('element_code',e.code,'element_name',e.name),
        'occurrence_identity',NULL,'current_revision',1,
        'fields',coalesce((SELECT jsonb_agg(lot_contract_field(p_reg,(x.item->>'field_id')::uuid)
                    ||jsonb_build_object('veld_code',x.item->'definition'->'binding'->>'code')
                    ORDER BY x.item->'definition'->'binding'->>'code')
                 FROM jsonb_array_elements(lot_contract_registration_parameters(p_reg)->'parameters') x(item)),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM lot_contract_step_instructions(p_reg) i
                 LEFT JOIN lot_contract_instruction_confirmation k ON k.registration_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',u.requirement_code,'equipment_code',e.code,
                 'status',coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.id ORDER BY h.revision DESC LIMIT 1),'available'))
                 ORDER BY u.requirement_code,e.code)
                 FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id WHERE u.registration_id=p_reg),'[]'::jsonb),
        'equipment_options',lot_contract_equipment_options(p_reg),'held',false)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN lot n ON n.id=a.lot_id JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
     WHERE t.registration_id=p_reg
    UNION ALL
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'occurrence',(SELECT jsonb_build_object('element_code',cs.element_code,'element_name',cs.element_name)
            FROM control_recipe_execution_step es JOIN control_recipe_step cs ON cs.id=es.control_recipe_step_id
            WHERE es.execution_link_id=l.id AND cs.revision_id=r.id),
        'occurrence_identity',(SELECT jsonb_build_object(
            'revision_id',r.id,'snapshot_id',x.control_recipe_step_id,'occurrence_id',x.occurrence_id)
            FROM control_recipe_execution_step es
            JOIN control_recipe_step_occurrence x
              ON x.control_recipe_step_id=es.control_recipe_step_id AND x.revision_id=r.id
            JOIN control_recipe_registration_attempt a
              ON a.registration_id=l.stapregistratie_id AND a.batch_id=x.batch_id
             AND a.procedural_element_id=x.occurrence_id
            WHERE es.execution_link_id=l.id),
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_registration_parameters(p_reg) p),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM control_recipe_step_instructions(p_reg) i
                 LEFT JOIN control_recipe_instruction_confirmation k ON k.stapregistratie_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                 ORDER BY e.requirement_code,e.equipment_code)
                 FROM control_recipe_registration_equipment(p_reg) e),'[]'::jsonb),
        'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=c.batch_id AND h.released_at IS NULL))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
       AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
$function$;

-- Vrijgaveblokkade voor een nog niet ondersteunde massagrondslag (D148) of lotmateriaalschaling (D149).
CREATE OR REPLACE FUNCTION recipe_lot_contract_blockers(p_version uuid)
RETURNS TABLE(code text,record_id uuid,detail text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT id,required,ARRAY[position] AS positions FROM recipe_procedural_element
        WHERE recipe_version_id=p_version AND parent_id IS NULL
        UNION ALL
        SELECT e.id,t.required AND e.required,t.positions||e.position
        FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id
        WHERE e.recipe_version_id=p_version
    ), phases AS (
        SELECT b.id AS binding_id,b.procedural_element_id,b.processtap_id,b.execution_level,t.required,t.positions
        FROM recipe_step_binding b JOIN tree t ON t.id=b.procedural_element_id
        WHERE b.recipe_version_id=p_version
    ), first_lot AS (
        SELECT * FROM phases WHERE execution_level='lot' ORDER BY positions LIMIT 1
    ), formation AS (
        SELECT * FROM recipe_lot_formation WHERE recipe_version_id=p_version
    ), scales AS (
        SELECT * FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version
    )
    SELECT 'lot_formation_invalid',p_version,'Wijs de eerste verplichte lottoepassing aan voor lotvorming'
    WHERE NOT EXISTS (SELECT 1 FROM formation f JOIN first_lot l ON l.binding_id=f.step_binding_id WHERE l.required)
    UNION ALL
    SELECT 'lot_parameter_scale_missing',l.id,'Een lotgrens vereist een expliciete schaalgrondslag'
    FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
    JOIN phases ph ON ph.procedural_element_id=p.procedural_element_id AND ph.execution_level='lot'
    WHERE l.recipe_version_id=p_version AND NOT EXISTS (
        SELECT 1 FROM scales s WHERE s.parameter_id=l.parameter_id AND s.category=l.category)
    UNION ALL
    SELECT 'lot_parameter_scale_unsupported',s.id,'Massaschaling op een meting tijdens het lot wordt nog niet ondersteund; kies de massa van de deelnemende batches'
    FROM scales s WHERE s.basis='measured_mass' AND s.aggregation IS DISTINCT FROM 'sum_participating_batches'
    UNION ALL
    -- D149: een materiaal in een lotfase heeft (nog) alleen een vaste hoeveelheid.
    SELECT 'lot_material_scaling_unsupported',m.id,'Materiaal '||m.code||' in een lotfase: alleen een vaste hoeveelheid wordt ondersteund'
    FROM recipe_material_requirement m JOIN phases ph ON ph.procedural_element_id=m.procedural_element_id AND ph.execution_level='lot'
    WHERE m.recipe_version_id=p_version AND m.scaling<>'fixed'
    UNION ALL
    -- D151: een afhankelijkheid met een lotfase volgt de receptvolgorde; de lotroute loopt in die volgorde.
    SELECT 'lot_dependency_order',d.id,'Afhankelijkheid tegen de receptvolgorde in bij een lotfase'
    FROM recipe_dependency d JOIN phases a ON a.procedural_element_id=d.predecessor_id
    JOIN phases b ON b.procedural_element_id=d.successor_id
    WHERE d.recipe_version_id=p_version AND 'lot' IN (a.execution_level,b.execution_level)
      AND (a.positions>=b.positions OR (a.execution_level='lot' AND b.execution_level='batch'))
    UNION ALL
    SELECT 'lot_parameter_scale_invalid',s.id,'Lotgrondslag, norm of meetbron is ongeldig'
    FROM scales s JOIN recipe_parameter p ON p.id=s.parameter_id
    LEFT JOIN phases target ON target.procedural_element_id=p.procedural_element_id
    LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
    LEFT JOIN phases source_phase ON source_phase.procedural_element_id=source.procedural_element_id
    LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=p_version AND field.parameter_id=source.id
    LEFT JOIN measurement_unit unit ON unit.id=s.mass_unit_id
    LEFT JOIN quantity_kind kind ON kind.id=unit.quantity_kind_id
    LEFT JOIN quantity_dimension dim ON dim.id=kind.dimension_id
    WHERE target.execution_level IS DISTINCT FROM 'lot'
       OR (s.basis='batch_count' AND NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version))
       OR (s.basis='measured_mass' AND (
            source_phase.positions IS NULL OR source_phase.positions>=target.positions
            OR source_phase.required IS DISTINCT FROM true OR source.required IS DISTINCT FROM true
            OR source.measurement_unit_id IS DISTINCT FROM s.mass_unit_id
            OR source.unit IS DISTINCT FROM unit.symbol OR field.veld_eenheid IS DISTINCT FROM unit.symbol
            OR field.veld_processtap_id IS DISTINCT FROM source_phase.processtap_id
            OR kind.value_semantics IS DISTINCT FROM 'ratio'
            OR ROW(dim.length_exp,dim.mass_exp,dim.time_exp,dim.current_exp,dim.temperature_exp,dim.amount_exp,dim.luminous_exp)
                IS DISTINCT FROM ROW(0,1,0,0,0,0,0)
            OR source_phase.execution_level IS DISTINCT FROM
                CASE s.aggregation WHEN 'sum_participating_batches' THEN 'batch' ELSE 'lot' END
       ))
$$;
