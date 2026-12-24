-- #169 pakket 3 / D172: "Werk klaar" in een lotstap zonder verbinding. De operator meldt welk middel hij heeft gebruikt;
-- de pc bewaart die melding met de echte tijd en stuurt haar via de wachtrij zodra er verbinding is. Dit is een melding
-- van wat is gebruikt, geen offline middelkeuze (aanvulling op D165).
-- 1. De server toetst het middel op het gemelde moment: soort, gebied en capaciteit, en of het middel toen geblokkeerd of
--    in een andere open lotstap gekozen was. Klopt alles, dan staat het middel vast als gekozen, met de tijd van de melding.
-- 2. Klopt het niet, of weet de server het niet zeker, dan wordt de melding een open zaak bij Invoer ter beoordeling. Een
--    ploegleider (niet de melder) kiest Akkoord: het middel staat vast als gebruikt, en de stap kan worden afgerond. Of
--    Niet akkoord: er wordt niets vastgelegd en de stap blijft open. Een middel dat toen geblokkeerd was, blijft blokkeren
--    (D167).
-- Uitbreiding: een nieuwe tabel, een nieuwe reden en vier nieuwe functies. De afsluitfunctie krijgt een extra tak voor
-- deze reden; de rest van haar tekst is gelijk aan 0281.
SET search_path=fabriek,public;

ALTER TABLE execution_input_case DROP CONSTRAINT execution_input_case_reason_code_check;
ALTER TABLE execution_input_case ADD CONSTRAINT execution_input_case_reason_code_check
    CHECK (reason_code IN ('legacy_unplanned_batch_closed','rejected_input','held_input_exception','leftover_input','equipment_reported'));

CREATE TABLE lot_contract_equipment_report (
    id uuid PRIMARY KEY,
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    requirement_code text NOT NULL CHECK (char_length(requirement_code) BETWEEN 1 AND 100),
    equipment_code text NOT NULL CHECK (char_length(equipment_code) BETWEEN 1 AND 100),
    equipment_id uuid REFERENCES equipment(id),
    reported_by uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    pc_id uuid REFERENCES pc(id),
    device_at timestamptz CHECK (device_at IS NULL OR isfinite(device_at)),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    outcome text NOT NULL CHECK (outcome IN ('chosen','review')),
    problem text CHECK (problem IN ('unknown_equipment','other_requirement','enough','time','class','area','capacity',
        'capacity_unknown','blocked','in_use')),
    case_id uuid UNIQUE REFERENCES execution_input_case(id),
    use_id uuid REFERENCES lot_contract_equipment_use(id),
    decision text CHECK (decision IN ('accepted','rejected')),
    decided_by uuid REFERENCES gebruiker(id),
    decided_at timestamptz,
    CHECK ((outcome='chosen') = (problem IS NULL)),
    CHECK ((outcome='review') = (case_id IS NOT NULL)),
    CHECK (outcome='review' OR (use_id IS NOT NULL AND decision IS NULL)),
    CHECK ((decision IS NULL) = (decided_by IS NULL AND decided_at IS NULL)),
    CHECK (decision IS DISTINCT FROM 'accepted' OR use_id IS NOT NULL),
    CHECK (decision IS DISTINCT FROM 'rejected' OR use_id IS NULL)
);
CREATE INDEX lot_contract_equipment_report_registration_idx ON lot_contract_equipment_report(registration_id);
COMMENT ON TABLE lot_contract_equipment_report IS
'D172: equipment an operator reports as used in a lot step without a connection, checked by the server at the reported moment; a report that does not fit goes to a supervisor.';
REVOKE ALL ON lot_contract_equipment_report FROM PUBLIC;

-- Alles staat vast; alleen het besluit van de ploegleider wordt één keer ingevuld. Nooit verwijderen.
CREATE FUNCTION lot_contract_equipment_report_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Een middelmelding wordt niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.registration_id,NEW.requirement_code,NEW.equipment_code,NEW.equipment_id,NEW.reported_by,NEW.operator_id,
        NEW.pc_id,NEW.device_at,NEW.recorded_at,NEW.outcome,NEW.problem,NEW.case_id)
       IS DISTINCT FROM (OLD.id,OLD.registration_id,OLD.requirement_code,OLD.equipment_code,OLD.equipment_id,OLD.reported_by,OLD.operator_id,
        OLD.pc_id,OLD.device_at,OLD.recorded_at,OLD.outcome,OLD.problem,OLD.case_id)
       OR OLD.decision IS NOT NULL OR OLD.use_id IS NOT NULL THEN
        RAISE EXCEPTION 'Een middelmelding is onveranderlijk; alleen het besluit wordt één keer vastgelegd' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_contract_equipment_report_immutable BEFORE UPDATE OR DELETE ON lot_contract_equipment_report
    FOR EACH ROW EXECUTE FUNCTION lot_contract_equipment_report_guard();

-- Was dit middel op het gemelde moment geblokkeerd? Is dat moment niet te gebruiken, dan weet de server niet wanneer:
-- dan telt elke blokkade tussen de start van de stap (met 15 minuten speling) en nu (G-169-B6 S01).
CREATE FUNCTION lot_contract_equipment_blocked_at(p_reg uuid,p_equipment uuid,p_at timestamptz)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE started timestamptz;
BEGIN
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF p_at IS NOT NULL AND isfinite(p_at) AND started IS NOT NULL
       AND p_at BETWEEN started-interval '15 minutes' AND clock_timestamp()+interval '15 minutes' THEN
        RETURN coalesce((SELECT h.status='blocked' FROM equipment_status_history h
            WHERE h.equipment_id=p_equipment AND h.created_at<=p_at ORDER BY h.revision DESC LIMIT 1),false);
    END IF;
    RETURN coalesce((SELECT h.status='blocked' FROM equipment_status_history h WHERE h.equipment_id=p_equipment
            AND h.created_at<=coalesce(started,'-infinity')-interval '15 minutes' ORDER BY h.revision DESC LIMIT 1),false)
        OR EXISTS (SELECT 1 FROM equipment_status_history h WHERE h.equipment_id=p_equipment AND h.status='blocked'
            AND h.created_at>coalesce(started,'-infinity')-interval '15 minutes');
END $$;
COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz) IS
'D172: whether an equipment was blocked at the reported moment; without a usable moment, whether it was blocked at any time since the step started.';

-- Kon dit middel op het gemelde moment voor deze vereiste worden gebruikt? NULL = ja, anders de reden.
-- Geblokkeerd gaat vóór elke andere reden (D167, G-169-B6 S01). Soort, gebied en capaciteit zoals nu vastgelegd (die
-- veranderen niet met de tijd van het werk); gekozen in een andere open lotstap op het gemelde moment. Een lopende job
-- order met dit middel nu: niet zeker.
CREATE FUNCTION lot_contract_equipment_problem_at(p_reg uuid,p_requirement text,p_equipment uuid,p_at timestamptz)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE now_ text; started timestamptz;
BEGIN
    IF lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at) THEN RETURN 'blocked'; END IF;
    IF p_at IS NULL OR NOT isfinite(p_at) OR p_at>clock_timestamp()+interval '15 minutes' THEN RETURN 'time'; END IF;
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF started IS NULL OR p_at<started-interval '15 minutes' THEN RETURN 'time'; END IF;
    now_:=lot_contract_equipment_problem(p_reg,p_requirement,p_equipment);
    IF now_ IN ('requirement_unknown','class','area','capacity','capacity_unknown') THEN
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
COMMENT ON FUNCTION lot_contract_equipment_problem_at(uuid,text,uuid,timestamptz) IS
'D172: why an equipment could not be used at the reported moment for a lot requirement; NULL when it could.';

CREATE FUNCTION lot_contract_equipment_problem_text(p_problem text,p_equipment_code text) RETURNS text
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
        WHEN 'in_use' THEN 'Middel '||p_equipment_code||' was op dat moment (mogelijk) elders in gebruik'
        ELSE 'Middel '||p_equipment_code||' kon niet worden bevestigd' END
$$;

-- Eén vaste uitkomst per melding: gekozen, of ter beoordeling. Een herhaling met hetzelfde ID geeft dezelfde uitkomst.
CREATE FUNCTION lot_contract_equipment_report_record(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
    p_device_at timestamptz,p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; r stapregistratie%ROWTYPE; prev lot_contract_equipment_report%ROWTYPE; q record; eq uuid;
    existing lot_contract_equipment_use%ROWTYPE; problem text; case_ uuid; use_ uuid;
    at_ timestamptz:=CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL
       OR char_length(p_requirement) NOT BETWEEN 1 AND 100 OR char_length(p_equipment_code) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Een gebruikt middel melden kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id) OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM lot_contract_equipment_report WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_code,prev.reported_by) IS DISTINCT FROM (p_reg,p_requirement,p_equipment_code,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere melding' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status',prev.outcome,'id',prev.id,'case_id',prev.case_id);
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE id=p_id) THEN
        RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    IF eq IS NULL THEN problem:='unknown_equipment';
    ELSE
        SELECT * INTO existing FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq;
        IF FOUND THEN
            IF existing.requirement_code=p_requirement THEN use_:=existing.id; ELSE problem:='other_requirement'; END IF;
        ELSIF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
            problem:='enough';
        ELSE
            -- Andere keuzes voor hetzelfde middel wachten op elkaar (zoals bij kiezen).
            PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
            problem:=lot_contract_equipment_problem_at(p_reg,p_requirement,eq,at_);
        END IF;
    END IF;
    IF problem IS NULL AND use_ IS NULL THEN
        INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,at_);
        use_:=p_id;
    END IF;
    IF problem IS NOT NULL THEN
        INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,
            http_status,reason_code,reason)
        VALUES (p_id::text,'/registraties/'||p_reg||'/middelen/gemeld',
            jsonb_build_object('id',p_id,'eis',p_requirement,'middel',p_equipment_code,'problem',problem),p_pc,actor,p_operator,
            (SELECT lotnummer FROM lot WHERE id=r.lot_id),(SELECT code FROM processtap WHERE id=r.processtap_id),at_,409,
            'equipment_reported',lot_contract_equipment_problem_text(problem,p_equipment_code))
        RETURNING id INTO case_;
    END IF;
    INSERT INTO lot_contract_equipment_report(id,registration_id,requirement_code,equipment_code,equipment_id,reported_by,operator_id,pc_id,
        device_at,outcome,problem,case_id,use_id)
    VALUES (p_id,p_reg,p_requirement,p_equipment_code,eq,actor,p_operator,p_pc,at_,CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,
        problem,case_,CASE WHEN problem IS NULL THEN use_ END);
    RETURN jsonb_build_object('status',CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,'id',p_id,'case_id',case_);
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid) IS
'D172: records equipment reported as used in a lot step; chosen when it fits at the reported moment, otherwise an open case for a supervisor.';

-- Voor het invoerscherm: meldingen die niet vanzelf zijn gekozen en nog geen Akkoord kregen.
CREATE FUNCTION lot_contract_equipment_reports(p_reg uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Leest alleen eis, middel, reden en moment, zoals de rest van het registratiedetail (de route toetst het leesrecht).
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('eis',x.requirement_code,'middel',x.equipment_code,
            'status',coalesce(x.decision,'review'),'reden',lot_contract_equipment_problem_text(x.problem,x.equipment_code),
            'gemeld_op',x.device_at) ORDER BY x.recorded_at,x.id)
        FROM lot_contract_equipment_report x WHERE x.registration_id=p_reg AND x.outcome='review'
         AND x.decision IS DISTINCT FROM 'accepted'),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_reports(uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_reports(uuid) IS
'D172: reported equipment of a lot step that awaits or failed supervisor review.';

-- Akkoord van een ploegleider: het gemelde middel staat vast als gebruikt, op naam van de melder, met de tijd van de
-- melding. Wat de server zelf zou weigeren te bewaren (geblokkeerd, onbekend, al genoeg of al elders gekozen) blijft dicht.
-- Bevoegdheid voor een besluit over een gemeld middel, Akkoord én Niet akkoord: execution.correct voor alle producten
-- van het lot (G-169-B6 S02).
CREATE FUNCTION lot_contract_equipment_report_permission(p_case uuid,p_actor uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE lot_ uuid;
BEGIN
    SELECT r.lot_id INTO lot_ FROM lot_contract_equipment_report x JOIN stapregistratie r ON r.id=x.registration_id WHERE x.case_id=p_case;
    IF lot_ IS NULL OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=lot_) OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=lot_
               AND authorization_permits(p_actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om over dit gemelde middel te beslissen' USING ERRCODE='42501';
    END IF;
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_report_permission(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION lot_contract_equipment_report_accept(p_case uuid,p_actor uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE x lot_contract_equipment_report%ROWTYPE; r stapregistratie%ROWTYPE; q record;
BEGIN
    SELECT * INTO x FROM lot_contract_equipment_report WHERE case_id=p_case FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bij deze zaak hoort geen middelmelding' USING ERRCODE='23503'; END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=x.registration_id FOR UPDATE;
    PERFORM lot_contract_equipment_report_permission(p_case,p_actor);
    IF x.problem IN ('blocked','unknown_equipment','other_requirement','enough') THEN
        RAISE EXCEPTION '%', lot_contract_equipment_problem_text(x.problem,x.equipment_code)||'; dit kan niet worden goedgekeurd' USING ERRCODE='55000';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(x.registration_id) s WHERE s.requirement_code=x.requirement_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', x.requirement_code USING ERRCODE='23503'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE registration_id=x.registration_id AND equipment_id=x.equipment_id) THEN
        RAISE EXCEPTION 'Middel % is in deze stap al vastgelegd', x.equipment_code USING ERRCODE='55000';
    END IF;
    IF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=x.registration_id AND requirement_code=x.requirement_code)>=q.required_count THEN
        RAISE EXCEPTION 'Voor % zijn al genoeg middelen vastgelegd', x.requirement_code USING ERRCODE='55000';
    END IF;
    -- Ook bij Akkoord: een middel dat op het gemelde moment geblokkeerd was, blijft blokkeren (D167), los van de reden
    -- die bij de zaak staat; zonder bruikbaar moment elke blokkade sinds de start van de stap (G-169-B6 S01).
    IF lot_contract_equipment_blocked_at(x.registration_id,x.equipment_id,x.device_at) THEN
        RAISE EXCEPTION 'Middel % was geblokkeerd tijdens deze stap; dit kan niet worden goedgekeurd', x.equipment_code USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (x.id,x.registration_id,x.requirement_code,x.equipment_id,x.reported_by,x.operator_id,x.pc_id,x.device_at);
    UPDATE lot_contract_equipment_report SET use_id=x.id,decision='accepted',decided_by=p_actor,decided_at=clock_timestamp() WHERE id=x.id;
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) IS
'D172: internal; a supervisor accepts reported equipment, recorded as used by the reporter at the reported moment.';

-- Afsluiten van een zaak: gelijk aan 0281, met één extra tak. Bij een gemeld middel is Afgehandeld "Akkoord" (het middel
-- wordt vastgelegd) en Afgewezen "Niet akkoord" (niets vastgelegd).
CREATE OR REPLACE FUNCTION execution_input_case_resolve_confirmed(p_case uuid,p_decision text,p_note text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c execution_input_case%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    IF p_decision NOT IN ('rejected','handled') THEN RAISE EXCEPTION 'Kies afgewezen of afgehandeld' USING ERRCODE='22023'; END IF;
    IF length(btrim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Afhandeling vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM execution_input_case WHERE id=p_case FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende offline invoerzaak' USING ERRCODE='23503'; END IF;
    -- G-163-B2 N08 (D166): een uitzondering is geen geweigerde invoer; die wordt alleen nagekeken.
    IF c.reason_code='held_input_exception' AND p_decision<>'handled' THEN
        RAISE EXCEPTION 'Een uitzondering van een ploegleider kan alleen als nagekeken worden afgesloten' USING ERRCODE='22023';
    END IF;
    IF c.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    IF c.user_id IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Eigen geweigerde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    -- D167: wie achtergebleven invoer doorstuurde, sluit die zaak niet zelf af.
    IF c.submitted_by IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Doorgestuurde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    -- D172: gemeld middel. Akkoord legt het vast; Niet akkoord legt het besluit vast zonder middel.
    IF c.reason_code='equipment_reported' THEN
        PERFORM lot_contract_equipment_report_permission(p_case,actor);
        IF p_decision='handled' THEN
            PERFORM lot_contract_equipment_report_accept(p_case,actor);
        ELSE
            UPDATE lot_contract_equipment_report SET decision='rejected',decided_by=actor,decided_at=clock_timestamp() WHERE case_id=p_case;
        END IF;
    END IF;
    UPDATE execution_input_case SET status=p_decision,resolved_by=actor,resolved_at=clock_timestamp(),resolution_note=btrim(p_note) WHERE id=p_case;
    RETURN jsonb_build_object('status',p_decision);
END $$;

