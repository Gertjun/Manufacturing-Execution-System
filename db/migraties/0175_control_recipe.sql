-- Migratie 0175: Control Recipe bij werkvrijgave (#120.3, D124/C1 en C3).
-- Bij iedere succesvolle werkvrijgave van een job order ontstaat in dezelfde transactie een
-- onveranderlijke vrijgavebaseline van de batchspecifieke Control Recipe, afgeleid uit exact de
-- vrijgegeven MBR-revisie van de job order. Omrekening uitsluitend vast of lineair:
--   lineair = round(bronwaarde × geplande hoeveelheid / referentiehoeveelheid, 6), halverwege weg van nul
--   (PostgreSQL numeric round), in exact dezelfde eenheid als de referentieformule; bronwaarden,
--   geplande en referentiehoeveelheid worden vastgelegd zodat iedere uitkomst reproduceerbaar is.
-- Niet-ondersteunde rekenregels, ontbrekende referentie of inconsistente koppeling blokkeren de
-- werkvrijgave; geen terugval naar lineair. Nooit herberekenen: hervrijgave levert een nieuwe revisie.
-- Startbaseline (C1) en gecontroleerde wijzigingen (C7) volgen in #120.4/#120.6.
SET search_path = fabriek, public;

CREATE TABLE control_recipe (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^CR-B-[0-9]{4}-[0-9]{4}$'),
    job_order_id uuid NOT NULL UNIQUE REFERENCES job_order(id),
    batch_id uuid NOT NULL UNIQUE REFERENCES batch(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe IS 'Batchspecifieke Control Recipe (ISA-88), één per job order en batch (D124/C1).';

CREATE TABLE control_recipe_revision (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    control_recipe_id uuid NOT NULL REFERENCES control_recipe(id),
    revision integer NOT NULL CHECK (revision > 0),
    baseline text NOT NULL CHECK (baseline IN ('release','start','change')),
    job_dispatch_id uuid UNIQUE REFERENCES job_dispatch(id),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    planned_quantity numeric NOT NULL CHECK (planned_quantity > 0 AND planned_quantity < 'Infinity'),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    reference_quantity numeric NOT NULL CHECK (reference_quantity > 0 AND reference_quantity < 'Infinity'),
    reference_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    rounding text NOT NULL DEFAULT 'linear_round_half_away_from_zero_6' CHECK (rounding = 'linear_round_half_away_from_zero_6'),
    instructions jsonb NOT NULL DEFAULT '[]'::jsonb,
    equipment jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (control_recipe_id, revision),
    CHECK (baseline <> 'release' OR job_dispatch_id IS NOT NULL),
    CHECK (measurement_unit_id = reference_unit_id)
);
COMMENT ON TABLE control_recipe_revision IS 'Onveranderlijke stand van een Control Recipe: vrijgave-, start- of wijzigingsbaseline (D124/C1).';

CREATE TABLE control_recipe_step (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    procedural_element_id uuid NOT NULL REFERENCES recipe_procedural_element(id),
    element_code text NOT NULL,
    element_name text NOT NULL,
    required boolean NOT NULL,
    processtap_id uuid REFERENCES processtap(id),
    processtap_code text,
    processtap_naam text,
    UNIQUE (revision_id, procedural_element_id),
    CHECK ((processtap_id IS NULL) = (processtap_code IS NULL))
);

CREATE TABLE control_recipe_parameter (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_parameter_id uuid NOT NULL REFERENCES recipe_parameter(id),
    code text NOT NULL,
    name text NOT NULL,
    data_type text NOT NULL,
    unit text,
    measurement_unit_id uuid REFERENCES measurement_unit(id),
    required boolean NOT NULL,
    critical boolean NOT NULL,
    element_code text,
    veld_id uuid REFERENCES veld(id),
    veld_code text,
    veld_processtap_id uuid REFERENCES processtap(id),
    UNIQUE (revision_id, recipe_parameter_id)
);

CREATE TABLE control_recipe_parameter_limit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    parameter_id uuid NOT NULL REFERENCES control_recipe_parameter(id),
    recipe_parameter_limit_id uuid NOT NULL REFERENCES recipe_parameter_limit(id),
    category text NOT NULL CHECK (category IN ('target','operating_tolerance','process_limit','specification_limit','statistical_control_limit')),
    scaling text NOT NULL CHECK (scaling IN ('fixed','linear')),
    source_target numeric, source_lower numeric, source_upper numeric,
    target_value numeric, lower_value numeric, upper_value numeric,
    UNIQUE (parameter_id, category),
    CHECK ((target_value IS NULL) = (source_target IS NULL) AND (lower_value IS NULL) = (source_lower IS NULL) AND (upper_value IS NULL) = (source_upper IS NULL)),
    CHECK (lower_value IS NULL OR upper_value IS NULL OR lower_value <= upper_value)
);
COMMENT ON TABLE control_recipe_parameter_limit IS 'Toegepaste voorwaarde per categorie (doel, bedieningstolerantie, procesgrens, specificatie, statistische regelgrens); bron- en resultaatwaarde apart. Technische veiligheidsgrenzen vallen buiten het MES.';

CREATE TABLE control_recipe_material (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_material_requirement_id uuid NOT NULL REFERENCES recipe_material_requirement(id),
    code text NOT NULL,
    material_version_id uuid NOT NULL REFERENCES material_definition_version(id),
    direction text NOT NULL,
    scaling text NOT NULL CHECK (scaling IN ('fixed','linear')),
    source_quantity numeric NOT NULL,
    quantity numeric NOT NULL CHECK (quantity > 0),
    unit text NOT NULL,
    measurement_unit_id uuid REFERENCES measurement_unit(id),
    element_code text,
    UNIQUE (revision_id, recipe_material_requirement_id)
);
COMMENT ON TABLE control_recipe_material IS 'Geplande materiaalhoeveelheid zoals toegepast; werkelijk gebruik blijft een afzonderlijke registratie (D124/C7).';

CREATE TABLE control_recipe_personnel_requirement (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_personnel_requirement_id uuid NOT NULL REFERENCES recipe_personnel_requirement(id),
    element_code text,
    qualification_code text NOT NULL,
    qualification_description text NOT NULL,
    required_count integer NOT NULL CHECK (required_count > 0),
    planned_user_ids uuid[] NOT NULL DEFAULT '{}',
    UNIQUE (revision_id, recipe_personnel_requirement_id)
);
COMMENT ON TABLE control_recipe_personnel_requirement IS 'Kwalificatie-eis en geplande personen zoals bij vrijgave; toetsing bij start volgt in #120.4 (D124/C6).';

CREATE FUNCTION control_recipe_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Control Recipe-baselines zijn onveranderlijk; een wijziging levert een nieuwe revisie' USING ERRCODE='55000';
END $$;
DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['control_recipe','control_recipe_revision','control_recipe_step','control_recipe_parameter',
                             'control_recipe_parameter_limit','control_recipe_material','control_recipe_personnel_requirement'] LOOP
        EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable()', t||'_immutable', t);
    END LOOP;
END $$;

-- Omrekening: alleen vast of lineair; geen terugval.
CREATE FUNCTION control_recipe_scale(p_value numeric,p_scaling text,p_planned numeric,p_reference numeric) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_value IS NULL THEN RETURN NULL; END IF;
    IF p_scaling='fixed' THEN RETURN p_value; END IF;
    IF p_scaling='linear' THEN
        IF p_planned IS NULL OR p_reference IS NULL OR p_reference<=0 OR p_planned<=0 THEN
            RAISE EXCEPTION 'Lineaire omrekening vereist positieve geplande en referentiehoeveelheid' USING ERRCODE='22023';
        END IF;
        RETURN round(p_value*p_planned/p_reference,6);
    END IF;
    RAISE EXCEPTION 'Rekenregel % wordt in deze fase niet ondersteund', coalesce(p_scaling,'onbekend') USING ERRCODE='0A000';
END $$;

-- Blokkades vóór vrijgave: zelfde controles als de afleiding, zonder iets vast te leggen.
CREATE FUNCTION control_recipe_blockers(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
    IF EXISTS (SELECT 1 FROM recipe_scaling_rule WHERE recipe_version_id=ver) THEN
        b:=array_append(b,'control_recipe_unsupported_scaling');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_blockers(ver) x WHERE x.code IN
        ('unbound_required_phase','unbound_required_parameter','binding_step_not_in_route','binding_step_changed','binding_field_changed','binding_parameter_inconsistent')) THEN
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
END $$;

-- Afleiding van de vrijgavebaseline (alleen aangeroepen vanuit de werkvrijgave).
CREATE FUNCTION control_recipe_derive(p_job uuid,p_dispatch uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; cr uuid; rev uuid; n integer; b text[];
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO d FROM job_dispatch WHERE id=p_dispatch AND job_order_id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende werkvrijgave voor deze job order' USING ERRCODE='23503'; END IF;
    b:=control_recipe_blockers(p_job);
    IF cardinality(b)>0 THEN
        RAISE EXCEPTION 'Control Recipe kan niet worden afgeleid: %', array_to_string(b,', ') USING ERRCODE='23514';
    END IF;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=d.recipe_release_id;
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
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,e.id,e.code,e.name,e.required,sb.processtap_id,sb.processtap_code,sb.processtap_naam
      FROM recipe_procedural_element e LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=ver AND sb.procedural_element_id=e.id
     WHERE e.recipe_version_id=ver AND e.kind='phase';
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,p.id,p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,e.code,pb.veld_id,pb.veld_code,pb.veld_processtap_id
      FROM recipe_parameter p LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
      LEFT JOIN recipe_parameter_binding pb ON pb.recipe_version_id=ver AND pb.parameter_id=p.id
     WHERE p.recipe_version_id=ver;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT cp.id,l.id,l.category,l.scaling,l.target_value,l.lower_value,l.upper_value,
           control_recipe_scale(l.target_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.lower_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.upper_value,l.scaling,d.planned_quantity,f.reference_quantity)
      FROM recipe_parameter_limit l JOIN control_recipe_parameter cp ON cp.revision_id=rev AND cp.recipe_parameter_id=l.parameter_id
     WHERE l.recipe_version_id=ver;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,m.id,m.code,m.material_version_id,m.direction,m.scaling,m.quantity,
           control_recipe_scale(m.quantity,m.scaling,d.planned_quantity,f.reference_quantity),m.unit,m.measurement_unit_id,e.code
      FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id
     WHERE m.recipe_version_id=ver;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,q.id,e.code,q.qualification_code,q.qualification_description,q.required_count,
           coalesce((SELECT array_agg(pp.user_id ORDER BY pp.user_id) FROM job_order_personnel_plan pp
                      WHERE pp.job_order_id=p_job AND pp.recipe_personnel_requirement_id=q.id AND pp.removed_at IS NULL),'{}')
      FROM recipe_personnel_requirement q LEFT JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE q.recipe_version_id=ver;
    RETURN rev;
END $$;

-- Leesprojectie voor planning (zelfde scope als het batchdetail).
CREATE FUNCTION control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr.id IS NULL THEN RETURN jsonb_build_object('control_recipe',NULL,'revisions','[]'::jsonb); END IF;
    RETURN jsonb_build_object('control_recipe',jsonb_build_object('id',cr.id,'code',cr.code,'batch_id',cr.batch_id),
      'revisions',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',r.id,'revision',r.revision,'baseline',r.baseline,'job_dispatch_id',r.job_dispatch_id,'recipe_version_id',r.recipe_version_id,
          'planned_quantity',r.planned_quantity::text,'reference_quantity',r.reference_quantity::text,'unit',u.symbol,'rounding',r.rounding,
          'created_at',r.created_at,'created_by_name',g.gebruikersnaam,'instructions',r.instructions,'equipment',r.equipment,
          'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam) ORDER BY s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
          'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'data_type',p.data_type,'unit',p.unit,'required',p.required,
                 'critical',p.critical,'element_code',p.element_code,'veld_code',p.veld_code,
                 'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                     'source_target',l.source_target::text,'source_lower',l.source_lower::text,'source_upper',l.source_upper::text,
                     'target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text) ORDER BY l.category)
                   FROM control_recipe_parameter_limit l WHERE l.parameter_id=p.id),'[]'::jsonb)) ORDER BY p.code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id),'[]'::jsonb),
          'materials',coalesce((SELECT jsonb_agg(jsonb_build_object('code',m.code,'direction',m.direction,'scaling',m.scaling,
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION control_recipe_immutable(),control_recipe_scale(numeric,text,numeric,numeric),control_recipe_blockers(uuid),
    control_recipe_derive(uuid,uuid,uuid),control_recipe_read(uuid) FROM PUBLIC;

-- Werkvrijgave: Control Recipe-blokkades vooraf en afleiding bij vrijgave.
CREATE OR REPLACE FUNCTION fabriek.work_release_blockers(p_job uuid, p_actor uuid)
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
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    -- 0170: buiten de eigen bevoegdheid geen verdere planningsinformatie prijsgeven.
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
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
    RETURN b||planning_resource_findings(p_job,true)||control_recipe_blockers(p_job);
END $function$;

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
