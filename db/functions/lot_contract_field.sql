-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevroren veld van een lotregistratie, in dezelfde vorm als control_recipe_field.
-- NULL: geen lotregistratie of het veld is geen receptparameter. Onbewezen grenzen weigeren.
CREATE OR REPLACE FUNCTION lot_contract_field(p_reg uuid,p_veld uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; parameter jsonb; limits jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN RETURN NULL; END IF;
    evidence:=lot_contract_registration_parameters(p_reg);
    IF evidence IS NULL THEN
        RAISE EXCEPTION 'Het bevroren lotcontract van deze registratie is niet aantoonbaar' USING ERRCODE='55000';
    END IF;
    SELECT x.item INTO parameter FROM jsonb_array_elements(evidence->'parameters') x(item)
     WHERE x.item->>'field_id'=p_veld::text;
    IF parameter IS NULL THEN RETURN NULL; END IF;
    limits:=lot_contract_registration_limits(p_reg);
    IF limits IS NULL THEN
        RAISE EXCEPTION 'Lotgrenzen voor veld % zijn niet te bepalen', parameter->'definition'->'binding'->>'code' USING ERRCODE='55000';
    END IF;
    RETURN jsonb_build_object('lot_application_id',evidence->'application_id',
        'parameter_id',parameter->'recipe_parameter_id','parameter_code',parameter->'definition'->>'code',
        'unit',parameter->'definition'->>'unit',
        'target_value',(SELECT l.item->'target' FROM jsonb_array_elements(limits) l(item)
                         WHERE l.item->>'field_id'=p_veld::text AND l.item->>'category'='target'),
        'operating_lower',x.ol,'operating_upper',x.ou,'process_lower',x.pl,'process_upper',x.pu,
        'specification_lower',x.sl,'specification_upper',x.su,'statistical_lower',x.tl,'statistical_upper',x.tu)
      FROM (SELECT
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ol,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ou,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pu,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS sl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS su,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tu
        FROM jsonb_array_elements(limits) l(item) WHERE l.item->>'field_id'=p_veld::text) x;
END $$;

COMMENT ON FUNCTION lot_contract_field(uuid,uuid) IS
'D148: frozen lot parameter and applied limits for a field of an exact lot registration, shaped as control_recipe_field. NULL when not a lot contract registration or not a frozen parameter.';
REVOKE ALL ON FUNCTION lot_contract_field(uuid,uuid) FROM PUBLIC;
