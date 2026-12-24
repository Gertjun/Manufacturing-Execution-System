-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_create_kind(p_dimension uuid,p_code text,p_name text,p_semantics text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES(p_dimension,p_code,p_name,p_semantics) RETURNING id INTO target;
 RETURN target;
END $$;
