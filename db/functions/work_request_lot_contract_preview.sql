-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_contract_preview(p_request uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE procedure_check jsonb; scale_check jsonb; selected_release uuid;
BEGIN
    procedure_check:=work_request_lot_procedure_check(p_request);
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    scale_check:=work_request_lot_formation_limits(p_request,selected_release,p_before);
    RETURN jsonb_build_object('formation_authorized',false,'procedure',procedure_check,'scale',scale_check);
END $$;
