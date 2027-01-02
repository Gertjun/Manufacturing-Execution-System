-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_request_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE o production_order%ROWTYPE; ctx record; norm integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Work request wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Requestcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Nieuwe work request start als gepland zonder lot' USING ERRCODE='22023';
        END IF;
        SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
        IF o.status <> 'released' THEN
            RAISE EXCEPTION 'Work requests alleen bij een voor planning vrijgegeven order' USING ERRCODE='55000';
        END IF;
        ctx := planning_release_context(NEW.norm_recipe_release_id);
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id = NEW.norm_recipe_release_id) THEN
            RAISE EXCEPTION 'Lotnorm van een ingetrokken receptvrijgave' USING ERRCODE='23514';
        END IF;
        IF ctx.product_id IS DISTINCT FROM o.product_id THEN
            RAISE EXCEPTION 'Lotnorm hoort bij een recept van een ander product' USING ERRCODE='23514';
        END IF;
        -- D199: de productiewijze volgt uit het recept, nooit uit de aanvraag.
        NEW.production_mode := CASE WHEN recipe_is_direct_lot(ctx.recipe_version_id) THEN 'direct_lot' ELSE 'batches' END;
        IF NEW.production_mode='direct_lot' THEN
            IF NEW.nominal_batch_count IS NOT NULL THEN
                RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er is geen aantal batches' USING ERRCODE='23514';
            END IF;
            IF NOT EXISTS (SELECT 1 FROM product_lot_numbering WHERE product_id=o.product_id) THEN
                RAISE EXCEPTION 'Stel eerst de lotnummering van dit product in (Beheer, Producten)' USING ERRCODE='55000';
            END IF;
        ELSE
        SELECT nominal_batch_count INTO norm FROM recipe_lot_rule WHERE recipe_version_id = ctx.recipe_version_id;
        IF norm IS NULL OR norm <> NEW.nominal_batch_count THEN
            RAISE EXCEPTION 'Lotnorm moet exact de lotregel van de gekozen receptrevisie zijn' USING ERRCODE='23514';
        END IF;
        END IF;
        NEW.code := planning_issue_code('WR', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.norm_recipe_release_id,
        NEW.nominal_batch_count, NEW.production_mode, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level,
        OLD.norm_recipe_release_id, OLD.nominal_batch_count, OLD.production_mode, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit, order, gebied en lotnorm van een work request liggen vast' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.lot_id IS NOT NULL AND NEW.lot_id IS DISTINCT FROM OLD.lot_id THEN
        RAISE EXCEPTION 'Het lot van een werkopdracht ligt vast' USING ERRCODE='55000';
    END IF;
    IF OLD.status <> 'planned' AND NOT (OLD.status='lot_issued' AND NEW.status='cancelled') THEN
        RAISE EXCEPTION 'Gevormd of geannuleerd work request is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN (('planned','lot_formed'),('planned','lot_issued'),('planned','cancelled'),('lot_issued','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work request' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'cancelled' AND EXISTS (SELECT 1 FROM job_order WHERE work_request_id = NEW.id AND status <> 'cancelled') THEN
        RAISE EXCEPTION 'Annuleer eerst de job orders van dit work request' USING ERRCODE='55000';
    END IF;
    IF NEW.status IN ('lot_formed','lot_issued') AND NEW.status<>OLD.status AND coalesce(current_setting('fabriek.work_request_lot',true),'') <> 'on' THEN
        RAISE EXCEPTION 'Een lot ontstaat alleen in de lotstap of bij de werkuitgifte' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;
