-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_property_append(p_version uuid,p_kind text,p_expected integer,p_value numeric,p_unit uuid,p_conditions text,p_source text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cur integer; target uuid;
BEGIN
    actor:=material_manage_actor();
    PERFORM 1 FROM material_definition_version WHERE id=p_version FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('material_property_value:'||p_version::text||':'||coalesce(p_kind,''),0));
    SELECT coalesce(max(revision),0) INTO cur FROM material_property_value WHERE material_version_id=p_version AND property_kind=p_kind;
    IF p_expected IS DISTINCT FROM cur THEN RAISE EXCEPTION 'Materiaaleigenschap is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    INSERT INTO material_property_value(material_version_id,property_kind,revision,value,unit_id,conditions,source_reference,created_by)
    VALUES (p_version,p_kind,cur+1,p_value,p_unit,btrim(p_conditions),btrim(p_source),actor) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'revision',cur+1);
END $$;
