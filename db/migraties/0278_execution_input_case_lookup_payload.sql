-- #161 / G-161-B3 P07, P08 (D164): de opvraag geeft ook de opgeslagen inhoud van de eigen zaak terug, zodat de pc
-- een zaak alleen koppelt bij gelijke inhoud. Het moment wordt per verzoek veilig gelezen: een ongeldig tijdstip
-- (zoals 31 februari) geeft voor dat ene verzoek geen antwoord en laat de rest van de vraag niet mislukken.
-- Volledige CREATE OR REPLACE (D145); rechten ongewijzigd.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION execution_input_case_lookup(p_requests jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; item jsonb; moment timestamptz; found_case record; result jsonb:='[]'::jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF p_requests IS NULL OR jsonb_typeof(p_requests)<>'array' OR jsonb_array_length(p_requests)>100 THEN
        RAISE EXCEPTION 'Ongeldige opvraag van offline zaken' USING ERRCODE='22023';
    END IF;
    FOR item IN SELECT e.value FROM jsonb_array_elements(p_requests) WITH ORDINALITY AS e(value,ord) ORDER BY e.ord LOOP
        CONTINUE WHEN jsonb_typeof(item)<>'object' OR coalesce(item->>'request_key','')=''
            OR coalesce(item->>'registered_at','') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:?\d{2})$';
        BEGIN
            moment:=(item->>'registered_at')::timestamptz;
        EXCEPTION WHEN OTHERS THEN
            moment:=NULL;
        END;
        CONTINUE WHEN moment IS NULL;
        SELECT c.id,c.status,c.payload INTO found_case FROM execution_input_case c
         WHERE c.source_path=left(coalesce(nullif(item->>'path',''),'?'),200)
           AND c.request_key=left(item->>'request_key',200)
           AND c.user_id=actor
           AND c.registered_at=moment;
        IF FOUND THEN
            result:=result||jsonb_build_array(jsonb_build_object('path',item->>'path','request_key',item->>'request_key',
                'registered_at',item->>'registered_at','case_id',found_case.id,'status',found_case.status,'payload',found_case.payload));
        END IF;
    END LOOP;
    RETURN result;
END $$;
