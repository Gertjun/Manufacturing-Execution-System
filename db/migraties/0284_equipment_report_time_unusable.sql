-- #178 / D173 (G-178-B1 T01): bij ontvangst lezen de blokkadetoets en de tijdtoets de klok iets eerder dan het moment
-- waarop recorded_at wordt ingevuld (DEFAULT bij de INSERT). Een melding net na de grens van 15 minuten kreeg daardoor bij
-- ontvangst reden "tijd", maar was bij Akkoord met recorded_at nog bruikbaar; dan telde alleen de status op dat moment en
-- niet een korte blokkade tijdens de stap. Nu geeft Akkoord bij reden "tijd" geen moment mee: dan telt elke blokkade sinds
-- de start van de stap, net als bij ontvangst. Voor de andere redenen was het moment bij ontvangst bruikbaar en blijft dat.
-- Alleen de Akkoordfunctie verandert (D145: volledige CREATE OR REPLACE, verder regel voor regel gelijk aan 0283);
-- problem_at, report_record en de blokkadetoets met drie invoerwaarden blijven gelijk. Rechten ongewijzigd.
SET search_path=fabriek,public;

-- Akkoord van een ploegleider: het gemelde middel staat vast als gebruikt, op naam van de melder, met de tijd van de
-- melding. Wat de server zelf zou weigeren te bewaren (geblokkeerd, onbekend, al genoeg of al elders gekozen) blijft dicht.
CREATE OR REPLACE FUNCTION lot_contract_equipment_report_accept(p_case uuid,p_actor uuid) RETURNS void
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
    -- die bij de zaak staat; zonder bruikbaar moment elke blokkade sinds de start van de stap (G-169-B6 S01). Of het
    -- moment bruikbaar is, volgt uit het moment van ontvangst van de melding, niet uit de klok van nu (D173). Was het
    -- moment bij ontvangst onbruikbaar (reden "tijd"), dan blijft het onbruikbaar, ook op de grens (G-178-B1 T01).
    IF lot_contract_equipment_blocked_at(x.registration_id,x.equipment_id,
         CASE WHEN x.problem = 'time' THEN NULL ELSE x.device_at END,x.recorded_at) THEN
        RAISE EXCEPTION 'Middel % was geblokkeerd tijdens deze stap; dit kan niet worden goedgekeurd', x.equipment_code USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (x.id,x.registration_id,x.requirement_code,x.equipment_id,x.reported_by,x.operator_id,x.pc_id,x.device_at);
    UPDATE lot_contract_equipment_report SET use_id=x.id,decision='accepted',decided_by=p_actor,decided_at=clock_timestamp() WHERE id=x.id;
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) IS
'D172/D173: internal; a supervisor accepts reported equipment, recorded as used by the reporter at the reported moment; whether that moment is usable follows from when the report was received, and a moment that was unusable then (reason time) stays unusable.';
