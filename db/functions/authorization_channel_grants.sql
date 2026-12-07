-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_grants()
RETURNS TABLE(grant_id uuid,user_id uuid,user_name text,role_code text,area_code text,product_id uuid,equipment_code text,
 valid_from timestamptz,valid_until timestamptz,revoked_at timestamptz,revoked_by uuid,revocation_reason text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM authorization_channel_actor('authorization.read');
 RETURN QUERY SELECT g.id,g.user_id,u.gebruikersnaam,g.role_code,g.area_code,g.product_id,g.equipment_code,
 g.valid_from,g.valid_until,g.revoked_at,r.revoked_by,r.reason
 FROM authorization_grant g JOIN gebruiker u ON u.id=g.user_id
 LEFT JOIN authorization_revocation r ON r.grant_id=g.id ORDER BY g.valid_from DESC,g.id;
END $$;

ALTER FUNCTION authorization_channel_grants() SET search_path = pg_catalog,fabriek,pg_temp;
