-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_problem(p_reg uuid, p_requirement text, p_equipment uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE q record; area uuid; s jsonb; state text;
BEGIN
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RETURN 'requirement_unknown'; END IF;
    IF q.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment a
            WHERE a.equipment_id=p_equipment AND a.equipment_class_id=q.equipment_class_id) THEN
        RETURN 'class';
    END IF;
    SELECT w.hierarchy_id INTO area FROM stapregistratie r JOIN lot_control_recipe l ON l.lot_id=r.lot_id
      JOIN work_request w ON w.id=l.work_request_id WHERE r.id=p_reg;
    IF area IS NULL OR NOT planning_equipment_in_area(p_equipment,area) THEN RETURN 'area'; END IF;
    IF q.minimum_capacity IS NOT NULL THEN
        IF q.capacity_property_definition_id IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,q.equipment_class_id,q.capacity_property_definition_id,
            q.capacity_unit_id,'minimum',q.minimum_capacity,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    SELECT h.status INTO state FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1;
    IF state='blocked' THEN RETURN 'blocked'; END IF;
    IF state IS NULL THEN RETURN 'status_unknown'; END IF;
    -- Bezet: gekozen in een andere open lotstap of gepland op een lopende job order.
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution'
                 AND j.lot_id IS DISTINCT FROM (SELECT r.lot_id FROM stapregistratie r WHERE r.id=p_reg)) THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $function$;

COMMENT ON FUNCTION lot_contract_equipment_problem(uuid,text,uuid) IS
'D151: why an equipment cannot be chosen now for a lot requirement (class, area, capacity, blocked, in use); NULL when it can.';
