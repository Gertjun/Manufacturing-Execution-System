-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De eigenaar moet deze functies via een gecontroleerd kanaal aanroepen.
-- Geen SECURITY DEFINER en geen vertrouwen in een vrij opgegeven actor vanuit de app.
CREATE FUNCTION authorization_submit(p_actor uuid, p_user uuid, p_role text,
    p_area text, p_product uuid, p_equipment text, p_from timestamptz,
    p_until timestamptz, p_reason text) RETURNS uuid
LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v_id uuid;
BEGIN
    IF p_actor IS NULL OR p_user IS NULL OR p_actor = p_user OR
       NOT authorization_permits(p_actor,'authorization.request',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Geen bevoegdheid voor aanvraag';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=p_user AND actief AND NOT gedeeld) THEN
        RAISE EXCEPTION 'Ongeldig persoonlijk doelaccount';
    END IF;
    IF p_until IS NOT NULL AND p_until <= clock_timestamp() THEN
        RAISE EXCEPTION 'Geldigheid is verlopen';
    END IF;
    INSERT INTO authorization_request (requested_by,user_id,role_code,area_code,product_id,equipment_code,valid_from,valid_until,reason)
    VALUES (p_actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason)
    RETURNING id INTO v_id;
    RETURN v_id;
END $$;

REVOKE EXECUTE ON FUNCTION authorization_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text),
    authorization_decide(uuid,uuid,boolean,text) FROM PUBLIC;
