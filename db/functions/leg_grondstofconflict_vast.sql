-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Hetzelfde voor een grondstof: een andere partij of hoeveelheid is een conflict.
CREATE FUNCTION leg_grondstofconflict_vast(p_registratie uuid, p_grondstof uuid, p_partij text, p_hoeveelheid numeric,
                                           p_operator uuid, p_pc uuid, p_invoer_id uuid DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v_u grondstof_gebruik%ROWTYPE;
BEGIN
    SELECT * INTO v_u FROM grondstof_gebruik_actueel WHERE stapregistratie_id = p_registratie AND grondstof_id = p_grondstof;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze grondstof is nog niet ingevuld';
    END IF;
    IF lower(btrim(v_u.partij)) = lower(btrim(p_partij)) AND v_u.hoeveelheid IS NOT DISTINCT FROM p_hoeveelheid THEN
        RETURN 'zelfde';
    END IF;
    INSERT INTO invoerconflict (invoer_id, stapregistratie_id, grondstof_id, bestaand_gebruik_id, partij, hoeveelheid,
                                ingevoerd_door, pc_id, ingevoerd_op)
    VALUES (p_invoer_id, p_registratie, p_grondstof, v_u.id, btrim(p_partij), p_hoeveelheid, p_operator,
            (SELECT id FROM pc WHERE id = p_pc), apparaat_moment())
    ON CONFLICT (invoer_id) DO NOTHING;
    RETURN 'conflict';
END $$;
