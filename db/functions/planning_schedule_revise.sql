-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Nieuwe conceptrevisie van een gepubliceerde schedule (zelfde gebied, expliciete voorganger).
CREATE FUNCTION planning_schedule_revise(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; target work_schedule%ROWTYPE;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,description,created_by)
    VALUES (s.hierarchy_id,s.hierarchy_level,p_from,p_until,s.revision+1,s.id,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',target.revision,'change_no',0);
END $$;
