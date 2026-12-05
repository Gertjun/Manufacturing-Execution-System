-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION production_order_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Productieorder wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Ordercode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'draft' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe productieorder start als concept' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('PO', NEW.created_at);
        RETURN NEW;
    END IF;
    IF NEW.id <> OLD.id OR NEW.code <> OLD.code OR NEW.created_at <> OLD.created_at OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Identiteit van een productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status IN ('closed','cancelled') THEN
        RAISE EXCEPTION 'Afgesloten of geannuleerde productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    -- Wat er gevraagd wordt ligt vast zodra de order planbaar is.
    IF OLD.status <> 'draft' AND (NEW.product_id <> OLD.product_id OR NEW.requested_quantity <> OLD.requested_quantity
        OR NEW.measurement_unit_id <> OLD.measurement_unit_id) THEN
        RAISE EXCEPTION 'Product en hoeveelheid liggen vast na vrijgave voor planning' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
        (('draft','released'),('draft','cancelled'),('released','closed'),('released','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang productieorder' USING ERRCODE='22023';
    END IF;
    IF NEW.status IN ('closed','cancelled') AND (NEW.product_id, NEW.requested_quantity, NEW.measurement_unit_id, NEW.due_at,
        NEW.priority, NEW.external_reference, NEW.description) IS DISTINCT FROM (OLD.product_id, OLD.requested_quantity,
        OLD.measurement_unit_id, OLD.due_at, OLD.priority, OLD.external_reference, OLD.description) THEN
        RAISE EXCEPTION 'Afsluiten of annuleren wijzigt geen inhoud' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
