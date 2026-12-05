-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_workstation_open(p_pc uuid,p_equipment uuid,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
    actor:=resource_catalog_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Werkstationkoppeling vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM pc WHERE id=p_pc FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend werkstation' USING ERRCODE='23503';
    END IF;
    IF resource_catalog_actor() IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijke bevoegdheid gewijzigd' USING ERRCODE='42501';
    END IF;
    INSERT INTO equipment_workstation(pc_id,equipment_id,opened_by,open_reason)
        VALUES (p_pc,p_equipment,actor,p_reason) RETURNING id INTO target;
    RETURN target;
END $$;

REVOKE ALL ON FUNCTION resource_workstation_open(uuid,uuid,text),
    resource_workstation_close(uuid,text) FROM PUBLIC;
