-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Historische koppelingen blijven intact; koppelen is een aparte gecontroleerde
-- handeling, voorlopig alleen door de vertrouwde eigenaar. Geen vrije app-write.
CREATE FUNCTION authorization_personnel_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
               AND pg_has_role(current_user,oid,'MEMBER')) THEN
        IF TG_OP='INSERT' THEN
            IF NEW.gebruiker_id IS NOT NULL THEN
                RAISE EXCEPTION 'Personeelskoppeling vereist gecontroleerd identiteitsbeheer';
            END IF;
        ELSIF NEW.gebruiker_id IS DISTINCT FROM OLD.gebruiker_id OR NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION 'Personeelskoppeling vereist gecontroleerd identiteitsbeheer';
        END IF;
    END IF;
    RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION authorization_personnel_identity_guard() FROM PUBLIC;
ALTER FUNCTION authorization_personnel_identity_guard() SET search_path = pg_catalog,fabriek,pg_temp;
