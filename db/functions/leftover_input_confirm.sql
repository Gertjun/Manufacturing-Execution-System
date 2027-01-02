-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION leftover_input_confirm(p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text;
BEGIN
    actor:=execution_transaction_actor();
    auth:=work_release_authenticate(actor,p_password);
    RETURN jsonb_build_object('status',auth);
END $$;

REVOKE ALL ON FUNCTION leftover_input_confirm(text) FROM PUBLIC;
COMMENT ON FUNCTION leftover_input_confirm(text) IS
'D167: the original person confirms with his password that leftover input on this workstation is his own.';
