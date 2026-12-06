-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: een herhaalde lotstap is geen herhaalde batchtoepassing; die volgt het lot.
CREATE OR REPLACE FUNCTION control_recipe_repeats_step(p_revision uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step WHERE revision_id=p_revision AND processtap_id IS NOT NULL
                   AND execution_level IS DISTINCT FROM 'lot'
                   GROUP BY processtap_id HAVING count(*)>1)
$$;

REVOKE ALL ON FUNCTION control_recipe_repeats_step(uuid),control_recipe_occurrence_done(uuid,uuid),
    start_stap_registreer(uuid,uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid) FROM PUBLIC;
