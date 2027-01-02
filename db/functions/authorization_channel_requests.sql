-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_requests()
RETURNS TABLE(request_id uuid,requested_by uuid,requester_name text,user_id uuid,user_name text,role_code text,
 area_code text,product_id uuid,equipment_code text,valid_from timestamptz,valid_until timestamptz,
 reason text,requested_at timestamptz,decided_by uuid,approved boolean,decision_reason text,decided_at timestamptz,grant_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM authorization_channel_actor('authorization.read');
 RETURN QUERY SELECT q.id,q.requested_by,a.gebruikersnaam,q.user_id,u.gebruikersnaam,q.role_code,
 q.area_code,q.product_id,q.equipment_code,q.valid_from,q.valid_until,q.reason,q.requested_at,
 d.decided_by,d.approved,d.reason,d.decided_at,d.grant_id
 FROM authorization_request q JOIN gebruiker a ON a.id=q.requested_by JOIN gebruiker u ON u.id=q.user_id
 LEFT JOIN authorization_decision d ON d.request_id=q.id ORDER BY q.requested_at DESC,q.id;
END $$;

ALTER FUNCTION authorization_channel_requests() SET search_path = pg_catalog,fabriek,pg_temp;
