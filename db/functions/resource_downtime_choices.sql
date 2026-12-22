-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D156: keuzelijst voor middelstilstand. Toegang via de actieve koppeling pc ↔ middel; de stap moet
-- een actieve processtap zijn, maar hoeft niet aan de pc gekoppeld te zijn.
CREATE OR REPLACE FUNCTION resource_downtime_choices(p_pc uuid,p_step uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE
       OR NOT EXISTS(SELECT 1 FROM operator WHERE gebruiker_id=actor AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    IF NOT EXISTS(SELECT 1 FROM processtap s WHERE s.id=p_step AND s.actief AND s.soort='proces') THEN
        RAISE EXCEPTION 'Geen actieve processtap als context' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,
        'open_downtime_id',d.id) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment_workstation w JOIN equipment e ON e.id=w.equipment_id
    LEFT JOIN stilstand d ON d.equipment_id=e.id AND d.eind_op IS NULL
    WHERE w.pc_id=p_pc AND w.closed_at IS NULL;
    RETURN result;
END $$;
