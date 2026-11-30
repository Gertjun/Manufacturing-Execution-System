-- Migratie 0183: procedure-uitvoering met instructies, middelen, vasthouden en ISA-88-status (#121, D128).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §19.
--   U1: bevestigingsplichtige instructies van de stap (receptfase en hogere niveaus) worden per
--       stapregistratie bevestigd met de getoonde tekst; afronden zonder bevestiging wordt geweigerd.
--       Nageleverde stappen (papier) zijn uitgezonderd: het papier is het bewijs.
--   U2: bij de start van iedere stap mag geen voor die receptfase toegewezen middel geblokkeerd zijn.
--   U3: de ploegleider houdt een gestarte batch vast (reden en wachtwoord); dan start geen nieuwe stap,
--       lopende stappen mogen worden afgerond; vrijgeven heft het op. Los van de kwaliteitsbeoordeling.
--   U4: afgeleide ISA-88-status per batch. Na de laatste verplichte gekoppelde receptfase (of bij een
--       lot) gaat de job order naar completed; bij afkeur naar cancelled met reden.
-- Geen procesbesturing: het MES legt vast wat moet en wat gebeurde.
SET search_path = fabriek, public;

-- Vasthouden gebruikt de bestaande permission execution.hold (Shift Supervisor, Manufacturing Manager); geen nieuwe rol.

-- U4: een gestarte job order kan worden geannuleerd (afkeur van de batch).
ALTER TABLE job_order_status_history DROP CONSTRAINT job_order_status_history_check;
ALTER TABLE job_order_status_history ADD CONSTRAINT job_order_status_history_check CHECK (
    (from_status IS NULL AND to_status = 'planned' AND change_no = 0)
    OR (from_status, to_status) IN (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),
                                    ('dispatched','in_execution'),('in_execution','completed'),('in_execution','cancelled')));

CREATE OR REPLACE FUNCTION job_order_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE wr work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; effective uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Job order wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Jobcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe job order start als gepland' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('JO', NEW.created_at);
    ELSE
        IF (NEW.id, NEW.code, NEW.work_request_id, NEW.created_at, NEW.created_by)
           IS DISTINCT FROM (OLD.id, OLD.code, OLD.work_request_id, OLD.created_at, OLD.created_by) THEN
            RAISE EXCEPTION 'Identiteit van een job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.change_no <> OLD.change_no + 1 THEN
            RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
        END IF;
        IF OLD.status IN ('completed','cancelled') THEN
            RAISE EXCEPTION 'Afgeronde of geannuleerde job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
            (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),('dispatched','in_execution'),
             ('in_execution','completed'),('in_execution','cancelled')) THEN
            RAISE EXCEPTION 'Ongeldige statusovergang job order' USING ERRCODE='22023';
        END IF;
        -- 0183: einde van een gestarte job order alleen door de uitvoering zelf (U4).
        IF OLD.status = 'in_execution' AND NEW.status <> OLD.status
           AND coalesce(current_setting('fabriek.execution_end',true),'') <> 'on' THEN
            RAISE EXCEPTION 'Een gestarte job order eindigt alleen via de uitvoering van de batch' USING ERRCODE='55000';
        END IF;
        -- D121: materiële wijziging van vrijgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> 'planned' OR (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start)
           IS NOT DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start) THEN
            RETURN NEW;
        END IF;
    END IF;
    -- Serialiseer per toekomstig lot voor de compatibiliteitscontrole.
    SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    IF wr.status <> 'planned' THEN
        RAISE EXCEPTION 'Work request is niet meer in planning' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = wr.production_order_id;
    IF o.status <> 'released' THEN
        RAISE EXCEPTION 'Productieorder is niet vrijgegeven voor planning' USING ERRCODE='55000';
    END IF;
    ctx := planning_release_context(NEW.recipe_release_id);
    IF ctx.product_id IS NULL THEN RAISE EXCEPTION 'Onbekende receptvrijgave' USING ERRCODE='23503'; END IF;
    IF ctx.product_id <> o.product_id THEN
        RAISE EXCEPTION 'Recept hoort bij een ander product dan de order' USING ERRCODE='23514';
    END IF;
    effective := recipe_effective_release(ctx.master_recipe_id, NEW.planned_start, clock_timestamp());
    IF effective IS DISTINCT FROM ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Receptrevisie is op het geplande begin niet de effectieve vrijgave' USING ERRCODE='23514';
    END IF;
    IF ctx.unit_id IS NULL OR ctx.unit_id <> NEW.measurement_unit_id THEN
        RAISE EXCEPTION 'Eenheid moet de eenheid van de referentieformule zijn; geen omzetting' USING ERRCODE='23514';
    END IF;
    IF EXISTS (
        SELECT 1 FROM job_order j JOIN recipe_release r ON r.id = j.recipe_release_id
         JOIN recipe_compatibility_rule c ON (c.recipe_version_id = r.recipe_version_id AND c.other_recipe_version_id = ctx.recipe_version_id)
                                          OR (c.other_recipe_version_id = r.recipe_version_id AND c.recipe_version_id = ctx.recipe_version_id)
         WHERE j.work_request_id = NEW.work_request_id AND j.status <> 'cancelled' AND j.id <> NEW.id) THEN
        RAISE EXCEPTION 'Receptrevisies zijn expliciet incompatibel binnen één lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

-- Elementcodes die bij een stap horen: de gekoppelde receptfase(n) en alle hogere niveaus daarboven.
CREATE FUNCTION control_recipe_step_scope(p_rev uuid,p_stap uuid) RETURNS text[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT e.id,e.parent_id,e.code FROM control_recipe_step s JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
         WHERE s.revision_id=p_rev AND s.processtap_id=p_stap
        UNION
        SELECT e.id,e.parent_id,e.code FROM up JOIN recipe_procedural_element e ON e.id=up.parent_id)
    SELECT coalesce(array_agg(DISTINCT code ORDER BY code),'{}') FROM up
$$;

-- Instructies van een stapregistratie, uit de revisie die bij de start gold (klasse 2 kan alleen vóór de start).
CREATE FUNCTION control_recipe_step_instructions(p_reg uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',
           EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=l.revision_id AND s.processtap_id=r.processtap_id
                    AND s.element_code=i->>'element_code'),
           (i->>'position')::integer,i->>'text',(i->>'confirmation_required')::boolean
      FROM stapregistratie r JOIN control_recipe_execution_link l ON l.stapregistratie_id=r.id
      JOIN control_recipe_revision v ON v.id=l.revision_id
      CROSS JOIN LATERAL jsonb_array_elements(v.instructions) i
     WHERE r.id=p_reg AND i->>'element_code'=ANY(control_recipe_step_scope(l.revision_id,r.processtap_id))
$$;

-- Middelen die voor de stap zijn toegewezen (eis bij de receptfase of een hoger niveau), met actuele status.
CREATE FUNCTION control_recipe_step_equipment(p_rev uuid,p_stap uuid)
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT q.code,e.code,(x->>'equipment_id')::uuid,x->>'equipment_code',
           coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=(x->>'equipment_id')::uuid
                      ORDER BY h.revision DESC LIMIT 1),'available')
      FROM control_recipe_revision v CROSS JOIN LATERAL jsonb_array_elements(v.equipment) x
      JOIN recipe_equipment_requirement q ON q.recipe_version_id=v.recipe_version_id AND q.code=x->>'requirement_code'
      JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE v.id=p_rev AND e.code=ANY(control_recipe_step_scope(p_rev,p_stap))
$$;

-- U1: bevestiging van een instructie, per stapregistratie, onveranderlijk.
CREATE TABLE control_recipe_instruction_confirmation (
    id uuid PRIMARY KEY,
    stapregistratie_id uuid NOT NULL REFERENCES stapregistratie(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    instruction_code text NOT NULL,
    element_code text NOT NULL,
    shown_text text NOT NULL CHECK (char_length(shown_text) BETWEEN 1 AND 4000),
    confirmed_by uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    pc_id uuid REFERENCES pc(id),
    device_at timestamptz CHECK (device_at IS NULL OR isfinite(device_at)),
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (stapregistratie_id, instruction_code)
);
COMMENT ON TABLE control_recipe_instruction_confirmation IS 'Bevestigde instructie per stapregistratie met de tekst zoals getoond (#121/U1, D128).';
CREATE TRIGGER control_recipe_instruction_confirmation_immutable BEFORE UPDATE OR DELETE ON control_recipe_instruction_confirmation
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION control_recipe_instruction_confirm(p_id uuid,p_reg uuid,p_code text,p_shown_text text,p_device_at timestamptz,
    p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prev control_recipe_instruction_confirmation%ROWTYPE; r stapregistratie%ROWTYPE; j uuid; rev uuid; i record;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_code IS NULL OR p_shown_text IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, instructie en getoonde tekst vereist' USING ERRCODE='22023';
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

-- U1: afronden pas met alle bevestigingen. Papier (nalevering) is zelf het bewijs.
CREATE FUNCTION control_recipe_completion_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE missing text;
BEGIN
    IF NEW.batch_id IS NULL OR NEW.status<>'afgerond' OR OLD.status<>'open' OR NEW.nageleverd_door IS NOT NULL THEN RETURN NEW; END IF;
    SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
      FROM control_recipe_step_instructions(NEW.id) x
     WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation c
            WHERE c.stapregistratie_id=NEW.id AND c.instruction_code=x.code);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_control_recipe_completion BEFORE UPDATE OF status ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION control_recipe_completion_guard();

-- U3: vasthouden van een gestarte batch door de ploegleider.
CREATE TABLE batch_execution_hold (
    id uuid PRIMARY KEY,
    batch_id uuid NOT NULL REFERENCES batch(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 2000),
    held_by uuid NOT NULL REFERENCES gebruiker(id),
    held_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    release_request_id uuid UNIQUE,
    release_reason text CHECK (release_reason IS NULL OR char_length(btrim(release_reason)) BETWEEN 3 AND 2000),
    released_by uuid REFERENCES gebruiker(id),
    released_at timestamptz,
    CHECK ((released_at IS NULL) = (released_by IS NULL) AND (released_at IS NULL) = (release_reason IS NULL)
           AND (released_at IS NULL) = (release_request_id IS NULL))
);
CREATE UNIQUE INDEX batch_execution_hold_open ON batch_execution_hold(batch_id) WHERE released_at IS NULL;
COMMENT ON TABLE batch_execution_hold IS 'Operationeel vasthouden van een gestarte batch (ISA-88 hold, #121/U3, D128); los van de kwaliteitsbeoordeling.';

CREATE FUNCTION batch_execution_hold_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Vasthouden wordt niet verwijderd' USING ERRCODE='55000'; END IF;
    IF OLD.released_at IS NOT NULL OR (NEW.id,NEW.batch_id,NEW.job_order_id,NEW.reason,NEW.held_by,NEW.held_at)
       IS DISTINCT FROM (OLD.id,OLD.batch_id,OLD.job_order_id,OLD.reason,OLD.held_by,OLD.held_at) THEN
        RAISE EXCEPTION 'Vasthouden is onveranderlijk; alleen eenmaal vrijgeven' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER batch_execution_hold_guard BEFORE UPDATE OR DELETE ON batch_execution_hold
    FOR EACH ROW EXECUTE FUNCTION batch_execution_hold_guard();

CREATE FUNCTION batch_hold_set(p_id uuid,p_batch uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev batch_execution_hold%ROWTYPE; cr control_recipe%ROWTYPE; j job_order%ROWTYPE; b batch%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO prev FROM batch_execution_hold WHERE id=p_id;
    IF FOUND THEN
        IF prev.batch_id<>p_batch OR prev.held_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe (exclusief tegen de start van een stap).
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch vast te houden' USING ERRCODE='42501';
    END IF;
    SELECT * INTO b FROM batch WHERE id=p_batch;
    IF j.status<>'in_execution' OR b.status NOT IN ('in_productie','in_beoordeling') THEN
        RAISE EXCEPTION 'Alleen een gestarte, lopende batch kan worden vastgehouden' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=p_batch AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Batch % wordt al vastgehouden', b.batchnummer USING ERRCODE='55000';
    END IF;
    INSERT INTO batch_execution_hold(id,batch_id,job_order_id,reason,held_by) VALUES (p_id,p_batch,j.id,btrim(p_reason),actor);
    RETURN jsonb_build_object('status','held','id',p_id);
END $$;

CREATE FUNCTION batch_hold_release(p_id uuid,p_hold uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; h batch_execution_hold%ROWTYPE; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_hold IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en vasthouden vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO h FROM batch_execution_hold WHERE id=p_hold;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend vasthouden' USING ERRCODE='23503'; END IF;
    IF h.release_request_id=p_id THEN
        IF h.released_by<>actor THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','id',h.id);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=h.batch_id;
    PERFORM 1 FROM job_order WHERE id=h.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    SELECT * INTO h FROM batch_execution_hold WHERE id=p_hold FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',h.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch vrij te geven' USING ERRCODE='42501';
    END IF;
    IF h.released_at IS NOT NULL THEN RAISE EXCEPTION 'Deze batch is al vrijgegeven' USING ERRCODE='55000'; END IF;
    UPDATE batch_execution_hold SET release_request_id=p_id,release_reason=btrim(p_reason),released_by=actor,released_at=clock_timestamp()
     WHERE id=p_hold;
    RETURN jsonb_build_object('status','released','id',h.id);
END $$;

-- U2 en U3 bij de start van iedere stap; kwalificaties zoals 0176/0181.
CREATE OR REPLACE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid; blocked text;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    -- 0181: gedeeld slot; een keuze, wijziging of vasthouden (exclusief slot) en de start van een stap kruisen elkaar niet.
    IF TG_OP='INSERT' THEN PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        -- U3: tijdens vasthouden start geen nieuwe stap (ook geen herbewerking of nalevering).
        IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=NEW.batch_id AND h.released_at IS NULL) THEN
            RAISE EXCEPTION 'De batch wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven' USING ERRCODE='55000';
        END IF;
        -- U2: geen geblokkeerd middel voor deze receptfase.
        SELECT string_agg(DISTINCT x.equipment_code,', ') INTO blocked FROM control_recipe_step_equipment(rev,NEW.processtap_id) x
         WHERE x.status='blocked';
        IF blocked IS NOT NULL THEN
            RAISE EXCEPTION 'Middel % is geblokkeerd; deze stap kan niet starten', blocked USING ERRCODE='55000';
        END IF;
        INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (NEW.id,rev);
        act:='start'; at:=coalesce(NEW.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.operator_id;
    ELSIF OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id THEN
        act:='complete'; at:=NEW.afgerond_op;
        SELECT revision_id INTO rev FROM control_recipe_execution_link WHERE stapregistratie_id=NEW.id;
        IF rev IS NULL THEN RETURN NULL; END IF;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    ELSE
        RETURN NULL;
    END IF;
    FOR q IN SELECT p.* FROM control_recipe_personnel_requirement p WHERE p.revision_id=rev AND (p.element_code IS NULL OR EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=rev AND s.element_code=p.element_code AND s.processtap_id=NEW.processtap_id)) LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q.qualification_code USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q.qualification_code AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze handeling', q.qualification_description, q.qualification_code USING ERRCODE='42501';
        END IF;
        INSERT INTO control_recipe_qualification_check(stapregistratie_id,revision_id,personnel_requirement_id,performer_id,action,action_at,result,personnel_qualification_id)
        VALUES (NEW.id,rev,q.id,performer,act,at,
                CASE WHEN cardinality(q.planned_user_ids)>0 AND NOT performer=ANY(q.planned_user_ids) THEN 'qualified_not_planned' ELSE 'qualified' END,pq)
        ON CONFLICT (stapregistratie_id,personnel_requirement_id,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;

-- U4: zijn alle verplichte gekoppelde receptfasen van de geldende revisie afgerond?
CREATE FUNCTION control_recipe_phases_complete(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL
                     -- nog niet afgerond, of een open herbewerking van dezelfde stap
                     AND (NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='afgerond')
                          OR EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='open')))
$$;

-- U4: einde van de job order. Zonder persoonlijk bewijs blijft de job order staan (de projectie toont de status).
CREATE FUNCTION control_recipe_job_end(p_batch uuid,p_to text,p_actor uuid,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    SELECT o.* INTO j FROM control_recipe c JOIN job_order o ON o.id=c.job_order_id WHERE c.batch_id=p_batch FOR UPDATE OF o;
    IF NOT FOUND OR j.status<>'in_execution' OR p_actor IS NULL THEN RETURN; END IF;
    PERFORM set_config('fabriek.execution_end','on',true);
    UPDATE job_order SET status=p_to,change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    PERFORM set_config('fabriek.execution_end','',true);
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (j.id,n,'in_execution',p_to,p_actor,p_reason);
END $$;

CREATE FUNCTION control_recipe_progress() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.batch_id IS NULL OR NEW.status<>'afgerond' OR OLD.status<>'open' THEN RETURN NULL; END IF;
    IF NOT EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.batch_id) THEN RETURN NULL; END IF;
    IF control_recipe_phases_complete(NEW.batch_id) THEN
        PERFORM control_recipe_job_end(NEW.batch_id,'completed',
            execution_session_actor(current_setting('fabriek.execution_proof',true)),NULL);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER stapregistratie_control_recipe_progress AFTER UPDATE OF status ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION control_recipe_progress();

-- Afkeur loopt altijd via een batchbesluit (0091): de beslisser en de reden komen uit dat besluit.
CREATE FUNCTION control_recipe_batch_rejected() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.besluit='afgekeurd' AND EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.batch_id) THEN
        PERFORM control_recipe_job_end(NEW.batch_id,'cancelled',NEW.besloten_door,left('Batch afgekeurd: '||btrim(NEW.reden),2000));
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER batch_besluit_control_recipe_end AFTER INSERT ON batch_besluit
    FOR EACH ROW EXECUTE FUNCTION control_recipe_batch_rejected();

-- In een lot (#104): voltooid; de job order volgt alleen met persoonlijk bewijs.
CREATE FUNCTION control_recipe_batch_end() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='in_lot' AND OLD.status<>'in_lot' AND EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.id) THEN
        PERFORM control_recipe_job_end(NEW.id,'completed',execution_session_actor(current_setting('fabriek.execution_proof',true)),NULL);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER batch_control_recipe_end AFTER UPDATE OF status ON batch
    FOR EACH ROW EXECUTE FUNCTION control_recipe_batch_end();

-- U4: afgeleide ISA-88-status (projectie, niet opgeslagen).
CREATE FUNCTION control_recipe_state(p_batch uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN b.status='afgekeurd' THEN 'aborted'
        WHEN j.status='cancelled' THEN 'cancelled'
        WHEN j.status='completed' OR b.status='in_lot' OR (j.status='in_execution' AND control_recipe_phases_complete(b.id)) THEN 'complete'
        WHEN j.status='in_execution' AND EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN 'held'
        WHEN j.status='in_execution' THEN 'running'
        WHEN j.status='dispatched' THEN 'ready'
        ELSE 'not_released' END
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id WHERE c.batch_id=p_batch
$$;

CREATE FUNCTION control_recipe_execution_state_json(p_batch uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'job_order_id',j.id,'job_order_code',j.code,
        'job_status',j.status,'control_recipe_code',c.code,'revision',r.revision,'state',control_recipe_state(b.id),
        'hold',(SELECT jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by WHERE h.batch_id=b.id AND h.released_at IS NULL),
        'holds',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam,
                  'release_reason',h.release_reason,'released_at',h.released_at,'released_by_name',gr.gebruikersnaam) ORDER BY h.held_at)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by LEFT JOIN gebruiker gr ON gr.id=h.released_by
                 WHERE h.batch_id=b.id),'[]'::jsonb),
        'phases',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                  'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,
                  'status',CASE WHEN s.processtap_id IS NULL THEN 'not_bound'
                    WHEN EXISTS (SELECT 1 FROM stapregistratie x WHERE x.batch_id=b.id AND x.processtap_id=s.processtap_id AND x.status='open') THEN 'running'
                    WHEN EXISTS (SELECT 1 FROM stapregistratie x WHERE x.batch_id=b.id AND x.processtap_id=s.processtap_id AND x.status='afgerond') THEN 'done'
                    ELSE 'open' END,
                  'blocked_equipment',(SELECT jsonb_agg(DISTINCT e.equipment_code) FROM control_recipe_step_equipment(r.id,s.processtap_id) e
                                        WHERE s.processtap_id IS NOT NULL AND e.status='blocked'))
                  ORDER BY s.processtap_code NULLS LAST,s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb))
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
     WHERE c.batch_id=p_batch
$$;

-- Lezen: wie de batch mag uitvoeren of vasthouden, of planning leest.
CREATE FUNCTION control_recipe_execution_state(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; b uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT c.batch_id INTO b FROM control_recipe c WHERE c.job_order_id=p_job;
    IF b IS NULL THEN RETURN NULL; END IF;
    IF NOT (control_recipe_change_permits(actor,'execution.hold',p_job) OR control_recipe_change_permits(actor,'execution.start',p_job)
            OR control_recipe_change_permits(actor,'planning.read',p_job)) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch te lezen' USING ERRCODE='42501';
    END IF;
    RETURN control_recipe_execution_state_json(b);
END $$;

CREATE FUNCTION control_recipe_execution_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_execution_state_json(c.batch_id)
                         ||jsonb_build_object('may_hold',control_recipe_change_permits(actor,'execution.hold',j.id)) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
       WHERE j.status IN ('dispatched','in_execution')
         AND (control_recipe_change_permits(actor,'execution.hold',j.id) OR control_recipe_change_permits(actor,'execution.start',j.id))),'[]'::jsonb);
END $$;

-- Invoerscherm: instructies, middelen en vasthouden bij de registratie (oudere schermen negeren de extra velden, D18).
CREATE OR REPLACE FUNCTION control_recipe_registration(p_reg uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL
                  AND p.veld_processtap_id=(SELECT processtap_id FROM stapregistratie WHERE id=p_reg)),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM control_recipe_step_instructions(p_reg) i
                 LEFT JOIN control_recipe_instruction_confirmation k ON k.stapregistratie_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                 ORDER BY e.requirement_code,e.equipment_code)
                 FROM control_recipe_step_equipment(r.id,(SELECT processtap_id FROM stapregistratie WHERE id=p_reg)) e),'[]'::jsonb),
        'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=c.batch_id AND h.released_at IS NULL))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
$$;

REVOKE ALL ON control_recipe_instruction_confirmation, batch_execution_hold FROM PUBLIC;
REVOKE ALL ON FUNCTION control_recipe_step_scope(uuid,uuid),control_recipe_step_instructions(uuid),control_recipe_step_equipment(uuid,uuid),
    control_recipe_instruction_confirm(uuid,uuid,text,text,timestamptz,uuid,uuid),control_recipe_completion_guard(),batch_execution_hold_guard(),
    batch_hold_set(uuid,uuid,text,text),batch_hold_release(uuid,uuid,text,text),control_recipe_phases_complete(uuid),
    control_recipe_job_end(uuid,text,uuid,text),control_recipe_progress(),control_recipe_batch_rejected(),control_recipe_batch_end(),control_recipe_state(uuid),
    control_recipe_execution_state_json(uuid),control_recipe_execution_state(uuid),control_recipe_execution_overview() FROM PUBLIC;
