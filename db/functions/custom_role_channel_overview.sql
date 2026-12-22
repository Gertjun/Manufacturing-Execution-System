-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION custom_role_channel_overview() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=authorization_channel_actor('authorization.read'); result jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM custom_role_test_channel WHERE enabled) THEN
        RAISE EXCEPTION 'Rollenbeheer is niet geactiveerd' USING ERRCODE='55000';
    END IF;
    SELECT jsonb_build_object('actor',g.gebruikersnaam,
        'versions',coalesce((SELECT jsonb_agg(to_jsonb(v)||jsonb_build_object('state',s.state,'domain',f.domain) ORDER BY v.submitted_at DESC)
           FROM custom_role_version v JOIN custom_role_state s ON s.version_id=v.id JOIN custom_role_family f ON f.id=v.family_id),'[]'::jsonb),
        'permissions',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.domain,p.code) FROM authorization_permission p
           WHERE p.domain IN ('operations','quality','engineering','maintenance','analysis')),'[]'::jsonb),
        'requests',coalesce((SELECT jsonb_agg(to_jsonb(r)||to_jsonb(a)||jsonb_build_object('decided',d.request_id IS NOT NULL) ORDER BY a.requested_at DESC)
           FROM custom_role_grant_request r JOIN authorization_request a ON a.id=r.request_id
           LEFT JOIN authorization_decision d ON d.request_id=r.request_id),'[]'::jsonb),
        'grants',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.valid_from DESC)
           FROM authorization_grant a JOIN custom_role_version v USING(role_code)),'[]'::jsonb),
        'audit',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.recorded_at DESC)
           FROM (SELECT * FROM custom_role_command ORDER BY recorded_at DESC LIMIT 100) c),'[]'::jsonb))
      INTO result FROM gebruiker g WHERE g.id=actor;
    RETURN result;
END $$;

GRANT EXECUTE ON FUNCTION custom_role_channel_overview(),custom_role_channel_command(uuid,text,jsonb,text) TO mes_security_channel;
