-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen expliciet aan operationele activiteiten gekoppelde definities.
-- Andere domeinen en niet-geclassificeerde kwalificaties blijven gesloten.
CREATE FUNCTION qualification_is_operations(p_code text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM activity_qualification WHERE qualification_code=p_code)
 AND NOT EXISTS (SELECT 1 FROM activity_qualification a JOIN authorization_permission p ON p.code=a.permission_code
   WHERE a.qualification_code=p_code AND p.domain<>'operations')
$$;

REVOKE ALL ON FUNCTION qualification_is_operations(text),
 qualification_issue_confirmed(uuid,text,timestamptz,timestamptz,uuid,uuid,text,text,text),
 qualification_revoke_confirmed(uuid,uuid,text,text) FROM PUBLIC;
