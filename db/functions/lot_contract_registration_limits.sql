-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Toegepaste lotgrenzen van één registratie: de vormingstoepassing gebruikt de bij vorming berekende
-- grenzen (aantal of gemeten batchmassa, D140); latere toepassingen vast of per aantal batches.
-- NULL betekent onbewezen; een lege lijst betekent: geen grenzen.
CREATE OR REPLACE FUNCTION lot_contract_registration_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    contract jsonb; result jsonb; expected integer;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=(evidence->>'application_id')::uuid;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    IF target.recipe_binding_id IS DISTINCT FROM snapshot.formation_binding_id THEN
        RETURN lot_contract_registration_count_limits(p_registration)->'limits';
    END IF;
    SELECT count(*) INTO expected FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'recipe_parameter_id',p.item->'recipe_parameter_id',
            'recipe_parameter_limit_id',l.item->'recipe_parameter_limit_id',
            'field_id',p.item->'field_id','rule_id',r.item->'id','category',l.item->'category',
            'basis',f.item->'basis','actual',f.item->'actual','reference',f.item->'reference',
            'target',f.item->'target','lower',f.item->'lower','upper',f.item->'upper',
            'rounding',f.item->'rounding')),'[]'::jsonb)
      INTO result
      FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item)
        ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id';
    IF jsonb_array_length(result)<>expected THEN RETURN NULL; END IF;
    RETURN result;
END $$;

COMMENT ON FUNCTION lot_contract_registration_limits(uuid) IS
'D148: applied lot limits of one exact lot registration. Formation application uses the formation-time limits, later applications fixed or batch-count scaling. NULL is unproven.';
REVOKE ALL ON FUNCTION lot_contract_registration_limits(uuid) FROM PUBLIC;
