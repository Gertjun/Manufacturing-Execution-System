-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén regel berekenen (R1–R4). p_targets: reeds berekende doelwaarden per parameter-id (tekst).
-- Fout = uitzondering met uitleg; de aanroeper vertaalt naar een blokkade.
CREATE FUNCTION control_recipe_rule_evaluate(p_job uuid,p_version uuid,p_rule uuid,p_planned numeric,p_reference numeric,p_reference_unit uuid,p_targets jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_scaling_rule%ROWTYPE; e recipe_scaling_expression%ROWTYPE; i recipe_scaling_input%ROWTYPE; lim recipe_parameter_limit%ROWTYPE;
    cv unit_conversion_version%ROWTYPE; cf measurement_unit_coherent_factor%ROWTYPE; prop material_property_value%ROWTYPE;
    tok jsonb; stack numeric[]:='{}'; n integer:=0; a numeric; c numeric; v numeric; si numeric; src_unit uuid; info jsonb;
    inputs jsonb:='[]'; why text; outv numeric; outr numeric; results jsonb:='[]'; bnd record; pr recipe_parameter%ROWTYPE; lo numeric; hi numeric;
    k integer; eqv record;
BEGIN
    why:=recipe_scaling_rule_problem(p_version,p_rule);
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Schaalregel niet uitvoerbaar: %', why USING ERRCODE='0A000'; END IF;
    SELECT * INTO r FROM recipe_scaling_rule WHERE id=p_rule;
    SELECT * INTO e FROM recipe_scaling_expression WHERE recipe_version_id=p_version AND rule_id=p_rule;
    FOR tok IN SELECT value FROM jsonb_array_elements(e.tokens) LOOP
        IF tok->>'op'='input' THEN
            SELECT * INTO i FROM recipe_scaling_input WHERE id=(tok->>'id')::uuid;
            info:=jsonb_build_object('code',i.code,'source_kind',i.source_kind,'unit',(SELECT symbol FROM measurement_unit WHERE id=i.unit_id));
            IF i.source_kind='batch_quantity' THEN
                v:=p_planned; src_unit:=p_reference_unit;
            ELSIF i.source_kind='constant' THEN
                v:=i.constant_value; src_unit:=i.unit_id;
            ELSIF i.source_kind='parameter' THEN
                SELECT * INTO pr FROM recipe_parameter WHERE id=i.parameter_id;
                src_unit:=pr.measurement_unit_id;
                IF p_targets ? i.parameter_id::text THEN
                    v:=(p_targets->>i.parameter_id::text)::numeric;
                ELSE
                    SELECT * INTO lim FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=i.parameter_id AND category='target';
                    IF NOT FOUND OR lim.target_value IS NULL THEN RAISE EXCEPTION 'Parameter % heeft geen doelwaarde', pr.code USING ERRCODE='23514'; END IF;
                    v:=control_recipe_scale(lim.target_value,lim.scaling,p_planned,p_reference);
                END IF;
                info:=info||jsonb_build_object('parameter_code',pr.code);
            ELSIF i.source_kind='equipment_property' THEN
                SELECT count(DISTINCT p.equipment_id) AS n, min(p.equipment_id::text)::uuid AS equipment_id INTO eqv
                  FROM job_order_equipment_plan p JOIN equipment_capability ec ON ec.equipment_id=p.equipment_id
                 WHERE p.job_order_id=p_job AND p.removed_at IS NULL AND ec.property_definition_id=i.equipment_property_definition_id;
                IF eqv.n<>1 THEN
                    RAISE EXCEPTION 'Middeleigenschap %: % toegewezen middelen met deze eigenschap; precies één vereist', i.equipment_property, eqv.n USING ERRCODE='23514';
                END IF;
                SELECT cr.value,cr.id AS revision_id,cr.revision,eq.code INTO eqv FROM equipment_capability ec JOIN equipment eq ON eq.id=ec.equipment_id
                  JOIN equipment_capability_revision cr ON cr.capability_id=ec.id
                 WHERE ec.equipment_id=eqv.equipment_id AND ec.property_definition_id=i.equipment_property_definition_id AND cr.created_at<=clock_timestamp()
                 ORDER BY cr.revision DESC LIMIT 1;
                IF NOT FOUND THEN RAISE EXCEPTION 'Middeleigenschap % heeft geen waarde', i.equipment_property USING ERRCODE='23514'; END IF;
                v:=eqv.value; src_unit:=i.unit_id;
                info:=info||jsonb_build_object('equipment_code',eqv.code,'capability_revision_id',eqv.revision_id,'capability_revision',eqv.revision);
            ELSE
                SELECT p.* INTO prop FROM recipe_material_requirement m JOIN material_property_value p ON p.material_version_id=m.material_version_id
                 WHERE m.id=i.material_requirement_id AND p.property_kind=i.material_property_kind AND p.created_at<=clock_timestamp()
                 ORDER BY p.revision DESC LIMIT 1;
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Materiaal van vereiste % heeft geen %', (SELECT code FROM recipe_material_requirement WHERE id=i.material_requirement_id),
                        CASE i.material_property_kind WHEN 'density' THEN 'dichtheid' ELSE 'molmassa' END USING ERRCODE='23514';
                END IF;
                IF prop.unit_id IS DISTINCT FROM i.unit_id THEN
                    RAISE EXCEPTION 'Eenheid van de materiaaleigenschap (%) wijkt af van de invoer', (SELECT symbol FROM measurement_unit WHERE id=prop.unit_id) USING ERRCODE='23514';
                END IF;
                v:=prop.value; src_unit:=i.unit_id;
                info:=info||jsonb_build_object('material_requirement_code',(SELECT code FROM recipe_material_requirement WHERE id=i.material_requirement_id),
                    'property_kind',prop.property_kind,'property_revision_id',prop.id,'property_revision',prop.revision,'conditions',prop.conditions);
            END IF;
            info:=info||jsonb_build_object('source_value',v::text);
            IF i.conversion_version_id IS NOT NULL THEN
                SELECT * INTO cv FROM unit_conversion_version WHERE id=i.conversion_version_id;
                v:=round(v*cv.factor_numerator/cv.factor_denominator,20)+cv.additive_offset;
                info:=info||jsonb_build_object('conversion_version_id',cv.id,'converted_value',v::text);
            ELSIF src_unit IS DISTINCT FROM i.unit_id THEN
                RAISE EXCEPTION 'Invoer % heeft een andere eenheid dan de bron en geen conversieversie', i.code USING ERRCODE='23514';
            END IF;
            cf:=control_recipe_coherent_factor(i.unit_id);
            si:=round(v*cf.factor_numerator/cf.factor_denominator,20);
            inputs:=inputs||(info||jsonb_build_object('coherent_factor_id',cf.id,'si_value',si::text));
            n:=n+1; stack[n]:=si;
        ELSE
            a:=stack[n-1]; c:=stack[n];
            IF tok->>'op'='add' THEN v:=a+c;
            ELSIF tok->>'op'='subtract' THEN v:=a-c;
            ELSIF tok->>'op'='multiply' THEN v:=round(a*c,20);
            ELSIF tok->>'op'='divide' THEN
                IF c=0 THEN RAISE EXCEPTION 'Deling door nul in regel %', r.code USING ERRCODE='22012'; END IF;
                v:=round(a/c,20);
            ELSE
                IF c<>trunc(c) OR c NOT BETWEEN -10 AND 10 THEN RAISE EXCEPTION 'Exponent buiten -10 tot 10' USING ERRCODE='22023'; END IF;
                IF c<0 AND a=0 THEN RAISE EXCEPTION 'Nul tot een negatieve macht in regel %', r.code USING ERRCODE='22012'; END IF;
                v:=a; k:=1;
                IF c=0 THEN v:=1; ELSE WHILE k<abs(c)::integer LOOP v:=v*a; k:=k+1; END LOOP; END IF;
                IF c<0 THEN v:=round(1/v,20); ELSE v:=round(v,20); END IF;
            END IF;
            n:=n-1; stack[n]:=v;
        END IF;
    END LOOP;
    cf:=control_recipe_coherent_factor(r.output_unit_id);
    outv:=round(stack[1]*cf.factor_denominator/cf.factor_numerator,20);
    outr:=round(outv,6);
    FOR bnd IN SELECT b.*,l.category,l.parameter_id,m.code AS material_code FROM recipe_scaling_binding b
                 LEFT JOIN recipe_parameter_limit l ON l.id=b.parameter_limit_id LEFT JOIN recipe_material_requirement m ON m.id=b.material_requirement_id
                WHERE b.recipe_version_id=p_version AND b.rule_id=p_rule ORDER BY b.id LOOP
        IF bnd.parameter_limit_id IS NOT NULL THEN
            SELECT * INTO pr FROM recipe_parameter WHERE id=bnd.parameter_id;
            IF pr.data_type='integer' AND outr<>trunc(outr) THEN
                RAISE EXCEPTION 'Berekende doelwaarde % voor % is geen geheel getal', outr, pr.code USING ERRCODE='23514';
            END IF;
            FOR lim IN SELECT * FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=bnd.parameter_id
                        AND category IN ('process_limit','specification_limit') LOOP
                lo:=control_recipe_scale(lim.lower_value,lim.scaling,p_planned,p_reference);
                hi:=control_recipe_scale(lim.upper_value,lim.scaling,p_planned,p_reference);
                IF outr<lo OR outr>hi THEN
                    RAISE EXCEPTION 'Berekende doelwaarde % voor % valt buiten de %', outr, pr.code,
                        CASE lim.category WHEN 'process_limit' THEN 'procesgrens' ELSE 'specificatiegrens' END USING ERRCODE='23514';
                END IF;
            END LOOP;
            results:=results||jsonb_build_object('rule_id',p_rule,'rule_code',r.code,'target_kind','parameter_limit','parameter_limit_id',bnd.parameter_limit_id,
                'parameter_id',bnd.parameter_id,'target_code',pr.code,'limit_category','target');
        ELSE
            IF outr<=0 THEN RAISE EXCEPTION 'Berekende hoeveelheid voor % is niet groter dan nul', bnd.material_code USING ERRCODE='23514'; END IF;
            results:=results||jsonb_build_object('rule_id',p_rule,'rule_code',r.code,'target_kind','material_requirement',
                'material_requirement_id',bnd.material_requirement_id,'target_code',bnd.material_code);
        END IF;
    END LOOP;
    RETURN (SELECT jsonb_agg(x||jsonb_build_object('value',outr::text,'unrounded',outv::text,'si_result',stack[1]::text,'inputs',inputs,
        'output_unit',(SELECT symbol FROM measurement_unit WHERE id=r.output_unit_id))) FROM jsonb_array_elements(results) x);
EXCEPTION WHEN numeric_value_out_of_range THEN
    RAISE EXCEPTION 'Rekenresultaat van regel % te groot', r.code USING ERRCODE='22003';
END $$;
