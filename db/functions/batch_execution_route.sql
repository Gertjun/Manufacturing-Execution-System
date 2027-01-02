-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De stappen die een batch zelf doorloopt. Met Control Recipe: het vastgelegde niveau van de receptfase; anders de instelling van de stap.
-- Zelfde plek en volgorde als batch_route. SECURITY DEFINER om dezelfde reden: alleen deze leesfunctie ziet de Control Recipe-stappen.
CREATE FUNCTION batch_execution_route(p_batch uuid) RETURNS TABLE(processtap_id uuid, plek integer, required boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT r.processtap_id,r.plek,r.required FROM batch_route(p_batch) r JOIN processtap d ON d.id=r.processtap_id
     WHERE coalesce((SELECT min(s.execution_level) FROM control_recipe_step s
                      WHERE s.revision_id=control_recipe_current_revision(p_batch) AND s.processtap_id=r.processtap_id),d.niveau)='batch'
$$;

REVOKE ALL ON FUNCTION batch_execution_route(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_execution_route(uuid) IS 'D200: steps executed per batch; the recipe phase decides the level, the step default applies only without a Control Recipe.';
