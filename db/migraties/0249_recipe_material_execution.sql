-- 0249 (WP5.4, D149, #159): materialen uit het recept in de uitvoering.
-- Het vrijgegeven recept bepaalt per receptfase welk materiaal en hoeveel (geschaald in de Control Recipe of
-- vast in het lotcontract). Bij een registratie met zo'n recept toont het invoerscherm die materialen; de
-- operator legt per materiaal de gekoppelde grondstof vast met partij en werkelijke hoeveelheid. Een grondstof
-- die niet bij de receptstap hoort, wordt geweigerd; afronden kan pas als elk ingaand materiaal is vastgelegd.
-- Het materiaal is aan de grondstof gekoppeld via material_definition.raw_material_id (vastgelegd bij het
-- aanmaken, geen automatische koppeling op naam). Zonder materialen in het recept blijft de stapkoppeling van
-- Beheer gelden (oudere recepten en batches zonder Control Recipe). Voorraad, genealogie en massabalans: fase 9.
SET search_path = fabriek, public;

-- Ingaande en uitgaande materialen van één receptfase in een Control Recipe-revisie.
CREATE FUNCTION control_recipe_revision_materials(p_revision uuid,p_element text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('code',m.code,'element_code',m.element_code,
               'material_code',d.code,'material_name',v.name,'material_revision',v.revision,'direction',m.direction,
               'scaling',m.scaling,'quantity',m.quantity,'unit',m.unit,
               'raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,'raw_material_unit',g.eenheid)
             ORDER BY m.direction,m.code),'[]'::jsonb)
      FROM control_recipe_material m JOIN material_definition_version v ON v.id=m.material_version_id
      JOIN material_definition d ON d.id=v.material_definition_id LEFT JOIN grondstof g ON g.id=d.raw_material_id
     WHERE m.revision_id=p_revision AND m.element_code=p_element
$$;
COMMENT ON FUNCTION control_recipe_revision_materials(uuid,text) IS
'D149: frozen material requirements of one recipe phase in a Control Recipe revision, with the linked raw material.';

-- Materialen van precies deze registratie: batch via de Control Recipe-toepassing, lot via het bevroren lotcontract.
-- governed: het recept bevat materialen en is dus de bron (ook als deze fase er geen heeft).
CREATE FUNCTION control_recipe_registration_materials(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH lot AS (
        SELECT e.code AS element_code,
               s.evidence->'candidate'->'materials'->'materials'->'applications'->(a.position-1)->'materials' AS items,
               jsonb_path_exists(s.evidence,'$.candidate.materials.materials.applications[*].materials[*]') AS governed
          FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
          JOIN lot_contract_snapshot s ON s.lot_id=a.lot_id
          JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
         WHERE t.registration_id=p_reg
    ), lot_items AS (
        SELECT jsonb_build_object('code',m->>'code','element_code',m->>'element_code',
                   'material_code',d.code,'material_name',v.name,'material_revision',v.revision,'direction',m->>'direction',
                   'scaling',m->>'scaling','quantity',CASE WHEN m->>'scaling'='fixed' THEN (m->>'source_quantity')::numeric END,
                   'unit',m->>'unit','raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,
                   'raw_material_unit',g.eenheid) AS item, m->>'direction' AS direction, m->>'code' AS code
          FROM lot l CROSS JOIN LATERAL jsonb_array_elements(coalesce(l.items,'[]'::jsonb)) m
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
REVOKE ALL ON FUNCTION control_recipe_revision_materials(uuid,text),control_recipe_registration_materials(uuid) FROM PUBLIC;

-- D149: met materialen in het recept bepaalt de receptfase welke grondstof hoort, met verplichte hoeveelheid.
CREATE OR REPLACE FUNCTION verwerk_grondstof_gebruik() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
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
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        IF NEW.hoeveelheid IS NULL AND (control_recipe_registration_materials(NEW.stapregistratie_id)->>'governed')::boolean THEN
            RAISE EXCEPTION 'Vul de gebruikte hoeveelheid in; het recept schrijft een hoeveelheid voor';
        END IF;
    END IF;
    RETURN NEW;
END $$;

-- D149: afronden vraagt elk ingaand receptmateriaal; zonder materialen in het recept de stapkoppeling.
-- Een stap afronden: alle verplichte actieve velden moeten ingevuld zijn. Met wie afrondt en op welke pc (sinds 0023).
CREATE OR REPLACE FUNCTION rond_stap_af(p_registratie uuid, p_operator uuid DEFAULT NULL, p_pc uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql
SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_ontbreekt text;
    v_status    text;
    v_mat       jsonb;
    v_recept    boolean;
BEGIN
    SELECT status INTO v_status FROM stapregistratie WHERE id = p_registratie FOR UPDATE;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Registratie bestaat niet';
    ELSIF v_status <> 'open' THEN
        RAISE EXCEPTION 'Deze stap is al afgerond of afgebroken';
    END IF;
    v_mat := control_recipe_registration_materials(p_registratie);
    v_recept := coalesce((v_mat->>'governed')::boolean, false);
    SELECT string_agg(x, ', ' ORDER BY n, v, x) INTO v_ontbreekt FROM (
        SELECT v.code AS x, 1 AS n, v.volgnummer AS v
          FROM stapregistratie r
          JOIN veld v ON v.processtap_id = r.processtap_id AND v.actief AND v.verplicht
                      AND v.gemeten_door = 'productie'   -- wat Kwaliteit meet, komt na het afronden (sinds 0022)
         WHERE r.id = p_registratie
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = r.id AND w.veld_id = v.id)
        UNION ALL
        SELECT 'grondstof ' || g.code, 2, 0
          FROM stapregistratie r
          JOIN stap_grondstof sg ON sg.processtap_id = r.processtap_id AND sg.actief AND sg.verplicht
          JOIN grondstof g ON g.id = sg.grondstof_id AND g.actief
         WHERE r.id = p_registratie AND NOT v_recept
           AND NOT EXISTS (SELECT 1 FROM grondstof_gebruik u WHERE u.stapregistratie_id = r.id AND u.grondstof_id = g.id)
        UNION ALL
        -- D149: elk ingaand materiaal van de receptfase, via de gekoppelde grondstof.
        SELECT 'grondstof ' || coalesce(m->>'raw_material_code', (m->>'material_code') || ' (geen grondstof gekoppeld)'), 3, 0
          FROM jsonb_array_elements(v_mat->'materials') m
         WHERE v_recept AND m->>'direction' = 'input'
           AND NOT EXISTS (SELECT 1 FROM grondstof_gebruik u WHERE u.stapregistratie_id = p_registratie
                            AND u.grondstof_id = (m->>'raw_material_id')::uuid)
    ) o;
    IF v_ontbreekt IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet ingevuld: %', v_ontbreekt;
    END IF;
    -- Wie afrondt kan een ander zijn dan wie startte (ploegwissel, #55). Zonder naam: wie startte.
    UPDATE stapregistratie SET status = 'afgerond', afgerond_op = apparaat_moment(gestart_op),
           afgerond_door = coalesce(p_operator, operator_id), afgerond_pc_id = coalesce(p_pc, pc_id)
     WHERE id = p_registratie AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registratie bestaat niet of is al afgerond';
    END IF;
END $$;

-- D149: het werkpakket draagt per stap de receptmaterialen mee.
CREATE OR REPLACE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch' GROUP BY w.nummer) x;
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',2,'issued_at',issued,'offline_valid_until',until_,
      'batches',coalesce((SELECT jsonb_agg(x ORDER BY x->>'batchnummer') FROM (
        SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,
            'product',(SELECT code FROM product WHERE id=b.product_id),'job_order_code',j.code,'job_status',j.status,
            'state',control_recipe_state(b.id),'ready_steps',coalesce(ready->b.batchnummer,'[]'::jsonb),
            'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL),
            'valid_until',least(until_,coalesce((job_order_active_dispatch(j.id)).valid_until,until_)),
            'control_recipe',jsonb_build_object('code',c.code,'revision',r.revision,'revision_id',r.id),
            'materials_governed',EXISTS (SELECT 1 FROM control_recipe_material m WHERE m.revision_id=r.id),
            'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('processtap_code',st.processtap_code,'element_code',st.element_code,'element_name',st.element_name,'control_recipe_stap_id',CASE WHEN st.execution_level='batch' THEN st.step_id ELSE NULL END,
                  'fields',coalesce((SELECT jsonb_agg(control_recipe_revision_field(r.id,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                          FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL AND p.veld_processtap_id=st.processtap_id),'[]'::jsonb),
                  'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                          'confirmation_required',i.confirmation_required) ORDER BY i.phase,i.element_code,i.pos)
                          FROM control_recipe_revision_instructions(r.id,st.processtap_id) i),'[]'::jsonb),
                  'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                          ORDER BY e.requirement_code,e.equipment_code) FROM control_recipe_step_equipment(r.id,st.processtap_id) e),'[]'::jsonb),
                  'materials',control_recipe_revision_materials(r.id,st.element_code))
                  ORDER BY st.processtap_code)
                FROM (SELECT s.processtap_id,s.processtap_code,s.id AS step_id,s.execution_level,s.element_code,s.element_name FROM control_recipe_step s WHERE s.revision_id=r.id AND s.processtap_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM control_recipe_step other WHERE other.revision_id=s.revision_id AND other.processtap_id=s.processtap_id AND other.id<>s.id)) st),'[]'::jsonb)) AS x
          FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
          JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
         WHERE j.status IN ('dispatched','in_execution') AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

-- Vrijgaveblokkades: een uitvoerbaar materiaal vraagt een gekoppelde grondstof (D149).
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
 SELECT 'binding_step_repeated_unsupported',b.id,'Processtap '||b.processtap_code||' komt meerdere keren voor; afzonderlijke staptoepassingen zijn nog niet uitvoerbaar'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.id<>b.id)
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND ((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level IS NOT NULL AND b.execution_level IS DISTINCT FROM s.niveau))
 UNION ALL
 -- #157: wat een batchstart blokkeert, moet al bij de receptvrijgave blokkeren.
 SELECT 'binding_level_unknown',b.id,'Receptfase gekoppeld aan processtap '||b.processtap_code||' zonder vastgelegd uitvoeringsniveau (batch of lot); koppel opnieuw'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level IS NULL
 UNION ALL
 SELECT 'no_batch_phase',p_version,'Geen enkele receptfase is per batch aan een processtap gekoppeld; batches van dit recept kunnen dan niet starten'
 WHERE EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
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
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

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
    -- D149: een materiaal in een lotfase heeft (nog) alleen een vaste hoeveelheid.
    SELECT 'lot_material_scaling_unsupported',m.id,'Materiaal '||m.code||' in een lotfase: alleen een vaste hoeveelheid wordt ondersteund'
    FROM recipe_material_requirement m JOIN phases ph ON ph.procedural_element_id=m.procedural_element_id AND ph.execution_level='lot'
    WHERE m.recipe_version_id=p_version AND m.scaling<>'fixed'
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
