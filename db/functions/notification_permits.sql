-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION notification_permits(p_user uuid,p_roles text[],p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT ('ploegleider'=ANY(p_roles) AND authorization_permits(p_user,'execution.correct',NULL,p_product,NULL))
 OR ('kwaliteit'=ANY(p_roles) AND authorization_permits(p_user,'inspection.decide',NULL,p_product,NULL))
 OR ('kwaliteit_meten'=ANY(p_roles) AND authorization_permits(p_user,'inspection.record',NULL,p_product,NULL))
 OR ('planner'=ANY(p_roles) AND authorization_permits(p_user,'planning.manage',NULL,p_product,NULL))
 OR ('productiemanager'=ANY(p_roles) AND authorization_permits(p_user,'operations.rework.order',NULL,p_product,NULL))
 OR ('process_engineer'=ANY(p_roles) AND authorization_permits(p_user,'recipe.draft.manage',NULL,p_product,NULL))
$$;
