-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Melding bij een nieuw conflict, voor wie het mag oplossen.
CREATE FUNCTION meld_invoerconflict() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_reg    stapregistratie%ROWTYPE;
    v_stap   text;
    v_wat    text;
    v_oud    text;
    v_nieuw  text;
    v_rollen text[] := ARRAY['ploegleider','beheerder'];
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    SELECT code INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    IF NEW.veld_id IS NOT NULL THEN
        SELECT 'veld ' || v.code, CASE WHEN v.gemeten_door = 'kwaliteit' THEN ARRAY['kwaliteit','beheerder'] ELSE v_rollen END
          INTO v_wat, v_rollen FROM veld v WHERE v.id = NEW.veld_id;
        SELECT w.gemeten::text INTO v_oud FROM waarde w WHERE w.id = NEW.bestaand_waarde_id;
        v_nieuw := NEW.gemeten::text;
    ELSE
        SELECT 'grondstof ' || g.code INTO v_wat FROM grondstof g WHERE g.id = NEW.grondstof_id;
        SELECT u.partij INTO v_oud FROM grondstof_gebruik u WHERE u.id = NEW.bestaand_gebruik_id;
        v_nieuw := NEW.partij;
    END IF;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id)
    VALUES ('conflict', 'let_op',
            format('%s %s, %s: twee keer ingevuld (%s en %s, door %s). Kies in het invoerscherm welke blijft.',
                   v_stap, coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id),
                                    (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id)),
                   v_wat, v_oud, v_nieuw, (SELECT naam FROM operator WHERE id = NEW.ingevoerd_door)),
            (SELECT batchnummer FROM batch WHERE id = v_reg.batch_id),
            (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id),
            v_rollen, NEW.id);
    RETURN NEW;
END $$;

ALTER FUNCTION meld_invoerconflict() SECURITY DEFINER;
ALTER FUNCTION meld_invoerconflict() SET search_path=pg_catalog,fabriek,pg_temp;
