-- Migratie 0182: gecontroleerde receptberekeningen bij de werkvrijgave (#142, D106/D127).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §18 en §18.1. Complexe schaalregels (getypeerde
-- invoer, postfixformule grammatica v1) worden bij de afleiding van de Control Recipe exact berekend:
-- bronwaarde → vastgelegde conversieversie → samenhangende SI-eenheid (versiegebonden SI-factor per
-- eenheid) → formule → uitvoereenheid → half weg van nul op 6 decimalen. Nieuwe invoersoort
-- materiaaleigenschap (dichtheid of molmassa per materiaalversie, R2). Middeleigenschap van het enige
-- toegewezen middel met die eigenschap (R1). Doelwaarde van een andere parameter in dezelfde afleiding
-- zonder kring (R4). Alleen bij de werkvrijgave; volledig vastgelegd; nooit herberekenen (R5).
-- Receptvrijgave alleen voor volledige regels (R6). Geen scripts of procesbesturing (R7).
SET search_path = fabriek, public;

-- SI-factor per eenheid: waarde in de samenhangende SI-eenheid = waarde × teller / noemer.
-- Complexe formules kennen alleen ratio-grootheden (0113), dus zonder verschuiving.
CREATE TABLE measurement_unit_coherent_factor (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    revision integer NOT NULL CHECK (revision > 0),
    factor_numerator numeric NOT NULL CHECK (factor_numerator > 0 AND factor_numerator < 'Infinity'),
    factor_denominator numeric NOT NULL CHECK (factor_denominator > 0 AND factor_denominator < 'Infinity'),
    source_reference text NOT NULL CHECK (source_reference ~ '[^[:space:]]' AND length(source_reference) <= 500),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (unit_id, revision)
);
COMMENT ON TABLE measurement_unit_coherent_factor IS 'Versiegebonden schaal van een eenheid ten opzichte van de samenhangende SI-eenheid van haar dimensie (#142).';

-- Dichtheid en molmassa per materiaalversie (R2), met eenheid van de juiste dimensie en condities.
CREATE TABLE material_property_value (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    material_version_id uuid NOT NULL REFERENCES material_definition_version(id),
    property_kind text NOT NULL CHECK (property_kind IN ('density','molar_mass')),
    revision integer NOT NULL CHECK (revision > 0),
    value numeric NOT NULL CHECK (value > 0 AND value < 'Infinity'),
    unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    conditions text NOT NULL CHECK (conditions ~ '[^[:space:]]' AND length(conditions) <= 500),
    source_reference text NOT NULL CHECK (source_reference ~ '[^[:space:]]' AND length(source_reference) <= 500),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (material_version_id, property_kind, revision)
);
COMMENT ON TABLE material_property_value IS 'Versiegebonden dichtheid of molmassa van een materiaalversie, met condities en bron (#142, D127/R2).';

CREATE FUNCTION material_property_unit_ok(p_kind text,p_unit uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT k.value_semantics='ratio' AND ARRAY[d.length_exp,d.mass_exp,d.time_exp,d.current_exp,d.temperature_exp,d.amount_exp,d.luminous_exp]::integer[]
              = CASE p_kind WHEN 'density' THEN ARRAY[-3,1,0,0,0,0,0] WHEN 'molar_mass' THEN ARRAY[0,1,0,0,0,-1,0] END
      FROM measurement_unit u JOIN quantity_kind k ON k.id=u.quantity_kind_id JOIN quantity_dimension d ON d.id=k.dimension_id WHERE u.id=p_unit),false)
$$;

CREATE FUNCTION material_property_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT material_property_unit_ok(NEW.property_kind,NEW.unit_id) THEN
        RAISE EXCEPTION 'Eenheid past niet bij % (dichtheid: massa per volume, molmassa: massa per stofhoeveelheid)',
            CASE NEW.property_kind WHEN 'density' THEN 'dichtheid' ELSE 'molmassa' END USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER material_property_value_guard BEFORE INSERT ON material_property_value FOR EACH ROW EXECUTE FUNCTION material_property_guard();
CREATE TRIGGER material_property_value_immutable BEFORE UPDATE OR DELETE ON material_property_value FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER material_property_value_audit AFTER INSERT ON material_property_value FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER measurement_unit_coherent_factor_immutable BEFORE UPDATE OR DELETE ON measurement_unit_coherent_factor FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER measurement_unit_coherent_factor_audit AFTER INSERT ON measurement_unit_coherent_factor FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Beheer (bestaande materiaal- en catalogusbevoegdheid); nieuwe revisie op exact de verwachte vorige.
CREATE FUNCTION unit_catalog_set_coherent_factor(p_unit uuid,p_expected integer,p_numerator numeric,p_denominator numeric,p_source text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cur integer; target uuid;
BEGIN
    actor:=material_manage_actor();
    PERFORM 1 FROM measurement_unit WHERE id=p_unit FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende eenheid' USING ERRCODE='23503'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('measurement_unit_coherent_factor:'||p_unit::text,0));
    SELECT coalesce(max(revision),0) INTO cur FROM measurement_unit_coherent_factor WHERE unit_id=p_unit;
    IF p_expected IS DISTINCT FROM cur THEN RAISE EXCEPTION 'SI-factor is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    INSERT INTO measurement_unit_coherent_factor(unit_id,revision,factor_numerator,factor_denominator,source_reference,created_by)
    VALUES (p_unit,cur+1,p_numerator,p_denominator,btrim(p_source),actor) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'revision',cur+1);
END $$;

CREATE FUNCTION unit_catalog_coherent_factors() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'unit_id',f.unit_id,'unit_code',u.code,'symbol',u.symbol,'revision',f.revision,
        'factor_numerator',f.factor_numerator::text,'factor_denominator',f.factor_denominator::text,'source_reference',f.source_reference,
        'created_by',g.gebruikersnaam,'created_at',f.created_at) ORDER BY u.code,f.revision)
      FROM measurement_unit_coherent_factor f JOIN measurement_unit u ON u.id=f.unit_id JOIN gebruiker g ON g.id=f.created_by),'[]'::jsonb);
END $$;

CREATE FUNCTION material_property_append(p_version uuid,p_kind text,p_expected integer,p_value numeric,p_unit uuid,p_conditions text,p_source text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cur integer; target uuid;
BEGIN
    actor:=material_manage_actor();
    PERFORM 1 FROM material_definition_version WHERE id=p_version FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('material_property_value:'||p_version::text||':'||coalesce(p_kind,''),0));
    SELECT coalesce(max(revision),0) INTO cur FROM material_property_value WHERE material_version_id=p_version AND property_kind=p_kind;
    IF p_expected IS DISTINCT FROM cur THEN RAISE EXCEPTION 'Materiaaleigenschap is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    INSERT INTO material_property_value(material_version_id,property_kind,revision,value,unit_id,conditions,source_reference,created_by)
    VALUES (p_version,p_kind,cur+1,p_value,p_unit,btrim(p_conditions),btrim(p_source),actor) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'revision',cur+1);
END $$;

CREATE FUNCTION material_property_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'material_version_id',p.material_version_id,'material_code',d.code,
        'material_revision',v.revision,'property_kind',p.property_kind,'revision',p.revision,'value',p.value::text,'unit_id',p.unit_id,'symbol',u.symbol,
        'conditions',p.conditions,'source_reference',p.source_reference,'created_by',g.gebruikersnaam,'created_at',p.created_at)
        ORDER BY d.code,v.revision,p.property_kind,p.revision)
      FROM material_property_value p JOIN material_definition_version v ON v.id=p.material_version_id JOIN material_definition d ON d.id=v.material_definition_id
      JOIN measurement_unit u ON u.id=p.unit_id JOIN gebruiker g ON g.id=p.created_by),'[]'::jsonb);
END $$;

-- Nieuwe invoersoort: materiaaleigenschap van een materiaalvereiste van dezelfde receptrevisie (expand).
ALTER TABLE recipe_scaling_input ADD COLUMN material_requirement_id uuid, ADD COLUMN material_property_kind text
    CHECK (material_property_kind IS NULL OR material_property_kind IN ('density','molar_mass'));
ALTER TABLE recipe_scaling_input ADD CONSTRAINT recipe_scaling_input_material_fk
    FOREIGN KEY (recipe_version_id,material_requirement_id) REFERENCES recipe_material_requirement(recipe_version_id,id);
ALTER TABLE recipe_scaling_input DROP CONSTRAINT recipe_scaling_input_source_kind_check;
ALTER TABLE recipe_scaling_input ADD CONSTRAINT recipe_scaling_input_source_kind_check
    CHECK (source_kind IN ('batch_quantity','parameter','equipment_property','constant','material_property'));
ALTER TABLE recipe_scaling_input DROP CONSTRAINT recipe_scaling_input_check;
ALTER TABLE recipe_scaling_input ADD CONSTRAINT recipe_scaling_input_check CHECK (
   (source_kind='batch_quantity' AND parameter_id IS NULL AND equipment_property IS NULL AND constant_value IS NULL)
   OR (source_kind='parameter' AND parameter_id IS NOT NULL AND equipment_property IS NULL AND constant_value IS NULL)
   OR (source_kind='equipment_property' AND parameter_id IS NULL AND equipment_property IS NOT NULL AND equipment_property ~ '[^[:space:]]' AND constant_value IS NULL)
   OR (source_kind='constant' AND parameter_id IS NULL AND equipment_property IS NULL AND constant_value IS NOT NULL)
   OR (source_kind='material_property' AND parameter_id IS NULL AND equipment_property IS NULL AND constant_value IS NULL));
ALTER TABLE recipe_scaling_input ADD CONSTRAINT recipe_scaling_input_material_check CHECK (
   (source_kind='material_property') = (material_requirement_id IS NOT NULL) AND (material_requirement_id IS NULL) = (material_property_kind IS NULL)
   AND (source_kind<>'material_property' OR conversion_version_id IS NULL));

CREATE FUNCTION recipe_scaling_material_input_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.source_kind='material_property' AND NOT material_property_unit_ok(NEW.material_property_kind,NEW.unit_id) THEN
        RAISE EXCEPTION 'Eenheid van de invoer past niet bij de materiaaleigenschap' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER recipe_scaling_input_material_guard BEFORE INSERT OR UPDATE ON recipe_scaling_input
    FOR EACH ROW EXECUTE FUNCTION recipe_scaling_material_input_guard();

CREATE FUNCTION recipe_save_scaling_input_material(p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,
    p_material_requirement_id uuid,p_property_kind text,p_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,unit_id,material_requirement_id,material_property_kind)
        VALUES (p_version,p_rule_id,p_code,'material_property',p_unit_id,p_material_requirement_id,p_property_kind) RETURNING id INTO target;
    ELSE
        UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind='material_property',parameter_id=NULL,equipment_property=NULL,
            equipment_property_definition_id=NULL,constant_value=NULL,conversion_version_id=NULL,unit_id=p_unit_id,
            material_requirement_id=p_material_requirement_id,material_property_kind=p_property_kind
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Statische volledigheid van een regel (R6); NULL = uitvoerbaar in de pilot.
CREATE FUNCTION recipe_scaling_rule_problem(p_version uuid,p_rule uuid) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE e recipe_scaling_expression%ROWTYPE; t jsonb; prev jsonb; x record; n integer:=0;
BEGIN
    SELECT * INTO e FROM recipe_scaling_expression WHERE recipe_version_id=p_version AND rule_id=p_rule;
    IF NOT FOUND THEN RETURN 'formule ontbreekt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=p_version AND rule_id=p_rule) THEN RETURN 'uitvoerkoppeling ontbreekt'; END IF;
    IF EXISTS (SELECT 1 FROM recipe_scaling_binding b JOIN recipe_parameter_limit l ON l.id=b.parameter_limit_id
                WHERE b.recipe_version_id=p_version AND b.rule_id=p_rule AND l.category<>'target') THEN
        RETURN 'gekoppeld aan een grens met onder- en bovengrens; alleen een doelwaarde of geplande hoeveelheid kan worden berekend';
    END IF;
    FOR x IN SELECT i.* FROM recipe_scaling_input i WHERE i.recipe_version_id=p_version AND i.rule_id=p_rule LOOP
        IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(e.tokens) k WHERE k.value->>'op'='input' AND k.value->>'id'=x.id::text) THEN
            RETURN 'invoer '||x.code||' wordt niet gebruikt';
        END IF;
        IF x.source_kind='equipment_property' AND x.equipment_property_definition_id IS NULL THEN
            RETURN 'middeleigenschap '||x.code||' is niet gekoppeld aan de catalogus';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM measurement_unit_coherent_factor WHERE unit_id=x.unit_id) THEN
            RETURN 'eenheid van invoer '||x.code||' heeft geen SI-factor';
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM measurement_unit_coherent_factor f JOIN recipe_scaling_rule r ON r.output_unit_id=f.unit_id WHERE r.id=p_rule) THEN
        RETURN 'uitvoereenheid heeft geen SI-factor';
    END IF;
    FOR t IN SELECT value FROM jsonb_array_elements(e.tokens) LOOP
        IF t->>'op'='power' AND (prev IS NULL OR prev->>'op'<>'input' OR NOT EXISTS (SELECT 1 FROM recipe_scaling_input i WHERE i.id=(prev->>'id')::uuid
                AND i.source_kind='constant' AND i.constant_value=trunc(i.constant_value) AND i.constant_value BETWEEN -10 AND 10)) THEN
            RETURN 'macht alleen met een constante, gehele exponent van -10 tot 10';
        END IF;
        prev:=t;
    END LOOP;
    RETURN NULL;
END $$;


-- Omrekening naar en van de samenhangende SI-eenheid met de laatste SI-factor; ontbreekt die, dan blokkade.
CREATE FUNCTION control_recipe_coherent_factor(p_unit uuid) RETURNS measurement_unit_coherent_factor
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE f measurement_unit_coherent_factor%ROWTYPE;
BEGIN
    SELECT * INTO f FROM measurement_unit_coherent_factor WHERE unit_id=p_unit AND created_at<=clock_timestamp() ORDER BY revision DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Eenheid % heeft geen SI-factor', (SELECT symbol FROM measurement_unit WHERE id=p_unit) USING ERRCODE='23514'; END IF;
    RETURN f;
END $$;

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

-- Alle regels van de receptrevisie in afhankelijkheidsvolgorde (R4); {"ok":false,"error":...} bij een blokkade.
CREATE FUNCTION control_recipe_rule_results(p_job uuid,p_planned numeric) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE ver uuid; f recipe_formula%ROWTYPE; pending uuid[]; rid uuid; progress boolean; targets jsonb:='{}'; results jsonb:='[]'; one jsonb; x jsonb;
BEGIN
    SELECT r.recipe_version_id INTO ver FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id WHERE j.id=p_job;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    pending:=ARRAY(SELECT id FROM recipe_scaling_rule WHERE recipe_version_id=ver ORDER BY code);
    WHILE cardinality(pending)>0 LOOP
        progress:=false;
        FOREACH rid IN ARRAY pending LOOP
            IF EXISTS (SELECT 1 FROM recipe_scaling_input i JOIN recipe_parameter_limit l ON l.recipe_version_id=ver AND l.parameter_id=i.parameter_id AND l.category='target'
                         JOIN recipe_scaling_binding b ON b.recipe_version_id=ver AND b.parameter_limit_id=l.id
                        WHERE i.recipe_version_id=ver AND i.rule_id=rid AND i.source_kind='parameter' AND NOT targets ? i.parameter_id::text) THEN
                CONTINUE;
            END IF;
            one:=control_recipe_rule_evaluate(p_job,ver,rid,p_planned,f.reference_quantity,f.reference_unit_id,targets);
            FOR x IN SELECT value FROM jsonb_array_elements(one) LOOP
                IF x->>'target_kind'='parameter_limit' THEN targets:=targets||jsonb_build_object(x->>'parameter_id',x->>'value'); END IF;
                results:=results||x;
            END LOOP;
            pending:=array_remove(pending,rid); progress:=true;
        END LOOP;
        IF NOT progress THEN RAISE EXCEPTION 'Kringafhankelijkheid tussen schaalregels' USING ERRCODE='23514'; END IF;
    END LOOP;
    RETURN jsonb_build_object('ok',true,'results',results);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('ok',false,'error',SQLERRM);
END $$;

-- Vastlegging per resultaat (R5); start- en wijzigingsrevisies nemen de herleiding over.
CREATE TABLE control_recipe_calculation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    rule_id uuid NOT NULL REFERENCES recipe_scaling_rule(id),
    rule_code text NOT NULL,
    target_kind text NOT NULL CHECK (target_kind IN ('parameter_limit','material_requirement')),
    target_code text NOT NULL,
    inputs jsonb NOT NULL CHECK (jsonb_typeof(inputs)='array'),
    si_result text NOT NULL,
    unrounded text NOT NULL,
    result text NOT NULL,
    output_unit text NOT NULL,
    rounding text NOT NULL DEFAULT 'round_half_away_from_zero_6' CHECK (rounding='round_half_away_from_zero_6'),
    UNIQUE (revision_id, rule_id, target_kind, target_code)
);
COMMENT ON TABLE control_recipe_calculation IS 'Herleiding van een berekende doelwaarde of hoeveelheid bij de werkvrijgave: regel, invoer, SI-tussenresultaat en afronding (#142, R5).';
CREATE TRIGGER control_recipe_calculation_immutable BEFORE UPDATE OR DELETE ON control_recipe_calculation
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION control_recipe_calculation_copy() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE prev uuid;
BEGIN
    IF NEW.baseline<>'release' THEN
        SELECT id INTO prev FROM control_recipe_revision WHERE control_recipe_id=NEW.control_recipe_id AND revision<NEW.revision ORDER BY revision DESC LIMIT 1;
        INSERT INTO control_recipe_calculation(revision_id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit,rounding)
        SELECT NEW.id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit,rounding FROM control_recipe_calculation WHERE revision_id=prev;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER control_recipe_revision_calculations AFTER INSERT ON control_recipe_revision
    FOR EACH ROW EXECUTE FUNCTION control_recipe_calculation_copy();

ALTER TABLE control_recipe_parameter_limit DROP CONSTRAINT control_recipe_parameter_limit_scaling_check;
ALTER TABLE control_recipe_parameter_limit ADD CONSTRAINT control_recipe_parameter_limit_scaling_check CHECK (scaling IN ('fixed','linear','rule'));
ALTER TABLE control_recipe_material DROP CONSTRAINT control_recipe_material_scaling_check;
ALTER TABLE control_recipe_material ADD CONSTRAINT control_recipe_material_scaling_check CHECK (scaling IN ('fixed','linear','rule'));

-- Leesprojectie voor planning: berekeningen per revisie (zelfde inzage als de Control Recipe).
CREATE FUNCTION control_recipe_calculations_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; w work_request%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT x.* INTO w FROM job_order j JOIN work_request x ON x.id=j.work_request_id WHERE j.id=p_job;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF w.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object('preview',CASE WHEN (SELECT status FROM job_order WHERE id=p_job) IN ('planned') AND EXISTS (
            SELECT 1 FROM recipe_scaling_rule s JOIN recipe_release rr ON rr.recipe_version_id=s.recipe_version_id JOIN job_order j ON j.recipe_release_id=rr.id WHERE j.id=p_job)
          THEN control_recipe_rule_results(p_job,(SELECT planned_quantity FROM job_order WHERE id=p_job)) END,
        'calculations',coalesce((SELECT jsonb_agg(jsonb_build_object('revision',r.revision,'rule_code',c.rule_code,'target_kind',c.target_kind,'target_code',c.target_code,
            'inputs',c.inputs,'si_result',c.si_result,'unrounded',c.unrounded,'result',c.result,'output_unit',c.output_unit,'rounding',c.rounding) ORDER BY r.revision,c.rule_code,c.target_code)
          FROM control_recipe cr JOIN control_recipe_revision r ON r.control_recipe_id=cr.id JOIN control_recipe_calculation c ON c.revision_id=r.id
         WHERE cr.job_order_id=p_job),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION material_property_unit_ok(text,uuid),material_property_guard(),unit_catalog_set_coherent_factor(uuid,integer,numeric,numeric,text),
    unit_catalog_coherent_factors(),material_property_append(uuid,text,integer,numeric,uuid,text,text),material_property_list(),
    recipe_scaling_material_input_guard(),recipe_save_scaling_input_material(uuid,integer,uuid,uuid,text,uuid,text,uuid),
    recipe_scaling_rule_problem(uuid,uuid),control_recipe_coherent_factor(uuid),
    control_recipe_rule_evaluate(uuid,uuid,uuid,numeric,numeric,uuid,jsonb),control_recipe_rule_results(uuid,numeric),
    control_recipe_calculation_copy(),control_recipe_calculations_read(uuid) FROM PUBLIC;
REVOKE ALL ON measurement_unit_coherent_factor,material_property_value,control_recipe_calculation FROM PUBLIC;

-- Vergelijking, momentopname, vrijgaveblokkades, werkvrijgave en afleiding.

CREATE OR REPLACE FUNCTION fabriek.recipe_comparison_rows(p_version uuid)
 RETURNS TABLE(area text, entity text, item_key text, content jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'header'::text,'master_recipe_version'::text,'header'::text,jsonb_build_object('name',v.name,'description',v.description)
 FROM master_recipe_version v WHERE v.id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_procedural_element'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parent_id']) || jsonb_build_object('parent_code',(SELECT code FROM recipe_procedural_element WHERE id=x.parent_id)) FROM recipe_procedural_element x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_dependency'::text,(jsonb_build_array((SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id))::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','predecessor_id','successor_id']) || jsonb_build_object('predecessor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),'successor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id)) FROM recipe_dependency x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_parameter x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter_limit'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.category)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_parameter_limit x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'formula'::text,'recipe_formula'::text,('reference')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_formula x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'materials'::text,'recipe_material_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','formula_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_material_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment'::text,'recipe_equipment_requirement'::text,(x.code)::text,((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'personnel'::text,'recipe_personnel_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_instruction x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'quality'::text,'recipe_specification_link'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_limit_id']) || jsonb_build_object('parameter_limit',(SELECT jsonb_build_array(p.code,l.category) FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id)) FROM recipe_specification_link x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_lot_rule'::text,('norm')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_lot_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_compatibility_rule'::text,(x.other_recipe_version_id::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_rule'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_scaling_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,(((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-(CASE WHEN x.material_requirement_id IS NULL THEN ARRAY['material_requirement_id','material_property_kind'] ELSE ARRAY[]::text[] END))-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_binding'::text,(CASE WHEN x.parameter_limit_id IS NOT NULL THEN jsonb_build_array('parameter',(SELECT p.code FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id),(SELECT category FROM recipe_parameter_limit WHERE id=x.parameter_limit_id))::text ELSE jsonb_build_array('material',(SELECT code FROM recipe_material_requirement WHERE id=x.material_requirement_id))::text END)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_limit_id','material_requirement_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id)) FROM recipe_scaling_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_expression'::text,((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','tokens']) || jsonb_build_object('tokens',(SELECT jsonb_agg(CASE WHEN t.value->>'op'='input' THEN jsonb_build_object('op','input','code',(SELECT i.code FROM recipe_scaling_input i WHERE i.id=(t.value->>'id')::uuid AND i.rule_id=x.rule_id)) ELSE t.value END ORDER BY t.ordinality) FROM jsonb_array_elements(x.tokens) WITH ORDINALITY t(value,ordinality))) FROM recipe_scaling_expression x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'execution'::text,'recipe_step_binding'::text,((SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id','processtap_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_step_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'execution'::text,'recipe_parameter_binding'::text,((SELECT code FROM recipe_parameter WHERE id=x.parameter_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id','veld_id','veld_processtap_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id),'processtap_code',(SELECT code FROM processtap WHERE id=x.veld_processtap_id)) FROM recipe_parameter_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction_adjustment'::text,((SELECT code FROM recipe_instruction WHERE id=x.instruction_id))::text,jsonb_build_object('instruction_code',(SELECT code FROM recipe_instruction WHERE id=x.instruction_id),'adjustable_after_start_by','shift_supervisor') FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_execution_option'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.code)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_execution_option x WHERE x.recipe_version_id=p_version
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_review_snapshot(p_version uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg(((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-(CASE WHEN x.material_requirement_id IS NULL THEN ARRAY['material_requirement_id','material_property_kind'] ELSE ARRAY[]::text[] END)) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) || (CASE WHEN EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_parameter_binding WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_step_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_step_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END)
 || (CASE WHEN EXISTS (SELECT 1 FROM recipe_instruction_adjustment WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_execution_option WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_instruction_adjustment',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_execution_option',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_execution_option x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END) FROM master_recipe_version v WHERE v.id=p_version
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_release_blockers(p_version uuid)
 RETURNS TABLE(code text, record_id uuid, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Schaalregel '||r.code||' niet uitvoerbaar: '||x.why
 FROM recipe_scaling_rule r CROSS JOIN LATERAL (SELECT recipe_scaling_rule_problem(p_version,r.id) AS why) x WHERE r.recipe_version_id=p_version AND x.why IS NOT NULL
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': de parameter wordt berekend met een schaalregel'
 FROM recipe_execution_option o WHERE o.recipe_version_id=p_version AND EXISTS (SELECT 1 FROM recipe_parameter_limit l JOIN recipe_scaling_binding b ON b.parameter_limit_id=l.id
   WHERE l.recipe_version_id=p_version AND l.parameter_id=o.parameter_id AND l.category IN ('target','operating_tolerance','process_limit'))
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Middelklasse vereist een expliciete cataloguskoppeling'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.equipment_class_id IS NULL
 UNION ALL
 SELECT 'equipment_capacity_unverified',e.id,'Capaciteit vereist een expliciete eigenschapsdefinitie met dezelfde cataloguseenheid'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.minimum_capacity IS NOT NULL AND e.capacity_property_definition_id IS NULL
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
 UNION ALL
 SELECT 'unbound_required_phase',e.id,'Verplichte receptfase '||e.code||' is niet gekoppeld aan een processtap'
 FROM recipe_procedural_element e WHERE e.recipe_version_id=p_version AND e.kind='phase' AND e.required
 AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=e.id)
 UNION ALL
 SELECT 'unbound_required_parameter',p.id,'Verplichte parameter '||p.code||' is niet gekoppeld aan een invoerveld'||CASE WHEN p.data_type NOT IN ('decimal','integer') THEN ' (datatype '||p.data_type||' niet ondersteund)' ELSE '' END
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.required
 AND NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b WHERE b.recipe_version_id=p_version AND b.parameter_id=p.id)
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND (s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam)
 UNION ALL
 SELECT 'binding_field_changed',b.id,'Invoerveld '||b.veld_code||' is gewijzigd of niet actief sinds het koppelen; koppel opnieuw'
 FROM recipe_parameter_binding b JOIN veld f ON f.id=b.veld_id
 WHERE b.recipe_version_id=p_version AND (NOT f.actief OR (f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen) IS DISTINCT FROM
   (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))
 UNION ALL
 SELECT 'binding_parameter_inconsistent',b.id,'Parameter '||p.code||' past niet meer bij invoerveld '||b.veld_code||' (datatype, eenheid of processtap)'
 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
 LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=b.recipe_version_id AND sb.procedural_element_id=p.procedural_element_id
 WHERE b.recipe_version_id=p_version AND (p.data_type NOT IN ('decimal','integer')
   OR nullif(btrim(coalesce(p.unit,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(b.veld_eenheid,'')),'')
   OR (p.procedural_element_id IS NOT NULL AND sb.processtap_id IS DISTINCT FROM b.veld_processtap_id)
   OR (p.procedural_element_id IS NULL AND NOT EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id AND x.processtap_id=b.veld_processtap_id)))
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': '||x.why
 FROM recipe_execution_option o CROSS JOIN LATERAL (SELECT recipe_execution_option_problem(o.recipe_version_id,o.parameter_id,o.target_value,o.tolerance_lower,o.tolerance_upper,o.process_lower,o.process_upper) AS why) x
 WHERE o.recipe_version_id=p_version AND x.why IS NOT NULL
$function$;

CREATE OR REPLACE FUNCTION control_recipe_blockers(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; b text[]:='{}';
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    IF NOT FOUND OR f.reference_quantity IS NULL OR f.reference_quantity<=0 OR f.reference_unit_id IS NULL THEN
        b:=array_append(b,'control_recipe_no_reference');
    ELSIF f.reference_unit_id IS DISTINCT FROM j.measurement_unit_id THEN
        b:=array_append(b,'control_recipe_unit_mismatch');
    END IF;
    -- 0182 (#142): alleen onvolledige regels zijn niet-ondersteund; volledige regels worden proef berekend.
    IF EXISTS (SELECT 1 FROM recipe_scaling_rule s WHERE s.recipe_version_id=ver AND recipe_scaling_rule_problem(ver,s.id) IS NOT NULL) THEN
        b:=array_append(b,'control_recipe_unsupported_scaling');
    ELSIF EXISTS (SELECT 1 FROM recipe_scaling_rule WHERE recipe_version_id=ver)
          AND NOT (control_recipe_rule_results(p_job,j.planned_quantity)->>'ok')::boolean THEN
        b:=array_append(b,'control_recipe_calculation_failed');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_blockers(ver) x WHERE x.code IN
        ('unbound_required_phase','unbound_required_parameter','binding_step_not_in_route','binding_step_changed','binding_field_changed','binding_parameter_inconsistent')) THEN
        b:=array_append(b,'control_recipe_binding_invalid');
    END IF;
    IF cardinality(b)=0 THEN
        BEGIN
            PERFORM control_recipe_scale(l.target_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.lower_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.upper_value,l.scaling,j.planned_quantity,f.reference_quantity)
              FROM recipe_parameter_limit l WHERE l.recipe_version_id=ver;
            IF EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=ver
                        AND control_recipe_scale(m.quantity,m.scaling,j.planned_quantity,f.reference_quantity)<=0) THEN
                b:=array_append(b,'control_recipe_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            b:=array_append(b,'control_recipe_calculation_failed');
        END;
    END IF;
    RETURN b;
END $$;

CREATE OR REPLACE FUNCTION control_recipe_derive(p_job uuid,p_dispatch uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; cr uuid; rev uuid; n integer; b text[]; res jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO d FROM job_dispatch WHERE id=p_dispatch AND job_order_id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende werkvrijgave voor deze job order' USING ERRCODE='23503'; END IF;
    b:=control_recipe_blockers(p_job);
    IF cardinality(b)>0 THEN
        RAISE EXCEPTION 'Control Recipe kan niet worden afgeleid: %', array_to_string(b,', ') USING ERRCODE='23514';
    END IF;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=d.recipe_release_id;
    res:=control_recipe_rule_results(p_job,d.planned_quantity);
    IF NOT (res->>'ok')::boolean THEN RAISE EXCEPTION 'Berekening mislukt: %', res->>'error' USING ERRCODE='23514'; END IF;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    SELECT id INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr IS NULL THEN
        INSERT INTO control_recipe(code,job_order_id,batch_id)
        SELECT 'CR-'||x.batchnummer,p_job,d.batch_id FROM batch x WHERE x.id=d.batch_id RETURNING id INTO cr;
    END IF;
    SELECT coalesce(max(revision),0)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=cr;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,
        planned_quantity,measurement_unit_id,reference_quantity,reference_unit_id,instructions,equipment,created_by)
    VALUES (cr,n,'release',p_dispatch,d.recipe_release_id,ver,d.planned_quantity,d.measurement_unit_id,f.reference_quantity,f.reference_unit_id,
        coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',e.code,'position',i.position,'text',i.instruction_text,
                  'confirmation_required',i.confirmation_required) ORDER BY e.code,i.position)
                  FROM recipe_instruction i JOIN recipe_procedural_element e ON e.id=i.procedural_element_id WHERE i.recipe_version_id=ver),'[]'::jsonb),
        coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',q.code,'equipment_class_code',q.equipment_class_code,'equipment_id',p.equipment_id,
                  'equipment_code',eq.code) ORDER BY q.code,eq.code)
                  FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
                  JOIN equipment eq ON eq.id=p.equipment_id WHERE p.job_order_id=p_job AND p.removed_at IS NULL),'[]'::jsonb),
        p_actor)
    RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,e.id,e.code,e.name,e.required,sb.processtap_id,sb.processtap_code,sb.processtap_naam
      FROM recipe_procedural_element e LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=ver AND sb.procedural_element_id=e.id
     WHERE e.recipe_version_id=ver AND e.kind='phase';
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,p.id,p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,e.code,pb.veld_id,pb.veld_code,pb.veld_processtap_id
      FROM recipe_parameter p LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
      LEFT JOIN recipe_parameter_binding pb ON pb.recipe_version_id=ver AND pb.parameter_id=p.id
     WHERE p.recipe_version_id=ver;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT cp.id,l.id,l.category,CASE WHEN q.rv IS NOT NULL THEN 'rule' ELSE l.scaling END,l.target_value,l.lower_value,l.upper_value,
           CASE WHEN q.rv IS NOT NULL THEN q.rv ELSE control_recipe_scale(l.target_value,l.scaling,d.planned_quantity,f.reference_quantity) END,
           control_recipe_scale(l.lower_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.upper_value,l.scaling,d.planned_quantity,f.reference_quantity)
      FROM recipe_parameter_limit l JOIN control_recipe_parameter cp ON cp.revision_id=rev AND cp.recipe_parameter_id=l.parameter_id
      LEFT JOIN LATERAL (SELECT (x->>'value')::numeric AS rv FROM jsonb_array_elements(res->'results') x WHERE x->>'parameter_limit_id'=l.id::text) q ON true
     WHERE l.recipe_version_id=ver;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,m.id,m.code,m.material_version_id,m.direction,CASE WHEN q.rv IS NOT NULL THEN 'rule' ELSE m.scaling END,m.quantity,
           CASE WHEN q.rv IS NOT NULL THEN q.rv ELSE control_recipe_scale(m.quantity,m.scaling,d.planned_quantity,f.reference_quantity) END,m.unit,m.measurement_unit_id,e.code
      FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id
      LEFT JOIN LATERAL (SELECT (x->>'value')::numeric AS rv FROM jsonb_array_elements(res->'results') x WHERE x->>'material_requirement_id'=m.id::text) q ON true
     WHERE m.recipe_version_id=ver;
    INSERT INTO control_recipe_calculation(revision_id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit)
    SELECT rev,(x->>'rule_id')::uuid,x->>'rule_code',x->>'target_kind',x->>'target_code',x->'inputs',x->>'si_result',x->>'unrounded',x->>'value',x->>'output_unit'
      FROM jsonb_array_elements(res->'results') x;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,q.id,e.code,q.qualification_code,q.qualification_description,q.required_count,
           coalesce((SELECT array_agg(pp.user_id ORDER BY pp.user_id) FROM job_order_personnel_plan pp
                      WHERE pp.job_order_id=p_job AND pp.recipe_personnel_requirement_id=q.id AND pp.removed_at IS NULL),'{}')
      FROM recipe_personnel_requirement q LEFT JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE q.recipe_version_id=ver;
    RETURN rev;
END $$;
