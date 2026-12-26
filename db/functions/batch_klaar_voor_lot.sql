-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.batch_klaar_voor_lot(p_batch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND NOT EXISTS (
        SELECT 1 FROM batch_execution_route(p_batch) r
         WHERE r.required AND NOT batch_stap_gedaan(p_batch,r.processtap_id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status='open')
       -- 07 (D177): vastgehouden bij een herbewerking na voltooiing gaat niet in een lot vóór het vrijgeven.
       AND NOT batch_held_after_completion(p_batch)
$function$;
