-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voorlopig uitsluitend lineaire verplichte batchfasen zonder expliciete afhankelijkheden,
-- onbekend niveau of herwerk. Niet gebruiken als operationele start-/lotvrijgave.
CREATE FUNCTION control_recipe_occurrences_complete(p_batch uuid,p_revision uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(p_revision=control_recipe_current_revision(p_batch),false)
       AND EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND b.status='in_productie')
       AND NOT EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=p_batch AND h.released_at IS NULL)
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status IN ('open','gestart'))
       AND NOT EXISTS (SELECT 1 FROM control_recipe_revision r JOIN recipe_dependency d
                        ON d.recipe_version_id=r.recipe_version_id WHERE r.id=p_revision)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                        AND s.processtap_id IS NOT NULL AND s.execution_level IS NULL)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s
                        JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
                        WHERE s.revision_id=p_revision AND e.kind='phase' AND s.required AND s.processtap_id IS NULL)
       AND EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                    AND s.required AND s.execution_level='batch')
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                        AND s.required AND s.execution_level='batch'
                        AND NOT EXISTS (SELECT 1 FROM control_recipe_occurrence_progress(p_batch,p_revision) p
                                         WHERE p.snapshot_id=s.id AND p.state='done'))
       AND NOT EXISTS (SELECT 1 FROM control_recipe_occurrence_progress(p_batch,p_revision) p
                        WHERE p.state NOT IN ('done','pending') OR (p.required AND p.state<>'done'))
$$;
