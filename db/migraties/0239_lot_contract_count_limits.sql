-- D140: fixed and count-based lot limits from exact frozen source identities.
-- Internal calculation only: no mass inference, persisted applied limits or execution grant.
SET search_path=fabriek,public;

CREATE FUNCTION lot_contract_count_limits(p_contract jsonb,p_position integer,p_application jsonb,
    p_actual_count integer,p_nominal_count integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE parameters jsonb; parameter jsonb; definition jsonb; limit_identity jsonb; source_limit jsonb;
    rule jsonb; rule_count bigint; matched_count integer:=0; expected_count bigint; ordinal bigint;
    basis text; actual numeric; reference numeric; scaling text; source_target numeric;
    source_lower numeric; source_upper numeric; applied_target numeric; applied_lower numeric;
    applied_upper numeric; result jsonb:='[]'::jsonb;
BEGIN
    parameters:=lot_contract_frozen_application_parameters(p_contract,p_position,p_application);
    IF parameters IS NULL OR jsonb_typeof(p_contract->'scale_rules') IS DISTINCT FROM 'array'
       OR p_actual_count IS NULL OR p_actual_count<=0 OR p_nominal_count IS NULL OR p_nominal_count<=0 THEN
        RETURN NULL;
    END IF;
    SELECT count(*) INTO expected_count FROM jsonb_array_elements(p_contract->'scale_rules') r
      WHERE r->'occurrence_id'=p_application->'occurrence_id';
    FOR parameter IN SELECT x.item FROM jsonb_array_elements(parameters) x(item) LOOP
        definition:=parameter->'definition';
        FOR limit_identity,source_limit IN
            SELECT x.item,y.item FROM jsonb_array_elements(parameter->'limit_identities') WITH ORDINALITY x(item,ord)
            JOIN jsonb_array_elements(definition->'limits') WITH ORDINALITY y(item,ord) USING (ord)
        LOOP
            SELECT count(*),jsonb_agg(r.item)->0 INTO rule_count,rule
              FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
              WHERE r.item->'occurrence_id'=p_application->'occurrence_id'
                AND r.item->'parameter_id'=parameter->'recipe_parameter_id'
                AND r.item->'category'=limit_identity->'category';
            IF rule_count<>1 OR rule->>'id' IS NULL
               OR rule->'recipe_version_id' IS DISTINCT FROM p_contract->'recipe_version_id'
               OR definition->>'data_type' NOT IN ('decimal','integer')
               OR definition->>'data_type' IS NULL THEN RETURN NULL; END IF;
            basis:=rule->>'basis';
            IF basis IS NULL OR basis NOT IN ('fixed','batch_count')
               OR rule->>'mass_parameter_id' IS NOT NULL OR rule->>'mass_unit_id' IS NOT NULL
               OR rule->>'reference_mass' IS NOT NULL OR rule->>'aggregation' IS NOT NULL THEN
                RETURN NULL;
            END IF;
            IF coalesce(jsonb_typeof(source_limit->'source_target'),'missing') NOT IN ('number','null')
               OR coalesce(jsonb_typeof(source_limit->'source_lower'),'missing') NOT IN ('number','null')
               OR coalesce(jsonb_typeof(source_limit->'source_upper'),'missing') NOT IN ('number','null') THEN
                RETURN NULL;
            END IF;
            source_target:=(source_limit->>'source_target')::numeric;
            source_lower:=(source_limit->>'source_lower')::numeric;
            source_upper:=(source_limit->>'source_upper')::numeric;
            IF num_nonnulls(source_target,source_lower,source_upper)=0
               OR source_lower>source_upper THEN RETURN NULL; END IF;
            actual:=CASE basis WHEN 'fixed' THEN 1 ELSE p_actual_count END;
            reference:=CASE basis WHEN 'fixed' THEN 1 ELSE p_nominal_count END;
            scaling:=CASE basis WHEN 'fixed' THEN 'fixed' ELSE 'linear' END;
            applied_target:=control_recipe_scale(source_target,scaling,actual,reference);
            applied_lower:=control_recipe_scale(source_lower,scaling,actual,reference);
            applied_upper:=control_recipe_scale(source_upper,scaling,actual,reference);
            IF (source_target IS NULL) IS DISTINCT FROM (applied_target IS NULL)
               OR (source_lower IS NULL) IS DISTINCT FROM (applied_lower IS NULL)
               OR (source_upper IS NULL) IS DISTINCT FROM (applied_upper IS NULL)
               OR (definition->>'data_type'='integer' AND
                 (applied_target<>trunc(applied_target) OR applied_lower<>trunc(applied_lower)
                  OR applied_upper<>trunc(applied_upper))) THEN RETURN NULL; END IF;
            result:=result||jsonb_build_array(jsonb_build_object(
                'recipe_parameter_id',parameter->'recipe_parameter_id',
                'recipe_parameter_limit_id',limit_identity->'recipe_parameter_limit_id',
                'field_id',parameter->'field_id','rule_id',rule->'id','category',limit_identity->'category',
                'basis',basis,'actual',actual,'reference',reference,
                'target',applied_target,'lower',applied_lower,'upper',applied_upper,
                'rounding',CASE basis WHEN 'fixed' THEN 'unchanged' ELSE 'half_away_from_zero_6' END));
            matched_count:=matched_count+1;
        END LOOP;
    END LOOP;
    IF matched_count<>expected_count OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(result) x GROUP BY x->>'rule_id' HAVING count(*)>1
    ) THEN RETURN NULL; END IF;
    RETURN result;
END $$;

CREATE FUNCTION lot_contract_registration_count_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    formed lot_control_recipe%ROWTYPE; contract jsonb; limits jsonb;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id::text=evidence->>'application_id';
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    SELECT * INTO formed FROM lot_control_recipe WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    IF formed.lot_id IS NULL OR formed.work_request_id IS DISTINCT FROM snapshot.work_request_id
       OR jsonb_typeof(formed.composition) IS DISTINCT FROM 'array'
       OR jsonb_array_length(formed.composition) IS DISTINCT FROM formed.actual_batch_count THEN RETURN NULL; END IF;
    -- The formed count and nominal belong to the immutable lot baseline. Successor
    -- equivalence of non-empty scaling rules is a separate, still closed D141 gate.
    IF snapshot.transition_evidence_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(contract->'scale_rules') r
        WHERE r->'occurrence_id'=target.application->'occurrence_id'
    ) THEN RETURN NULL; END IF;
    limits:=lot_contract_count_limits(contract,target.position,target.application,
        formed.actual_batch_count,formed.nominal_batch_count);
    IF limits IS NULL THEN RETURN NULL; END IF;
    RETURN (evidence-'parameters')||jsonb_build_object('limits',limits,'formation_authorized',false);
END $$;

COMMENT ON FUNCTION lot_contract_count_limits(jsonb,integer,jsonb,integer,integer) IS
'Internal frozen fixed/count limit calculation only. Missing, duplicate, unsupported or measured-mass rule returns NULL; no applied-value persistence or authorization.';
COMMENT ON FUNCTION lot_contract_registration_count_limits(uuid) IS
'Internal exact registration count-limit preview from formed lot baseline. Nonempty successor scaling remains blocked. Never authorizes execution.';
REVOKE ALL ON FUNCTION lot_contract_count_limits(jsonb,integer,jsonb,integer,integer),
    lot_contract_registration_count_limits(uuid) FROM PUBLIC;
DO $$ DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON FUNCTION lot_contract_count_limits(jsonb,integer,jsonb,integer,integer),lot_contract_registration_count_limits(uuid) FROM %I',login);
        END IF;
    END LOOP;
END $$;
