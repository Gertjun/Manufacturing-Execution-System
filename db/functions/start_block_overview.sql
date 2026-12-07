-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Overzicht voor Beheer: per reden, product en stap, met het aantal uitwijken naar papier.
CREATE OR REPLACE FUNCTION start_block_overview(p_days integer)
RETURNS TABLE(reason_code text, configuration_block boolean, product_code text, step_code text, step_name text,
              reports bigint, paper_fallbacks bigint, last_reported_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.reason_code, r.configuration_block, p.code, s.code, s.naam,
           count(*), count(f.id), max(r.reported_at)
      FROM start_block_report r
      JOIN batch b ON b.id=r.batch_id JOIN product p ON p.id=b.product_id JOIN processtap s ON s.id=r.processtap_id
      LEFT JOIN paper_fallback f ON f.report_id=r.id
     WHERE r.reported_at >= clock_timestamp()-make_interval(days=>least(greatest(coalesce(p_days,30),1),366))
     GROUP BY 1,2,3,4,5
     ORDER BY count(*) DESC, max(r.reported_at) DESC
$$;
