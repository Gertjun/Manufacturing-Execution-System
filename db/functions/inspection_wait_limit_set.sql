-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION inspection_wait_limit_set(p_product uuid,p_step uuid,p_expected integer,p_minutes integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; old inspection_wait_limit%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'inspection.decide',NULL,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Alleen wie over keuringen van dit product besluit, stelt de wachttijd in' USING ERRCODE='42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM product WHERE id=p_product) THEN RAISE EXCEPTION 'Onbekend product' USING ERRCODE='23503'; END IF;
    IF stap_meet_kwaliteit(p_step) IS NOT TRUE THEN RAISE EXCEPTION 'In deze stap meet Kwaliteit niets' USING ERRCODE='22023'; END IF;
    IF p_minutes IS NULL OR p_minutes NOT BETWEEN 5 AND 10080 THEN
        RAISE EXCEPTION 'Kies een tijd van 5 minuten tot 7 dagen' USING ERRCODE='22023';
    END IF;
    -- Eén wijziging tegelijk, ook als er nog geen regel is.
    PERFORM pg_advisory_xact_lock(84020,hashtext(p_product::text||p_step::text));
    SELECT * INTO old FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step FOR UPDATE;
    IF old.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'De wachttijd is intussen gewijzigd; laad het scherm opnieuw' USING ERRCODE='40001';
    END IF;
    IF old.wait_minutes IS DISTINCT FROM p_minutes THEN
        INSERT INTO inspection_wait_limit(product_id,processtap_id,wait_minutes) VALUES (p_product,p_step,p_minutes)
        ON CONFLICT (product_id,processtap_id) DO UPDATE SET wait_minutes=EXCLUDED.wait_minutes,change_no=inspection_wait_limit.change_no+1;
    END IF;
    RETURN (SELECT jsonb_build_object('wait_minutes',wait_minutes,'change_no',change_no) FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step);
END $$;
