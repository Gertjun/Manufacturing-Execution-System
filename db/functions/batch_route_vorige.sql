-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.batch_route_vorige(p_batch uuid, p_stap uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    WITH r AS (SELECT x.processtap_id,x.plek,x.required FROM batch_execution_route(p_batch) x)
    SELECT v.processtap_id FROM r v JOIN r deze ON deze.processtap_id=p_stap
     WHERE v.plek<deze.plek AND v.required ORDER BY v.plek DESC LIMIT 1
$function$;
