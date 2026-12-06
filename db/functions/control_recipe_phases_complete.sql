-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Batch klaar zonder de lotfasen van het recept; die voert het lot uit (D148).
-- fabriek.control_recipe_phases_complete(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_phases_complete(p_batch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL AND s.execution_level IS DISTINCT FROM 'lot')
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL AND s.execution_level IS DISTINCT FROM 'lot'
                     -- nog niet afgerond, of een open herbewerking van dezelfde stap
                     AND (NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='afgerond')
                          OR EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='open')))
$function$;
