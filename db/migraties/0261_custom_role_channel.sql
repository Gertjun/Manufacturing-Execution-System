-- K3: isolated build of custom role workflows. No enablement row is installed.
SET search_path = fabriek, public;

CREATE TABLE custom_role_test_channel (
    enabled boolean PRIMARY KEY CHECK (enabled)
);
CREATE TABLE custom_role_family (
    id uuid PRIMARY KEY,
    domain text NOT NULL CHECK (domain IN ('operations','quality','engineering','maintenance','analysis'))
);
CREATE TABLE custom_role_version (
    id uuid PRIMARY KEY,
    family_id uuid NOT NULL REFERENCES custom_role_family(id),
    previous_id uuid REFERENCES custom_role_version(id),
    role_code text NOT NULL UNIQUE,
    label text NOT NULL CHECK(length(btrim(label)) BETWEEN 1 AND 100),
    permissions text[] NOT NULL CHECK(cardinality(permissions) BETWEEN 1 AND 100),
    submitted_by uuid NOT NULL REFERENCES gebruiker(id),
    submitted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 3 AND 500)
);
CREATE TABLE custom_role_state (
    version_id uuid PRIMARY KEY REFERENCES custom_role_version(id),
    family_id uuid NOT NULL REFERENCES custom_role_family(id),
    state text NOT NULL CHECK (state IN ('submitted','active','rejected','retired'))
);
CREATE UNIQUE INDEX custom_role_one_active ON custom_role_state(family_id) WHERE state='active';
CREATE TABLE custom_role_grant_request (
    request_id uuid PRIMARY KEY REFERENCES authorization_request(id),
    version_id uuid NOT NULL REFERENCES custom_role_version(id),
    replaces uuid REFERENCES authorization_grant(id)
);
CREATE TABLE custom_role_command (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL REFERENCES gebruiker(id),
    operation text NOT NULL,
    payload jsonb NOT NULL,
    outcome jsonb NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TRIGGER custom_role_version_immutable BEFORE UPDATE OR DELETE ON custom_role_version
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER custom_role_family_immutable BEFORE UPDATE OR DELETE ON custom_role_family
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER custom_role_grant_request_immutable BEFORE UPDATE OR DELETE ON custom_role_grant_request
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER custom_role_command_immutable BEFORE UPDATE OR DELETE ON custom_role_command
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();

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
CREATE TRIGGER custom_role_code_guard BEFORE UPDATE OR DELETE ON authorization_role
    FOR EACH ROW EXECUTE FUNCTION custom_role_catalog_guard();
CREATE TRIGGER custom_role_permission_guard BEFORE UPDATE OR DELETE ON authorization_permission
    FOR EACH ROW EXECUTE FUNCTION custom_role_catalog_guard();
CREATE TRIGGER custom_role_link_guard BEFORE INSERT OR UPDATE OR DELETE ON authorization_role_permission
    FOR EACH ROW EXECUTE FUNCTION custom_role_catalog_guard();

-- Shared across personal writers. Existing fixed grants remain on their established path.
CREATE FUNCTION security_channel_write_lock() RETURNS void
LANGUAGE sql SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT pg_advisory_xact_lock(hashtextextended('mes:security-channel',0))
$$;

CREATE OR REPLACE FUNCTION authorization_channel_submit(p_user uuid,p_role text,p_area text,p_product uuid,p_equipment text,
 p_from timestamptz,p_until timestamptz,p_reason text,p_password text)
RETURNS TABLE(status text,request_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.request');
    IF EXISTS (SELECT 1 FROM custom_role_version WHERE role_code=p_role) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN QUERY SELECT * FROM authorization_channel_submit(actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason,p_password);
END $$;

CREATE OR REPLACE FUNCTION authorization_channel_decide(p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.approve');
    IF EXISTS (SELECT 1 FROM authorization_request a JOIN custom_role_version v USING(role_code) WHERE a.id=p_request) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN QUERY SELECT * FROM authorization_channel_decide(actor,p_request,p_approved,p_reason,p_password);
END $$;

CREATE OR REPLACE FUNCTION authorization_channel_revoke(p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.revoke');
    IF EXISTS (SELECT 1 FROM authorization_grant g JOIN custom_role_version v USING(role_code) WHERE g.id=p_grant) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN authorization_channel_revoke(actor,p_grant,p_reason,p_password);
END $$;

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

CREATE FUNCTION custom_role_channel_command(p_id uuid,p_operation text,p_payload jsonb,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
<<command>>
DECLARE actor uuid; permission_name text; allowed text[]; actor_name text; login_row record;
    previous custom_role_command%ROWTYPE; role_row custom_role_version%ROWTYPE; state_row custom_role_state%ROWTYPE;
    current_request authorization_request%ROWTYPE; grant_request custom_role_grant_request%ROWTYPE;
    prior_grant authorization_grant%ROWTYPE;
    version_id uuid; family_id uuid; previous_version uuid; target_id uuid; request_id uuid; grant_id uuid;
    replacement_id uuid; role_domain text; permissions text[]; operation_reason text; decision boolean; result jsonb;
BEGIN
    CASE p_operation
        WHEN 'role_submit' THEN
            permission_name:='authorization.request'; allowed:=ARRAY['family_id','previous_id','domain','label','permissions','reason'];
        WHEN 'role_decide' THEN
            permission_name:='authorization.approve'; allowed:=ARRAY['version_id','approve','reason'];
        WHEN 'role_retire' THEN
            permission_name:='authorization.approve'; allowed:=ARRAY['version_id','reason'];
        WHEN 'grant_submit' THEN
            permission_name:='authorization.request'; allowed:=ARRAY['version_id','user_id','area','product_id','equipment','valid_from','valid_until','replaces','reason'];
        WHEN 'grant_decide' THEN
            permission_name:='authorization.approve'; allowed:=ARRAY['request_id','approve','reason'];
        WHEN 'grant_revoke' THEN
            permission_name:='authorization.revoke'; allowed:=ARRAY['grant_id','reason'];
        ELSE RAISE EXCEPTION 'Onbekende beveiligingshandeling' USING ERRCODE='22023';
    END CASE;
    operation_reason:=btrim(p_payload->>'reason');
    IF p_id IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR p_payload-allowed<>'{}'::jsonb
       OR octet_length(p_payload::text)>8192 OR operation_reason IS NULL OR length(operation_reason) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Ongeldige opdracht' USING ERRCODE='22023';
    END IF;
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor(permission_name);
    IF NOT EXISTS (SELECT 1 FROM custom_role_test_channel WHERE enabled FOR SHARE) THEN
        RAISE EXCEPTION 'Rollenbeheer is niet geactiveerd' USING ERRCODE='55000';
    END IF;
    SELECT * INTO previous FROM custom_role_command WHERE id=p_id;
    IF FOUND THEN
        IF (previous.actor_id,previous.operation,previous.payload) IS DISTINCT FROM (actor,p_operation,p_payload) THEN
            RAISE EXCEPTION 'Opdrachtidentiteit wijkt af' USING ERRCODE='55000';
        END IF;
        RETURN previous.outcome;
    END IF;

    version_id:=(p_payload->>'version_id')::uuid;
    target_id:=(p_payload->>'user_id')::uuid;
    request_id:=(p_payload->>'request_id')::uuid;
    replacement_id:=(p_payload->>'replaces')::uuid;
    grant_id:=(p_payload->>'grant_id')::uuid;
    decision:=(p_payload->>'approve')::boolean;
    IF p_operation='grant_decide' THEN
        SELECT * INTO STRICT grant_request FROM custom_role_grant_request r WHERE r.request_id=command.request_id;
        SELECT * INTO STRICT current_request FROM authorization_request WHERE id=request_id;
        target_id:=current_request.user_id;
        version_id:=grant_request.version_id;
        replacement_id:=grant_request.replaces;
    ELSIF p_operation='grant_revoke' THEN
        SELECT g.user_id,v.id INTO STRICT target_id,version_id FROM authorization_grant g
         JOIN custom_role_version v USING(role_code) WHERE g.id=grant_id;
    END IF;
    PERFORM 1 FROM gebruiker WHERE id IN (actor,target_id,current_request.requested_by) ORDER BY id FOR UPDATE;
    IF authorization_channel_actor(permission_name) IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijke sessie gewijzigd' USING ERRCODE='42501';
    END IF;
    SELECT gebruikersnaam INTO STRICT actor_name FROM gebruiker WHERE id=actor;
    SELECT * INTO login_row FROM inloggen(actor_name,p_password,NULL);
    IF login_row.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
    IF login_row.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;

    IF version_id IS NOT NULL THEN
        SELECT * INTO STRICT role_row FROM custom_role_version WHERE id=version_id;
        PERFORM 1 FROM custom_role_family f WHERE f.id=role_row.family_id FOR UPDATE;
        SELECT * INTO STRICT state_row FROM custom_role_state WHERE custom_role_state.version_id=role_row.id FOR UPDATE;
    END IF;
    CASE p_operation
    WHEN 'role_submit' THEN
        role_domain:=p_payload->>'domain';
        IF role_domain IS NULL OR role_domain NOT IN ('operations','quality','engineering','maintenance','analysis')
           OR jsonb_typeof(p_payload->'permissions') IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'Ongeldig roldomein of permissionset' USING ERRCODE='22023';
        END IF;
        SELECT array_agg(DISTINCT value ORDER BY value) INTO permissions FROM jsonb_array_elements_text(p_payload->'permissions');
        IF coalesce(cardinality(permissions),0) NOT BETWEEN 1 AND 100
           OR EXISTS (SELECT 1 FROM unnest(permissions) a(code)
                     WHERE NOT EXISTS (SELECT 1 FROM authorization_permission p WHERE p.code=a.code AND p.domain=role_domain)) THEN
            RAISE EXCEPTION 'Permission valt buiten dit roldomein' USING ERRCODE='42501';
        END IF;
        family_id:=(p_payload->>'family_id')::uuid;
        previous_version:=(p_payload->>'previous_id')::uuid;
        IF family_id IS NULL THEN
            IF previous_version IS NOT NULL THEN RAISE EXCEPTION 'Onbekende rolfamilie' USING ERRCODE='22023'; END IF;
            family_id:=p_id;
            INSERT INTO custom_role_family VALUES(family_id,role_domain);
        ELSE
            PERFORM 1 FROM custom_role_family f WHERE f.id=family_id AND f.domain=role_domain FOR UPDATE;
            IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM custom_role_state s WHERE s.version_id=previous_version AND s.family_id=command.family_id AND s.state IN ('active','retired')) THEN
                RAISE EXCEPTION 'Ongeldige vorige rolversie' USING ERRCODE='22023';
            END IF;
        END IF;
        INSERT INTO custom_role_version(id,family_id,previous_id,role_code,label,permissions,submitted_by,reason)
          VALUES(p_id,family_id,previous_version,'custom_'||replace(p_id::text,'-',''),p_payload->>'label',permissions,actor,operation_reason);
        INSERT INTO custom_role_state VALUES(p_id,family_id,'submitted');
        result:=jsonb_build_object('status','submitted','version_id',p_id,'family_id',family_id);
    WHEN 'role_decide' THEN
        IF state_row.state IS DISTINCT FROM 'submitted' OR role_row.submitted_by=actor OR decision IS NULL
           OR NOT authorization_permits(role_row.submitted_by,'authorization.request',NULL,NULL,NULL) THEN
            RAISE EXCEPTION 'Onafhankelijke beoordeling van ingediende versie vereist' USING ERRCODE='42501';
        END IF;
        IF decision THEN
            SELECT f.domain INTO STRICT role_domain FROM custom_role_family f WHERE f.id=role_row.family_id;
            IF EXISTS (SELECT 1 FROM unnest(role_row.permissions) a(code)
                       WHERE NOT EXISTS (SELECT 1 FROM authorization_permission p WHERE p.code=a.code AND p.domain=role_domain))
               OR EXISTS (SELECT 1 FROM custom_role_state s WHERE s.family_id=role_row.family_id
                          AND s.state='active' AND s.version_id IS DISTINCT FROM role_row.previous_id) THEN
                RAISE EXCEPTION 'Catalogus of actieve voorganger gewijzigd' USING ERRCODE='55000';
            END IF;
            UPDATE custom_role_state s SET state='retired' WHERE s.version_id=role_row.previous_id AND s.state='active';
            INSERT INTO authorization_role(code,domain) VALUES(role_row.role_code,role_domain);
            INSERT INTO authorization_role_permission SELECT role_row.role_code,unnest(role_row.permissions);
        END IF;
        UPDATE custom_role_state s SET state=CASE WHEN decision THEN 'active' ELSE 'rejected' END WHERE s.version_id=role_row.id;
        result:=jsonb_build_object('status',CASE WHEN decision THEN 'active' ELSE 'rejected' END,'version_id',role_row.id);
    WHEN 'role_retire' THEN
        IF state_row.state IS DISTINCT FROM 'active' OR role_row.submitted_by=actor THEN
            RAISE EXCEPTION 'Onafhankelijke uitfasering van actieve versie vereist' USING ERRCODE='42501';
        END IF;
        UPDATE custom_role_state s SET state='retired' WHERE s.version_id=role_row.id;
        result:=jsonb_build_object('status','retired','version_id',role_row.id);
    WHEN 'grant_submit' THEN
        IF state_row.state IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'Rolversie niet actief' USING ERRCODE='55000'; END IF;
        IF replacement_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM authorization_grant a JOIN custom_role_version v USING(role_code)
             WHERE a.id=replacement_id AND a.user_id=target_id AND a.revoked_at IS NULL
        ) THEN RAISE EXCEPTION 'Te vervangen grant ongeldig' USING ERRCODE='22023'; END IF;
        request_id:=authorization_submit(actor,target_id,role_row.role_code,p_payload->>'area',(p_payload->>'product_id')::uuid,
            p_payload->>'equipment',(p_payload->>'valid_from')::timestamptz,(p_payload->>'valid_until')::timestamptz,operation_reason);
        INSERT INTO custom_role_grant_request VALUES(request_id,role_row.id,replacement_id);
        result:=jsonb_build_object('status','submitted','request_id',request_id);
    WHEN 'grant_decide' THEN
        IF decision IS NULL OR (decision AND state_row.state IS DISTINCT FROM 'active') THEN
            RAISE EXCEPTION 'Rolversie niet actief of geen besluit' USING ERRCODE='55000';
        END IF;
        IF current_request.requested_by=actor OR current_request.user_id=actor THEN
            RAISE EXCEPTION 'Onafhankelijke beoordeling vereist' USING ERRCODE='42501';
        END IF;
        IF decision AND replacement_id IS NOT NULL THEN
            IF authorization_channel_actor('authorization.revoke') IS DISTINCT FROM actor THEN
                RAISE EXCEPTION 'Intrekkingsbevoegdheid vereist' USING ERRCODE='42501';
            END IF;
            SELECT * INTO STRICT prior_grant FROM authorization_grant WHERE id=replacement_id FOR UPDATE;
            IF prior_grant.revoked_at IS NOT NULL OR prior_grant.user_id<>target_id THEN
                RAISE EXCEPTION 'Te vervangen grant gewijzigd' USING ERRCODE='55000';
            END IF;
            UPDATE authorization_grant SET revoked_at=clock_timestamp() WHERE id=prior_grant.id RETURNING * INTO prior_grant;
            INSERT INTO authorization_revocation(grant_id,revoked_by,reason,revoked_at)
              VALUES(prior_grant.id,actor,operation_reason,prior_grant.revoked_at);
        END IF;
        grant_id:=authorization_decide(actor,request_id,decision,operation_reason);
        result:=jsonb_build_object('status','decided','request_id',request_id,'grant_id',grant_id);
    WHEN 'grant_revoke' THEN
        SELECT * INTO STRICT prior_grant FROM authorization_grant WHERE id=grant_id FOR UPDATE;
        IF prior_grant.user_id=actor OR prior_grant.revoked_at IS NOT NULL THEN
            RAISE EXCEPTION 'Onafhankelijke intrekking van geldige grant vereist' USING ERRCODE='42501';
        END IF;
        UPDATE authorization_grant SET revoked_at=clock_timestamp() WHERE id=grant_id RETURNING * INTO prior_grant;
        INSERT INTO authorization_revocation(grant_id,revoked_by,reason,revoked_at)
          VALUES(grant_id,actor,operation_reason,prior_grant.revoked_at);
        result:=jsonb_build_object('status','revoked','grant_id',grant_id);
    END CASE;
    INSERT INTO custom_role_command VALUES(p_id,actor,p_operation,p_payload,result);
    RETURN result;
END $$;

REVOKE ALL ON custom_role_test_channel,custom_role_family,custom_role_version,custom_role_state,custom_role_grant_request,custom_role_command FROM PUBLIC;
REVOKE ALL ON FUNCTION custom_role_catalog_guard(),security_channel_write_lock(),custom_role_channel_overview(),
    custom_role_channel_command(uuid,text,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION custom_role_channel_overview(),custom_role_channel_command(uuid,text,jsonb,text) TO mes_security_channel;
