-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voor het invoerscherm: meldingen die niet vanzelf zijn gekozen en nog geen Akkoord kregen.
CREATE FUNCTION lot_contract_equipment_reports(p_reg uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Leest alleen eis, middel, reden en moment, zoals de rest van het registratiedetail (de route toetst het leesrecht).
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('eis',x.requirement_code,'middel',x.equipment_code,
            'status',coalesce(x.decision,'review'),'reden',lot_contract_equipment_problem_text(x.problem,x.equipment_code),
            'gemeld_op',x.device_at) ORDER BY x.recorded_at,x.id)
        FROM lot_contract_equipment_report x WHERE x.registration_id=p_reg AND x.outcome='review'
         AND x.decision IS DISTINCT FROM 'accepted'),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION lot_contract_equipment_reports(uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_reports(uuid) IS
'D172: reported equipment of a lot step that awaits or failed supervisor review.';
