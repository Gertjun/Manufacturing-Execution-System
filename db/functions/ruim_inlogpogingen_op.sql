-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Oude inlogpogingen opruimen (sinds migratie 0014, versie 0.22.2): 90 dagen bewaren; het onderhoud
-- (back-up op de server, opstarten van de laptop) roept dit aan, de applicatie zelf niet.
CREATE FUNCTION ruim_inlogpogingen_op(p_dagen int DEFAULT 90) RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    v_aantal int;
BEGIN
    IF p_dagen < 30 THEN
        RAISE EXCEPTION 'Inlogpogingen worden minstens 30 dagen bewaard';
    END IF;
    DELETE FROM inlogpoging WHERE op < clock_timestamp() - make_interval(days => p_dagen);
    GET DIAGNOSTICS v_aantal = ROW_COUNT;
    RETURN v_aantal;
END $$;

ALTER FUNCTION ruim_inlogpogingen_op(int) SET search_path = fabriek, public;
REVOKE EXECUTE ON FUNCTION ruim_inlogpogingen_op(int) FROM PUBLIC;
