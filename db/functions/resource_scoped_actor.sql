-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Context wordt uitsluitend uit de catalogus afgeleid. Geen productcontext.
CREATE FUNCTION resource_scoped_actor(p_hierarchy uuid,p_equipment uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_hierarchy uuid; v_area text; v_equipment text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_equipment IS NOT NULL THEN
        SELECT hierarchy_id INTO v_hierarchy FROM equipment WHERE id=p_equipment;
        SELECT equipment_code INTO v_equipment FROM resource_equipment_scope WHERE equipment_id=p_equipment;
    ELSE
        v_hierarchy:=p_hierarchy;
    END IF;
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=v_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code INTO v_area FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id
        WHERE a.level='area';
    IF authorization_permits(actor,'resource.catalog.manage',v_area,NULL,v_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele middelenbeheerbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;
