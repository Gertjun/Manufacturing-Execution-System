-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eerste slice: identiteit en historie append-only, ook voor de eigenaar.
-- Naamcorrectie en persoonlijke actorbinding volgen in de beheerinterface.
CREATE FUNCTION equipment_capability_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Middeleneigenschap of revisie is onveranderlijk' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION equipment_capability_immutable(),equipment_capability_revision_guard() FROM PUBLIC;
