-- 0253 (D151, #159): lotgrenzen en lotmaterialen die meeschalen met een weging tijdens het lot.
-- Grondslag 'per gemeten massa' met als bron een parameter van een eerdere lotfase (bijvoorbeeld het lotgewicht bij
-- vorming). De vorming kan die nog niet berekenen en legt de regel als 'later' vast. Bij de start van de latere stap
-- neemt de server de actuele waarde van die weging in de laatst afgeronde poging van de bronfase van hetzelfde lot,
-- berekent de grenzen en hoeveelheden en bevriest ze voor die poging. Een latere correctie van de weging verandert
-- een gestarte stap niet. Ontbreekt de weging, dan start de stap niet.
SET search_path = fabriek, public;

CREATE TABLE lot_contract_applied_scale (
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    rule_id uuid NOT NULL,
    kind text NOT NULL CHECK (kind IN ('limit','material')),
    source_registration_id uuid NOT NULL REFERENCES stapregistratie(id),
    source_value_id uuid NOT NULL,
    mass numeric NOT NULL CHECK (mass>0 AND mass<'Infinity'::numeric),
    reference numeric NOT NULL CHECK (reference>0),
    target numeric, lower_value numeric, upper_value numeric, quantity numeric,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (registration_id,rule_id)
);
COMMENT ON TABLE lot_contract_applied_scale IS
'D151: limits or material quantity of one lot registration scaled on a weight measured in an earlier lot phase, frozen at the start of that registration.';
CREATE TRIGGER lot_contract_applied_scale_immutable BEFORE UPDATE OR DELETE ON lot_contract_applied_scale
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
REVOKE ALL ON lot_contract_applied_scale FROM PUBLIC;

-- Bij de start van een lotpoging: grenzen en hoeveelheden op een eerdere lotweging vastzetten.
CREATE FUNCTION lot_contract_applied_scale_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE app lot_contract_application%ROWTYPE; snap lot_contract_snapshot%ROWTYPE; r record; src record;
BEGIN
    SELECT * INTO app FROM lot_contract_application WHERE id=NEW.application_id;
    SELECT * INTO snap FROM lot_contract_snapshot WHERE lot_id=app.lot_id;
    FOR r IN
        SELECT 'limit' AS kind,s.id,s.mass_parameter_id,s.reference_mass,l.target_value,l.lower_value,l.upper_value,NULL::numeric AS quantity,p.code
          FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
          JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category)
         WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
           AND p.procedural_element_id=app.recipe_occurrence_id
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(snap.evidence->'candidate'->'scale_rules') x WHERE x->>'id'=s.id::text)
        UNION ALL
        SELECT 'material',s.id,s.mass_parameter_id,s.reference_mass,NULL,NULL,NULL,m.quantity,m.code
          FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
         WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
           AND m.procedural_element_id=app.recipe_occurrence_id
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(snap.evidence->'candidate'->'material_quantities') x
                       WHERE x->>'material_requirement_id'=s.material_requirement_id::text)
    LOOP
        -- De actuele weging in de laatst afgeronde poging van de bronfase van hetzelfde lot.
        SELECT a.registration_id,v.id AS value_id,v.gemeten,se.code AS step_code INTO src
          FROM recipe_parameter p
          JOIN recipe_parameter_binding b ON b.recipe_version_id=snap.recipe_version_id AND b.parameter_id=p.id
          JOIN lot_contract_application sa ON sa.lot_id=app.lot_id AND sa.recipe_occurrence_id=p.procedural_element_id
          JOIN lot_contract_attempt a ON a.application_id=sa.id
          JOIN stapregistratie reg ON reg.id=a.registration_id AND reg.status='afgerond'
          JOIN processtap se ON se.id=reg.processtap_id
          JOIN waarde_actueel v ON v.stapregistratie_id=reg.id AND v.veld_id=b.veld_id
         WHERE p.id=r.mass_parameter_id AND sa.position<app.position
         ORDER BY a.attempt_no DESC LIMIT 1;
        IF src.value_id IS NULL OR NOT (src.gemeten>0 AND src.gemeten<'Infinity'::numeric) THEN
            RAISE EXCEPTION 'De lotweging voor % ontbreekt; rond eerst de stap met die weging af', r.code USING ERRCODE='55000';
        END IF;
        INSERT INTO lot_contract_applied_scale(registration_id,rule_id,kind,source_registration_id,source_value_id,mass,reference,
            target,lower_value,upper_value,quantity)
        VALUES (NEW.registration_id,r.id,r.kind,src.registration_id,src.value_id,src.gemeten,r.reference_mass,
            control_recipe_scale(r.target_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.lower_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.upper_value,'linear',src.gemeten,r.reference_mass),
            control_recipe_scale(r.quantity,'linear',src.gemeten,r.reference_mass));
    END LOOP;
    RETURN NULL;
END $$;
CREATE TRIGGER lot_contract_applied_scale_capture AFTER INSERT ON lot_contract_attempt
    FOR EACH ROW EXECUTE FUNCTION lot_contract_applied_scale_capture();
REVOKE ALL ON FUNCTION lot_contract_applied_scale_capture() FROM PUBLIC;

-- D151: een grens op een lotweging wordt bij vorming als 'later' vastgelegd.
-- Vormingsberekening voor alle lotfasen (D140, D148).
CREATE OR REPLACE FUNCTION work_request_lot_formation_limits(p_request uuid,p_release uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH context AS (
        SELECT w.id,r.id AS release_id,r.recipe_version_id,formation.procedural_element_id AS occurrence_id,
               w.nominal_batch_count AS request_nominal,n.nominal_batch_count AS recipe_nominal
        FROM work_request w JOIN recipe_release r ON r.id=p_release
        JOIN recipe_lot_formation f ON f.recipe_version_id=r.recipe_version_id
        JOIN recipe_step_binding formation ON formation.id=f.step_binding_id
        LEFT JOIN recipe_lot_rule n ON n.recipe_version_id=r.recipe_version_id
        WHERE w.id=p_request AND w.status='planned' AND w.lot_id IS NULL
          AND isfinite(p_before) AND p_before<=statement_timestamp()
          AND NOT EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(r.recipe_version_id))
          -- Normal path only. D139 requires independently proven compatibility.
          AND w.norm_recipe_release_id=r.id
    ), batches AS MATERIALIZED (
        SELECT e.* FROM context c CROSS JOIN LATERAL work_request_lot_batch_evidence(c.id) e
    ), counts AS (
        SELECT count(*) AS total,count(*) FILTER (WHERE ready) AS ready,
               count(DISTINCT batch_id) AS unique_batches FROM batches
    ), rules AS (
        SELECT s.*,p.data_type,c.recipe_nominal,l.target_value,l.lower_value,l.upper_value
        -- D148: alle lotgrondslagen van de receptversie, niet alleen die van de vormingsfase.
        FROM context c JOIN recipe_parameter p ON p.recipe_version_id=c.recipe_version_id
        JOIN recipe_lot_parameter_scale s ON s.parameter_id=p.id AND s.recipe_version_id=c.recipe_version_id
        JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)
                                      = (s.recipe_version_id,s.parameter_id,s.category)
    ), mass_values AS (
        SELECT s.id AS rule_id,b.batch_id,a.id AS attempt_id,v.id AS value_id,v.gemeten,v.ontvangen_op
        FROM rules s JOIN recipe_parameter p ON p.id=s.mass_parameter_id
        JOIN recipe_parameter_binding field ON field.recipe_version_id=s.recipe_version_id AND field.parameter_id=p.id
        CROSS JOIN batches b
        JOIN control_recipe_parameter cp ON cp.revision_id=b.revision_id AND cp.recipe_parameter_id=p.id
            AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=s.mass_unit_id
            AND cp.unit=field.veld_eenheid AND cp.veld_processtap_id=field.veld_processtap_id
        CROSS JOIN LATERAL control_recipe_occurrence_progress(b.batch_id,b.revision_id) progress
        JOIN stapregistratie a ON a.id=progress.last_registration_id AND a.batch_id=b.batch_id AND a.lot_id IS NULL
        JOIN control_recipe_execution_link link ON link.stapregistratie_id=a.id AND link.revision_id=b.revision_id
        JOIN control_recipe_execution_step step ON step.execution_link_id=link.id AND step.control_recipe_step_id=progress.snapshot_id
        JOIN waarde_actueel v ON v.stapregistratie_id=a.id AND v.veld_id=field.veld_id
        WHERE s.basis='measured_mass' AND s.aggregation='sum_participating_batches'
          AND b.ready AND b.recipe_version_id=s.recipe_version_id
          AND progress.occurrence_id=p.procedural_element_id AND progress.state='done'
          AND a.afgerond_ontvangen_op<p_before AND v.ontvangen_op<p_before AND v.gemeten>0 AND v.gemeten<'Infinity'::numeric
    ), mass_totals AS (
        SELECT rule_id,sum(gemeten) AS mass,count(*) AS value_count,
               count(DISTINCT attempt_id) AS attempt_count,count(DISTINCT batch_id) AS batch_count,
               jsonb_agg(jsonb_build_object('batch_id',batch_id,'attempt_id',attempt_id,'value_id',value_id,
                   'measured',gemeten,'received_at',ontvangen_op) ORDER BY batch_id) AS sources
        FROM mass_values GROUP BY rule_id
    ), quantities AS (
        SELECT s.*,CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN counts.ready
                    WHEN 'measured_mass' THEN m.mass END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN s.recipe_nominal
                    WHEN 'measured_mass' THEN s.reference_mass END AS reference,
               CASE WHEN s.basis='measured_mass' AND s.aggregation='sum_participating_batches' AND
                    (m.value_count IS DISTINCT FROM counts.ready OR m.attempt_count IS DISTINCT FROM counts.ready
                     OR m.batch_count IS DISTINCT FROM counts.ready) THEN 'missing_or_duplicate_mass_evidence' END AS blocker,
               coalesce(m.sources,'[]'::jsonb) AS sources
        FROM rules s CROSS JOIN counts LEFT JOIN mass_totals m ON m.rule_id=s.id
    ), limits AS (
        SELECT q.*,CASE WHEN q.blocker IS NULL AND NOT (q.basis='measured_mass' AND q.aggregation='single_lot_attempt') THEN control_recipe_scale(target_value,k.scaling,actual,reference) END AS scaled_target,
               CASE WHEN q.blocker IS NULL AND NOT (q.basis='measured_mass' AND q.aggregation='single_lot_attempt') THEN control_recipe_scale(lower_value,k.scaling,actual,reference) END AS scaled_lower,
               CASE WHEN q.blocker IS NULL AND NOT (q.basis='measured_mass' AND q.aggregation='single_lot_attempt') THEN control_recipe_scale(upper_value,k.scaling,actual,reference) END AS scaled_upper
        FROM quantities q CROSS JOIN counts
        CROSS JOIN LATERAL (VALUES (CASE WHEN q.basis='fixed' THEN 'fixed' ELSE 'linear' END)) k(scaling)
        WHERE counts.total=counts.ready AND counts.total=counts.unique_batches AND counts.total>0
    ), blockers AS (
        SELECT 'unproven_formation_contract' AS code WHERE NOT EXISTS (SELECT 1 FROM context)
        UNION ALL
        SELECT 'unproven_batch_membership' FROM counts WHERE total=0 OR total<>ready OR total<>unique_batches
        UNION ALL
        SELECT 'nominal_batch_count_differs' FROM context WHERE request_nominal IS DISTINCT FROM recipe_nominal
            AND EXISTS (SELECT 1 FROM rules WHERE basis='batch_count')
        UNION ALL
        SELECT DISTINCT blocker FROM limits WHERE blocker IS NOT NULL
        UNION ALL
        SELECT 'scaled_integer_limit_is_fractional' FROM limits WHERE data_type='integer' AND NOT (basis='measured_mass' AND aggregation='single_lot_attempt')
            AND (scaled_target<>trunc(scaled_target) OR scaled_lower<>trunc(scaled_lower) OR scaled_upper<>trunc(scaled_upper))
    )
    SELECT jsonb_build_object(
        'formation_authorized',false,'release_id',p_release,'cutoff',p_before,
        'blockers',coalesce((SELECT jsonb_agg(DISTINCT code ORDER BY code) FROM blockers),'[]'::jsonb),
        'limits',CASE WHEN EXISTS (SELECT 1 FROM blockers) THEN NULL ELSE
            coalesce((SELECT jsonb_agg(jsonb_build_object('rule_id',id,'basis',basis,'actual',actual,
                'reference',reference,'unit_id',mass_unit_id,'sources',sources,'category',category,
                'target',scaled_target,'lower',scaled_lower,'upper',scaled_upper,
                'rounding',CASE WHEN basis='fixed' THEN 'unchanged' ELSE 'half_away_from_zero_6' END,
                -- D151: op een weging tijdens het lot: berekend bij de start van de latere stap.
                'deferred',basis='measured_mass' AND aggregation='single_lot_attempt')
                ORDER BY parameter_id,category) FROM limits),'[]'::jsonb) END)
$$;

-- Vormingsberekening van de materiaalhoeveelheden in lotfasen (zelfde grondslagen als de lotgrenzen).
CREATE OR REPLACE FUNCTION work_request_lot_material_quantities(p_request uuid,p_release uuid,p_before timestamptz)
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
                'basis',basis,'aggregation',aggregation,'deferred',basis='measured_mass' AND aggregation='single_lot_attempt','source_quantity',quantity,'unit',unit,'actual',actual,'reference',reference,
                -- Massa uit een lotmeting volgt bij de start van de latere stap (0253).
                'quantity',CASE WHEN basis='measured_mass' AND aggregation<>'sum_participating_batches' THEN NULL
                    ELSE control_recipe_scale(quantity,CASE WHEN basis='fixed' THEN 'fixed' ELSE 'linear' END,actual,reference) END)
                ORDER BY code) FROM quantities),'[]'::jsonb) END)
$$;

-- D151: een grens op een lotweging komt uit de bij de start bevroren berekening.
-- Toegepaste lotgrenzen van één registratie: de bij vorming bevroren grenzen van deze lotfase.
-- Een contract van vóór 0247 bevat alleen de vormingsfase; latere fasen rekenen dan vast of per aantal.
CREATE OR REPLACE FUNCTION lot_contract_registration_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    contract jsonb; result jsonb; expected integer;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=(evidence->>'application_id')::uuid;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    SELECT count(*) INTO expected FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'recipe_parameter_id',p.item->'recipe_parameter_id',
            'recipe_parameter_limit_id',l.item->'recipe_parameter_limit_id',
            'field_id',p.item->'field_id','rule_id',r.item->'id','category',l.item->'category',
            'basis',f.item->'basis','actual',f.item->'actual','reference',f.item->'reference',
            'target',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.target) ELSE f.item->'target' END,
            'lower',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.lower_value) ELSE f.item->'lower' END,
            'upper',CASE WHEN (f.item->>'deferred')::boolean THEN to_jsonb(x.upper_value) ELSE f.item->'upper' END,
            'rounding',f.item->'rounding')),'[]'::jsonb)
      INTO result
      FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item)
        ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id'
      LEFT JOIN lot_contract_applied_scale x ON x.registration_id=p_registration AND x.rule_id::text=r.item->>'id'
     WHERE NOT coalesce((f.item->>'deferred')::boolean,false) OR x.registration_id IS NOT NULL;
    IF jsonb_array_length(result)=expected THEN RETURN result; END IF;
    IF target.recipe_binding_id IS DISTINCT FROM snapshot.formation_binding_id THEN
        RETURN lot_contract_registration_count_limits(p_registration)->'limits';
    END IF;
    RETURN NULL;
END $$;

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

-- D151: massaschaling op een lotweging is uitvoerbaar.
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
END $$;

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
$$;
