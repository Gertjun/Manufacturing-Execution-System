-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION custom_role_catalog_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE role_key text; permission_key text;
BEGIN
    IF TG_TABLE_NAME='authorization_permission' THEN
        IF EXISTS (SELECT 1 FROM custom_role_version WHERE OLD.code = ANY(permissions)) THEN
            RAISE EXCEPTION 'Permission van een vastgelegde rolversie is onveranderlijk' USING ERRCODE='55000';
        END IF;
    ELSIF TG_TABLE_NAME='authorization_role' THEN
        IF EXISTS (SELECT 1 FROM custom_role_version WHERE role_code=OLD.code) THEN
            RAISE EXCEPTION 'Vastgelegde rolversie is onveranderlijk' USING ERRCODE='55000';
        END IF;
    ELSE
        role_key:= CASE WHEN TG_OP='DELETE' THEN OLD.role_code ELSE NEW.role_code END;
        permission_key:= CASE WHEN TG_OP='DELETE' THEN OLD.permission_code ELSE NEW.permission_code END;
        IF EXISTS (
            SELECT 1 FROM custom_role_version v JOIN custom_role_state s ON s.version_id=v.id
             WHERE (v.role_code=role_key AND (TG_OP<>'INSERT' OR s.state<>'submitted'
                                        OR NOT permission_key=ANY(v.permissions)))
                OR (TG_OP='UPDATE' AND v.role_code=OLD.role_code)
        ) THEN
            RAISE EXCEPTION 'Permissionkoppeling van een rolversie is onveranderlijk' USING ERRCODE='55000';
        END IF;
    END IF;
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION custom_role_catalog_guard(),security_channel_write_lock(),custom_role_channel_overview(),
    custom_role_channel_command(uuid,text,jsonb,text) FROM PUBLIC;
