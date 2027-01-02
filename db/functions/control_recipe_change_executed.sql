-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Is het onderdeel al (deels) uitgevoerd? Dan nooit meer wijzigen (geen retrospectieve aanpassing).
CREATE FUNCTION control_recipe_change_executed(p_batch uuid,p_target jsonb) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_target->>'element_code' IS NULL THEN EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id=p_batch)
        ELSE (p_target->>'processtap_id' IS NOT NULL AND EXISTS (SELECT 1 FROM stapregistratie
                  WHERE batch_id=p_batch AND processtap_id=(p_target->>'processtap_id')::uuid))
          OR (p_target->>'veld_id' IS NOT NULL AND EXISTS (SELECT 1 FROM waarde w JOIN stapregistratie s ON s.id=w.stapregistratie_id
                  WHERE s.batch_id=p_batch AND w.veld_id=(p_target->>'veld_id')::uuid))
    END
$$;
