-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_advance_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ctx record; b batch%ROWTYPE; f text[]:='{}'; now_ timestamptz:=clock_timestamp(); span tstzrange;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    d:=job_order_active_dispatch(p_job);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RETURN ARRAY['not_dispatched']; END IF;
    SELECT * INTO b FROM batch WHERE id=j.batch_id;
    IF j.lot_id IS NULL AND b.status<>'gepland' THEN RETURN ARRAY['already_started']; END IF;
    IF coalesce(b.geplande_dag,(j.planned_start AT TIME ZONE fabriekstijdzone())::date)<=current_date THEN RETURN ARRAY['not_later']; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=now_ THEN f:=array_append(f,'dispatch_expired'); END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=d.recipe_release_id) THEN f:=array_append(f,'release_withdrawn'); END IF;
    ctx:=planning_release_context(d.recipe_release_id);
    IF recipe_effective_release(ctx.master_recipe_id,now_,now_) IS DISTINCT FROM ctx.recipe_version_id THEN f:=array_append(f,'recipe_not_effective'); END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN f:=array_append(f,'batch_held'); END IF;
    span:=tstzrange(now_,now_+(j.planned_end-j.planned_start),'[)');
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order_equipment_plan p2 ON p2.equipment_id=p.equipment_id AND p2.removed_at IS NULL
                 JOIN job_order j2 ON j2.id=p2.job_order_id AND j2.id<>j.id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                  AND (j2.status='in_execution' OR (j2.status='dispatched' AND (tstzrange(j2.planned_start,j2.planned_end,'[)') && span OR batch_advanced(j2.batch_id) OR lot_advanced(j2.lot_id))))) THEN
        f:=array_append(f,'equipment_conflict');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL AND NOT planning_qualified(p.user_id,q.qualification_code,now_)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN f:=f||control_recipe_start_findings(j.id); END IF;
    RETURN f;
END $function$;
