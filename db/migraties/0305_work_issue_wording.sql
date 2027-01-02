-- D202 (K1, D160): meldingen over werkuitgifte heten overal zo, niet meer werkvrijgave. Alleen teksten; geen enkele regel verandert.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION fabriek.batch_work_release_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij een werkuitgifte en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe uitgifte', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkuitgifte', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) uitgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= execution_offline_moment() THEN
            RAISE EXCEPTION 'Werkuitgifte van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        -- 0176: startvoorwaarden en onveranderlijke startbaseline (D124/C1); batches zonder Control Recipe ongewijzigd.
        IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN
            IF cardinality(control_recipe_start_findings(j.id))>0 THEN
                RAISE EXCEPTION 'Startvoorwaarden voor batch % niet voldaan: %', OLD.batchnummer, array_to_string(control_recipe_start_findings(j.id),', ') USING ERRCODE='55000';
            END IF;
            PERFORM control_recipe_start_baseline(j.id,actor);
        END IF;
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor uitgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_change_request_confirmed(p_id uuid, p_batch uuid, p_kind text, p_code text, p_category text, p_class integer, p_new jsonb, p_reason text, p_supersedes uuid, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; prev control_recipe_change%ROWTYPE; old_c control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE;
    j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb; fp text; ver uuid; rv uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    SELECT * INTO prev FROM control_recipe_change WHERE id=p_id;
    IF FOUND THEN
        IF prev.requested_by<>actor OR prev.batch_id<>p_batch OR prev.item_kind IS DISTINCT FROM p_kind OR prev.item_code IS DISTINCT FROM p_code
           OR prev.limit_category IS DISTINCT FROM p_category OR prev.supersedes_id IS DISTINCT FROM p_supersedes THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere wijzigingsaanvraag' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id,'fingerprint',prev.fingerprint,'change_status',prev.status);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe.
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'control_recipe.change.request',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om een wijziging van deze Control Recipe aan te vragen' USING ERRCODE='42501';
    END IF;
    IF p_class=1 THEN
        RAISE EXCEPTION 'Klasse 1: een uitvoeringskeuze legt de uitvoerder van de stap zelf vast (geen aanvraag)' USING ERRCODE='23514';
    ELSIF p_class=5 THEN
        RAISE EXCEPTION 'Klasse 5: veiligheidsgrenzen en niet-wijzigbare voorwaarden wijzigen niet via deze functie' USING ERRCODE='23514';
    ELSIF p_class IS NULL OR p_class NOT IN (2,3,4) THEN
        RAISE EXCEPTION 'Geef de klasse van de wijziging op' USING ERRCODE='22023';
    END IF;
    IF p_class=2 AND p_supersedes IS NOT NULL THEN
        RAISE EXCEPTION 'Een instructieaanpassing vervangt geen open aanvraag' USING ERRCODE='22023';
    END IF;
    IF j.status<>'in_execution' THEN
        RAISE EXCEPTION 'Alleen een gestarte batch; vóór de start de werkuitgifte intrekken en het werk opnieuw uitgeven' USING ERRCODE='55000';
    END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Een wijziging vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    rev:=control_recipe_current_revision(p_batch);
    t:=control_recipe_change_target(rev,p_kind,p_code,p_category);
    IF (t->>'class')::integer<>p_class THEN
        RAISE EXCEPTION 'Classificatie wijkt af: deze wijziging is klasse %; niets aangevraagd', t->>'class' USING ERRCODE='23514';
    END IF;
    nv:=control_recipe_change_new_value(p_kind,t,p_new);
    IF control_recipe_change_executed(p_batch,t) THEN
        RAISE EXCEPTION 'Dit onderdeel is al in uitvoering of uitgevoerd; afgeronde stappen en metingen wijzigen niet' USING ERRCODE='55000';
    END IF;
    IF p_supersedes IS NOT NULL THEN
        SELECT * INTO old_c FROM control_recipe_change WHERE id=p_supersedes FOR UPDATE;
        IF NOT FOUND OR old_c.control_recipe_id<>cr.id OR old_c.requested_by<>actor OR old_c.status<>'requested' THEN
            RAISE EXCEPTION 'Alleen een eigen open aanvraag van deze batch kan worden aangepast' USING ERRCODE='55000';
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested' AND id IS DISTINCT FROM p_supersedes) THEN
        RAISE EXCEPTION 'Er loopt al een wijzigingsaanvraag voor deze Control Recipe' USING ERRCODE='55000';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    IF p_supersedes IS NOT NULL THEN
        UPDATE control_recipe_change SET status='superseded',closed_by=actor,closed_at=clock_timestamp(),closed_reason='Vervangen door aangepaste aanvraag'
         WHERE id=p_supersedes;
    END IF;
    SELECT recipe_version_id INTO ver FROM control_recipe_revision WHERE id=rev;
    fp:=encode(sha256(convert_to(jsonb_build_object('id',p_id,'base_revision_id',rev,'item_kind',p_kind,'item_code',p_code,'limit_category',p_category,
        'change_class',p_class,'old_value',t->'old','new_value',nv,'unit',t->>'unit','reason',btrim(p_reason),'requested_by',actor,
        'supersedes_id',p_supersedes)::text,'UTF8')),'hex');
    INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,recipe_version_id,change_class,item_kind,item_code,
        limit_category,element_code,processtap_id,processtap_code,unit,old_value,new_value,reason,required_approvals,fingerprint,supersedes_id,requested_by)
    VALUES (p_id,cr.id,p_batch,j.id,rev,ver,p_class,p_kind,p_code,p_category,t->>'element_code',(t->>'processtap_id')::uuid,t->>'processtap_code',
        t->>'unit',t->'old',nv,btrim(p_reason),ARRAY(SELECT jsonb_array_elements_text(t->'approvals')),fp,p_supersedes,actor);
    -- 0181: klasse 2 vraagt geen goedkeuring; direct actief (nieuwe revisie).
    IF p_class=2 THEN
        rv:=control_recipe_change_apply(p_id,actor);
        UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=p_id;
        RETURN jsonb_build_object('status','activated','id',p_id,'fingerprint',fp,'revision',(SELECT revision FROM control_recipe_revision WHERE id=rv));
    END IF;
    RETURN jsonb_build_object('status','requested','id',p_id,'fingerprint',fp);
END $function$;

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
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende werkuitgifte voor deze job order' USING ERRCODE='23503'; END IF;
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

CREATE OR REPLACE FUNCTION fabriek.control_recipe_option_select(p_id uuid, p_batch uuid, p_parameter text, p_option text, p_remark text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; prev control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE; j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb;
    fp text; ver uuid; why text; rv uuid; reason text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL OR p_parameter IS NULL OR p_option IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, batch, parameter en keuze vereist' USING ERRCODE='22023';
    END IF;
    IF char_length(coalesce(p_remark,''))>1000 THEN RAISE EXCEPTION 'Een opmerking heeft hoogstens 1000 tekens' USING ERRCODE='22023'; END IF;
    SELECT * INTO prev FROM control_recipe_change WHERE id=p_id;
    IF FOUND THEN
        IF prev.requested_by<>actor OR prev.batch_id<>p_batch OR prev.item_kind<>'execution_option' OR prev.item_code<>p_parameter
           OR prev.new_value->>'option_code' IS DISTINCT FROM p_option THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere wijziging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id,'change_status',prev.status,
            'revision',(SELECT revision FROM control_recipe_revision WHERE change_id=prev.id));
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.start',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch uit te voeren' USING ERRCODE='42501';
    END IF;
    IF j.status NOT IN ('dispatched','in_execution') THEN
        RAISE EXCEPTION 'Een uitvoeringskeuze kan alleen bij een uitgegeven of gestarte batch' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested') THEN
        RAISE EXCEPTION 'Er loopt een wijzigingsaanvraag voor deze Control Recipe; kies na de afhandeling' USING ERRCODE='55000';
    END IF;
    rev:=control_recipe_current_revision(p_batch);
    t:=control_recipe_change_target(rev,'execution_option',p_parameter,NULL);
    IF control_recipe_change_executed(p_batch,t) THEN
        RAISE EXCEPTION 'De stap van % is al gestart of gemeten; een keuze maak je vóór de start', p_parameter USING ERRCODE='55000';
    END IF;
    nv:=control_recipe_change_new_value('execution_option',t,jsonb_build_object('option_code',p_option));
    why:=control_recipe_option_qualification(rev,t->>'element_code',actor);
    IF why IS NOT NULL THEN RAISE EXCEPTION '%', why USING ERRCODE='42501'; END IF;
    reason:='Uitvoeringskeuze '||(nv->>'option_name')||coalesce(': '||nullif(btrim(p_remark),''),'');
    SELECT recipe_version_id INTO ver FROM control_recipe_revision WHERE id=rev;
    fp:=encode(sha256(convert_to(jsonb_build_object('id',p_id,'base_revision_id',rev,'item_kind','execution_option','item_code',p_parameter,
        'change_class',1,'old_value',t->'old','new_value',nv,'unit',t->>'unit','reason',reason,'requested_by',actor)::text,'UTF8')),'hex');
    INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,recipe_version_id,change_class,item_kind,item_code,
        limit_category,element_code,processtap_id,processtap_code,unit,old_value,new_value,reason,required_approvals,fingerprint,requested_by)
    VALUES (p_id,cr.id,p_batch,j.id,rev,ver,1,'execution_option',p_parameter,NULL,t->>'element_code',(t->>'processtap_id')::uuid,t->>'processtap_code',
        t->>'unit',t->'old',nv,reason,'{}',fp,actor);
    rv:=control_recipe_change_apply(p_id,actor);
    UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=p_id;
    RETURN jsonb_build_object('status','activated','id',p_id,'revision',(SELECT revision FROM control_recipe_revision WHERE id=rv));
END $function$;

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
    IF src.id IS NULL THEN RAISE EXCEPTION 'Geen Control Recipe voor de actieve werkuitgifte' USING ERRCODE='55000'; END IF;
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

CREATE OR REPLACE FUNCTION fabriek.execution_create_legacy_batch(p_id uuid, p_number text, p_operator uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_existing batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'execution.batch.create',NULL,NULL,NULL)
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Geen bevoegdheid voor tijdelijke batchcreatie' USING ERRCODE='42501';
 END IF;
 IF p_id IS NOT NULL THEN
   SELECT * INTO v_existing FROM batch WHERE id=p_id;
   IF FOUND THEN
     IF v_existing.batchnummer IS DISTINCT FROM p_number OR v_existing.bron<>'operator'
        OR v_existing.aangemaakt_door IS DISTINCT FROM p_operator THEN
        RAISE EXCEPTION 'Dit id hoort bij een andere batch';
     END IF;
     RETURN v_existing.id;
   END IF;
 END IF;
 RAISE EXCEPTION 'Ongeplande batch aanmaken is gesloten (D98): start alleen uitgegeven werk; vraag de ploegleider om werkuitgifte of spoeduitgifte'
   USING ERRCODE='55000';
END $function$;

CREATE OR REPLACE FUNCTION fabriek.job_order_batch_link_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkuitgifte' USING ERRCODE='22023';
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
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkuitgifte' USING ERRCODE='22023';
    END IF;
    IF NEW.status <> OLD.status AND NEW.status = 'dispatched' AND (CASE WHEN EXISTS (SELECT 1 FROM work_request w WHERE w.id = NEW.work_request_id AND w.production_mode = 'direct_lot')
        THEN NEW.lot_id IS NULL OR NEW.batch_id IS NOT NULL ELSE NEW.batch_id IS NULL OR NEW.lot_id IS NOT NULL END) THEN
        RAISE EXCEPTION 'Uitgegeven job order zonder juiste batch of juist lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.job_order_equipment_plan_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_equipment_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Middelplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Middelen van uitgegeven werk wijzigen alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_equipment_requirement_id,NEW.equipment_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_equipment_requirement_id,OLD.equipment_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Middelplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe middelplanning is actief' USING ERRCODE='22023'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_equipment_requirement WHERE id=NEW.recipe_equipment_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Middelenvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF req.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment
        WHERE equipment_id=NEW.equipment_id AND equipment_class_id=req.equipment_class_id) THEN
        RAISE EXCEPTION 'Middel hoort niet bij de vereiste middelklasse' USING ERRCODE='23514';
    END IF;
    IF NOT planning_equipment_in_area(NEW.equipment_id,j.hierarchy_id) THEN
        RAISE EXCEPTION 'Middel ligt buiten het gebied van de batch' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_equipment_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_equipment_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal middelen is al gepland' USING ERRCODE='23514';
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
        -- D121: materiële wijziging van uitgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Uitgegeven werk wijzigt alleen na intrekking van de uitgifte' USING ERRCODE='55000';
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

CREATE OR REPLACE FUNCTION fabriek.job_order_personnel_plan_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_personnel_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Personeelsplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Personeel van uitgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_personnel_requirement_id,NEW.user_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_personnel_requirement_id,OLD.user_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Personeelsplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe personeelsplanning is actief' USING ERRCODE='22023'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_personnel_requirement WHERE id=NEW.recipe_personnel_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Personeelsvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF NEW.user_id IS NOT NULL AND NOT planning_qualified(NEW.user_id,req.qualification_code,j.planned_start) THEN
        RAISE EXCEPTION 'Persoon heeft op het geplande begin geen geldige vereiste kwalificatie' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_personnel_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_personnel_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal personen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.legacy_planning_retired_guard(p_wat text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    IF session_user = (SELECT pg_get_userbyid(n.nspowner) FROM pg_namespace n WHERE n.nspname = 'fabriek')
       AND current_setting('role') IN ('none', session_user::text) THEN
        RETURN;
    END IF;
    IF p_wat = 'batches' THEN
        RAISE EXCEPTION 'Batches plannen maakt geen nieuwe batches meer (D130): een nieuwe batch ontstaat alleen bij de werkuitgifte (Productieorders en werkuitgifte)'
            USING ERRCODE = '55000';
    END IF;
    RAISE EXCEPTION 'Lotvoorstellen maken of wijzigen kan niet meer (D130): een lot ontstaat uit een work request in de lotstap; een open voorstel kun je nog gebruiken of laten vervallen'
        USING ERRCODE = '55000';
END $function$;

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
        RAISE EXCEPTION 'Uitgegeven werk eerst intrekken of annuleren via de werkuitgifte' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    PERFORM direct_lot_request_cancel(j.work_request_id,actor,p_reason);
    RETURN result_no;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_touch(p_job uuid, p_expected integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    j:=planning_job_lock(p_job,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Uitgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    RETURN n;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.planning_job_update(p_id uuid, p_expected integer, p_release uuid, p_quantity numeric, p_unit uuid, p_start timestamp with time zone, p_end timestamp with time zone, p_sequence integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Uitgegeven werk wijzigt alleen na intrekking van de uitgifte' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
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
        RAISE EXCEPTION 'Alleen uitgegeven of eerder uitgegeven werk wordt zo geannuleerd' USING ERRCODE='55000';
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
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander uitgifteverzoek' USING ERRCODE='23505';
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
        RAISE EXCEPTION 'Spoeduitgifte vereist een reden' USING ERRCODE='23514';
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
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor werkuitgifte' USING ERRCODE='42501';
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
            VALUES (num,'planner','gepland',(j.planned_start AT TIME ZONE fabriekstijdzone())::date,o.product_id,'Werkuitgifte '||j.code,actor)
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

CREATE OR REPLACE FUNCTION fabriek.work_release_immutable()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    RAISE EXCEPTION 'Uitgiftebewijs is onveranderlijk' USING ERRCODE='55000';
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_preview(p_jobs uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[]; area text; product uuid; may_release boolean;
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN production_order o ON o.id=j.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(j.hierarchy_id),o.product_id,NULL)
                       OR authorization_permits(actor,'dispatch.preview',planning_area_code(j.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om de werkuitgifte te controleren; uitgeven doet de ploegleider' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        SELECT planning_area_code(j.hierarchy_id),o.product_id INTO area,product
          FROM job_order j JOIN production_order o ON o.id=j.production_order_id
         WHERE j.id=jid;
        IF NOT FOUND THEN
            b:=ARRAY['unknown_job']; may_release:=false;
        ELSE
            may_release:=coalesce(authorization_permits(actor,'dispatch.release',area,product,NULL),false);
            IF may_release THEN
                b:=work_release_blockers(jid,actor);
            ELSIF authorization_permits(actor,'dispatch.preview',area,product,NULL) IS TRUE THEN
                b:=work_release_findings(jid);
            ELSE
                b:=ARRAY['no_permission'];
            END IF;
        END IF;
        result:=result||jsonb_build_object('job_order_id',jid,
            'code',CASE WHEN b=ARRAY['no_permission'] OR b=ARRAY['unknown_job'] THEN NULL ELSE (SELECT code FROM job_order WHERE id=jid) END,
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b),'may_release',may_release);
    END LOOP;
    RETURN jsonb_build_object('items',result);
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
    IF j.status<>'dispatched' THEN RAISE EXCEPTION 'Alleen uitgegeven werk wordt ingetrokken' USING ERRCODE='55000'; END IF;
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
