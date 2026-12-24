-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Welke van deze uitzonderingen (D166) zijn voor deze registratie niet (meer) vastgelegd? Een afgesloten zaak telt wel.
CREATE FUNCTION held_input_exception_missing(p_reg uuid,p_exceptions uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM (SELECT DISTINCT unnest(p_exceptions) AS x) e
     WHERE NOT EXISTS (SELECT 1 FROM execution_input_case c WHERE c.id=e.x AND c.reason_code='held_input_exception'
        AND c.source_path='/registraties/'||p_reg||'/middelen/uitzondering')
$$;

REVOKE ALL ON FUNCTION held_input_exception_missing(uuid,uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION held_input_exception_missing(uuid,uuid[]) IS
'D166: supervisor exceptions a workstation relies on that are not recorded for this registration.';
