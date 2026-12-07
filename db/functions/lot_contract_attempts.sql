-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_attempts(p_application uuid)
RETURNS TABLE(registration_count bigint,max_attempt integer,next_attempt integer,
              unresolved_history boolean,open_attempt boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH target AS (
        SELECT a.id,a.lot_id,(a.application->>'step_id')::uuid AS step_id
        FROM lot_contract_application a WHERE a.id=p_application
    ), evidence AS (
        SELECT x.attempt_no,r.status
        FROM target t JOIN lot_contract_attempt x ON x.application_id=t.id
        JOIN stapregistratie r ON r.id=x.registration_id
        WHERE r.lot_id=t.lot_id AND r.batch_id IS NULL
          AND r.processtap_id=t.step_id AND r.poging=x.attempt_no
    ), history AS (
        SELECT EXISTS (
            SELECT 1 FROM stapregistratie r
            WHERE r.lot_id=t.lot_id AND r.processtap_id=t.step_id
              AND NOT EXISTS (
                  SELECT 1 FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id
                  WHERE x.registration_id=r.id AND a.lot_id=t.lot_id
                    AND (a.application->>'step_id')::uuid=t.step_id AND x.attempt_no=r.poging
              )
        ) AS unresolved FROM target t
    ), counts AS (
        SELECT count(*) AS n,max(attempt_no) AS last_attempt,
               coalesce(bool_or(status='open'),false) AS is_open FROM evidence
    )
    SELECT c.n,c.last_attempt,
           CASE WHEN NOT h.unresolved AND NOT c.is_open
                     AND c.n=coalesce(c.last_attempt,0) AND coalesce(c.last_attempt,0)<2147483647
                THEN coalesce(c.last_attempt,0)+1 END,
           h.unresolved,c.is_open
    FROM counts c CROSS JOIN history h
$$;

COMMENT ON FUNCTION lot_contract_attempts(uuid) IS
'Internal exact attempt history only. Unknown same-step history, gaps or open attempt block next number; never a start authorization.';
REVOKE ALL ON FUNCTION lot_contract_attempts(uuid),lot_contract_attempt_insert_guard(),
    lot_contract_formation_attempt_capture(uuid) FROM PUBLIC;
