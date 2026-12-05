-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_execution_route(lot_id uuid)
RETURNS TABLE(processtap_id uuid, plek integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH frozen AS (
        SELECT s.id, item.position::integer
          FROM lot_control_recipe x
          CROSS JOIN LATERAL jsonb_array_elements_text(x.lot_route) WITH ORDINALITY AS item(code,position)
          LEFT JOIN processtap s ON s.code=item.code
         WHERE x.lot_id=lot_execution_route.lot_id
    )
    SELECT f.id,f.position FROM frozen f
     WHERE (SELECT count(*)=count(DISTINCT id) FROM frozen)
    UNION ALL
    SELECT r.processtap_id,r.plek
      FROM lot l CROSS JOIN LATERAL route(lot_product(l.id)) r
      JOIN processtap s ON s.id=r.processtap_id AND s.niveau='lot'
     WHERE l.id=lot_execution_route.lot_id AND NOT EXISTS (
         SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=l.id
     )
$$;

REVOKE ALL ON FUNCTION lot_execution_route(uuid),lot_execution_previous(uuid,uuid),lot_execution_last(uuid) FROM PUBLIC;
