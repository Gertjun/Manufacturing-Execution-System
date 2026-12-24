-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 90 dagen bewaren, zoals de inlogpogingen; het onderhoud roept dit aan (back-up, opstarten van de laptop).
CREATE FUNCTION ruim_weigeringen_op(p_dagen int DEFAULT 90) RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    v_aantal int;
BEGIN
    IF p_dagen < 30 THEN
        RAISE EXCEPTION 'Geweigerde invoer wordt minstens 30 dagen bewaard';
    END IF;
    DELETE FROM geweigerde_invoer WHERE op < clock_timestamp() - make_interval(days => p_dagen);
    GET DIAGNOSTICS v_aantal = ROW_COUNT;
    RETURN v_aantal;
END $$;

REVOKE EXECUTE ON FUNCTION ruim_weigeringen_op(int) FROM PUBLIC;
