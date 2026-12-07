-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION paper_fallback_create(p_report uuid, p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_report start_block_report%ROWTYPE; v_product uuid; v_id uuid;
BEGIN
    v_actor:=execution_transaction_actor();
    IF length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 500 THEN
        RAISE EXCEPTION 'Geef een reden voor doorgaan op papier' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_report FROM start_block_report WHERE id=p_report FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende blokkademelding' USING ERRCODE='22023'; END IF;
    SELECT product_id INTO v_product FROM batch WHERE id=v_report.batch_id;
    IF NOT authorization_permits(v_actor,'execution.correct',NULL,v_product,NULL) THEN
        RAISE EXCEPTION 'Alleen een ploegleider kan doorgaan op papier vastleggen' USING ERRCODE='42501';
    END IF;
    -- Alleen bij een blokkade door instellingen, en alleen zolang die blokkade nog bestaat.
    IF NOT v_report.configuration_block OR NOT start_block_is_configuration(v_report.batch_id,v_report.processtap_id) THEN
        RAISE EXCEPTION 'Doorgaan op papier kan alleen bij een blokkade door de receptinstellingen die nog bestaat' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM paper_fallback WHERE report_id=p_report) THEN
        RAISE EXCEPTION 'Voor deze melding is al doorgaan op papier vastgelegd' USING ERRCODE='23505';
    END IF;
    INSERT INTO paper_fallback(report_id,reason,decided_by) VALUES (p_report,btrim(p_reason),v_actor) RETURNING id INTO v_id;
    RETURN v_id;
END $$;
