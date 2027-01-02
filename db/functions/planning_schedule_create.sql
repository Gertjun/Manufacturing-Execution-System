-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Work schedules: gebiedsscope uit de expliciete scopemapping.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_schedule_create(p_hierarchy uuid,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; lvl text; target work_schedule%ROWTYPE;
BEGIN
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.schedule.manage',p_hierarchy,NULL);
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,description,created_by)
    VALUES (p_hierarchy,lvl,p_from,p_until,1,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',1,'change_no',0);
END $$;
