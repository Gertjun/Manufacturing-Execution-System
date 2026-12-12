-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_actor(actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('id',actor,'identifier',(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
    'label_kind',CASE WHEN actor IS NULL THEN 'unknown' ELSE 'current_identifier' END)
$$;
