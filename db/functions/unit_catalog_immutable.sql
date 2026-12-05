-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Catalogusidentiteiten zijn onveranderlijk; correctie vereist nieuwe
-- definitie of conversierevisie, nooit wijziging van een historisch record.
CREATE FUNCTION unit_catalog_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Eenhedencatalogus en conversieversies zijn onveranderlijk' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION unit_catalog_immutable(),measurement_unit_link_guard() FROM PUBLIC;
