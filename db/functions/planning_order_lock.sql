-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gedeelde lock- en scopecontrole; actuele productscope van de order is leidend.
CREATE FUNCTION planning_order_lock(p_id uuid,p_expected integer) RETURNS production_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',NULL,o.product_id);
    IF o.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Productieorder is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN o;
END $$;
