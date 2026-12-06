-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: een grens op een lotweging komt uit de bij de start bevroren berekening.
-- Toegepaste lotgrenzen van één registratie: de bij vorming bevroren grenzen van deze lotfase.
-- Een contract van vóór 0247 bevat alleen de vormingsfase; latere fasen rekenen dan vast of per aantal.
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
    SELECT count(*) INTO expected FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'recipe_parameter_id',p.item->'recipe_parameter_id',
            'recipe_parameter_limit_id',l.item->'recipe_parameter_limit_id',
            'field_id',p.item->'field_id','rule_id',r.item->'id','category',l.item->'category',
            'basis',f.item->'basis','actual',f.item->'actual','reference',f.item->'reference',
            'target',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.target) ELSE f.item->'target' END,
            'lower',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.lower_value) ELSE f.item->'lower' END,
            'upper',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.upper_value) ELSE f.item->'upper' END,
            'rounding',f.item->'rounding')),'[]'::jsonb)
      INTO result
      FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item)
        ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id'
      LEFT JOIN lot_contract_applied_scale x ON x.registration_id=p_registration AND x.rule_id::text=r.item->>'id'
     WHERE NOT coalesce((f.item->>'deferred')::boolean,false) OR x.registration_id IS NOT NULL;
    IF jsonb_array_length(result)=expected THEN RETURN result; END IF;
    IF target.recipe_binding_id IS DISTINCT FROM snapshot.formation_binding_id THEN
        RETURN lot_contract_registration_count_limits(p_registration)->'limits';
    END IF;
    RETURN NULL;
END $$;

COMMENT ON FUNCTION lot_contract_registration_limits(uuid) IS
'D148: applied lot limits of one exact lot registration. Formation application uses the formation-time limits, later applications fixed or batch-count scaling. NULL is unproven.';
REVOKE ALL ON FUNCTION lot_contract_registration_limits(uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_registration_limits(uuid) IS
'D148: applied lot limits of one exact lot registration, frozen at formation (fixed, batch count or measured batch mass). NULL is unproven.';
