-- Migratie 0181: vooraf goedgekeurde uitvoeringskeuzes en aanpasbare instructies (#149, D125/D126, C7 klasse 1 en 2).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §17. Het masterrecept legt per revisie onder MOC vast
--   * welke instructies de Shift Supervisor na start mag aanpassen (recipe_instruction_adjustment, klasse 2) en
--   * welke vooraf goedgekeurde keuzes er per numerieke parameter zijn (recipe_execution_option, klasse 1):
--     volledige waarden voor doelwaarde, bedieningstolerantie en procesgrens in dezelfde vorm als het recept.
-- Beide in vergelijking, beoordelingsmomentopname (alleen als ze bestaan) en vrijgaveblokkades.
-- De Control Recipe legt bij de vrijgavebaseline aanpasbaarheid en keuzes (omgerekend) vast.
-- Klasse 1: uitvoerder met execution.start en de vereiste kwalificaties, vanaf de werkvrijgave tot de start van de
-- stap; klasse 2: Shift Supervisor met reden en wachtwoord bij een gestarte batch. Geen goedkeuring; beide
-- leveren direct een nieuwe revisie 'change'. De startbaseline neemt de laatste revisie sinds de actieve
-- vrijgave over. Een stapstart neemt een gedeeld slot op de Control Recipe (geen kruisende keuze en start).
SET search_path = fabriek, public;

ALTER TABLE recipe_instruction ADD CONSTRAINT recipe_instruction_version_id_key UNIQUE (recipe_version_id, id);

CREATE TABLE recipe_instruction_adjustment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    instruction_id uuid NOT NULL,
    UNIQUE (recipe_version_id, instruction_id),
    FOREIGN KEY (recipe_version_id, instruction_id) REFERENCES recipe_instruction(recipe_version_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE recipe_instruction_adjustment IS 'Niet-kritische instructie die de Shift Supervisor na start mag aanpassen (C7 klasse 2); zonder rij niet aanpasbaar.';

CREATE TABLE recipe_execution_option (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    parameter_id uuid NOT NULL,
    code text NOT NULL CHECK (code ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$'),
    name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 200),
    target_value numeric CHECK (target_value IS NULL OR (target_value > '-Infinity' AND target_value < 'Infinity')),
    tolerance_lower numeric CHECK (tolerance_lower IS NULL OR (tolerance_lower > '-Infinity' AND tolerance_lower < 'Infinity')),
    tolerance_upper numeric CHECK (tolerance_upper IS NULL OR (tolerance_upper > '-Infinity' AND tolerance_upper < 'Infinity')),
    process_lower numeric CHECK (process_lower IS NULL OR (process_lower > '-Infinity' AND process_lower < 'Infinity')),
    process_upper numeric CHECK (process_upper IS NULL OR (process_upper > '-Infinity' AND process_upper < 'Infinity')),
    UNIQUE (recipe_version_id, parameter_id, code),
    UNIQUE (recipe_version_id, id),
    FOREIGN KEY (recipe_version_id, parameter_id) REFERENCES recipe_parameter(recipe_version_id, id) ON DELETE CASCADE
);
COMMENT ON TABLE recipe_execution_option IS 'Vooraf goedgekeurde uitvoeringskeuze voor een numerieke parameter (C7 klasse 1): doelwaarde, bedieningstolerantie en procesgrens in de vorm van het recept.';

-- Toets van een keuze tegen de parameter en zijn grenzen; NULL = in orde. Ook gebruikt door de vrijgaveblokkade.
CREATE FUNCTION recipe_execution_option_problem(p_version uuid,p_parameter uuid,p_target numeric,p_tol_lo numeric,p_tol_hi numeric,
    p_proc_lo numeric,p_proc_hi numeric) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE p recipe_parameter%ROWTYPE; l recipe_parameter_limit%ROWTYPE; s recipe_parameter_limit%ROWTYPE; r record; n integer:=0;
BEGIN
    SELECT * INTO p FROM recipe_parameter WHERE recipe_version_id=p_version AND id=p_parameter;
    IF NOT FOUND THEN RETURN 'onbekende parameter in deze receptversie'; END IF;
    IF p.data_type NOT IN ('decimal','integer') THEN RETURN 'parameter '||p.code||' is niet numeriek'; END IF;
    IF p.procedural_element_id IS NULL OR NOT EXISTS (SELECT 1 FROM recipe_step_binding b
            WHERE b.recipe_version_id=p_version AND b.procedural_element_id=p.procedural_element_id) THEN
        RETURN 'parameter '||p.code||' hoort bij geen receptfase die aan een processtap gekoppeld is';
    END IF;
    SELECT * INTO l FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category='target';
    IF FOUND THEN
        IF l.target_value IS NULL OR l.lower_value IS NOT NULL OR l.upper_value IS NOT NULL THEN
            RETURN 'de doelwaarde van '||p.code||' heeft een vorm die een keuze niet ondersteunt';
        END IF;
        IF p_target IS NULL THEN RETURN 'geef een doelwaarde (het recept kent er een)'; END IF;
        n:=n+1;
    ELSIF p_target IS NOT NULL THEN
        RETURN 'parameter '||p.code||' heeft geen doelwaarde';
    END IF;
    FOR r IN SELECT * FROM (VALUES ('operating_tolerance','bedieningstolerantie',p_tol_lo,p_tol_hi),('process_limit','procesgrens',p_proc_lo,p_proc_hi)) x(c,label,lo,hi) LOOP
        SELECT * INTO l FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category=r.c;
        IF FOUND THEN
            IF l.target_value IS NOT NULL OR (l.lower_value IS NULL AND l.upper_value IS NULL) THEN
                RETURN 'de '||r.label||' van '||p.code||' heeft een vorm die een keuze niet ondersteunt';
            END IF;
            IF (l.lower_value IS NULL) <> (r.lo IS NULL) OR (l.upper_value IS NULL) <> (r.hi IS NULL) THEN
                RETURN 'de '||r.label||' van de keuze heeft niet dezelfde grenzen als het recept (onder- en/of bovengrens)';
            END IF;
            IF r.lo IS NOT NULL AND r.hi IS NOT NULL AND r.lo>r.hi THEN RETURN 'ondergrens boven bovengrens ('||r.label||')'; END IF;
            IF p_target IS NOT NULL AND (p_target<r.lo OR p_target>r.hi) THEN RETURN 'doelwaarde buiten de '||r.label||' van de keuze'; END IF;
            n:=n+1;
        ELSIF r.lo IS NOT NULL OR r.hi IS NOT NULL THEN
            RETURN 'parameter '||p.code||' heeft geen '||r.label;
        END IF;
    END LOOP;
    IF n=0 THEN RETURN 'parameter '||p.code||' heeft geen doelwaarde, bedieningstolerantie of procesgrens'; END IF;
    IF p.data_type='integer' AND EXISTS (SELECT 1 FROM unnest(ARRAY[p_target,p_tol_lo,p_tol_hi,p_proc_lo,p_proc_hi]) v WHERE v IS NOT NULL AND v<>trunc(v)) THEN
        RETURN 'parameter '||p.code||' is een geheel getal';
    END IF;
    SELECT * INTO s FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category='specification_limit';
    IF FOUND AND EXISTS (SELECT 1 FROM unnest(ARRAY[p_target,p_tol_lo,p_tol_hi,p_proc_lo,p_proc_hi]) v
                          WHERE v IS NOT NULL AND (v<s.lower_value OR v>s.upper_value)) THEN
        RETURN 'waarde buiten de specificatiegrens van '||p.code;
    END IF;
    RETURN NULL;
END $$;

CREATE FUNCTION recipe_execution_option_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE why text;
BEGIN
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    IF TG_OP='UPDATE' AND NEW.id IS DISTINCT FROM OLD.id THEN RAISE EXCEPTION 'Identiteit van een uitvoeringskeuze is onveranderlijk' USING ERRCODE='55000'; END IF;
    NEW.name:=btrim(NEW.name);
    why:=recipe_execution_option_problem(NEW.recipe_version_id,NEW.parameter_id,NEW.target_value,NEW.tolerance_lower,NEW.tolerance_upper,NEW.process_lower,NEW.process_upper);
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Uitvoeringskeuze %: %', NEW.code, why USING ERRCODE='23514'; END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION recipe_instruction_adjustment_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    IF TG_OP='UPDATE' THEN RAISE EXCEPTION 'Een markering wordt gezet of weggehaald, niet gewijzigd' USING ERRCODE='55000'; END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_instruction i JOIN recipe_procedural_element e ON e.id=i.procedural_element_id
                    WHERE i.recipe_version_id=NEW.recipe_version_id AND i.id=NEW.instruction_id AND e.kind='phase') THEN
        RAISE EXCEPTION 'Alleen een instructie bij een receptfase kan aanpasbaar zijn' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER recipe_instruction_adjustment_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_instruction_adjustment
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_instruction_adjustment_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_instruction_adjustment
    FOR EACH ROW EXECUTE FUNCTION recipe_instruction_adjustment_guard();
CREATE TRIGGER recipe_instruction_adjustment_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_instruction_adjustment
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_execution_option_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_execution_option
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_execution_option_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_execution_option
    FOR EACH ROW EXECUTE FUNCTION recipe_execution_option_guard();
CREATE TRIGGER recipe_execution_option_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_execution_option
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Persoonlijk conceptbeheer (zelfde slot en wijzigingsteller als overige receptinhoud).
CREATE FUNCTION recipe_execution_options_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'adjustable_instruction_ids',COALESCE((SELECT jsonb_agg(a.instruction_id ORDER BY a.instruction_id) FROM recipe_instruction_adjustment a WHERE a.recipe_version_id=v.id),'[]'::jsonb),
        'options',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',o.id,'parameter_id',o.parameter_id,'parameter_code',p.code,'code',o.code,'name',o.name,
              'target_value',o.target_value::text,'tolerance_lower',o.tolerance_lower::text,'tolerance_upper',o.tolerance_upper::text,
              'process_lower',o.process_lower::text,'process_upper',o.process_upper::text) ORDER BY p.code,o.code)
            FROM recipe_execution_option o JOIN recipe_parameter p ON p.id=o.parameter_id WHERE o.recipe_version_id=v.id),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $$;

CREATE FUNCTION recipe_set_instruction_adjustable(p_version uuid,p_expected integer,p_instruction uuid,p_adjustable boolean) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; n integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_adjustable IS NULL OR NOT EXISTS (SELECT 1 FROM recipe_instruction WHERE recipe_version_id=p_version AND id=p_instruction) THEN
        RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503';
    END IF;
    IF p_adjustable THEN
        INSERT INTO recipe_instruction_adjustment(recipe_version_id,instruction_id) VALUES (p_version,p_instruction) ON CONFLICT DO NOTHING;
    ELSE
        DELETE FROM recipe_instruction_adjustment WHERE recipe_version_id=p_version AND instruction_id=p_instruction;
    END IF;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n=0 THEN RETURN current_no; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

-- Exacte decimale tekst (zoals de overige receptinhoud op de HTTP-grens); leeg = geen waarde.
CREATE FUNCTION recipe_execution_option_number(p_values jsonb,p_key text) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_values->p_key IS NULL OR jsonb_typeof(p_values->p_key)='null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(p_values->p_key)<>'string' OR p_values->>p_key !~ '^[+-]?[0-9]{1,20}(\.[0-9]{1,6})?$' THEN
        RAISE EXCEPTION 'Ongeldige waarde voor %: gebruik een getal met hoogstens 6 decimalen', p_key USING ERRCODE='22023';
    END IF;
    RETURN (p_values->>p_key)::numeric;
END $$;

CREATE FUNCTION recipe_save_execution_option(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_code text,p_name text,p_values jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; v jsonb:=coalesce(p_values,'{}'::jsonb);
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF jsonb_typeof(v)<>'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(v) k
            WHERE k NOT IN ('target_value','tolerance_lower','tolerance_upper','process_lower','process_upper')) THEN
        RAISE EXCEPTION 'Onbekende waarden voor een uitvoeringskeuze' USING ERRCODE='22023';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO recipe_execution_option(recipe_version_id,parameter_id,code,name,target_value,tolerance_lower,tolerance_upper,process_lower,process_upper)
        VALUES (p_version,p_parameter_id,btrim(p_code),p_name,recipe_execution_option_number(v,'target_value'),recipe_execution_option_number(v,'tolerance_lower'),
            recipe_execution_option_number(v,'tolerance_upper'),recipe_execution_option_number(v,'process_lower'),recipe_execution_option_number(v,'process_upper'))
        RETURNING id INTO target;
    ELSE
        UPDATE recipe_execution_option SET parameter_id=p_parameter_id,code=btrim(p_code),name=p_name,target_value=recipe_execution_option_number(v,'target_value'),
            tolerance_lower=recipe_execution_option_number(v,'tolerance_lower'),tolerance_upper=recipe_execution_option_number(v,'tolerance_upper'),
            process_lower=recipe_execution_option_number(v,'process_lower'),process_upper=recipe_execution_option_number(v,'process_upper')
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_execution_option(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    DELETE FROM recipe_execution_option WHERE recipe_version_id=p_version AND id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_execution_option_problem(uuid,uuid,numeric,numeric,numeric,numeric,numeric),recipe_execution_option_guard(),
    recipe_instruction_adjustment_guard(),recipe_execution_options_list(uuid),recipe_set_instruction_adjustable(uuid,integer,uuid,boolean),
    recipe_execution_option_number(jsonb,text),recipe_save_execution_option(uuid,integer,uuid,uuid,text,text,jsonb),
    recipe_delete_execution_option(uuid,integer,uuid) FROM PUBLIC;

-- Vergelijking, momentopname en vrijgaveblokkade (revisies zonder deze inhoud: exact dezelfde momentopname).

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
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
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
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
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
 SELECT 'complex_scaling_unproven',r.id,'Complexe schaalregel nog niet aantoonbaar uitvoerbaar; geen fixed/linear fallback'
 FROM recipe_scaling_rule r WHERE r.recipe_version_id=p_version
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


-- Control Recipe: keuzes en aanpasbaarheid zoals bij de vrijgavebaseline; start- en wijzigingsrevisies nemen ze over.
CREATE TABLE control_recipe_execution_option (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_execution_option_id uuid NOT NULL REFERENCES recipe_execution_option(id),
    parameter_code text NOT NULL,
    element_code text,
    code text NOT NULL,
    name text NOT NULL,
    limits jsonb NOT NULL CHECK (jsonb_typeof(limits)='array' AND jsonb_array_length(limits)>0),
    UNIQUE (revision_id, parameter_code, code)
);
COMMENT ON TABLE control_recipe_execution_option IS 'Vooraf goedgekeurde uitvoeringskeuze zoals toegepast: bron- en omgerekende waarden per grenssoort (exacte decimalen als tekst).';
CREATE TRIGGER control_recipe_execution_option_immutable BEFORE UPDATE OR DELETE ON control_recipe_execution_option
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION control_recipe_instruction_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.baseline='release' THEN
        NEW.instructions:=coalesce((SELECT jsonb_agg(i.value||jsonb_build_object('adjustable',EXISTS (
                SELECT 1 FROM recipe_instruction_adjustment a JOIN recipe_instruction ri ON ri.id=a.instruction_id
                 WHERE a.recipe_version_id=NEW.recipe_version_id AND ri.code=i.value->>'code')) ORDER BY i.n)
            FROM jsonb_array_elements(NEW.instructions) WITH ORDINALITY i(value,n)),'[]'::jsonb);
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER control_recipe_revision_instructions BEFORE INSERT ON control_recipe_revision
    FOR EACH ROW EXECUTE FUNCTION control_recipe_instruction_capture();

CREATE FUNCTION control_recipe_option_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE prev uuid;
BEGIN
    IF NEW.baseline='release' THEN
        INSERT INTO control_recipe_execution_option(revision_id,recipe_execution_option_id,parameter_code,element_code,code,name,limits)
        SELECT NEW.id,o.id,p.code,e.code,o.code,o.name,
            (SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                    'source_target',x.t::text,'source_lower',x.lo::text,'source_upper',x.hi::text,
                    'target_value',control_recipe_scale(x.t,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text,
                    'lower_value',control_recipe_scale(x.lo,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text,
                    'upper_value',control_recipe_scale(x.hi,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text) ORDER BY l.category)
               FROM recipe_parameter_limit l
               CROSS JOIN LATERAL (SELECT CASE WHEN l.category='target' THEN o.target_value END AS t,
                    CASE l.category WHEN 'operating_tolerance' THEN o.tolerance_lower WHEN 'process_limit' THEN o.process_lower END AS lo,
                    CASE l.category WHEN 'operating_tolerance' THEN o.tolerance_upper WHEN 'process_limit' THEN o.process_upper END AS hi) x
              WHERE l.recipe_version_id=o.recipe_version_id AND l.parameter_id=o.parameter_id AND l.category IN ('target','operating_tolerance','process_limit'))
          FROM recipe_execution_option o JOIN recipe_parameter p ON p.id=o.parameter_id
          LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
         WHERE o.recipe_version_id=NEW.recipe_version_id;
    ELSE
        SELECT id INTO prev FROM control_recipe_revision WHERE control_recipe_id=NEW.control_recipe_id AND revision<NEW.revision ORDER BY revision DESC LIMIT 1;
        INSERT INTO control_recipe_execution_option(revision_id,recipe_execution_option_id,parameter_code,element_code,code,name,limits)
        SELECT NEW.id,recipe_execution_option_id,parameter_code,element_code,code,name,limits FROM control_recipe_execution_option WHERE revision_id=prev;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER control_recipe_revision_options AFTER INSERT ON control_recipe_revision
    FOR EACH ROW EXECUTE FUNCTION control_recipe_option_capture();

-- Aanvraagtabel uitgebreid (expand): klasse 1 en 2 zonder goedkeuring, alleen voor hun eigen soort onderdeel.
ALTER TABLE control_recipe_change DROP CONSTRAINT control_recipe_change_change_class_check;
ALTER TABLE control_recipe_change ADD CONSTRAINT control_recipe_change_change_class_check CHECK (change_class IN (1,2,3,4));
ALTER TABLE control_recipe_change DROP CONSTRAINT control_recipe_change_item_kind_check;
ALTER TABLE control_recipe_change ADD CONSTRAINT control_recipe_change_item_kind_check
    CHECK (item_kind IN ('parameter_limit','material_quantity','material_substitution','instruction','execution_option'));
ALTER TABLE control_recipe_change DROP CONSTRAINT control_recipe_change_required_approvals_check;
ALTER TABLE control_recipe_change ADD CONSTRAINT control_recipe_change_required_approvals_check
    CHECK (cardinality(required_approvals) <= 2 AND required_approvals <@ ARRAY['engineering','quality']);
ALTER TABLE control_recipe_change ADD CONSTRAINT control_recipe_change_class_kind CHECK (
    (change_class = 1) = (item_kind = 'execution_option') AND (change_class = 2) = (item_kind = 'instruction')
    AND (change_class IN (1,2)) = (cardinality(required_approvals) = 0));

-- Kwalificatie van de uitvoerder voor de receptfase (en de hele batch) op het moment van de keuze; NULL = in orde.
CREATE FUNCTION control_recipe_option_qualification(p_rev uuid,p_element text,p_actor uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT 'Geen geldige kwalificatie '||q.qualification_description||' ('||q.qualification_code||') voor deze keuze'
      FROM control_recipe_personnel_requirement q
     WHERE q.revision_id=p_rev AND (q.element_code IS NULL OR q.element_code=p_element)
       AND NOT EXISTS (SELECT 1 FROM personnel_qualification pq WHERE pq.user_id=p_actor AND pq.qualification_code=q.qualification_code
             AND pq.valid_from<=clock_timestamp() AND (pq.valid_until IS NULL OR pq.valid_until>clock_timestamp())
             AND (pq.revoked_at IS NULL OR pq.revoked_at>clock_timestamp()))
     ORDER BY q.qualification_code LIMIT 1
$$;

-- Klasse 1: de uitvoerder kiest een vooraf goedgekeurde keuze, vóór de start van de stap. Direct actief, geen goedkeuring.
CREATE FUNCTION control_recipe_option_select(p_id uuid,p_batch uuid,p_parameter text,p_option text,p_remark text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prev control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE; j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb;
    fp text; ver uuid; why text; rv uuid; reason text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL OR p_parameter IS NULL OR p_option IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, batch, parameter en keuze vereist' USING ERRCODE='22023';
    END IF;
    IF char_length(coalesce(p_remark,''))>1000 THEN RAISE EXCEPTION 'Een opmerking heeft hoogstens 1000 tekens' USING ERRCODE='22023'; END IF;
    SELECT * INTO prev FROM control_recipe_change WHERE id=p_id;
    IF FOUND THEN
        IF prev.requested_by<>actor OR prev.batch_id<>p_batch OR prev.item_kind<>'execution_option' OR prev.item_code<>p_parameter
           OR prev.new_value->>'option_code' IS DISTINCT FROM p_option THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere wijziging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id,'change_status',prev.status,
            'revision',(SELECT revision FROM control_recipe_revision WHERE change_id=prev.id));
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.start',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch uit te voeren' USING ERRCODE='42501';
    END IF;
    IF j.status NOT IN ('dispatched','in_execution') THEN
        RAISE EXCEPTION 'Een uitvoeringskeuze kan alleen bij een vrijgegeven of gestarte batch' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested') THEN
        RAISE EXCEPTION 'Er loopt een wijzigingsaanvraag voor deze Control Recipe; kies na de afhandeling' USING ERRCODE='55000';
    END IF;
    rev:=control_recipe_current_revision(p_batch);
    t:=control_recipe_change_target(rev,'execution_option',p_parameter,NULL);
    IF control_recipe_change_executed(p_batch,t) THEN
        RAISE EXCEPTION 'De stap van % is al gestart of gemeten; een keuze maak je vóór de start', p_parameter USING ERRCODE='55000';
    END IF;
    nv:=control_recipe_change_new_value('execution_option',t,jsonb_build_object('option_code',p_option));
    why:=control_recipe_option_qualification(rev,t->>'element_code',actor);
    IF why IS NOT NULL THEN RAISE EXCEPTION '%', why USING ERRCODE='42501'; END IF;
    reason:='Uitvoeringskeuze '||(nv->>'option_name')||coalesce(': '||nullif(btrim(p_remark),''),'');
    SELECT recipe_version_id INTO ver FROM control_recipe_revision WHERE id=rev;
    fp:=encode(sha256(convert_to(jsonb_build_object('id',p_id,'base_revision_id',rev,'item_kind','execution_option','item_code',p_parameter,
        'change_class',1,'old_value',t->'old','new_value',nv,'unit',t->>'unit','reason',reason,'requested_by',actor)::text,'UTF8')),'hex');
    INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,recipe_version_id,change_class,item_kind,item_code,
        limit_category,element_code,processtap_id,processtap_code,unit,old_value,new_value,reason,required_approvals,fingerprint,requested_by)
    VALUES (p_id,cr.id,p_batch,j.id,rev,ver,1,'execution_option',p_parameter,NULL,t->>'element_code',(t->>'processtap_id')::uuid,t->>'processtap_code',
        t->>'unit',t->'old',nv,reason,'{}',fp,actor);
    rv:=control_recipe_change_apply(p_id,actor);
    UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=p_id;
    RETURN jsonb_build_object('status','activated','id',p_id,'revision',(SELECT revision FROM control_recipe_revision WHERE id=rv));
END $$;

-- Invoerscherm: batches die in deze stap nog moeten starten, met de keuzes van hun parameters in deze stap.
CREATE FUNCTION control_recipe_options_for_step(p_stap text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batch_id',c.batch_id,'batchnummer',b.batchnummer,'control_recipe_code',c.code,
            'revision',r.revision,'open_change',EXISTS (SELECT 1 FROM control_recipe_change x WHERE x.control_recipe_id=c.id AND x.status='requested'),
            'parameters',(SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'unit',p.unit,
                    'current',(SELECT jsonb_object_agg(l.category,jsonb_build_object('target_value',l.target_value::text,'lower_value',l.lower_value::text,
                          'upper_value',l.upper_value::text)) FROM control_recipe_parameter_limit l
                         WHERE l.parameter_id=p.id AND l.category IN ('target','operating_tolerance','process_limit')),
                    'chosen',(SELECT x.new_value->>'option_code' FROM control_recipe_change x JOIN control_recipe_revision xr ON xr.change_id=x.id
                         WHERE x.control_recipe_id=c.id AND x.item_kind='execution_option' AND x.item_code=p.code AND x.status='activated'
                           AND xr.revision>(SELECT max(revision) FROM control_recipe_revision WHERE control_recipe_id=c.id AND baseline='release')
                         ORDER BY xr.revision DESC LIMIT 1),
                    'options',(SELECT jsonb_agg(jsonb_build_object('code',o.code,'name',o.name,'limits',o.limits) ORDER BY o.code)
                         FROM control_recipe_execution_option o WHERE o.revision_id=r.id AND o.parameter_code=p.code)) ORDER BY p.code)
                FROM control_recipe_parameter p JOIN control_recipe_step s ON s.revision_id=r.id AND s.element_code=p.element_code
               WHERE p.revision_id=r.id AND s.processtap_code=p_stap
                 AND EXISTS (SELECT 1 FROM control_recipe_execution_option o WHERE o.revision_id=r.id AND o.parameter_code=p.code))) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
        JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
       WHERE j.status IN ('dispatched','in_execution') AND control_recipe_change_permits(actor,'execution.start',j.id)
         AND EXISTS (SELECT 1 FROM control_recipe_execution_option o JOIN control_recipe_step s ON s.revision_id=r.id AND s.element_code=o.element_code
                      WHERE o.revision_id=r.id AND s.processtap_code=p_stap)
         AND NOT EXISTS (SELECT 1 FROM stapregistratie sr JOIN processtap ps ON ps.id=sr.processtap_id WHERE sr.batch_id=c.batch_id AND ps.code=p_stap)),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION control_recipe_instruction_capture(),control_recipe_option_capture(),control_recipe_option_qualification(uuid,text,uuid),
    control_recipe_option_select(uuid,uuid,text,text,text),control_recipe_options_for_step(text) FROM PUBLIC;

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

CREATE OR REPLACE FUNCTION control_recipe_change_apply(p_change uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE; src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    SELECT * INTO src FROM control_recipe_revision WHERE id=c.base_revision_id;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=c.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by,change_id)
    VALUES (src.control_recipe_id,n,'change',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,
        CASE WHEN c.item_kind='instruction' THEN (SELECT jsonb_agg(CASE WHEN i.value->>'code'=c.item_code THEN i.value||jsonb_build_object('text',c.new_value->>'text')
              ELSE i.value END ORDER BY i.n) FROM jsonb_array_elements(src.instructions) WITH ORDINALITY i(value,n)) ELSE src.instructions END,
        src.equipment,p_actor,c.id) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,
           CASE WHEN pick THEN (ov->>'source_target')::numeric ELSE l.source_target END,
           CASE WHEN pick THEN (ov->>'source_lower')::numeric ELSE l.source_lower END,
           CASE WHEN pick THEN (ov->>'source_upper')::numeric ELSE l.source_upper END,
           CASE WHEN hit THEN (c.new_value->>'target_value')::numeric WHEN pick THEN (ov->>'target_value')::numeric ELSE l.target_value END,
           CASE WHEN hit THEN (c.new_value->>'lower_value')::numeric WHEN pick THEN (ov->>'lower_value')::numeric ELSE l.lower_value END,
           CASE WHEN hit THEN (c.new_value->>'upper_value')::numeric WHEN pick THEN (ov->>'upper_value')::numeric ELSE l.upper_value END
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id
      CROSS JOIN LATERAL (SELECT c.item_kind='parameter_limit' AND op.code=c.item_code AND l.category=c.limit_category AS hit,
                                 coalesce(c.item_kind='execution_option' AND op.code=c.item_code AND c.new_value->'limits' ? l.category,false) AS pick,
                                 c.new_value->'limits'->l.category AS ov) x;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,
           CASE WHEN c.item_kind='material_substitution' AND code=c.item_code THEN (c.new_value->>'material_version_id')::uuid ELSE material_version_id END,
           direction,scaling,source_quantity,
           CASE WHEN c.item_kind='material_quantity' AND code=c.item_code THEN (c.new_value->>'quantity')::numeric ELSE quantity END,
           unit,measurement_unit_id,element_code
      FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $$;

CREATE OR REPLACE FUNCTION control_recipe_change_request_confirmed(p_id uuid,p_batch uuid,p_kind text,p_code text,p_category text,p_class integer,
    p_new jsonb,p_reason text,p_supersedes uuid,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev control_recipe_change%ROWTYPE; old_c control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE;
    j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb; fp text; ver uuid; rv uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    SELECT * INTO prev FROM control_recipe_change WHERE id=p_id;
    IF FOUND THEN
        IF prev.requested_by<>actor OR prev.batch_id<>p_batch OR prev.item_kind IS DISTINCT FROM p_kind OR prev.item_code IS DISTINCT FROM p_code
           OR prev.limit_category IS DISTINCT FROM p_category OR prev.supersedes_id IS DISTINCT FROM p_supersedes THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere wijzigingsaanvraag' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id,'fingerprint',prev.fingerprint,'change_status',prev.status);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe.
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'control_recipe.change.request',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om een wijziging van deze Control Recipe aan te vragen' USING ERRCODE='42501';
    END IF;
    IF p_class=1 THEN
        RAISE EXCEPTION 'Klasse 1: een uitvoeringskeuze legt de uitvoerder van de stap zelf vast (geen aanvraag)' USING ERRCODE='23514';
    ELSIF p_class=5 THEN
        RAISE EXCEPTION 'Klasse 5: veiligheidsgrenzen en niet-wijzigbare voorwaarden wijzigen niet via deze functie' USING ERRCODE='23514';
    ELSIF p_class IS NULL OR p_class NOT IN (2,3,4) THEN
        RAISE EXCEPTION 'Geef de klasse van de wijziging op' USING ERRCODE='22023';
    END IF;
    IF p_class=2 AND p_supersedes IS NOT NULL THEN
        RAISE EXCEPTION 'Een instructieaanpassing vervangt geen open aanvraag' USING ERRCODE='22023';
    END IF;
    IF j.status<>'in_execution' THEN
        RAISE EXCEPTION 'Alleen een gestarte batch; vóór de start de werkvrijgave intrekken en opnieuw vrijgeven' USING ERRCODE='55000';
    END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Een wijziging vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    rev:=control_recipe_current_revision(p_batch);
    t:=control_recipe_change_target(rev,p_kind,p_code,p_category);
    IF (t->>'class')::integer<>p_class THEN
        RAISE EXCEPTION 'Classificatie wijkt af: deze wijziging is klasse %; niets aangevraagd', t->>'class' USING ERRCODE='23514';
    END IF;
    nv:=control_recipe_change_new_value(p_kind,t,p_new);
    IF control_recipe_change_executed(p_batch,t) THEN
        RAISE EXCEPTION 'Dit onderdeel is al in uitvoering of uitgevoerd; afgeronde stappen en metingen wijzigen niet' USING ERRCODE='55000';
    END IF;
    IF p_supersedes IS NOT NULL THEN
        SELECT * INTO old_c FROM control_recipe_change WHERE id=p_supersedes FOR UPDATE;
        IF NOT FOUND OR old_c.control_recipe_id<>cr.id OR old_c.requested_by<>actor OR old_c.status<>'requested' THEN
            RAISE EXCEPTION 'Alleen een eigen open aanvraag van deze batch kan worden aangepast' USING ERRCODE='55000';
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested' AND id IS DISTINCT FROM p_supersedes) THEN
        RAISE EXCEPTION 'Er loopt al een wijzigingsaanvraag voor deze Control Recipe' USING ERRCODE='55000';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    IF p_supersedes IS NOT NULL THEN
        UPDATE control_recipe_change SET status='superseded',closed_by=actor,closed_at=clock_timestamp(),closed_reason='Vervangen door aangepaste aanvraag'
         WHERE id=p_supersedes;
    END IF;
    SELECT recipe_version_id INTO ver FROM control_recipe_revision WHERE id=rev;
    fp:=encode(sha256(convert_to(jsonb_build_object('id',p_id,'base_revision_id',rev,'item_kind',p_kind,'item_code',p_code,'limit_category',p_category,
        'change_class',p_class,'old_value',t->'old','new_value',nv,'unit',t->>'unit','reason',btrim(p_reason),'requested_by',actor,
        'supersedes_id',p_supersedes)::text,'UTF8')),'hex');
    INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,recipe_version_id,change_class,item_kind,item_code,
        limit_category,element_code,processtap_id,processtap_code,unit,old_value,new_value,reason,required_approvals,fingerprint,supersedes_id,requested_by)
    VALUES (p_id,cr.id,p_batch,j.id,rev,ver,p_class,p_kind,p_code,p_category,t->>'element_code',(t->>'processtap_id')::uuid,t->>'processtap_code',
        t->>'unit',t->'old',nv,btrim(p_reason),ARRAY(SELECT jsonb_array_elements_text(t->'approvals')),fp,p_supersedes,actor);
    -- 0181: klasse 2 vraagt geen goedkeuring; direct actief (nieuwe revisie).
    IF p_class=2 THEN
        rv:=control_recipe_change_apply(p_id,actor);
        UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=p_id;
        RETURN jsonb_build_object('status','activated','id',p_id,'fingerprint',fp,'revision',(SELECT revision FROM control_recipe_revision WHERE id=rv));
    END IF;
    RETURN jsonb_build_object('status','requested','id',p_id,'fingerprint',fp);
END $$;

CREATE OR REPLACE FUNCTION control_recipe_change_context(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cr control_recipe%ROWTYPE; rev control_recipe_revision%ROWTYPE; items jsonb:='[]'; x record; t jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF cr.id IS NULL OR NOT control_recipe_change_reader(actor,cr.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor wijzigingen van deze Control Recipe' USING ERRCODE='42501';
    END IF;
    SELECT * INTO rev FROM control_recipe_revision WHERE id=control_recipe_current_revision(p_batch);
    FOR x IN SELECT 'parameter_limit' AS kind,p.code,l.category,p.name AS label FROM control_recipe_parameter p
               JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id WHERE p.revision_id=rev.id
             UNION ALL SELECT k,m.code,NULL,m.code FROM control_recipe_material m CROSS JOIN (VALUES ('material_quantity'),('material_substitution')) v(k)
               WHERE m.revision_id=rev.id
             UNION ALL SELECT 'instruction',i.value->>'code',NULL,'Instructie '||(i.value->>'code') FROM jsonb_array_elements(rev.instructions) i
               WHERE coalesce((i.value->>'adjustable')::boolean,false) ORDER BY 1,2,3 LOOP
        t:=control_recipe_change_target(rev.id,x.kind,x.code,x.category);
        items:=items||jsonb_build_object('item_kind',x.kind,'item_code',x.code,'limit_category',x.category,'label',x.label,'change_class',(t->>'class')::integer,
            'required_approvals',t->'approvals','unit',t->>'unit','old_value',t->'old','element_code',t->>'element_code','processtap_code',t->>'processtap_code',
            'executed',control_recipe_change_executed(p_batch,t),
            'candidates',CASE WHEN x.kind='material_substitution' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'code',d.code,
                'revision',v.revision,'name',v.name) ORDER BY d.code,v.revision) FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id
                WHERE v.measurement_unit_id IS NOT DISTINCT FROM (t->>'material_unit_id')::uuid AND v.unit IS NOT DISTINCT FROM t->>'material_unit'
                  AND v.id IS DISTINCT FROM (t->'old'->>'material_version_id')::uuid),'[]'::jsonb) END);
    END LOOP;
    RETURN jsonb_build_object('batch_id',p_batch,'control_recipe_code',cr.code,'revision',rev.revision,'baseline',rev.baseline,
        'in_execution',(SELECT status='in_execution' FROM job_order WHERE id=cr.job_order_id),
        'open_change_id',(SELECT id FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested'),'items',items);
END $$;

CREATE OR REPLACE FUNCTION control_recipe_start_baseline(p_job uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT r.* INTO src FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF src.id IS NULL THEN RAISE EXCEPTION 'Geen Control Recipe voor de actieve werkvrijgave' USING ERRCODE='55000'; END IF;
    -- 0181: uitvoeringskeuzes (klasse 1) sinds deze vrijgave gaan mee in de startbaseline.
    SELECT * INTO src FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id AND revision>=src.revision ORDER BY revision DESC LIMIT 1;
    IF p_actor IS NULL THEN RAISE EXCEPTION 'Startbaseline vereist een persoonlijke uitvoerder' USING ERRCODE='42501'; END IF;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by)
    VALUES (src.control_recipe_id,n,'start',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,l.target_value,l.lower_value,l.upper_value
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $$;

CREATE OR REPLACE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    -- 0181: gedeeld slot; een keuze of wijziging (exclusief slot) en de start van een stap kruisen elkaar niet.
    IF TG_OP='INSERT' THEN PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (NEW.id,rev);
        act:='start'; at:=coalesce(NEW.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.operator_id;
    ELSIF OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id THEN
        act:='complete'; at:=NEW.afgerond_op;
        SELECT revision_id INTO rev FROM control_recipe_execution_link WHERE stapregistratie_id=NEW.id;
        IF rev IS NULL THEN RETURN NULL; END IF;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    ELSE
        RETURN NULL;
    END IF;
    FOR q IN SELECT p.* FROM control_recipe_personnel_requirement p WHERE p.revision_id=rev AND (p.element_code IS NULL OR EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=rev AND s.element_code=p.element_code AND s.processtap_id=NEW.processtap_id)) LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q.qualification_code USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q.qualification_code AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze handeling', q.qualification_description, q.qualification_code USING ERRCODE='42501';
        END IF;
        INSERT INTO control_recipe_qualification_check(stapregistratie_id,revision_id,personnel_requirement_id,performer_id,action,action_at,result,personnel_qualification_id)
        VALUES (NEW.id,rev,q.id,performer,act,at,
                CASE WHEN cardinality(q.planned_user_ids)>0 AND NOT performer=ANY(q.planned_user_ids) THEN 'qualified_not_planned' ELSE 'qualified' END,pq)
        ON CONFLICT (stapregistratie_id,personnel_requirement_id,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;
