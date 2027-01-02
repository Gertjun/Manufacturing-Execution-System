-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_create_unit(p_kind uuid,p_code text,p_symbol text,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES(p_kind,p_code,p_symbol,p_name) RETURNING id INTO target;
 RETURN target;
END $$;
