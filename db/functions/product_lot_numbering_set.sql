-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Instellen of wijzigen. Geldt voor nieuwe lots; open lots zonder nummer krijgen er bij de eerste keer meteen een.
CREATE FUNCTION product_lot_numbering_set(p_product uuid,p_expected integer,p_prefix text,p_digits integer,p_next bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prefix_ text:=upper(btrim(coalesce(p_prefix,''))); old product_lot_numbering%ROWTYPE; request uuid; assigned integer:=0;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'engineering.product.manage',NULL,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit product te beheren' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM product WHERE id=p_product;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend product' USING ERRCODE='23503'; END IF;
    IF prefix_ !~ '^[A-Z]([A-Z0-9-]{0,10}[A-Z-])?$' THEN
        RAISE EXCEPTION 'Beginletters: hoogstens 12 hoofdletters, cijfers of streepjes; begin met een letter en eindig niet op een cijfer' USING ERRCODE='22023';
    END IF;
    IF prefix_ ~ '^[BL]-' THEN RAISE EXCEPTION 'B- en L- zijn al in gebruik voor batchnummers en oude lotnummers' USING ERRCODE='22023'; END IF;
    IF p_digits IS NULL OR p_digits NOT BETWEEN 3 AND 10 OR p_next IS NULL OR p_next<1 OR length(p_next::text)>p_digits THEN
        RAISE EXCEPTION 'Kies 3 tot 10 cijfers en een volgend nummer dat daarin past' USING ERRCODE='22023';
    END IF;
    -- Eén wijziging tegelijk, ook als er nog geen regel is.
    PERFORM pg_advisory_xact_lock(84018,hashtext(p_product::text));
    SELECT * INTO old FROM product_lot_numbering WHERE product_id=p_product FOR UPDATE;
    IF coalesce(old.change_no,-1) IS DISTINCT FROM coalesce(p_expected,-1) THEN
        RAISE EXCEPTION 'De nummering is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM product_lot_numbering WHERE prefix=prefix_ AND product_id<>p_product) THEN
        RAISE EXCEPTION 'Een ander product gebruikt deze beginletters al' USING ERRCODE='23505';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_number n WHERE n.number ~ ('^'||prefix_||'[0-9]+$') AND substr(n.number,length(prefix_)+1)::numeric>=p_next) THEN
        RAISE EXCEPTION 'Vanaf dit nummer zijn al lotnummers uitgegeven; kies een hoger volgend nummer' USING ERRCODE='22023';
    END IF;
    INSERT INTO product_lot_numbering(product_id,prefix,digits,next_number) VALUES (p_product,prefix_,p_digits,p_next)
    ON CONFLICT (product_id) DO UPDATE SET prefix=EXCLUDED.prefix,digits=EXCLUDED.digits,next_number=EXCLUDED.next_number,change_no=product_lot_numbering.change_no+1;
    FOR request IN SELECT w.id FROM work_request w JOIN production_order o ON o.id=w.production_order_id
         WHERE o.product_id=p_product AND w.status='planned' AND NOT EXISTS (SELECT 1 FROM lot_number n WHERE n.work_request_id=w.id) ORDER BY w.created_at,w.code LOOP
        PERFORM 1 FROM work_request WHERE id=request AND status='planned' FOR UPDATE;
        CONTINUE WHEN NOT FOUND;
        PERFORM lot_number_issue(request); assigned:=assigned+1;
    END LOOP;
    RETURN (SELECT jsonb_build_object('product_id',product_id,'prefix',prefix,'digits',digits,'next_number',next_number,'change_no',change_no,'assigned',assigned)
              FROM product_lot_numbering WHERE product_id=p_product);
END $$;
