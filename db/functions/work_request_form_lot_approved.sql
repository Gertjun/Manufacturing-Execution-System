-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Twee personen: de ingelogde persoon vormt, de genoemde persoon keurt goed.
CREATE FUNCTION work_request_form_lot_approved(p_lot uuid,p_wr uuid,p_lotnummer text,p_reason text,p_approver text,p_password text,
    p_pc uuid,p_operator uuid,p_registratie uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE product uuid; area uuid; approval jsonb;
BEGIN
    SELECT o.product_id,w.hierarchy_id INTO product,area FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_wr;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    IF btrim(coalesce(p_approver,''))='' OR coalesce(p_password,'')='' THEN
        RAISE EXCEPTION 'Naam en wachtwoord van de ploegleider vereist' USING ERRCODE='22023';
    END IF;
    IF authorization_permits(execution_transaction_actor(),'execution.lot.create',planning_area_code(area),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    approval:=lot_approver_authenticate(p_approver,p_password,planning_area_code(area),product);
    IF approval->>'status'<>'ok' THEN RETURN jsonb_build_object('status',approval->>'status'); END IF;
    RETURN work_request_form_lot_as(p_lot,p_wr,p_lotnummer,p_reason,NULL,p_pc,p_operator,p_registratie,(approval->>'id')::uuid);
END $$;
