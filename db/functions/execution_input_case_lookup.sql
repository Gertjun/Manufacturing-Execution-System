-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_input_case_lookup(p_requests jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF p_requests IS NULL OR jsonb_typeof(p_requests)<>'array' OR jsonb_array_length(p_requests)>100 THEN
        RAISE EXCEPTION 'Ongeldige opvraag van offline zaken' USING ERRCODE='22023';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('path',e.item->>'path','request_key',e.item->>'request_key',
            'case_id',c.id,'status',c.status) ORDER BY e.ord)
        FROM jsonb_array_elements(p_requests) WITH ORDINALITY AS e(item,ord)
        JOIN execution_input_case c
          ON c.source_path=left(coalesce(nullif(e.item->>'path',''),'?'),200)
         AND c.request_key=left(e.item->>'request_key',200)
         AND c.user_id=actor
        WHERE jsonb_typeof(e.item)='object' AND coalesce(e.item->>'request_key','')<>''),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION execution_input_case_lookup(jsonb) FROM PUBLIC;
