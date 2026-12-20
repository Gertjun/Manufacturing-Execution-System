-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Akkoord van een ploegleider: het gemelde middel staat vast als gebruikt, op naam van de melder, met de tijd van de
-- melding. Wat de server zelf zou weigeren te bewaren (geblokkeerd, onbekend, al genoeg of al elders gekozen) blijft dicht.
CREATE FUNCTION lot_contract_equipment_report_accept(p_case uuid,p_actor uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE x lot_contract_equipment_report%ROWTYPE; r stapregistratie%ROWTYPE; q record;
BEGIN
    SELECT * INTO x FROM lot_contract_equipment_report WHERE case_id=p_case FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bij deze zaak hoort geen middelmelding' USING ERRCODE='23503'; END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=x.registration_id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id) OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(p_actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit gemelde middel goed te keuren' USING ERRCODE='42501';
    END IF;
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
    -- Ook bij Akkoord: een middel dat op het gemelde moment geblokkeerd was, blijft blokkeren (D167).
    IF lot_contract_equipment_problem_at(x.registration_id,x.requirement_code,x.equipment_id,x.device_at)='blocked' THEN
        RAISE EXCEPTION 'Middel % was op dat moment geblokkeerd; dit kan niet worden goedgekeurd', x.equipment_code USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (x.id,x.registration_id,x.requirement_code,x.equipment_id,x.reported_by,x.operator_id,x.pc_id,x.device_at);
    UPDATE lot_contract_equipment_report SET use_id=x.id,decision='accepted',decided_by=p_actor,decided_at=clock_timestamp() WHERE id=x.id;
END $$;

REVOKE ALL ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) IS
'D172: internal; a supervisor accepts reported equipment, recorded as used by the reporter at the reported moment.';
