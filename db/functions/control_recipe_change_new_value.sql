-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_change_new_value(p_kind text,p_target jsonb,p_new jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE k text; v numeric; out jsonb:='{}'; lo numeric; hi numeric; mv material_definition_version%ROWTYPE; opt control_recipe_execution_option%ROWTYPE;
BEGIN
    IF p_new IS NULL OR jsonb_typeof(p_new)<>'object' THEN RAISE EXCEPTION 'Nieuwe waarde ontbreekt' USING ERRCODE='22023'; END IF;
    IF p_kind='parameter_limit' THEN
        IF (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(p_new) x) IS DISTINCT FROM ARRAY['lower_value','target_value','upper_value'] THEN
            RAISE EXCEPTION 'Geef doelwaarde, ondergrens en bovengrens (leeg waar het recept er geen kent)' USING ERRCODE='22023';
        END IF;
        FOREACH k IN ARRAY ARRAY['target_value','lower_value','upper_value'] LOOP
            IF (p_target->'old'->>k IS NULL) <> (jsonb_typeof(p_new->k) IS DISTINCT FROM 'string') THEN
                RAISE EXCEPTION 'Welke grenzen er zijn, ligt vast in het recept; alleen de waarden kunnen wijzigen' USING ERRCODE='22023';
            END IF;
            IF jsonb_typeof(p_new->k)='string' THEN
                IF p_new->>k !~ '^[+-]?[0-9]{1,20}(\.[0-9]{1,6})?$' THEN
                    RAISE EXCEPTION 'Ongeldige waarde %: gebruik een getal met hoogstens 6 decimalen', p_new->>k USING ERRCODE='22023';
                END IF;
                v:=(p_new->>k)::numeric;
                IF p_target->>'data_type'='integer' AND v<>trunc(v) THEN
                    RAISE EXCEPTION 'Deze parameter is een geheel getal' USING ERRCODE='22023';
                END IF;
                out:=out||jsonb_build_object(k,v::text);
            ELSE
                out:=out||jsonb_build_object(k,NULL);
            END IF;
        END LOOP;
        lo:=(out->>'lower_value')::numeric; hi:=(out->>'upper_value')::numeric;
        IF lo IS NOT NULL AND hi IS NOT NULL AND lo>hi THEN
            RAISE EXCEPTION 'Ondergrens ligt boven de bovengrens' USING ERRCODE='22023';
        END IF;
    ELSIF p_kind='instruction' THEN
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x) IS DISTINCT FROM ARRAY['text'] OR jsonb_typeof(p_new->'text') IS DISTINCT FROM 'string'
           OR coalesce(char_length(btrim(p_new->>'text')),0) NOT BETWEEN 1 AND 10000 THEN
            RAISE EXCEPTION 'Geef de nieuwe instructietekst (1 tot 10000 tekens)' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('text',btrim(p_new->>'text'));
    ELSIF p_kind='execution_option' THEN
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x) IS DISTINCT FROM ARRAY['option_code'] OR jsonb_typeof(p_new->'option_code') IS DISTINCT FROM 'string' THEN
            RAISE EXCEPTION 'Kies een uitvoeringskeuze' USING ERRCODE='22023';
        END IF;
        SELECT * INTO opt FROM control_recipe_execution_option
         WHERE revision_id=(p_target->>'revision_id')::uuid AND parameter_code=p_target->>'item_code' AND code=p_new->>'option_code';
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende uitvoeringskeuze % voor %', p_new->>'option_code', p_target->>'item_code' USING ERRCODE='23503'; END IF;
        out:=jsonb_build_object('option_code',opt.code,'option_name',opt.name,
            'limits',(SELECT jsonb_object_agg(x->>'category',x-'category'-'scaling') FROM jsonb_array_elements(opt.limits) x));
    ELSIF p_kind='material_quantity' THEN
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['quantity'] OR jsonb_typeof(p_new->'quantity')<>'string'
           OR p_new->>'quantity' !~ '^[0-9]{1,20}(\.[0-9]{1,6})?$' OR (p_new->>'quantity')::numeric<=0 THEN
            RAISE EXCEPTION 'Geef een positieve hoeveelheid met hoogstens 6 decimalen, in de eenheid van het recept' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('quantity',((p_new->>'quantity')::numeric)::text);
    ELSE
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['material_version_id'] OR jsonb_typeof(p_new->'material_version_id')<>'string'
           OR p_new->>'material_version_id' !~ '^[0-9a-fA-F-]{36}$' THEN
            RAISE EXCEPTION 'Kies de vervangende materiaalversie' USING ERRCODE='22023';
        END IF;
        SELECT * INTO mv FROM material_definition_version WHERE id=(p_new->>'material_version_id')::uuid;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503'; END IF;
        IF mv.measurement_unit_id IS DISTINCT FROM (p_target->>'material_unit_id')::uuid OR mv.unit IS DISTINCT FROM p_target->>'material_unit' THEN
            RAISE EXCEPTION 'Vervangend materiaal moet dezelfde eenheid hebben (%)', p_target->>'material_unit' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('material_version_id',mv.id);
    END IF;
    IF (p_kind='parameter_limit' AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['target_value','lower_value','upper_value']) x
            WHERE (out->>x)::numeric IS DISTINCT FROM (p_target->'old'->>x)::numeric))
       OR (p_kind='material_quantity' AND (out->>'quantity')::numeric=(p_target->'old'->>'quantity')::numeric)
       OR (p_kind='material_substitution' AND out=p_target->'old')
       OR (p_kind='instruction' AND out->>'text'=p_target->'old'->>'text')
       OR (p_kind='execution_option' AND NOT EXISTS (SELECT 1 FROM jsonb_each(out->'limits') c CROSS JOIN unnest(ARRAY['target_value','lower_value','upper_value']) f
            WHERE (c.value->>f)::numeric IS DISTINCT FROM (p_target->'old'->c.key->>f)::numeric)) THEN
        RAISE EXCEPTION 'De nieuwe waarde is gelijk aan de huidige' USING ERRCODE='22023';
    END IF;
    RETURN out;
END $$;
