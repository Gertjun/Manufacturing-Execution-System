-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Exacte lottoepassing vereist' USING ERRCODE='55000';
    END IF;
    -- The present runtime cannot enforce subsequent applications, requirements,
    -- frozen field limits or a non-global formation step.
    IF jsonb_array_length(p_contract->'lot_applications')<>1
       OR p_contract->'lot_applications'->0->>'source_step_id'
          IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text
       OR p_contract->'requirements'->'requirements'->'applications'->0->'instructions' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'requirements'->'requirements'->'applications'->0->'personnel' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'requirements'->'requirements'->'applications'->0->'equipment_requirements' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'requirements'->'requirements'->'dependencies' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'parameters'->'parameters'->'applications'->0->'parameters' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'materials'->'materials'->'applications'->0->'materials' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'scale_rules' IS DISTINCT FROM '[]'::jsonb
       OR p_contract->'formation_limits' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Bevroren uitvoeringsvoorwaarden kunnen nog niet worden afgedwongen' USING ERRCODE='55000';
    END IF;
    -- Even an empty frozen field set cannot use active global fields.
    IF EXISTS (SELECT 1 FROM veld WHERE processtap_id=formation_step AND actief)
       OR EXISTS (SELECT 1 FROM stap_grondstof WHERE processtap_id=formation_step) THEN
        RAISE EXCEPTION 'Globale velden of materialen zijn geen bevroren uitvoeringsvoorwaarden' USING ERRCODE='55000';
    END IF;
END $$;

REVOKE ALL ON FUNCTION lot_contract_formation_execution_check(jsonb) FROM PUBLIC;
