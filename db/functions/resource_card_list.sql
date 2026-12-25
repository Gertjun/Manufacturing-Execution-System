-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De middelen waarvan deze persoon een kaart mag openen.
CREATE FUNCTION resource_card_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,'location',h.code) ORDER BY e.code),'[]'::jsonb) INTO result
      FROM equipment e LEFT JOIN equipment_hierarchy h ON h.id=e.hierarchy_id
     WHERE resource_status_visible(actor,e.id) IS TRUE OR resource_catalog_visible(actor,NULL,e.id) IS TRUE;
    IF jsonb_array_length(result)=0 THEN RAISE EXCEPTION 'Geen actuele middeleninzage' USING ERRCODE='42501'; END IF;
    RETURN result;
END $$;

REVOKE ALL ON FUNCTION resource_card_list(),resource_card_read(uuid,timestamptz,timestamptz) FROM PUBLIC;
