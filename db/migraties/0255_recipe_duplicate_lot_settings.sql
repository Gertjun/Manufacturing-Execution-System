-- 0255 (W46-02-I, #159): een recept kopiëren neemt ook de lotinstellingen mee.
-- Lotvorming (bij welke stap het lot ontstaat), lotgrenzen en lotmaterialen per grondslag
-- (0246, 0247, 0252) gingen bij een kopie of nieuwe revisie verloren. De kopie krijgt ze nu
-- met nieuwe interne verwijzingen; besluiten, vrijgave en geschiedenis gaan nog steeds niet mee.
SET search_path = fabriek, public;

-- NULL p_new_code: nieuwe revisie van dezelfde identiteit (verwachte laatste
-- revisie verplicht). Anders een nieuwe identiteit binnen hetzelfde product.
-- Alle inhoudsinserts passeren de bestaande guards en persoonlijke audittriggers.
CREATE OR REPLACE FUNCTION recipe_duplicate(p_source uuid,p_expected integer,p_new_code text,
    p_expected_latest integer,p_name text,p_description text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    source_row master_recipe_version%ROWTYPE;
    product uuid; actor uuid; recipe_id uuid; target uuid;
    tbl text; ref_key text; item jsonb; mapped jsonb; token_list jsonb;
    ids jsonb := '{}'::jsonb;
    tables CONSTANT text[] := ARRAY[
      'recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit',
      'recipe_formula','recipe_material_requirement','recipe_equipment_requirement',
      'recipe_personnel_requirement','recipe_instruction','recipe_specification_link',
      'recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input',
      'recipe_scaling_binding','recipe_scaling_expression','recipe_step_binding',
      'recipe_parameter_binding','recipe_execution_option','recipe_instruction_adjustment',
      'recipe_lot_formation','recipe_lot_parameter_scale','recipe_lot_material_scale'];
    refs CONSTANT text[] := ARRAY['parent_id','predecessor_id','successor_id',
      'procedural_element_id','parameter_id','parameter_limit_id','formula_id',
      'material_requirement_id','rule_id','instruction_id','step_binding_id','mass_parameter_id'];
BEGIN
    SELECT r.product_id,r.id INTO product,recipe_id
      FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
      WHERE v.id=p_source;
    actor:=recipe_draft_actor(product);
    -- Zelfde identiteitsslot als recipe_create_next_version, vóór versieslot.
    PERFORM 1 FROM master_recipe WHERE id=recipe_id FOR UPDATE;
    SELECT * INTO STRICT source_row FROM master_recipe_version WHERE id=p_source FOR UPDATE;
    IF source_row.change_no IS DISTINCT FROM p_expected THEN
      RAISE EXCEPTION 'Bronrecept is ondertussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF p_new_code IS NULL THEN
      target:=recipe_create_next_version(recipe_id,p_expected_latest,p_name,p_description);
    ELSE
      IF p_expected_latest IS NOT NULL THEN
        RAISE EXCEPTION 'Nieuwe receptidentiteit vereist geen verwachte revisie' USING ERRCODE='22023';
      END IF;
      recipe_id:=recipe_create(product,p_new_code,p_name,p_description);
      SELECT id INTO STRICT target FROM master_recipe_version
        WHERE master_recipe_id=recipe_id AND revision=1;
    END IF;
    PERFORM recipe_lock_draft(target,0);

    -- Eerst alle nieuwe IDs reserveren; geen tijdelijke tabellen of caller-state.
    FOREACH tbl IN ARRAY tables LOOP
      FOR item IN EXECUTE format('SELECT to_jsonb(x) FROM fabriek.%I x WHERE recipe_version_id=$1',tbl)
        USING p_source LOOP
        IF ids ? (item->>'id') THEN
          RAISE EXCEPTION 'Dubbele interne bronidentificatie' USING ERRCODE='23514';
        END IF;
        ids:=ids || jsonb_build_object(item->>'id',gen_random_uuid());
      END LOOP;
    END LOOP;

    -- Vaste allowlist van inhoudstabellen, in FK/guard-volgorde. Catalogus-
    -- verwijzingen en overige kolommen blijven behouden; geen historische records.
    FOREACH tbl IN ARRAY tables LOOP
      FOR item IN EXECUTE format(
        'SELECT to_jsonb(x) FROM fabriek.%I x WHERE recipe_version_id=$1 %s',
        tbl,CASE WHEN tbl='recipe_procedural_element'
          THEN 'ORDER BY CASE kind WHEN ''procedure'' THEN 1 WHEN ''unit_procedure'' THEN 2 WHEN ''operation'' THEN 3 ELSE 4 END, position'
          ELSE 'ORDER BY id' END) USING p_source LOOP
        mapped:=item || jsonb_build_object('id',ids->(item->>'id'),'recipe_version_id',target);
        FOREACH ref_key IN ARRAY refs LOOP
          IF item->>ref_key IS NOT NULL THEN
            IF NOT (ids ? (item->>ref_key)) THEN
              RAISE EXCEPTION 'Interne receptverwijzing ontbreekt: %.%',tbl,ref_key USING ERRCODE='23514';
            END IF;
            mapped:=jsonb_set(mapped,ARRAY[ref_key],ids->(item->>ref_key));
          END IF;
        END LOOP;
        IF tbl='recipe_scaling_expression' THEN
          SELECT jsonb_agg(CASE WHEN t.value->>'op'='input'
            THEN jsonb_set(t.value,'{id}',COALESCE(ids->(t.value->>'id'),'null'::jsonb))
            ELSE t.value END ORDER BY t.ordinality)
          INTO token_list FROM jsonb_array_elements(item->'tokens') WITH ORDINALITY t(value,ordinality);
          mapped:=jsonb_set(mapped,'{tokens}',token_list);
        END IF;
        -- Expliciete tabelnaam uit de constante allowlist, data als parameter.
        EXECUTE format('INSERT INTO fabriek.%I SELECT (jsonb_populate_record(NULL::fabriek.%I,$1)).*',tbl,tbl)
          USING mapped;
      END LOOP;
    END LOOP;
    UPDATE master_recipe_version SET change_no=1 WHERE id=target;
    INSERT INTO recipe_duplication_origin(recipe_version_id,source_version_id,source_change_no,copied_by)
      VALUES(target,p_source,p_expected,actor);
    RETURN jsonb_build_object('recipe_id',recipe_id,'id',target,'change_no',1);
END $$;

REVOKE ALL ON FUNCTION recipe_duplicate(uuid,integer,text,integer,text,text) FROM PUBLIC;

-- Een gekopieerde revisie toont waar ze vandaan komt (receptcode, revisie en wijzigingsteller van de bron).
-- Alleen kopieën krijgen het veld copied_from; andere revisies blijven ongewijzigd.
CREATE OR REPLACE FUNCTION recipe_list(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN COALESCE((SELECT jsonb_agg(to_jsonb(r)||jsonb_build_object('versions',
   COALESCE((SELECT jsonb_agg(to_jsonb(v)||COALESCE((SELECT jsonb_build_object('copied_from',jsonb_build_object(
         'code',sr.code,'revision',sv.revision,'change_no',o.source_change_no))
       FROM recipe_duplication_origin o JOIN master_recipe_version sv ON sv.id=o.source_version_id
       JOIN master_recipe sr ON sr.id=sv.master_recipe_id WHERE o.recipe_version_id=v.id),'{}'::jsonb)
     ORDER BY v.revision) FROM master_recipe_version v WHERE v.master_recipe_id=r.id),'[]'::jsonb))
   ORDER BY r.code) FROM master_recipe r WHERE r.product_id=p_product),'[]'::jsonb);
END $$;
