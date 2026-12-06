-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: een lot met lotcontract mag dezelfde stap meer dan eens in zijn route hebben.
CREATE OR REPLACE FUNCTION lot_execution_route(lot_id uuid)
RETURNS TABLE(processtap_id uuid, plek integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH frozen AS (
        SELECT s.id, item.position::integer
          FROM lot_control_recipe x
          CROSS JOIN LATERAL jsonb_array_elements_text(x.lot_route) WITH ORDINALITY AS item(code,position)
          LEFT JOIN processtap s ON s.code=item.code
         WHERE x.lot_id=lot_execution_route.lot_id
    )
    -- D151: de bevroren route van een lot met lotcontract (geactiveerd work request) mag dezelfde stap meer dan
    -- eens bevatten (herhaalde lotfase); een onbekende stap of een dubbele stap in een ander lot blijft onuitvoerbaar.
    SELECT f.id,f.position FROM frozen f
     WHERE (SELECT count(*)=count(id) FROM frozen)
       AND ((SELECT count(*)=count(DISTINCT id) FROM frozen)
            OR EXISTS (SELECT 1 FROM lot_control_recipe x JOIN work_request_lot_activation a ON a.work_request_id=x.work_request_id
                        WHERE x.lot_id=lot_execution_route.lot_id))
    UNION ALL
    SELECT r.processtap_id,r.plek
      FROM lot l CROSS JOIN LATERAL route(lot_product(l.id)) r
      JOIN processtap s ON s.id=r.processtap_id AND s.niveau='lot'
     WHERE l.id=lot_execution_route.lot_id AND NOT EXISTS (
         SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=l.id
     )
$$;

REVOKE ALL ON FUNCTION lot_execution_route(uuid),lot_execution_previous(uuid,uuid),lot_execution_last(uuid) FROM PUBLIC;
