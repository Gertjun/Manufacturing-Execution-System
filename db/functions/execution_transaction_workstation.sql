-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_transaction_workstation(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_pc uuid; v_proof text:=current_setting('fabriek.execution_proof',true);
BEGIN
    actor:=execution_transaction_actor();
    SELECT s.pc_id INTO v_pc FROM execution_session s JOIN pc p ON p.id=s.pc_id AND p.actief
        WHERE s.proof_hash=public.digest(v_proof,'sha256') AND s.user_id=actor;
    IF v_pc IS NULL OR v_pc IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Werkstation komt niet overeen met persoonlijk sessiebewijs' USING ERRCODE='42501';
    END IF;
    RETURN v_pc;
END $$;
