-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_status_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_global boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    v_global:=coalesce(authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL),false) OR coalesce(authorization_permits(actor,'resource.status.read',NULL,NULL,NULL),false);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',e.id,'code',e.code,'name',e.name,'status',coalesce(r.status,'unknown'),
        'can_manage',coalesce(resource_status_manage_visible(actor,e.id),false),'revision',coalesce(r.revision,0),'reason',r.reason,'created_at',r.created_at,
        'created_by',r.created_by,'created_by_name',g.gebruikersnaam) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment e
    LEFT JOIN LATERAL (SELECT status,revision,reason,created_at,created_by FROM equipment_status_history
        WHERE equipment_id=e.id ORDER BY revision DESC LIMIT 1) r ON true
    LEFT JOIN gebruiker g ON g.id=r.created_by
    WHERE resource_status_visible(actor,e.id) IS TRUE;
    IF NOT coalesce(v_global,false) AND jsonb_array_length(result)=0 THEN
        RAISE EXCEPTION 'Geen actuele middelenstatuscontext' USING ERRCODE='42501';
    END IF;
    RETURN result;
END $$;
