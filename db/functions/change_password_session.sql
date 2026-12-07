-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De oude token-generatie moet ook binnen de wijzigingstransactie kloppen.
CREATE FUNCTION change_password_session(p_user uuid,p_version bigint,p_current text,p_new text)
RETURNS TABLE(status text,session_version bigint)
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_status text;
BEGIN
    PERFORM 1 FROM gebruiker g WHERE g.id=p_user AND g.session_version=p_version FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'stale'::text,NULL::bigint; RETURN; END IF;
    v_status := change_password_confirmed(p_user,p_current,p_new);
    RETURN QUERY SELECT v_status,g.session_version FROM gebruiker g WHERE g.id=p_user;
END $$;

ALTER FUNCTION change_password_session(uuid,bigint,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
