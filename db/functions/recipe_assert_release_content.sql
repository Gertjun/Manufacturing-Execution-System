-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_assert_release_content(p_version uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE failure text;
BEGIN
 PERFORM 1 FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 SELECT string_agg(DISTINCT code,', ' ORDER BY code) INTO failure FROM recipe_release_blockers(p_version);
 IF failure IS NOT NULL THEN
   RAISE EXCEPTION 'MBR-vrijgave geblokkeerd: %',failure USING ERRCODE='23514';
 END IF;
END $$;
