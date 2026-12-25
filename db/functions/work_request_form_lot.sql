-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bestaande ingang: wie het recht heeft, vormt en bevestigt zelf.
CREATE OR REPLACE FUNCTION work_request_form_lot(p_lot uuid,p_wr uuid,p_lotnummer text,p_reason text,p_password text,p_pc uuid,p_operator uuid,p_registratie uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT work_request_form_lot_as(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie,NULL)
$$;
