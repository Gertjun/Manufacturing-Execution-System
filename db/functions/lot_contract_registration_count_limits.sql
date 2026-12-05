-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_registration_count_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    formed lot_control_recipe%ROWTYPE; contract jsonb; limits jsonb;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id::text=evidence->>'application_id';
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    SELECT * INTO formed FROM lot_control_recipe WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    IF formed.lot_id IS NULL OR formed.work_request_id IS DISTINCT FROM snapshot.work_request_id
       OR jsonb_typeof(formed.composition) IS DISTINCT FROM 'array'
       OR jsonb_array_length(formed.composition) IS DISTINCT FROM formed.actual_batch_count THEN RETURN NULL; END IF;
    -- The formed count and nominal belong to the immutable lot baseline. Successor
    -- equivalence of non-empty scaling rules is a separate, still closed D141 gate.
    IF snapshot.transition_evidence_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(contract->'scale_rules') r
        WHERE r->'occurrence_id'=target.application->'occurrence_id'
    ) THEN RETURN NULL; END IF;
    limits:=lot_contract_count_limits(contract,target.position,target.application,
        formed.actual_batch_count,formed.nominal_batch_count);
    IF limits IS NULL THEN RETURN NULL; END IF;
    RETURN (evidence-'parameters')||jsonb_build_object('limits',limits,'formation_authorized',false);
END $$;

COMMENT ON FUNCTION lot_contract_registration_count_limits(uuid) IS
'Internal exact registration count-limit preview from formed lot baseline. Nonempty successor scaling remains blocked. Never authorizes execution.';
