-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bestaande wijzigingsfuncties uitgebreid met klasse 1 en 2 (§17); klasse 3, 4 en 5 ongewijzigd.

CREATE OR REPLACE FUNCTION control_recipe_change_target(p_rev uuid,p_kind text,p_code text,p_category text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE p control_recipe_parameter%ROWTYPE; l control_recipe_parameter_limit%ROWTYPE; m control_recipe_material%ROWTYPE;
    s control_recipe_step%ROWTYPE; ins jsonb; cls integer; appr text[]; elem text; veld uuid; unit text; old jsonb;
BEGIN
    IF p_kind='parameter_limit' THEN
        SELECT * INTO p FROM control_recipe_parameter WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende parameter % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p.data_type NOT IN ('decimal','integer') THEN
            RAISE EXCEPTION 'Parameter % heeft geen numerieke grenzen; niet via deze functie wijzigbaar (klasse 5)', p_code USING ERRCODE='23514';
        END IF;
        SELECT * INTO l FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category=p_category;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Parameter % heeft geen grens van deze soort; een nieuwe grens toevoegen kan alleen via het masterrecept (MOC)', p_code USING ERRCODE='23514';
        END IF;
        IF p_category IN ('specification_limit','statistical_control_limit') THEN cls:=4; appr:=ARRAY['quality'];
        ELSIF p.critical THEN cls:=4; appr:=ARRAY['engineering','quality'];
        ELSE cls:=3; appr:=ARRAY['engineering'];
        END IF;
        elem:=p.element_code; veld:=p.veld_id; unit:=p.unit;
        old:=jsonb_build_object('target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text);
    ELSIF p_kind IN ('material_quantity','material_substitution') THEN
        IF p_category IS NOT NULL THEN RAISE EXCEPTION 'Een materiaalwijziging heeft geen grenssoort' USING ERRCODE='22023'; END IF;
        SELECT * INTO m FROM control_recipe_material WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend materiaal % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p_kind='material_quantity' THEN
            cls:=3; appr:=ARRAY['engineering'];
            old:=jsonb_build_object('quantity',m.quantity::text);
        ELSE
            cls:=4; appr:=ARRAY['engineering','quality'];
            old:=jsonb_build_object('material_version_id',m.material_version_id);
        END IF;
        elem:=m.element_code; unit:=m.unit;
    ELSIF p_kind='instruction' THEN
        IF p_category IS NOT NULL THEN RAISE EXCEPTION 'Een instructie heeft geen grenssoort' USING ERRCODE='22023'; END IF;
        SELECT i.value INTO ins FROM control_recipe_revision r CROSS JOIN LATERAL jsonb_array_elements(r.instructions) i
         WHERE r.id=p_rev AND i.value->>'code'=p_code;
        IF ins IS NULL OR NOT coalesce((ins->>'adjustable')::boolean,false) THEN
            RAISE EXCEPTION 'Klasse 2: het recept staat aanpassing van instructie % niet toe; structurele verbetering via MOC', p_code USING ERRCODE='23514';
        END IF;
        cls:=2; appr:='{}'; elem:=ins->>'element_code'; old:=jsonb_build_object('text',ins->>'text');
    ELSIF p_kind='execution_option' THEN
        IF p_category IS NOT NULL THEN RAISE EXCEPTION 'Een uitvoeringskeuze heeft geen grenssoort' USING ERRCODE='22023'; END IF;
        SELECT * INTO p FROM control_recipe_parameter WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM control_recipe_execution_option WHERE revision_id=p_rev AND parameter_code=p_code) THEN
            RAISE EXCEPTION 'Klasse 1: het recept bevat geen vooraf goedgekeurde uitvoeringskeuzes voor %', p_code USING ERRCODE='23514';
        END IF;
        cls:=1; appr:='{}'; elem:=p.element_code; veld:=p.veld_id; unit:=p.unit;
        old:=coalesce((SELECT jsonb_object_agg(pl.category,jsonb_build_object('target_value',pl.target_value::text,'lower_value',pl.lower_value::text,
                'upper_value',pl.upper_value::text)) FROM control_recipe_parameter_limit pl
               WHERE pl.parameter_id=p.id AND pl.category IN ('target','operating_tolerance','process_limit')),'{}'::jsonb);
    ELSE
        RAISE EXCEPTION 'Dit onderdeel is niet via deze functie wijzigbaar' USING ERRCODE='23514';
    END IF;
    IF elem IS NOT NULL THEN SELECT * INTO s FROM control_recipe_step WHERE revision_id=p_rev AND element_code=elem; END IF;
    -- 0181: een instructie zonder processtap geldt als uitgevoerd zodra de batch een stap heeft.
    IF p_kind='instruction' AND s.processtap_id IS NULL THEN elem:=NULL; END IF;
    RETURN jsonb_build_object('revision_id',p_rev,'item_code',p_code,'class',cls,'approvals',to_jsonb(appr),'element_code',elem,'processtap_id',s.processtap_id,
        'processtap_code',s.processtap_code,'veld_id',veld,'unit',unit,'data_type',p.data_type,'old',old,
        'material_unit_id',m.measurement_unit_id,'material_unit',m.unit,'direction',m.direction);
END $$;
