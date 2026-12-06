-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: ook een lotmateriaal op een lotweging.
-- D151: een lotmateriaal krijgt de bij vorming bevroren hoeveelheid.
-- Materialen van precies deze registratie: batch via de Control Recipe-toepassing, lot via het bevroren lotcontract.
-- governed: het recept bevat materialen en is dus de bron (ook als deze fase er geen heeft).
CREATE OR REPLACE FUNCTION control_recipe_registration_materials(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH lot AS (
        SELECT e.code AS element_code,s.evidence->'candidate'->'material_quantities' AS quantities,
               s.evidence->'candidate'->'materials'->'materials'->'applications'->(a.position-1)->'materials' AS items,
               jsonb_path_exists(s.evidence,'$.candidate.materials.materials.applications[*].materials[*]') AS governed
          FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
          JOIN lot_contract_snapshot s ON s.lot_id=a.lot_id
          JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
         WHERE t.registration_id=p_reg
    ), lot_items AS (
        SELECT jsonb_build_object('code',m->>'code','element_code',m->>'element_code',
                   'material_code',d.code,'material_name',v.name,'material_revision',v.revision,'direction',m->>'direction',
                   'scaling',coalesce(qq.q->>'basis',m->>'scaling'),
                   'quantity',CASE WHEN coalesce((qq.q->>'deferred')::boolean,false)
                                   THEN (SELECT x.quantity FROM lot_contract_applied_scale x JOIN recipe_lot_material_scale s ON s.id=x.rule_id
                                          WHERE x.registration_id=p_reg AND s.material_requirement_id::text=qq.q->>'material_requirement_id')
                                   WHEN qq.q IS NOT NULL THEN (qq.q->>'quantity')::numeric WHEN m->>'scaling'='fixed' THEN (m->>'source_quantity')::numeric END,
                   'unit',m->>'unit','raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,
                   'raw_material_unit',g.eenheid) AS item, m->>'direction' AS direction, m->>'code' AS code
          FROM lot l CROSS JOIN LATERAL jsonb_array_elements(coalesce(l.items,'[]'::jsonb)) m
          LEFT JOIN LATERAL (SELECT x AS q FROM jsonb_array_elements(coalesce(l.quantities,'[]'::jsonb)) x
                              WHERE x->>'code'=m->>'code' LIMIT 1) qq ON true
          JOIN material_definition_version v ON v.id=(m->>'material_version_id')::uuid
          JOIN material_definition d ON d.id=v.material_definition_id LEFT JOIN grondstof g ON g.id=d.raw_material_id
         WHERE m->>'element_code'=l.element_code
    ), link AS (
        SELECT l.id,l.revision_id,r.processtap_id FROM stapregistratie r JOIN control_recipe_execution_link l ON l.stapregistratie_id=r.id
         WHERE r.id=p_reg AND NOT EXISTS (SELECT 1 FROM lot)
    ), scope AS (
        SELECT x.element_code FROM link JOIN control_recipe_execution_step es ON es.execution_link_id=link.id
          JOIN control_recipe_step x ON x.id=es.control_recipe_step_id
        UNION
        SELECT s.element_code FROM link JOIN control_recipe_step s ON s.revision_id=link.revision_id AND s.processtap_id=link.processtap_id
         WHERE NOT EXISTS (SELECT 1 FROM control_recipe_execution_step es WHERE es.execution_link_id=link.id)
    )
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM lot) THEN jsonb_build_object('governed',(SELECT governed FROM lot),
            'materials',coalesce((SELECT jsonb_agg(item ORDER BY direction,code) FROM lot_items),'[]'::jsonb))
        WHEN EXISTS (SELECT 1 FROM link) THEN jsonb_build_object(
            'governed',EXISTS (SELECT 1 FROM link JOIN control_recipe_material m ON m.revision_id=link.revision_id),
            'materials',coalesce((SELECT jsonb_agg(x ORDER BY x->>'direction',x->>'code') FROM link CROSS JOIN scope
                CROSS JOIN LATERAL jsonb_array_elements(control_recipe_revision_materials(link.revision_id,scope.element_code)) x),'[]'::jsonb))
        ELSE jsonb_build_object('governed',false,'materials','[]'::jsonb) END
$$;

COMMENT ON FUNCTION control_recipe_registration_materials(uuid) IS
'D149: material requirements of the exact recipe phase of one registration (batch Control Recipe or frozen lot contract). governed=true when the recipe holds materials and is therefore the only source.';
