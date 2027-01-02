-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Leesbare namen voor personen en receptrevisies; alleen voor gebruik binnen de dossierfuncties
-- (die de toegang al controleren). Onbekende of lege ID's worden overgeslagen.
CREATE FUNCTION recipe_display_labels(p_users uuid[],p_versions uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT COALESCE((SELECT jsonb_object_agg(g.id,g.gebruikersnaam) FROM gebruiker g WHERE g.id=ANY(p_users)),'{}'::jsonb)
     || COALESCE((SELECT jsonb_object_agg(v.id,m.code||' revisie '||v.revision) FROM master_recipe_version v
          JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=ANY(p_versions)),'{}'::jsonb)
$$;

REVOKE ALL ON FUNCTION recipe_display_labels(uuid[],uuid[]) FROM PUBLIC;
