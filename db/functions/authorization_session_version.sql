-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De vertrouwde eigenaar mag expliciet exact één sessiegeneratie verhogen.
-- Runtime kan deze kolom niet schrijven; gewone accountwijzigingen houden hun bestaande gedrag.
CREATE OR REPLACE FUNCTION authorization_session_version() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='INSERT' THEN
        NEW.session_version := 1;
    ELSIF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
       OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
       OR NEW.actief IS DISTINCT FROM OLD.actief OR NEW.rol IS DISTINCT FROM OLD.rol
       OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
       OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam
       OR (current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
           AND NEW.session_version=OLD.session_version+1) THEN
        NEW.session_version := OLD.session_version + 1;
    ELSE
        NEW.session_version := OLD.session_version;
    END IF;
    RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION authorization_session_version() FROM PUBLIC;
ALTER FUNCTION authorization_session_version() SET search_path = pg_catalog,fabriek,pg_temp;
REVOKE ALL ON FUNCTION authorization_session_version() FROM PUBLIC;
