-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een concept vaststellen: geldt vanaf nu, de vorige versie vervalt.
CREATE FUNCTION stel_specificatie_vast(p_spec uuid, p_door uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_spec specificatie%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_door AND actief AND rol IN ('kwaliteit', 'beheerder')) THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de beheerder beheert specificaties';
    END IF;
    SELECT * INTO v_spec FROM specificatie WHERE id = p_spec FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende specificatie'; END IF;
    IF v_spec.status <> 'concept' THEN RAISE EXCEPTION 'Alleen een concept kan worden vastgesteld'; END IF;
    IF NOT EXISTS (SELECT 1 FROM specificatie_regel WHERE specificatie_id = p_spec) THEN
        RAISE EXCEPTION 'Een specificatie heeft minstens één eigenschap met een minimum of maximum';
    END IF;
    UPDATE specificatie SET status = 'vervallen'
     WHERE product_id = v_spec.product_id AND processtap_id = v_spec.processtap_id AND status = 'vastgesteld';
    UPDATE specificatie SET status = 'vastgesteld', vastgesteld_door = p_door, vastgesteld_op = clock_timestamp() WHERE id = p_spec;
END $$;
