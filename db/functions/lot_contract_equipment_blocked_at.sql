-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
