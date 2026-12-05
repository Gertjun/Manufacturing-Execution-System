-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Regels alleen in een concept, en alleen voor velden van die keuringsstap.
CREATE FUNCTION bewaak_specificatie_regel() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_spec specificatie%ROWTYPE;
BEGIN
    SELECT * INTO v_spec FROM specificatie WHERE id = CASE WHEN TG_OP = 'DELETE' THEN OLD.specificatie_id ELSE NEW.specificatie_id END;
    IF NOT FOUND THEN  -- het concept zelf gaat weg (ON DELETE CASCADE)
        RETURN OLD;
    END IF;
    IF v_spec.status <> 'concept' THEN
        RAISE EXCEPTION 'Een vastgestelde specificatie verandert niet; maak een nieuwe versie';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF NOT EXISTS (SELECT 1 FROM veld WHERE id = NEW.veld_id AND processtap_id = v_spec.processtap_id) THEN
        RAISE EXCEPTION 'Dit veld hoort niet bij de keuringsstap van de specificatie';
    END IF;
    RETURN NEW;
END $$;
