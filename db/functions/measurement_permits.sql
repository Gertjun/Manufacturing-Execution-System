-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.measurement_permits(p_actor uuid, p_permission text, p_registration uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,NULL,r.product_id,NULL)
               AND (r.lot_id IS NULL OR NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
                    AND authorization_permits(p_actor,p_permission,NULL,b.product_id,NULL) IS NOT TRUE))
          FROM stapregistratie r WHERE r.id=p_registration),false)
$function$;
