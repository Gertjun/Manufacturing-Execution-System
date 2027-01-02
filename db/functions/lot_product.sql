-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_product(p_lot uuid) RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT coalesce((SELECT product_id FROM batch WHERE lot_id = p_lot ORDER BY batchnummer LIMIT 1),(SELECT direct_product_id FROM lot WHERE id = p_lot))
$$;
