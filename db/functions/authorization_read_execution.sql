-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén concrete doelcontext, zonder de scopes van verschillende grants te combineren.
CREATE FUNCTION authorization_read_execution(p_user uuid,p_product uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek,public AS $$
 SELECT authorization_permits(p_user,'execution.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'inspection.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'engineering.execution.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'analysis.execution.read',NULL,p_product,NULL)
$$;
