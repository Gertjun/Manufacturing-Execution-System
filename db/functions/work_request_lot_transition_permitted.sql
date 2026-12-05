-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_transition_permitted(p_actor uuid,p_area text,p_product uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT p_area IS NOT NULL AND p_product IS NOT NULL
       AND authorization_permits(p_actor,'execution.lot.create',p_area,p_product,NULL)
       AND authorization_permits(p_actor,'execution.correct',p_area,p_product,NULL)
       AND EXISTS (
           SELECT 1 FROM authorization_grant g
            WHERE g.user_id=p_actor AND g.role_code='shift_supervisor'
              AND g.revoked_at IS NULL AND g.valid_from<=clock_timestamp()
              AND (g.valid_until IS NULL OR g.valid_until>clock_timestamp())
              AND (g.area_code IS NULL OR g.area_code=p_area)
              AND (g.product_id IS NULL OR g.product_id=p_product)
              AND g.equipment_code IS NULL
       )
$$;
