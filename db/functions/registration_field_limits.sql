-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Grenzen van een meetveld dat niet in het recept van deze registratie staat.
CREATE FUNCTION registration_field_limits(p_registration uuid,p_field uuid)
RETURNS TABLE(grens_min numeric,grens_max numeric,tolerantie numeric,tolerantie_soort text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN g.applies THEN l.grens_min END,CASE WHEN g.applies THEN l.grens_max END,CASE WHEN g.applies THEN l.tolerantie END,
           CASE WHEN g.applies THEN l.tolerantie_soort ELSE 'absoluut' END
      FROM stapregistratie r CROSS JOIN LATERAL grenzen_van(p_field,r.product_id) l
      CROSS JOIN LATERAL (SELECT
             -- Zonder recept (historisch werk) blijft alles zoals het was.
             NOT registration_by_recipe(r.id)
             -- Een vastgestelde productspecificatie is een bewust besluit van Kwaliteit.
             OR EXISTS (SELECT 1 FROM specificatie s JOIN specificatie_regel q ON q.specificatie_id=s.id
                         WHERE q.veld_id=p_field AND s.product_id=r.product_id AND s.status='vastgesteld') AS applies) g
     WHERE r.id=p_registration
$$;

COMMENT ON FUNCTION registration_field_limits(uuid,uuid) IS
'D185: limits of a field outside the recipe. With a recipe the general step limit never applies silently; an established product specification still does.';
