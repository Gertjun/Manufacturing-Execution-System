-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_is_direct_lot(p_version uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM recipe_direct_lot WHERE recipe_version_id=p_version)
$$;

REVOKE ALL ON FUNCTION recipe_is_direct_lot(uuid),recipe_set_direct_lot(uuid,integer,boolean),planning_direct_lot_create(uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,text),
    direct_lot_request_cancel(uuid,uuid,text),direct_lot_scales(uuid,numeric),direct_lot_findings(uuid),direct_lot_create(uuid,uuid),direct_lot_contract_capture(uuid,uuid),
    direct_lot_member_guard(),direct_lot_evidence_required(),direct_lot_startable(uuid),direct_lot_start(uuid),direct_lot_end(),lot_scope_products(uuid) FROM PUBLIC;
