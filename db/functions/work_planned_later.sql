-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_planned_later(p_step text) RETURNS TABLE(batch_number text, product_code text, product_name text, planned_day date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.batchnummer, p.code, p.naam, b.geplande_dag
      FROM processtap s JOIN batch b ON b.status='gepland' AND b.geplande_dag>current_date LEFT JOIN product p ON p.id=b.product_id
     WHERE s.code=p_step AND s.actief AND NOT s.is_lot_stap
       AND EXISTS (SELECT 1 FROM batch_execution_route(b.id) r WHERE r.processtap_id=s.id) AND batch_route_vorige(b.id,s.id) IS NULL
       AND work_release_startable(b.id) AND NOT batch_advanced(b.id)
     ORDER BY b.geplande_dag, b.batchnummer LIMIT 20
$$;

COMMENT ON FUNCTION work_planned_later(text) IS 'D204: uitgegeven werk voor een latere dag dat in deze stap begint; alleen om te tonen.';
REVOKE ALL ON FUNCTION work_planned_later(text) FROM PUBLIC;
