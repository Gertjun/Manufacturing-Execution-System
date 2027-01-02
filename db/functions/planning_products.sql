-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_products() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'code',p.code,'name',p.naam,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,p.id,NULL),false)) ORDER BY p.code)
        FROM product p WHERE p.actief AND (planning_can_read(actor,NULL,p.id)
            OR EXISTS (SELECT 1 FROM resource_area_scope s WHERE planning_can_read(actor,s.hierarchy_id,p.id)))),'[]');
END $$;
