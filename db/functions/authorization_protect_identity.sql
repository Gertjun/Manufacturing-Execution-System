-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION authorization_protect_identity() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Alleen de vertrouwde eigenaar (inclusief gecontroleerde SECURITY DEFINER
    -- wachtwoordwijziging) valt buiten de blokkade. Een gewone app-login niet.
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
       AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
                    AND pg_has_role(current_user, oid, 'MEMBER'))
       AND (
         OLD.rol <> 'pending'
         OR EXISTS (SELECT 1 FROM authorization_grant g
                    WHERE g.user_id=OLD.id AND g.revoked_at IS NULL)
       )
       AND (NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
         OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
         OR NEW.rol IS DISTINCT FROM OLD.rol
         OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam
         OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
         OR (NEW.actief IS DISTINCT FROM OLD.actief AND
             (NEW.actief OR EXISTS (SELECT 1 FROM authorization_grant g
                JOIN authorization_role r ON r.code=g.role_code
                WHERE g.user_id=OLD.id AND g.revoked_at IS NULL AND r.domain IN ('technical','security'))))) THEN
        RAISE EXCEPTION 'Kritisch account vereist gecontroleerd identiteitsbeheer';
    END IF;
    RETURN NEW;
END $$;

ALTER FUNCTION authorization_protect_identity() SET search_path = pg_catalog,fabriek,pg_temp;
