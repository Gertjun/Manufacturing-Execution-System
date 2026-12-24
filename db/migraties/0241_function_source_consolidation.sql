-- 0241 (D145): schrijft de 29 functies die eerder via tekstvervanging (pg_get_functiondef + replace)
-- zijn aangepast volledig uit, precies zoals ze na 0240 werken. Geen gedragswijziging: de inhoud is
-- letterlijk pg_get_functiondef van een database op 0240. Eigenaar, rechten en commentaar blijven
-- behouden (CREATE OR REPLACE). Vanaf 0242 wijzigt een migratie een functie alleen nog volledig.
SET search_path = fabriek, public;

-- fabriek.batch_stap_gedaan(uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.batch_stap_gedaan(p_batch uuid, p_stap uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    WITH rt AS (SELECT r.processtap_id, r.plek FROM batch b CROSS JOIN LATERAL batch_route(b.id) r WHERE b.id = p_batch)
    SELECT EXISTS (
        SELECT 1 FROM stapregistratie x
         WHERE x.batch_id = p_batch AND x.processtap_id = p_stap AND x.status = 'afgerond'
           AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = x.id AND k.status <> 'vrijgegeven')   -- sinds 0022
           AND NOT EXISTS (
               SELECT 1 FROM stapregistratie h JOIN rt ON rt.processtap_id = h.processtap_id
                WHERE h.batch_id = p_batch AND h.herbewerking_start AND h.id <> x.id
                  AND rt.plek <= (SELECT plek FROM rt WHERE processtap_id = p_stap)
                  AND coalesce(h.gestart_ontvangen_op, h.gestart_op) > coalesce(x.gestart_ontvangen_op, x.gestart_op)))
$function$;

-- fabriek.beslis_keuring(uuid,text,text,uuid,text)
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
          SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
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
        IF v_reg.lot_id IS NOT NULL AND v_reg.processtap_id = lot_execution_last(v_reg.lot_id) THEN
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
        UPDATE lot SET status = 'geblokkeerd' WHERE id = v_reg.lot_id;
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden) WHERE id = v_k.id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('afgekeurd', 'kritiek',
                format('Lot %s afgekeurd bij %s door %s: %s', v_nummer, v_stap.code, (SELECT gebruikersnaam FROM gebruiker WHERE id = p_door), trim(p_reden)),
                v_nummer, ARRAY['ploegleider','planner','productiemanager','kwaliteit'], v_k.id);
    END IF;
END $function$;

-- fabriek.bewaak_stapregistratie()
CREATE OR REPLACE FUNCTION fabriek.bewaak_stapregistratie()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Stapregistraties worden niet verwijderd';
    END IF;
    IF OLD.status <> 'open' THEN
        RAISE EXCEPTION 'Een afgeronde of afgebroken stap kan niet meer veranderen';
    END IF;
    IF (NEW.processtap_id, NEW.batch_id, NEW.lot_id, NEW.poging, NEW.control_recipe_step_id, NEW.procedural_element_id) IS DISTINCT FROM
       (OLD.processtap_id, OLD.batch_id, OLD.lot_id, OLD.poging, OLD.control_recipe_step_id, OLD.procedural_element_id) THEN
        RAISE EXCEPTION 'Alleen afronden is toegestaan';
    END IF;
    RETURN NEW;
END $function$;

-- fabriek.bewaar_lot_voorstel(uuid,uuid[],text,uuid)
CREATE OR REPLACE FUNCTION fabriek.bewaar_lot_voorstel(p_id uuid, p_batches uuid[], p_opmerking text, p_door uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_id uuid := p_id;
BEGIN
    PERFORM legacy_planning_retired_guard('lotvoorstel');
    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN
        RAISE EXCEPTION 'Een lotvoorstel bestaat uit precies 4 verschillende batches';
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO lot_voorstel (opmerking, aangemaakt_door) VALUES (nullif(btrim(p_opmerking), ''), p_door) RETURNING id INTO v_id;
    ELSE
        IF (SELECT status FROM lot_voorstel WHERE id = v_id) IS DISTINCT FROM 'open' THEN
            RAISE EXCEPTION 'Alleen een open voorstel kan worden gewijzigd';
        END IF;
        UPDATE lot_voorstel SET opmerking = nullif(btrim(p_opmerking), '') WHERE id = v_id;
        DELETE FROM lot_voorstel_batch WHERE voorstel_id = v_id;
    END IF;
    INSERT INTO lot_voorstel_batch (voorstel_id, batch_id) SELECT v_id, unnest(p_batches);
    PERFORM controleer_lot_voorstel(v_id);
    RETURN v_id;
END $function$;

-- fabriek.control_recipe_blockers(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_blockers(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; b text[]:='{}';
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    IF NOT FOUND OR f.reference_quantity IS NULL OR f.reference_quantity<=0 OR f.reference_unit_id IS NULL THEN
        b:=array_append(b,'control_recipe_no_reference');
    ELSIF f.reference_unit_id IS DISTINCT FROM j.measurement_unit_id THEN
        b:=array_append(b,'control_recipe_unit_mismatch');
    END IF;
    -- 0182 (#142): alleen onvolledige regels zijn niet-ondersteund; volledige regels worden proef berekend.
    IF EXISTS (SELECT 1 FROM recipe_scaling_rule s WHERE s.recipe_version_id=ver AND recipe_scaling_rule_problem(ver,s.id) IS NOT NULL) THEN
        b:=array_append(b,'control_recipe_unsupported_scaling');
    ELSIF EXISTS (SELECT 1 FROM recipe_scaling_rule WHERE recipe_version_id=ver)
          AND NOT (control_recipe_rule_results(p_job,j.planned_quantity)->>'ok')::boolean THEN
        b:=array_append(b,'control_recipe_calculation_failed');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_blockers(ver) x WHERE x.code IN
        ('unbound_required_phase','unbound_required_parameter','binding_step_repeated_unsupported','binding_step_not_in_route','binding_step_changed','binding_field_changed','binding_parameter_inconsistent')) THEN
        b:=array_append(b,'control_recipe_binding_invalid');
    END IF;
    IF cardinality(b)=0 THEN
        BEGIN
            PERFORM control_recipe_scale(l.target_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.lower_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.upper_value,l.scaling,j.planned_quantity,f.reference_quantity)
              FROM recipe_parameter_limit l WHERE l.recipe_version_id=ver;
            IF EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=ver
                        AND control_recipe_scale(m.quantity,m.scaling,j.planned_quantity,f.reference_quantity)<=0) THEN
                b:=array_append(b,'control_recipe_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            b:=array_append(b,'control_recipe_calculation_failed');
        END;
    END IF;
    RETURN b;
END $function$;

-- fabriek.control_recipe_change_apply(uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_change_apply(p_change uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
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
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id;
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
END $function$;

-- fabriek.control_recipe_derive(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_derive(p_job uuid, p_dispatch uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; cr uuid; rev uuid; n integer; b text[]; res jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO d FROM job_dispatch WHERE id=p_dispatch AND job_order_id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende werkvrijgave voor deze job order' USING ERRCODE='23503'; END IF;
    b:=control_recipe_blockers(p_job);
    IF cardinality(b)>0 THEN
        RAISE EXCEPTION 'Control Recipe kan niet worden afgeleid: %', array_to_string(b,', ') USING ERRCODE='23514';
    END IF;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=d.recipe_release_id;
    res:=control_recipe_rule_results(p_job,d.planned_quantity);
    IF NOT (res->>'ok')::boolean THEN RAISE EXCEPTION 'Berekening mislukt: %', res->>'error' USING ERRCODE='23514'; END IF;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    SELECT id INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr IS NULL THEN
        INSERT INTO control_recipe(code,job_order_id,batch_id)
        SELECT 'CR-'||x.batchnummer,p_job,d.batch_id FROM batch x WHERE x.id=d.batch_id RETURNING id INTO cr;
    END IF;
    SELECT coalesce(max(revision),0)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=cr;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,
        planned_quantity,measurement_unit_id,reference_quantity,reference_unit_id,instructions,equipment,created_by)
    VALUES (cr,n,'release',p_dispatch,d.recipe_release_id,ver,d.planned_quantity,d.measurement_unit_id,f.reference_quantity,f.reference_unit_id,
        coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',e.code,'position',i.position,'text',i.instruction_text,
                  'confirmation_required',i.confirmation_required) ORDER BY e.code,i.position)
                  FROM recipe_instruction i JOIN recipe_procedural_element e ON e.id=i.procedural_element_id WHERE i.recipe_version_id=ver),'[]'::jsonb),
        coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',q.code,'equipment_class_code',q.equipment_class_code,'equipment_id',p.equipment_id,
                  'equipment_code',eq.code) ORDER BY q.code,eq.code)
                  FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
                  JOIN equipment eq ON eq.id=p.equipment_id WHERE p.job_order_id=p_job AND p.removed_at IS NULL),'[]'::jsonb),
        p_actor)
    RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
    SELECT rev,e.id,e.code,e.name,e.required,sb.processtap_id,sb.processtap_code,sb.processtap_naam,sb.execution_level
      FROM recipe_procedural_element e LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=ver AND sb.procedural_element_id=e.id
     WHERE e.recipe_version_id=ver AND e.kind='phase';
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,p.id,p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,e.code,pb.veld_id,pb.veld_code,pb.veld_processtap_id
      FROM recipe_parameter p LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
      LEFT JOIN recipe_parameter_binding pb ON pb.recipe_version_id=ver AND pb.parameter_id=p.id
     WHERE p.recipe_version_id=ver;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT cp.id,l.id,l.category,CASE WHEN q.rv IS NOT NULL THEN 'rule' ELSE l.scaling END,l.target_value,l.lower_value,l.upper_value,
           CASE WHEN q.rv IS NOT NULL THEN q.rv ELSE control_recipe_scale(l.target_value,l.scaling,d.planned_quantity,f.reference_quantity) END,
           control_recipe_scale(l.lower_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.upper_value,l.scaling,d.planned_quantity,f.reference_quantity)
      FROM recipe_parameter_limit l JOIN control_recipe_parameter cp ON cp.revision_id=rev AND cp.recipe_parameter_id=l.parameter_id
      LEFT JOIN LATERAL (SELECT (x->>'value')::numeric AS rv FROM jsonb_array_elements(res->'results') x WHERE x->>'parameter_limit_id'=l.id::text) q ON true
     WHERE l.recipe_version_id=ver;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,m.id,m.code,m.material_version_id,m.direction,CASE WHEN q.rv IS NOT NULL THEN 'rule' ELSE m.scaling END,m.quantity,
           CASE WHEN q.rv IS NOT NULL THEN q.rv ELSE control_recipe_scale(m.quantity,m.scaling,d.planned_quantity,f.reference_quantity) END,m.unit,m.measurement_unit_id,e.code
      FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id
      LEFT JOIN LATERAL (SELECT (x->>'value')::numeric AS rv FROM jsonb_array_elements(res->'results') x WHERE x->>'material_requirement_id'=m.id::text) q ON true
     WHERE m.recipe_version_id=ver;
    INSERT INTO control_recipe_calculation(revision_id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit)
    SELECT rev,(x->>'rule_id')::uuid,x->>'rule_code',x->>'target_kind',x->>'target_code',x->'inputs',x->>'si_result',x->>'unrounded',x->>'value',x->>'output_unit'
      FROM jsonb_array_elements(res->'results') x;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,q.id,e.code,q.qualification_code,q.qualification_description,q.required_count,
           coalesce((SELECT array_agg(pp.user_id ORDER BY pp.user_id) FROM job_order_personnel_plan pp
                      WHERE pp.job_order_id=p_job AND pp.recipe_personnel_requirement_id=q.id AND pp.removed_at IS NULL),'{}')
      FROM recipe_personnel_requirement q LEFT JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE q.recipe_version_id=ver;
    RETURN rev;
END $function$;

-- fabriek.control_recipe_occurrence_start(uuid,uuid,uuid,uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_occurrence_start(p_batch uuid, p_revision uuid, p_step uuid, p_pc uuid, p_operator uuid, p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_step processtap%ROWTYPE; v_occurrence uuid; v_attempt integer;
    v_reg uuid; v_actual record;
BEGIN
    v_actor:=execution_transaction_actor();
    IF p_id IS NULL THEN RAISE EXCEPTION 'Registratie-ID vereist' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT s.* INTO v_step FROM processtap s JOIN control_recipe_step x ON x.processtap_id=s.id
     WHERE x.id=p_step AND s.actief AND NOT s.is_lot_stap;
    IF NOT FOUND OR v_step.niveau IS DISTINCT FROM 'batch' THEN
        RAISE EXCEPTION 'Geen geldige batchprocesstap' USING ERRCODE='23514';
    END IF;
    -- Zelfde slotvolgorde als de bestaande persoonlijke route: batch vóór CR.
    PERFORM execution_step_permission(v_actor,p_batch,NULL,
        CASE WHEN v_step.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    v_attempt:=control_recipe_occurrence_start_selection(p_batch,p_revision,p_step);
    SELECT procedural_element_id INTO STRICT v_occurrence FROM control_recipe_step WHERE id=p_step;
    v_reg:=start_stap_registreer(v_step.id,p_batch,NULL,p_pc,p_operator,p_id,v_attempt,p_step,v_occurrence);
    SELECT a.poging,a.batch_id,a.processtap_id,a.operator_id,a.pc_id,
           s.procedural_element_id,s.execution_level,l.revision_id,r.control_recipe_id
      INTO v_actual
      FROM stapregistratie a
      JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
      JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      JOIN control_recipe_step s ON s.id=e.control_recipe_step_id AND s.revision_id=l.revision_id
      JOIN control_recipe_revision r ON r.id=l.revision_id
     WHERE a.id=v_reg AND a.control_recipe_step_id=s.id AND a.procedural_element_id=v_occurrence;
    IF NOT FOUND OR v_reg IS DISTINCT FROM p_id
       OR v_actual.batch_id IS DISTINCT FROM p_batch
       OR v_actual.processtap_id IS DISTINCT FROM v_step.id
       OR v_actual.operator_id IS DISTINCT FROM p_operator
       OR v_actual.pc_id IS DISTINCT FROM p_pc
       OR v_actual.procedural_element_id IS DISTINCT FROM v_occurrence
       OR v_actual.execution_level IS DISTINCT FROM 'batch'
       OR v_actual.poging IS DISTINCT FROM v_attempt
       OR v_actual.revision_id IS DISTINCT FROM control_recipe_current_revision(p_batch)
       OR v_actual.control_recipe_id IS DISTINCT FROM
          (SELECT control_recipe_id FROM control_recipe_revision WHERE id=p_revision) THEN
        RAISE EXCEPTION 'Startregistratie wijkt af van geselecteerde staptoepassing of poging' USING ERRCODE='23514';
    END IF;
    RETURN v_reg;
END $function$;

-- fabriek.control_recipe_phases_complete(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_phases_complete(p_batch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL
                     -- nog niet afgerond, of een open herbewerking van dezelfde stap
                     AND (NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='afgerond')
                          OR EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='open')))
$function$;

-- fabriek.control_recipe_start_baseline(uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_start_baseline(p_job uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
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
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id;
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
END $function$;

-- fabriek.control_recipe_start_findings(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_start_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE rev uuid; f text[]:='{}'; moment timestamptz:=execution_offline_moment();
BEGIN
    SELECT r.id INTO rev FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF rev IS NULL THEN RETURN ARRAY['control_recipe_missing']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
               WHERE x.revision_id=rev AND x.execution_level IS NOT NULL AND x.execution_level IS DISTINCT FROM s.niveau) THEN
        f:=array_append(f,'binding_step_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_parameter cp
                 JOIN control_recipe_revision r ON r.id=cp.revision_id
                 JOIN recipe_parameter_binding b ON b.recipe_version_id=r.recipe_version_id AND b.parameter_id=cp.recipe_parameter_id
                 LEFT JOIN veld v ON v.id=b.veld_id
                WHERE cp.revision_id=rev AND (v.id IS NULL OR NOT v.actief OR (v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen) IS DISTINCT FROM
                      (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))) THEN
        f:=array_append(f,'binding_field_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=p_job AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id AND h.created_at<=moment
                      ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $function$;

-- fabriek.controleer_stapregistratie()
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
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF NOT v_stap.actief THEN
        RAISE EXCEPTION 'Stap % is inactief', v_stap.code;
    END IF;

    -- Niveau moet kloppen.
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL THEN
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
              SELECT 1 FROM batch b WHERE b.lot_id=NEW.lot_id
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

-- fabriek.execution_bind_transaction(text,uuid)
CREATE OR REPLACE FUNCTION fabriek.execution_bind_transaction(p_proof text, p_expected uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid;
BEGIN
    IF p_proof IS NULL OR length(p_proof)<>64 OR p_proof !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'Persoonlijke uitvoeringssessie ongeldig' USING ERRCODE='42501';
    END IF;
    SELECT g.id INTO v_actor FROM execution_session s JOIN gebruiker g ON g.id=s.user_id
       WHERE s.proof_hash=public.digest(p_proof,'sha256')
         AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp()
         AND s.session_version=g.session_version AND g.actief AND NOT g.gedeeld
         AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm'
         AND g.id=p_expected
       FOR NO KEY UPDATE OF g;
    IF v_actor IS NULL OR v_actor IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Persoonlijke uitvoeringssessie ongeldig' USING ERRCODE='42501';
    END IF;
    PERFORM set_config('fabriek.execution_proof',p_proof,true);
    RETURN v_actor;
END $function$;

-- fabriek.execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.execution_occurrence_start(p_code text, p_batch uuid, p_revision uuid, p_step uuid, p_pc uuid, p_operator uuid, p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; reg uuid; evidence execution_occurrence_request%ROWTYPE; kind text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator, registratie-ID en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Compatibele replay is uitsluitend een controle van een bestaande registratie.
        SELECT s.soort INTO kind FROM processtap s WHERE s.code=p_code;
    ELSE
        SELECT s.soort INTO kind FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
         WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514'; END IF;
    -- Serialize duplicate requests on the batch before reading request evidence.
    PERFORM 1 FROM batch WHERE id=p_batch FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
        authorization_permits(actor,CASE WHEN kind='keuring' THEN 'inspection.start' ELSE 'execution.start' END,NULL,b.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Het 0199-bewijs is ook leidend voor expliciete starts van vóór 0203.
        IF NOT EXISTS (
            SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
            WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code
              AND a.control_recipe_step_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM execution_occurrence_request e WHERE e.registration_id=a.id)
        ) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id) THEN
        SELECT * INTO evidence FROM execution_occurrence_request WHERE registration_id=p_id;
        IF NOT FOUND OR evidence.requested_revision_id IS DISTINCT FROM p_revision
          OR evidence.requested_step_id IS DISTINCT FROM p_step OR evidence.actor_id IS DISTINCT FROM actor
          OR evidence.workstation_id IS DISTINCT FROM p_pc
          OR NOT EXISTS (SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
              WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code AND a.operator_id=p_operator) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=p_batch FOR UPDATE;
    IF control_recipe_repeats_step(control_recipe_current_revision(p_batch)) THEN
        RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
    END IF;
    reg:=control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);
    INSERT INTO execution_occurrence_request VALUES(reg,p_revision,p_step,actor,p_pc);
    RETURN reg;
END $function$;

-- fabriek.maak_herbewerking(text,text,text,uuid,uuid)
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
    IF v_stap.niveau <> 'lot' OR NOT EXISTS (SELECT 1 FROM lot_execution_route(v_lot.id) r WHERE r.processtap_id=v_stap.id) THEN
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

-- fabriek.maak_lot(text,uuid[],uuid,uuid,uuid,uuid,text)
CREATE OR REPLACE FUNCTION fabriek.maak_lot(p_lotnummer text, p_batches uuid[], p_pc uuid, p_operator uuid, p_lot_id uuid DEFAULT NULL::uuid, p_registratie_id uuid DEFAULT NULL::uuid, p_afwijking_reden text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_lot       uuid;
    v_lotstap   processtap%ROWTYPE;
    v_probleem  text;
    v_voorstel  record;
    v_reden     text := nullif(btrim(p_afwijking_reden), '');
BEGIN
    IF EXISTS (SELECT 1 FROM unnest(p_batches) x WHERE batch_has_control_recipe(x)) THEN
        RAISE EXCEPTION 'Batches met Control Recipe vormen een lot via hun work request (D130)' USING ERRCODE='55000';
    END IF;
    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN
        RAISE EXCEPTION 'Een lot bestaat uit precies 4 verschillende batches';
    END IF;

    SELECT * INTO v_lotstap FROM processtap WHERE is_lot_stap AND actief;

    -- Lock de batches zodat ze niet tegelijk in twee lots komen.
    PERFORM 1 FROM batch WHERE id = ANY(p_batches) FOR UPDATE;

    -- Eén product per lot (D55).
    IF (SELECT count(DISTINCT product_id) + max(CASE WHEN product_id IS NULL THEN 1 ELSE 0 END)
          FROM batch WHERE id = ANY(p_batches)) > 1 THEN
        RAISE EXCEPTION 'Een lot bestaat uit batches van hetzelfde product (nu: %)',
            (SELECT string_agg(DISTINCT coalesce(p.code, 'geen product'), ', ')
               FROM batch b LEFT JOIN product p ON p.id = b.product_id WHERE b.id = ANY(p_batches));
    END IF;

    -- Elke batch: in productie, en alle batchstappen van zijn route afgerond.
    SELECT string_agg(probleem, '; ') INTO v_probleem FROM (
        SELECT b.batchnummer || ' heeft status ' || b.status AS probleem
          FROM batch b WHERE b.id = ANY(p_batches) AND b.status <> 'in_productie'
        UNION ALL
        SELECT b.batchnummer || ': ' || s.code || ' niet afgerond'
          FROM batch b
          CROSS JOIN LATERAL batch_route(b.id) rt
          JOIN processtap s ON s.id = rt.processtap_id
         WHERE b.id = ANY(p_batches) AND s.niveau = 'batch'
           AND NOT batch_stap_gedaan(b.id, s.id)
        UNION ALL
        SELECT b.batchnummer || ': herbewerking naar ' || s.code || ' nog niet gestart'
          FROM herbewerking h JOIN batch b ON b.id = h.batch_id JOIN processtap s ON s.id = h.processtap_id
         WHERE h.batch_id = ANY(p_batches) AND h.status = 'open'
        UNION ALL
        SELECT 'onbekende batch ' || x::text FROM unnest(p_batches) x
         WHERE NOT EXISTS (SELECT 1 FROM batch WHERE id = x)
    ) p;
    IF v_probleem IS NOT NULL THEN
        RAISE EXCEPTION 'Lot kan niet worden aangemaakt: %', v_probleem;
    END IF;

    -- Open voorstellen waar een van deze batches in staat.
    FOR v_voorstel IN
        SELECT v.id, v.nummer,
               (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id) AS batches
          FROM lot_voorstel v
         WHERE v.status = 'open'
           AND EXISTS (SELECT 1 FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id AND x.batch_id = ANY(p_batches))
         FOR UPDATE OF v
    LOOP
        IF v_voorstel.batches <> (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b) AND v_reden IS NULL THEN
            RAISE EXCEPTION 'Deze samenstelling wijkt af van lotvoorstel %; geef een reden', v_voorstel.nummer;
        END IF;
    END LOOP;

    INSERT INTO lot (id, lotnummer) VALUES (coalesce(p_lot_id, gen_random_uuid()), p_lotnummer) RETURNING id INTO v_lot;
    UPDATE batch SET status = 'in_lot', lot_id = v_lot WHERE id = ANY(p_batches);

    -- Voorstellen afsluiten: precies gevolgd = gebruikt, anders afgeweken (met reden).
    UPDATE lot_voorstel v
       SET status = CASE WHEN (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id)
                              = (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b)
                         THEN 'gebruikt' ELSE 'afgeweken' END,
           afwijking_reden = CASE WHEN (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id)
                                       = (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b)
                                  THEN NULL ELSE v_reden END,
           lot_id = v_lot,
           afgesloten_op = now()
     WHERE v.status = 'open'
       AND EXISTS (SELECT 1 FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id AND x.batch_id = ANY(p_batches));

    PERFORM set_config('fabriek.maak_lot', 'aan', true);
    INSERT INTO stapregistratie (id, processtap_id, lot_id, poging, pc_id, operator_id)
    VALUES (coalesce(p_registratie_id, gen_random_uuid()), v_lotstap.id, v_lot, 1, p_pc, p_operator);
    PERFORM set_config('fabriek.maak_lot', 'uit', true);

    RETURN v_lot;
END $function$;

-- fabriek.plan_batches(integer,date,uuid,text,uuid)
CREATE OR REPLACE FUNCTION fabriek.plan_batches(p_aantal integer, p_dag date, p_product uuid, p_opmerking text, p_door uuid)
 RETURNS SETOF text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_jaar     text := to_char(current_date, 'YYYY');
    v_volgend  int;
    v_volgorde int;
    v_nummer   text;
BEGIN
    PERFORM legacy_planning_retired_guard('batches');
    IF p_aantal IS NULL OR p_aantal < 1 OR p_aantal > 50 THEN
        RAISE EXCEPTION 'Plan 1 tot 50 batches tegelijk';
    END IF;
    IF p_dag IS NULL THEN RAISE EXCEPTION 'Kies een dag'; END IF;
    IF p_product IS NOT NULL AND NOT EXISTS (SELECT 1 FROM product WHERE id = p_product AND actief) THEN
        RAISE EXCEPTION 'Onbekend of uitgezet product';
    END IF;
    -- Eén planner tegelijk aan de nummers.
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(batchnummer, 8)::int), 0) + 1 INTO v_volgend
      FROM batch WHERE batchnummer LIKE 'B-' || v_jaar || '-%';
    SELECT coalesce(max(volgorde), 0) INTO v_volgorde FROM batch WHERE geplande_dag = p_dag;
    FOR i IN 1..p_aantal LOOP
        IF v_volgend > 9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', v_jaar; END IF;
        v_nummer := 'B-' || v_jaar || '-' || lpad(v_volgend::text, 4, '0');
        INSERT INTO batch (batchnummer, bron, status, geplande_dag, volgorde, product_id, opmerking, gepland_door)
        VALUES (v_nummer, 'planner', 'gepland', p_dag, v_volgorde + i, p_product, nullif(btrim(p_opmerking), ''), p_door);
        v_volgend := v_volgend + 1;
        RETURN NEXT v_nummer;
    END LOOP;
END $function$;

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
$function$;

-- fabriek.recipe_execution_bindings_list(uuid)
CREATE OR REPLACE FUNCTION fabriek.recipe_execution_bindings_list(p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam,'execution_level',b.execution_level) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',r.plek) ORDER BY r.plek)
            FROM route(product) r JOIN processtap s ON s.id=r.processtap_id),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN route(product) r ON r.processtap_id=f.processtap_id WHERE f.actief),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $function$;

-- fabriek.recipe_release_blockers(uuid)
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
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
$function$;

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
         FROM master_recipe_version v WHERE v.id=p_version
$function$;

-- fabriek.recipe_save_step_binding(uuid,integer,uuid,uuid,uuid)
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
        VALUES(p_version,p_procedural_element_id,p_processtap_id,'-','-',(SELECT niveau FROM processtap WHERE id=p_processtap_id)) RETURNING id INTO target;
    ELSE
        UPDATE recipe_step_binding SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id,execution_level=CASE WHEN processtap_id IS DISTINCT FROM p_processtap_id THEN (SELECT niveau FROM processtap WHERE id=p_processtap_id) ELSE execution_level END
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $function$;

-- fabriek.start_geplande_batch()
CREATE OR REPLACE FUNCTION fabriek.start_geplande_batch()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_batch batch%ROWTYPE; v_revision uuid; v_step control_recipe_step%ROWTYPE; v_eerste uuid; v_eerste_snapshot uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NEW; END IF;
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

-- fabriek.werk_lotstatus_bij()
CREATE OR REPLACE FUNCTION fabriek.werk_lotstatus_bij()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE
    v_laatste uuid;
BEGIN
    IF NEW.lot_id IS NULL THEN RETURN NEW; END IF;
    IF TG_OP = 'INSERT' AND NEW.herbewerking_start THEN
        UPDATE lot SET status = 'in_productie' WHERE id = NEW.lot_id AND status = 'gereed';
    ELSIF TG_OP = 'UPDATE' AND NEW.status = 'afgerond' AND OLD.status = 'open' THEN
        v_laatste := lot_execution_last(NEW.lot_id);
        -- Meet Kwaliteit in die stap, dan pas gereed na de vrijgave (beslis_keuring, sinds 0022).
        IF NEW.processtap_id = v_laatste AND NOT stap_meet_kwaliteit(NEW.processtap_id) THEN
            UPDATE lot SET status = 'gereed' WHERE id = NEW.lot_id;
        END IF;
    END IF;
    RETURN NEW;
END $function$;

-- fabriek.werkvoorraad(text)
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
        -- Batches die alle batchstappen van hun route afrondden en in productie zijn.
        RETURN QUERY
        SELECT 'batch', b.batchnummer,
               (SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id)
          FROM batch b
         WHERE b.status = 'in_productie' AND batch_klaar_voor_lot(b.id) AND NOT batch_has_control_recipe(b.id)
         ORDER BY 3;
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
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND b.geplande_dag <= current_date))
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
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND (dr.id IS NULL OR dr.gestart_op < vr.afgerond_op)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    END IF;
END $function$;

-- fabriek.work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamp with time zone,text)
CREATE OR REPLACE FUNCTION fabriek.work_release_confirmed(p_request uuid, p_jobs uuid[], p_expected uuid[], p_rush boolean, p_reason text, p_valid_until timestamp with time zone, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; prev work_release_request%ROWTYPE; jid uuid; b text[]; ok uuid[]:='{}';
    j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; bid uuid; num text; n integer; did uuid; dno integer;
    items jsonb:='[]';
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
                 'batchnummer',(SELECT batchnummer FROM batch x JOIN job_dispatch d ON d.batch_id=x.id WHERE d.id=i.dispatch_id))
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
    PERFORM 1 FROM production_order WHERE id IN (SELECT w2.production_order_id FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (SELECT work_request_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    -- Ook bij hervrijgave komt de bestaande batch vóór de job order.
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j2 ON j2.id=x JOIN work_request w2 ON w2.id=j2.work_request_id
                     JOIN production_order o2 ON o2.id=w2.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w2.hierarchy_id),o2.product_id,NULL)) THEN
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
        SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
        SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
        IF j.batch_id IS NULL THEN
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
        UPDATE job_order SET status='dispatched',batch_id=bid,change_no=j.change_no+1 WHERE id=jid RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (jid,n,'planned','dispatched',actor,nullif(btrim(p_reason),''));
        SELECT coalesce(max(dispatch_no),0)+1 INTO dno FROM job_dispatch WHERE job_order_id=jid;
        INSERT INTO job_dispatch(job_order_id,dispatch_no,request_id,batch_id,released_by,valid_until,rush,reason,job_change_no,
            recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end)
        VALUES (jid,dno,p_request,bid,actor,p_valid_until,p_rush,nullif(btrim(p_reason),''),n,
            j.recipe_release_id,j.planned_quantity,j.measurement_unit_id,j.planned_start,j.planned_end) RETURNING id INTO did;
        -- 0175: vrijgavebaseline van de Control Recipe in dezelfde transactie (D124/C1).
        PERFORM control_recipe_derive(jid,did,actor);
        INSERT INTO work_release_request_item(request_id,job_order_id,outcome,dispatch_id) VALUES (p_request,jid,'released',did);
        items:=items||jsonb_build_object('job_order_id',jid,'outcome','released','blockers','[]'::jsonb,'batchnummer',num);
    END LOOP;
    RETURN jsonb_build_object('status','completed','items',items);
END $function$;

-- fabriek.work_release_revoke_lock(uuid,integer)
CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_lock(p_job uuid, p_expected integer)
 RETURNS fabriek.job_order
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT w2.* INTO w FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=w.id FOR UPDATE;
    -- Work request en productieorder beschermen de batchkoppeling bij werkvrijgave.
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.revoke',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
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

-- fabriek.work_request_guard()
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
        SELECT nominal_batch_count INTO norm FROM recipe_lot_rule WHERE recipe_version_id = ctx.recipe_version_id;
        IF norm IS NULL OR norm <> NEW.nominal_batch_count THEN
            RAISE EXCEPTION 'Lotnorm moet exact de lotregel van de gekozen receptrevisie zijn' USING ERRCODE='23514';
        END IF;
        NEW.code := planning_issue_code('WR', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.norm_recipe_release_id,
        NEW.nominal_batch_count, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level,
        OLD.norm_recipe_release_id, OLD.nominal_batch_count, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit, order, gebied en lotnorm van een work request liggen vast' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status <> 'planned' THEN
        RAISE EXCEPTION 'Gevormd of geannuleerd work request is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN (('planned','lot_formed'),('planned','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work request' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'cancelled' AND EXISTS (SELECT 1 FROM job_order WHERE work_request_id = NEW.id AND status <> 'cancelled') THEN
        RAISE EXCEPTION 'Annuleer eerst de job orders van dit work request' USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'lot_formed' AND coalesce(current_setting('fabriek.work_request_lot',true),'') <> 'on' THEN
        RAISE EXCEPTION 'Een lot uit een work request ontstaat alleen in de lotstap' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;
