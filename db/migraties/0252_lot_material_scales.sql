-- 0252 (D151, #159): materialen in lotfasen, met een lotgrondslag per materiaal.
-- Een materiaal in een lotfase krijgt dezelfde keuzes als een lotgrens: vast, per aantal batches (de hoeveelheid in
-- het recept geldt voor de lotnorm) of naar de gemeten massa van de deelnemende batches (de hoeveelheid geldt voor de
-- referentiemassa). De vorming berekent de hoeveelheden en bevriest ze in het lotcontract; de lotstap toont ze en de
-- operator legt partij en gebruikte hoeveelheid vast zoals bij een batch (D149). De receptschaling van zo'n materiaal
-- is vast; de lotgrondslag bepaalt de hoeveelheid.
SET search_path = fabriek, public;

CREATE TABLE recipe_lot_material_scale (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    material_requirement_id uuid NOT NULL,
    basis text NOT NULL CHECK (basis IN ('fixed','batch_count','measured_mass')),
    mass_parameter_id uuid,
    mass_unit_id uuid REFERENCES measurement_unit(id),
    reference_mass numeric,
    aggregation text,
    UNIQUE (recipe_version_id,material_requirement_id),
    FOREIGN KEY (recipe_version_id,material_requirement_id)
        REFERENCES recipe_material_requirement(recipe_version_id,id) ON DELETE CASCADE,
    FOREIGN KEY (recipe_version_id,mass_parameter_id) REFERENCES recipe_parameter(recipe_version_id,id),
    CHECK (
        (basis IN ('fixed','batch_count') AND num_nonnulls(mass_parameter_id,mass_unit_id,reference_mass,aggregation)=0)
        OR
        (basis='measured_mass' AND num_nonnulls(mass_parameter_id,mass_unit_id,reference_mass,aggregation)=4
         AND reference_mass>0 AND reference_mass<'Infinity'::numeric
         AND aggregation IN ('sum_participating_batches','single_lot_attempt'))
    )
);
COMMENT ON TABLE recipe_lot_material_scale IS
'D151: explicit lot basis of one material requirement in a lot phase (fixed, per batch count or per measured mass).';
CREATE TRIGGER recipe_lot_material_scale_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_lot_material_scale
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_lot_material_scale_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_lot_material_scale
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
REVOKE ALL ON recipe_lot_material_scale FROM PUBLIC;

CREATE FUNCTION recipe_save_lot_material_scale(p_version uuid,p_expected integer,p_requirement uuid,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_basis IS NULL THEN
        DELETE FROM recipe_lot_material_scale WHERE recipe_version_id=p_version AND material_requirement_id=p_requirement;
    ELSE
        INSERT INTO recipe_lot_material_scale(recipe_version_id,material_requirement_id,basis,
            mass_parameter_id,mass_unit_id,reference_mass,aggregation)
        VALUES (p_version,p_requirement,p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation)
        ON CONFLICT (recipe_version_id,material_requirement_id) DO UPDATE SET
            basis=excluded.basis,mass_parameter_id=excluded.mass_parameter_id,mass_unit_id=excluded.mass_unit_id,
            reference_mass=excluded.reference_mass,aggregation=excluded.aggregation;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_set_lot_material_scale(p_version uuid,p_expected integer,p_requirement uuid,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM recipe_material_requirement WHERE recipe_version_id=p_version AND id=p_requirement) THEN
        RAISE EXCEPTION 'Onbekend receptmateriaal binnen deze versie' USING ERRCODE='23503';
    END IF;
    RETURN jsonb_build_object('change_no',recipe_save_lot_material_scale(p_version,p_expected,p_requirement,
        p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation));
END $$;
COMMENT ON FUNCTION recipe_set_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text) IS
'D151: personal Process Engineering entry for the lot basis of one material requirement in a lot phase.';
REVOKE ALL ON FUNCTION recipe_save_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text),
    recipe_set_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text) FROM PUBLIC;

-- Vormingsberekening van de materiaalhoeveelheden in lotfasen (zelfde grondslagen als de lotgrenzen).
CREATE FUNCTION work_request_lot_material_quantities(p_request uuid,p_release uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH context AS (
        SELECT w.id,r.id AS release_id,r.recipe_version_id,n.nominal_batch_count AS recipe_nominal
        FROM work_request w JOIN recipe_release r ON r.id=p_release
        LEFT JOIN recipe_lot_rule n ON n.recipe_version_id=r.recipe_version_id
        WHERE w.id=p_request AND w.status='planned' AND w.lot_id IS NULL
          AND isfinite(p_before) AND p_before<=statement_timestamp() AND w.norm_recipe_release_id=r.id
    ), batches AS MATERIALIZED (
        SELECT e.* FROM context c CROSS JOIN LATERAL work_request_lot_batch_evidence(c.id) e
    ), counts AS (
        SELECT count(*) AS total,count(*) FILTER (WHERE ready) AS ready FROM batches
    ), rules AS (
        SELECT s.*,m.code,m.quantity,m.unit,m.measurement_unit_id,c.recipe_nominal
        FROM context c JOIN recipe_lot_material_scale s ON s.recipe_version_id=c.recipe_version_id
        JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
    ), mass_values AS (
        SELECT s.id AS rule_id,b.batch_id,a.id AS attempt_id,v.id AS value_id,v.gemeten
        FROM rules s JOIN recipe_parameter p ON p.id=s.mass_parameter_id
        JOIN recipe_parameter_binding field ON field.recipe_version_id=s.recipe_version_id AND field.parameter_id=p.id
        CROSS JOIN batches b
        JOIN control_recipe_parameter cp ON cp.revision_id=b.revision_id AND cp.recipe_parameter_id=p.id
            AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=s.mass_unit_id
        CROSS JOIN LATERAL control_recipe_occurrence_progress(b.batch_id,b.revision_id) progress
        JOIN stapregistratie a ON a.id=progress.last_registration_id AND a.batch_id=b.batch_id AND a.lot_id IS NULL
        JOIN waarde_actueel v ON v.stapregistratie_id=a.id AND v.veld_id=field.veld_id
        WHERE s.basis='measured_mass' AND s.aggregation='sum_participating_batches'
          AND b.ready AND progress.occurrence_id=p.procedural_element_id AND progress.state='done'
          AND a.afgerond_ontvangen_op<p_before AND v.ontvangen_op<p_before AND v.gemeten>0 AND v.gemeten<'Infinity'::numeric
    ), mass_totals AS (
        SELECT rule_id,sum(gemeten) AS mass,count(*) AS value_count,count(DISTINCT batch_id) AS batch_count
        FROM mass_values GROUP BY rule_id
    ), quantities AS (
        SELECT s.*,CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN counts.ready WHEN 'measured_mass' THEN m.mass END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN s.recipe_nominal WHEN 'measured_mass' THEN s.reference_mass END AS reference,
               CASE WHEN s.basis='measured_mass' AND s.aggregation<>'sum_participating_batches' THEN NULL
                    WHEN s.basis='measured_mass' AND (m.value_count IS DISTINCT FROM counts.ready OR m.batch_count IS DISTINCT FROM counts.ready)
                    THEN 'missing_or_duplicate_mass_evidence' END AS blocker
        FROM rules s CROSS JOIN counts LEFT JOIN mass_totals m ON m.rule_id=s.id
    ), blockers AS (
        SELECT 'unproven_material_context' AS code WHERE NOT EXISTS (SELECT 1 FROM context)
        UNION ALL SELECT 'unproven_batch_membership' FROM counts WHERE total=0 OR total<>ready
        UNION ALL SELECT DISTINCT blocker FROM quantities WHERE blocker IS NOT NULL
        UNION ALL SELECT 'missing_nominal_batch_count' FROM quantities WHERE basis='batch_count' AND reference IS NULL
    )
    SELECT jsonb_build_object('formation_authorized',false,
        'blockers',coalesce((SELECT jsonb_agg(DISTINCT code ORDER BY code) FROM blockers),'[]'::jsonb),
        'quantities',CASE WHEN EXISTS (SELECT 1 FROM blockers) THEN NULL ELSE
            coalesce((SELECT jsonb_agg(jsonb_build_object('material_requirement_id',material_requirement_id,'code',code,
                'basis',basis,'aggregation',aggregation,'source_quantity',quantity,'unit',unit,'actual',actual,'reference',reference,
                -- Massa uit een lotmeting volgt bij de start van de latere stap (0253).
                'quantity',CASE WHEN basis='measured_mass' AND aggregation<>'sum_participating_batches' THEN NULL
                    ELSE control_recipe_scale(quantity,CASE WHEN basis='fixed' THEN 'fixed' ELSE 'linear' END,actual,reference) END)
                ORDER BY code) FROM quantities),'[]'::jsonb) END)
$$;
COMMENT ON FUNCTION work_request_lot_material_quantities(uuid,uuid,timestamptz) IS
'D151: read-only formation calculation of the material quantities of all lot phases. Does not authorize formation.';
REVOKE ALL ON FUNCTION work_request_lot_material_quantities(uuid,uuid,timestamptz) FROM PUBLIC;

-- D151: de kandidaat bevriest ook de materiaalhoeveelheden van de lotfasen.
-- De kandidaat bevriest de berekende grenzen van alle lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION work_request_lot_contract_candidate_locked(p_request uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE preview jsonb; procedure_check jsonb; selected_release uuid; selected_version uuid;
    selected_round uuid; formation jsonb; formation_occurrence uuid; structure jsonb;
    requirements jsonb; parameters jsonb; materials jsonb; scale_rules jsonb; parameter_identities jsonb;
    formation_rule_count integer; scale_result jsonb; formation_limits jsonb;
    source_evidence jsonb; candidate jsonb; blockers text[]:='{}'; material_quantities jsonb;
BEGIN
    preview:=work_request_lot_contract_check_locked(p_request,p_before);
    procedure_check:=preview->'procedure';
    IF procedure_check->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',coalesce(procedure_check->'blockers',jsonb_build_array('unproven_procedure')));
    END IF;
    IF p_before IS NULL OR NOT isfinite(p_before) OR p_before>statement_timestamp() THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('invalid_measurement_cutoff'));
    END IF;
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    SELECT r.recipe_version_id,r.round_id INTO selected_version,selected_round
        FROM recipe_release r JOIN recipe_review_round q ON (q.id,q.recipe_version_id)=(r.round_id,r.recipe_version_id)
        WHERE r.id=selected_release;
    IF selected_version IS NULL OR EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(selected_version)) THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_contract'));
    END IF;
    SELECT to_jsonb(f)||jsonb_build_object('occurrence_id',b.procedural_element_id,
               'step_id',b.processtap_id,'step_code',b.processtap_code),b.procedural_element_id
      INTO formation,formation_occurrence
      FROM recipe_lot_formation f JOIN recipe_step_binding b
        ON (b.recipe_version_id,b.id)=(f.recipe_version_id,f.step_binding_id)
      WHERE f.recipe_version_id=selected_version AND b.execution_level='lot';
    structure:=lot_procedure_structure(selected_release,NULL);
    IF formation IS NULL OR structure->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(structure->'lot_steps') AS s(item)
                      WHERE s.item->>'occurrence_id'=formation_occurrence::text
                        AND s.item->>'source_step_id'=formation->>'step_binding_id') THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_identity'));
    END IF;
    source_evidence:=work_request_lot_contract_sources(p_request);
    requirements:=lot_procedure_requirements(selected_release,NULL);
    parameters:=lot_procedure_parameters(selected_release,NULL);
    materials:=lot_procedure_materials(selected_release,NULL);
    parameter_identities:=lot_procedure_parameter_identities(selected_release);
    IF parameter_identities IS NULL THEN
        blockers:=array_append(blockers,'unproven_lot_parameter_identities');
    END IF;
    IF requirements->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_requirements');
    END IF;
    IF parameters->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_parameters');
    END IF;
    IF materials->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_material_requirements');
    END IF;
    -- D151: materiaalhoeveelheden in lotfasen worden bij vorming berekend en bevroren.
    material_quantities:=work_request_lot_material_quantities(p_request,selected_release,p_before);
    IF material_quantities->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_material_quantities');
    END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('occurrence_id',p.procedural_element_id)
        ORDER BY s.parameter_id,s.category),'[]'::jsonb),
        count(*)
      INTO scale_rules,formation_rule_count
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p
        ON (p.recipe_version_id,p.id)=(s.recipe_version_id,s.parameter_id)
      WHERE s.recipe_version_id=selected_version;
    scale_result:=preview->'scale';
    IF scale_result->'blockers'='[]'::jsonb AND jsonb_typeof(scale_result->'limits')='array'
       AND (CASE WHEN jsonb_typeof(scale_result->'limits')='array'
                 THEN jsonb_array_length(scale_result->'limits')=formation_rule_count ELSE false END) THEN
        formation_limits:=scale_result->'limits';
    ELSE
        blockers:=array_append(blockers,'unproven_formation_limits');
    END IF;
    candidate:=jsonb_build_object('request_id',p_request,'measurement_cutoff',p_before,
        'original_release_id',source_evidence->'original_release_id','selected_release_id',selected_release,
        'recipe_version_id',selected_version,'review_round_id',selected_round,
        'source_evidence',source_evidence,
        'formation',formation,'lot_applications',structure->'lot_steps',
        'requirements',requirements,'parameters',parameters,'materials',materials,
        'parameter_identities',parameter_identities,
        'scale_rules',scale_rules,'formation_limits',formation_limits,
        'material_quantities',material_quantities->'quantities',
        'procedure_evidence',procedure_check,'scale_evidence',scale_result);
    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projected' ELSE 'blocked' END,
        'formation_authorized',false,'candidate',candidate,'blockers',to_jsonb(blockers));
END $$;

-- D151: materialen in lotfasen zijn uitvoerbaar.
-- Middelen en afhankelijkheden in lotfasen zijn uitvoerbaar (D151).
-- Massaschaling op de batchmassa geldt in alle lotfasen (D148).
-- Bij vorming: parameters en schaalregels zijn nu uitvoerbaar. Instructies, middelen, personeel,
-- afhankelijkheden en materialen in lotfasen nog niet; massaschaling alleen in de vormingsfase.
CREATE OR REPLACE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_contract->'lot_applications')=0
       OR p_contract->'lot_applications'->0->>'source_step_id' IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text THEN
        RAISE EXCEPTION 'Exacte vormingstoepassing vereist' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
               WHERE r.item->>'basis'='measured_mass'
                 AND r.item->>'aggregation' IS DISTINCT FROM 'sum_participating_batches') THEN
        RAISE EXCEPTION 'Massaschaling op een lotmeting wordt nog niet ondersteund' USING ERRCODE='55000';
    END IF;
END $$;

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
                   'quantity',CASE WHEN qq.q IS NOT NULL THEN (qq.q->>'quantity')::numeric WHEN m->>'scaling'='fixed' THEN (m->>'source_quantity')::numeric END,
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

-- Vrijgaveblokkade voor een nog niet ondersteunde massagrondslag (D148) of lotmateriaalschaling (D149).
CREATE OR REPLACE FUNCTION recipe_lot_contract_blockers(p_version uuid)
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
    SELECT 'lot_parameter_scale_unsupported',s.id,'Massaschaling op een meting tijdens het lot wordt nog niet ondersteund; kies de massa van de deelnemende batches'
    FROM scales s WHERE s.basis='measured_mass' AND s.aggregation IS DISTINCT FROM 'sum_participating_batches'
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
    SELECT 'lot_parameter_scale_unsupported',s.id,'Massaschaling op een meting tijdens het lot wordt nog niet ondersteund; kies de massa van de deelnemende batches'
    FROM recipe_lot_material_scale s WHERE s.recipe_version_id=p_version AND s.basis='measured_mass' AND s.aggregation IS DISTINCT FROM 'sum_participating_batches'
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
$$;

-- D151: ook de lotgrondslagen van materialen.
-- Receptvereisten tonen ook de vormingsfase en de lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION recipe_requirements_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
   'lot_formation',(SELECT to_jsonb(x) FROM recipe_lot_formation x WHERE x.recipe_version_id=v.id),
   'lot_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.parameter_id,x.category)
       FROM recipe_lot_parameter_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_material_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.material_requirement_id)
       FROM recipe_lot_material_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'compatibility_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

-- D151: de MOC-momentopname bevat de lotgrondslagen van materialen.
-- fabriek.recipe_review_snapshot(uuid)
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
 'recipe_step_binding',COALESCE((SELECT jsonb_agg((CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-'execution_level' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_step_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END)
 || (CASE WHEN EXISTS (SELECT 1 FROM recipe_instruction_adjustment WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_execution_option WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_instruction_adjustment',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_execution_option',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_execution_option x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END) || coalesce((SELECT jsonb_build_object('recipe_lot_formation',to_jsonb(f))
                 FROM recipe_lot_formation f WHERE f.recipe_version_id=v.id),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_parameter_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_material_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
         FROM master_recipe_version v WHERE v.id=p_version
$function$;

-- D151: vergelijking toont de lotgrondslagen van materialen.
-- fabriek.recipe_comparison_rows(uuid)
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

-- D151: een lotgrondslag van een materiaal betekent ook een lotcontract.
CREATE OR REPLACE FUNCTION work_request_lot_activate_new() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Before cutover, existing planning clients can still create work on
    -- historical unconfigured norms. Configured norms always require D142.
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=NEW.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id))
    ) THEN
        INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
        VALUES (NEW.id,NEW.norm_recipe_release_id,NEW.norm_recipe_release_id,NEW.created_by);
    END IF;
    RETURN NEW;
END $$;

-- D151: een lotgrondslag van een materiaal betekent ook een lotcontract.
-- Lot vormen: geactiveerd werk via het bevroren lotcontract (D148).
-- fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.work_request_form_lot(p_lot uuid, p_wr uuid, p_lotnummer text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registratie uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE actor uuid; w work_request%ROWTYPE; o production_order%ROWTYPE; pv jsonb; ids uuid[]; n integer; reason text:=nullif(btrim(p_reason),'');
    approval boolean; approver uuid; auth text; lotstap processtap%ROWTYPE; wn integer; vers uuid[]; batch_composition jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    IF p_lot IS NULL OR p_wr IS NULL OR p_lotnummer IS NULL OR p_registratie IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, work request, lotnummer en registratie vereist' USING ERRCODE='22023';
    END IF;
    -- D148: een work request met lotactivering vormt via het bevroren lotcontract (zelfde aanvraag, D18).
    IF EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=p_wr) THEN
        RETURN execution_work_request_form_lot_contract(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie);
    END IF;
    SELECT * INTO w FROM work_request WHERE id=p_wr FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    -- Same lock order as work release, completion and rework: batch before job.
    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id)
       OR EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id) THEN
        RAISE EXCEPTION 'Bevroren lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id
                        JOIN stapregistratie r ON r.lot_id=l.id AND r.id=p_registratie AND r.poging=1
                        JOIN processtap s ON s.id=r.processtap_id AND s.is_lot_stap
                        WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot of een andere lotregistratie' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=w.id) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=w.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id)
        )
    ) THEN
        RAISE EXCEPTION 'Vrijgegeven lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    pv:=work_request_lot_preview(w.id);
    IF jsonb_array_length(pv->'blockers')>0 THEN
        RAISE EXCEPTION 'Lot kan nog niet worden gevormd: %', CASE pv->'blockers'->>0
            WHEN 'not_open' THEN 'het work request is al gevormd of geannuleerd'
            WHEN 'job_orders_open' THEN 'er lopen nog job orders; voltooi of annuleer ze eerst'
            WHEN 'no_completed_batch' THEN 'er is geen voltooide batch'
            ELSE 'een voltooide batch is nog niet klaar voor een lot' END USING ERRCODE='55000';
    END IF;
    SELECT array_agg(e.batch_id ORDER BY e.sequence_no),array_agg(DISTINCT e.recipe_version_id),
           jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,'control_recipe_code',e.control_code,
               'revision',e.revision,'master_recipe_version_id',e.recipe_version_id,'control_recipe_revision_id',e.revision_id,
               'recipe_release_id',e.recipe_release_id) ORDER BY e.sequence_no)
      INTO ids,vers,batch_composition
      FROM work_request_lot_batch_evidence(w.id) e WHERE e.ready;
    -- Gemengde revisies alleen als niet expliciet incompatibel (in elke richting).
    IF EXISTS (SELECT 1 FROM recipe_compatibility_rule c WHERE c.recipe_version_id=ANY(vers) AND c.other_recipe_version_id=ANY(vers)) THEN
        RAISE EXCEPTION 'Receptrevisies in dit lot zijn expliciet incompatibel' USING ERRCODE='23514';
    END IF;
    n:=cardinality(ids);
    approval:=(pv->>'approval_required')::boolean;
    IF n<>w.nominal_batch_count THEN
        IF reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 2000 THEN
            RAISE EXCEPTION 'Het lot heeft % batches in plaats van %; geef een reden', n, w.nominal_batch_count USING ERRCODE='22023';
        END IF;
        IF approval THEN
            IF authorization_permits(actor,'execution.correct',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
                RAISE EXCEPTION 'Het recept eist goedkeuring van een afwijkend aantal; laat de ploegleider het lot vormen' USING ERRCODE='42501';
            END IF;
            auth:=work_release_authenticate(actor,p_password);
            IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
            approver:=actor;
        END IF;
    ELSE
        reason:=NULL;
    END IF;
    SELECT * INTO lotstap FROM processtap WHERE is_lot_stap AND actief;
    INSERT INTO lot(id,lotnummer) VALUES (p_lot,p_lotnummer);
    UPDATE batch SET status='in_lot',lot_id=p_lot WHERE id=ANY(ids);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,deviation_reason,approval_required,approved_by,
        composition,lot_route,formed_by)
    VALUES (p_lot,w.id,w.nominal_batch_count,n,reason,approval,approver,
        batch_composition,
        coalesce((SELECT jsonb_agg(s.code ORDER BY r.plek) FROM route(o.product_id) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='lot'),'[]'::jsonb),
        actor);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request SET status='lot_formed',lot_id=p_lot,change_no=change_no+1 WHERE id=w.id RETURNING change_no INTO wn;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (w.id,wn,'planned','lot_formed',actor,reason);
    PERFORM set_config('fabriek.maak_lot','aan',true);
    INSERT INTO stapregistratie(id,processtap_id,lot_id,poging,pc_id,operator_id) VALUES (p_registratie,lotstap.id,p_lot,1,p_pc,p_operator);
    PERFORM set_config('fabriek.maak_lot','uit',true);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',n,'deviation',reason IS NOT NULL);
END $function$;
