-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_issue_code(p_prefix text, p_at timestamptz) RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE y integer; n integer;
BEGIN
    IF p_at IS NULL OR NOT isfinite(p_at) THEN
        RAISE EXCEPTION 'Ongeldig tijdstip voor code' USING ERRCODE='22023';
    END IF;
    y := extract(year FROM (p_at AT TIME ZONE 'Europe/Amsterdam'))::integer;
    SELECT last_no INTO n FROM planning_code_counter WHERE prefix=p_prefix AND year=y FOR UPDATE;
    IF n >= 9999 THEN
        RAISE EXCEPTION 'Codes % voor % zijn op', p_prefix, y USING ERRCODE='54000';
    END IF;
    INSERT INTO planning_code_counter(prefix, year, last_no) VALUES (p_prefix, y, 1)
    ON CONFLICT (prefix, year) DO UPDATE SET last_no = planning_code_counter.last_no + 1
    RETURNING last_no INTO n;
    RETURN p_prefix || '-' || y || '-' || lpad(n::text, 4, '0');
END $$;

REVOKE ALL ON FUNCTION planning_issue_code(text,timestamptz), production_order_guard(), production_order_history_guard(),
    production_order_history_required(), work_schedule_guard(), work_schedule_history_guard(),
    work_schedule_history_required() FROM PUBLIC;
