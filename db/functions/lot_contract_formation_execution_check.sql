-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij vorming: parameters en schaalregels zijn nu uitvoerbaar. Instructies, middelen, personeel,
-- afhankelijkheden en materialen in lotfasen nog niet; massaschaling alleen in de vormingsfase.
CREATE OR REPLACE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_contract->'lot_applications')=0
       OR p_contract->'lot_applications'->0->>'source_step_id' IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text THEN
        RAISE EXCEPTION 'Exacte vormingstoepassing vereist' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'requirements'->'requirements'->'applications') a(item)
               WHERE a.item->'instructions' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'personnel' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'equipment_requirements' IS DISTINCT FROM '[]'::jsonb)
       OR p_contract->'requirements'->'requirements'->'dependencies' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Instructies, middelen of personeel in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'materials'->'materials'->'applications') a(item)
               WHERE a.item->'materials' IS DISTINCT FROM '[]'::jsonb) THEN
        RAISE EXCEPTION 'Materialen in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
               WHERE r.item->>'basis'='measured_mass'
                 AND r.item->'occurrence_id' IS DISTINCT FROM p_contract->'lot_applications'->0->'occurrence_id') THEN
        RAISE EXCEPTION 'Massaschaling na de vormingsfase wordt nog niet ondersteund' USING ERRCODE='55000';
    END IF;
END $$;

REVOKE ALL ON FUNCTION lot_contract_formation_execution_check(jsonb) FROM PUBLIC;
