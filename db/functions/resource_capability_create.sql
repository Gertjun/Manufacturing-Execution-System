-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Identiteit en eerste revisie in dezelfde transactie; geen lege capability
-- via de applicatie. Een fout in de revisie draait ook de identiteit terug.
CREATE FUNCTION resource_capability_create(p_equipment uuid,p_property uuid,p_value numeric,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
    actor:=resource_scoped_actor(NULL,p_equipment);
    INSERT INTO equipment_capability(equipment_id,property_definition_id)
        VALUES (p_equipment,p_property) RETURNING id INTO target;
    INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason)
        VALUES (target,1,p_value,actor,p_reason);
    RETURN target;
END $$;
