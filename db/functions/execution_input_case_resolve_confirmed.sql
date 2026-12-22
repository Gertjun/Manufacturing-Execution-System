-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
