-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Exacte voorgangercontrole voor de interne, herhaalde route. Herbewerkingsopdrachten
-- gebruiken nog processtapcodes en zijn voor zo'n route geblokkeerd.
CREATE FUNCTION control_recipe_occurrence_done(p_batch uuid,p_step uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (
        SELECT 1 FROM control_recipe_step_occurrence s
        JOIN control_recipe_registration_attempt a ON a.batch_id=s.batch_id AND a.procedural_element_id=s.occurrence_id
        CROSS JOIN LATERAL control_recipe_occurrence_attempts(s.control_recipe_step_id) h
        WHERE s.control_recipe_step_id=p_step AND s.batch_id=p_batch AND h.next_attempt IS NOT NULL
          AND a.poging=h.max_attempt AND a.status='afgerond'
          AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id=a.registration_id AND k.status<>'vrijgegeven'))
$$;
