-- Migratie 0194: WP5.2b, afzonderlijke routeposities en poginghistorie per recepttoepassing.
-- Interne leesfundering: 0188 en bestaande unieke indexen blijven actief.
-- Nog geen nieuwe uitvoeringsroute, parallelle uitvoering of herbewerking per toepassing.
SET search_path = fabriek, public;

CREATE FUNCTION control_recipe_occurrence_route(p_revision uuid)
RETURNS TABLE(control_recipe_step_id uuid,occurrence_id uuid,processtap_id uuid,element_code text,plek integer,required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT e.id,e.recipe_version_id,ARRAY[e.position] AS pad
          FROM recipe_procedural_element e
          JOIN control_recipe_revision r ON r.recipe_version_id=e.recipe_version_id
         WHERE r.id=p_revision AND e.parent_id IS NULL
        UNION ALL
        SELECT e.id,e.recipe_version_id,t.pad||e.position
          FROM tree t JOIN recipe_procedural_element e ON e.parent_id=t.id AND e.recipe_version_id=t.recipe_version_id
    )
    SELECT s.id,s.procedural_element_id,s.processtap_id,s.element_code,
           row_number() OVER (ORDER BY t.pad,s.procedural_element_id)::integer,s.required
      FROM control_recipe_step s JOIN tree t ON t.id=s.procedural_element_id
     WHERE s.revision_id=p_revision AND s.processtap_id IS NOT NULL
$$;
COMMENT ON FUNCTION control_recipe_occurrence_route(uuid) IS
'Positie per gekoppelde toepassing in exact één revisie; geen groepering per processtap, geen fallback. Niveau en afhankelijkheden nog niet uitvoerbaar.';

CREATE FUNCTION control_recipe_occurrence_attempts(p_step uuid)
RETURNS TABLE(registration_count bigint,max_attempt integer,next_attempt integer,unresolved_history boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH target AS (
        SELECT o.control_recipe_id,o.batch_id,o.occurrence_id,o.processtap_id
          FROM control_recipe_step_occurrence o WHERE o.control_recipe_step_id=p_step
    ), evidence AS (
        SELECT a.id,a.poging
          FROM target t
          JOIN control_recipe_step_occurrence o ON o.control_recipe_id=t.control_recipe_id AND o.occurrence_id=t.occurrence_id
          JOIN control_recipe_execution_step e ON e.control_recipe_step_id=o.control_recipe_step_id
          JOIN control_recipe_execution_link l ON l.id=e.execution_link_id AND l.revision_id=o.revision_id
          JOIN stapregistratie a ON a.id=l.stapregistratie_id AND a.batch_id=t.batch_id AND a.processtap_id=o.processtap_id
    ), history AS (
        SELECT EXISTS (
            SELECT 1 FROM stapregistratie a
             WHERE a.batch_id=t.batch_id AND a.processtap_id=t.processtap_id
               AND NOT EXISTS (
                   SELECT 1 FROM control_recipe_execution_link l
                   JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
                   JOIN control_recipe_step_occurrence o ON o.control_recipe_step_id=e.control_recipe_step_id
                   WHERE l.stapregistratie_id=a.id AND l.revision_id=o.revision_id
                     AND o.control_recipe_id=t.control_recipe_id AND o.batch_id=t.batch_id AND o.processtap_id=a.processtap_id
               )
        ) AS unresolved FROM target t
    ), counts AS (
        SELECT count(*) AS n,max(poging) AS last_attempt FROM evidence
    )
    SELECT c.n,c.last_attempt,
           CASE WHEN NOT h.unresolved AND c.n=coalesce(c.last_attempt,0) THEN coalesce(c.last_attempt,0)+1 END,
           h.unresolved
      FROM counts c CROSS JOIN history h
$$;
COMMENT ON FUNCTION control_recipe_occurrence_attempts(uuid) IS
'Afgeleide poginghistorie over revisies van dezelfde batchtoepassing; onbekende historische koppeling of niet-aaneengesloten nummers geven geen volgende poging. Geen starttoestemming.';

REVOKE ALL ON FUNCTION control_recipe_occurrence_route(uuid),control_recipe_occurrence_attempts(uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_occurrence_route(uuid),control_recipe_occurrence_attempts(uuid) FROM mes_app;
    END IF;
END $$;
