-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION execution_session_login(p_name text,p_password text,p_pc text)
RETURNS TABLE(id uuid,rol text,gebruikersnaam text,wacht_seconden int,session_version bigint,ww boolean,session_proof text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_proof text; v_now timestamptz:=clock_timestamp(); v_pc uuid;
BEGIN
    SELECT * INTO v FROM login_with_session(p_name,p_password,p_pc);
    IF v.id IS NOT NULL AND NOT coalesce(v.ww,true) THEN
        PERFORM 1 FROM gebruiker g WHERE g.id=v.id AND g.session_version=v.session_version
            AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' FOR SHARE;
        IF FOUND THEN
            v_proof:=encode(public.gen_random_bytes(32),'hex');
            SELECT p.id INTO v_pc FROM pc p WHERE p.naam=p_pc AND p.actief;
            INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at,pc_id)
            VALUES(public.digest(v_proof,'sha256'),v.id,v.session_version,v_now,v_now+interval '12 hours',v_pc);
        END IF;
    END IF;
    RETURN QUERY SELECT v.id,v.rol,v.gebruikersnaam,v.wacht_seconden,v.session_version,v.ww,v_proof;
END $$;

REVOKE ALL ON FUNCTION execution_session_login(text,text,text),execution_session_actor(text),execution_session_cleanup() FROM PUBLIC;
