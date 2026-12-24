-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_workstation_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_catalog_actor();
    RETURN jsonb_build_object(
        'workstations',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',p.id,'name',p.naam,'location',p.locatie,'active',p.actief) ORDER BY p.naam)
            FROM pc p),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
            FROM equipment e),'[]'::jsonb),
        'assignments',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',w.id,'pc_id',w.pc_id,'equipment_id',w.equipment_id,
            'opened_at',w.opened_at,'opened_by',w.opened_by,'opened_by_name',g.gebruikersnaam,
            'open_reason',w.open_reason,'closed_at',w.closed_at,'closed_by',w.closed_by,
            'closed_by_name',c.gebruikersnaam,'close_reason',w.close_reason)
            ORDER BY w.opened_at DESC,w.id)
            FROM equipment_workstation w JOIN gebruiker g ON g.id=w.opened_by
            LEFT JOIN gebruiker c ON c.id=w.closed_by),'[]'::jsonb)
    );
END $$;

REVOKE ALL ON FUNCTION resource_workstation_list(),resource_downtime_choices(uuid,uuid),
    resource_downtime_list() FROM PUBLIC;
