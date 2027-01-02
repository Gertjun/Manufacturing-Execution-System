-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Onveranderlijke besluitregistraties; ook onderhoud kan ze niet per ongeluk wijzigen.
CREATE FUNCTION authorization_audit_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Autorisatiebesluiten zijn onveranderlijk';
END $$;

ALTER FUNCTION authorization_audit_immutable() SET search_path = pg_catalog,fabriek,pg_temp;
