-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION job_order_equipment_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; ctx record; req recipe_equipment_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Middelplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Middelen van vrijgegeven werk wijzigen alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_equipment_requirement_id,NEW.equipment_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_equipment_requirement_id,OLD.equipment_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Middelplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe middelplanning is actief' USING ERRCODE='22023'; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_equipment_requirement WHERE id=NEW.recipe_equipment_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Middelenvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF req.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment
        WHERE equipment_id=NEW.equipment_id AND equipment_class_id=req.equipment_class_id) THEN
        RAISE EXCEPTION 'Middel hoort niet bij de vereiste middelklasse' USING ERRCODE='23514';
    END IF;
    IF NOT planning_equipment_in_area(NEW.equipment_id,w.hierarchy_id) THEN
        RAISE EXCEPTION 'Middel ligt buiten het gebied van het lot' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_equipment_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_equipment_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal middelen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
