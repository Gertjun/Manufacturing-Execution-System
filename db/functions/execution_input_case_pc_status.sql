-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_input_case_pc_status(p_pc uuid,p_cases jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF actor IS NULL OR p_pc IS NULL THEN
        RAISE EXCEPTION 'Geen persoonlijke sessie op een bekende pc' USING ERRCODE='42501';
    END IF;
    IF p_cases IS NULL OR jsonb_typeof(p_cases)<>'array' OR jsonb_array_length(p_cases)>100 THEN
        RAISE EXCEPTION 'Ongeldige opvraag van zaakstatus' USING ERRCODE='22023';
    END IF;
    -- Alleen geldige UUID's; een ander stuk tekst wordt overgeslagen. Alleen zaken die op deze pc zijn vastgelegd.
    SELECT coalesce(jsonb_agg(jsonb_build_object('case_id',c.id,'status',c.status) ORDER BY c.id),'[]'::jsonb) INTO result
      FROM execution_input_case c
     WHERE c.pc_id=p_pc
       AND c.id IN (SELECT e.value::uuid FROM jsonb_array_elements_text(p_cases) e(value)
                     WHERE e.value ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
    RETURN result;
END $$;

REVOKE ALL ON FUNCTION execution_input_case_pc_status(uuid,jsonb) FROM PUBLIC;
COMMENT ON FUNCTION execution_input_case_pc_status(uuid,jsonb) IS
    'D174 (#177): status only (open, handled, rejected) of input cases recorded on this pc, for a personal session; no content, person or reason.';
