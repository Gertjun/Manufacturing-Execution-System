-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Tweede invoer van een veld dat al is ingevuld. Geeft 'zelfde' (dezelfde waarde: niets te doen) of 'conflict'.
CREATE FUNCTION leg_invoerconflict_vast(p_registratie uuid, p_veld uuid, p_setting numeric, p_gemeten numeric,
                                        p_operator uuid, p_pc uuid, p_invoer_id uuid DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v_w waarde%ROWTYPE;
BEGIN
    SELECT * INTO v_w FROM waarde_actueel WHERE stapregistratie_id = p_registratie AND veld_id = p_veld;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Dit veld is nog niet ingevuld';
    END IF;
    IF v_w.gemeten = p_gemeten AND v_w.setting IS NOT DISTINCT FROM p_setting THEN
        RETURN 'zelfde';
    END IF;
    INSERT INTO invoerconflict (invoer_id, stapregistratie_id, veld_id, bestaand_waarde_id, setting, gemeten,
                                ingevoerd_door, pc_id, ingevoerd_op)
    VALUES (p_invoer_id, p_registratie, p_veld, v_w.id, p_setting, p_gemeten, p_operator,
            (SELECT id FROM pc WHERE id = p_pc), apparaat_moment())
    ON CONFLICT (invoer_id) DO NOTHING;
    RETURN 'conflict';
END $$;
