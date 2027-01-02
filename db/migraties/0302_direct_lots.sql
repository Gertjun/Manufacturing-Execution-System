-- K7/D161 (D199): rechtstreekse lots. Een recept kan aangeven dat het zonder batches een lot maakt. De planner maakt dan één lot
-- (werkopdracht met één uitvoeringsopdracht), de ploegleider geeft het uit en alle stappen lopen per lot, volgens het bevroren lotcontract.
-- Een direct lot is herkenbaar aan lot.direct_product_id en heeft nooit batches. Bestaande batches en lots veranderen niet.
SET search_path=fabriek,public;

-- ---------------------------------------------------------------------
-- Recept: de engineer kiest de productiewijze (één rij = rechtstreeks een lot).
-- ---------------------------------------------------------------------
CREATE TABLE recipe_direct_lot (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id)
);
CREATE TRIGGER recipe_direct_lot_00_lifecycle BEFORE INSERT OR DELETE OR UPDATE ON recipe_direct_lot
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_direct_lot_audit AFTER INSERT OR DELETE OR UPDATE ON recipe_direct_lot
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
REVOKE ALL ON recipe_direct_lot FROM PUBLIC;
COMMENT ON TABLE recipe_direct_lot IS 'D199: this recipe version produces a lot directly, without batches.';

CREATE FUNCTION recipe_is_direct_lot(p_version uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM recipe_direct_lot WHERE recipe_version_id=p_version)
$$;

-- Grondslag 'lot_quantity': de hoeveelheid van het lot ten opzichte van de referentieformule; alleen bij rechtstreekse lots.
ALTER TABLE recipe_lot_parameter_scale DROP CONSTRAINT recipe_lot_parameter_scale_basis_check,DROP CONSTRAINT recipe_lot_parameter_scale_check;
ALTER TABLE recipe_lot_material_scale DROP CONSTRAINT recipe_lot_material_scale_basis_check,DROP CONSTRAINT recipe_lot_material_scale_check;

ALTER TABLE recipe_lot_parameter_scale ADD CONSTRAINT recipe_lot_parameter_scale_basis_check CHECK (basis IN ('fixed','batch_count','measured_mass','lot_quantity')),
    ADD CONSTRAINT recipe_lot_parameter_scale_check CHECK ((((basis = ANY (ARRAY['fixed'::text, 'batch_count'::text, 'lot_quantity'::text])) AND (num_nonnulls(mass_parameter_id, mass_unit_id, reference_mass, aggregation) = 0)) OR ((basis = 'measured_mass'::text) AND (num_nonnulls(mass_parameter_id, mass_unit_id, reference_mass, aggregation) = 4) AND (reference_mass > (0)::numeric) AND (reference_mass < 'Infinity'::numeric) AND (aggregation = ANY (ARRAY['sum_participating_batches'::text, 'single_lot_attempt'::text])))));

ALTER TABLE recipe_lot_material_scale ADD CONSTRAINT recipe_lot_material_scale_basis_check CHECK (basis IN ('fixed','batch_count','measured_mass','lot_quantity')),
    ADD CONSTRAINT recipe_lot_material_scale_check CHECK ((((basis = ANY (ARRAY['fixed'::text, 'batch_count'::text, 'lot_quantity'::text])) AND (num_nonnulls(mass_parameter_id, mass_unit_id, reference_mass, aggregation) = 0)) OR ((basis = 'measured_mass'::text) AND (num_nonnulls(mass_parameter_id, mass_unit_id, reference_mass, aggregation) = 4) AND (reference_mass > (0)::numeric) AND (reference_mass < 'Infinity'::numeric) AND (aggregation = ANY (ARRAY['sum_participating_batches'::text, 'single_lot_attempt'::text])))));

-- Wisselen kan alleen in een concept. Bij rechtstreekse lots loopt elke gekoppelde stap per lot, ongeacht hoe die stap elders loopt (K7-A).
CREATE FUNCTION recipe_set_direct_lot(p_version uuid,p_expected integer,p_direct boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    IF p_direct IS NULL THEN RAISE EXCEPTION 'Kies met batches of rechtstreeks een lot' USING ERRCODE='22004'; END IF;
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_direct IS DISTINCT FROM recipe_is_direct_lot(p_version) THEN
        IF p_direct THEN
            -- Lotnorm, vormingsfase en grondslagen op batches bestaan hier niet; de engineer kiest zelf nieuwe grondslagen.
            DELETE FROM recipe_lot_rule WHERE recipe_version_id=p_version;
            DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version;
            DELETE FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version AND (basis='batch_count' OR aggregation='sum_participating_batches');
            DELETE FROM recipe_lot_material_scale WHERE recipe_version_id=p_version AND (basis='batch_count' OR aggregation='sum_participating_batches');
            INSERT INTO recipe_direct_lot(recipe_version_id) VALUES (p_version);
            UPDATE recipe_step_binding SET execution_level='lot' WHERE recipe_version_id=p_version AND execution_level IS DISTINCT FROM 'lot';
        ELSE
            DELETE FROM recipe_direct_lot WHERE recipe_version_id=p_version;
            UPDATE recipe_step_binding b SET execution_level=s.niveau FROM processtap s
             WHERE s.id=b.processtap_id AND b.recipe_version_id=p_version AND b.execution_level IS DISTINCT FROM s.niveau;
            -- Grondslagen van fasen die weer per batch lopen vervallen, net als die op de lothoeveelheid.
            DELETE FROM recipe_lot_parameter_scale x USING recipe_parameter p LEFT JOIN recipe_step_binding b
                ON b.recipe_version_id=p.recipe_version_id AND b.procedural_element_id=p.procedural_element_id
             WHERE x.recipe_version_id=p_version AND p.id=x.parameter_id AND (x.basis='lot_quantity' OR b.execution_level IS DISTINCT FROM 'lot');
            DELETE FROM recipe_lot_material_scale x USING recipe_material_requirement m LEFT JOIN recipe_step_binding b
                ON b.recipe_version_id=m.recipe_version_id AND b.procedural_element_id=m.procedural_element_id
             WHERE x.recipe_version_id=p_version AND m.id=x.material_requirement_id AND (x.basis='lot_quantity' OR b.execution_level IS DISTINCT FROM 'lot');
        END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('change_no',current_no+1);
END $$;

-- Bij een rechtstreeks lot loopt elke stap per lot.
CREATE OR REPLACE FUNCTION fabriek.recipe_save_step_binding(p_version uuid, p_expected integer, p_id uuid, p_procedural_element_id uuid, p_processtap_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level)
        VALUES(p_version,p_procedural_element_id,p_processtap_id,'-','-',(SELECT CASE WHEN recipe_is_direct_lot(p_version) THEN 'lot' ELSE niveau END FROM processtap WHERE id=p_processtap_id)) RETURNING id INTO target;
    ELSE
        UPDATE recipe_step_binding SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id,execution_level=CASE WHEN processtap_id IS DISTINCT FROM p_processtap_id THEN (SELECT CASE WHEN recipe_is_direct_lot(p_version) THEN 'lot' ELSE niveau END FROM processtap WHERE id=p_processtap_id) ELSE execution_level END
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_duplicate(p_source uuid, p_expected integer, p_new_code text, p_expected_latest integer, p_name text, p_description text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE
    source_row master_recipe_version%ROWTYPE;
    product uuid; actor uuid; recipe_id uuid; target uuid;
    tbl text; ref_key text; item jsonb; mapped jsonb; token_list jsonb;
    ids jsonb := '{}'::jsonb;
    tables CONSTANT text[] := ARRAY[
      'recipe_procedural_element','recipe_dependency','recipe_formula','recipe_parameter','recipe_parameter_limit',
      'recipe_material_requirement','recipe_equipment_requirement',
      'recipe_personnel_requirement','recipe_instruction','recipe_specification_link',
      'recipe_lot_rule','recipe_direct_lot','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input',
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
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_save_lot_rule(p_version uuid, p_expected integer, p_id uuid, p_nominal_batch_count integer, p_deviation_approval_required boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF recipe_is_direct_lot(p_version) THEN RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er is geen aantal batches' USING ERRCODE='23514'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required)
   VALUES(p_version,p_nominal_batch_count,p_deviation_approval_required) RETURNING id INTO target;
 ELSE
   UPDATE recipe_lot_rule SET nominal_batch_count=p_nominal_batch_count,deviation_approval_required=p_deviation_approval_required
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_save_lot_formation(p_version uuid, p_expected integer, p_step_binding uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_step_binding IS NOT NULL AND recipe_is_direct_lot(p_version) THEN
        RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er worden geen batches samengevoegd' USING ERRCODE='23514';
    END IF;
    IF p_step_binding IS NULL THEN
        DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version;
    ELSE
        INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (p_version,p_step_binding)
        ON CONFLICT (recipe_version_id) DO UPDATE SET step_binding_id=excluded.step_binding_id;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_element_lot_only(p_element uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    WITH RECURSIVE sub AS (
        SELECT id FROM recipe_procedural_element WHERE id=p_element
        UNION ALL
        SELECT e.id FROM recipe_procedural_element e JOIN sub ON e.parent_id=sub.id
    )
    -- D199: bij een rechtstreeks lot plant de planner wel middelen en personeel voor de lotfasen.
    SELECT p_element IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element e JOIN recipe_direct_lot d ON d.recipe_version_id=e.recipe_version_id WHERE e.id=p_element)
       AND EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id)
       AND NOT EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id
                        WHERE b.execution_level IS DISTINCT FROM 'lot')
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
 -- D185: een meetveld zonder eenheid (bijvoorbeeld pH) heeft niets om te koppelen.
 AND NOT (p.unit IS NULL AND EXISTS (SELECT 1 FROM recipe_parameter_binding pb WHERE pb.parameter_id=p.id AND pb.veld_eenheid IS NULL))
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version) AND NOT recipe_is_direct_lot(p_version)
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
 SELECT 'binding_step_repeated_unsupported',b.id,'Processtap '||b.processtap_code||' komt meerdere keren voor; afzonderlijke staptoepassingen zijn nog niet uitvoerbaar'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.id<>b.id)
 -- D151: een lotstap mag meer dan eens voorkomen als al haar koppelingen per lot zijn.
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.execution_level IS DISTINCT FROM 'lot')
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND ((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level IS NOT NULL AND b.execution_level IS DISTINCT FROM CASE WHEN recipe_is_direct_lot(p_version) THEN 'lot' ELSE s.niveau END))
 UNION ALL
 -- #157: wat een batchstart blokkeert, moet al bij de receptvrijgave blokkeren.
 SELECT 'binding_level_unknown',b.id,'Receptfase gekoppeld aan processtap '||b.processtap_code||' zonder vastgelegd uitvoeringsniveau (batch of lot); koppel opnieuw'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level IS NULL
 UNION ALL
 SELECT 'no_batch_phase',p_version,'Geen enkele receptfase is per batch aan een processtap gekoppeld; batches van dit recept kunnen dan niet starten'
 WHERE EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version) AND NOT recipe_is_direct_lot(p_version)
   AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level='batch')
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
 UNION ALL
 -- D149: operators registreren een materiaal via de gekoppelde grondstof.
 SELECT 'material_not_registrable',m.id,'Materiaal '||m.code||' heeft geen gekoppelde grondstof; operators kunnen het niet vastleggen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND d.raw_material_id IS NULL
   AND EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=m.procedural_element_id)
 UNION ALL
 -- D184: buiten een receptfase ziet geen enkele operator het materiaal.
 SELECT 'material_without_phase',m.id,'Materiaal '||m.code||' hoort bij geen receptfase; operators zien het niet. Kies de receptfase waarin het wordt toegevoegd'
 FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.recipe_version_id=p_version
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND e.kind IS DISTINCT FROM 'phase'
 UNION ALL
 -- D184: de operator legt per receptfase één hoeveelheid per grondstof vast.
 SELECT 'material_repeated_in_phase',m.id,'Materiaal '||m.code||' staat meer dan eens in receptfase '||e.code||'; de operator kan maar één hoeveelheid per grondstof vastleggen. Voeg de regels samen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.kind='phase'
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND EXISTS (
   SELECT 1 FROM recipe_material_requirement o JOIN material_definition_version ov ON ov.id=o.material_version_id
    WHERE o.recipe_version_id=p_version AND o.direction='input' AND o.procedural_element_id=m.procedural_element_id
      AND ov.material_definition_id=v.material_definition_id AND o.code<m.code)
 UNION ALL
 -- D184: receptmaat en invoer moeten dezelfde eenheid hebben; er wordt niets stil omgerekend.
 SELECT 'material_unit_mismatch',m.id,'Materiaal '||m.code||' staat in '||m.unit||', maar grondstof '||g.code||' wordt vastgelegd in '||coalesce(nullif(btrim(g.eenheid),''),'geen eenheid')||'; maak de eenheden gelijk'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id JOIN grondstof g ON g.id=d.raw_material_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND btrim(m.unit) IS DISTINCT FROM nullif(btrim(coalesce(g.eenheid,'')),'')
 UNION ALL
 -- D185: elk meetveld van een gekoppelde stap heeft een bewust vastgelegde grens, of een vastgelegde reden waarom er geen is.
 SELECT 'field_limit_missing',b.id,'Meetveld '||f.code||' ('||f.naam||') in receptfase '||e.code||' heeft geen vastgelegde grens; kies een grens of leg vast waarom er geen is'
 FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief
 WHERE b.recipe_version_id=p_version AND recipe_field_limit_state(p_version,b.procedural_element_id,f.id)='missing'
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         OR recipe_is_direct_lot(p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_lot_contract_blockers(p_version uuid)
 RETURNS TABLE(code text, record_id uuid, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    WITH RECURSIVE tree AS (
        SELECT id,required,ARRAY[position] AS positions FROM recipe_procedural_element
        WHERE recipe_version_id=p_version AND parent_id IS NULL
        UNION ALL
        SELECT e.id,t.required AND e.required,t.positions||e.position
        FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id
        WHERE e.recipe_version_id=p_version
    ), phases AS (
        SELECT b.id AS binding_id,b.procedural_element_id,b.processtap_id,b.execution_level,t.required,t.positions
        FROM recipe_step_binding b JOIN tree t ON t.id=b.procedural_element_id
        WHERE b.recipe_version_id=p_version
    ), first_lot AS (
        SELECT * FROM phases WHERE execution_level='lot' ORDER BY positions LIMIT 1
    ), formation AS (
        SELECT * FROM recipe_lot_formation WHERE recipe_version_id=p_version
    ), scales AS (
        SELECT * FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version
    )
    SELECT 'lot_formation_invalid',p_version,'Wijs de eerste verplichte lottoepassing aan voor lotvorming'
    WHERE NOT recipe_is_direct_lot(p_version)
      AND NOT EXISTS (SELECT 1 FROM formation f JOIN first_lot l ON l.binding_id=f.step_binding_id WHERE l.required)
    UNION ALL
    -- D199: een rechtstreeks lot heeft geen batches, geen lotnorm en geen stap die batches samenvoegt.
    SELECT 'direct_lot_formation',p_version,'Een recept dat rechtstreeks een lot maakt, heeft geen aantal batches en geen fase die batches samenvoegt'
    WHERE recipe_is_direct_lot(p_version) AND (EXISTS (SELECT 1 FROM formation) OR EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version))
    UNION ALL
    SELECT 'direct_lot_forming_step',ph.binding_id,'Processtap '||s.code||' voegt batches samen en past niet in een recept dat rechtstreeks een lot maakt'
    FROM phases ph JOIN processtap s ON s.id=ph.processtap_id WHERE recipe_is_direct_lot(p_version) AND s.is_lot_stap
    UNION ALL
    SELECT 'direct_lot_no_required_phase',p_version,'Koppel de eerste receptfase als verplichte fase aan een processtap'
    WHERE recipe_is_direct_lot(p_version) AND NOT EXISTS (SELECT 1 FROM first_lot WHERE required)
    UNION ALL
    SELECT 'direct_lot_batch_basis',x.id,'Een grondslag op batches kan niet bij een recept dat rechtstreeks een lot maakt'
    FROM (SELECT id,basis,aggregation FROM scales UNION ALL SELECT id,basis,aggregation FROM recipe_lot_material_scale WHERE recipe_version_id=p_version) x
    WHERE recipe_is_direct_lot(p_version) AND (x.basis='batch_count' OR x.aggregation='sum_participating_batches')
    UNION ALL
    SELECT 'direct_lot_quantity_basis',x.id,'De lothoeveelheid als grondslag kan alleen bij een recept dat rechtstreeks een lot maakt'
    FROM (SELECT id,basis FROM scales UNION ALL SELECT id,basis FROM recipe_lot_material_scale WHERE recipe_version_id=p_version) x
    WHERE NOT recipe_is_direct_lot(p_version) AND x.basis='lot_quantity'
    UNION ALL
    SELECT 'direct_lot_quantity_unit',f.id,'Meeschalen met de lothoeveelheid vereist een referentieformule met een eenheid waarmee je kunt rekenen'
    FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
    WHERE f.recipe_version_id=p_version AND recipe_is_direct_lot(p_version) AND k.value_semantics IS DISTINCT FROM 'ratio'
      AND (EXISTS (SELECT 1 FROM scales WHERE basis='lot_quantity') OR EXISTS (SELECT 1 FROM recipe_lot_material_scale WHERE recipe_version_id=p_version AND basis='lot_quantity'))
    UNION ALL
    SELECT 'direct_lot_quantity_value',s.id,'Parameter '||p.code||' kan niet meeschalen met de lothoeveelheid; kies vast'
    FROM scales s JOIN recipe_parameter p ON p.id=s.parameter_id LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
    WHERE s.basis='lot_quantity' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
    UNION ALL
    SELECT 'direct_lot_unsupported',x.id,x.what||' werkt nog niet bij een recept dat rechtstreeks een lot maakt'
    FROM (SELECT r.id,'Schaalregel '||r.code AS what FROM recipe_scaling_rule r WHERE r.recipe_version_id=p_version
          UNION ALL SELECT o.id,'Uitvoeringskeuze '||o.code FROM recipe_execution_option o WHERE o.recipe_version_id=p_version) x
    WHERE recipe_is_direct_lot(p_version)
    UNION ALL
    SELECT 'lot_parameter_scale_missing',l.id,'Een lotgrens vereist een expliciete schaalgrondslag'
    FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
    JOIN phases ph ON ph.procedural_element_id=p.procedural_element_id AND ph.execution_level='lot'
    WHERE l.recipe_version_id=p_version AND NOT EXISTS (
        SELECT 1 FROM scales s WHERE s.parameter_id=l.parameter_id AND s.category=l.category)
    UNION ALL
    -- D151: een materiaal in een lotfase heeft een vaste receptschaling en een expliciete lotgrondslag.
    SELECT 'lot_material_scaling_unsupported',m.id,'Materiaal '||m.code||' in een lotfase: zet de receptschaling op vast; de lotgrondslag bepaalt de hoeveelheid'
    FROM recipe_material_requirement m JOIN phases ph ON ph.procedural_element_id=m.procedural_element_id AND ph.execution_level='lot'
    WHERE m.recipe_version_id=p_version AND m.scaling<>'fixed'
    UNION ALL
    SELECT 'lot_material_scale_missing',m.id,'Materiaal '||m.code||' in een lotfase vereist een expliciete lotgrondslag'
    FROM recipe_material_requirement m JOIN phases ph ON ph.procedural_element_id=m.procedural_element_id AND ph.execution_level='lot'
    WHERE m.recipe_version_id=p_version
      AND NOT EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=p_version AND s.material_requirement_id=m.id)
    UNION ALL
    SELECT 'lot_material_scale_invalid',s.id,'Lotgrondslag of meetbron van materiaal '||m.code||' is ongeldig'
    FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
    LEFT JOIN phases target ON target.procedural_element_id=m.procedural_element_id
    LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
    LEFT JOIN phases source_phase ON source_phase.procedural_element_id=source.procedural_element_id
    LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=p_version AND field.parameter_id=source.id
    LEFT JOIN measurement_unit unit ON unit.id=s.mass_unit_id
    LEFT JOIN quantity_kind kind ON kind.id=unit.quantity_kind_id
    LEFT JOIN quantity_dimension dim ON dim.id=kind.dimension_id
    WHERE s.recipe_version_id=p_version AND (target.execution_level IS DISTINCT FROM 'lot'
       OR (s.basis='batch_count' AND NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version))
       OR (s.basis='measured_mass' AND (
            source_phase.positions IS NULL OR source_phase.positions>=target.positions
            OR source_phase.required IS DISTINCT FROM true OR source.required IS DISTINCT FROM true
            OR source.measurement_unit_id IS DISTINCT FROM s.mass_unit_id
            OR source.unit IS DISTINCT FROM unit.symbol OR field.veld_eenheid IS DISTINCT FROM unit.symbol
            OR field.veld_processtap_id IS DISTINCT FROM source_phase.processtap_id
            OR kind.value_semantics IS DISTINCT FROM 'ratio'
            OR ROW(dim.length_exp,dim.mass_exp,dim.time_exp,dim.current_exp,dim.temperature_exp,dim.amount_exp,dim.luminous_exp)
                IS DISTINCT FROM ROW(0,1,0,0,0,0,0)
            OR source_phase.execution_level IS DISTINCT FROM
                CASE s.aggregation WHEN 'sum_participating_batches' THEN 'batch' ELSE 'lot' END)))
    UNION ALL
    -- D151: een afhankelijkheid met een lotfase volgt de receptvolgorde; de lotroute loopt in die volgorde.
    SELECT 'lot_dependency_order',d.id,'Afhankelijkheid tegen de receptvolgorde in bij een lotfase'
    FROM recipe_dependency d JOIN phases a ON a.procedural_element_id=d.predecessor_id
    JOIN phases b ON b.procedural_element_id=d.successor_id
    WHERE d.recipe_version_id=p_version AND 'lot' IN (a.execution_level,b.execution_level)
      AND (a.positions>=b.positions OR (a.execution_level='lot' AND b.execution_level='batch'))
    UNION ALL
    SELECT 'lot_parameter_scale_invalid',s.id,'Lotgrondslag, norm of meetbron is ongeldig'
    FROM scales s JOIN recipe_parameter p ON p.id=s.parameter_id
    LEFT JOIN phases target ON target.procedural_element_id=p.procedural_element_id
    LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
    LEFT JOIN phases source_phase ON source_phase.procedural_element_id=source.procedural_element_id
    LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=p_version AND field.parameter_id=source.id
    LEFT JOIN measurement_unit unit ON unit.id=s.mass_unit_id
    LEFT JOIN quantity_kind kind ON kind.id=unit.quantity_kind_id
    LEFT JOIN quantity_dimension dim ON dim.id=kind.dimension_id
    WHERE target.execution_level IS DISTINCT FROM 'lot'
       OR (s.basis='batch_count' AND NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version))
       OR (s.basis='measured_mass' AND (
            source_phase.positions IS NULL OR source_phase.positions>=target.positions
            OR source_phase.required IS DISTINCT FROM true OR source.required IS DISTINCT FROM true
            OR source.measurement_unit_id IS DISTINCT FROM s.mass_unit_id
            OR source.unit IS DISTINCT FROM unit.symbol OR field.veld_eenheid IS DISTINCT FROM unit.symbol
            OR field.veld_processtap_id IS DISTINCT FROM source_phase.processtap_id
            OR kind.value_semantics IS DISTINCT FROM 'ratio'
            OR ROW(dim.length_exp,dim.mass_exp,dim.time_exp,dim.current_exp,dim.temperature_exp,dim.amount_exp,dim.luminous_exp)
                IS DISTINCT FROM ROW(0,1,0,0,0,0,0)
            OR source_phase.execution_level IS DISTINCT FROM
                CASE s.aggregation WHEN 'sum_participating_batches' THEN 'batch' ELSE 'lot' END
       ))
$function$;

-- ---------------------------------------------------------------------
-- Plannen en uitgeven: één werkopdracht met één uitvoeringsopdracht is één lot.
-- ---------------------------------------------------------------------
ALTER TABLE lot ADD COLUMN direct_product_id uuid REFERENCES product(id);
COMMENT ON COLUMN lot.direct_product_id IS 'D199: set exactly for a lot produced directly (without batches); its proven product from the production order.';
ALTER TABLE work_request ADD COLUMN production_mode text NOT NULL DEFAULT 'batches' CHECK (production_mode IN ('batches','direct_lot')),
    ALTER COLUMN nominal_batch_count DROP NOT NULL,
    DROP CONSTRAINT work_request_check,DROP CONSTRAINT work_request_status_check,
    ADD CONSTRAINT work_request_status_check CHECK (status IN ('planned','lot_formed','lot_issued','cancelled')),
    ADD CONSTRAINT work_request_lot_link_check CHECK (CASE production_mode WHEN 'batches' THEN status<>'lot_issued' AND (status='lot_formed')=(lot_id IS NOT NULL)
        ELSE status<>'lot_formed' AND (status<>'lot_issued' OR lot_id IS NOT NULL) AND (status<>'planned' OR lot_id IS NULL) END),
    ADD CONSTRAINT work_request_mode_count_check CHECK ((production_mode='batches')=(nominal_batch_count IS NOT NULL));
ALTER TABLE job_order ADD COLUMN lot_id uuid UNIQUE REFERENCES lot(id),ADD CONSTRAINT job_order_one_target_check CHECK (num_nonnulls(batch_id,lot_id)<=1);
ALTER TABLE job_dispatch ALTER COLUMN batch_id DROP NOT NULL,ADD COLUMN lot_id uuid REFERENCES lot(id),
    ADD CONSTRAINT job_dispatch_one_target_check CHECK (num_nonnulls(batch_id,lot_id)=1);
CREATE INDEX job_dispatch_lot_idx ON job_dispatch(lot_id) WHERE lot_id IS NOT NULL;

ALTER TABLE work_request_status_history DROP CONSTRAINT work_request_status_history_check,
    DROP CONSTRAINT work_request_status_history_from_status_check,DROP CONSTRAINT work_request_status_history_to_status_check,
    ADD CONSTRAINT work_request_status_history_from_status_check CHECK (from_status IN ('planned','lot_formed','lot_issued','cancelled')),
    ADD CONSTRAINT work_request_status_history_to_status_check CHECK (to_status IN ('planned','lot_formed','lot_issued','cancelled')),
    ADD CONSTRAINT work_request_status_history_check CHECK ((from_status IS NULL AND to_status='planned' AND change_no=0)
        OR (from_status='planned' AND to_status IN ('lot_formed','lot_issued','cancelled')) OR (from_status='lot_issued' AND to_status='cancelled'));
-- Een uitgegeven direct lot dat vóór de start wordt geannuleerd, vervalt; het nummer blijft bezet.
ALTER TABLE lot DROP CONSTRAINT lot_status_check,ADD CONSTRAINT lot_status_check CHECK (status IN ('in_productie','gereed','geblokkeerd') OR (status='vervallen' AND direct_product_id IS NOT NULL));

CREATE OR REPLACE FUNCTION fabriek.work_request_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE o production_order%ROWTYPE; ctx record; norm integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Work request wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Requestcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Nieuwe work request start als gepland zonder lot' USING ERRCODE='22023';
        END IF;
        SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
        IF o.status <> 'released' THEN
            RAISE EXCEPTION 'Work requests alleen bij een voor planning vrijgegeven order' USING ERRCODE='55000';
        END IF;
        ctx := planning_release_context(NEW.norm_recipe_release_id);
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id = NEW.norm_recipe_release_id) THEN
            RAISE EXCEPTION 'Lotnorm van een ingetrokken receptvrijgave' USING ERRCODE='23514';
        END IF;
        IF ctx.product_id IS DISTINCT FROM o.product_id THEN
            RAISE EXCEPTION 'Lotnorm hoort bij een recept van een ander product' USING ERRCODE='23514';
        END IF;
        -- D199: de productiewijze volgt uit het recept, nooit uit de aanvraag.
        NEW.production_mode := CASE WHEN recipe_is_direct_lot(ctx.recipe_version_id) THEN 'direct_lot' ELSE 'batches' END;
        IF NEW.production_mode='direct_lot' THEN
            IF NEW.nominal_batch_count IS NOT NULL THEN
                RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er is geen aantal batches' USING ERRCODE='23514';
            END IF;
            IF NOT EXISTS (SELECT 1 FROM product_lot_numbering WHERE product_id=o.product_id) THEN
                RAISE EXCEPTION 'Stel eerst de lotnummering van dit product in (Beheer, Producten)' USING ERRCODE='55000';
            END IF;
        ELSE
        SELECT nominal_batch_count INTO norm FROM recipe_lot_rule WHERE recipe_version_id = ctx.recipe_version_id;
        IF norm IS NULL OR norm <> NEW.nominal_batch_count THEN
            RAISE EXCEPTION 'Lotnorm moet exact de lotregel van de gekozen receptrevisie zijn' USING ERRCODE='23514';
        END IF;
        END IF;
        NEW.code := planning_issue_code('WR', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.norm_recipe_release_id,
        NEW.nominal_batch_count, NEW.production_mode, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level,
        OLD.norm_recipe_release_id, OLD.nominal_batch_count, OLD.production_mode, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit, order, gebied en lotnorm van een work request liggen vast' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.lot_id IS NOT NULL AND NEW.lot_id IS DISTINCT FROM OLD.lot_id THEN
        RAISE EXCEPTION 'Het lot van een werkopdracht ligt vast' USING ERRCODE='55000';
    END IF;
    IF OLD.status <> 'planned' AND NOT (OLD.status='lot_issued' AND NEW.status='cancelled') THEN
        RAISE EXCEPTION 'Gevormd of geannuleerd work request is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN (('planned','lot_formed'),('planned','lot_issued'),('planned','cancelled'),('lot_issued','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work request' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'cancelled' AND EXISTS (SELECT 1 FROM job_order WHERE work_request_id = NEW.id AND status <> 'cancelled') THEN
        RAISE EXCEPTION 'Annuleer eerst de job orders van dit work request' USING ERRCODE='55000';
    END IF;
    IF NEW.status IN ('lot_formed','lot_issued') AND NEW.status<>OLD.status AND coalesce(current_setting('fabriek.work_request_lot',true),'') <> 'on' THEN
        RAISE EXCEPTION 'Een lot ontstaat alleen in de lotstap of bij de werkuitgifte' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_request_lot_activate_new()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    -- Before cutover, existing planning clients can still create work on
    -- historical unconfigured norms. Configured norms always require D142.
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=NEW.norm_recipe_release_id AND (
            NEW.production_mode='direct_lot' OR
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id))
    ) THEN
        INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
        VALUES (NEW.id,NEW.norm_recipe_release_id,NEW.norm_recipe_release_id,NEW.created_by);
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.job_order_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE wr work_request%ROWTYPE; source work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; effective uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Job order wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Jobcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe job order start als gepland' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('JO', NEW.created_at);
        -- D188: zonder eigen order of gebied volgt de batch die van het lot, zoals voorheen.
        IF NEW.work_request_id IS NOT NULL THEN
            SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id;
            IF NEW.production_order_id IS NULL THEN NEW.production_order_id := wr.production_order_id; END IF;
            IF NEW.hierarchy_id IS NULL THEN NEW.hierarchy_id := wr.hierarchy_id; END IF;
        END IF;
        SELECT level INTO NEW.hierarchy_level FROM equipment_hierarchy WHERE id = NEW.hierarchy_id;
    ELSE
        IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.created_at, NEW.created_by)
           IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level, OLD.created_at, OLD.created_by) THEN
            RAISE EXCEPTION 'Identiteit van een job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        -- D188: indelen in een lot is een eigen handeling. Die wijzigt niets aan plan, uitgifte of uitvoering, ook de teller niet.
        IF NEW.work_request_id IS DISTINCT FROM OLD.work_request_id THEN
            IF coalesce(current_setting('fabriek.job_lot_assignment',true),'') <> 'on' THEN
                RAISE EXCEPTION 'Een batch wisselt alleen van lot via het indelen' USING ERRCODE='55000';
            END IF;
            IF to_jsonb(NEW) - 'work_request_id' - 'sequence' IS DISTINCT FROM to_jsonb(OLD) - 'work_request_id' - 'sequence' THEN
                RAISE EXCEPTION 'Indelen wijzigt alleen het lot van een batch' USING ERRCODE='55000';
            END IF;
            IF OLD.status = 'cancelled' THEN RAISE EXCEPTION 'Een geannuleerde batch deel je niet in' USING ERRCODE='55000'; END IF;
            PERFORM 1 FROM work_request WHERE id IN (OLD.work_request_id, NEW.work_request_id) ORDER BY id FOR UPDATE;
            SELECT * INTO source FROM work_request WHERE id = OLD.work_request_id;
            SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id;
            IF 'direct_lot' IN (source.production_mode, wr.production_mode) THEN
                RAISE EXCEPTION 'Een rechtstreeks lot heeft geen batches; indelen kan niet' USING ERRCODE='55000';
            END IF;
            IF source.status <> 'planned' OR wr.status <> 'planned' THEN
                RAISE EXCEPTION 'De samenstelling van een gevormd of geannuleerd lot ligt vast' USING ERRCODE='55000';
            END IF;
            IF EXISTS (SELECT 1 FROM batch WHERE id = NEW.batch_id AND (lot_id IS NOT NULL OR (status IN ('afgekeurd','vervallen') AND NEW.work_request_id IS NOT NULL))) THEN
                RAISE EXCEPTION 'Deze batch zit al in een gevormd lot of is afgekeurd' USING ERRCODE='55000';
            END IF;
            IF NEW.work_request_id IS NULL THEN RETURN NEW; END IF;
            ctx := planning_release_context(NEW.recipe_release_id);
            PERFORM job_order_lot_match(NEW.id, NEW.work_request_id, NEW.production_order_id, ctx.recipe_version_id);
            RETURN NEW;
        END IF;
        IF NEW.change_no <> OLD.change_no + 1 THEN
            RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
        END IF;
        IF OLD.status IN ('completed','cancelled') THEN
            RAISE EXCEPTION 'Afgeronde of geannuleerde job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
            (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),('dispatched','in_execution'),
             ('in_execution','completed'),('in_execution','cancelled')) THEN
            RAISE EXCEPTION 'Ongeldige statusovergang job order' USING ERRCODE='22023';
        END IF;
        -- 0183: einde van een gestarte job order alleen door de uitvoering zelf (U4).
        IF OLD.status = 'in_execution' AND NEW.status <> OLD.status
           AND coalesce(current_setting('fabriek.execution_end',true),'') <> 'on' THEN
            RAISE EXCEPTION 'Een gestarte job order eindigt alleen via de uitvoering van de batch' USING ERRCODE='55000';
        END IF;
        -- D121: materiële wijziging van vrijgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
        END IF;
        -- D199: het lotcontract ligt vast vanaf de eerste uitgifte; een andere hoeveelheid is een nieuwe planning.
        IF OLD.lot_id IS NOT NULL AND (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id) THEN
            RAISE EXCEPTION 'Recept en hoeveelheid van een uitgegeven lot liggen vast; annuleer het en plan een nieuw lot' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> 'planned' OR (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start)
           IS NOT DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start) THEN
            RETURN NEW;
        END IF;
    END IF;
    -- Serialiseer per toekomstig lot voor de compatibiliteitscontrole.
    IF NEW.work_request_id IS NOT NULL THEN
        SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
        IF wr.status <> 'planned' AND NOT (wr.status = 'lot_issued' AND TG_OP = 'UPDATE') THEN
            RAISE EXCEPTION 'Work request is niet meer in planning' USING ERRCODE='55000';
        END IF;
    END IF;
    SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    IF o.status <> 'released' THEN
        RAISE EXCEPTION 'Productieorder is niet vrijgegeven voor planning' USING ERRCODE='55000';
    END IF;
    ctx := planning_release_context(NEW.recipe_release_id);
    IF ctx.product_id IS NULL THEN RAISE EXCEPTION 'Onbekende receptvrijgave' USING ERRCODE='23503'; END IF;
    IF ctx.product_id <> o.product_id THEN
        RAISE EXCEPTION 'Recept hoort bij een ander product dan de order' USING ERRCODE='23514';
    END IF;
    IF recipe_is_direct_lot(ctx.recipe_version_id) IS DISTINCT FROM (coalesce(wr.production_mode,'batches') = 'direct_lot') THEN
        RAISE EXCEPTION '%', CASE WHEN wr.production_mode = 'direct_lot' THEN 'Kies voor dit lot een recept dat rechtstreeks een lot maakt'
            ELSE 'Dit recept maakt rechtstreeks een lot; plan een lot in plaats van batches' END USING ERRCODE='23514';
    END IF;
    IF wr.production_mode = 'direct_lot' THEN
        IF NEW.recipe_release_id <> wr.norm_recipe_release_id THEN
            RAISE EXCEPTION 'Het recept van een gepland lot ligt vast; annuleer het lot en plan een nieuw lot' USING ERRCODE='23514';
        END IF;
        IF NEW.production_order_id <> wr.production_order_id OR EXISTS (SELECT 1 FROM job_order x WHERE x.work_request_id = wr.id AND x.id <> NEW.id) THEN
            RAISE EXCEPTION 'Een rechtstreeks lot heeft precies één opdracht' USING ERRCODE='23514';
        END IF;
    END IF;
    effective := recipe_effective_release(ctx.master_recipe_id, NEW.planned_start, clock_timestamp());
    IF effective IS DISTINCT FROM ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Receptrevisie is op het geplande begin niet de effectieve vrijgave' USING ERRCODE='23514';
    END IF;
    IF ctx.unit_id IS NULL OR ctx.unit_id <> NEW.measurement_unit_id THEN
        RAISE EXCEPTION 'Eenheid moet de eenheid van de referentieformule zijn; geen omzetting' USING ERRCODE='23514';
    END IF;
    IF NEW.work_request_id IS NOT NULL THEN
        PERFORM job_order_lot_match(NEW.id, NEW.work_request_id, NEW.production_order_id, ctx.recipe_version_id);
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.job_order_batch_link_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkvrijgave' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.lot_id IS NOT NULL AND NEW.lot_id IS DISTINCT FROM OLD.lot_id THEN
        RAISE EXCEPTION 'Lotkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.batch_id IS NOT NULL AND NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
        RAISE EXCEPTION 'Batchkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF (OLD.batch_id IS NULL AND NEW.batch_id IS NOT NULL OR OLD.lot_id IS NULL AND NEW.lot_id IS NOT NULL) AND NOT (OLD.status = 'planned' AND NEW.status = 'dispatched') THEN
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkvrijgave' USING ERRCODE='22023';
    END IF;
    IF NEW.status <> OLD.status AND NEW.status = 'dispatched' AND (CASE WHEN EXISTS (SELECT 1 FROM work_request w WHERE w.id = NEW.work_request_id AND w.production_mode = 'direct_lot')
        THEN NEW.lot_id IS NULL OR NEW.batch_id IS NOT NULL ELSE NEW.batch_id IS NULL OR NEW.lot_id IS NOT NULL END) THEN
        RAISE EXCEPTION 'Uitgegeven job order zonder juiste batch of juist lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_lot_options(p_job uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    -- D199: een rechtstreeks lot bestaat niet uit batches.
    IF EXISTS (SELECT 1 FROM work_request WHERE id=j.work_request_id AND production_mode='direct_lot') THEN
        RETURN jsonb_build_object('current_work_request_id',j.work_request_id,'lots','[]'::jsonb);
    END IF;
    RETURN jsonb_build_object('current_work_request_id',j.work_request_id,
        'lots',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'production_order_code',o.code,'hierarchy_code',h.code,
                'nominal_batch_count',w.nominal_batch_count,
                'batch_count',(SELECT count(*) FROM job_order x WHERE x.work_request_id=w.id AND x.status<>'cancelled')) ORDER BY w.code)
            FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
           WHERE w.status='planned' AND w.production_mode='batches' AND o.product_id=product AND w.id IS DISTINCT FROM j.work_request_id
             AND job_order_lot_permits(actor,p_job,w.id)),'[]'::jsonb));
END $function$;

-- De planner plant een rechtstreeks lot in één keer: werkopdracht (met lotnummer) en de ene uitvoeringsopdracht.
CREATE FUNCTION planning_direct_lot_create(p_order uuid,p_hierarchy uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE request jsonb; job jsonb;
BEGIN
    IF NOT recipe_is_direct_lot((SELECT recipe_version_id FROM recipe_release WHERE id=p_release)) THEN
        RAISE EXCEPTION 'Kies een recept dat rechtstreeks een lot maakt' USING ERRCODE='23514';
    END IF;
    request:=planning_request_create(p_order,p_hierarchy,p_release,NULL,p_description);
    job:=planning_order_job_create(p_order,p_hierarchy,(request->>'id')::uuid,p_release,p_quantity,p_unit,p_start,p_end,1);
    RETURN jsonb_build_object('id',job->'id','code',job->'code','change_no',0,'work_request_id',request->'id',
        'lot_number',(SELECT number FROM lot_number WHERE work_request_id=(request->>'id')::uuid));
END $$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_cancel(p_id uuid, p_expected integer, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'planned' OR j.batch_id IS NOT NULL OR j.lot_id IS NOT NULL THEN
        RAISE EXCEPTION 'Vrijgegeven werk eerst intrekken of annuleren via de werkvrijgave' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    PERFORM direct_lot_request_cancel(j.work_request_id,actor,p_reason);
    RETURN result_no;
END $function$;

-- Met de opdracht vervalt ook de werkopdracht van een rechtstreeks lot; het lotnummer wordt niet opnieuw gebruikt.
CREATE FUNCTION direct_lot_request_cancel(p_request uuid,p_actor uuid,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE;
BEGIN
    SELECT * INTO w FROM work_request WHERE id=p_request AND production_mode='direct_lot' FOR UPDATE;
    IF NOT FOUND THEN RETURN; END IF;
    UPDATE work_request SET status='cancelled',change_no=w.change_no+1 WHERE id=w.id;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (w.id,w.change_no+1,w.status,'cancelled',p_actor,btrim(p_reason));
END $$;

-- Berekende grenzen en hoeveelheden van een rechtstreeks lot: vast, met de lothoeveelheid mee, of later op een weging van dit lot.
CREATE FUNCTION direct_lot_scales(p_version uuid,p_quantity numeric) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH formula AS (SELECT reference_quantity FROM recipe_formula WHERE recipe_version_id=p_version),
    limits AS (
        SELECT s.*,l.target_value,l.lower_value,l.upper_value,s.basis='measured_mass' AS deferred,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN p_quantity END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN f.reference_quantity ELSE s.reference_mass END AS reference,
               CASE s.basis WHEN 'fixed' THEN 'fixed' ELSE 'linear' END AS scaling
          FROM recipe_lot_parameter_scale s JOIN recipe_parameter_limit l
            ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category) CROSS JOIN formula f
         WHERE s.recipe_version_id=p_version
    ), quantities AS (
        SELECT s.*,m.code,m.quantity,m.unit,s.basis='measured_mass' AS deferred,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN p_quantity END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN f.reference_quantity ELSE s.reference_mass END AS reference,
               CASE s.basis WHEN 'fixed' THEN 'fixed' ELSE 'linear' END AS scaling
          FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id CROSS JOIN formula f
         WHERE s.recipe_version_id=p_version
    )
    SELECT jsonb_build_object(
        'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('rule_id',id,'basis',basis,'actual',actual,'reference',reference,'unit_id',mass_unit_id,
                'sources','[]'::jsonb,'category',category,
                'target',CASE WHEN NOT deferred THEN control_recipe_scale(target_value,scaling,actual,reference) END,
                'lower',CASE WHEN NOT deferred THEN control_recipe_scale(lower_value,scaling,actual,reference) END,
                'upper',CASE WHEN NOT deferred THEN control_recipe_scale(upper_value,scaling,actual,reference) END,
                'rounding',CASE WHEN basis='fixed' THEN 'unchanged' ELSE 'half_away_from_zero_6' END,'deferred',deferred)
                ORDER BY parameter_id,category) FROM limits),'[]'::jsonb),
        'quantities',coalesce((SELECT jsonb_agg(jsonb_build_object('material_requirement_id',material_requirement_id,'code',code,'basis',basis,
                'aggregation',aggregation,'deferred',deferred,'source_quantity',quantity,'unit',unit,'actual',actual,'reference',reference,
                'quantity',CASE WHEN NOT deferred THEN control_recipe_scale(quantity,scaling,actual,reference) END) ORDER BY code) FROM quantities),'[]'::jsonb))
$$;

-- Wat de uitgifte van een rechtstreeks lot nog tegenhoudt, naast de gewone controles.
CREATE FUNCTION direct_lot_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; version uuid; b text[]:='{}'; scales jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT EXISTS (SELECT 1 FROM work_request WHERE id=j.work_request_id AND production_mode='direct_lot') THEN RETURN b; END IF;
    SELECT recipe_version_id INTO version FROM recipe_release WHERE id=j.recipe_release_id;
    IF NOT EXISTS (SELECT 1 FROM lot_number WHERE work_request_id=j.work_request_id) THEN b:=array_append(b,'lot_number_missing'); END IF;
    IF NOT recipe_is_direct_lot(version) OR EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(version))
       OR lot_procedure_structure(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_requirements(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_parameters(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_materials(j.recipe_release_id,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR lot_procedure_parameter_identities(j.recipe_release_id) IS NULL THEN
        b:=array_append(b,'direct_lot_contract_invalid');
    ELSE
        BEGIN
            scales:=direct_lot_scales(version,j.planned_quantity);
            IF EXISTS (SELECT 1 FROM jsonb_array_elements(scales->'quantities') q WHERE NOT (q->>'deferred')::boolean AND coalesce((q->>'quantity')::numeric,0)<=0) THEN
                b:=array_append(b,'direct_lot_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN b:=array_append(b,'direct_lot_calculation_failed');
        END;
    END IF;
    RETURN b;
END $$;

-- Eerste uitgifte: het lot ontstaat met zijn uitgegeven nummer en een bevroren lotcontract. Alles in de transactie van de uitgifte.
CREATE FUNCTION direct_lot_create(p_job uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; r recipe_release%ROWTYPE; product uuid; target uuid:=gen_random_uuid(); number_ text; no integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    IF w.production_mode IS DISTINCT FROM 'direct_lot' OR w.status<>'planned' OR j.lot_id IS NOT NULL OR p_actor IS NULL THEN
        RAISE EXCEPTION 'Alleen een gepland rechtstreeks lot krijgt bij uitgifte een lot' USING ERRCODE='55000';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    SELECT * INTO r FROM recipe_release WHERE id=j.recipe_release_id;
    number_:=lot_number_for(w.id,NULL);
    IF number_ IS NULL THEN RAISE EXCEPTION 'Dit lot heeft geen lotnummer' USING ERRCODE='55000'; END IF;
    INSERT INTO lot(id,lotnummer,direct_product_id) VALUES (target,number_,product);
    PERFORM set_config('fabriek.lot_number_request','',true);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request x SET status='lot_issued',lot_id=target,change_no=x.change_no+1 WHERE x.id=w.id RETURNING x.change_no INTO no;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by) VALUES (w.id,no,'planned','lot_issued',p_actor);
    RETURN target;
END $$;

CREATE FUNCTION direct_lot_contract_capture(p_job uuid,p_actor uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; r recipe_release%ROWTYPE; product uuid; moment timestamptz:=clock_timestamp();
    structure jsonb; scales jsonb; candidate jsonb; rules jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO r FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF cardinality(direct_lot_findings(p_job))>0 THEN
        RAISE EXCEPTION 'Lotcontract geblokkeerd: %',array_to_string(direct_lot_findings(p_job),', ') USING ERRCODE='55000';
    END IF;
    structure:=lot_procedure_structure(r.id,NULL);
    scales:=direct_lot_scales(r.recipe_version_id,j.planned_quantity);
    SELECT coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('occurrence_id',p.procedural_element_id) ORDER BY s.parameter_id,s.category),'[]'::jsonb) INTO rules
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON (p.recipe_version_id,p.id)=(s.recipe_version_id,s.parameter_id)
     WHERE s.recipe_version_id=r.recipe_version_id;
    candidate:=jsonb_build_object('production_mode','direct_lot','request_id',w.id,'measurement_cutoff',moment,
        'original_release_id',r.id,'selected_release_id',r.id,'recipe_version_id',r.recipe_version_id,'review_round_id',r.round_id,
        'source_evidence',jsonb_build_object('request_id',w.id,'request_change_no',w.change_no,'original_release_id',r.id,'product_id',product,'jobs','[]'::jsonb,
            'direct_job',jsonb_build_object('job_id',j.id,'planned_quantity',j.planned_quantity,'measurement_unit_id',j.measurement_unit_id)),
        'formation',NULL,'lot_applications',structure->'lot_steps',
        'requirements',lot_procedure_requirements(r.id,NULL),'parameters',lot_procedure_parameters(r.id,NULL),'materials',lot_procedure_materials(r.id,NULL),
        'parameter_identities',lot_procedure_parameter_identities(r.id),'scale_rules',rules,'formation_limits',scales->'limits',
        'material_quantities',scales->'quantities','procedure_evidence',jsonb_build_object('blockers','[]'::jsonb),'scale_evidence',NULL);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,approval_required,composition,lot_route,formed_by,formed_at)
    VALUES (w.lot_id,w.id,NULL,0,false,'[]'::jsonb,(SELECT jsonb_agg(x.item->>'step_code' ORDER BY x.pos) FROM jsonb_array_elements(structure->'lot_steps') WITH ORDINALITY x(item,pos)),p_actor,moment);
    INSERT INTO lot_contract_snapshot(lot_id,work_request_id,original_release_id,selected_release_id,recipe_version_id,review_round_id,measurement_cutoff,evidence)
    VALUES (w.lot_id,w.id,r.id,r.id,r.recipe_version_id,r.round_id,moment,
        jsonb_build_object('status','projected','formation_authorized',false,'blockers','[]'::jsonb,'candidate',candidate));
    PERFORM lot_contract_application_capture(w.lot_id);
END $$;

-- Een lot zonder batches heeft geen norm en geen samenstelling; dat is alleen toegestaan voor rechtstreekse lots.
ALTER TABLE lot_control_recipe ALTER COLUMN nominal_batch_count DROP NOT NULL,
    DROP CONSTRAINT lot_control_recipe_actual_batch_count_check,DROP CONSTRAINT lot_control_recipe_composition_check,
    ADD CONSTRAINT lot_control_recipe_actual_batch_count_check CHECK (actual_batch_count BETWEEN 0 AND 50 AND (actual_batch_count=0)=(nominal_batch_count IS NULL)),
    ADD CONSTRAINT lot_control_recipe_composition_check CHECK (jsonb_typeof(composition)='array' AND (jsonb_array_length(composition)=0)=(actual_batch_count=0)),
    ADD CONSTRAINT lot_control_recipe_direct_check CHECK (nominal_batch_count IS NOT NULL OR (deviation_reason IS NULL AND approved_by IS NULL AND NOT approval_required));
ALTER TABLE lot_contract_snapshot ALTER COLUMN formation_binding_id DROP NOT NULL,ALTER COLUMN formation_registration_id DROP NOT NULL,
    ADD CONSTRAINT lot_contract_snapshot_formation_pair CHECK ((formation_binding_id IS NULL)=(formation_registration_id IS NULL));

-- Een direct lot krijgt nooit batches, en zijn product staat vast.
CREATE FUNCTION direct_lot_member_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_TABLE_NAME='lot' THEN
        IF NEW.direct_product_id IS DISTINCT FROM OLD.direct_product_id THEN RAISE EXCEPTION 'De productiewijze van een lot ligt vast' USING ERRCODE='55000'; END IF;
    ELSIF NEW.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM lot WHERE id=NEW.lot_id AND direct_product_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Dit lot is rechtstreeks gemaakt en heeft geen batches' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER direct_lot_member_guard BEFORE INSERT OR UPDATE OF lot_id ON batch FOR EACH ROW EXECUTE FUNCTION direct_lot_member_guard();
CREATE TRIGGER direct_lot_mode_guard BEFORE UPDATE OF direct_product_id ON lot FOR EACH ROW EXECUTE FUNCTION direct_lot_member_guard();
-- Direct lot en bewijs horen bij elkaar: zonder uitgegeven werkopdracht en lotcontract bestaat het niet.
CREATE FUNCTION direct_lot_evidence_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.direct_product_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id=w.id AND j.lot_id=NEW.id
            JOIN production_order o ON o.id=w.production_order_id AND o.product_id=NEW.direct_product_id JOIN lot_contract_snapshot s ON s.lot_id=NEW.id AND s.work_request_id=w.id
            WHERE w.lot_id=NEW.id AND w.production_mode='direct_lot') THEN
        RAISE EXCEPTION 'Rechtstreeks lot % zonder uitgifte en lotcontract',NEW.lotnummer USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER direct_lot_evidence_required AFTER INSERT ON lot DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION direct_lot_evidence_required();

CREATE OR REPLACE FUNCTION fabriek.lot_contract_snapshot_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE contract jsonb:=NEW.evidence->'candidate'; sources jsonb; formation jsonb;
    parent lot_control_recipe%ROWTYPE; request work_request%ROWTYPE; binding recipe_step_binding%ROWTYPE;
    source_count integer; unique_batches integer; unique_jobs integer; actual_count integer;
    source_revisions jsonb; formed_revisions jsonb; direct boolean;
BEGIN
    IF NEW.evidence->>'status' IS DISTINCT FROM 'projected'
       OR NEW.evidence->'formation_authorized' IS DISTINCT FROM 'false'::jsonb
       OR NEW.evidence->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR jsonb_typeof(contract) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Onbewezen lotcontract' USING ERRCODE='23514';
    END IF;
    sources:=contract->'source_evidence';
    SELECT production_mode='direct_lot' INTO direct FROM work_request WHERE id=NEW.work_request_id;
    -- D199: een rechtstreeks lot heeft geen vorming; dat staat zowel in de werkopdracht als in het bevroren contract.
    IF direct IS DISTINCT FROM (contract->>'production_mode' IS NOT DISTINCT FROM 'direct_lot') OR direct IS DISTINCT FROM (NEW.formation_binding_id IS NULL) THEN
        RAISE EXCEPTION 'Productiewijze van het lotcontract wijkt af' USING ERRCODE='23514';
    END IF;
    formation:=contract->'formation';
    IF jsonb_typeof(sources->'jobs') IS DISTINCT FROM 'array'
       OR jsonb_typeof(formation) IS DISTINCT FROM (CASE WHEN direct THEN 'null' ELSE 'object' END)
       OR jsonb_typeof(contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'formation_limits') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'scale_rules') IS DISTINCT FROM 'array'
       OR contract->'procedure_evidence'->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Onvolledig lotcontract' USING ERRCODE='23514';
    END IF;
    IF ROW(contract->>'request_id',contract->>'original_release_id',contract->>'selected_release_id',
           contract->>'recipe_version_id',contract->>'review_round_id',
           formation->>'step_binding_id',(contract->>'measurement_cutoff')::timestamptz)
       IS DISTINCT FROM ROW(NEW.work_request_id::text,NEW.original_release_id::text,NEW.selected_release_id::text,
           NEW.recipe_version_id::text,NEW.review_round_id::text,
           NEW.formation_binding_id::text,NEW.measurement_cutoff) THEN
        RAISE EXCEPTION 'Lotcontractidentiteit wijkt af' USING ERRCODE='23514';
    END IF;
    SELECT * INTO parent FROM lot_control_recipe WHERE lot_id=NEW.lot_id;
    SELECT * INTO request FROM work_request WHERE id=NEW.work_request_id;
    SELECT * INTO binding FROM recipe_step_binding WHERE id=NEW.formation_binding_id AND recipe_version_id=NEW.recipe_version_id;
    IF parent.work_request_id IS DISTINCT FROM NEW.work_request_id
       OR request.lot_id IS DISTINCT FROM NEW.lot_id OR request.status IS DISTINCT FROM (CASE WHEN direct THEN 'lot_issued' ELSE 'lot_formed' END)
       OR request.norm_recipe_release_id IS DISTINCT FROM NEW.original_release_id
       OR sources->>'request_id' IS DISTINCT FROM NEW.work_request_id::text
       OR sources->>'original_release_id' IS DISTINCT FROM NEW.original_release_id::text
       OR (sources->>'request_change_no')::integer+(CASE WHEN direct THEN 0 ELSE 1 END) IS DISTINCT FROM request.change_no
       OR NEW.measurement_cutoff>parent.formed_at
       OR NEW.recorded_at<parent.formed_at OR NEW.recorded_at>clock_timestamp() THEN
        RAISE EXCEPTION 'Lotcontract hoort niet bij het gevormde work request' USING ERRCODE='23514';
    END IF;
    IF direct THEN
        IF NOT EXISTS (SELECT 1 FROM recipe_release r WHERE (r.id,r.recipe_version_id,r.round_id)=(NEW.selected_release_id,NEW.recipe_version_id,NEW.review_round_id))
           OR NOT recipe_is_direct_lot(NEW.recipe_version_id) OR parent.actual_batch_count<>0 OR sources->'jobs' IS DISTINCT FROM '[]'::jsonb
           OR EXISTS (SELECT 1 FROM batch WHERE lot_id=NEW.lot_id)
           OR NOT EXISTS (SELECT 1 FROM job_order j JOIN production_order o ON o.id=j.production_order_id JOIN lot l ON l.id=NEW.lot_id AND l.direct_product_id=o.product_id
                WHERE j.id::text=sources->'direct_job'->>'job_id' AND j.work_request_id=NEW.work_request_id AND j.lot_id=NEW.lot_id AND j.recipe_release_id=NEW.selected_release_id
                  AND j.planned_quantity=(sources->'direct_job'->>'planned_quantity')::numeric AND j.measurement_unit_id::text=sources->'direct_job'->>'measurement_unit_id'
                  AND contract->'formation_limits'=direct_lot_scales(NEW.recipe_version_id,j.planned_quantity)->'limits'
                  AND contract->'material_quantities'=direct_lot_scales(NEW.recipe_version_id,j.planned_quantity)->'quantities') THEN
            RAISE EXCEPTION 'Contract van een rechtstreeks lot wijkt af van de uitgifte' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_release r WHERE (r.id,r.recipe_version_id,r.round_id)
                   =(NEW.selected_release_id,NEW.recipe_version_id,NEW.review_round_id))
       OR NOT EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE (f.recipe_version_id,f.step_binding_id)
                      =(NEW.recipe_version_id,NEW.formation_binding_id))
       OR binding.execution_level IS DISTINCT FROM 'lot'
       OR formation->>'occurrence_id' IS DISTINCT FROM binding.procedural_element_id::text
       OR formation->>'step_id' IS DISTINCT FROM binding.processtap_id::text
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(contract->'lot_applications') x
                      WHERE x->>'source_step_id'=NEW.formation_binding_id::text
                        AND x->>'occurrence_id'=binding.procedural_element_id::text)
       OR NOT EXISTS (SELECT 1 FROM stapregistratie a WHERE a.id=NEW.formation_registration_id
                      AND a.lot_id=NEW.lot_id AND a.batch_id IS NULL
                      AND a.processtap_id=binding.processtap_id AND a.poging=1) THEN
        RAISE EXCEPTION 'Lotcontract heeft geen exacte vormingsregistratie' USING ERRCODE='23514';
    END IF;
    SELECT count(*),count(DISTINCT x->>'batch_id'),count(DISTINCT x->>'job_id'),
           jsonb_agg(jsonb_build_array(x->>'revision_id',x->>'revision_release_id') ORDER BY x->>'revision_id',x->>'revision_release_id')
      INTO source_count,unique_batches,unique_jobs,source_revisions
      FROM jsonb_array_elements(sources->'jobs') x;
    SELECT count(*) INTO actual_count FROM batch WHERE lot_id=NEW.lot_id;
    SELECT jsonb_agg(jsonb_build_array(x->>'control_recipe_revision_id',x->>'recipe_release_id')
                     ORDER BY x->>'control_recipe_revision_id',x->>'recipe_release_id')
      INTO formed_revisions FROM jsonb_array_elements(parent.composition) x;
    IF source_count IS DISTINCT FROM parent.actual_batch_count
       OR unique_batches<>source_count OR unique_jobs<>source_count OR actual_count<>source_count
       OR source_revisions IS DISTINCT FROM formed_revisions
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(sources->'jobs') x
           WHERE NOT EXISTS (
               SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
               JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
               JOIN control_recipe_revision r ON r.control_recipe_id=c.id AND r.id=(x->>'revision_id')::uuid
               WHERE j.id=(x->>'job_id')::uuid AND j.work_request_id=NEW.work_request_id
                 AND b.id=(x->>'batch_id')::uuid AND b.lot_id=NEW.lot_id
                 AND j.status='completed' AND j.recipe_release_id=r.recipe_release_id
                 AND r.recipe_release_id=(x->>'revision_release_id')::uuid
                 AND r.recipe_version_id=(x->>'recipe_version_id')::uuid
           )
       ) THEN
        RAISE EXCEPTION 'Lotcontract heeft afwijkende deelnemers of bronrevisies' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_attempt_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    registration stapregistratie%ROWTYPE; prior_count bigint; prior_max integer; prior_open boolean;
BEGIN
    SELECT * INTO target FROM lot_contract_application WHERE id=NEW.application_id;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id FOR UPDATE;
    SELECT * INTO registration FROM stapregistratie WHERE id=NEW.registration_id;
    IF snapshot.lot_id IS NULL OR registration.id IS NULL
       OR registration.lot_id IS DISTINCT FROM snapshot.lot_id OR registration.batch_id IS NOT NULL
       OR registration.processtap_id::text IS DISTINCT FROM target.application->>'step_id'
       OR registration.poging IS DISTINCT FROM NEW.attempt_no
       OR registration.gestart_op<snapshot.measurement_cutoff THEN
        RAISE EXCEPTION 'Lotpoging past niet bij exacte toepassing en registratie' USING ERRCODE='23514';
    END IF;
    IF coalesce(NEW.registration_id=snapshot.formation_registration_id,false) IS DISTINCT FROM
       coalesce(target.recipe_binding_id=snapshot.formation_binding_id AND NEW.attempt_no=1,false) THEN
        RAISE EXCEPTION 'Lotpoging wijkt af van de exacte vormingsregistratie' USING ERRCODE='23514';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.registration_id
               OR (application_id=NEW.application_id AND attempt_no=NEW.attempt_no)) THEN
        RAISE EXCEPTION 'Dubbele lotpoging of registratie' USING ERRCODE='23505';
    END IF;
    IF EXISTS (
        SELECT 1 FROM stapregistratie r WHERE r.lot_id=target.lot_id
          AND r.processtap_id=registration.processtap_id AND r.id<>registration.id
          AND NOT EXISTS (
              SELECT 1 FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id
              WHERE x.registration_id=r.id AND a.lot_id=target.lot_id
                AND a.application->>'step_id'=registration.processtap_id::text AND x.attempt_no=r.poging
          )
    ) THEN
        RAISE EXCEPTION 'Onbekende lotpoginghistorie' USING ERRCODE='23514';
    END IF;
    SELECT count(*),max(x.attempt_no),coalesce(bool_or(r.status='open'),false)
      INTO prior_count,prior_max,prior_open
      FROM lot_contract_attempt x JOIN stapregistratie r ON r.id=x.registration_id
      WHERE x.application_id=NEW.application_id;
    IF prior_open OR prior_count<>coalesce(prior_max,0)
       OR NEW.attempt_no::bigint<>coalesce(prior_max,0)::bigint+1 THEN
        RAISE EXCEPTION 'Lotpoging vereist een aaneengesloten afgesloten historie' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_registration_parameters(p_registration uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE contract jsonb; target lot_contract_application%ROWTYPE; attempt lot_contract_attempt%ROWTYPE;
    snapshot lot_contract_snapshot%ROWTYPE; parameters jsonb;
BEGIN
    SELECT * INTO attempt FROM lot_contract_attempt WHERE registration_id=p_registration;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=attempt.application_id;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    IF snapshot.lot_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM stapregistratie r WHERE r.id=p_registration AND r.lot_id=target.lot_id
          AND r.batch_id IS NULL AND r.processtap_id::text=target.application->>'step_id'
          AND r.poging=attempt.attempt_no AND r.gestart_op>=snapshot.measurement_cutoff
    ) OR coalesce(p_registration=snapshot.formation_registration_id,false) IS DISTINCT FROM
          coalesce(target.recipe_binding_id=snapshot.formation_binding_id AND attempt.attempt_no=1,false) THEN
        RETURN NULL;
    END IF;
    contract:=snapshot.evidence->'candidate';
    IF target.recipe_occurrence_id::text IS DISTINCT FROM target.application->>'occurrence_id'
       OR target.recipe_binding_id::text IS DISTINCT FROM target.application->>'source_step_id'
       OR contract->>'selected_release_id' IS DISTINCT FROM snapshot.selected_release_id::text
       OR contract->>'recipe_version_id' IS DISTINCT FROM snapshot.recipe_version_id::text THEN
        RETURN NULL;
    END IF;
    parameters:=lot_contract_frozen_application_parameters(contract,target.position,target.application);
    IF parameters IS NULL THEN RETURN NULL; END IF;
    RETURN jsonb_build_object('lot_id',target.lot_id,'application_id',target.id,
        'registration_id',p_registration,'attempt_no',attempt.attempt_no,
        'selected_release_id',snapshot.selected_release_id,'parameters',parameters);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF j.work_request_id IS NOT NULL AND w.status NOT IN ('planned','lot_issued') THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    -- 0175: de Control Recipe moet afleidbaar zijn (geen terugval, D124/C3).
    RETURN b||planning_resource_findings(p_job,true)||control_recipe_blockers(p_job)||direct_lot_findings(p_job);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_confirmed(p_request uuid, p_jobs uuid[], p_expected uuid[], p_rush boolean, p_reason text, p_valid_until timestamp with time zone, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; prev work_release_request%ROWTYPE; jid uuid; b text[]; ok uuid[]:='{}';
    j job_order%ROWTYPE; o production_order%ROWTYPE; bid uuid; num text; n integer; did uuid; dno integer;
    items jsonb:='[]'; lid uuid; lnum text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL OR p_rush IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en spoedkeuze vereist' USING ERRCODE='22023'; END IF;
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x)
       OR p_expected IS NULL OR NOT (p_expected <@ p_jobs) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders en de verwachte vrij te geven set' USING ERRCODE='22023';
    END IF;
    -- Herhaald verzoek: dezelfde persoon en selectie, opnieuw bevestigd; geen nieuwe uitgifte.
    SELECT * INTO prev FROM work_release_request WHERE id=p_request;
    IF FOUND THEN
        IF prev.requested_by<>actor OR NOT (prev.job_order_ids @> p_jobs AND prev.job_order_ids <@ p_jobs) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander vrijgaveverzoek' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        SELECT jsonb_agg(jsonb_build_object('job_order_id',i.job_order_id,'outcome',i.outcome,'blockers',to_jsonb(i.blockers),
                 'batchnummer',(SELECT batchnummer FROM batch x JOIN job_dispatch d ON d.batch_id=x.id WHERE d.id=i.dispatch_id),
                 'lotnummer',(SELECT lotnummer FROM lot x JOIN job_dispatch d ON d.lot_id=x.id WHERE d.id=i.dispatch_id))
                 ORDER BY i.job_order_id) INTO items
          FROM work_release_request_item i WHERE i.request_id=p_request;
        RETURN jsonb_build_object('status','replayed','items',items);
    END IF;
    IF p_rush AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Spoedvrijgave vereist een reden' USING ERRCODE='23514';
    END IF;
    IF p_valid_until IS NOT NULL AND (NOT isfinite(p_valid_until) OR p_valid_until<=clock_timestamp()) THEN
        RAISE EXCEPTION 'Geldig tot moet in de toekomst liggen' USING ERRCODE='22023';
    END IF;
    -- Vaste lockvolgorde: orders, work requests, job orders (oplopend ID).
    PERFORM 1 FROM production_order WHERE id IN (SELECT j2.production_order_id FROM job_order j2 WHERE j2.id=ANY(p_jobs)
        UNION SELECT w2.production_order_id FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (SELECT work_request_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    -- Ook bij hervrijgave komt de bestaande batch vóór de job order.
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM lot WHERE id IN (SELECT lot_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j2 ON j2.id=x JOIN production_order o2 ON o2.id=j2.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(j2.hierarchy_id),o2.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        IF cardinality(work_release_blockers(jid,actor))=0 THEN ok:=ok||jid; END IF;
    END LOOP;
    IF NOT (ok @> p_expected AND ok <@ p_expected) THEN
        RAISE EXCEPTION 'Uitkomst wijkt af van de controle; controleer de selectie opnieuw' USING ERRCODE='40001';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO work_release_request(id,requested_by,rush,reason,valid_until,job_order_ids)
    VALUES (p_request,actor,p_rush,nullif(btrim(p_reason),''),p_valid_until,p_jobs);
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        IF cardinality(b)>0 THEN
            INSERT INTO work_release_request_item(request_id,job_order_id,outcome,blockers) VALUES (p_request,jid,'blocked',b);
            items:=items||jsonb_build_object('job_order_id',jid,'outcome','blocked','blockers',to_jsonb(b));
            CONTINUE;
        END IF;
        SELECT * INTO j FROM job_order WHERE id=jid;
        SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
        bid:=NULL; num:=NULL; lid:=NULL; lnum:=NULL;
        IF EXISTS (SELECT 1 FROM work_request WHERE id=j.work_request_id AND production_mode='direct_lot') THEN
            -- D199: bij de eerste uitgifte ontstaat het lot, bij een volgende blijft het hetzelfde lot met hetzelfde contract.
            lid:=coalesce(j.lot_id,direct_lot_create(jid,actor));
            SELECT lotnummer INTO lnum FROM lot WHERE id=lid;
        ELSIF j.batch_id IS NULL THEN
            num:=work_release_next_batchnumber();
            INSERT INTO batch(batchnummer,bron,status,geplande_dag,product_id,opmerking,gepland_door)
            VALUES (num,'planner','gepland',(j.planned_start AT TIME ZONE fabriekstijdzone())::date,o.product_id,'Werkvrijgave '||j.code,actor)
            RETURNING id INTO bid;
        ELSE
            bid:=j.batch_id;
            SELECT batchnummer INTO num FROM batch WHERE id=bid;
            UPDATE batch SET geplande_dag=(j.planned_start AT TIME ZONE fabriekstijdzone())::date
             WHERE id=bid AND geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date;
        END IF;
        UPDATE job_order SET status='dispatched',batch_id=bid,lot_id=lid,change_no=j.change_no+1 WHERE id=jid RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (jid,n,'planned','dispatched',actor,nullif(btrim(p_reason),''));
        SELECT coalesce(max(dispatch_no),0)+1 INTO dno FROM job_dispatch WHERE job_order_id=jid;
        INSERT INTO job_dispatch(job_order_id,dispatch_no,request_id,batch_id,lot_id,released_by,valid_until,rush,reason,job_change_no,
            recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end)
        VALUES (jid,dno,p_request,bid,lid,actor,p_valid_until,p_rush,nullif(btrim(p_reason),''),n,
            j.recipe_release_id,j.planned_quantity,j.measurement_unit_id,j.planned_start,j.planned_end) RETURNING id INTO did;
        -- 0175: vrijgavebaseline van de Control Recipe in dezelfde transactie (D124/C1).
        IF lid IS NULL THEN PERFORM control_recipe_derive(jid,did,actor);
        ELSIF j.lot_id IS NULL THEN PERFORM direct_lot_contract_capture(jid,actor); END IF;
        INSERT INTO work_release_request_item(request_id,job_order_id,outcome,dispatch_id) VALUES (p_request,jid,'released',did);
        items:=items||jsonb_build_object('job_order_id',jid,'outcome','released','blockers','[]'::jsonb,'batchnummer',num,'lotnummer',lnum);
    END LOOP;
    RETURN jsonb_build_object('status','completed','items',items);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_lock(p_job uuid, p_expected integer)
 RETURNS fabriek.job_order
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    -- Work request en productieorder beschermen de batchkoppeling bij werkvrijgave.
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    PERFORM 1 FROM lot WHERE id=(SELECT lot_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.revoke',planning_area_code(j.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele intrekkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF j.status IN ('in_execution','completed') THEN
        RAISE EXCEPTION 'Gestart werk loopt via de gecontroleerde uitvoeringsprocessen, niet via intrekking' USING ERRCODE='55000';
    END IF;
    RETURN j;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_confirmed(p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'dispatched' THEN RAISE EXCEPTION 'Alleen vrijgegeven werk wordt ingetrokken' USING ERRCODE='55000'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekking vereist een reden' USING ERRCODE='23514'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    d:=job_order_active_dispatch(p_job);
    INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
    UPDATE job_order SET status='planned',change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    RETURN jsonb_build_object('status','revoked','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id),'lotnummer',(SELECT lotnummer FROM lot WHERE id=j.lot_id));
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_cancel_confirmed(p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF num_nonnulls(j.batch_id,j.lot_id)=0 OR j.status NOT IN ('planned','dispatched') THEN
        RAISE EXCEPTION 'Alleen vrijgegeven of eerder vrijgegeven werk wordt zo geannuleerd' USING ERRCODE='55000';
    END IF;
    IF length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Annulering vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    n:=j.change_no;
    IF j.status='dispatched' THEN
        d:=job_order_active_dispatch(p_job);
        INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
        UPDATE job_order SET status='planned',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    END IF;
    UPDATE job_order SET status='cancelled',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'planned','cancelled',actor,btrim(p_reason));
    UPDATE batch SET status='vervallen',vervallen_reden=btrim(p_reason) WHERE id=j.batch_id;
    IF j.lot_id IS NOT NULL THEN
        PERFORM direct_lot_request_cancel(j.work_request_id,actor,p_reason);
        UPDATE lot SET status='vervallen' WHERE id=j.lot_id;
    END IF;
    RETURN jsonb_build_object('status','cancelled','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id),'lotnummer',(SELECT lotnummer FROM lot WHERE id=j.lot_id));
END $function$;

-- ---------------------------------------------------------------------
-- Uitvoeren: de eerste stap toetst de uitgifte, daarna volgt het lot zijn lotcontract zoals elk ander lot.
-- ---------------------------------------------------------------------
-- Alleen ja/nee: is dit lot uitgegeven, niet verlopen, op de geplande dag en met een geldig recept? Andere lots: ja.
CREATE FUNCTION direct_lot_startable(p_lot uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE lot_id=p_lot;
    IF NOT FOUND THEN RETURN NOT EXISTS (SELECT 1 FROM lot WHERE id=p_lot AND direct_product_id IS NOT NULL); END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold h WHERE h.lot_id=p_lot AND h.released_at IS NULL) THEN RETURN false; END IF;
    IF j.status IN ('in_execution','completed') THEN RETURN true; END IF;
    IF j.status<>'dispatched' THEN RETURN false; END IF;
    d:=job_order_active_dispatch(j.id);
    RETURN d.id IS NOT NULL AND (d.valid_until IS NULL OR d.valid_until>now())
       AND ((j.planned_start AT TIME ZONE fabriekstijdzone())::date<=(now() AT TIME ZONE fabriekstijdzone())::date OR lot_advanced(p_lot))
       AND NOT EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id AND w.withdrawn_at<=now());
END $$;

CREATE FUNCTION direct_lot_start(p_lot uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE l lot%ROWTYPE; j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO l FROM lot WHERE id=p_lot;
    IF l.direct_product_id IS NULL THEN RETURN; END IF;
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'Lotregistratie vereist READ COMMITTED' USING ERRCODE='25001'; END IF;
    SELECT * INTO l FROM lot WHERE id=p_lot FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE lot_id=p_lot FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Lot % heeft geen opdracht',l.lotnummer USING ERRCODE='55000'; END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold h WHERE h.lot_id=p_lot AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Lot % wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF j.status IN ('in_execution','completed') THEN RETURN; END IF;
    d:=job_order_active_dispatch(j.id);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RAISE EXCEPTION 'Lot % is niet (meer) uitgegeven en kan niet starten',l.lotnummer USING ERRCODE='55000'; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=clock_timestamp() THEN RAISE EXCEPTION 'Werkuitgifte van lot % is verlopen',l.lotnummer USING ERRCODE='55000'; END IF;
    IF (j.planned_start AT TIME ZONE fabriekstijdzone())::date>(clock_timestamp() AT TIME ZONE fabriekstijdzone())::date AND NOT lot_advanced(p_lot) THEN
        RAISE EXCEPTION 'Lot % staat pas later gepland en kan nog niet starten',l.lotnummer USING ERRCODE='55000';
    END IF;
    -- Zelfde receptslot als het intrekken van een recept.
    PERFORM 1 FROM master_recipe WHERE id=(SELECT master_recipe_id FROM recipe_release WHERE id=d.recipe_release_id) FOR SHARE;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id) THEN
        RAISE EXCEPTION 'Recept van lot % is ingetrokken; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        RAISE EXCEPTION 'Een gepland middel van lot % is geblokkeerd; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    actor:=execution_transaction_actor();
    UPDATE job_order SET status='in_execution',change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by) VALUES (j.id,n,'dispatched','in_execution',actor);
END $$;

-- Einde van de opdracht: gereed na de laatste stap (en keuring), geannuleerd als Kwaliteit het lot afkeurt. Herwerk heropent de opdracht niet.
CREATE FUNCTION direct_lot_end() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; target text; n integer;
BEGIN
    IF NEW.direct_product_id IS NULL OR NEW.status=OLD.status OR NEW.status NOT IN ('gereed','geblokkeerd') THEN RETURN NULL; END IF;
    SELECT * INTO j FROM job_order WHERE lot_id=NEW.id FOR UPDATE;
    IF j.status IS DISTINCT FROM 'in_execution' THEN RETURN NULL; END IF;
    actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
    -- Na een keuring eindigt de opdracht op naam van wie in deze handeling besliste (met wachtwoord bevestigd).
    IF actor IS NULL THEN
        SELECT k.besloten_door INTO actor FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
         WHERE r.lot_id=NEW.id AND k.besloten_op=now() AND k.status=CASE NEW.status WHEN 'gereed' THEN 'vrijgegeven' ELSE 'afgekeurd' END LIMIT 1;
    END IF;
    IF actor IS NULL THEN RETURN NULL; END IF;
    target:=CASE NEW.status WHEN 'gereed' THEN 'completed' ELSE 'cancelled' END;
    PERFORM set_config('fabriek.execution_end','on',true);
    UPDATE job_order SET status=target,change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    PERFORM set_config('fabriek.execution_end','',true);
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (j.id,n,'in_execution',target,actor,CASE WHEN target='cancelled' THEN 'Lot afgekeurd door Kwaliteit' END);
    RETURN NULL;
END $$;
CREATE TRIGGER direct_lot_end AFTER UPDATE OF status ON lot FOR EACH ROW EXECUTE FUNCTION direct_lot_end();

-- Voor welke producten iemand bevoegd moet zijn bij een lot: die van alle batches, of het product van een rechtstreeks lot.
CREATE FUNCTION lot_scope_products(p_lot uuid) RETURNS TABLE(product_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.product_id FROM batch b WHERE b.lot_id=p_lot
    UNION
    SELECT l.direct_product_id FROM lot l WHERE l.id=p_lot AND l.direct_product_id IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION fabriek.start_geplande_batch()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_batch batch%ROWTYPE; v_revision uuid; v_step control_recipe_step%ROWTYPE; v_eerste uuid; v_eerste_snapshot uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN PERFORM direct_lot_start(NEW.lot_id); RETURN NEW; END IF;
    -- Een wachtend rijslot vernieuwt een vaste transactiesnapshot niet.
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Batchregistratie vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    SELECT * INTO v_batch FROM batch WHERE id=NEW.batch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
    -- De baseline wijzigt onder batchslot. Net als bij MOC komt het job-orderslot vóór het CR-slot.
    PERFORM 1 FROM job_order WHERE batch_id=NEW.batch_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE;
    v_revision:=control_recipe_current_revision(NEW.batch_id);

    IF NEW.control_recipe_step_id IS NOT NULL OR NEW.procedural_element_id IS NOT NULL THEN
        SELECT s.* INTO v_step FROM control_recipe_step s
          JOIN control_recipe_revision r ON r.id=s.revision_id
          JOIN control_recipe c ON c.id=r.control_recipe_id AND c.batch_id=NEW.batch_id
          JOIN recipe_procedural_element p ON p.id=s.procedural_element_id AND p.recipe_version_id=r.recipe_version_id
         WHERE s.id=NEW.control_recipe_step_id AND p.kind='phase';
        IF NOT FOUND OR NEW.lot_id IS NOT NULL
           OR v_step.procedural_element_id IS DISTINCT FROM NEW.procedural_element_id
           OR v_step.processtap_id IS DISTINCT FROM NEW.processtap_id
           OR v_step.execution_level IS DISTINCT FROM 'batch' THEN
            RAISE EXCEPTION 'Ongeldige batchtoepassingsidentiteit' USING ERRCODE='23514';
        END IF;
        IF v_step.revision_id IS DISTINCT FROM v_revision THEN
            RAISE EXCEPTION 'Control Recipe-revisie is ondertussen gewijzigd' USING ERRCODE='40001';
        END IF;
    ELSE
        IF control_recipe_repeats_step(v_revision) THEN
            RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
        END IF;
        -- Een oude client mag dezelfde eenduidige toepassing vervolgen. Wisseling van
        -- logische identiteit of terugval naar een route zonder exact bewijs is een conflict.
        IF EXISTS (
            SELECT 1 FROM stapregistratie a
             WHERE a.batch_id=NEW.batch_id AND a.processtap_id=NEW.processtap_id
               AND a.procedural_element_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=v_revision
                   AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch'
                   AND s.procedural_element_id=a.procedural_element_id)
        ) THEN
            RAISE EXCEPTION 'Processtapcode past niet bij eerder vastgelegde batchtoepassing' USING ERRCODE='23514';
        END IF;
    END IF;

    IF v_batch.status='gepland' THEN
        IF NEW.control_recipe_step_id IS NOT NULL AND control_recipe_repeats_step(v_revision) THEN
            SELECT x.control_recipe_step_id,x.processtap_id INTO v_eerste_snapshot,v_eerste
              FROM control_recipe_occurrence_route(v_revision) x
              JOIN control_recipe_step s ON s.id=x.control_recipe_step_id AND s.execution_level='batch'
             ORDER BY x.plek LIMIT 1;
        ELSE
            v_eerste:=batch_route_eerste(NEW.batch_id);
        END IF;
        IF NEW.processtap_id IS DISTINCT FROM v_eerste OR
           (v_eerste_snapshot IS NOT NULL AND v_eerste_snapshot IS DISTINCT FROM NEW.control_recipe_step_id) THEN
            RAISE EXCEPTION 'Deze batch is gepland en nog niet gestart; begin met %',
                (SELECT code FROM processtap WHERE id=v_eerste);
        END IF;
        UPDATE batch SET status='in_productie' WHERE id=NEW.batch_id;
        IF NEW.control_recipe_step_id IS NOT NULL THEN
            SELECT s.id INTO NEW.control_recipe_step_id
              FROM control_recipe_step s
             WHERE s.revision_id=control_recipe_current_revision(NEW.batch_id)
               AND s.procedural_element_id=NEW.procedural_element_id
               AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch';
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Batchtoepassing ontbreekt in de startbaseline' USING ERRCODE='23514';
            END IF;
        END IF;
    ELSIF v_batch.status='vervallen' THEN
        RAISE EXCEPTION 'Deze batch is vervallen en kan niet starten';
    END IF;
    UPDATE batch SET gestart_op=coalesce(gestart_op,NEW.gestart_op) WHERE id=NEW.batch_id AND gestart_op IS NULL;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION lot_product(p_lot uuid) RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT coalesce((SELECT product_id FROM batch WHERE lot_id = p_lot ORDER BY batchnummer LIMIT 1),(SELECT direct_product_id FROM lot WHERE id = p_lot))
$$;

CREATE OR REPLACE FUNCTION fabriek.authorization_read_lot(p_user uuid, p_lot uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
 SELECT EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
 AND CASE WHEN EXISTS (SELECT 1 FROM lot_scope_products(p_lot))
 THEN NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) b WHERE true
                  AND NOT authorization_read_execution(p_user,b.product_id))
 ELSE authorization_read_execution(p_user,NULL) END
 AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id=p_lot
                  AND NOT authorization_read_execution(p_user,r.product_id))
$function$;

CREATE OR REPLACE FUNCTION fabriek.beslis_keuring(p_keuring uuid, p_besluit text, p_reden text, p_door uuid, p_stapcode text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_k        keuring%ROWTYPE;
    v_reg      stapregistratie%ROWTYPE;
    v_stap     processtap%ROWTYPE;
    v_nummer   text;
    v_status   text;
    v_mist     text;
    v_h        uuid;
BEGIN
    IF p_besluit NOT IN ('vrijgegeven', 'herbewerken', 'afgekeurd') THEN
        RAISE EXCEPTION 'Onbekend besluit %', p_besluit;
    END IF;
    SELECT * INTO v_k FROM keuring WHERE id = p_keuring FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
    SELECT * INTO v_reg FROM stapregistratie WHERE id = v_k.stapregistratie_id;
    IF NOT authorization_permits(p_door,'inspection.decide',NULL,v_reg.product_id,NULL)
       OR (v_reg.lot_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
            AND NOT authorization_permits(p_door,'inspection.decide',NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-keuringsbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_k.status = p_besluit THEN RETURN; END IF;
    IF v_k.status <> 'open' THEN RAISE EXCEPTION 'Over deze stap is al beslist'; END IF;
    SELECT * INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    v_nummer := coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id), (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id));
    IF p_besluit <> 'vrijgegeven' AND length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden';
    END IF;

    IF p_besluit = 'vrijgegeven' THEN
        SELECT string_agg(v.code, ', ' ORDER BY v.volgnummer) INTO v_mist
          FROM veld v WHERE v.processtap_id = v_reg.processtap_id AND v.actief AND v.verplicht AND v.gemeten_door = 'kwaliteit'
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = v_reg.id AND w.veld_id = v.id);
        IF v_mist IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet gemeten: %', v_mist;
        END IF;
        UPDATE keuring SET status = 'vrijgegeven', besloten_door = p_door, besloten_op = now(), reden = nullif(trim(coalesce(p_reden, '')), '')
         WHERE id = v_k.id;
        -- De laatste lotstap: nu is het lot gereed.
        IF v_reg.lot_id IS NOT NULL AND lot_registration_is_last(v_reg.id) THEN
            UPDATE lot SET status = 'gereed' WHERE id = v_reg.lot_id AND status = 'in_productie';
        END IF;
    ELSIF p_besluit = 'herbewerken' THEN
        v_h := maak_herbewerking(v_nummer, coalesce(p_stapcode, v_stap.code), p_reden, p_door);
        UPDATE keuring SET status = 'herbewerken', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden), herbewerking_id = v_h
         WHERE id = v_k.id;
    ELSIF v_reg.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = v_reg.batch_id;
        IF v_status = 'in_productie' THEN
            INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door)
            VALUES (v_reg.batch_id, 'in_beoordeling', 'Keuring ' || v_stap.code || ': ' || trim(p_reden), p_door);
        END IF;
        -- Het keurresultaat NOK zet ook deze keuring op afgekeurd (verwerk_batch_besluit).
        INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (v_reg.batch_id, 'afgekeurd', trim(p_reden), p_door);
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden)
         WHERE id = v_k.id AND status = 'open';
    ELSE
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden) WHERE id = v_k.id;
        UPDATE lot SET status = 'geblokkeerd' WHERE id = v_reg.lot_id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('afgekeurd', 'kritiek',
                format('Lot %s afgekeurd bij %s door %s: %s', v_nummer, v_stap.code, (SELECT gebruikersnaam FROM gebruiker WHERE id = p_door), trim(p_reden)),
                v_nummer, ARRAY['ploegleider','planner','productiemanager','kwaliteit'], v_k.id);
    END IF;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_instruction_confirm(p_id uuid, p_reg uuid, p_code text, p_shown_text text, p_device_at timestamp with time zone, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; prev control_recipe_instruction_confirmation%ROWTYPE; r stapregistratie%ROWTYPE; j uuid; rev uuid; i record;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_code IS NULL OR p_shown_text IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, instructie en getoonde tekst vereist' USING ERRCODE='22023';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation WHERE id=p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.id=p_id AND x.registration_id=p_reg
                       AND x.instruction_code=p_code AND x.confirmed_by=actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO prev FROM control_recipe_instruction_confirmation WHERE id=p_id;
    IF FOUND THEN
        IF prev.stapregistratie_id<>p_reg OR prev.instruction_code<>p_code OR prev.confirmed_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Registratie bestaat niet' USING ERRCODE='23503'; END IF;
    -- D148: een lotstap volgens het bevroren lotcontract.
    IF EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        IF EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
                   AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
            RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
        END IF;
        SELECT * INTO i FROM lot_contract_step_instructions(p_reg) x WHERE x.code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
        IF NOT i.confirmation_required THEN
            RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
        END IF;
        IF i.text IS DISTINCT FROM p_shown_text THEN
            RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
        END IF;
        IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.registration_id=p_reg AND x.instruction_code=p_code) THEN
            RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM lot_contract_instruction_confirmation x
                WHERE x.registration_id=p_reg AND x.instruction_code=p_code));
        END IF;
        IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
        IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
            RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,
            confirmed_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
            CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
        RETURN jsonb_build_object('status','confirmed','id',p_id);
    END IF;
    SELECT l.revision_id INTO rev FROM control_recipe_execution_link l WHERE l.stapregistratie_id=p_reg;
    IF rev IS NULL THEN RAISE EXCEPTION 'Deze stap heeft geen instructies uit een Control Recipe' USING ERRCODE='55000'; END IF;
    SELECT c.job_order_id INTO j FROM control_recipe c WHERE c.batch_id=r.batch_id;
    IF NOT control_recipe_change_permits(actor,'execution.record',j) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch uit te voeren' USING ERRCODE='42501';
    END IF;
    SELECT * INTO i FROM control_recipe_step_instructions(p_reg) x WHERE x.code=p_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
    IF NOT i.confirmation_required THEN
        RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
    END IF;
    IF i.text IS DISTINCT FROM p_shown_text THEN
        RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation x WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code) THEN
        RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM control_recipe_instruction_confirmation x
            WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code));
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    INSERT INTO control_recipe_instruction_confirmation(id,stapregistratie_id,revision_id,instruction_code,element_code,shown_text,
        confirmed_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,rev,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','confirmed','id',p_id);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.execution_conflict_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE; v_permission text;
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 v_actor:=execution_transaction_actor();
 IF NEW.status<>'open' OR NEW.opgelost_door IS NOT NULL OR NEW.opgelost_op IS NOT NULL OR NEW.reden IS NOT NULL
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.ingevoerd_door AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Ongeldige persoonlijke conflictinvoer' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=NEW.stapregistratie_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stapregistratie'; END IF;
 IF NEW.veld_id IS NOT NULL THEN
   SELECT CASE WHEN gemeten_door='kwaliteit' THEN 'inspection.record' ELSE 'execution.record' END INTO v_permission
     FROM veld WHERE id=NEW.veld_id AND processtap_id=v_reg.processtap_id;
   IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM waarde WHERE id=NEW.bestaand_waarde_id AND stapregistratie_id=v_reg.id AND veld_id=NEW.veld_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijke meetinvoer';
   END IF;
 ELSE
   v_permission:='execution.record';
   IF NOT EXISTS (SELECT 1 FROM grondstof_gebruik WHERE id=NEW.bestaand_gebruik_id AND stapregistratie_id=v_reg.id AND grondstof_id=NEW.grondstof_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijk grondstofverbruik';
   END IF;
 END IF;
 IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
 OR (v_reg.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
      AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
    RAISE EXCEPTION 'Geen actuele conflictinvoerbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.execution_measurement_identity_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE; v_permission text; v_quality boolean; v_correction boolean;
BEGIN
    IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
    v_actor:=execution_transaction_actor();
    SELECT * INTO v_reg FROM stapregistratie WHERE id=NEW.stapregistratie_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stapregistratie'; END IF;
    IF TG_TABLE_NAME='waarde' THEN
        SELECT gemeten_door='kwaliteit' INTO v_quality FROM veld WHERE id=NEW.veld_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend meetveld'; END IF;
        v_correction:=NEW.vervangt_waarde_id IS NOT NULL;
    ELSE
        v_quality:=false;
        v_correction:=NEW.vervangt_id IS NOT NULL;
    END IF;
    IF v_correction THEN
        IF NEW.gecorrigeerd_door IS DISTINCT FROM v_actor THEN
            RAISE EXCEPTION 'Correctie komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        -- Kwaliteitsconflicten krijgen een afzonderlijk gecontroleerd pad;
        -- geen impliciet correctierecht op kwaliteitsmetingen.
        IF v_quality THEN
            RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
        END IF;
        v_permission:='execution.correct';
    ELSE
        IF NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.gebruiker_id=v_actor AND o.actief) THEN
            RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        v_permission:=CASE WHEN v_quality THEN 'inspection.record' ELSE 'execution.record' END;
    END IF;
    IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
       OR (v_reg.lot_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
           AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele meet- of correctiebevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.execution_resolve_conflict(p_conflict uuid, p_choice text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_c invoerconflict%ROWTYPE; v_reg stapregistratie%ROWTYPE; v_permission text;
BEGIN
 v_actor:=execution_transaction_actor();
 IF p_choice IS NULL OR p_choice NOT IN ('bestaand','nieuw') OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Keuze en motivatie vereist';
 END IF;
 SELECT * INTO v_c FROM invoerconflict WHERE id=p_conflict FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend conflict'; END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=v_c.stapregistratie_id FOR UPDATE;
 v_permission:=CASE WHEN EXISTS (SELECT 1 FROM veld WHERE id=v_c.veld_id AND gemeten_door='kwaliteit')
                    THEN 'inspection.decide' ELSE 'execution.correct' END;
 IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
 OR (v_reg.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
      AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
    RAISE EXCEPTION 'Geen actuele conflictbeslisbevoegdheid' USING ERRCODE='42501';
 END IF;
 IF v_c.status<>'open' THEN
    IF v_c.status=p_choice AND v_c.opgelost_door=v_actor AND v_c.reden=btrim(p_reason) THEN RETURN; END IF;
    RAISE EXCEPTION 'Conflict is al opgelost';
 END IF;
 IF v_c.veld_id IS NOT NULL THEN
   PERFORM 1 FROM waarde WHERE id=v_c.bestaand_waarde_id FOR UPDATE;
   IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=v_c.bestaand_waarde_id) THEN
     RAISE EXCEPTION 'Oorspronkelijke waarde is intussen gewijzigd; herbeoordeling vereist';
   END IF;
 ELSE
   PERFORM 1 FROM grondstof_gebruik WHERE id=v_c.bestaand_gebruik_id FOR UPDATE;
   IF NOT EXISTS (SELECT 1 FROM grondstof_gebruik_actueel WHERE id=v_c.bestaand_gebruik_id) THEN
     RAISE EXCEPTION 'Oorspronkelijke grondstofregel is intussen gewijzigd; herbeoordeling vereist';
   END IF;
 END IF;
 PERFORM los_invoerconflict_op(p_conflict,p_choice,v_actor,btrim(p_reason));
END $function$;

CREATE OR REPLACE FUNCTION fabriek.held_input_exception_record(p_id uuid, p_reg uuid, p_held_count integer, p_reason text, p_password text, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; r stapregistratie%ROWTYPE; prev execution_input_case%ROWTYPE; auth text;
    path text:='/registraties/'||p_reg||'/middelen/uitzondering'; content jsonb; note text:=btrim(coalesce(p_reason,''));
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_held_count IS NULL OR p_held_count NOT BETWEEN 1 AND 10000 THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie en aantal niet-verzonden regels vereist' USING ERRCODE='22023';
    END IF;
    IF length(note) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Een uitzondering vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Deze uitzondering kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true) OR EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
               AND authorization_permits(actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om hier een uitzondering te maken' USING ERRCODE='42501';
    END IF;
    -- G-163-B2 N07: pc en invoerder zijn verplicht en actueel; ook buiten de API om.
    IF p_pc IS NULL OR p_operator IS NULL OR mag_invoeren_namens(actor,p_operator,p_pc) IS NOT TRUE THEN
        RAISE EXCEPTION 'Invoerder of pc komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    content:=jsonb_build_object('scope','equipment_selection','held_input_count',p_held_count);
    SELECT * INTO prev FROM execution_input_case WHERE source_path=path AND request_key=p_id::text;
    IF FOUND THEN
        IF (prev.user_id,prev.pc_id,prev.operator_id,prev.payload,prev.reason,prev.reason_code)
           IS DISTINCT FROM (actor,p_pc,p_operator,content,note,'held_input_exception'::text) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere uitzondering' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','recorded','id',prev.id);
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,http_status,reason_code,reason)
    VALUES (p_id::text,path,content,p_pc,actor,p_operator,(SELECT lotnummer FROM lot WHERE id=r.lot_id),
        (SELECT code FROM processtap WHERE id=r.processtap_id),409,'held_input_exception',note)
    RETURNING * INTO prev;
    RETURN jsonb_build_object('status','recorded','id',prev.id);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.koppel_herbewerking()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_id uuid; v_actor uuid; v_product uuid;
BEGIN
    IF NOT NEW.herbewerking_start THEN RETURN NULL; END IF;
    SELECT h.id INTO v_id FROM herbewerking h
      WHERE h.status='open' AND h.processtap_id=NEW.processtap_id
        AND h.batch_id IS NOT DISTINCT FROM NEW.batch_id
        AND h.lot_id IS NOT DISTINCT FROM NEW.lot_id
        AND h.aangemaakt_door IS NOT NULL
        AND btrim(h.reden)=btrim(NEW.reden)
      FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vooraf geregistreerde herbewerkingsopdracht vereist';
    END IF;

    -- De gekoppelde medewerker moet actief en persoonlijk zijn. Het
    -- autorisatiefundament controleert ook geldigheid en kwalificaties.
    SELECT g.id INTO v_actor FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id
      WHERE o.id=NEW.operator_id AND o.actief AND g.actief
        AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen
      FOR SHARE OF o,g;
    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist voor herbewerking';
    END IF;
    IF NEW.batch_id IS NOT NULL THEN
        SELECT product_id INTO v_product FROM batch WHERE id=NEW.batch_id;
    ELSE
        v_product:=lot_product(NEW.lot_id);
    END IF;
    IF NOT authorization_permits(v_actor,'execution.rework',NULL,v_product,NULL)
       OR (NEW.lot_id IS NOT NULL AND EXISTS (
           SELECT 1 FROM lot_scope_products(NEW.lot_id) b WHERE true
             AND NOT authorization_permits(v_actor,'execution.rework',NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele uitvoeringsbevoegdheid voor herbewerking';
    END IF;
    UPDATE herbewerking SET status='gestart',stapregistratie_id=NEW.id WHERE id=v_id;
    RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.los_invoerconflict_op(p_conflict uuid, p_keuze text, p_door uuid, p_reden text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_c     invoerconflict%ROWTYPE;
    v_reg stapregistratie%ROWTYPE;
    v_permission text;
    v_kw    boolean := false;
    v_naam  text;
    v_door  text;
    v_reden text;
BEGIN
    IF p_keuze NOT IN ('bestaand', 'nieuw') THEN
        RAISE EXCEPTION 'Kies bestaand of nieuw';
    END IF;
    SELECT * INTO v_c FROM invoerconflict WHERE id = p_conflict FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dit conflict bestaat niet'; END IF;
    IF v_c.status = p_keuze THEN RETURN; END IF;   -- opnieuw verstuurd
    IF v_c.status <> 'open' THEN
        SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = v_c.opgelost_door;
        RAISE EXCEPTION 'Dit conflict is al opgelost door %', v_door;
    END IF;
    IF v_c.veld_id IS NOT NULL THEN
        v_kw := (SELECT gemeten_door = 'kwaliteit' FROM veld WHERE id = v_c.veld_id);
    END IF;
    SELECT * INTO STRICT v_reg FROM stapregistratie WHERE id=v_c.stapregistratie_id;
    v_permission:=CASE WHEN v_kw THEN 'inspection.decide' ELSE 'execution.correct' END;
    IF NOT authorization_permits(p_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                 AND NOT authorization_permits(p_door,v_permission,NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-conflictbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    IF p_keuze = 'nieuw' THEN
        SELECT naam INTO v_naam FROM operator WHERE id = v_c.ingevoerd_door;
        v_reden := 'Twee keer ingevuld, gekozen voor de invoer van ' || v_naam
                   || coalesce(': ' || nullif(btrim(p_reden), ''), '');
        IF v_c.veld_id IS NOT NULL THEN
            PERFORM set_config('fabriek.conflict', 'aan', true);
            INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.veld_id, v_c.setting, v_c.gemeten, w.id, v_reden, p_door
              FROM waarde_actueel w WHERE w.stapregistratie_id = v_c.stapregistratie_id AND w.veld_id = v_c.veld_id;
            PERFORM set_config('fabriek.conflict', 'uit', true);
        ELSE
            INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, vervangt_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.grondstof_id, v_c.partij, v_c.hoeveelheid, u.id, v_reden, p_door
              FROM grondstof_gebruik_actueel u WHERE u.stapregistratie_id = v_c.stapregistratie_id AND u.grondstof_id = v_c.grondstof_id;
        END IF;
    END IF;
    UPDATE invoerconflict SET status = p_keuze, opgelost_door = p_door, opgelost_op = now(),
                              reden = left(nullif(btrim(p_reden), ''), 500)
     WHERE id = p_conflict;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_report_permission(p_case uuid, p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE lot_ uuid;
BEGIN
    SELECT r.lot_id INTO lot_ FROM lot_contract_equipment_report x JOIN stapregistratie r ON r.id=x.registration_id WHERE x.case_id=p_case;
    IF lot_ IS NULL OR NOT EXISTS (SELECT 1 FROM lot_scope_products(lot_) b WHERE true) OR EXISTS (SELECT 1 FROM lot_scope_products(lot_) b WHERE true
               AND authorization_permits(p_actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om over dit gemelde middel te beslissen' USING ERRCODE='42501';
    END IF;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_report_record(p_id uuid, p_reg uuid, p_requirement text, p_equipment_code text, p_device_at timestamp with time zone, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; r stapregistratie%ROWTYPE; prev lot_contract_equipment_report%ROWTYPE; q record; eq uuid;
    existing lot_contract_equipment_use%ROWTYPE; problem text; case_ uuid; use_ uuid;
    at_ timestamptz:=CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL
       OR char_length(p_requirement) NOT BETWEEN 1 AND 100 OR char_length(p_equipment_code) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Een gebruikt middel melden kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true) OR EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM lot_contract_equipment_report WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_code,prev.reported_by) IS DISTINCT FROM (p_reg,p_requirement,p_equipment_code,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere melding' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status',prev.outcome,'id',prev.id,'case_id',prev.case_id);
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE id=p_id) THEN
        RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    IF eq IS NULL THEN problem:='unknown_equipment';
    ELSE
        SELECT * INTO existing FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq;
        IF FOUND THEN
            IF existing.requirement_code=p_requirement THEN use_:=existing.id; ELSE problem:='other_requirement'; END IF;
        ELSIF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
            problem:='enough';
        ELSE
            -- Andere keuzes voor hetzelfde middel wachten op elkaar (zoals bij kiezen).
            PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
            problem:=lot_contract_equipment_problem_at(p_reg,p_requirement,eq,at_);
        END IF;
    END IF;
    IF problem IS NULL AND use_ IS NULL THEN
        INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,at_);
        use_:=p_id;
    END IF;
    IF problem IS NOT NULL THEN
        INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,
            http_status,reason_code,reason)
        VALUES (p_id::text,'/registraties/'||p_reg||'/middelen/gemeld',
            jsonb_build_object('id',p_id,'eis',p_requirement,'middel',p_equipment_code,'problem',problem),p_pc,actor,p_operator,
            (SELECT lotnummer FROM lot WHERE id=r.lot_id),(SELECT code FROM processtap WHERE id=r.processtap_id),at_,409,
            'equipment_reported',lot_contract_equipment_problem_text(problem,p_equipment_code))
        RETURNING id INTO case_;
    END IF;
    INSERT INTO lot_contract_equipment_report(id,registration_id,requirement_code,equipment_code,equipment_id,reported_by,operator_id,pc_id,
        device_at,outcome,problem,case_id,use_id)
    VALUES (p_id,p_reg,p_requirement,p_equipment_code,eq,actor,p_operator,p_pc,at_,CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,
        problem,case_,CASE WHEN problem IS NULL THEN use_ END);
    RETURN jsonb_build_object('status',CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,'id',p_id,'case_id',case_);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_select(p_id uuid, p_reg uuid, p_requirement text, p_equipment_code text, p_device_at timestamp with time zone, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; r stapregistratie%ROWTYPE; q record; eq uuid; problem text; prev lot_contract_equipment_use%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    SELECT * INTO prev FROM lot_contract_equipment_use WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_id,prev.selected_by)
           IS DISTINCT FROM (p_reg,p_requirement,eq,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Middelen kiezen kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    IF eq IS NULL THEN RAISE EXCEPTION 'Onbekend middel %', p_equipment_code USING ERRCODE='23503'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq) THEN
        RETURN jsonb_build_object('status','already_chosen');
    END IF;
    IF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
        RAISE EXCEPTION 'Voor % zijn al genoeg middelen gekozen', p_requirement USING ERRCODE='23514';
    END IF;
    -- Andere keuzes voor hetzelfde middel wachten op elkaar.
    PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
    problem:=lot_contract_equipment_problem(p_reg,p_requirement,eq);
    IF problem IS NOT NULL THEN
        RAISE EXCEPTION '%', CASE problem
            WHEN 'class' THEN 'Middel '||p_equipment_code||' is niet van de gevraagde soort'
            WHEN 'area' THEN 'Middel '||p_equipment_code||' staat niet in het gebied van dit lot'
            WHEN 'capacity' THEN 'Middel '||p_equipment_code||' heeft te weinig capaciteit'
            WHEN 'capacity_unknown' THEN 'De capaciteit van middel '||p_equipment_code||' is niet vastgelegd'
            WHEN 'blocked' THEN 'Middel '||p_equipment_code||' is geblokkeerd'
            WHEN 'status_unknown' THEN 'De technische status van middel '||p_equipment_code||' is onbekend. Vraag Maintenance om die vast te leggen'
            WHEN 'in_use' THEN 'Middel '||p_equipment_code||' is bezet'
            ELSE 'Middel '||p_equipment_code||' kan niet worden gekozen' END USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','chosen','id',p_id);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.measurement_permits(p_actor uuid, p_permission text, p_registration uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,NULL,r.product_id,NULL)
               AND (r.lot_id IS NULL OR NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
                    AND authorization_permits(p_actor,p_permission,NULL,b.product_id,NULL) IS NOT TRUE))
          FROM stapregistratie r WHERE r.id=p_registration),false)
$function$;

CREATE OR REPLACE FUNCTION fabriek.quality_decision_confirmed(p_actor uuid, p_session bigint, p_kind text, p_target uuid, p_decision text, p_reason text, p_step text, p_password text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE v_name text; v_login record; v_product uuid; v_lot uuid;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker
 WHERE id=p_actor AND session_version=p_session AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF p_decision IS NULL OR p_decision NOT IN ('vrijgegeven','afgekeurd') THEN
   RAISE EXCEPTION 'Alleen vrijgave of afkeuring; herbewerking vereist een afzonderlijke opdracht';
 END IF;
 IF p_kind='inspection' THEN
   SELECT r.product_id,r.lot_id INTO v_product,v_lot FROM keuring k
   JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE k.id=p_target FOR UPDATE OF k,r;
   IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
   IF NOT authorization_permits(p_actor,'inspection.decide',NULL,v_product,NULL)
     OR (v_lot IS NOT NULL AND EXISTS (SELECT 1 FROM lot_scope_products(v_lot) b WHERE true
         AND NOT authorization_permits(p_actor,'inspection.decide',NULL,b.product_id,NULL))) THEN
     RETURN 'denied';
   END IF;
 ELSIF p_kind='batch' THEN
   SELECT product_id INTO v_product FROM batch WHERE id=p_target FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Batch bestaat niet'; END IF;
   IF NOT authorization_permits(p_actor,'inspection.batch.decide',NULL,v_product,NULL) THEN RETURN 'denied'; END IF;
 ELSE RAISE EXCEPTION 'Onbekend besluitobject';
 END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 IF p_kind='inspection' THEN
   IF EXISTS (SELECT 1 FROM keuring WHERE id=p_target AND status<>'open') THEN
     RAISE EXCEPTION 'Over deze stap is al beslist';
   END IF;
   PERFORM beslis_keuring(p_target,p_decision,p_reason,p_actor,NULL);
 ELSE
   INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door)
   VALUES(p_target,p_decision,p_reason,p_actor);
 END IF;
 RETURN 'decided';
END $function$;

CREATE OR REPLACE FUNCTION fabriek.rework_order_permission(p_actor uuid, p_batch uuid, p_lot uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT CASE WHEN p_batch IS NOT NULL AND p_lot IS NULL THEN
   EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
     (authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)
      OR authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
 WHEN p_lot IS NOT NULL AND p_batch IS NULL THEN
   EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
   AND (
     (authorization_permits(p_actor,'inspection.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) b WHERE true AND NOT authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)))
     OR
     (authorization_permits(p_actor,'operations.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) b WHERE true AND NOT authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
   )
 ELSE false END
$function$;

CREATE OR REPLACE FUNCTION fabriek.verwerk_grondstof_gebruik()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_reg  stapregistratie%ROWTYPE;
    v_oud  grondstof_gebruik%ROWTYPE;
    v_mat  jsonb;
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    NEW.partij := btrim(NEW.partij);
    IF NEW.vervangt_id IS NULL THEN
        IF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        v_mat := control_recipe_registration_materials(NEW.stapregistratie_id);
        IF (v_mat->>'governed')::boolean THEN
            -- D149: alleen een grondstof die aan een ingaand materiaal van deze receptfase is gekoppeld.
            IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_mat->'materials') m
                            WHERE m->>'direction' = 'input' AND (m->>'raw_material_id')::uuid = NEW.grondstof_id) THEN
                RAISE EXCEPTION 'Deze grondstof hoort niet bij deze receptstap';
            END IF;
            IF NEW.hoeveelheid IS NULL THEN
                RAISE EXCEPTION 'Vul de gebruikte hoeveelheid in; het recept schrijft een hoeveelheid voor';
            END IF;
        ELSIF NOT EXISTS (SELECT 1 FROM stap_grondstof x JOIN grondstof g ON g.id = x.grondstof_id
                        WHERE x.processtap_id = v_reg.processtap_id AND x.grondstof_id = NEW.grondstof_id AND x.actief AND g.actief) THEN
            RAISE EXCEPTION 'Deze grondstof hoort niet bij deze stap';
        END IF;
    ELSE
        SELECT * INTO v_oud FROM grondstof_gebruik WHERE id = NEW.vervangt_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.grondstof_id <> NEW.grondstof_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en grondstof';
        END IF;
        IF EXISTS (SELECT 1 FROM grondstof_gebruik WHERE vervangt_id = v_oud.id) THEN
            RAISE EXCEPTION 'Deze regel is al gecorrigeerd';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        IF NEW.hoeveelheid IS NULL AND (control_recipe_registration_materials(NEW.stapregistratie_id)->>'governed')::boolean THEN
            RAISE EXCEPTION 'Vul de gebruikte hoeveelheid in; het recept schrijft een hoeveelheid voor';
        END IF;
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.verwerk_waarde()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_permission text;
    v_grens record;
    v_cr jsonb;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (
                SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.actief
                  AND authorization_permits(o.gebruiker_id,'inspection.record',NULL,v_reg.product_id,NULL)
                  AND (v_reg.lot_id IS NULL OR NOT EXISTS (
                      SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                        AND NOT authorization_permits(o.gebruiker_id,'inspection.record',NULL,b.product_id,NULL)))
            ) THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit; actuele MES-meetbevoegdheid vereist', v_veld.code USING ERRCODE='42501';
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- 0180: Control Recipe leidend voor gekoppelde velden van een batch met Control Recipe (D124/C2).
        v_cr := control_recipe_field(NEW.stapregistratie_id, NEW.veld_id);
        IF v_cr IS NOT NULL THEN
            NEW.grens_min := coalesce((v_cr->>'process_lower')::numeric, CASE WHEN v_cr->>'process_upper' IS NULL THEN (v_cr->>'specification_lower')::numeric END);
            NEW.grens_max := coalesce((v_cr->>'process_upper')::numeric, CASE WHEN v_cr->>'process_lower' IS NULL THEN (v_cr->>'specification_upper')::numeric END);
            NEW.tolerantie := NULL; NEW.tolerantie_soort := 'absoluut'; NEW.specificatie_id := NULL;
        ELSE
        -- D185: met een recept geldt nooit stil de algemene stapgrens; alleen een vastgestelde productspecificatie telt nog mee.
        SELECT * INTO v_grens FROM registration_field_limits(NEW.stapregistratie_id, NEW.veld_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
        END IF;
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        IF v_veld.gemeten_door='kwaliteit' THEN
            IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
               OR current_setting('fabriek.conflict',true) IS DISTINCT FROM 'aan' THEN
                RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
            END IF;
            v_permission:='inspection.decide';
        ELSE
            v_permission:='execution.correct';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
        v_cr := control_recipe_measurement_json(NEW.vervangt_waarde_id);
    END IF;

    NEW.markering := CASE WHEN v_cr IS NOT NULL THEN control_recipe_markering(NEW.gemeten, v_cr)
                          ELSE bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max, NEW.tolerantie, NEW.tolerantie_soort) END;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_decide(p_id uuid, p_reg uuid, p_requirement text, p_equipment_code text, p_exceptions uuid[], p_device_at timestamp with time zone, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; prev lot_contract_equipment_refusal%ROWTYPE; out_ jsonb; note text; code_ text:='refused';
    missing jsonb:='[]'::jsonb; broken text; other text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    IF coalesce(cardinality(p_exceptions),0)>1000 OR array_position(p_exceptions,NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'Ongeldige lijst met uitzonderingen' USING ERRCODE='22023';
    END IF;
    PERFORM 1 FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Middelen kiezen kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie r CROSS JOIN LATERAL lot_scope_products(r.lot_id) b WHERE r.id=p_reg
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM lot_contract_equipment_refusal WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_code,prev.requested_by)
           IS DISTINCT FROM (p_reg,p_requirement,p_equipment_code,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','refused','id',p_id,'reason_code',prev.reason_code,'reason',prev.reason,
            'missing_exceptions',held_input_exception_missing(p_reg,p_exceptions));
    END IF;
    -- Een eerder vastgelegde keuze van dit verzoek blijft gekozen, ook als een uitzondering intussen ontbreekt.
    IF NOT EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE id=p_id) THEN
        missing:=held_input_exception_missing(p_reg,p_exceptions);
        IF jsonb_array_length(missing)>0 THEN
            code_:='exception_missing';
            note:='De uitzondering van de ploegleider is niet (meer) vastgelegd. Een ploegleider moet hem opnieuw maken.';
        END IF;
    END IF;
    IF note IS NULL THEN
        BEGIN
            out_:=lot_contract_equipment_select(p_id,p_reg,p_requirement,p_equipment_code,p_device_at,p_operator,p_pc);
        EXCEPTION WHEN SQLSTATE '55000' OR SQLSTATE '23514' OR SQLSTATE '23503' THEN
            GET STACKED DIAGNOSTICS broken=CONSTRAINT_NAME, note=MESSAGE_TEXT;
            -- Een technische schending is geen uitslag over de keuze.
            IF coalesce(broken,'')<>'' THEN RAISE; END IF;
        END;
    END IF;
    IF note IS NULL AND out_->>'status'='already_chosen' THEN
        SELECT u.requirement_code INTO other FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id
         WHERE u.registration_id=p_reg AND e.code=p_equipment_code;
        IF other IS DISTINCT FROM p_requirement THEN
            note:='Middel '||p_equipment_code||' is in deze stap al gekozen voor '||other;
        END IF;
    END IF;
    IF note IS NULL THEN RETURN out_; END IF;
    INSERT INTO lot_contract_equipment_refusal(id,registration_id,requirement_code,equipment_code,requested_by,operator_id,pc_id,reason_code,reason)
    VALUES (p_id,p_reg,p_requirement,p_equipment_code,actor,p_operator,p_pc,code_,note);
    RETURN jsonb_build_object('status','refused','id',p_id,'reason_code',code_,'reason',note,'missing_exceptions',missing);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.execution_step_permission(p_actor uuid, p_batch uuid, p_lot uuid, p_permission text, p_completion boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_batch batch%ROWTYPE; v_status text; v_count int:=0;
BEGIN
 IF (p_batch IS NULL)=(p_lot IS NULL) THEN RAISE EXCEPTION 'Kies batch of lot'; END IF;
 IF p_batch IS NOT NULL THEN
   SELECT * INTO v_batch FROM batch WHERE id=p_batch FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   IF v_batch.status NOT IN ('gepland','in_productie') OR (p_completion AND v_batch.status<>'in_productie') THEN
     RAISE EXCEPTION 'Batchstatus blokkeert proceshandeling';
   END IF;
   IF NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
   END IF;
 ELSE
   SELECT status INTO v_status FROM lot WHERE id=p_lot FOR UPDATE;
   IF NOT FOUND OR v_status IN ('geblokkeerd','vervallen') OR (p_completion AND v_status<>'in_productie') THEN
     RAISE EXCEPTION 'Lotstatus blokkeert proceshandeling';
   END IF;
   FOR v_batch IN SELECT * FROM batch WHERE lot_id=p_lot ORDER BY id FOR SHARE LOOP
     v_count:=v_count+1;
     IF v_batch.status<>'in_lot' OR NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
       RAISE EXCEPTION 'Batchlid blokkeert proceshandeling of scope' USING ERRCODE='42501';
     END IF;
   END LOOP;
   IF v_count=0 THEN
     -- D199: een rechtstreeks lot heeft geen batches; zijn eigen product bepaalt de bevoegdheid.
     IF NOT EXISTS (SELECT 1 FROM lot WHERE id=p_lot AND direct_product_id IS NOT NULL) THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
     IF NOT authorization_permits(p_actor,p_permission,NULL,lot_product(p_lot),NULL) THEN
       RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
     END IF;
   END IF;
 END IF;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.controleer_stapregistratie()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap        processtap%ROWTYPE;
    v_vorige      processtap%ROWTYPE;
    v_status      text;
    v_vorige_reg  stapregistratie%ROWTYPE;
    v_deze_laatst stapregistratie%ROWTYPE;
    v_max_poging  int;
    v_product     uuid;
    v_vorige_id   uuid;
    v_opdracht    herbewerking%ROWTYPE;
    v_next_attempt integer;
    v_revision uuid;
    v_repeated boolean := false;
    v_previous_snapshot uuid;
    v_own_open boolean;
    v_app record;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF NOT v_stap.actief THEN
        RAISE EXCEPTION 'Stap % is inactief', v_stap.code;
    END IF;

    -- Niveau moet kloppen.
    -- D161/D199: bij een rechtstreeks lot bepaalt het recept dat elke stap per lot loopt.
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL AND NOT EXISTS (SELECT 1 FROM lot WHERE id = NEW.lot_id AND direct_product_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Stap % wordt per batch geregistreerd', v_stap.code;
    END IF;
    IF v_stap.niveau = 'lot' AND NEW.lot_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per lot geregistreerd', v_stap.code;
    END IF;

    -- Route: de stap moet bij het product van de batch of het lot horen (D55).
    v_product := CASE WHEN NEW.batch_id IS NOT NULL THEN (SELECT product_id FROM batch WHERE id = NEW.batch_id)
                      ELSE lot_product(NEW.lot_id) END;
    IF NOT (CASE WHEN NEW.batch_id IS NOT NULL THEN batch_in_route(NEW.batch_id, v_stap.id) ELSE EXISTS (SELECT 1 FROM lot_execution_route(NEW.lot_id) r WHERE r.processtap_id=v_stap.id) END) THEN
        RAISE EXCEPTION 'Stap % hoort niet bij de route van product %', v_stap.code, (SELECT code FROM product WHERE id = v_product);
    END IF;
    NEW.product_id := v_product;   -- vastgelegd voor grenzen en analyses per product (sinds 0019)
    -- D101: actuele MES-grant en volledige productscope, geen legacy-rol.
    IF v_stap.soort = 'keuring' AND NOT EXISTS (
        SELECT 1 FROM operator o WHERE o.id=NEW.operator_id AND o.actief
          AND authorization_permits(o.gebruiker_id,'inspection.start',NULL,v_product,NULL)
          AND (NEW.lot_id IS NULL OR NOT EXISTS (
              SELECT 1 FROM lot_scope_products(NEW.lot_id) b WHERE true
                AND NOT authorization_permits(o.gebruiker_id,'inspection.start',NULL,b.product_id,NULL)))
    ) THEN
        RAISE EXCEPTION 'Stap % is een keuring; actuele MES-keuringsbevoegdheid vereist', v_stap.code USING ERRCODE='42501';
    END IF;

    -- Batchstatus.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id;
        IF v_status <> 'in_productie' THEN
            RAISE EXCEPTION 'Batch heeft status % en kan niet verder', v_status;
        END IF;
    END IF;

    -- De lot-stap wordt alleen via maak_lot() aangemaakt (poging 1).
    IF v_stap.is_lot_stap AND NEW.poging = 1 AND current_setting('fabriek.maak_lot', true) IS DISTINCT FROM 'aan' THEN
        RAISE EXCEPTION 'Gebruik maak_lot() om een lot samen te stellen';
    END IF;

    -- D151: een lot met lotcontract volgt zijn toepassingen in receptvolgorde; de vormingsregistratie zelf
    -- (vóór het contract bestaat) volgt de bestaande weg.
    IF NEW.lot_id IS NOT NULL AND NEW.batch_id IS NULL
       AND EXISTS (SELECT 1 FROM lot_contract_progress(NEW.lot_id)) THEN
        SELECT * INTO v_opdracht FROM herbewerking WHERE status='open' AND lot_id=NEW.lot_id;
        IF FOUND OR NEW.herbewerking_start THEN
            IF v_opdracht.id IS NOT NULL AND v_opdracht.processtap_id<>NEW.processtap_id THEN
                RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                    (SELECT code FROM processtap WHERE id=v_opdracht.processtap_id);
            END IF;
            IF EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id=NEW.lot_id AND status='open') THEN
                RAISE EXCEPTION 'Lot heeft nog een open stap; rond die eerst af';
            END IF;
            -- Herbewerking van de laatst doorlopen toepassing van deze stap.
            SELECT * INTO v_app FROM lot_contract_progress(NEW.lot_id) p
             WHERE p.step_id=NEW.processtap_id AND p.last_registration_id IS NOT NULL ORDER BY p.position DESC LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', v_stap.code;
            END IF;
            IF NOT NEW.herbewerking_start THEN
                NEW.herbewerking_start:=true;
                NEW.reden:=v_opdracht.reden;
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id=k.stapregistratie_id
                        WHERE k.status='open' AND x.lot_id=NEW.lot_id) THEN
                RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
                    (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id=k.stapregistratie_id JOIN processtap s ON s.id=x.processtap_id
                      WHERE k.status='open' AND x.lot_id=NEW.lot_id LIMIT 1);
            END IF;
            SELECT * INTO v_app FROM lot_contract_progress(NEW.lot_id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
            ELSIF v_app.state='open' THEN
                RAISE EXCEPTION 'Stap % staat nog open. Open hem bij Bezig om hem af te maken.',
                    (SELECT code FROM processtap WHERE id=v_app.step_id);
            ELSIF v_app.state='quality' THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id=v_app.step_id);
            ELSIF v_app.step_id<>NEW.processtap_id THEN
                IF EXISTS (SELECT 1 FROM lot_contract_progress(NEW.lot_id) p WHERE p.step_id=NEW.processtap_id AND p.position<v_app.position) THEN
                    RAISE EXCEPTION 'Stap % is al doorlopen; nu eerst stap %', v_stap.code, (SELECT code FROM processtap WHERE id=v_app.step_id);
                END IF;
                RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id=v_app.step_id);
            END IF;
        END IF;
        NEW.procedural_element_id:=v_app.occurrence_id;
        NEW.poging:=coalesce(v_app.attempt_no,0)+1;
        RETURN NEW;
    END IF;

    -- Expliciete pogingen volgen de toepassing en het exacte historische bewijs.
    IF NEW.control_recipe_step_id IS NOT NULL THEN
        SELECT s.revision_id INTO STRICT v_revision FROM control_recipe_step s WHERE s.id=NEW.control_recipe_step_id;
        v_repeated:=control_recipe_repeats_step(v_revision);
        SELECT a.next_attempt INTO v_next_attempt FROM control_recipe_occurrence_attempts(NEW.control_recipe_step_id) a;
        IF v_next_attempt IS NULL THEN
            RAISE EXCEPTION 'Poginghistorie van deze toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        v_max_poging:=nullif(v_next_attempt-1,0);
    ELSIF NEW.batch_id IS NOT NULL THEN
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND batch_id = NEW.batch_id;
    ELSE
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND lot_id = NEW.lot_id;
    END IF;
    IF NEW.poging <> coalesce(v_max_poging, 0) + 1 THEN
        RAISE EXCEPTION 'Poging moet % zijn', coalesce(v_max_poging, 0) + 1;
    END IF;

    -- Een herbewerking die nog niet gestart is (sinds 0021): de batch of het lot kan alleen die stap
    -- starten, en die start is dan de herbewerking (ook vanaf een ouder invoerscherm).
    SELECT * INTO v_opdracht FROM herbewerking
     WHERE status = 'open' AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id);
    IF FOUND THEN
        IF (v_repeated OR EXISTS (SELECT 1 FROM rework_order_application x WHERE x.order_id=v_opdracht.id))
           AND NOT EXISTS (
               SELECT 1 FROM rework_order_application x
               JOIN control_recipe_occurrence_progress(NEW.batch_id,v_revision) p ON p.snapshot_id=x.requested_snapshot_id
               WHERE x.order_id=v_opdracht.id AND p.snapshot_id=NEW.control_recipe_step_id
                 AND p.last_registration_id=x.source_registration_id AND p.state='done'
           ) THEN
            RAISE EXCEPTION 'Herbewerkingsopdracht past niet bij de huidige batchtoepassing en poging' USING ERRCODE='55000';
        END IF;
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN
            RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                (SELECT code FROM processtap WHERE id = v_opdracht.processtap_id);
        END IF;
        IF NOT NEW.herbewerking_start THEN
            NEW.herbewerking_start := true;
            NEW.reden := v_opdracht.reden;
        END IF;
    END IF;

    IF v_repeated AND (
        (NEW.herbewerking_start AND NOT EXISTS (
            SELECT 1 FROM herbewerking h JOIN rework_order_application x ON x.order_id=h.id
             WHERE h.batch_id=NEW.batch_id AND h.status='open' AND x.requested_snapshot_id=NEW.control_recipe_step_id
        )) OR
        (NOT NEW.herbewerking_start AND NEW.poging>1 AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=NEW.control_recipe_step_id AND p.state='rework_invalidated'
        ))
    ) THEN
        RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen vereist een geldige toepassingsopdracht of ongeldige voortgang' USING ERRCODE='55000';
    END IF;

    -- Wacht de batch of het lot op Kwaliteit, dan kan er niets starten (sinds 0022, #64).
    IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id)) THEN
        RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
            (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id JOIN processtap s ON s.id = x.processtap_id
              WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id) LIMIT 1);
    END IF;

    -- Herbewerking: een stap die al eens doorlopen is, zonder open stap (batch sinds 0021, D4).
    IF NEW.herbewerking_start THEN
        IF v_max_poging IS NULL THEN
            RAISE EXCEPTION 'Stap % is voor % nog niet doorlopen; geen herbewerking mogelijk', v_stap.code,
                CASE WHEN NEW.lot_id IS NULL THEN 'deze batch' ELSE 'dit lot' END;
        END IF;
        IF EXISTS (SELECT 1 FROM stapregistratie WHERE (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
            RAISE EXCEPTION '% heeft nog een open stap; rond die eerst af', CASE WHEN NEW.lot_id IS NULL THEN 'Batch' ELSE 'Lot' END;
        END IF;
        RETURN NEW;
    END IF;

    -- Interne herhaalde route: processtapcode identificeert de positie en open poging niet.
    IF v_repeated THEN
        SELECT EXISTS (SELECT 1 FROM control_recipe_registration_attempt a WHERE a.batch_id=NEW.batch_id
                        AND a.procedural_element_id=NEW.procedural_element_id AND a.status='open') INTO v_own_open;
        IF v_own_open THEN
            RAISE EXCEPTION 'Deze staptoepassing staat nog open' USING ERRCODE='55000';
        END IF;
        SELECT p.control_recipe_step_id INTO v_previous_snapshot
          FROM control_recipe_occurrence_route(v_revision) p
          JOIN control_recipe_occurrence_route(v_revision) x ON x.control_recipe_step_id=NEW.control_recipe_step_id
          JOIN control_recipe_step s ON s.id=p.control_recipe_step_id
          JOIN processtap d ON d.id=p.processtap_id
         WHERE p.required AND p.plek<x.plek AND (s.execution_level='batch' OR d.niveau='batch')
         ORDER BY p.plek DESC LIMIT 1;
        IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_step s WHERE s.id=v_previous_snapshot AND s.execution_level='batch'
        ) THEN
            RAISE EXCEPTION 'Uitvoeringsniveau van vorige verplichte toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=v_previous_snapshot AND p.state='done'
        ) THEN
            RAISE EXCEPTION 'Vorige verplichte batchtoepassing moet eerst afgerond en vrijgegeven zijn' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;

    -- Niets openzetten als dezelfde stap nog open staat.
    IF EXISTS (SELECT 1 FROM stapregistratie
                WHERE processtap_id = NEW.processtap_id
                  AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
        -- Met wie startte, waar en wanneer (sinds 0023, #55): meestal startte een andere pc hem, of een pc die
        -- offline was en zijn wachtrij later stuurde. Wie hem afmaakt, opent hem bij Bezig.
        RAISE EXCEPTION 'Stap % staat nog open: gestart door %. Open hem bij Bezig om hem af te maken.', v_stap.code,
            (SELECT format('%s op %s om %s', o.naam, p.naam, to_char(r.gestart_op, 'DD-MM-YYYY HH24:MI'))
               FROM stapregistratie r JOIN operator o ON o.id = r.operator_id JOIN pc p ON p.id = r.pc_id
              WHERE r.processtap_id = NEW.processtap_id AND (r.batch_id = NEW.batch_id OR r.lot_id = NEW.lot_id)
                AND r.status = 'open'
              LIMIT 1);
    END IF;

    -- Volgorde: de vorige stap van hetzelfde niveau in de route moet afgerond
    -- zijn, en nieuwer zijn dan de laatste registratie van deze stap
    -- (zo moet een lot na herbewerking alle volgende stappen opnieuw doen).
    v_vorige_id := CASE WHEN NEW.batch_id IS NOT NULL THEN batch_route_vorige(NEW.batch_id, v_stap.id) ELSE lot_execution_previous(NEW.lot_id, v_stap.id) END;

    -- Batch (sinds 0021): de vorige stap gedaan en deze nog niet, met herbewerkingen meegerekend.
    IF NEW.batch_id IS NOT NULL THEN
        IF v_vorige_id IS NOT NULL AND NOT batch_stap_gedaan(NEW.batch_id, v_vorige_id) THEN
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                        WHERE x.batch_id = NEW.batch_id AND x.processtap_id = v_vorige_id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id = v_vorige_id);
            END IF;
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id = v_vorige_id);
        END IF;
        IF batch_stap_gedaan(NEW.batch_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
        RETURN NEW;
    END IF;

    IF v_vorige_id IS NOT NULL THEN
        SELECT * INTO v_vorige FROM processtap WHERE id = v_vorige_id;
        SELECT * INTO v_vorige_reg FROM stapregistratie
         WHERE processtap_id = v_vorige.id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF NOT FOUND OR v_vorige_reg.status <> 'afgerond' THEN
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', v_vorige.code;
        END IF;
        -- Meet Kwaliteit in de vorige stap, dan eerst de vrijgave (sinds 0022).
        IF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_vorige_reg.id AND k.status <> 'vrijgegeven') THEN
            RAISE EXCEPTION 'Stap % wacht op Kwaliteit', v_vorige.code;
        END IF;

        SELECT * INTO v_deze_laatst FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF FOUND AND v_vorige_reg.afgerond_op <= v_deze_laatst.gestart_op THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
    ELSIF v_max_poging IS NOT NULL THEN
        -- Eerste stap van dit niveau: herhalen kan alleen via herbewerking.
        RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
    END IF;

    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.maak_herbewerking(p_nummer text, p_stapcode text, p_reden text, p_door uuid, p_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE
    v_batch  batch%ROWTYPE;
    v_lot    lot%ROWTYPE;
    v_stap   processtap%ROWTYPE;
    v_id     uuid;
BEGIN
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;

    SELECT * INTO v_batch FROM batch WHERE batchnummer = p_nummer FOR UPDATE;
    IF FOUND THEN
        IF NOT rework_order_permission(p_door,v_batch.id,NULL) THEN
            RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
        END IF;
        IF control_recipe_repeats_step(control_recipe_current_revision(v_batch.id)) THEN
            RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen is nog niet ondersteund' USING ERRCODE='55000';
        END IF;
        IF v_batch.status = 'in_lot' THEN
            RAISE EXCEPTION 'Batch % zit al in een lot; maak de herbewerking voor het lot', p_nummer;
        END IF;
        IF v_batch.status NOT IN ('in_productie', 'in_beoordeling') THEN
            RAISE EXCEPTION 'Batch % heeft status %; geen herbewerking mogelijk', p_nummer, v_batch.status;
        END IF;
        IF v_stap.niveau <> 'batch' OR NOT batch_in_route(v_batch.id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is geen batchstap in de route van deze batch', p_stapcode;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id = v_batch.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
            RAISE EXCEPTION 'Stap % is voor deze batch nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
        END IF;
        IF EXISTS (SELECT 1 FROM herbewerking WHERE batch_id = v_batch.id AND status = 'open') THEN
            RAISE EXCEPTION 'Voor batch % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
        END IF;
        IF v_batch.status = 'in_beoordeling' THEN
            RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
        END IF;
        INSERT INTO herbewerking (id, batch_id, processtap_id, reden, aangemaakt_door)
        VALUES (coalesce(p_id, gen_random_uuid()), v_batch.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
        RETURN v_id;
    END IF;

    SELECT * INTO v_lot FROM lot WHERE lotnummer = p_nummer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch of lot %', p_nummer; END IF;
    IF NOT rework_order_permission(p_door,NULL,v_lot.id) THEN
        RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_lot.status NOT IN ('in_productie', 'gereed') THEN
        RAISE EXCEPTION 'Lot % heeft status %; geen herbewerking mogelijk', p_nummer, v_lot.status;
    END IF;
    IF (v_stap.niveau <> 'lot' AND v_lot.direct_product_id IS NULL) OR NOT EXISTS (SELECT 1 FROM lot_execution_route(v_lot.id) r WHERE r.processtap_id=v_stap.id) THEN
        RAISE EXCEPTION 'Stap % is geen lotstap in de route van dit lot', p_stapcode;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id = v_lot.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
        RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
    END IF;
    IF EXISTS (SELECT 1 FROM herbewerking WHERE lot_id = v_lot.id AND status = 'open') THEN
        RAISE EXCEPTION 'Voor lot % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
    END IF;
    INSERT INTO herbewerking (id, lot_id, processtap_id, reden, aangemaakt_door)
    VALUES (coalesce(p_id, gen_random_uuid()), v_lot.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
    RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.start_herbewerking(p_lot uuid, p_stapcode text, p_reden text, p_pc uuid, p_operator uuid, p_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap  processtap%ROWTYPE;
    v_reg   uuid;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND OR (v_stap.niveau <> 'lot' AND NOT EXISTS (SELECT 1 FROM lot WHERE id = p_lot AND direct_product_id IS NOT NULL)) THEN
        RAISE EXCEPTION 'Herbewerking kan alleen naar een actieve lot-stap';
    END IF;
    INSERT INTO stapregistratie (id, processtap_id, lot_id, poging, herbewerking_start, reden, pc_id, operator_id)
    VALUES (coalesce(p_id, gen_random_uuid()), v_stap.id, p_lot,
            (SELECT coalesce(max(poging),0) + 1 FROM stapregistratie WHERE processtap_id = v_stap.id AND lot_id = p_lot),
            true, p_reden, p_pc, p_operator)
    RETURNING id INTO v_reg;
    RETURN v_reg;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.werkvoorraad(p_stapcode text)
 RETURNS TABLE(soort text, nummer text, sinds timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap    processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RETURN; END IF;

    -- De vorige stap hangt af van de route van het product (D55).
    IF v_stap.is_lot_stap THEN
        -- D191: in de lotstap wacht geen losse batch meer; lots uit de planning komen uit work_request_lot_candidates.
        RETURN;
    ELSIF v_stap.niveau = 'batch' THEN
        -- Volgende stap volgens de route (met herbewerkingen meegerekend, sinds 0021), plus de batches
        -- met een herbewerking naar deze stap die nog niet gestart is.
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'batch'::text AS soort, b.batchnummer AS nummer,
                   coalesce((SELECT max(r.afgerond_op) FROM stapregistratie r
                              WHERE r.batch_id = b.id AND r.processtap_id = v.vorige),
                            CASE WHEN b.status = 'gepland' THEN greatest(b.aangemaakt_op, b.geplande_dag::timestamptz) ELSE b.aangemaakt_op END) AS sinds
              FROM batch b
              CROSS JOIN LATERAL (SELECT batch_route_vorige(b.id, v_stap.id) AS vorige) v
             WHERE b.status IN ('in_productie', 'gepland')
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND (b.geplande_dag <= current_date OR batch_advanced(b.id))))
               -- 0169 (D120/D122): een batch onder werkvrijgave staat pas klaar als hij geldig is vrijgegeven.
               AND (b.status <> 'gepland' OR work_release_startable(b.id))
               AND batch_in_route(b.id, v_stap.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = b.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id
                                WHERE r.batch_id = b.id AND k.status = 'open')   -- wacht op Kwaliteit (sinds 0022)
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.processtap_id = v_stap.id AND r.status = 'open')
               AND NOT batch_stap_gedaan(b.id, v_stap.id)
               AND (v.vorige IS NULL OR batch_stap_gedaan(b.id, v.vorige))
            UNION ALL
            SELECT 'batch', b.batchnummer, h.aangemaakt_op
              FROM herbewerking h JOIN batch b ON b.id = h.batch_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND b.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.status = 'open')
            UNION ALL
            -- D199: rechtstreekse lots op deze stap.
            SELECT 'lot', l.lotnummer, coalesce((SELECT max(p.completed_at) FROM lot_contract_progress(l.id) p WHERE p.position<n.position), l.aangemaakt_op)
              FROM lot l
              CROSS JOIN LATERAL (SELECT p.* FROM lot_contract_progress(l.id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1) n
             WHERE l.direct_product_id IS NOT NULL AND l.status = 'in_productie' AND n.state = 'todo' AND n.step_id = v_stap.id AND direct_lot_startable(l.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id WHERE k.status = 'open' AND x.lot_id = l.id)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE l.direct_product_id IS NOT NULL AND h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    ELSE
        -- Lotstap na de lot-stap: vorige stap (laatste poging) afgerond en
        -- deze stap sindsdien nog niet gestart.
        -- Plus lots met een herbewerking naar deze stap die nog niet gestart is (sinds 0021).
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'lot'::text AS soort, l.lotnummer AS nummer, vr.afgerond_op AS sinds
              FROM lot l
              CROSS JOIN LATERAL (SELECT lot_execution_previous(l.id, v_stap.id) AS vorige) v
              JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v.vorige
                             ORDER BY r.poging DESC LIMIT 1) vr ON vr.status = 'afgerond'
                     AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = vr.id AND k.status <> 'vrijgegeven')
              LEFT JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v_stap.id
                                  ORDER BY r.poging DESC LIMIT 1) dr ON true
             WHERE l.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM lot_contract_progress(l.id))
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND (dr.id IS NULL OR dr.gestart_op < vr.afgerond_op)
            UNION ALL
            -- D151: lot met lotcontract: de eerstvolgende openstaande toepassing.
            SELECT 'lot', l.lotnummer, coalesce((SELECT max(p.completed_at) FROM lot_contract_progress(l.id) p WHERE p.position<n.position), l.aangemaakt_op)
              FROM lot l
              CROSS JOIN LATERAL (SELECT p.* FROM lot_contract_progress(l.id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1) n
             WHERE l.status = 'in_productie' AND n.state = 'todo' AND n.step_id = v_stap.id AND direct_lot_startable(l.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                                WHERE k.status = 'open' AND x.lot_id = l.id)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    END IF;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_problem(p_reg uuid, p_requirement text, p_equipment uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE q record; area uuid; s jsonb; state text;
BEGIN
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RETURN 'requirement_unknown'; END IF;
    IF q.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment a
            WHERE a.equipment_id=p_equipment AND a.equipment_class_id=q.equipment_class_id) THEN
        RETURN 'class';
    END IF;
    SELECT w.hierarchy_id INTO area FROM stapregistratie r JOIN lot_control_recipe l ON l.lot_id=r.lot_id
      JOIN work_request w ON w.id=l.work_request_id WHERE r.id=p_reg;
    IF area IS NULL OR NOT planning_equipment_in_area(p_equipment,area) THEN RETURN 'area'; END IF;
    IF q.minimum_capacity IS NOT NULL THEN
        IF q.capacity_property_definition_id IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,q.equipment_class_id,q.capacity_property_definition_id,
            q.capacity_unit_id,'minimum',q.minimum_capacity,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    SELECT h.status INTO state FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1;
    IF state='blocked' THEN RETURN 'blocked'; END IF;
    IF state IS NULL THEN RETURN 'status_unknown'; END IF;
    -- Bezet: gekozen in een andere open lotstap of gepland op een lopende job order.
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution'
                 AND j.lot_id IS DISTINCT FROM (SELECT r.lot_id FROM stapregistratie r WHERE r.id=p_reg)) THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_problem_at(p_reg uuid, p_requirement text, p_equipment uuid, p_at timestamp with time zone)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE now_ text; started timestamptz;
BEGIN
    IF lot_contract_equipment_blocked_at(p_reg,p_equipment,p_at) THEN RETURN 'blocked'; END IF;
    IF p_at IS NULL OR NOT isfinite(p_at) OR p_at>clock_timestamp()+interval '15 minutes' THEN RETURN 'time'; END IF;
    SELECT gestart_op INTO started FROM stapregistratie WHERE id=p_reg;
    IF started IS NULL OR p_at<started-interval '15 minutes' THEN RETURN 'time'; END IF;
    now_:=lot_contract_equipment_problem(p_reg,p_requirement,p_equipment);
    IF now_ IN ('requirement_unknown','class','area','capacity','capacity_unknown','status_unknown') THEN
        RETURN CASE WHEN now_='requirement_unknown' THEN 'other_requirement' ELSE now_ END;
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id
               WHERE u.equipment_id=p_equipment AND u.registration_id<>p_reg
                 AND coalesce(u.device_at,u.recorded_at)<=p_at
                 AND (r.status='open' OR (r.afgerond_op IS NOT NULL AND r.afgerond_op>p_at)))
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution'
                 AND j.lot_id IS DISTINCT FROM (SELECT r.lot_id FROM stapregistratie r WHERE r.id=p_reg)) THEN
        RETURN 'in_use';
    END IF;
    RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_json(p_job uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'batch_status',b.status,'direct_lot',coalesce(w.production_mode='direct_lot',false),'lot_id',j.lot_id,'lot_status',(SELECT l.status FROM lot l WHERE l.id=j.lot_id),'work_request_id',j.work_request_id,'work_request_code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'work_request_status',w.status,
        'production_order_id',j.production_order_id,'production_order_code',o.code,'hierarchy_id',j.hierarchy_id,'hierarchy_code',h.code,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id),
        -- D186: later gepland, uitgegeven en nog niet gestart: naar voren te halen; en het laatste besluit daarover.
        'can_advance',j.status='dispatched' AND CASE WHEN j.lot_id IS NULL THEN b.status='gepland' AND b.geplande_dag>current_date
            ELSE (j.planned_start AT TIME ZONE fabriekstijdzone())::date>current_date END,
        'advance',(SELECT jsonb_build_object('advanced_at',a.advanced_at,'advanced_by_name',ga.gebruikersnaam,'reason',a.reason,'valid_until',a.valid_until,'shift_name',a.shift_name)
                    FROM job_order_advance a JOIN gebruiker ga ON ga.id=a.advanced_by WHERE a.dispatch_id=(job_order_active_dispatch(j.id)).id
                   ORDER BY a.advanced_at DESC LIMIT 1))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
      JOIN production_order o ON o.id=j.production_order_id JOIN equipment_hierarchy h ON h.id=j.hierarchy_id
      LEFT JOIN work_request w ON w.id=j.work_request_id
     WHERE j.id=p_job
$function$;

CREATE OR REPLACE FUNCTION fabriek.planning_overview(p_include_closed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            -- D188: batches van deze order die (nog) geen lot hebben of in een lot van een andere order zitten.
            'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code)
                FROM job_order j LEFT JOIN work_request w ON w.id=j.work_request_id
               WHERE j.production_order_id=o.id AND w.production_order_id IS DISTINCT FROM o.id
                 AND planning_can_read(actor,j.hierarchy_id,o.product_id)),'[]'),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,'production_mode',w.production_mode,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released') OR EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
                 WHERE j.production_order_id=o.id AND j.work_request_id IS NULL AND j.status='completed' AND b.lot_id IS NULL AND b.status<>'afgekeurd'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id))
                OR EXISTS (SELECT 1 FROM job_order j WHERE j.production_order_id=o.id AND planning_can_read(actor,j.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_references(p_product uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF NOT planning_can_read(actor,NULL,p_product) AND NOT EXISTS (SELECT 1 FROM resource_area_scope sc
         WHERE planning_can_read(actor,sc.hierarchy_id,p_product)) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor dit product' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object(
        'releases',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'recipe_code',m.code,'revision',v.revision,
                'effective_from',r.effective_from,'withdrawn',EXISTS(SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=r.id),
                'nominal_batch_count',l.nominal_batch_count,'direct_lot',recipe_is_direct_lot(v.id),'reference_quantity',f.reference_quantity::text,
                'measurement_unit_id',f.reference_unit_id,'unit',u.symbol,
                -- D187 (K10): alleen gemeten duur van voltooide batches zonder herbewerking; zonder metingen NULL, nooit een schatting.
                'measured_duration',(SELECT jsonb_build_object('batches',count(*),'median_minutes',round(percentile_cont(0.5) WITHIN GROUP (ORDER BY d.minutes))::int)
                    FROM (SELECT extract(epoch FROM max(s.afgerond_op)-min(s.gestart_op))/60 AS minutes FROM job_order j JOIN stapregistratie s ON s.batch_id=j.batch_id
                           WHERE j.recipe_release_id=r.id AND j.status='completed' AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=j.batch_id)
                           GROUP BY j.id HAVING bool_and(s.afgerond_op IS NOT NULL)) d HAVING count(*)>0)) ORDER BY m.code,v.revision)
            FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
            LEFT JOIN recipe_lot_rule l ON l.recipe_version_id=v.id LEFT JOIN recipe_formula f ON f.recipe_version_id=v.id
            LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id
           WHERE m.product_id=p_product),'[]'),
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name,'level',h.level) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level IN ('area','cell') AND planning_can_read(actor,h.id,p_product)),'[]'));
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_detail(p_job uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid; ctx record;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    IF NOT planning_can_read(actor,j.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    RETURN jsonb_build_object('job',planning_job_json(p_job),
        'lot_history',coalesce((SELECT jsonb_agg(jsonb_build_object('from_code',f.code,'to_code',t.code,'reason',a.reason,'assigned_at',a.assigned_at,
                'assigned_by_name',g.gebruikersnaam) ORDER BY a.assignment_no)
            FROM job_order_lot_assignment a JOIN gebruiker g ON g.id=a.assigned_by LEFT JOIN work_request f ON f.id=a.from_work_request_id
            LEFT JOIN work_request t ON t.id=a.to_work_request_id WHERE a.job_order_id=j.id),'[]'),
        'warnings',to_jsonb(planning_resource_findings(p_job,false)),
        'equipment_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'description',q.description,
                'equipment_class_id',q.equipment_class_id,'required_count',q.required_count,'minimum_capacity',q.minimum_capacity::text,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'equipment_id',p.equipment_id,'equipment_code',e.code))
                    FROM job_order_equipment_plan p JOIN equipment e ON e.id=p.equipment_id
                   WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                   WHERE planning_equipment_in_area(e.id,j.hierarchy_id)),'[]')) ORDER BY q.code)
            FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
        'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'qualification_code',q.qualification_code,
                'qualification_description',q.qualification_description,'required_count',q.required_count,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'user_name',g.gebruikersnaam))
                    FROM job_order_personnel_plan p LEFT JOIN gebruiker g ON g.id=p.user_id
                   WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.gebruikersnaam) ORDER BY g.gebruikersnaam)
                    FROM gebruiker g WHERE planning_qualified(g.id,q.qualification_code,j.planned_start)),'[]')) ORDER BY q.code)
            FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
        'history',coalesce((SELECT jsonb_agg(jsonb_build_object('change_no',h.change_no,'from_status',h.from_status,'to_status',h.to_status,
                'changed_at',h.changed_at,'changed_by',h.changed_by,'changed_by_name',g.gebruikersnaam,'reason',h.reason) ORDER BY h.change_no)
            FROM job_order_status_history h JOIN gebruiker g ON g.id=h.changed_by WHERE h.job_order_id=j.id),'[]'),
        'dispatches',coalesce((SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'request_id',d.request_id,'released_at',d.released_at,
                'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until,
                'revoked_at',x.revoked_at,'revoked_by_name',gx.gebruikersnaam,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
            FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
            LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id LEFT JOIN gebruiker gx ON gx.id=x.revoked_by
           WHERE d.job_order_id=j.id),'[]'),
        'responses',CASE WHEN j.lot_id IS NOT NULL THEN (SELECT jsonb_build_array(jsonb_build_object('batch_id',NULL,'batchnummer',NULL,'batch_status',NULL,
                'lotnummer',l.lotnummer,'lot_status',l.status,'started_at',(SELECT min(r.gestart_op) FROM stapregistratie r WHERE r.lot_id=l.id),'lot_id',l.id)) FROM lot l WHERE l.id=j.lot_id)
            WHEN j.batch_id IS NULL THEN '[]'::jsonb ELSE (SELECT jsonb_build_array(jsonb_build_object(
                'batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'started_at',b.gestart_op,'lot_id',b.lot_id))
            FROM batch b WHERE b.id=j.batch_id) END);
END $function$;

REVOKE ALL ON FUNCTION recipe_is_direct_lot(uuid),recipe_set_direct_lot(uuid,integer,boolean),planning_direct_lot_create(uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,text),
    direct_lot_request_cancel(uuid,uuid,text),direct_lot_scales(uuid,numeric),direct_lot_findings(uuid),direct_lot_create(uuid,uuid),direct_lot_contract_capture(uuid,uuid),
    direct_lot_member_guard(),direct_lot_evidence_required(),direct_lot_startable(uuid),direct_lot_start(uuid),direct_lot_end(),lot_scope_products(uuid) FROM PUBLIC;

-- Vasthouden van een rechtstreeks lot door de ploegleider, zoals bij een batch: zolang het duurt start er geen nieuwe stap.
CREATE TABLE lot_execution_hold (
    id uuid PRIMARY KEY,
    lot_id uuid NOT NULL REFERENCES lot(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 2000),
    held_by uuid NOT NULL REFERENCES gebruiker(id),
    held_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    release_request_id uuid UNIQUE,
    release_reason text CHECK (release_reason IS NULL OR char_length(btrim(release_reason)) BETWEEN 3 AND 2000),
    released_by uuid REFERENCES gebruiker(id),
    released_at timestamptz,
    CHECK (num_nonnulls(released_at,released_by,release_reason,release_request_id) IN (0,4))
);
CREATE UNIQUE INDEX lot_execution_hold_open ON lot_execution_hold(lot_id) WHERE released_at IS NULL;
REVOKE ALL ON lot_execution_hold FROM PUBLIC;
CREATE FUNCTION lot_execution_hold_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Vasthouden wordt niet verwijderd' USING ERRCODE='55000'; END IF;
    IF OLD.released_at IS NOT NULL OR (NEW.id,NEW.lot_id,NEW.job_order_id,NEW.reason,NEW.held_by,NEW.held_at)
       IS DISTINCT FROM (OLD.id,OLD.lot_id,OLD.job_order_id,OLD.reason,OLD.held_by,OLD.held_at) THEN
        RAISE EXCEPTION 'Vasthouden is onveranderlijk; alleen eenmaal vrijgeven' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_execution_hold_guard BEFORE DELETE OR UPDATE ON lot_execution_hold FOR EACH ROW EXECUTE FUNCTION lot_execution_hold_guard();
CREATE TRIGGER lot_execution_hold_audit AFTER INSERT OR UPDATE ON lot_execution_hold FOR EACH ROW EXECUTE FUNCTION log_config();

-- Uitgegeven en lopende rechtstreekse lots binnen de eigen bevoegdheid, voor het uitvoeringsoverzicht van de ploegleider.
CREATE FUNCTION direct_lot_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(x.data ORDER BY x.planned_start,x.lotnummer) FROM (
        SELECT direct_lot_read(l.lotnummer) AS data,j.planned_start,l.lotnummer FROM lot l JOIN job_order j ON j.lot_id=l.id
         WHERE l.direct_product_id IS NOT NULL AND (j.status IN ('dispatched','in_execution') OR l.status='in_productie' AND j.status='completed')) x
        WHERE x.data IS NOT NULL),'[]');
END $$;
REVOKE ALL ON FUNCTION direct_lot_overview() FROM PUBLIC;

CREATE FUNCTION direct_lot_hold_set(p_id uuid,p_number text,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev lot_execution_hold%ROWTYPE; l lot%ROWTYPE; j job_order%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_number IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en lot vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO l FROM lot WHERE lotnummer=p_number FOR UPDATE;
    SELECT * INTO prev FROM lot_execution_hold WHERE id=p_id;
    IF FOUND THEN
        IF prev.lot_id IS DISTINCT FROM l.id OR prev.held_by<>actor THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    IF l.direct_product_id IS NULL THEN RAISE EXCEPTION 'Alleen een lot zonder batches wordt zo vastgehouden' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE lot_id=l.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot vast te houden' USING ERRCODE='42501';
    END IF;
    IF l.status<>'in_productie' OR j.status NOT IN ('in_execution','completed') THEN
        RAISE EXCEPTION 'Alleen een gestart lot dat nog loopt kan worden vastgehouden' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold WHERE lot_id=l.id AND released_at IS NULL) THEN
        RAISE EXCEPTION 'Lot % wordt al vastgehouden',l.lotnummer USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_execution_hold(id,lot_id,job_order_id,reason,held_by) VALUES (p_id,l.id,j.id,btrim(p_reason),actor);
    RETURN jsonb_build_object('status','held','id',p_id);
END $$;

CREATE FUNCTION direct_lot_hold_release(p_id uuid,p_hold uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; h lot_execution_hold%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_hold IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en vasthouden vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    PERFORM 1 FROM lot WHERE id=(SELECT lot_id FROM lot_execution_hold WHERE id=p_hold) FOR UPDATE;
    SELECT * INTO h FROM lot_execution_hold WHERE id=p_hold FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend vasthouden' USING ERRCODE='23503'; END IF;
    IF NOT control_recipe_change_permits(actor,'execution.hold',h.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot vrij te geven' USING ERRCODE='42501';
    END IF;
    IF h.release_request_id=p_id AND h.released_by=actor THEN RETURN jsonb_build_object('status','replayed','id',h.id); END IF;
    IF h.released_at IS NOT NULL THEN RAISE EXCEPTION 'Dit lot is al vrijgegeven' USING ERRCODE='55000'; END IF;
    UPDATE lot_execution_hold SET release_request_id=p_id,release_reason=btrim(p_reason),released_by=actor,released_at=clock_timestamp() WHERE id=p_hold;
    RETURN jsonb_build_object('status','released','id',h.id);
END $$;

-- Naar voren gehaald (D186): alleen ja/nee, tot het eind van de dienst waarin het besluit is genomen.
CREATE FUNCTION lot_advanced(p_lot uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM job_order j JOIN job_order_advance a ON a.dispatch_id=(job_order_active_dispatch(j.id)).id
                    WHERE j.lot_id=p_lot AND j.status='dispatched' AND a.valid_until>now())
$$;
REVOKE ALL ON FUNCTION lot_execution_hold_guard(),direct_lot_hold_set(uuid,text,text,text),direct_lot_hold_release(uuid,uuid,text,text),lot_advanced(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.work_advance_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ctx record; b batch%ROWTYPE; f text[]:='{}'; now_ timestamptz:=clock_timestamp(); span tstzrange;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    d:=job_order_active_dispatch(p_job);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RETURN ARRAY['not_dispatched']; END IF;
    SELECT * INTO b FROM batch WHERE id=j.batch_id;
    IF j.lot_id IS NULL AND b.status<>'gepland' THEN RETURN ARRAY['already_started']; END IF;
    IF coalesce(b.geplande_dag,(j.planned_start AT TIME ZONE fabriekstijdzone())::date)<=current_date THEN RETURN ARRAY['not_later']; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=now_ THEN f:=array_append(f,'dispatch_expired'); END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=d.recipe_release_id) THEN f:=array_append(f,'release_withdrawn'); END IF;
    ctx:=planning_release_context(d.recipe_release_id);
    IF recipe_effective_release(ctx.master_recipe_id,now_,now_) IS DISTINCT FROM ctx.recipe_version_id THEN f:=array_append(f,'recipe_not_effective'); END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN f:=array_append(f,'batch_held'); END IF;
    span:=tstzrange(now_,now_+(j.planned_end-j.planned_start),'[)');
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order_equipment_plan p2 ON p2.equipment_id=p.equipment_id AND p2.removed_at IS NULL
                 JOIN job_order j2 ON j2.id=p2.job_order_id AND j2.id<>j.id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                  AND (j2.status='in_execution' OR (j2.status='dispatched' AND (tstzrange(j2.planned_start,j2.planned_end,'[)') && span OR batch_advanced(j2.batch_id) OR lot_advanced(j2.lot_id))))) THEN
        f:=array_append(f,'equipment_conflict');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL AND NOT planning_qualified(p.user_id,q.qualification_code,now_)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN f:=f||control_recipe_start_findings(j.id); END IF;
    RETURN f;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_advance_confirmed(p_request uuid, p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; j job_order%ROWTYPE; product uuid; prev job_order_advance%ROWTYPE; shift record; f text[]; nr text; result job_order_advance%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL THEN RAISE EXCEPTION 'Verzoek-ID vereist' USING ERRCODE='22023'; END IF;
    -- Zelfde slotvolgorde als de werkuitgifte: order, work request, batch, job order.
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    PERFORM 1 FROM lot WHERE id=(SELECT lot_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.release',planning_area_code(j.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Werk naar voren halen doet de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM job_order_advance WHERE id=p_request;
    IF FOUND THEN
        IF prev.advanced_by<>actor OR prev.job_order_id<>p_job THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander besluit' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','valid_until',prev.valid_until,'shift_name',prev.shift_name);
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'De batch is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Naar voren halen vereist een reden' USING ERRCODE='23514'; END IF;
    SELECT naam,eind_op INTO shift FROM ploeg_van(clock_timestamp());
    IF NOT FOUND THEN RAISE EXCEPTION 'Er loopt nu geen dienst; werk naar voren halen kan alleen binnen een dienst' USING ERRCODE='55000'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    f:=work_advance_findings(p_job);
    IF cardinality(f)>0 THEN RETURN jsonb_build_object('status','blocked','blockers',to_jsonb(f)); END IF;
    INSERT INTO job_order_advance(id,job_order_id,dispatch_id,planned_start,shift_name,advanced_by,valid_until,reason)
    VALUES (p_request,p_job,(job_order_active_dispatch(p_job)).id,j.planned_start,shift.naam,actor,shift.eind_op,btrim(p_reason)) RETURNING * INTO result;
    SELECT batchnummer INTO nr FROM batch WHERE id=j.batch_id;
    IF j.lot_id IS NOT NULL THEN SELECT lotnummer INTO nr FROM lot WHERE id=j.lot_id; END IF;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,lotnummer,product_id,voor_rollen,bron_id)
    VALUES ('vervroegd','info',format('%s naar voren gehaald door %s (gepland %s): %s',nr,(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
            to_char(j.planned_start AT TIME ZONE fabriekstijdzone(),'DD-MM HH24:MI'),btrim(p_reason)),CASE WHEN j.lot_id IS NULL THEN nr END,CASE WHEN j.lot_id IS NOT NULL THEN nr END,product,ARRAY['planner','productiemanager'],result.id);
    RETURN jsonb_build_object('status','advanced','valid_until',result.valid_until,'shift_name',result.shift_name,'batchnummer',CASE WHEN j.lot_id IS NULL THEN nr END,'lotnummer',CASE WHEN j.lot_id IS NOT NULL THEN nr END);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.batch_work_context(p_numbers text[])
 RETURNS TABLE(batch_number text, product_code text, product_name text, recipe_code text, recipe_name text, recipe_revision integer, order_code text, lot_number text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT b.batchnummer,p.code,p.naam,recipe.code,recipe.name,recipe.revision,work.code,l.lotnummer
      FROM batch b
      LEFT JOIN product p ON p.id=b.product_id
      LEFT JOIN lot l ON l.id=b.lot_id
      LEFT JOIN LATERAL (SELECT m.code,v.name,v.revision FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
            JOIN master_recipe_version v ON v.id=r.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id
           WHERE c.batch_id=b.id ORDER BY r.revision DESC LIMIT 1) recipe ON true
      LEFT JOIN LATERAL (SELECT o.code FROM job_order j JOIN production_order o ON o.id=j.production_order_id
           WHERE j.batch_id=b.id ORDER BY j.created_at DESC,j.id LIMIT 1) work ON true
     WHERE b.batchnummer=ANY(p_numbers)
    UNION ALL
    -- Rechtstreeks lot: dezelfde regel, onder zijn eigen nummer.
    SELECT l.lotnummer,p.code,p.naam,m.code,v.name,v.revision,o.code,NULL
      FROM lot l JOIN product p ON p.id=l.direct_product_id JOIN job_order j ON j.lot_id=l.id JOIN production_order o ON o.id=j.production_order_id
      JOIN recipe_release r ON r.id=j.recipe_release_id JOIN master_recipe_version v ON v.id=r.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id
     WHERE l.lotnummer=ANY(p_numbers)
$function$;

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_options(p_reg uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT coalesce(jsonb_agg(jsonb_build_object('requirement_code',q.requirement_code,'element_code',q.element_code,
        'description',q.description,'required_count',q.required_count,
        'chosen',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name)
                ORDER BY e.code) FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id
                WHERE u.registration_id=p_reg AND u.requirement_code=q.requirement_code),'[]'::jsonb),
        'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
                'problem',lot_contract_equipment_problem(p_reg,q.requirement_code,e.id))
                -- Rechtstreeks lot: wat de planner koos, om te tonen; de operator legt vast wat hij echt gebruikt.
                ||CASE WHEN EXISTS (SELECT 1 FROM stapregistratie r JOIN job_order j ON j.lot_id=r.lot_id JOIN job_order_equipment_plan p ON p.job_order_id=j.id AND p.removed_at IS NULL
                    JOIN recipe_equipment_requirement x ON x.id=p.recipe_equipment_requirement_id
                   WHERE r.id=p_reg AND p.equipment_id=e.id AND x.code=q.requirement_code) THEN jsonb_build_object('planned',true) ELSE '{}'::jsonb END ORDER BY e.code)
                FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                WHERE NOT EXISTS (SELECT 1 FROM lot_contract_equipment_use u WHERE u.registration_id=p_reg AND u.equipment_id=e.id)),'[]'::jsonb))
        ORDER BY q.requirement_code),'[]'::jsonb)
      FROM lot_contract_step_equipment(p_reg) q
$function$;

CREATE OR REPLACE FUNCTION fabriek.execution_paper_entry(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid, p_begin timestamp with time zone, p_eind timestamp with time zone, p_reden text, p_waarden jsonb, p_grondstoffen jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_stap processtap%ROWTYPE; v_batch batch%ROWTYPE; v_lot uuid;
 v_products uuid[]; v_product uuid; v_id uuid; v_old_actor text;
BEGIN
 v_actor:=execution_transaction_actor();
 IF length(btrim(coalesce(p_reden,''))) NOT BETWEEN 1 AND 500 THEN
   RAISE EXCEPTION 'Motivatie voor papieren nalevering vereist';
 END IF;
 SELECT * INTO v_stap FROM processtap WHERE code=p_stapcode AND actief;
 IF NOT FOUND OR v_stap.soort='keuring' THEN RAISE EXCEPTION 'Papieren nalevering alleen voor productiestappen'; END IF;
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator) OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Oorspronkelijke operator en actief werkstation vereist';
 END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
   JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode' WHERE f.gemeten_door='kwaliteit') THEN
   RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
 END IF;
 -- D191: van papier kwam alleen de oude lotvorming binnen; een lot vorm je nu altijd in de lotstap.
 IF v_stap.is_lot_stap THEN PERFORM legacy_lot_formation_retired(); END IF;
 IF EXISTS (SELECT 1 FROM lot WHERE lotnummer=p_nummer AND direct_product_id IS NOT NULL) THEN
   RAISE EXCEPTION 'Nainvoeren van papier kan nog niet voor een lot zonder batches' USING ERRCODE='55000';
 END IF;
 IF v_stap.niveau='batch' THEN
   SELECT * INTO v_batch FROM batch WHERE batchnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   v_products:=ARRAY[v_batch.product_id];
 ELSE
   SELECT id INTO v_lot FROM lot WHERE lotnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lot'; END IF;
   PERFORM 1 FROM batch WHERE lot_id=v_lot ORDER BY id FOR SHARE;
   SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
   IF coalesce(cardinality(v_products),0)=0 THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
 END IF;
 FOREACH v_product IN ARRAY v_products LOOP
   IF NOT authorization_permits(v_actor,'execution.correct',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.start',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.record',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.complete',NULL,v_product,NULL)
      OR (v_stap.is_lot_stap AND NOT authorization_permits(v_actor,'execution.lot.create',NULL,v_product,NULL)) THEN
     RAISE EXCEPTION 'Geen actuele bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
   END IF;
 END LOOP;
 -- Alleen de digitale transcribent is persoonlijk geauthenticeerd.
 -- De oorspronkelijke operator is een verklaring afkomstig van papier.
 v_old_actor:=current_setting('fabriek.gebruiker',true);
 PERFORM set_config('fabriek.gebruiker',(SELECT gebruikersnaam FROM gebruiker WHERE id=v_actor),true);
 v_id:=lever_stap_na(p_stapcode,p_nummer,p_batches,p_pc,p_operator,p_begin,p_eind,btrim(p_reden),v_actor,p_waarden,p_grondstoffen);
 IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=v_id AND herbewerking_start) THEN
   RAISE EXCEPTION 'Herbewerking niet via gewone papieren nalevering';
 END IF;
 PERFORM set_config('fabriek.gebruiker',coalesce(v_old_actor,''),true);
 RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_requirements_list(p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'equipment_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'personnel_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'instructions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'specification_links',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'direct_lot',recipe_is_direct_lot(v.id),
   'lot_formation',(SELECT to_jsonb(x) FROM recipe_lot_formation x WHERE x.recipe_version_id=v.id),
   'lot_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.parameter_id,x.category)
       FROM recipe_lot_parameter_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_material_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.material_requirement_id)
       FROM recipe_lot_material_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'compatibility_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $function$;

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
 SELECT 'execution'::text,'recipe_step_binding'::text,((SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id))::text,((CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-'execution_level' ELSE to_jsonb(x) END)-ARRAY['id','recipe_version_id','procedural_element_id','processtap_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_step_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'execution'::text,'recipe_parameter_binding'::text,((SELECT code FROM recipe_parameter WHERE id=x.parameter_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id','veld_id','veld_processtap_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id),'processtap_code',(SELECT code FROM processtap WHERE id=x.veld_processtap_id)) FROM recipe_parameter_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction_adjustment'::text,((SELECT code FROM recipe_instruction WHERE id=x.instruction_id))::text,jsonb_build_object('instruction_code',(SELECT code FROM recipe_instruction WHERE id=x.instruction_id),'adjustable_after_start_by','shift_supervisor') FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_execution_option'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.code)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_execution_option x WHERE x.recipe_version_id=p_version
      UNION ALL
      SELECT 'lot','recipe_direct_lot','production',jsonb_build_object('production_mode','direct_lot') FROM recipe_direct_lot d WHERE d.recipe_version_id=p_version
      UNION ALL
      SELECT 'lot','recipe_lot_formation','formation',jsonb_build_object('element_code',e.code)
      FROM recipe_lot_formation f JOIN recipe_step_binding b ON b.id=f.step_binding_id
      JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE f.recipe_version_id=p_version
      UNION ALL
      SELECT 'lot','recipe_lot_parameter_scale',jsonb_build_array(p.code,s.category)::text,
          (to_jsonb(s)-ARRAY['id','recipe_version_id','parameter_id','mass_parameter_id'])
          || jsonb_build_object('element_code',e.code,'mass_parameter_code',source.code,'mass_element_code',se.code,
                                'mass_field_id',field.veld_id)
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
      LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
      LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
      LEFT JOIN recipe_procedural_element se ON se.id=source.procedural_element_id
      LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=s.recipe_version_id AND field.parameter_id=source.id
      WHERE s.recipe_version_id=p_version
      UNION ALL
      SELECT 'lot','recipe_lot_material_scale',m.code,
          (to_jsonb(s)-ARRAY['id','recipe_version_id','material_requirement_id','mass_parameter_id'])
          || jsonb_build_object('mass_parameter_code',source.code)
      FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
      LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
      WHERE s.recipe_version_id=p_version
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_record_label(p_version uuid, p_record uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT COALESCE(
  (SELECT CASE e.kind WHEN 'procedure' THEN 'Procedure ' WHEN 'unit_procedure' THEN 'Deelprocedure '
     WHEN 'operation' THEN 'Bewerking ' ELSE 'Receptfase ' END||e.code||' — '||e.name
     FROM recipe_procedural_element e WHERE e.id=p_record AND e.recipe_version_id=p_version),
  (SELECT 'Parameter '||p.code||' — '||p.name FROM recipe_parameter p WHERE p.id=p_record AND p.recipe_version_id=p_version),
  (SELECT CASE l.category WHEN 'target' THEN 'Doelwaarde' WHEN 'operating_tolerance' THEN 'Tolerantie'
     WHEN 'process_limit' THEN 'Procesgrens' WHEN 'specification_limit' THEN 'Specificatiegrens'
     ELSE 'Regelkaartgrens' END||' van parameter '||p.code
     FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
     WHERE l.id=p_record AND l.recipe_version_id=p_version),
  (SELECT 'Formule' FROM recipe_formula f WHERE f.id=p_record AND f.recipe_version_id=p_version),
  (SELECT 'Materiaal '||m.code FROM recipe_material_requirement m WHERE m.id=p_record AND m.recipe_version_id=p_version),
  (SELECT 'Middelenvereiste '||q.code||' ('||q.equipment_class_code||')' FROM recipe_equipment_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Personeelsvereiste '||q.code||' ('||q.qualification_code||')' FROM recipe_personnel_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Instructie '||i.code FROM recipe_instruction i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Koppeling '||e.code||' → '||b.processtap_code FROM recipe_step_binding b
     JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Veldkoppeling '||p.code||' → '||b.veld_code FROM recipe_parameter_binding b
     JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Uitvoeringskeuze '||o.code||' van parameter '||p.code FROM recipe_execution_option o
     JOIN recipe_parameter p ON p.id=o.parameter_id WHERE o.id=p_record AND o.recipe_version_id=p_version),
  (SELECT 'Schaalregel '||r.code FROM recipe_scaling_rule r WHERE r.id=p_record AND r.recipe_version_id=p_version),
  (SELECT 'Schaalinvoer '||i.code FROM recipe_scaling_input i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Afhankelijkheid '||a.code||' → '||b.code FROM recipe_dependency d
     JOIN recipe_procedural_element a ON a.id=d.predecessor_id JOIN recipe_procedural_element b ON b.id=d.successor_id
     WHERE d.id=p_record AND d.recipe_version_id=p_version),
  (SELECT 'Rechtstreeks een lot' FROM recipe_direct_lot x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotnorm' FROM recipe_lot_rule x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotvorming' FROM recipe_lot_formation x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotgrens van parameter '||p.code FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version),
  (SELECT 'Lotmateriaal '||m.code FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version))
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_review_contributors(p_version uuid)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE people uuid[]; unknown_count bigint;
BEGIN
 WITH entries AS (
 SELECT actor_user_id,actor_origin FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_direct_lot','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 )
 SELECT count(*) FILTER (WHERE actor_origin IS DISTINCT FROM 'personal' OR actor_user_id IS NULL)
 INTO unknown_count FROM entries;
 IF unknown_count>0 THEN
   RAISE EXCEPTION 'MBR bevat niet persoonlijk bewezen wijzigingen' USING ERRCODE='23514';
 END IF;
 SELECT ARRAY(SELECT DISTINCT actor FROM (
 SELECT created_by AS actor FROM master_recipe_version WHERE id=p_version
 UNION ALL SELECT created_by FROM recipe_change_request WHERE recipe_version_id=p_version
 UNION ALL SELECT actor_user_id FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_direct_lot','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 ) s WHERE actor IS NOT NULL ORDER BY actor) INTO people;
 RETURN people;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_review_snapshot(p_version uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg((CASE WHEN x.no_limit_reason IS NULL THEN to_jsonb(x)-'no_limit_reason' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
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
 'recipe_step_binding',COALESCE((SELECT jsonb_agg((CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-'execution_level' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_step_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END)
 || (CASE WHEN EXISTS (SELECT 1 FROM recipe_instruction_adjustment WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_execution_option WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_instruction_adjustment',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_execution_option',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_execution_option x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END) || coalesce((SELECT jsonb_build_object('recipe_direct_lot',to_jsonb(d)) FROM recipe_direct_lot d WHERE d.recipe_version_id=v.id),'{}'::jsonb)
              || coalesce((SELECT jsonb_build_object('recipe_lot_formation',to_jsonb(f))
                 FROM recipe_lot_formation f WHERE f.recipe_version_id=v.id),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_parameter_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_material_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
         FROM master_recipe_version v WHERE v.id=p_version
$function$;

-- Uitgifte en receptbewijs van een rechtstreeks lot, voor het lotpaspoort. NULL: geen rechtstreeks lot of geen inzage.
CREATE FUNCTION direct_lot_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); l lot%ROWTYPE;
BEGIN
    SELECT * INTO l FROM lot WHERE lotnummer=p_number;
    IF l.direct_product_id IS NULL OR authorization_read_lot(actor,l.id) IS NOT TRUE THEN RETURN NULL; END IF;
    RETURN (SELECT jsonb_build_object('lot_number',l.lotnummer,'lot_status',l.status,'work_request_code',w.code,'job_order_code',j.code,'job_status',j.status,
            'production_order_code',o.code,'external_reference',o.external_reference,'area_code',h.code,'planned_quantity',j.planned_quantity::text,'unit',u.symbol,
            'recipe_code',m.code,'recipe_revision',v.revision,'recipe_name',v.name,
            'dispatches',(SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',g.gebruikersnaam,
                    'revoked_at',x.revoked_at,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
                FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id WHERE d.job_order_id=j.id),
            'hold',(SELECT jsonb_build_object('id',x.id,'reason',x.reason,'held_at',x.held_at,'held_by',g.gebruikersnaam) FROM lot_execution_hold x JOIN gebruiker g ON g.id=x.held_by
                WHERE x.lot_id=l.id AND x.released_at IS NULL),
            'may_hold',control_recipe_change_permits(actor,'execution.hold',j.id),
            'state',CASE WHEN l.status='vervallen' THEN 'cancelled' WHEN l.status='geblokkeerd' THEN 'aborted'
                WHEN EXISTS (SELECT 1 FROM lot_execution_hold x WHERE x.lot_id=l.id AND x.released_at IS NULL) THEN 'held'
                WHEN l.status='gereed' THEN 'complete' WHEN j.status='completed' THEN 'rework'
                WHEN j.status='in_execution' THEN 'running' WHEN j.status='dispatched' THEN 'ready' ELSE 'not_released' END,
            'steps',(SELECT jsonb_agg(jsonb_build_object('position',p.position,'step_code',s.code,'step_name',s.naam,'element_code',e.code,'element_name',e.name,
                    'state',p.state,'attempt_no',p.attempt_no) ORDER BY p.position)
                FROM lot_contract_progress(l.id) p JOIN processtap s ON s.id=p.step_id JOIN recipe_procedural_element e ON e.id=p.occurrence_id))
        FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=j.production_order_id
        JOIN equipment_hierarchy h ON h.id=j.hierarchy_id JOIN measurement_unit u ON u.id=j.measurement_unit_id
        JOIN recipe_release r ON r.id=j.recipe_release_id JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
       WHERE j.lot_id=l.id);
END $$;
REVOKE ALL ON FUNCTION direct_lot_read(text) FROM PUBLIC;
