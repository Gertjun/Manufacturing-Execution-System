-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevoegd voor het product van de registratie en, bij een lot, voor alle batches daarin.
CREATE FUNCTION measurement_permits(p_actor uuid,p_permission text,p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,NULL,r.product_id,NULL)
               AND (r.lot_id IS NULL OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
                    AND authorization_permits(p_actor,p_permission,NULL,b.product_id,NULL) IS NOT TRUE))
          FROM stapregistratie r WHERE r.id=p_registration),false)
$$;
