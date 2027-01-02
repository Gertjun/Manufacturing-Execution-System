-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voor welke producten iemand bevoegd moet zijn bij een lot: die van alle batches, of het product van een rechtstreeks lot.
CREATE FUNCTION lot_scope_products(p_lot uuid) RETURNS TABLE(product_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.product_id FROM batch b WHERE b.lot_id=p_lot
    UNION
    SELECT l.direct_product_id FROM lot l WHERE l.id=p_lot AND l.direct_product_id IS NOT NULL
$$;
