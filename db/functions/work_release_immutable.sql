-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_release_immutable()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    RAISE EXCEPTION 'Uitgiftebewijs is onveranderlijk' USING ERRCODE='55000';
END $function$;

REVOKE ALL ON FUNCTION work_release_immutable(), job_order_batch_link_guard(), job_order_active_dispatch(uuid),
    batch_work_release_guard(), work_release_blockers(uuid,uuid), work_release_preview(uuid[]),
    work_release_next_batchnumber(), work_release_authenticate(uuid,text),
    work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text),
    work_release_revoke_lock(uuid,integer), work_release_revoke_confirmed(uuid,integer,text,text),
    work_release_cancel_confirmed(uuid,integer,text,text) FROM PUBLIC;
