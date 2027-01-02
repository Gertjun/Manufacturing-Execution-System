-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Volgend nummer voor een lot. De regel van het product is het slot: gelijktijdige aanvragen krijgen opeenvolgende nummers.
CREATE FUNCTION lot_number_issue(p_request uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; rule product_lot_numbering%ROWTYPE; result text;
BEGIN
    SELECT o.product_id INTO product FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request;
    SELECT * INTO rule FROM product_lot_numbering WHERE product_id=product FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF length(rule.next_number::text)>rule.digits THEN
        RAISE EXCEPTION 'De lotnummers van dit product zijn op; pas de nummering aan bij Producten' USING ERRCODE='55000';
    END IF;
    result:=rule.prefix||lpad(rule.next_number::text,rule.digits,'0');
    IF EXISTS (SELECT 1 FROM lot_number WHERE number=result) OR EXISTS (SELECT 1 FROM lot WHERE lotnummer=result) THEN
        RAISE EXCEPTION 'Lotnummer % is al gebruikt; pas de nummering aan bij Producten', result USING ERRCODE='23505';
    END IF;
    INSERT INTO lot_number(number,product_id,work_request_id) VALUES (result,product,p_request);
    UPDATE product_lot_numbering SET next_number=next_number+1 WHERE product_id=product;
    RETURN result;
END $$;
