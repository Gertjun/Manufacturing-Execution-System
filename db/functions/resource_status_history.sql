-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_status_history(p_equipment uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF resource_status_visible(actor,p_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele middelenstatuscontext' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('revision',r.revision,'status',r.status,'reason',r.reason,
        'created_at',r.created_at,'created_by',r.created_by,'created_by_name',g.gebruikersnaam)
        ORDER BY r.revision DESC),'[]'::jsonb)
    INTO result FROM equipment_status_history r JOIN gebruiker g ON g.id=r.created_by
        WHERE r.equipment_id=p_equipment;
    RETURN result;
END $$;
