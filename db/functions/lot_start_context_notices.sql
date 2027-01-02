-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_start_context_notices(p_step text) RETURNS TABLE(id uuid,lotnummer text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.id,l.lotnummer FROM lot_start_context_notice n JOIN stapregistratie r ON r.id=n.registration_id JOIN processtap s ON s.id=r.processtap_id JOIN lot l ON l.id=r.lot_id
     WHERE n.acknowledged_at IS NULL AND s.code=p_step ORDER BY n.created_at
$$;

REVOKE ALL ON FUNCTION lot_start_context_notices(text) FROM PUBLIC;
