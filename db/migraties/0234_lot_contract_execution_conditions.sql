-- D142: use the frozen formation application and fail closed for unimplemented execution requirements.
SET search_path=fabriek,public;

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

-- Generic execution paths cannot write against an activated frozen lot.
-- Formation creates its registration before the snapshot in the same transaction.
CREATE FUNCTION lot_contract_block_legacy_execution() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE new_lot uuid; old_lot uuid;
BEGIN
    IF TG_ARGV[0]='lot' THEN
        new_lot:=NEW.lot_id;
        IF TG_OP='UPDATE' THEN old_lot:=OLD.lot_id; END IF;
    ELSE
        SELECT r.lot_id INTO new_lot FROM stapregistratie r WHERE r.id=NEW.stapregistratie_id;
        IF TG_OP='UPDATE' THEN
            SELECT r.lot_id INTO old_lot FROM stapregistratie r WHERE r.id=OLD.stapregistratie_id;
        END IF;
    END IF;
    IF EXISTS (
        SELECT 1 FROM lot_contract_snapshot s JOIN work_request_lot_activation a USING (work_request_id)
        WHERE s.lot_id IN (new_lot,old_lot)
    ) THEN
        RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_contract_registration_boundary BEFORE INSERT OR UPDATE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION lot_contract_block_legacy_execution('lot');
CREATE TRIGGER lot_contract_rework_boundary BEFORE INSERT OR UPDATE ON herbewerking
    FOR EACH ROW EXECUTE FUNCTION lot_contract_block_legacy_execution('lot');
CREATE TRIGGER lot_contract_measurement_boundary BEFORE INSERT ON waarde
    FOR EACH ROW EXECUTE FUNCTION lot_contract_block_legacy_execution('registration');
CREATE TRIGGER lot_contract_material_boundary BEFORE INSERT ON grondstof_gebruik
    FOR EACH ROW EXECUTE FUNCTION lot_contract_block_legacy_execution('registration');
CREATE TRIGGER lot_contract_inspection_boundary BEFORE INSERT OR UPDATE ON keuring
    FOR EACH ROW EXECUTE FUNCTION lot_contract_block_legacy_execution('registration');
REVOKE ALL ON FUNCTION lot_contract_block_legacy_execution() FROM PUBLIC;
