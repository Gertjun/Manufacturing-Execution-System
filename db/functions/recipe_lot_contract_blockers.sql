-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

REVOKE ALL ON FUNCTION recipe_lot_contract_blockers(uuid) FROM PUBLIC;
