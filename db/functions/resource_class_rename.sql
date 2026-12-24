-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_class_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_catalog_actor();
    SELECT change_no INTO current_no FROM equipment_class WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Equipmentklasse ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment_class SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;
