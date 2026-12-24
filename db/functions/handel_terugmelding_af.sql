-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION handel_terugmelding_af(p_id uuid, p_gebruiker uuid, p_notitie text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE terugmelding SET status = 'afgehandeld', afgehandeld_door = p_gebruiker, afgehandeld_op = clock_timestamp(),
                            notitie = nullif(btrim(p_notitie), '')
     WHERE id = p_id AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze melding bestaat niet of is al afgehandeld';
    END IF;
END $$;
