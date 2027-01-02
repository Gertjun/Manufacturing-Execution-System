-- 0244 (W46-02-H): proefberekening van een schaalregel in de recepteditor, met dezelfde rekenregels als de
-- werkvrijgave (control_recipe_rule_evaluate, in SI-eenheden). Alleen lezen: er wordt niets opgeslagen.
-- Een regel die bij de werkvrijgave zou weigeren, geeft hier dezelfde reden terug. Een middeleigenschap
-- vraagt een batch met toegewezen middel en kan dus pas bij de werkvrijgave worden berekend.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION recipe_scaling_trial(p_version uuid, p_rule uuid, p_planned numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_product uuid; v_formula recipe_formula%ROWTYPE; v_rule recipe_scaling_rule%ROWTYPE; v_result jsonb;
BEGIN
    SELECT r.product_id INTO v_product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptversie' USING ERRCODE='22023'; END IF;
    PERFORM recipe_draft_actor(v_product);
    SELECT * INTO v_rule FROM recipe_scaling_rule WHERE id=p_rule AND recipe_version_id=p_version;
    IF NOT FOUND THEN RAISE EXCEPTION 'Schaalregel hoort niet bij deze receptversie' USING ERRCODE='22023'; END IF;
    IF p_planned IS NULL OR p_planned<=0 OR p_planned>1e12 THEN
        RAISE EXCEPTION 'Geef een geplande hoeveelheid groter dan nul' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_formula FROM recipe_formula WHERE recipe_version_id=p_version ORDER BY id LIMIT 1;
    IF NOT FOUND OR v_formula.reference_unit_id IS NULL THEN
        RETURN jsonb_build_object('status','not_executable','message','Maak eerst de referentieformule met een cataloguseenheid aan');
    END IF;
    BEGIN
        v_result:=control_recipe_rule_evaluate(NULL,p_version,p_rule,p_planned,v_formula.reference_quantity,v_formula.reference_unit_id,'{}'::jsonb);
    EXCEPTION WHEN raise_exception OR feature_not_supported OR check_violation OR division_by_zero
                   OR invalid_parameter_value OR numeric_value_out_of_range THEN
        RETURN jsonb_build_object('status','not_executable','message',SQLERRM,
            'planned',p_planned::text,'reference',v_formula.reference_quantity::text,'reference_unit',v_formula.reference_unit);
    END;
    RETURN jsonb_build_object('status','ok','rule_code',v_rule.code,'planned',p_planned::text,
        'reference',v_formula.reference_quantity::text,'reference_unit',v_formula.reference_unit,'results',coalesce(v_result,'[]'::jsonb));
END $$;

COMMENT ON FUNCTION recipe_scaling_trial(uuid,uuid,numeric) IS
'W46-02-H: read-only trial of one scaling rule with the release engine; requires recipe.draft.manage for the product.';
REVOKE ALL ON FUNCTION recipe_scaling_trial(uuid,uuid,numeric) FROM PUBLIC;
