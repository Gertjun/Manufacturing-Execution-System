-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Leesprojectie: expliciete actuele revisie, bewezen poginghistorie en exacte keuring.
-- Een historische snapshot blijft bewijs voor de logische toepassing, niet voor een andere fase.
CREATE OR REPLACE FUNCTION control_recipe_occurrence_progress(p_batch uuid,p_revision uuid)
RETURNS TABLE(snapshot_id uuid,occurrence_id uuid,route_position integer,required boolean,
              last_registration_id uuid,last_attempt integer,state text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.id,s.procedural_element_id,r.plek,s.required,a.registration_id,h.max_attempt,
           CASE WHEN h.next_attempt IS NULL THEN 'unresolved'
                WHEN a.registration_id IS NULL THEN 'pending'
                WHEN a.status='open' THEN 'running'
                WHEN a.status<>'afgerond' THEN 'not_completed'
                WHEN k.status IS NOT NULL AND k.status<>'vrijgegeven' THEN 'quality_blocked'
                -- A later rework start at or before this occurrence invalidates
                -- older completion. Unknown route mapping or equal/unknown
                -- receipt timestamps are conservatively fail-closed.
                WHEN EXISTS (
                    SELECT 1 FROM stapregistratie rw
                    LEFT JOIN control_recipe_registration_attempt ra ON ra.registration_id=rw.id
                    LEFT JOIN control_recipe_occurrence_route(p_revision) rr
                           ON rr.occurrence_id=ra.procedural_element_id
                    WHERE rw.batch_id=p_batch AND rw.herbewerking_start
                      AND rw.id<>a.registration_id
                      AND (rr.plek IS NULL OR rr.plek<=r.plek)
                      AND coalesce(
                           coalesce(rw.gestart_ontvangen_op,rw.gestart_op)
                           >= coalesce(current_registration.gestart_ontvangen_op,current_registration.gestart_op),
                           true)
                ) THEN 'rework_invalidated'
                ELSE 'done' END
      FROM control_recipe_occurrence_route(p_revision) r
      JOIN control_recipe_step s ON s.id=r.control_recipe_step_id
      JOIN control_recipe_step_occurrence o ON o.control_recipe_step_id=s.id AND o.batch_id=p_batch
      CROSS JOIN LATERAL control_recipe_occurrence_attempts(s.id) h
      LEFT JOIN control_recipe_registration_attempt a ON a.batch_id=p_batch
           AND a.procedural_element_id=s.procedural_element_id AND a.poging=h.max_attempt
           AND h.next_attempt IS NOT NULL
      LEFT JOIN stapregistratie current_registration ON current_registration.id=a.registration_id
      LEFT JOIN keuring k ON k.stapregistratie_id=a.registration_id
     WHERE p_revision=control_recipe_current_revision(p_batch) AND s.execution_level='batch'
     ORDER BY r.plek
$$;

REVOKE ALL ON FUNCTION control_recipe_occurrence_progress(uuid,uuid),
    control_recipe_occurrences_complete(uuid,uuid),batch_klaar_voor_lot(uuid) FROM PUBLIC;
