-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_occurrence_attempts(p_step uuid)
RETURNS TABLE(registration_count bigint,max_attempt integer,next_attempt integer,unresolved_history boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT a.n,a.last_attempt,
           CASE WHEN NOT a.unresolved AND a.n=a.distinct_n AND a.n=coalesce(a.last_attempt,0)
                THEN coalesce(a.last_attempt,0)+1 END,
           a.unresolved
    FROM control_recipe_step_occurrence t
    CROSS JOIN LATERAL (
        SELECT count(*) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS n,
               count(DISTINCT h.poging) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS distinct_n,
               max(h.poging) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS last_attempt,
               count(*) FILTER (WHERE h.procedural_element_id IS NULL)>0 AS unresolved
          FROM control_recipe_registration_attempt h
         WHERE h.batch_id=t.batch_id
           AND (h.procedural_element_id=t.occurrence_id OR h.processtap_id=t.processtap_id)
    ) a
    WHERE t.control_recipe_step_id=p_step
$$;

COMMENT ON FUNCTION control_recipe_occurrence_attempts(uuid) IS
'Afgeleide poginghistorie over revisies van dezelfde batchtoepassing; onbekende historische koppeling of niet-aaneengesloten nummers geven geen volgende poging. Geen starttoestemming.';
