-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- In een keuringsstap meet alleen Kwaliteit (#80).
CREATE FUNCTION controleer_keuringsveld() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.gemeten_door <> 'kwaliteit' AND EXISTS (SELECT 1 FROM processtap WHERE id = NEW.processtap_id AND soort = 'keuring') THEN
        RAISE EXCEPTION 'Veld % hoort bij een keuringsstap; dat meet Kwaliteit', NEW.code;
    END IF;
    RETURN NEW;
END $$;
