-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geldige kwalificatie op een moment (zelfde regels als autorisatie, D101).
CREATE FUNCTION planning_qualified(p_user uuid,p_qualification text,p_at timestamptz) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM gebruiker u WHERE u.id=p_user AND u.actief AND NOT u.gedeeld)
       AND EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id=p_user AND q.qualification_code=p_qualification
                    AND q.valid_from<=p_at AND (q.valid_until IS NULL OR p_at<q.valid_until) AND q.revoked_at IS NULL)
$$;

REVOKE ALL ON FUNCTION planning_qualified(uuid,text,timestamptz), planning_equipment_in_area(uuid,uuid),
    job_order_equipment_plan_guard(), job_order_personnel_plan_guard(), planning_job_touch(uuid,integer),
    planning_job_assign_equipment(uuid,integer,uuid,uuid), planning_job_unassign_equipment(uuid,integer),
    planning_job_assign_personnel(uuid,integer,uuid,uuid), planning_job_unassign_personnel(uuid,integer),
    planning_resource_findings(uuid,boolean), planning_job_warnings(uuid) FROM PUBLIC;
