-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_order_update(p_id uuid,p_expected integer,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; result_no integer;
BEGIN
    o:=planning_order_lock(p_id,p_expected);
    UPDATE production_order SET requested_quantity=p_quantity,measurement_unit_id=p_unit,due_at=p_due,priority=p_priority,
        external_reference=nullif(btrim(p_external),''),description=coalesce(p_description,''),change_no=o.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;
