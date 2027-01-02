-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Intern selectiemodel. Neem de meest recente geplande ingangsdatum die
-- bereikt is, met expliciete kennisgrens: toekomstige besluiten mogen
-- geen historische selectie achteraf veranderen. Een ingetrokken versie
-- valt niet automatisch terug op een oudere versie.
CREATE FUNCTION recipe_effective_release(p_recipe uuid,p_at timestamptz,p_known_at timestamptz)
RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH candidate AS (
   SELECT r.id,r.recipe_version_id FROM recipe_release r
   WHERE r.master_recipe_id=p_recipe AND r.effective_from<=p_at AND r.released_at<=p_known_at
   ORDER BY r.effective_from DESC LIMIT 1
 )
 SELECT c.recipe_version_id FROM candidate c WHERE NOT EXISTS (
   SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=c.id
   AND w.withdrawn_at<=p_at AND w.withdrawn_at<=p_known_at
 )
$$;

REVOKE ALL ON FUNCTION recipe_effective_release(uuid,timestamptz,timestamptz),
 recipe_release_intervals(uuid,timestamptz),recipe_release_closed_guard() FROM PUBLIC;
