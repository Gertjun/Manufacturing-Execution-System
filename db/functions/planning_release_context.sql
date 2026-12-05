-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Releasecontext van een job order: product, receptversie en eenheid van de referentieformule.
CREATE FUNCTION planning_release_context(p_release uuid, OUT product_id uuid, OUT master_recipe_id uuid,
    OUT recipe_version_id uuid, OUT unit_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT m.product_id, m.id, r.recipe_version_id, f.reference_unit_id
      FROM recipe_release r JOIN master_recipe m ON m.id = r.master_recipe_id
      LEFT JOIN recipe_formula f ON f.recipe_version_id = r.recipe_version_id
     WHERE r.id = p_release
$$;

REVOKE ALL ON FUNCTION planning_release_context(uuid), work_request_guard(), job_order_guard(),
    work_request_history_guard(), job_order_history_guard(), work_request_history_required(), job_order_history_required(),
    production_order_open_work_guard(),
    planning_request_create(uuid,uuid,uuid,integer,text), planning_request_lock(uuid,integer),
    planning_request_update(uuid,integer,text,text), planning_request_cancel(uuid,integer,text),
    planning_job_create(uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer), planning_job_lock(uuid,integer),
    planning_job_update(uuid,integer,uuid,numeric,uuid,timestamptz,timestamptz,integer),
    planning_job_cancel(uuid,integer,text) FROM PUBLIC;
