-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Nieuwe credential voor de gekozen actieve pc; originele credential en
-- oorspronkelijke maximale geldigheid blijven onveranderd.
-- De volgende slice koppelt dit aan /auth/pc; nog geen app-EXECUTE.
CREATE FUNCTION execution_session_workstation(p_proof text,p_pc uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_version bigint; v_expiry timestamptz; v_now timestamptz; v_new text;
BEGIN
    actor:=execution_session_actor(p_proof);
    IF actor IS NULL OR p_pc IS NULL THEN
        RAISE EXCEPTION 'Geldig persoonlijk werkstationbewijs vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief geregistreerd werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT session_version,expires_at INTO v_version,v_expiry FROM execution_session
        WHERE proof_hash=public.digest(p_proof,'sha256') AND user_id=actor;
    v_now:=clock_timestamp();
    IF NOT FOUND OR v_expiry<=v_now OR execution_session_actor(p_proof) IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijk sessiebewijs verlopen' USING ERRCODE='42501';
    END IF;
    v_new:=encode(public.gen_random_bytes(32),'hex');
    INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at,pc_id)
        VALUES(public.digest(v_new,'sha256'),actor,v_version,v_now,v_expiry,p_pc);
    RETURN v_new;
END $$;

REVOKE ALL ON FUNCTION execution_session_workstation(text,uuid),execution_transaction_workstation(uuid) FROM PUBLIC;
