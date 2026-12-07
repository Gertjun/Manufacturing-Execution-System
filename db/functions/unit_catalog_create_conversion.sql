-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_create_conversion(p_from uuid,p_to uuid,p_numerator numeric,p_denominator numeric,p_offset numeric,p_source text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; kind uuid; semantics text;
BEGIN
 actor:=material_manage_actor();
 SELECT u.quantity_kind_id,k.value_semantics INTO kind,semantics FROM measurement_unit u JOIN quantity_kind k ON k.id=u.quantity_kind_id WHERE u.id=p_from;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende broneenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO unit_conversion(quantity_kind_id,from_unit_id,to_unit_id) VALUES(kind,p_from,p_to) RETURNING id INTO target;
 INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by)
 VALUES(target,kind,semantics,1,p_numerator,p_denominator,p_offset,p_source,actor);
 RETURN target;
END $$;
