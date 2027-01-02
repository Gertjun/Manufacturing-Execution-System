-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_schedule_lock(p_id uuid,p_expected integer) RETURNS work_schedule
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE;
BEGIN
    SELECT * INTO s FROM work_schedule WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende work schedule' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.schedule.manage',s.hierarchy_id,NULL);
    IF s.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work schedule is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN s;
END $$;
