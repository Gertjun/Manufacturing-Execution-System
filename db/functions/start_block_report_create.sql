-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION start_block_report_create(p_batch_number text, p_step_code text, p_reason_code text, p_detail text, p_pc uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE; v_step processtap%ROWTYPE; v_configuration boolean; v_id uuid;
BEGIN
    v_actor:=execution_transaction_actor();
    IF p_reason_code IS NULL OR p_reason_code NOT IN ('application_ambiguous','other') THEN
        RAISE EXCEPTION 'Onbekende reden voor een startblokkade' USING ERRCODE='22023';
    END IF;
    IF p_detail IS NOT NULL AND length(btrim(p_detail)) NOT BETWEEN 1 AND 500 THEN
        RAISE EXCEPTION 'Toelichting is hoogstens 500 tekens' USING ERRCODE='22023';
    END IF;
    IF p_reason_code='other' AND p_detail IS NULL THEN
        RAISE EXCEPTION 'Beschrijf kort wat de start tegenhoudt' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_batch FROM batch WHERE batchnummer=p_batch_number;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_batch_number USING ERRCODE='22023'; END IF;
    SELECT * INTO v_step FROM processtap WHERE code=p_step_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_step_code USING ERRCODE='22023'; END IF;
    IF NOT (authorization_permits(v_actor,'execution.start',NULL,v_batch.product_id,NULL)
            OR authorization_permits(v_actor,'execution.record',NULL,v_batch.product_id,NULL)
            OR authorization_permits(v_actor,'execution.correct',NULL,v_batch.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om voor dit product een blokkade te melden' USING ERRCODE='42501';
    END IF;
    IF p_pc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc) THEN
        RAISE EXCEPTION 'Onbekend werkstation' USING ERRCODE='22023';
    END IF;
    -- De database beslist of het een blokkade door instellingen is, niet het scherm.
    v_configuration:=p_reason_code='application_ambiguous' AND start_block_is_configuration(v_batch.id,v_step.id);
    INSERT INTO start_block_report(batch_id,processtap_id,reason_code,configuration_block,detail,reported_by,pc_id)
    VALUES (v_batch.id,v_step.id,p_reason_code,v_configuration,nullif(btrim(coalesce(p_detail,'')),''),v_actor,p_pc)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('id',v_id,'configuration_block',v_configuration,
        'paper_fallback_allowed',v_configuration AND authorization_permits(v_actor,'execution.correct',NULL,v_batch.product_id,NULL));
END $$;
