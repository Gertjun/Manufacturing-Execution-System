-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 07: vastgehouden nadat een herbewerking was besteld, terwijl de job order al voltooid was. Blijft gelden tot vrijgeven.
CREATE FUNCTION batch_held_after_completion(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM batch_execution_hold h JOIN job_order j ON j.id=h.job_order_id AND j.status='completed'
        WHERE h.batch_id=p_batch AND h.released_at IS NULL
          AND EXISTS (SELECT 1 FROM herbewerking w WHERE w.batch_id=p_batch AND w.status<>'ingetrokken' AND w.aangemaakt_op<=h.held_at))
$$;

REVOKE ALL ON FUNCTION batch_held_after_completion(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_held_after_completion(uuid) IS 'Batch vastgehouden bij een herbewerking na voltooiing; geldt tot vrijgeven (G-H1-B1-07, D177).';
