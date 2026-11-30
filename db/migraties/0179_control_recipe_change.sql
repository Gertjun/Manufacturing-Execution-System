-- Migratie 0179: gecontroleerde wijzigingen van een gestarte Control Recipe (#120.6, D124/C7).
-- Autorisatiematrix en regels: docs/mes/CONTROL-RECIPE-EXECUTION.md §15. Binnen bestaande rollen:
--   aanvraag Shift Supervisor; goedkeuring Engineering Approver (klasse 3) of Quality Approver
--   (klasse 4, plus Engineering bij procesinhoudelijke impact). Klasse 1 en 2 vereisen een
--   toestemming in het masterrecept die nog niet bestaat en worden daarom geweigerd; klasse 5 nooit.
-- De database bepaalt de klasse; een afwijkende opgave wordt geweigerd. Goedkeuring op exact de
-- vingerafdruk van de aanvraag, geen zelfgoedkeuring, iedere goedkeuring door een ander persoon,
-- wachtwoord bij aanvragen, goedkeuren en afwijzen. Eén open aanvraag per Control Recipe.
-- Activering na volledige goedkeuring, met hercontrole, levert een nieuwe revisie (baseline 'change');
-- vrijgave- en startbaseline blijven. Uitgevoerde onderdelen worden nooit gewijzigd. De Master Recipe
-- verandert nooit; afwijkende registraties blijven gewone registraties.
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES
 ('control_recipe.change.request','operations'),
 ('control_recipe.change.approve.engineering','engineering'),
 ('control_recipe.change.approve.quality','quality');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('shift_supervisor','control_recipe.change.request'),
 ('engineering_approver','control_recipe.change.approve.engineering'),
 ('quality_approver','control_recipe.change.approve.quality');

CREATE TABLE control_recipe_change (
    id uuid PRIMARY KEY,
    control_recipe_id uuid NOT NULL REFERENCES control_recipe(id),
    batch_id uuid NOT NULL REFERENCES batch(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    base_revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    change_class integer NOT NULL CHECK (change_class IN (3,4)),
    item_kind text NOT NULL CHECK (item_kind IN ('parameter_limit','material_quantity','material_substitution')),
    item_code text NOT NULL CHECK (char_length(item_code) BETWEEN 1 AND 100),
    limit_category text CHECK (limit_category IN ('target','operating_tolerance','process_limit','specification_limit','statistical_control_limit')),
    element_code text,
    processtap_id uuid REFERENCES processtap(id),
    processtap_code text,
    unit text,
    old_value jsonb NOT NULL,
    new_value jsonb NOT NULL,
    reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 2000),
    required_approvals text[] NOT NULL CHECK (cardinality(required_approvals) BETWEEN 1 AND 2 AND required_approvals <@ ARRAY['engineering','quality']),
    fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{64}$'),
    supersedes_id uuid UNIQUE REFERENCES control_recipe_change(id),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    status text NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','activated','rejected','withdrawn','superseded','expired')),
    closed_by uuid REFERENCES gebruiker(id),
    closed_at timestamptz,
    closed_reason text CHECK (closed_reason IS NULL OR char_length(closed_reason) <= 2000),
    CHECK ((item_kind = 'parameter_limit') = (limit_category IS NOT NULL)),
    CHECK ((status = 'requested') = (closed_at IS NULL AND closed_by IS NULL)),
    CHECK (old_value <> new_value)
);
COMMENT ON TABLE control_recipe_change IS 'Aanvraag voor een gecontroleerde wijziging van een gestarte Control Recipe; inhoud onveranderlijk (D124/C7).';
CREATE UNIQUE INDEX control_recipe_change_one_open ON control_recipe_change (control_recipe_id) WHERE status = 'requested';

CREATE TABLE control_recipe_change_approval (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    change_id uuid NOT NULL REFERENCES control_recipe_change(id),
    approval_role text NOT NULL CHECK (approval_role IN ('engineering','quality')),
    decision text NOT NULL CHECK (decision IN ('approved','rejected')),
    fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{64}$'),
    decided_by uuid NOT NULL REFERENCES gebruiker(id),
    decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    reason text CHECK (reason IS NULL OR char_length(btrim(reason)) BETWEEN 3 AND 2000),
    UNIQUE (change_id, approval_role),
    UNIQUE (change_id, decided_by),
    CHECK (decision = 'approved' OR reason IS NOT NULL)
);
COMMENT ON TABLE control_recipe_change_approval IS 'Persoonlijke goedkeuring of afwijzing op exact de vingerafdruk van de aanvraag (D124/C7).';

ALTER TABLE control_recipe_revision ADD COLUMN change_id uuid UNIQUE REFERENCES control_recipe_change(id);
ALTER TABLE control_recipe_revision ADD CONSTRAINT control_recipe_revision_change_link CHECK ((baseline = 'change') = (change_id IS NOT NULL));

-- Inhoud van een aanvraag onveranderlijk; alleen één keer van open naar gesloten; nooit verwijderen.
CREATE FUNCTION control_recipe_change_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Wijzigingsaanvragen worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (to_jsonb(NEW) - ARRAY['status','closed_by','closed_at','closed_reason']) IS DISTINCT FROM
       (to_jsonb(OLD) - ARRAY['status','closed_by','closed_at','closed_reason']) THEN
        RAISE EXCEPTION 'Een wijzigingsaanvraag is onveranderlijk; dien een aangepaste aanvraag in' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER control_recipe_change_guard BEFORE UPDATE OR DELETE ON control_recipe_change
    FOR EACH ROW EXECUTE FUNCTION control_recipe_change_guard();
CREATE TRIGGER control_recipe_change_approval_immutable BEFORE UPDATE OR DELETE ON control_recipe_change_approval
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
CREATE TRIGGER control_recipe_change_audit AFTER INSERT OR UPDATE ON control_recipe_change
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER control_recipe_change_approval_audit AFTER INSERT ON control_recipe_change_approval
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Bevoegdheid in de scope van de batch (gebied van het work request, product van de order).
CREATE FUNCTION control_recipe_change_permits(p_actor uuid,p_permission text,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,planning_area_code(w.hierarchy_id),o.product_id,NULL)
      FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=w.production_order_id
     WHERE j.id=p_job),false)
$$;

-- Doel van een wijziging in een revisie: klasse, vereiste goedkeuringen, oude waarde en uitvoeringscontext.
-- Klassen volgens §15; alles wat hier niet als klasse 3 of 4 herkend wordt, is niet via deze functie wijzigbaar.
CREATE FUNCTION control_recipe_change_target(p_rev uuid,p_kind text,p_code text,p_category text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE p control_recipe_parameter%ROWTYPE; l control_recipe_parameter_limit%ROWTYPE; m control_recipe_material%ROWTYPE;
    s control_recipe_step%ROWTYPE; cls integer; appr text[]; elem text; veld uuid; unit text; old jsonb;
BEGIN
    IF p_kind='parameter_limit' THEN
        SELECT * INTO p FROM control_recipe_parameter WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende parameter % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p.data_type NOT IN ('decimal','integer') THEN
            RAISE EXCEPTION 'Parameter % heeft geen numerieke grenzen; niet via deze functie wijzigbaar (klasse 5)', p_code USING ERRCODE='23514';
        END IF;
        SELECT * INTO l FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category=p_category;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Parameter % heeft geen grens van deze soort; een nieuwe grens toevoegen kan alleen via het masterrecept (MOC)', p_code USING ERRCODE='23514';
        END IF;
        IF p_category IN ('specification_limit','statistical_control_limit') THEN cls:=4; appr:=ARRAY['quality'];
        ELSIF p.critical THEN cls:=4; appr:=ARRAY['engineering','quality'];
        ELSE cls:=3; appr:=ARRAY['engineering'];
        END IF;
        elem:=p.element_code; veld:=p.veld_id; unit:=p.unit;
        old:=jsonb_build_object('target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text);
    ELSIF p_kind IN ('material_quantity','material_substitution') THEN
        IF p_category IS NOT NULL THEN RAISE EXCEPTION 'Een materiaalwijziging heeft geen grenssoort' USING ERRCODE='22023'; END IF;
        SELECT * INTO m FROM control_recipe_material WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend materiaal % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p_kind='material_quantity' THEN
            cls:=3; appr:=ARRAY['engineering'];
            old:=jsonb_build_object('quantity',m.quantity::text);
        ELSE
            cls:=4; appr:=ARRAY['engineering','quality'];
            old:=jsonb_build_object('material_version_id',m.material_version_id);
        END IF;
        elem:=m.element_code; unit:=m.unit;
    ELSE
        RAISE EXCEPTION 'Dit onderdeel is niet via deze functie wijzigbaar' USING ERRCODE='23514';
    END IF;
    IF elem IS NOT NULL THEN SELECT * INTO s FROM control_recipe_step WHERE revision_id=p_rev AND element_code=elem; END IF;
    RETURN jsonb_build_object('class',cls,'approvals',to_jsonb(appr),'element_code',elem,'processtap_id',s.processtap_id,
        'processtap_code',s.processtap_code,'veld_id',veld,'unit',unit,'data_type',p.data_type,'old',old,
        'material_unit_id',m.measurement_unit_id,'material_unit',m.unit,'direction',m.direction);
END $$;

-- Is het onderdeel al (deels) uitgevoerd? Dan nooit meer wijzigen (geen retrospectieve aanpassing).
CREATE FUNCTION control_recipe_change_executed(p_batch uuid,p_target jsonb) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_target->>'element_code' IS NULL THEN EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id=p_batch)
        ELSE (p_target->>'processtap_id' IS NOT NULL AND EXISTS (SELECT 1 FROM stapregistratie
                  WHERE batch_id=p_batch AND processtap_id=(p_target->>'processtap_id')::uuid))
          OR (p_target->>'veld_id' IS NOT NULL AND EXISTS (SELECT 1 FROM waarde w JOIN stapregistratie s ON s.id=w.stapregistratie_id
                  WHERE s.batch_id=p_batch AND w.veld_id=(p_target->>'veld_id')::uuid))
    END
$$;

-- Nieuwe waarde controleren en normaliseren; zelfde vorm als de oude waarde, exacte decimalen als tekst.
CREATE FUNCTION control_recipe_change_new_value(p_kind text,p_target jsonb,p_new jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE k text; v numeric; out jsonb:='{}'; lo numeric; hi numeric; mv material_definition_version%ROWTYPE;
BEGIN
    IF p_new IS NULL OR jsonb_typeof(p_new)<>'object' THEN RAISE EXCEPTION 'Nieuwe waarde ontbreekt' USING ERRCODE='22023'; END IF;
    IF p_kind='parameter_limit' THEN
        IF (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(p_new) x) IS DISTINCT FROM ARRAY['lower_value','target_value','upper_value'] THEN
            RAISE EXCEPTION 'Geef doelwaarde, ondergrens en bovengrens (leeg waar het recept er geen kent)' USING ERRCODE='22023';
        END IF;
        FOREACH k IN ARRAY ARRAY['target_value','lower_value','upper_value'] LOOP
            IF (p_target->'old'->>k IS NULL) <> (jsonb_typeof(p_new->k) IS DISTINCT FROM 'string') THEN
                RAISE EXCEPTION 'Welke grenzen er zijn, ligt vast in het recept; alleen de waarden kunnen wijzigen' USING ERRCODE='22023';
            END IF;
            IF jsonb_typeof(p_new->k)='string' THEN
                IF p_new->>k !~ '^[+-]?[0-9]{1,20}(\.[0-9]{1,6})?$' THEN
                    RAISE EXCEPTION 'Ongeldige waarde %: gebruik een getal met hoogstens 6 decimalen', p_new->>k USING ERRCODE='22023';
                END IF;
                v:=(p_new->>k)::numeric;
                IF p_target->>'data_type'='integer' AND v<>trunc(v) THEN
                    RAISE EXCEPTION 'Deze parameter is een geheel getal' USING ERRCODE='22023';
                END IF;
                out:=out||jsonb_build_object(k,v::text);
            ELSE
                out:=out||jsonb_build_object(k,NULL);
            END IF;
        END LOOP;
        lo:=(out->>'lower_value')::numeric; hi:=(out->>'upper_value')::numeric;
        IF lo IS NOT NULL AND hi IS NOT NULL AND lo>hi THEN
            RAISE EXCEPTION 'Ondergrens ligt boven de bovengrens' USING ERRCODE='22023';
        END IF;
    ELSIF p_kind='material_quantity' THEN
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['quantity'] OR jsonb_typeof(p_new->'quantity')<>'string'
           OR p_new->>'quantity' !~ '^[0-9]{1,20}(\.[0-9]{1,6})?$' OR (p_new->>'quantity')::numeric<=0 THEN
            RAISE EXCEPTION 'Geef een positieve hoeveelheid met hoogstens 6 decimalen, in de eenheid van het recept' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('quantity',((p_new->>'quantity')::numeric)::text);
    ELSE
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['material_version_id'] OR jsonb_typeof(p_new->'material_version_id')<>'string'
           OR p_new->>'material_version_id' !~ '^[0-9a-fA-F-]{36}$' THEN
            RAISE EXCEPTION 'Kies de vervangende materiaalversie' USING ERRCODE='22023';
        END IF;
        SELECT * INTO mv FROM material_definition_version WHERE id=(p_new->>'material_version_id')::uuid;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503'; END IF;
        IF mv.measurement_unit_id IS DISTINCT FROM (p_target->>'material_unit_id')::uuid OR mv.unit IS DISTINCT FROM p_target->>'material_unit' THEN
            RAISE EXCEPTION 'Vervangend materiaal moet dezelfde eenheid hebben (%)', p_target->>'material_unit' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('material_version_id',mv.id);
    END IF;
    IF (p_kind='parameter_limit' AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['target_value','lower_value','upper_value']) x
            WHERE (out->>x)::numeric IS DISTINCT FROM (p_target->'old'->>x)::numeric))
       OR (p_kind='material_quantity' AND (out->>'quantity')::numeric=(p_target->'old'->>'quantity')::numeric)
       OR (p_kind='material_substitution' AND out=p_target->'old') THEN
        RAISE EXCEPTION 'De nieuwe waarde is gelijk aan de huidige' USING ERRCODE='22023';
    END IF;
    RETURN out;
END $$;

-- Nieuwe revisie: volledige kopie van de basisrevisie met uitsluitend het goedgekeurde onderdeel gewijzigd.
CREATE FUNCTION control_recipe_change_apply(p_change uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE; src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    SELECT * INTO src FROM control_recipe_revision WHERE id=c.base_revision_id;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=c.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by,change_id)
    VALUES (src.control_recipe_id,n,'change',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor,c.id) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,
           CASE WHEN hit THEN (c.new_value->>'target_value')::numeric ELSE l.target_value END,
           CASE WHEN hit THEN (c.new_value->>'lower_value')::numeric ELSE l.lower_value END,
           CASE WHEN hit THEN (c.new_value->>'upper_value')::numeric ELSE l.upper_value END
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id
      CROSS JOIN LATERAL (SELECT c.item_kind='parameter_limit' AND op.code=c.item_code AND l.category=c.limit_category AS hit) x;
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
END $$;

-- Hercontrole vóór activering: batch in uitvoering, basisrevisie nog actueel, onderdeel niet uitgevoerd.
CREATE FUNCTION control_recipe_change_recheck(p_change uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF (SELECT status FROM job_order WHERE id=c.job_order_id)<>'in_execution' THEN RETURN 'Batch is niet meer in uitvoering'; END IF;
    IF control_recipe_current_revision(c.batch_id) IS DISTINCT FROM c.base_revision_id THEN RETURN 'Control Recipe is intussen gewijzigd'; END IF;
    IF control_recipe_change_executed(c.batch_id,control_recipe_change_target(c.base_revision_id,c.item_kind,c.item_code,c.limit_category)) THEN
        RETURN 'Onderdeel is intussen in uitvoering genomen';
    END IF;
    RETURN NULL;
END $$;

-- Aanvragen (Shift Supervisor, reden en wachtwoord). p_supersedes: aangepaste versie van een eigen open
-- aanvraag; de oude vervalt en eerdere goedkeuringen gaan niet mee. Herhaald verzoek-ID: geen tweede aanvraag.
CREATE FUNCTION control_recipe_change_request_confirmed(p_id uuid,p_batch uuid,p_kind text,p_code text,p_category text,p_class integer,
    p_new jsonb,p_reason text,p_supersedes uuid,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev control_recipe_change%ROWTYPE; old_c control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE;
    j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb; fp text; ver uuid;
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
        RAISE EXCEPTION 'Klasse 1: het recept bevat geen vooraf goedgekeurde uitvoeringskeuzes; leg wat er gebeurt vast bij de uitvoering' USING ERRCODE='23514';
    ELSIF p_class=2 OR p_kind='instruction' THEN
        RAISE EXCEPTION 'Klasse 2: het recept staat geen aanpassing van instructies toe; structurele verbetering via MOC' USING ERRCODE='23514';
    ELSIF p_class=5 THEN
        RAISE EXCEPTION 'Klasse 5: veiligheidsgrenzen en niet-wijzigbare voorwaarden wijzigen niet via deze functie' USING ERRCODE='23514';
    ELSIF p_class IS NULL OR p_class NOT IN (3,4) THEN
        RAISE EXCEPTION 'Geef de klasse van de wijziging op' USING ERRCODE='22023';
    END IF;
    IF j.status<>'in_execution' THEN
        RAISE EXCEPTION 'Alleen een gestarte batch; vóór de start de werkvrijgave intrekken en opnieuw vrijgeven' USING ERRCODE='55000';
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
    RETURN jsonb_build_object('status','requested','id',p_id,'fingerprint',fp);
END $$;

-- Gedeelde controle voor goedkeuren en afwijzen: open, exacte vingerafdruk, eigen rol, geen zelfgoedkeuring.
CREATE FUNCTION control_recipe_change_decision_lock(p_change uuid,p_role text,p_fingerprint text,p_actor uuid) RETURNS control_recipe_change
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende wijzigingsaanvraag' USING ERRCODE='23503'; END IF;
    PERFORM 1 FROM job_order WHERE id=c.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=c.control_recipe_id FOR UPDATE;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF p_role IS NULL OR p_role NOT IN ('engineering','quality') THEN RAISE EXCEPTION 'Kies namens wie je beslist' USING ERRCODE='22023'; END IF;
    IF NOT control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||p_role,c.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele goedkeuringsbevoegdheid (%) voor deze aanvraag', p_role USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    IF NOT p_role=ANY(c.required_approvals) THEN
        RAISE EXCEPTION 'Voor deze aanvraag is geen goedkeuring namens % nodig', p_role USING ERRCODE='22023';
    END IF;
    IF p_fingerprint IS DISTINCT FROM c.fingerprint THEN
        RAISE EXCEPTION 'De aanvraag wijkt af van wat je hebt bekeken; bekijk haar opnieuw' USING ERRCODE='40001';
    END IF;
    IF c.requested_by=p_actor THEN RAISE EXCEPTION 'Een eigen aanvraag keur je niet zelf goed of af' USING ERRCODE='42501'; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND decided_by=p_actor) THEN
        RAISE EXCEPTION 'Iedere goedkeuring komt van een andere persoon' USING ERRCODE='42501';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND approval_role=p_role) THEN
        RAISE EXCEPTION 'Namens % is al beslist', p_role USING ERRCODE='55000';
    END IF;
    RETURN c;
END $$;

-- Goedkeuren; na de laatste vereiste goedkeuring hercontrole en activering in dezelfde transactie.
CREATE FUNCTION control_recipe_change_approve_confirmed(p_change uuid,p_role text,p_fingerprint text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text; why text; rev uuid; missing text[];
BEGIN
    actor:=execution_transaction_actor();
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by) VALUES (c.id,p_role,'approved',c.fingerprint,actor);
    missing:=ARRAY(SELECT r FROM unnest(c.required_approvals) r WHERE NOT EXISTS
        (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND a.approval_role=r AND a.decision='approved') ORDER BY r);
    IF cardinality(missing)>0 THEN RETURN jsonb_build_object('status','approved','missing',to_jsonb(missing)); END IF;
    why:=control_recipe_change_recheck(c.id);
    IF why IS NOT NULL THEN
        UPDATE control_recipe_change SET status='expired',closed_by=actor,closed_at=clock_timestamp(),closed_reason=why WHERE id=c.id;
        RETURN jsonb_build_object('status','expired','reason',why);
    END IF;
    rev:=control_recipe_change_apply(c.id,actor);
    UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=c.id;
    RETURN jsonb_build_object('status','activated','revision',(SELECT revision FROM control_recipe_revision WHERE id=rev));
END $$;

CREATE FUNCTION control_recipe_change_reject_confirmed(p_change uuid,p_role text,p_fingerprint text,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Afwijzen vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by,reason) VALUES (c.id,p_role,'rejected',c.fingerprint,actor,btrim(p_reason));
    UPDATE control_recipe_change SET status='rejected',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','rejected');
END $$;

-- Intrekken door de aanvrager zelf, met reden.
CREATE FUNCTION control_recipe_change_withdraw(p_change uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Intrekken vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF NOT FOUND OR c.requested_by IS DISTINCT FROM actor OR NOT control_recipe_change_permits(actor,'control_recipe.change.request',c.job_order_id) THEN
        RAISE EXCEPTION 'Alleen de aanvrager trekt een aanvraag in' USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    UPDATE control_recipe_change SET status='withdrawn',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','withdrawn');
END $$;

-- Leesbare weergave van een aanvraag met goedkeuringen en wat de lezer zelf mag doen.
CREATE FUNCTION control_recipe_change_json(p_change uuid,p_actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',c.id,'batchnummer',b.batchnummer,'batch_id',c.batch_id,'job_order_code',j.code,
        'control_recipe_code',cr.code,'base_revision',r.revision,'recipe_version_id',c.recipe_version_id,'mbr_revision',v.revision,
        'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,'limit_category',c.limit_category,
        'element_code',c.element_code,'processtap_code',c.processtap_code,'unit',c.unit,'old_value',c.old_value,'new_value',c.new_value,
        'reason',c.reason,'required_approvals',to_jsonb(c.required_approvals),'fingerprint',c.fingerprint,'supersedes_id',c.supersedes_id,
        'requested_by',g.gebruikersnaam,'requested_at',c.requested_at,'status',c.status,'closed_by',z.gebruikersnaam,'closed_at',c.closed_at,
        'closed_reason',c.closed_reason,'own',c.requested_by=p_actor,
        'result_revision',(SELECT revision FROM control_recipe_revision WHERE change_id=c.id),
        'decisions',coalesce((SELECT jsonb_agg(jsonb_build_object('role',a.approval_role,'decision',a.decision,'by',u.gebruikersnaam,
              'at',a.decided_at,'reason',a.reason) ORDER BY a.decided_at) FROM control_recipe_change_approval a JOIN gebruiker u ON u.id=a.decided_by
              WHERE a.change_id=c.id),'[]'::jsonb),
        'can_decide',to_jsonb(ARRAY(SELECT x FROM unnest(c.required_approvals) x
              WHERE c.status='requested' AND c.requested_by<>p_actor
                AND control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||x,c.job_order_id)
                AND NOT EXISTS (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND (a.approval_role=x OR a.decided_by=p_actor))
              ORDER BY x)))
      FROM control_recipe_change c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe cr ON cr.id=c.control_recipe_id JOIN control_recipe_revision r ON r.id=c.base_revision_id
      JOIN master_recipe_version v ON v.id=c.recipe_version_id JOIN gebruiker g ON g.id=c.requested_by
      LEFT JOIN gebruiker z ON z.id=c.closed_by WHERE c.id=p_change
$$;

CREATE FUNCTION control_recipe_change_reader(p_actor uuid,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT control_recipe_change_permits(p_actor,'control_recipe.change.request',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.engineering',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.quality',p_job)
$$;

-- Aanvragen binnen de eigen scope (aanvragers en beoordelaars).
CREATE FUNCTION control_recipe_change_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_change_json(c.id,actor) ORDER BY c.requested_at DESC,c.id)
      FROM control_recipe_change c WHERE (NOT coalesce(p_open_only,true) OR c.status='requested')
       AND control_recipe_change_reader(actor,c.job_order_id)),'[]'::jsonb);
END $$;

-- Gestarte batches met Control Recipe waarvoor de lezer een wijziging mag aanvragen.
CREATE FUNCTION control_recipe_change_batches() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'job_order_code',j.code,
        'product_code',p.code,'control_recipe_code',cr.code,'current_revision',(SELECT revision FROM control_recipe_revision WHERE id=control_recipe_current_revision(b.id)),
        'open_change_id',(SELECT id FROM control_recipe_change x WHERE x.control_recipe_id=cr.id AND x.status='requested')) ORDER BY b.batchnummer)
      FROM control_recipe cr JOIN job_order j ON j.id=cr.job_order_id JOIN batch b ON b.id=cr.batch_id JOIN product p ON p.id=b.product_id
     WHERE j.status='in_execution' AND control_recipe_change_permits(actor,'control_recipe.change.request',j.id)),'[]'::jsonb);
END $$;

-- Actuele revisie van een gestarte batch met per onderdeel klasse en of het nog wijzigbaar is.
CREATE FUNCTION control_recipe_change_context(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cr control_recipe%ROWTYPE; rev control_recipe_revision%ROWTYPE; items jsonb:='[]'; x record; t jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF cr.id IS NULL OR NOT control_recipe_change_reader(actor,cr.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor wijzigingen van deze Control Recipe' USING ERRCODE='42501';
    END IF;
    SELECT * INTO rev FROM control_recipe_revision WHERE id=control_recipe_current_revision(p_batch);
    FOR x IN SELECT 'parameter_limit' AS kind,p.code,l.category,p.name AS label FROM control_recipe_parameter p
               JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id WHERE p.revision_id=rev.id
             UNION ALL SELECT k,m.code,NULL,m.code FROM control_recipe_material m CROSS JOIN (VALUES ('material_quantity'),('material_substitution')) v(k)
               WHERE m.revision_id=rev.id ORDER BY 1,2,3 LOOP
        t:=control_recipe_change_target(rev.id,x.kind,x.code,x.category);
        items:=items||jsonb_build_object('item_kind',x.kind,'item_code',x.code,'limit_category',x.category,'label',x.label,'change_class',(t->>'class')::integer,
            'required_approvals',t->'approvals','unit',t->>'unit','old_value',t->'old','element_code',t->>'element_code','processtap_code',t->>'processtap_code',
            'executed',control_recipe_change_executed(p_batch,t),
            'candidates',CASE WHEN x.kind='material_substitution' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'code',d.code,
                'revision',v.revision,'name',v.name) ORDER BY d.code,v.revision) FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id
                WHERE v.measurement_unit_id IS NOT DISTINCT FROM (t->>'material_unit_id')::uuid AND v.unit IS NOT DISTINCT FROM t->>'material_unit'
                  AND v.id IS DISTINCT FROM (t->'old'->>'material_version_id')::uuid),'[]'::jsonb) END);
    END LOOP;
    RETURN jsonb_build_object('batch_id',p_batch,'control_recipe_code',cr.code,'revision',rev.revision,'baseline',rev.baseline,
        'in_execution',(SELECT status='in_execution' FROM job_order WHERE id=cr.job_order_id),
        'open_change_id',(SELECT id FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested'),'items',items);
END $$;

REVOKE ALL ON FUNCTION control_recipe_change_guard(),control_recipe_change_permits(uuid,text,uuid),control_recipe_change_target(uuid,text,text,text),
    control_recipe_change_executed(uuid,jsonb),control_recipe_change_new_value(text,jsonb,jsonb),control_recipe_change_apply(uuid,uuid),
    control_recipe_change_recheck(uuid),control_recipe_change_request_confirmed(uuid,uuid,text,text,text,integer,jsonb,text,uuid,text),
    control_recipe_change_decision_lock(uuid,text,text,uuid),control_recipe_change_approve_confirmed(uuid,text,text,text),
    control_recipe_change_reject_confirmed(uuid,text,text,text,text),control_recipe_change_withdraw(uuid,text),
    control_recipe_change_json(uuid,uuid),control_recipe_change_reader(uuid,uuid),control_recipe_change_list(boolean),
    control_recipe_change_batches(),control_recipe_change_context(uuid) FROM PUBLIC;

-- Leesprojectie planning: revisies tonen ook de wijzigingsaanvraag waaruit ze ontstonden.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_read(p_job uuid) RETURNS jsonb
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
          'change',(SELECT jsonb_build_object('id',c.id,'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,
                 'limit_category',c.limit_category,'old_value',c.old_value,'new_value',c.new_value,'unit',c.unit,'reason',c.reason)
                 FROM control_recipe_change c WHERE c.id=r.change_id),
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
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code,
                 'material_version_id',m.material_version_id) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION control_recipe_read(uuid) FROM PUBLIC;
