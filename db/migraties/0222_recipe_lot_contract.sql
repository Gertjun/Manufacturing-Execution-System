-- D140: versioned lot formation and scaling definitions under the existing MOC lock.
SET search_path=fabriek,public;

CREATE TABLE recipe_lot_formation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id),
    step_binding_id uuid NOT NULL,
    FOREIGN KEY (recipe_version_id,step_binding_id) REFERENCES recipe_step_binding(recipe_version_id,id)
);

CREATE TABLE recipe_lot_parameter_scale (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    parameter_id uuid NOT NULL,
    category text NOT NULL,
    basis text NOT NULL CHECK (basis IN ('fixed','batch_count','measured_mass')),
    mass_parameter_id uuid,
    mass_unit_id uuid REFERENCES measurement_unit(id),
    reference_mass numeric,
    aggregation text,
    UNIQUE (recipe_version_id,parameter_id,category),
    FOREIGN KEY (recipe_version_id,parameter_id,category)
        REFERENCES recipe_parameter_limit(recipe_version_id,parameter_id,category),
    FOREIGN KEY (recipe_version_id,mass_parameter_id) REFERENCES recipe_parameter(recipe_version_id,id),
    CHECK (
        (basis IN ('fixed','batch_count') AND num_nonnulls(mass_parameter_id,mass_unit_id,reference_mass,aggregation)=0)
        OR
        (basis='measured_mass' AND num_nonnulls(mass_parameter_id,mass_unit_id,reference_mass,aggregation)=4
         AND reference_mass>0 AND reference_mass<'Infinity'::numeric
         AND aggregation IN ('sum_participating_batches','single_lot_attempt'))
    )
);

CREATE TRIGGER recipe_lot_formation_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_lot_formation
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_lot_parameter_scale_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_lot_parameter_scale
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_lot_formation_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_lot_formation
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_lot_parameter_scale_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_lot_parameter_scale
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

CREATE FUNCTION recipe_save_lot_formation(p_version uuid,p_expected integer,p_step_binding uuid)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_step_binding IS NULL THEN
        DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version;
    ELSE
        INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (p_version,p_step_binding)
        ON CONFLICT (recipe_version_id) DO UPDATE SET step_binding_id=excluded.step_binding_id;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_lot_parameter_scale(p_version uuid,p_expected integer,p_parameter uuid,p_category text,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_basis IS NULL THEN
        DELETE FROM recipe_lot_parameter_scale
        WHERE recipe_version_id=p_version AND parameter_id=p_parameter AND category=p_category;
    ELSE
        INSERT INTO recipe_lot_parameter_scale(recipe_version_id,parameter_id,category,basis,
            mass_parameter_id,mass_unit_id,reference_mass,aggregation)
        VALUES (p_version,p_parameter,p_category,p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation)
        ON CONFLICT (recipe_version_id,parameter_id,category) DO UPDATE SET
            basis=excluded.basis,mass_parameter_id=excluded.mass_parameter_id,mass_unit_id=excluded.mass_unit_id,
            reference_mass=excluded.reference_mass,aggregation=excluded.aggregation;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_lot_contract_blockers(p_version uuid)
RETURNS TABLE(code text,record_id uuid,detail text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
    WHERE NOT EXISTS (SELECT 1 FROM formation f JOIN first_lot l ON l.binding_id=f.step_binding_id WHERE l.required)
    UNION ALL
    SELECT 'lot_parameter_scale_missing',l.id,'Een lotgrens vereist een expliciete schaalgrondslag'
    FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
    JOIN phases ph ON ph.procedural_element_id=p.procedural_element_id AND ph.execution_level='lot'
    WHERE l.recipe_version_id=p_version AND NOT EXISTS (
        SELECT 1 FROM scales s WHERE s.parameter_id=l.parameter_id AND s.category=l.category)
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
$$;

REVOKE ALL ON recipe_lot_formation,recipe_lot_parameter_scale FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_save_lot_formation(uuid,integer,uuid),
    recipe_save_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text),
    recipe_lot_contract_blockers(uuid) FROM PUBLIC;

-- Preserve existing review snapshots byte-for-byte when no contract has been configured.
DO $moc$
DECLARE def text; modified text;
BEGIN
    def:=pg_get_functiondef('fabriek.recipe_review_snapshot(uuid)'::regprocedure);
    modified:=replace(def,' FROM master_recipe_version v WHERE v.id=p_version',
        $sql$ || coalesce((SELECT jsonb_build_object('recipe_lot_formation',to_jsonb(f))
                 FROM recipe_lot_formation f WHERE f.recipe_version_id=v.id),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_parameter_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
         FROM master_recipe_version v WHERE v.id=p_version$sql$);
    IF modified=def THEN RAISE EXCEPTION '0222: review snapshot anchor missing'; END IF;
    EXECUTE modified;

    def:=pg_get_functiondef('fabriek.recipe_comparison_rows(uuid)'::regprocedure);
    EXECUTE replace(def,chr(10)||'$function$', $sql$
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
$function$$sql$);

    def:=pg_get_functiondef('fabriek.recipe_release_blockers(uuid)'::regprocedure);
    EXECUTE replace(def,chr(10)||'$function$', $sql$
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
$function$$sql$);
END $moc$;
