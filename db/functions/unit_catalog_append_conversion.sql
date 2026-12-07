-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_append_conversion(p_conversion uuid,p_expected integer,p_numerator numeric,p_denominator numeric,p_offset numeric,p_source text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; kind uuid; semantics text; current_revision integer;
BEGIN
 actor:=material_manage_actor();
 SELECT c.quantity_kind_id,k.value_semantics INTO kind,semantics FROM unit_conversion c JOIN quantity_kind k ON k.id=c.quantity_kind_id WHERE c.id=p_conversion FOR UPDATE OF c;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende conversie' USING ERRCODE='23503'; END IF;
 SELECT max(revision) INTO current_revision FROM unit_conversion_version WHERE conversion_id=p_conversion;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'Conversierevisie is gewijzigd' USING ERRCODE='40001'; END IF;
 INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by)
 VALUES(p_conversion,kind,semantics,current_revision+1,p_numerator,p_denominator,p_offset,p_source,actor) RETURNING id INTO target;
 RETURN target;
END $$;
