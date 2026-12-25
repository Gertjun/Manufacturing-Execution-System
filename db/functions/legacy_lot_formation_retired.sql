-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION legacy_lot_formation_retired() RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Zo een lot samenstellen kan niet meer: de planner of de ploegleider deelt batches in een lot in, daarna vorm je het lot in de lotstap' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION legacy_lot_formation_retired() FROM PUBLIC;
