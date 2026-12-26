-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.legacy_planning_retired_guard(p_wat text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    IF session_user = (SELECT pg_get_userbyid(n.nspowner) FROM pg_namespace n WHERE n.nspname = 'fabriek')
       AND current_setting('role') IN ('none', session_user::text) THEN
        RETURN;
    END IF;
    IF p_wat = 'batches' THEN
        RAISE EXCEPTION 'Batches plannen maakt geen nieuwe batches meer (D130): een nieuwe batch ontstaat alleen bij de werkuitgifte (Productieorders en werkuitgifte)'
            USING ERRCODE = '55000';
    END IF;
    RAISE EXCEPTION 'Lotvoorstellen maken of wijzigen kan niet meer (D130): een lot ontstaat uit een work request in de lotstap; een open voorstel kun je nog gebruiken of laten vervallen'
        USING ERRCODE = '55000';
END $function$;

COMMENT ON FUNCTION legacy_planning_retired_guard(text) IS 'D130/L4: weigert nieuwe plannerbatches en lotvoorstellen, behalve voor de schema-eigenaar zonder SET ROLE (fixtures, testdata).';
REVOKE ALL ON FUNCTION legacy_planning_retired_guard(text) FROM PUBLIC;
