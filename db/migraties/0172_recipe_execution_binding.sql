-- Migratie 0172: koppeling receptrevisie ↔ uitvoering (#120.2, D124/C2).
-- Per MBR-revisie: receptfase ↔ processtap en parameter ↔ invoerveld, op stabiele identiteit.
-- De database legt bij het koppelen een momentopname van de stap- en velddefinitie vast, zodat
-- latere wijzigingen in de oude stappen of velden een vrijgegeven revisie niet stil veranderen.
-- Koppelingen zijn receptinhoud: alleen in concept wijzigbaar, met wijzigingsteller, audit,
-- vergelijking en beoordelingsmomentopname (MOC). Vrijgaveblokkade volgt in een eigen migratie.
SET search_path = fabriek, public;

CREATE TABLE recipe_step_binding (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    procedural_element_id uuid NOT NULL,
    element_kind text NOT NULL DEFAULT 'phase' CHECK (element_kind = 'phase'),
    processtap_id uuid NOT NULL REFERENCES processtap(id),
    processtap_code text NOT NULL CHECK (btrim(processtap_code) <> ''),
    processtap_naam text NOT NULL,
    UNIQUE (recipe_version_id, procedural_element_id),
    UNIQUE (recipe_version_id, id),
    FOREIGN KEY (recipe_version_id, procedural_element_id, element_kind)
        REFERENCES recipe_procedural_element(recipe_version_id, id, kind)
);
COMMENT ON TABLE recipe_step_binding IS 'Receptfase (ISA-88 phase) uitgevoerd in een bestaande processtap; momentopname van code en naam bij koppeling (D124/C2).';

CREATE TABLE recipe_parameter_binding (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    parameter_id uuid NOT NULL,
    veld_id uuid NOT NULL REFERENCES veld(id),
    veld_processtap_id uuid NOT NULL REFERENCES processtap(id),
    veld_code text NOT NULL CHECK (btrim(veld_code) <> ''),
    veld_naam text NOT NULL,
    veld_soort text NOT NULL,
    veld_eenheid text,
    veld_decimalen smallint,
    UNIQUE (recipe_version_id, parameter_id),
    UNIQUE (recipe_version_id, veld_id),
    FOREIGN KEY (recipe_version_id, parameter_id) REFERENCES recipe_parameter(recipe_version_id, id)
);
COMMENT ON TABLE recipe_parameter_binding IS 'Receptparameter geregistreerd in een bestaand invoerveld; momentopname van de velddefinitie bij koppeling (D124/C2).';

-- Momentopname en consistentie door de database, niet door de aanroeper.
CREATE FUNCTION recipe_execution_binding_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s processtap%ROWTYPE; f veld%ROWTYPE; p recipe_parameter%ROWTYPE; product uuid; bound uuid;
BEGIN
    IF TG_OP='DELETE' THEN
        IF TG_TABLE_NAME='recipe_step_binding' AND EXISTS (
            SELECT 1 FROM recipe_parameter_binding pb JOIN recipe_parameter rp ON rp.id=pb.parameter_id
             WHERE pb.recipe_version_id=OLD.recipe_version_id AND rp.procedural_element_id=OLD.procedural_element_id) THEN
            RAISE EXCEPTION 'Verwijder eerst de parameterkoppelingen van deze receptfase' USING ERRCODE='23503';
        END IF;
        RETURN OLD;
    END IF;
    IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id) THEN
        RAISE EXCEPTION 'Koppelingsidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=NEW.recipe_version_id;
    IF TG_TABLE_NAME='recipe_step_binding' THEN
        SELECT * INTO s FROM processtap WHERE id=NEW.processtap_id FOR SHARE;
        IF NOT FOUND OR NOT s.actief THEN
            RAISE EXCEPTION 'Processtap bestaat niet of is niet actief' USING ERRCODE='23514';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM product_stap WHERE product_id=product AND processtap_id=s.id) THEN
            RAISE EXCEPTION 'Processtap % hoort niet bij de route van het product', s.code USING ERRCODE='23514';
        END IF;
        NEW.processtap_code:=s.code; NEW.processtap_naam:=s.naam;
    ELSE
        SELECT * INTO p FROM recipe_parameter WHERE id=NEW.parameter_id AND recipe_version_id=NEW.recipe_version_id;
        SELECT * INTO f FROM veld WHERE id=NEW.veld_id FOR SHARE;
        IF NOT FOUND OR NOT f.actief THEN
            RAISE EXCEPTION 'Invoerveld bestaat niet of is niet actief' USING ERRCODE='23514';
        END IF;
        IF p.data_type NOT IN ('decimal','integer') THEN
            RAISE EXCEPTION 'Parameter % (%) is niet als meetwaarde registreerbaar; koppeling niet ondersteund', p.code, p.data_type USING ERRCODE='23514';
        END IF;
        IF nullif(btrim(coalesce(f.eenheid,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(p.unit,'')),'') THEN
            RAISE EXCEPTION 'Eenheid van veld % (%) wijkt af van parameter % (%)', f.code, coalesce(f.eenheid,'geen'), p.code, coalesce(p.unit,'geen') USING ERRCODE='23514';
        END IF;
        IF p.procedural_element_id IS NOT NULL THEN
            SELECT processtap_id INTO bound FROM recipe_step_binding
             WHERE recipe_version_id=NEW.recipe_version_id AND procedural_element_id=p.procedural_element_id;
            IF bound IS NULL THEN
                RAISE EXCEPTION 'Koppel eerst de receptfase van parameter % aan een processtap', p.code USING ERRCODE='23514';
            END IF;
            IF f.processtap_id IS DISTINCT FROM bound THEN
                RAISE EXCEPTION 'Veld % hoort niet bij de processtap van de receptfase', f.code USING ERRCODE='23514';
            END IF;
        ELSIF NOT EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=NEW.recipe_version_id AND processtap_id=f.processtap_id) THEN
            RAISE EXCEPTION 'Veld % hoort bij geen gekoppelde processtap van deze receptrevisie', f.code USING ERRCODE='23514';
        END IF;
        NEW.veld_processtap_id:=f.processtap_id; NEW.veld_code:=f.code; NEW.veld_naam:=f.naam;
        NEW.veld_soort:=f.soort; NEW.veld_eenheid:=f.eenheid; NEW.veld_decimalen:=f.decimalen;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER recipe_step_binding_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_step_binding_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_execution_binding_guard();
CREATE TRIGGER recipe_step_binding_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_parameter_binding_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_parameter_binding_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_execution_binding_guard();
CREATE TRIGGER recipe_parameter_binding_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Persoonlijk conceptbeheer (zelfde slot en wijzigingsteller als overige receptinhoud).
CREATE FUNCTION recipe_execution_bindings_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',ps.plek) ORDER BY ps.plek)
            FROM product_stap ps JOIN processtap s ON s.id=ps.processtap_id WHERE ps.product_id=product AND s.actief),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN product_stap ps ON ps.processtap_id=f.processtap_id AND ps.product_id=product WHERE f.actief),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $$;

CREATE FUNCTION recipe_save_step_binding(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_processtap_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam)
        VALUES(p_version,p_procedural_element_id,p_processtap_id,'-','-') RETURNING id INTO target;
    ELSE
        UPDATE recipe_step_binding SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_step_binding(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    DELETE FROM recipe_step_binding WHERE recipe_version_id=p_version AND id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_parameter_binding(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_veld_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort)
        SELECT p_version,p_parameter_id,p_veld_id,f.processtap_id,'-','-','-' FROM veld f WHERE f.id=p_veld_id
        RETURNING id INTO target;
        IF target IS NULL THEN RAISE EXCEPTION 'Invoerveld bestaat niet of is niet actief' USING ERRCODE='23514'; END IF;
    ELSE
        UPDATE recipe_parameter_binding SET parameter_id=p_parameter_id,veld_id=p_veld_id
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_parameter_binding(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    DELETE FROM recipe_parameter_binding WHERE recipe_version_id=p_version AND id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_execution_binding_guard(),recipe_execution_bindings_list(uuid),
    recipe_save_step_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_step_binding(uuid,integer,uuid),
    recipe_save_parameter_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_parameter_binding(uuid,integer,uuid) FROM PUBLIC;

-- Koppelingen in de MOC-vergelijking en de beoordelingsmomentopname. Revisies zonder koppeling
-- houden exact dezelfde momentopname als vóór 0172 (geen stille wijziging van lopende beoordelingen).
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
   ELSE '{}'::jsonb END) FROM master_recipe_version v WHERE v.id=p_version
$function$;
