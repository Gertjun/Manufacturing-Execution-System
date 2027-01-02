-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_section(state text, payload jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('status',state,'data',CASE WHEN state='recorded' THEN payload END)
$$;

REVOKE ALL ON FUNCTION genealogy_section(text,jsonb),genealogy_field(jsonb,text),genealogy_actor(uuid),
 genealogy_release(uuid,uuid),genealogy_exclusion(job_order,work_request,lot_control_recipe),
 genealogy_history(uuid,uuid[],boolean,text),genealogy_scope(uuid,uuid,uuid[],uuid[]),
 genealogy_contract(lot_contract_snapshot,work_request,lot_control_recipe,uuid,jsonb),
 lot_genealogy_read(text),lot_control_recipe_read(text) FROM PUBLIC;
