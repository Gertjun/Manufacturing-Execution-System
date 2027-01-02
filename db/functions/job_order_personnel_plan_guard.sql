-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.job_order_personnel_plan_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_personnel_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Personeelsplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Personeel van uitgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_personnel_requirement_id,NEW.user_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_personnel_requirement_id,OLD.user_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Personeelsplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe personeelsplanning is actief' USING ERRCODE='22023'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_personnel_requirement WHERE id=NEW.recipe_personnel_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Personeelsvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF NEW.user_id IS NOT NULL AND NOT planning_qualified(NEW.user_id,req.qualification_code,j.planned_start) THEN
        RAISE EXCEPTION 'Persoon heeft op het geplande begin geen geldige vereiste kwalificatie' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_personnel_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_personnel_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal personen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;
