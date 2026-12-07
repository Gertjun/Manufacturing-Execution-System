-- WP5.3: protect new frozen parameter evidence and read only through an exact lot attempt.
-- Internal source definitions only; no applied limit, measurement writer, grant or backfill.
SET search_path=fabriek,public;

CREATE FUNCTION lot_contract_snapshot_parameter_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE contract jsonb:=NEW.evidence->'candidate'; expected jsonb;
BEGIN
    expected:=lot_procedure_parameter_identities(NEW.selected_release_id);
    IF expected IS NULL
       OR contract->'parameter_identities' IS DISTINCT FROM expected
       OR contract->'parameters' IS DISTINCT FROM lot_procedure_parameters(NEW.selected_release_id,NULL)
       OR contract->'lot_applications' IS DISTINCT FROM
          (lot_procedure_structure(NEW.selected_release_id,NULL)->'lot_steps') THEN
        RAISE EXCEPTION 'Onvolledig of afwijkend bevroren lotparameterbewijs' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_contract_snapshot_parameter_guard BEFORE INSERT ON lot_contract_snapshot
    FOR EACH ROW EXECUTE FUNCTION lot_contract_snapshot_parameter_guard();

-- Check a frozen application and its full ordered parameter definitions, without
-- consulting live fields or recomputing limits from a current recipe release.
CREATE FUNCTION lot_contract_frozen_application_parameters(p_contract jsonb,p_position integer,p_application jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE entries jsonb; entry jsonb; semantics jsonb; definitions jsonb; parameters jsonb;
    parameter jsonb; definition jsonb; identities jsonb; categories jsonb;
BEGIN
    IF p_position IS NULL OR p_position<=0 OR jsonb_typeof(p_application) IS DISTINCT FROM 'object'
       OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_typeof(p_contract->'parameter_identities') IS DISTINCT FROM 'array'
       OR jsonb_typeof(p_contract->'parameters'->'parameters'->'applications') IS DISTINCT FROM 'array' THEN
        RETURN NULL;
    END IF;
    entries:=p_contract->'parameter_identities';
    semantics:=p_contract->'parameters'->'parameters'->'applications';
    IF p_position>jsonb_array_length(entries)
       OR jsonb_array_length(entries)<>jsonb_array_length(semantics)
       OR jsonb_array_length(entries)<>jsonb_array_length(p_contract->'lot_applications')
       OR p_application IS DISTINCT FROM (p_contract->'lot_applications'->(p_position-1)) THEN
        RETURN NULL;
    END IF;
    entry:=entries->(p_position-1);
    definitions:=semantics->(p_position-1)->'parameters';
    parameters:=entry->'parameters';
    IF jsonb_typeof(entry) IS DISTINCT FROM 'object'
       OR entry->'position' IS DISTINCT FROM to_jsonb(p_position)
       OR entry->'occurrence_id' IS DISTINCT FROM p_application->'occurrence_id'
       OR entry->'step_binding_id' IS DISTINCT FROM p_application->'source_step_id'
       OR entry->'step_id' IS DISTINCT FROM p_application->'step_id'
       OR semantics->(p_position-1)->'path' IS DISTINCT FROM p_application->'path'
       OR jsonb_typeof(definitions) IS DISTINCT FROM 'array'
       OR jsonb_typeof(parameters) IS DISTINCT FROM 'array'
       OR jsonb_array_length(parameters)<>jsonb_array_length(definitions) THEN
        RETURN NULL;
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(parameters) x
        GROUP BY x->>'field_id' HAVING count(*)>1
    ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(parameters) x
        GROUP BY x->>'recipe_parameter_id' HAVING count(*)>1
    ) THEN RETURN NULL; END IF;
    FOR parameter,definition IN
        SELECT x.item,y.item FROM jsonb_array_elements(parameters) WITH ORDINALITY x(item,ordinal)
        JOIN jsonb_array_elements(definitions) WITH ORDINALITY y(item,ordinal) USING (ordinal)
    LOOP
        identities:=parameter->'limit_identities';
        IF jsonb_typeof(parameter) IS DISTINCT FROM 'object'
           OR parameter->'definition' IS DISTINCT FROM definition
           OR parameter->>'recipe_parameter_id' IS NULL OR parameter->>'recipe_parameter_binding_id' IS NULL
           OR parameter->>'field_id' IS NULL
           OR parameter->'field_id' IS DISTINCT FROM definition->'binding'->'field_id'
           OR definition->'binding'->'step_id' IS DISTINCT FROM p_application->'step_id'
           OR jsonb_typeof(identities) IS DISTINCT FROM 'array'
           OR jsonb_typeof(definition->'limits') IS DISTINCT FROM 'array' THEN RETURN NULL; END IF;
        IF jsonb_array_length(identities)<>jsonb_array_length(definition->'limits')
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) x WHERE x->>'recipe_parameter_limit_id' IS NULL)
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) x GROUP BY x->>'recipe_parameter_limit_id' HAVING count(*)>1)
           THEN RETURN NULL; END IF;
        SELECT coalesce(jsonb_agg(x.item->'category' ORDER BY x.ordinal),'[]'::jsonb) INTO categories
            FROM jsonb_array_elements(identities) WITH ORDINALITY x(item,ordinal);
        IF categories IS DISTINCT FROM (
            SELECT coalesce(jsonb_agg(x.item->'category' ORDER BY x.ordinal),'[]'::jsonb)
            FROM jsonb_array_elements(definition->'limits') WITH ORDINALITY x(item,ordinal)
        ) THEN RETURN NULL; END IF;
    END LOOP;
    RETURN parameters;
END $$;

CREATE FUNCTION lot_contract_registration_parameters(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE contract jsonb; target lot_contract_application%ROWTYPE; attempt lot_contract_attempt%ROWTYPE;
    snapshot lot_contract_snapshot%ROWTYPE; parameters jsonb;
BEGIN
    SELECT * INTO attempt FROM lot_contract_attempt WHERE registration_id=p_registration;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=attempt.application_id;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    IF snapshot.lot_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM stapregistratie r WHERE r.id=p_registration AND r.lot_id=target.lot_id
          AND r.batch_id IS NULL AND r.processtap_id::text=target.application->>'step_id'
          AND r.poging=attempt.attempt_no AND r.gestart_op>=snapshot.measurement_cutoff
    ) OR (p_registration=snapshot.formation_registration_id) IS DISTINCT FROM
          (target.recipe_binding_id=snapshot.formation_binding_id AND attempt.attempt_no=1) THEN
        RETURN NULL;
    END IF;
    contract:=snapshot.evidence->'candidate';
    IF target.recipe_occurrence_id::text IS DISTINCT FROM target.application->>'occurrence_id'
       OR target.recipe_binding_id::text IS DISTINCT FROM target.application->>'source_step_id'
       OR contract->>'selected_release_id' IS DISTINCT FROM snapshot.selected_release_id::text
       OR contract->>'recipe_version_id' IS DISTINCT FROM snapshot.recipe_version_id::text THEN
        RETURN NULL;
    END IF;
    parameters:=lot_contract_frozen_application_parameters(contract,target.position,target.application);
    IF parameters IS NULL THEN RETURN NULL; END IF;
    RETURN jsonb_build_object('lot_id',target.lot_id,'application_id',target.id,
        'registration_id',p_registration,'attempt_no',attempt.attempt_no,
        'selected_release_id',snapshot.selected_release_id,'parameters',parameters);
END $$;

CREATE FUNCTION lot_contract_registration_field(p_registration uuid,p_field uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT (source.evidence-'parameters')||jsonb_build_object('parameter',x.item)
    FROM (SELECT lot_contract_registration_parameters(p_registration) AS evidence) source
    CROSS JOIN LATERAL jsonb_array_elements(source.evidence->'parameters') x(item)
    WHERE x.item->>'field_id'=p_field::text
$$;
COMMENT ON FUNCTION lot_contract_registration_parameters(uuid) IS
'Internal frozen source parameters for an exact lot registration and attempt. NULL means unproven; empty parameters are explicit. No global field fallback or runtime authorization.';
COMMENT ON FUNCTION lot_contract_registration_field(uuid,uuid) IS
'Internal exact frozen field lookup; absent or unproven is NULL, never a global fallback or applied limit.';

REVOKE ALL ON FUNCTION lot_contract_snapshot_parameter_guard(),
    lot_contract_frozen_application_parameters(jsonb,integer,jsonb),
    lot_contract_registration_parameters(uuid),lot_contract_registration_field(uuid,uuid) FROM PUBLIC;
DO $$ DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON FUNCTION lot_contract_snapshot_parameter_guard(),lot_contract_frozen_application_parameters(jsonb,integer,jsonb),lot_contract_registration_parameters(uuid),lot_contract_registration_field(uuid,uuid) FROM %I',login);
        END IF;
    END LOOP;
END $$;
