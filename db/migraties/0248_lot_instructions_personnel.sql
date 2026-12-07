-- 0248 (WP5, D148, #159): werkinstructies en personeelsvereisten in lotfasen.
-- De bevroren lotprocedure bevat per lotfase de instructies en kwalificaties uit het vrijgegeven recept.
-- Een lotstap toont de instructies; wie een instructie met bevestigingsplicht niet bevestigt, kan de stap
-- niet afronden. Wie een lotstap start of afrondt, heeft een geldige kwalificatie nodig; het bewijs wordt
-- per handeling bewaard. Middelenvereisten in lotfasen blokkeren de vorming nog (#159).
SET search_path = fabriek, public;

CREATE TABLE lot_contract_instruction_confirmation (
    id uuid PRIMARY KEY,
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    instruction_code text NOT NULL,
    element_code text NOT NULL,
    shown_text text NOT NULL CHECK (char_length(shown_text) BETWEEN 1 AND 4000),
    confirmed_by uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    pc_id uuid REFERENCES pc(id),
    device_at timestamptz CHECK (device_at IS NULL OR isfinite(device_at)),
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (registration_id, instruction_code)
);
COMMENT ON TABLE lot_contract_instruction_confirmation IS
'D148: confirmed instruction of a lot registration under a frozen lot contract, with the text as shown.';
CREATE TRIGGER lot_contract_instruction_confirmation_immutable BEFORE UPDATE OR DELETE ON lot_contract_instruction_confirmation
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE TABLE lot_contract_qualification_check (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    requirement_code text NOT NULL,
    qualification_code text NOT NULL,
    performer_id uuid NOT NULL REFERENCES gebruiker(id),
    action text NOT NULL CHECK (action IN ('start','complete')),
    action_at timestamptz NOT NULL,
    personnel_qualification_id uuid NOT NULL REFERENCES personnel_qualification(id),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (registration_id, requirement_code, action)
);
COMMENT ON TABLE lot_contract_qualification_check IS
'D148: qualification used per start or completion of a lot registration under a frozen lot contract.';
CREATE TRIGGER lot_contract_qualification_check_immutable BEFORE UPDATE OR DELETE ON lot_contract_qualification_check
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
REVOKE ALL ON lot_contract_instruction_confirmation, lot_contract_qualification_check FROM PUBLIC;

-- Bevroren vereisten (instructies, personeel) van de lotfase van een registratie.
CREATE OR REPLACE FUNCTION lot_contract_registration_requirements(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.evidence->'candidate'->'requirements'->'requirements'->'applications'->(a.position-1)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN lot_contract_snapshot s ON s.lot_id=a.lot_id
     WHERE t.registration_id=p_reg
$$;
COMMENT ON FUNCTION lot_contract_registration_requirements(uuid) IS
'D148: frozen instructions and personnel requirements of the lot phase of one exact lot registration; NULL when not a lot contract registration.';

CREATE OR REPLACE FUNCTION lot_contract_step_instructions(p_reg uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',i->>'element_code'=e.code,(i->>'position')::integer,i->>'text',
           coalesce((i->>'confirmation_required')::boolean,false)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
      CROSS JOIN LATERAL jsonb_array_elements(coalesce(lot_contract_registration_requirements(p_reg)->'instructions','[]'::jsonb)) i
     WHERE t.registration_id=p_reg
$$;
COMMENT ON FUNCTION lot_contract_step_instructions(uuid) IS
'D148: frozen instructions of the lot phase of one exact lot registration, shaped as control_recipe_step_instructions.';
REVOKE ALL ON FUNCTION lot_contract_registration_requirements(uuid),lot_contract_step_instructions(uuid) FROM PUBLIC;

-- Kwalificatietoets bij het vastleggen van de poging (start, ook bij vorming) en bij afronden door een ander.
CREATE OR REPLACE FUNCTION lot_contract_qualification_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE reg stapregistratie%ROWTYPE; registration uuid; performer uuid; act text; at timestamptz; q jsonb; pq uuid;
BEGIN
    IF TG_TABLE_NAME='lot_contract_attempt' THEN
        registration:=NEW.registration_id;
        SELECT * INTO reg FROM stapregistratie WHERE id=registration;
        act:='start'; at:=coalesce(reg.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=reg.operator_id;
    ELSE
        IF NOT (OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id)
           OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
            RETURN NULL;
        END IF;
        registration:=NEW.id; act:='complete'; at:=NEW.afgerond_op;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    END IF;
    FOR q IN SELECT x FROM jsonb_array_elements(coalesce(lot_contract_registration_requirements(registration)->'personnel','[]'::jsonb)) x LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q->>'qualification_code' USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q->>'qualification_code' AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze lotstap', q->>'qualification_description', q->>'qualification_code' USING ERRCODE='42501';
        END IF;
        INSERT INTO lot_contract_qualification_check(registration_id,requirement_code,qualification_code,performer_id,action,action_at,personnel_qualification_id)
        VALUES (registration,q->>'code',q->>'qualification_code',performer,act,at,pq)
        ON CONFLICT (registration_id,requirement_code,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION lot_contract_qualification_guard() FROM PUBLIC;
CREATE TRIGGER lot_contract_qualification_start AFTER INSERT ON lot_contract_attempt
    FOR EACH ROW EXECUTE FUNCTION lot_contract_qualification_guard();
CREATE TRIGGER lot_contract_qualification_complete AFTER UPDATE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION lot_contract_qualification_guard();


-- Instructie bevestigen: ook voor een lotstap volgens het bevroren lotcontract (D148).
CREATE OR REPLACE FUNCTION control_recipe_instruction_confirm(p_id uuid,p_reg uuid,p_code text,p_shown_text text,p_device_at timestamptz,
    p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prev control_recipe_instruction_confirmation%ROWTYPE; r stapregistratie%ROWTYPE; j uuid; rev uuid; i record;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_code IS NULL OR p_shown_text IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, instructie en getoonde tekst vereist' USING ERRCODE='22023';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation WHERE id=p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.id=p_id AND x.registration_id=p_reg
                       AND x.instruction_code=p_code AND x.confirmed_by=actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO prev FROM control_recipe_instruction_confirmation WHERE id=p_id;
    IF FOUND THEN
        IF prev.stapregistratie_id<>p_reg OR prev.instruction_code<>p_code OR prev.confirmed_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Registratie bestaat niet' USING ERRCODE='23503'; END IF;
    -- D148: een lotstap volgens het bevroren lotcontract.
    IF EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        IF EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
                   AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
            RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
        END IF;
        SELECT * INTO i FROM lot_contract_step_instructions(p_reg) x WHERE x.code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
        IF NOT i.confirmation_required THEN
            RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
        END IF;
        IF i.text IS DISTINCT FROM p_shown_text THEN
            RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
        END IF;
        IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.registration_id=p_reg AND x.instruction_code=p_code) THEN
            RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM lot_contract_instruction_confirmation x
                WHERE x.registration_id=p_reg AND x.instruction_code=p_code));
        END IF;
        IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
        IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
            RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,
            confirmed_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
            CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
        RETURN jsonb_build_object('status','confirmed','id',p_id);
    END IF;
    SELECT l.revision_id INTO rev FROM control_recipe_execution_link l WHERE l.stapregistratie_id=p_reg;
    IF rev IS NULL THEN RAISE EXCEPTION 'Deze stap heeft geen instructies uit een Control Recipe' USING ERRCODE='55000'; END IF;
    SELECT c.job_order_id INTO j FROM control_recipe c WHERE c.batch_id=r.batch_id;
    IF NOT control_recipe_change_permits(actor,'execution.record',j) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch uit te voeren' USING ERRCODE='42501';
    END IF;
    SELECT * INTO i FROM control_recipe_step_instructions(p_reg) x WHERE x.code=p_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
    IF NOT i.confirmation_required THEN
        RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
    END IF;
    IF i.text IS DISTINCT FROM p_shown_text THEN
        RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation x WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code) THEN
        RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM control_recipe_instruction_confirmation x
            WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code));
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    INSERT INTO control_recipe_instruction_confirmation(id,stapregistratie_id,revision_id,instruction_code,element_code,shown_text,
        confirmed_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,rev,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','confirmed','id',p_id);
END $$;


-- Afronden pas met alle bevestigingen, ook in een lotstap (D148).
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


-- Lotstap toont haar bevroren instructies (D148).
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
        'equipment','[]'::jsonb,'held',false)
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


-- Instructies en personeel in lotfasen zijn uitvoerbaar (D148).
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
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'requirements'->'requirements'->'applications') a(item)
               WHERE a.item->'equipment_requirements' IS DISTINCT FROM '[]'::jsonb)
       OR p_contract->'requirements'->'requirements'->'dependencies' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Middelenvereisten of afhankelijkheden in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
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
REVOKE ALL ON FUNCTION lot_contract_formation_execution_check(jsonb) FROM PUBLIC;

-- Middelen- en personeelsvereisten die alleen lotfasen raken, horen niet bij de planning van een job order
-- (een batch voert ze niet uit); het lot toetst ze zelf (D148).
CREATE OR REPLACE FUNCTION recipe_element_lot_only(p_element uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE sub AS (
        SELECT id FROM recipe_procedural_element WHERE id=p_element
        UNION ALL
        SELECT e.id FROM recipe_procedural_element e JOIN sub ON e.parent_id=sub.id
    )
    SELECT p_element IS NOT NULL
       AND EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id)
       AND NOT EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id
                        WHERE b.execution_level IS DISTINCT FROM 'lot')
$$;
COMMENT ON FUNCTION recipe_element_lot_only(uuid) IS
'D148: true when the recipe element only covers lot-level phases, so its requirements are not planned per job order.';
REVOKE ALL ON FUNCTION recipe_element_lot_only(uuid) FROM PUBLIC;


-- Planning: alleen vereisten van batchfasen (D148).
-- ---------------------------------------------------------------------
-- Middelen- en personeelstoets per job order. p_dispatch=false geeft planningswaarschuwingen
-- (inclusief overlap met nog niet vrijgegeven werk); true geeft vrijgaveblokkades.
-- Onbekende capaciteit blijft onbekend en is nooit 'voldoende'.
-- ---------------------------------------------------------------------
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


-- Job order: alleen vereisten van batchfasen tonen (D148).
-- Detail van één batch: vereisten, bezetting, kandidaten, waarschuwingen, vrijgavehistorie
-- en responses (projectie op batch en statushistorie).
CREATE OR REPLACE FUNCTION planning_job_detail(p_job uuid) RETURNS jsonb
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
            FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
        'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'qualification_code',q.qualification_code,
                'qualification_description',q.qualification_description,'required_count',q.required_count,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'user_name',g.gebruikersnaam))
                    FROM job_order_personnel_plan p LEFT JOIN gebruiker g ON g.id=p.user_id
                   WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.gebruikersnaam) ORDER BY g.gebruikersnaam)
                    FROM gebruiker g WHERE planning_qualified(g.id,q.qualification_code,j.planned_start)),'[]')) ORDER BY q.code)
            FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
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
