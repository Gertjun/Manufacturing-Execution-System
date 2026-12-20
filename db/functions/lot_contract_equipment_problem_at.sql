-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Kon dit middel op het gemelde moment voor deze vereiste worden gebruikt? NULL = ja, anders de reden.
-- Soort, gebied en capaciteit zoals nu vastgelegd (die veranderen niet met de tijd van het werk); geblokkeerd en
-- gekozen in een andere open lotstap op het gemelde moment. Een lopende job order met dit middel nu: niet zeker.
CREATE FUNCTION lot_contract_equipment_problem_at(p_reg uuid,p_requirement text,p_equipment uuid,p_at timestamptz)
RETURNS text LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE now_ text; state text; started timestamptz;
BEGIN
    IF p_at IS NULL OR NOT isfinite(p_at) OR p_at>clock_timestamp()+interval '15 minutes' THEN RETURN 'time'; END IF;
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF started IS NULL OR p_at<started-interval '15 minutes' THEN RETURN 'time'; END IF;
    now_:=lot_contract_equipment_problem(p_reg,p_requirement,p_equipment);
    IF now_ IN ('requirement_unknown','class','area','capacity','capacity_unknown') THEN
        RETURN CASE WHEN now_='requirement_unknown' THEN 'other_requirement' ELSE now_ END;
    END IF;
    SELECT h.status INTO state FROM equipment_status_history h
     WHERE h.equipment_id=p_equipment AND h.created_at<=p_at ORDER BY h.revision DESC LIMIT 1;
    IF state='blocked' THEN RETURN 'blocked'; END IF;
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
