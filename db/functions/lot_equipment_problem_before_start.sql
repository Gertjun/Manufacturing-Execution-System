-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Zelfde redenen en volgorde als lot_contract_equipment_problem, voor een lotstap die nog geen registratie heeft.
CREATE OR REPLACE FUNCTION lot_equipment_problem_before_start(p_equipment uuid,p_area uuid,p_requirement jsonb) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s jsonb;
BEGIN
    IF p_area IS NULL OR NOT planning_equipment_in_area(p_equipment,p_area) THEN RETURN 'area'; END IF;
    IF p_requirement->>'minimum_capacity' IS NOT NULL THEN
        IF p_requirement->>'capacity_property_definition_id' IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,(p_requirement->>'equipment_class_id')::uuid,(p_requirement->>'capacity_property_definition_id')::uuid,
            (p_requirement->>'capacity_unit_id')::uuid,'minimum',(p_requirement->>'minimum_capacity')::numeric,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    IF (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1)='blocked' THEN RETURN 'blocked'; END IF;
    IF NOT EXISTS (SELECT 1 FROM equipment_status_history h WHERE h.equipment_id=p_equipment) THEN RETURN 'status_unknown'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id WHERE u.equipment_id=p_equipment AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN RETURN 'in_use'; END IF;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION lot_equipment_problem_before_start(uuid,uuid,jsonb) FROM PUBLIC;
