-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.job_order_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE wr work_request%ROWTYPE; source work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; effective uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Job order wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Jobcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe job order start als gepland' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('JO', NEW.created_at);
        -- D188: zonder eigen order of gebied volgt de batch die van het lot, zoals voorheen.
        IF NEW.work_request_id IS NOT NULL THEN
            SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id;
            IF NEW.production_order_id IS NULL THEN NEW.production_order_id := wr.production_order_id; END IF;
            IF NEW.hierarchy_id IS NULL THEN NEW.hierarchy_id := wr.hierarchy_id; END IF;
        END IF;
        SELECT level INTO NEW.hierarchy_level FROM equipment_hierarchy WHERE id = NEW.hierarchy_id;
    ELSE
        IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.created_at, NEW.created_by)
           IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level, OLD.created_at, OLD.created_by) THEN
            RAISE EXCEPTION 'Identiteit van een job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        -- D188: indelen in een lot is een eigen handeling. Die wijzigt niets aan plan, uitgifte of uitvoering, ook de teller niet.
        IF NEW.work_request_id IS DISTINCT FROM OLD.work_request_id THEN
            IF coalesce(current_setting('fabriek.job_lot_assignment',true),'') <> 'on' THEN
                RAISE EXCEPTION 'Een batch wisselt alleen van lot via het indelen' USING ERRCODE='55000';
            END IF;
            IF to_jsonb(NEW) - 'work_request_id' - 'sequence' IS DISTINCT FROM to_jsonb(OLD) - 'work_request_id' - 'sequence' THEN
                RAISE EXCEPTION 'Indelen wijzigt alleen het lot van een batch' USING ERRCODE='55000';
            END IF;
            IF OLD.status = 'cancelled' THEN RAISE EXCEPTION 'Een geannuleerde batch deel je niet in' USING ERRCODE='55000'; END IF;
            PERFORM 1 FROM work_request WHERE id IN (OLD.work_request_id, NEW.work_request_id) ORDER BY id FOR UPDATE;
            SELECT * INTO source FROM work_request WHERE id = OLD.work_request_id;
            SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id;
            IF 'direct_lot' IN (source.production_mode, wr.production_mode) THEN
                RAISE EXCEPTION 'Een rechtstreeks lot heeft geen batches; indelen kan niet' USING ERRCODE='55000';
            END IF;
            IF source.status <> 'planned' OR wr.status <> 'planned' THEN
                RAISE EXCEPTION 'De samenstelling van een gevormd of geannuleerd lot ligt vast' USING ERRCODE='55000';
            END IF;
            IF EXISTS (SELECT 1 FROM batch WHERE id = NEW.batch_id AND (lot_id IS NOT NULL OR (status IN ('afgekeurd','vervallen') AND NEW.work_request_id IS NOT NULL))) THEN
                RAISE EXCEPTION 'Deze batch zit al in een gevormd lot of is afgekeurd' USING ERRCODE='55000';
            END IF;
            IF NEW.work_request_id IS NULL THEN RETURN NEW; END IF;
            ctx := planning_release_context(NEW.recipe_release_id);
            PERFORM job_order_lot_match(NEW.id, NEW.work_request_id, NEW.production_order_id, ctx.recipe_version_id);
            RETURN NEW;
        END IF;
        IF NEW.change_no <> OLD.change_no + 1 THEN
            RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
        END IF;
        IF OLD.status IN ('completed','cancelled') THEN
            RAISE EXCEPTION 'Afgeronde of geannuleerde job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
            (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),('dispatched','in_execution'),
             ('in_execution','completed'),('in_execution','cancelled')) THEN
            RAISE EXCEPTION 'Ongeldige statusovergang job order' USING ERRCODE='22023';
        END IF;
        -- 0183: einde van een gestarte job order alleen door de uitvoering zelf (U4).
        IF OLD.status = 'in_execution' AND NEW.status <> OLD.status
           AND coalesce(current_setting('fabriek.execution_end',true),'') <> 'on' THEN
            RAISE EXCEPTION 'Een gestarte job order eindigt alleen via de uitvoering van de batch' USING ERRCODE='55000';
        END IF;
        -- D121: materiële wijziging van vrijgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
        END IF;
        -- D199: het lotcontract ligt vast vanaf de eerste uitgifte; een andere hoeveelheid is een nieuwe planning.
        IF OLD.lot_id IS NOT NULL AND (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id) THEN
            RAISE EXCEPTION 'Recept en hoeveelheid van een uitgegeven lot liggen vast; annuleer het en plan een nieuw lot' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> 'planned' OR (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start)
           IS NOT DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start) THEN
            RETURN NEW;
        END IF;
    END IF;
    -- Serialiseer per toekomstig lot voor de compatibiliteitscontrole.
    IF NEW.work_request_id IS NOT NULL THEN
        SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
        IF wr.status <> 'planned' AND NOT (wr.status = 'lot_issued' AND TG_OP = 'UPDATE') THEN
            RAISE EXCEPTION 'Work request is niet meer in planning' USING ERRCODE='55000';
        END IF;
    END IF;
    SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    IF o.status <> 'released' THEN
        RAISE EXCEPTION 'Productieorder is niet vrijgegeven voor planning' USING ERRCODE='55000';
    END IF;
    ctx := planning_release_context(NEW.recipe_release_id);
    IF ctx.product_id IS NULL THEN RAISE EXCEPTION 'Onbekende receptvrijgave' USING ERRCODE='23503'; END IF;
    IF ctx.product_id <> o.product_id THEN
        RAISE EXCEPTION 'Recept hoort bij een ander product dan de order' USING ERRCODE='23514';
    END IF;
    IF recipe_is_direct_lot(ctx.recipe_version_id) IS DISTINCT FROM (coalesce(wr.production_mode,'batches') = 'direct_lot') THEN
        RAISE EXCEPTION '%', CASE WHEN wr.production_mode = 'direct_lot' THEN 'Kies voor dit lot een recept dat rechtstreeks een lot maakt'
            ELSE 'Dit recept maakt rechtstreeks een lot; plan een lot in plaats van batches' END USING ERRCODE='23514';
    END IF;
    IF wr.production_mode = 'direct_lot' THEN
        IF NEW.recipe_release_id <> wr.norm_recipe_release_id THEN
            RAISE EXCEPTION 'Het recept van een gepland lot ligt vast; annuleer het lot en plan een nieuw lot' USING ERRCODE='23514';
        END IF;
        IF NEW.production_order_id <> wr.production_order_id OR EXISTS (SELECT 1 FROM job_order x WHERE x.work_request_id = wr.id AND x.id <> NEW.id) THEN
            RAISE EXCEPTION 'Een rechtstreeks lot heeft precies één opdracht' USING ERRCODE='23514';
        END IF;
    END IF;
    effective := recipe_effective_release(ctx.master_recipe_id, NEW.planned_start, clock_timestamp());
    IF effective IS DISTINCT FROM ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Receptrevisie is op het geplande begin niet de effectieve vrijgave' USING ERRCODE='23514';
    END IF;
    IF ctx.unit_id IS NULL OR ctx.unit_id <> NEW.measurement_unit_id THEN
        RAISE EXCEPTION 'Eenheid moet de eenheid van de referentieformule zijn; geen omzetting' USING ERRCODE='23514';
    END IF;
    IF NEW.work_request_id IS NOT NULL THEN
        PERFORM job_order_lot_match(NEW.id, NEW.work_request_id, NEW.production_order_id, ctx.recipe_version_id);
    END IF;
    RETURN NEW;
END $function$;
