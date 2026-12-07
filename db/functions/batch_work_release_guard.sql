-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- V4 bij de batchstart: het einde van de werkvrijgave telt vanaf het moment van de (offline) start.
-- Intrekking en receptintrekking blijven op servertijd: die worden nooit teruggedraaid (D129).
CREATE OR REPLACE FUNCTION batch_work_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij werkvrijgave en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe vrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkvrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) vrijgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= execution_offline_moment() THEN
            RAISE EXCEPTION 'Werkvrijgave van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        -- 0176: startvoorwaarden en onveranderlijke startbaseline (D124/C1); batches zonder Control Recipe ongewijzigd.
        IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN
            IF cardinality(control_recipe_start_findings(j.id))>0 THEN
                RAISE EXCEPTION 'Startvoorwaarden voor batch % niet voldaan: %', OLD.batchnummer, array_to_string(control_recipe_start_findings(j.id),', ') USING ERRCODE='55000';
            END IF;
            PERFORM control_recipe_start_baseline(j.id,actor);
        END IF;
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor vrijgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
