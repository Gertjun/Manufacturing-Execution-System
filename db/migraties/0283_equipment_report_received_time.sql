-- #178 / D173 (S05 uit G-169-B7): bij Akkoord op een gemeld middel telt het moment waarop de server de melding ontving,
-- niet de klok van nu. Tot nu toe bepaalde de blokkadetoets met de klok van nu of het gemelde moment bruikbaar was. Een
-- melding die bij ontvangst net te ver vooruit lag (reden "tijd"), werd dan bij een later Akkoord wél bruikbaar: de toets
-- keek alleen naar dat ene moment en zag een korte blokkade daarvóór niet. Nu toetst Akkoord met dezelfde grens als bij
-- ontvangst: was het moment toen onbruikbaar, dan telt nog steeds elke blokkade sinds de start van de stap (D167, D172).
-- Uitbreiding: één nieuwe functie met het ontvangstmoment als extra invoer; de bestaande functie met drie invoerwaarden
-- roept haar aan met de klok van nu (zelfde uitkomst als 0282); de Akkoordfunctie geeft het ontvangstmoment mee. De rest van
-- de Akkoordfunctie is gelijk aan 0282.
SET search_path=fabriek,public;

-- Was dit middel op het gemelde moment geblokkeerd? Bruikbaar is een moment vanaf de start van de stap (15 minuten speling)
-- tot het ontvangstmoment (15 minuten speling). Is het moment niet te gebruiken, dan weet de server niet wanneer: dan telt
-- elke blokkade sinds de start van de stap, ook een die later kwam (G-169-B6 S01).
CREATE FUNCTION lot_contract_equipment_blocked_at(p_reg uuid,p_equipment uuid,p_at timestamptz,p_received timestamptz)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE started timestamptz;
BEGIN
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF p_at IS NOT NULL AND isfinite(p_at) AND started IS NOT NULL AND p_received IS NOT NULL AND isfinite(p_received)
       AND p_at BETWEEN started-interval '15 minutes' AND p_received+interval '15 minutes' THEN
        RETURN coalesce((SELECT h.status='blocked' FROM equipment_status_history h
            WHERE h.equipment_id=p_equipment AND h.created_at<=p_at ORDER BY h.revision DESC LIMIT 1),false);
    END IF;
    RETURN coalesce((SELECT h.status='blocked' FROM equipment_status_history h WHERE h.equipment_id=p_equipment
            AND h.created_at<=coalesce(started,'-infinity')-interval '15 minutes' ORDER BY h.revision DESC LIMIT 1),false)
        OR EXISTS (SELECT 1 FROM equipment_status_history h WHERE h.equipment_id=p_equipment AND h.status='blocked'
            AND h.created_at>coalesce(started,'-infinity')-interval '15 minutes');
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz) IS
'D173: whether an equipment was blocked at the reported moment, judged with the moment the report was received; without a usable moment, whether it was blocked at any time since the step started.';

-- Bij ontvangst is het ontvangstmoment nu: zelfde uitkomst als in 0282.
CREATE OR REPLACE FUNCTION lot_contract_equipment_blocked_at(p_reg uuid,p_equipment uuid,p_at timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at,clock_timestamp())
$$;
COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz) IS
'D172/D173: whether an equipment was blocked at the reported moment, for a report received now; without a usable moment, whether it was blocked at any time since the step started.';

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
    -- moment bruikbaar is, volgt uit het moment van ontvangst van de melding, niet uit de klok van nu (D173).
    IF lot_contract_equipment_blocked_at(x.registration_id,x.equipment_id,x.device_at,x.recorded_at) THEN
        RAISE EXCEPTION 'Middel % was geblokkeerd tijdens deze stap; dit kan niet worden goedgekeurd', x.equipment_code USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (x.id,x.registration_id,x.requirement_code,x.equipment_id,x.reported_by,x.operator_id,x.pc_id,x.device_at);
    UPDATE lot_contract_equipment_report SET use_id=x.id,decision='accepted',decided_by=p_actor,decided_at=clock_timestamp() WHERE id=x.id;
END $$;
REVOKE ALL ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_accept(uuid,uuid) IS
'D172/D173: internal; a supervisor accepts reported equipment, recorded as used by the reporter at the reported moment; whether that moment is usable follows from when the report was received.';
