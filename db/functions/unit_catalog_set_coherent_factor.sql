-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Beheer (bestaande materiaal- en catalogusbevoegdheid); nieuwe revisie op exact de verwachte vorige.
CREATE FUNCTION unit_catalog_set_coherent_factor(p_unit uuid,p_expected integer,p_numerator numeric,p_denominator numeric,p_source text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cur integer; target uuid;
BEGIN
    actor:=material_manage_actor();
    PERFORM 1 FROM measurement_unit WHERE id=p_unit FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende eenheid' USING ERRCODE='23503'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('measurement_unit_coherent_factor:'||p_unit::text,0));
    SELECT coalesce(max(revision),0) INTO cur FROM measurement_unit_coherent_factor WHERE unit_id=p_unit;
    IF p_expected IS DISTINCT FROM cur THEN RAISE EXCEPTION 'SI-factor is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    INSERT INTO measurement_unit_coherent_factor(unit_id,revision,factor_numerator,factor_denominator,source_reference,created_by)
    VALUES (p_unit,cur+1,p_numerator,p_denominator,btrim(p_source),actor) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'revision',cur+1);
END $$;
