-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Mag deze persoon dit lot uitvoeren? Voor elk product van het lot, ook bij een lot zonder batches.
CREATE FUNCTION production_lot_in_scope(p_actor uuid,p_lot uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM lot_scope_products(p_lot)) AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) s
        WHERE NOT (authorization_permits(p_actor,'execution.start',NULL,s.product_id,NULL) OR authorization_permits(p_actor,'execution.record',NULL,s.product_id,NULL)))
$$;

REVOKE ALL ON FUNCTION production_lot_in_scope(uuid,uuid) FROM PUBLIC;
