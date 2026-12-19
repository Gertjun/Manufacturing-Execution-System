-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- B1-F05: ActorRef. A known actor ID without a resolvable account keeps its ID but gets no label.
CREATE OR REPLACE FUNCTION genealogy_actor(actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('id',actor,'identifier',g.gebruikersnaam,
    'label_kind',CASE WHEN g.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END)
 FROM (SELECT NULL) seed LEFT JOIN gebruiker g ON g.id=actor
$$;
