-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eerste en laatste stap van batches waarvan het recept van de instelling in Beheer afwijkt; voor de doorlooptijden en aantallen per week.
CREATE FUNCTION batch_own_route_bounds() RETURNS TABLE(batch_id uuid,first_step uuid,last_step uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT c.batch_id,(array_agg(r.processtap_id ORDER BY r.plek))[1],(array_agg(r.processtap_id ORDER BY r.plek DESC))[1]
      FROM (SELECT DISTINCT x.batch_id FROM control_recipe x JOIN control_recipe_revision v ON v.control_recipe_id=x.id
              JOIN control_recipe_step s ON s.revision_id=v.id JOIN processtap d ON d.id=s.processtap_id WHERE s.execution_level<>d.niveau) c
     CROSS JOIN LATERAL batch_execution_route(c.batch_id) r GROUP BY c.batch_id
$$;

REVOKE ALL ON FUNCTION batch_own_route_bounds() FROM PUBLIC;
