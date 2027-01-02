-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een GUC bevat alleen het bewijs, nooit een vertrouwde actor-ID. Iedere
-- beschermde operatie valideert opnieuw het bewijs en de actuele koppeling.
CREATE FUNCTION execution_transaction_actor()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    v_actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Geldig persoonlijk uitvoeringsbewijs vereist' USING ERRCODE='42501';
    END IF;
    RETURN v_actor;
END $$;

REVOKE ALL ON FUNCTION execution_transaction_actor(),execution_bind_transaction(text,uuid),execution_registration_identity_guard() FROM PUBLIC;
