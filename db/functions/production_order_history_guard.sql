-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Statushistorie is een keten: elke regel volgt de vorige op en beschrijft de actuele stand.
CREATE FUNCTION production_order_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; prev production_order_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503';
    END IF;
    SELECT * INTO prev FROM production_order_status_history
     WHERE production_order_id = NEW.production_order_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> o.status OR NEW.change_no <> o.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de productieorder' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
