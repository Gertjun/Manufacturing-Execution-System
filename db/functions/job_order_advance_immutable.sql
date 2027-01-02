-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION job_order_advance_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN RAISE EXCEPTION 'Een besluit om werk naar voren te halen is onveranderlijk' USING ERRCODE='55000'; END $$;

REVOKE ALL ON FUNCTION job_order_advance_immutable(),batch_advanced(uuid),work_advance_findings(uuid),work_advance_confirmed(uuid,uuid,integer,text,text),
    notification_product(),notification_permits(uuid,text[],uuid),notification_reader(uuid),notify_recipe_rejection() FROM PUBLIC;
