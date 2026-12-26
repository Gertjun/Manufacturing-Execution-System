-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_problem_at(p_reg uuid, p_requirement text, p_equipment uuid, p_at timestamp with time zone)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE now_ text; started timestamptz;
BEGIN
    IF lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at) THEN RETURN 'blocked'; END IF;
    IF p_at IS NULL OR NOT isfinite(p_at) OR p_at>clock_timestamp()+interval '15 minutes' THEN RETURN 'time'; END IF;
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF started IS NULL OR p_at<started-interval '15 minutes' THEN RETURN 'time'; END IF;
    now_:=lot_contract_equipment_problem(p_reg,p_requirement,p_equipment);
    IF now_ IN ('requirement_unknown','class','area','capacity','capacity_unknown','status_unknown') THEN
        RETURN CASE WHEN now_='requirement_unknown' THEN 'other_requirement' ELSE now_ END;
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg
                 AND coalesce(u.device_at,u.recorded_at)<=p_at
                 AND (r.status='open' OR (r.afgerond_op IS NOT NULL AND r.afgerond_op>p_at)))
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution'
                 AND j.lot_id IS DISTINCT FROM (SELECT r.lot_id FROM stapregistratie r WHERE r.id=p_reg)) THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $function$;

COMMENT ON FUNCTION lot_contract_equipment_problem_at(uuid,text,uuid,timestamptz) IS
'D172: why an equipment could not be used at the reported moment for a lot requirement; NULL when it could.';
