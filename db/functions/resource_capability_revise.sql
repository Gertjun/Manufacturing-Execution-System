-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Autoriseer op de onveranderlijke, serverzijdig afgeleide middelcontext.
-- Onbekende doelen worden niet als globale scope behandeld.
CREATE FUNCTION resource_capability_revise(p_capability uuid,p_expected integer,p_value numeric,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_equipment uuid; previous_revision integer; next_revision integer;
BEGIN
    SELECT equipment_id INTO v_equipment FROM equipment_capability WHERE id=p_capability;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actuele middelenbeheerbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    actor:=resource_scoped_actor(NULL,v_equipment);
    PERFORM id FROM equipment_capability WHERE id=p_capability FOR UPDATE;
    SELECT coalesce(max(revision),0) INTO previous_revision
        FROM equipment_capability_revision WHERE capability_id=p_capability;
    IF previous_revision=0 OR previous_revision IS DISTINCT FROM p_expected OR previous_revision=2147483647 THEN
        RAISE EXCEPTION 'Capability ontbreekt of revisie is verouderd' USING ERRCODE='40001';
    END IF;
    next_revision:=previous_revision+1;
    INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason)
        VALUES (p_capability,next_revision,p_value,actor,p_reason);
    RETURN next_revision;
END $$;
