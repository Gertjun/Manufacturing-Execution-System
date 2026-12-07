-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Historische intervallen worden afgeleid, nooit in oude bewijsrecords
-- overschreven. Intrekking voor geplande ingang geeft een leeg interval.
CREATE FUNCTION recipe_release_intervals(p_recipe uuid,p_known_at timestamptz)
RETURNS TABLE(release_id uuid,recipe_version_id uuid,valid_from timestamptz,valid_until timestamptz)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH schedule AS (
   SELECT r.id,r.recipe_version_id,r.effective_from,
          lead(r.effective_from) OVER (ORDER BY r.effective_from) AS next_from
   FROM recipe_release r WHERE r.master_recipe_id=p_recipe AND r.released_at<=p_known_at
 )
 SELECT s.id,s.recipe_version_id,s.effective_from,
   CASE WHEN s.next_from IS NULL AND w.withdrawn_at IS NULL THEN NULL::timestamptz
        ELSE greatest(s.effective_from,least(s.next_from,w.withdrawn_at)) END
 FROM schedule s LEFT JOIN recipe_release_withdrawal w ON w.release_id=s.id AND w.withdrawn_at<=p_known_at
$$;
