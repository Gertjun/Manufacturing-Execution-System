-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Het nummer waarmee een lot gevormd wordt; zet meteen de koppeling voor lot_number_guard.
CREATE FUNCTION lot_number_for(p_request uuid,p_typed text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE issued text;
BEGIN
    -- Slotvolgorde order, lot: zo kan een nummering die net wordt ingesteld dit lot niet tussendoor een nummer geven.
    PERFORM 1 FROM production_order WHERE id=(SELECT production_order_id FROM work_request WHERE id=p_request) FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=p_request FOR UPDATE;
    SELECT number INTO issued FROM lot_number WHERE work_request_id=p_request;
    IF issued IS NULL THEN RETURN p_typed; END IF;
    IF p_typed IS NOT NULL AND p_typed<>issued THEN
        RAISE EXCEPTION 'Dit lot heeft al lotnummer %; laad het scherm opnieuw', issued USING ERRCODE='22023';
    END IF;
    PERFORM set_config('fabriek.lot_number_request',p_request::text,true);
    RETURN issued;
END $$;
