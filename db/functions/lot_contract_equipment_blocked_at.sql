-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

-- Bij ontvangst is het ontvangstmoment nu: zelfde uitkomst als in 0282.
CREATE OR REPLACE FUNCTION lot_contract_equipment_blocked_at(p_reg uuid,p_equipment uuid,p_at timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at,clock_timestamp())
$$;

COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz) IS
'D172: whether an equipment was blocked at the reported moment; without a usable moment, whether it was blocked at any time since the step started.';
REVOKE ALL ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz) IS
'D173: whether an equipment was blocked at the reported moment, judged with the moment the report was received; without a usable moment, whether it was blocked at any time since the step started.';
COMMENT ON FUNCTION lot_contract_equipment_blocked_at(uuid,uuid,timestamptz) IS
'D172/D173: whether an equipment was blocked at the reported moment, for a report received now; without a usable moment, whether it was blocked at any time since the step started.';
