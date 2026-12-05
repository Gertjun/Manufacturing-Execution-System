-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Kwalificatie van de uitvoerder voor de receptfase (en de hele batch) op het moment van de keuze; NULL = in orde.
CREATE FUNCTION control_recipe_option_qualification(p_rev uuid,p_element text,p_actor uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT 'Geen geldige kwalificatie '||q.qualification_description||' ('||q.qualification_code||') voor deze keuze'
      FROM control_recipe_personnel_requirement q
     WHERE q.revision_id=p_rev AND (q.element_code IS NULL OR q.element_code=p_element)
       AND NOT EXISTS (SELECT 1 FROM personnel_qualification pq WHERE pq.user_id=p_actor AND pq.qualification_code=q.qualification_code
             AND pq.valid_from<=clock_timestamp() AND (pq.valid_until IS NULL OR pq.valid_until>clock_timestamp())
             AND (pq.revoked_at IS NULL OR pq.revoked_at>clock_timestamp()))
     ORDER BY q.qualification_code LIMIT 1
$$;
