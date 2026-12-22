-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION start_request_lookup(p_id uuid, p_pc uuid, p_operator uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid := execution_transaction_actor(); result jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM start_request_test_workstation WHERE pc_id=p_pc)
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief) THEN
        RETURN NULL;
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT jsonb_build_object(
        'status', CASE WHEN r.registration_id IS NOT NULL THEN 'committed' ELSE 'terminal_refusal' END,
        'request',r.request_payload,'registration_id',r.registration_id,'reason_code',r.reason_code,
        'case_id',c.id,'case_status',c.status)
      INTO result
      FROM start_request_outcome r LEFT JOIN execution_input_case c ON c.id=r.case_id
     WHERE r.id=p_id AND r.actor_id=actor AND r.operator_id=p_operator AND r.pc_id=p_pc;
    RETURN result;
END $$;
