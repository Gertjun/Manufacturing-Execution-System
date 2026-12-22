-- #161 / G-161-B2 N04 (D164): een zaak hoort pas bij een lokale actie als ook het moment van invoer
-- (x-batchgui-moment, opgeslagen als registered_at) gelijk is. Hergebruik van dezelfde sleutel voor een ander
-- verzoek van dezelfde gebruiker geeft zo geen bevestiging. Volledige CREATE OR REPLACE (D145); rechten ongewijzigd.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION execution_input_case_lookup(p_requests jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF p_requests IS NULL OR jsonb_typeof(p_requests)<>'array' OR jsonb_array_length(p_requests)>100 THEN
        RAISE EXCEPTION 'Ongeldige opvraag van offline zaken' USING ERRCODE='22023';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('path',e.item->>'path','request_key',e.item->>'request_key',
            'registered_at',e.item->>'registered_at','case_id',c.id,'status',c.status) ORDER BY e.ord)
        FROM jsonb_array_elements(p_requests) WITH ORDINALITY AS e(item,ord)
        JOIN execution_input_case c
          ON c.source_path=left(coalesce(nullif(e.item->>'path',''),'?'),200)
         AND c.request_key=left(e.item->>'request_key',200)
         AND c.user_id=actor
         AND c.registered_at IS NOT NULL
         AND c.registered_at=CASE WHEN e.item->>'registered_at' ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:?\d{2})$'
                                  THEN (e.item->>'registered_at')::timestamptz END
        WHERE jsonb_typeof(e.item)='object' AND coalesce(e.item->>'request_key','')<>''),'[]'::jsonb);
END $$;
