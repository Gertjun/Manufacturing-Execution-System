-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_asset_close(p_assignment uuid,p_until timestamptz) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(NULL,(SELECT equipment_id FROM equipment_asset_assignment WHERE id=p_assignment));
    IF p_until IS NULL THEN
        RAISE EXCEPTION 'Afsluitmoment is verplicht' USING ERRCODE='22004';
    END IF;
    UPDATE equipment_asset_assignment SET valid_until=p_until
        WHERE id=p_assignment AND valid_until IS NULL RETURNING id INTO target;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open assettoewijzing ontbreekt of is reeds afgesloten' USING ERRCODE='40001';
    END IF;
    RETURN target;
END $$;
