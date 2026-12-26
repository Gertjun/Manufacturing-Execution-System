-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Of een melding bij deze registratie hoort (ook als zij al is afgehandeld).
CREATE FUNCTION measurement_correction_belongs(p_request uuid,p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM measurement_correction_request WHERE id=p_request AND registration_id=p_registration)
$$;
