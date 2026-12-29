-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION inspection_wait_minutes(p_product uuid,p_step uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT coalesce((SELECT wait_minutes FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step),60)
$$;

REVOKE ALL ON FUNCTION inspection_wait_minutes(uuid,uuid),inspection_wait_text(integer),inspection_ready(),
    inspection_wait_limit_list(uuid),inspection_wait_limit_set(uuid,uuid,integer,integer) FROM PUBLIC;
