-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij de start van een lotpoging: grenzen en hoeveelheden op een eerdere lotweging vastzetten.
CREATE FUNCTION lot_contract_applied_scale_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE app lot_contract_application%ROWTYPE; snap lot_contract_snapshot%ROWTYPE; r record; src record;
BEGIN
    SELECT * INTO app FROM lot_contract_application WHERE id=NEW.application_id;
    SELECT * INTO snap FROM lot_contract_snapshot WHERE lot_id=app.lot_id;
    FOR r IN
        SELECT 'limit' AS kind,s.id,s.mass_parameter_id,s.reference_mass,l.target_value,l.lower_value,l.upper_value,NULL::numeric AS quantity,p.code
          FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
          JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category)
         WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
           AND p.procedural_element_id=app.recipe_occurrence_id
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(snap.evidence->'candidate'->'scale_rules') x WHERE x->>'id'=s.id::text)
        UNION ALL
        SELECT 'material',s.id,s.mass_parameter_id,s.reference_mass,NULL,NULL,NULL,m.quantity,m.code
          FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
         WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
           AND m.procedural_element_id=app.recipe_occurrence_id
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(snap.evidence->'candidate'->'material_quantities') x
                       WHERE x->>'material_requirement_id'=s.material_requirement_id::text)
    LOOP
        -- De actuele weging in de laatst afgeronde poging van de bronfase van hetzelfde lot.
        SELECT a.registration_id,v.id AS value_id,v.gemeten,se.code AS step_code INTO src
          FROM recipe_parameter p
          JOIN recipe_parameter_binding b ON b.recipe_version_id=snap.recipe_version_id AND b.parameter_id=p.id
          JOIN lot_contract_application sa ON sa.lot_id=app.lot_id AND sa.recipe_occurrence_id=p.procedural_element_id
          JOIN lot_contract_attempt a ON a.application_id=sa.id
          JOIN stapregistratie reg ON reg.id=a.registration_id AND reg.status='afgerond'
          JOIN processtap se ON se.id=reg.processtap_id
          JOIN waarde_actueel v ON v.stapregistratie_id=reg.id AND v.veld_id=b.veld_id
         WHERE p.id=r.mass_parameter_id AND sa.position<app.position
         ORDER BY a.attempt_no DESC LIMIT 1;
        IF src.value_id IS NULL OR NOT (src.gemeten>0 AND src.gemeten<'Infinity'::numeric) THEN
            RAISE EXCEPTION 'De lotweging voor % ontbreekt; rond eerst de stap met die weging af', r.code USING ERRCODE='55000';
        END IF;
        INSERT INTO lot_contract_applied_scale(registration_id,rule_id,kind,source_registration_id,source_value_id,mass,reference,
            target,lower_value,upper_value,quantity)
        VALUES (NEW.registration_id,r.id,r.kind,src.registration_id,src.value_id,src.gemeten,r.reference_mass,
            control_recipe_scale(r.target_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.lower_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.upper_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.quantity,'linear',src.gemeten,r.reference_mass));
    END LOOP;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION lot_contract_applied_scale_capture() FROM PUBLIC;
