-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_contract_equipment_problem_text(p_problem text,p_equipment_code text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE p_problem
        WHEN 'unknown_equipment' THEN 'Middel '||p_equipment_code||' is onbekend'
        WHEN 'other_requirement' THEN 'Middel '||p_equipment_code||' is in deze stap al gekozen voor een andere eis'
        WHEN 'enough' THEN 'Voor deze eis zijn al genoeg middelen vastgelegd'
        WHEN 'time' THEN 'Het gemelde moment klopt niet met de stap'
        WHEN 'class' THEN 'Middel '||p_equipment_code||' is niet van de gevraagde soort'
        WHEN 'area' THEN 'Middel '||p_equipment_code||' staat niet in het gebied van dit lot'
        WHEN 'capacity' THEN 'Middel '||p_equipment_code||' heeft te weinig capaciteit'
        WHEN 'capacity_unknown' THEN 'De capaciteit van middel '||p_equipment_code||' is niet vastgelegd'
        WHEN 'blocked' THEN 'Middel '||p_equipment_code||' was geblokkeerd tijdens deze stap'
        WHEN 'status_unknown' THEN 'De technische status van middel '||p_equipment_code||' is niet vastgelegd'
        WHEN 'in_use' THEN 'Middel '||p_equipment_code||' was op dat moment (mogelijk) elders in gebruik'
        ELSE 'Middel '||p_equipment_code||' kon niet worden bevestigd' END
$$;
