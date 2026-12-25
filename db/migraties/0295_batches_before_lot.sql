-- D188: een batch hoort bij een productieorder; het lot mag later komen en mag wisselen tot het gevormd is.
-- Bestaande batches krijgen de order en het gebied van hun lot. Geen wijziging aan plan, uitgifte of historie.
SET search_path=fabriek,public;

ALTER TABLE job_order DISABLE TRIGGER USER;
ALTER TABLE job_order ADD COLUMN production_order_id uuid, ADD COLUMN hierarchy_id uuid, ADD COLUMN hierarchy_level text;
UPDATE job_order j SET production_order_id=w.production_order_id,hierarchy_id=w.hierarchy_id,hierarchy_level=w.hierarchy_level
  FROM work_request w WHERE w.id=j.work_request_id;
ALTER TABLE job_order ENABLE TRIGGER USER;
ALTER TABLE job_order ALTER COLUMN production_order_id SET NOT NULL, ALTER COLUMN hierarchy_id SET NOT NULL, ALTER COLUMN hierarchy_level SET NOT NULL,
    ALTER COLUMN work_request_id DROP NOT NULL,
    ADD CONSTRAINT job_order_production_order_id_fkey FOREIGN KEY (production_order_id) REFERENCES production_order(id),
    ADD CONSTRAINT job_order_hierarchy_fkey FOREIGN KEY (hierarchy_id,hierarchy_level) REFERENCES equipment_hierarchy(id,level),
    ADD CONSTRAINT job_order_hierarchy_level_check CHECK (hierarchy_level IN ('area','cell'));
CREATE INDEX job_order_order_idx ON job_order(production_order_id);
COMMENT ON COLUMN job_order.work_request_id IS 'D188: het lot waarvoor de batch is ingedeeld; leeg zolang dat nog niet bekend is.';

-- Elke latere indeling: wie, wanneer, waarheen en waarom. De eerste keuze bij het plannen staat bij de batch zelf.
CREATE TABLE job_order_lot_assignment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    assignment_no integer NOT NULL CHECK (assignment_no > 0),
    from_work_request_id uuid REFERENCES work_request(id),
    to_work_request_id uuid REFERENCES work_request(id),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    assigned_by uuid NOT NULL REFERENCES gebruiker(id),
    assigned_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(assigned_at)),
    UNIQUE (job_order_id, assignment_no),
    CHECK (from_work_request_id IS DISTINCT FROM to_work_request_id),
    CHECK (from_work_request_id IS NULL OR reason IS NOT NULL)
);
COMMENT ON TABLE job_order_lot_assignment IS 'D188: onveranderlijke historie van het indelen van batches in lots.';
CREATE INDEX job_order_lot_assignment_from_idx ON job_order_lot_assignment(from_work_request_id);
CREATE INDEX job_order_lot_assignment_to_idx ON job_order_lot_assignment(to_work_request_id);
CREATE TRIGGER job_order_lot_assignment_immutable BEFORE UPDATE OR DELETE ON job_order_lot_assignment
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
CREATE TRIGGER job_order_lot_assignment_audit AFTER INSERT ON job_order_lot_assignment FOR EACH ROW EXECUTE FUNCTION log_config();

-- Geen wissel van lot zonder regel in de historie.
CREATE FUNCTION job_order_lot_assignment_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_lot uuid; last_lot uuid;
BEGIN
    SELECT work_request_id INTO current_lot FROM job_order WHERE id=NEW.id;
    SELECT to_work_request_id INTO last_lot FROM job_order_lot_assignment WHERE job_order_id=NEW.id ORDER BY assignment_no DESC LIMIT 1;
    IF NOT FOUND OR last_lot IS DISTINCT FROM current_lot THEN
        RAISE EXCEPTION 'Batch % wisselt van lot zonder historie', NEW.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER job_order_lot_assignment_required AFTER UPDATE ON job_order DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW WHEN (OLD.work_request_id IS DISTINCT FROM NEW.work_request_id) EXECUTE FUNCTION job_order_lot_assignment_required();

INSERT INTO authorization_permission(code,domain) VALUES ('planning.lot.assign','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('production_planner','planning.lot.assign'),('shift_supervisor','planning.lot.assign');

-- Past deze batch in dit lot: zelfde product en geen recepten die samen zijn uitgesloten.
CREATE FUNCTION job_order_lot_match(p_job uuid,p_request uuid,p_order uuid,p_version uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF (SELECT product_id FROM production_order WHERE id=p_order) IS DISTINCT FROM
       (SELECT o.product_id FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request) THEN
        RAISE EXCEPTION 'Alle batches in een lot zijn van hetzelfde product' USING ERRCODE='23514';
    END IF;
    IF EXISTS (
        SELECT 1 FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
          JOIN recipe_compatibility_rule c ON (c.recipe_version_id=r.recipe_version_id AND c.other_recipe_version_id=p_version)
                                           OR (c.other_recipe_version_id=r.recipe_version_id AND c.recipe_version_id=p_version)
         WHERE j.work_request_id=p_request AND j.status<>'cancelled' AND j.id<>p_job) THEN
        RAISE EXCEPTION 'Receptrevisies zijn expliciet incompatibel binnen één lot' USING ERRCODE='23514';
    END IF;
END $$;

CREATE OR REPLACE FUNCTION job_order_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
        -- D121: materiële wijziging van vrijgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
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
        IF wr.status <> 'planned' THEN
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
END $$;

-- Batch plannen bij een order. Het lot is een keuze; zonder gebied volgt het gebied van het lot.
CREATE FUNCTION planning_order_job_create(p_order uuid,p_hierarchy uuid,p_request uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; o production_order%ROWTYPE; w work_request%ROWTYPE; area uuid; target job_order%ROWTYPE;
BEGIN
    PERFORM 1 FROM production_order WHERE id=p_order OR id=(SELECT production_order_id FROM work_request WHERE id=p_request) ORDER BY id FOR UPDATE;
    SELECT * INTO o FROM production_order WHERE id=p_order;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    IF p_request IS NOT NULL THEN w:=planning_request_lock(p_request,NULL); END IF;
    area:=coalesce(p_hierarchy,w.hierarchy_id);
    IF area IS NULL THEN RAISE EXCEPTION 'Kies een gebied voor deze batch' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM equipment_hierarchy WHERE id=area AND level IN ('area','cell')) THEN
        RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503';
    END IF;
    actor:=planning_actor('planning.order.manage',area,o.product_id);
    INSERT INTO job_order(production_order_id,hierarchy_id,work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by)
    VALUES (p_order,area,p_request,p_release,p_quantity,p_unit,p_start,p_end,p_sequence,actor) RETURNING * INTO target;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

-- Mag deze persoon de batch indelen in dit lot. Zowel het gebied van de batch als dat van het lot telt.
CREATE FUNCTION job_order_lot_permits(p_actor uuid,p_job uuid,p_request uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,'planning.lot.assign',planning_area_code(j.hierarchy_id),o.product_id,NULL)
        AND (p_request IS NULL OR authorization_permits(p_actor,'planning.lot.assign',planning_area_code(w.hierarchy_id),o.product_id,NULL))
      FROM job_order j JOIN production_order o ON o.id=j.production_order_id LEFT JOIN work_request w ON w.id=p_request WHERE j.id=p_job),false)
$$;

-- Open lots waar deze batch in kan, over productieorders heen.
CREATE FUNCTION planning_job_lot_options(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    RETURN jsonb_build_object('current_work_request_id',j.work_request_id,
        'lots',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'production_order_code',o.code,'hierarchy_code',h.code,
                'nominal_batch_count',w.nominal_batch_count,
                'batch_count',(SELECT count(*) FROM job_order x WHERE x.work_request_id=w.id AND x.status<>'cancelled')) ORDER BY w.code)
            FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
           WHERE w.status='planned' AND o.product_id=product AND w.id IS DISTINCT FROM j.work_request_id
             AND job_order_lot_permits(actor,p_job,w.id)),'[]'::jsonb));
END $$;

-- Indelen, wisselen of uit een lot halen. p_expected_request is het lot dat het scherm toonde.
CREATE FUNCTION job_order_assign_lot(p_job uuid,p_expected_request uuid,p_request uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; no integer; seq integer; code text;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF p_request IS NOT NULL AND NOT EXISTS (SELECT 1 FROM work_request WHERE id=p_request) THEN
        RAISE EXCEPTION 'Onbekend lot' USING ERRCODE='23503';
    END IF;
    -- Zelfde slotvolgorde als plannen, uitgeven en lotvorming: orders, lots, batch, job order.
    PERFORM 1 FROM production_order WHERE id=j.production_order_id
        OR id IN (SELECT production_order_id FROM work_request WHERE id IN (j.work_request_id,p_request)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (j.work_request_id,p_request) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF NOT job_order_lot_permits(actor,p_job,p_request) OR NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    IF j.work_request_id IS DISTINCT FROM p_expected_request THEN
        RAISE EXCEPTION 'De batch is intussen anders ingedeeld' USING ERRCODE='40001';
    END IF;
    IF p_request IS NOT DISTINCT FROM j.work_request_id THEN
        RAISE EXCEPTION 'De batch is al zo ingedeeld' USING ERRCODE='22023';
    END IF;
    IF j.work_request_id IS NOT NULL AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Een ingedeelde batch wisselen vereist een reden' USING ERRCODE='23514';
    END IF;
    seq:=j.sequence;
    IF EXISTS (SELECT 1 FROM job_order x WHERE x.work_request_id=p_request AND x.sequence=seq AND x.status<>'cancelled') THEN
        SELECT max(x.sequence)+1 INTO seq FROM job_order x WHERE x.work_request_id=p_request AND x.status<>'cancelled';
    END IF;
    SELECT coalesce(max(assignment_no),0)+1 INTO no FROM job_order_lot_assignment WHERE job_order_id=p_job;
    PERFORM set_config('fabriek.job_lot_assignment','on',true);
    UPDATE job_order SET work_request_id=p_request,sequence=seq WHERE id=p_job;
    PERFORM set_config('fabriek.job_lot_assignment','',true);
    INSERT INTO job_order_lot_assignment(job_order_id,assignment_no,from_work_request_id,to_work_request_id,reason,assigned_by)
    VALUES (p_job,no,j.work_request_id,p_request,nullif(btrim(p_reason),''),actor);
    SELECT w.code INTO code FROM work_request w WHERE w.id=p_request;
    RETURN jsonb_build_object('work_request_id',p_request,'work_request_code',code);
END $$;

-- Voor de lotstap: voltooide batches die nog in geen lot zijn ingedeeld, zodat ze niet uit beeld raken.
CREATE FUNCTION unassigned_lot_batches() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',b.batchnummer,'product',p.code,'production_order_code',o.code) ORDER BY b.batchnummer)
      FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN production_order o ON o.id=j.production_order_id JOIN product p ON p.id=o.product_id
     WHERE j.work_request_id IS NULL AND j.status='completed' AND b.status='in_productie' AND b.lot_id IS NULL
       AND authorization_permits(actor,'execution.lot.create',planning_area_code(j.hierarchy_id),o.product_id,NULL)),'[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION planning_job_lock(p_id uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; req uuid; ord uuid; product uuid;
BEGIN
    SELECT work_request_id,production_order_id INTO req,ord FROM job_order WHERE id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    -- D188: order en gebied van de batch zelf; het lot, als dat er is, wordt mee vergrendeld.
    PERFORM 1 FROM production_order WHERE id=ord OR id=(SELECT production_order_id FROM work_request WHERE id=req) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=req FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_id FOR UPDATE;
    SELECT product_id INTO product FROM production_order WHERE id=ord;
    PERFORM planning_actor('planning.order.manage',j.hierarchy_id,product);
    IF j.change_no IS DISTINCT FROM p_expected OR j.work_request_id IS DISTINCT FROM req THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN j;
END $$;

CREATE OR REPLACE FUNCTION planning_job_warnings(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; product uuid;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    PERFORM planning_actor('planning.read',j.hierarchy_id,product);
    RETURN jsonb_build_object('job_order_id',p_job,'warnings',to_jsonb(planning_resource_findings(p_job,false)));
END $$;

CREATE OR REPLACE FUNCTION planning_job_detail(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid; ctx record;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    IF NOT planning_can_read(actor,j.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    RETURN jsonb_build_object('job',planning_job_json(p_job),
        'lot_history',coalesce((SELECT jsonb_agg(jsonb_build_object('from_code',f.code,'to_code',t.code,'reason',a.reason,'assigned_at',a.assigned_at,
                'assigned_by_name',g.gebruikersnaam) ORDER BY a.assignment_no)
            FROM job_order_lot_assignment a JOIN gebruiker g ON g.id=a.assigned_by LEFT JOIN work_request f ON f.id=a.from_work_request_id
            LEFT JOIN work_request t ON t.id=a.to_work_request_id WHERE a.job_order_id=j.id),'[]'),
        'warnings',to_jsonb(planning_resource_findings(p_job,false)),
        'equipment_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'description',q.description,
                'equipment_class_id',q.equipment_class_id,'required_count',q.required_count,'minimum_capacity',q.minimum_capacity::text,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'equipment_id',p.equipment_id,'equipment_code',e.code))
                    FROM job_order_equipment_plan p JOIN equipment e ON e.id=p.equipment_id
                   WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                   WHERE planning_equipment_in_area(e.id,j.hierarchy_id)),'[]')) ORDER BY q.code)
            FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
        'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'qualification_code',q.qualification_code,
                'qualification_description',q.qualification_description,'required_count',q.required_count,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'user_name',g.gebruikersnaam))
                    FROM job_order_personnel_plan p LEFT JOIN gebruiker g ON g.id=p.user_id
                   WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.gebruikersnaam) ORDER BY g.gebruikersnaam)
                    FROM gebruiker g WHERE planning_qualified(g.id,q.qualification_code,j.planned_start)),'[]')) ORDER BY q.code)
            FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id)),'[]'),
        'history',coalesce((SELECT jsonb_agg(jsonb_build_object('change_no',h.change_no,'from_status',h.from_status,'to_status',h.to_status,
                'changed_at',h.changed_at,'changed_by',h.changed_by,'changed_by_name',g.gebruikersnaam,'reason',h.reason) ORDER BY h.change_no)
            FROM job_order_status_history h JOIN gebruiker g ON g.id=h.changed_by WHERE h.job_order_id=j.id),'[]'),
        'dispatches',coalesce((SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'request_id',d.request_id,'released_at',d.released_at,
                'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until,
                'revoked_at',x.revoked_at,'revoked_by_name',gx.gebruikersnaam,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
            FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
            LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id LEFT JOIN gebruiker gx ON gx.id=x.revoked_by
           WHERE d.job_order_id=j.id),'[]'),
        'responses',CASE WHEN j.batch_id IS NULL THEN '[]'::jsonb ELSE (SELECT jsonb_build_array(jsonb_build_object(
                'batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'started_at',b.gestart_op,'lot_id',b.lot_id))
            FROM batch b WHERE b.id=j.batch_id) END);
END $$;

CREATE OR REPLACE FUNCTION planning_job_json(p_job uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'batch_status',b.status,'work_request_id',j.work_request_id,'work_request_code',w.code,'work_request_status',w.status,
        'production_order_id',j.production_order_id,'production_order_code',o.code,'hierarchy_id',j.hierarchy_id,'hierarchy_code',h.code,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id),
        -- D186: later gepland, uitgegeven en nog niet gestart: naar voren te halen; en het laatste besluit daarover.
        'can_advance',j.status='dispatched' AND b.status='gepland' AND b.geplande_dag>current_date,
        'advance',(SELECT jsonb_build_object('advanced_at',a.advanced_at,'advanced_by_name',ga.gebruikersnaam,'reason',a.reason,'valid_until',a.valid_until,'shift_name',a.shift_name)
                    FROM job_order_advance a JOIN gebruiker ga ON ga.id=a.advanced_by WHERE a.dispatch_id=(job_order_active_dispatch(j.id)).id
                   ORDER BY a.advanced_at DESC LIMIT 1))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
      JOIN production_order o ON o.id=j.production_order_id JOIN equipment_hierarchy h ON h.id=j.hierarchy_id
      LEFT JOIN work_request w ON w.id=j.work_request_id
     WHERE j.id=p_job
$$;

CREATE OR REPLACE FUNCTION planning_overview(p_include_closed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            -- D188: batches van deze order die (nog) geen lot hebben of in een lot van een andere order zitten.
            'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code)
                FROM job_order j LEFT JOIN work_request w ON w.id=j.work_request_id
               WHERE j.production_order_id=o.id AND w.production_order_id IS DISTINCT FROM o.id
                 AND planning_can_read(actor,j.hierarchy_id,o.product_id)),'[]'),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released') OR EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
                 WHERE j.production_order_id=o.id AND j.work_request_id IS NULL AND j.status='completed' AND b.lot_id IS NULL AND b.status<>'afgekeurd'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id))
                OR EXISTS (SELECT 1 FROM job_order j WHERE j.production_order_id=o.id AND planning_can_read(actor,j.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $$;

CREATE OR REPLACE FUNCTION production_order_open_work_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM job_order j
         WHERE j.production_order_id = NEW.id AND j.status NOT IN ('completed','cancelled')) THEN
        RAISE EXCEPTION 'Order heeft nog open job orders; annuleer of rond die eerst af' USING ERRCODE='55000';
    END IF;
    -- D188: een open lot van deze order kan batches van een andere order bevatten.
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id = w.id
         WHERE w.production_order_id = NEW.id AND w.status = 'planned' AND j.production_order_id <> NEW.id AND j.status <> 'cancelled') THEN
        RAISE EXCEPTION 'Een open lot van deze order bevat batches van een andere order; deel die eerst anders in' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid, p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; j job_order%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(j.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    RETURN work_release_findings(p_job);
END $$;

CREATE OR REPLACE FUNCTION work_release_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF j.work_request_id IS NOT NULL AND w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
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
END $$;

CREATE OR REPLACE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[]; area text; product uuid; may_release boolean;
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN production_order o ON o.id=j.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(j.hierarchy_id),o.product_id,NULL)
                       OR authorization_permits(actor,'dispatch.preview',planning_area_code(j.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om de werkvrijgave te controleren; vrijgeven doet de ploegleider' USING ERRCODE='42501';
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
END $$;

CREATE OR REPLACE FUNCTION fabriek.work_release_confirmed(p_request uuid, p_jobs uuid[], p_expected uuid[], p_rush boolean, p_reason text, p_valid_until timestamp with time zone, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; prev work_release_request%ROWTYPE; jid uuid; b text[]; ok uuid[]:='{}';
    j job_order%ROWTYPE; o production_order%ROWTYPE; bid uuid; num text; n integer; did uuid; dno integer;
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
    PERFORM 1 FROM production_order WHERE id IN (SELECT j2.production_order_id FROM job_order j2 WHERE j2.id=ANY(p_jobs)
        UNION SELECT w2.production_order_id FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (SELECT work_request_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    -- Ook bij hervrijgave komt de bestaande batch vóór de job order.
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j2 ON j2.id=x JOIN production_order o2 ON o2.id=j2.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(j2.hierarchy_id),o2.product_id,NULL)) THEN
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
        SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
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

CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_lock(p_job uuid, p_expected integer)
 RETURNS fabriek.job_order
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    -- Work request en productieorder beschermen de batchkoppeling bij werkvrijgave.
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.revoke',planning_area_code(j.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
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

CREATE OR REPLACE FUNCTION work_advance_confirmed(p_request uuid,p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; j job_order%ROWTYPE; product uuid; prev job_order_advance%ROWTYPE; shift record; f text[]; nr text; result job_order_advance%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL THEN RAISE EXCEPTION 'Verzoek-ID vereist' USING ERRCODE='22023'; END IF;
    -- Zelfde slotvolgorde als de werkuitgifte: order, work request, batch, job order.
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.release',planning_area_code(j.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Werk naar voren halen doet de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM job_order_advance WHERE id=p_request;
    IF FOUND THEN
        IF prev.advanced_by<>actor OR prev.job_order_id<>p_job THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander besluit' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','valid_until',prev.valid_until,'shift_name',prev.shift_name);
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'De batch is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Naar voren halen vereist een reden' USING ERRCODE='23514'; END IF;
    SELECT naam,eind_op INTO shift FROM ploeg_van(clock_timestamp());
    IF NOT FOUND THEN RAISE EXCEPTION 'Er loopt nu geen dienst; werk naar voren halen kan alleen binnen een dienst' USING ERRCODE='55000'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    f:=work_advance_findings(p_job);
    IF cardinality(f)>0 THEN RETURN jsonb_build_object('status','blocked','blockers',to_jsonb(f)); END IF;
    INSERT INTO job_order_advance(id,job_order_id,dispatch_id,planned_start,shift_name,advanced_by,valid_until,reason)
    VALUES (p_request,p_job,(job_order_active_dispatch(p_job)).id,j.planned_start,shift.naam,actor,shift.eind_op,btrim(p_reason)) RETURNING * INTO result;
    SELECT batchnummer INTO nr FROM batch WHERE id=j.batch_id;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,product_id,voor_rollen,bron_id)
    VALUES ('vervroegd','info',format('%s naar voren gehaald door %s (gepland %s): %s',nr,(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
            to_char(j.planned_start AT TIME ZONE fabriekstijdzone(),'DD-MM HH24:MI'),btrim(p_reason)),nr,product,ARRAY['planner','productiemanager'],result.id);
    RETURN jsonb_build_object('status','advanced','valid_until',result.valid_until,'shift_name',result.shift_name,'batchnummer',nr);
END $$;

CREATE OR REPLACE FUNCTION job_order_equipment_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_equipment_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Middelplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Middelen van vrijgegeven werk wijzigen alleen na intrekking' USING ERRCODE='55000';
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
END $$;

CREATE OR REPLACE FUNCTION control_recipe_change_permits(p_actor uuid,p_permission text,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,planning_area_code(j.hierarchy_id),o.product_id,NULL)
      FROM job_order j JOIN production_order o ON o.id=j.production_order_id
     WHERE j.id=p_job),false)
$$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,j.hierarchy_id,product) THEN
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
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,'execution_level',s.execution_level)
                 ORDER BY recipe_element_order_key(s.procedural_element_id),s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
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

CREATE OR REPLACE FUNCTION control_recipe_calculations_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; w job_order%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO w FROM job_order WHERE id=p_job;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF w.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object('preview',CASE WHEN (SELECT status FROM job_order WHERE id=p_job) IN ('planned') AND EXISTS (
            SELECT 1 FROM recipe_scaling_rule s JOIN recipe_release rr ON rr.recipe_version_id=s.recipe_version_id JOIN job_order j ON j.recipe_release_id=rr.id WHERE j.id=p_job)
          THEN control_recipe_rule_results(p_job,(SELECT planned_quantity FROM job_order WHERE id=p_job)) END,
        'calculations',coalesce((SELECT jsonb_agg(jsonb_build_object('revision',r.revision,'rule_code',c.rule_code,'target_kind',c.target_kind,'target_code',c.target_code,
            'inputs',c.inputs,'si_result',c.si_result,'unrounded',c.unrounded,'result',c.result,'output_unit',c.output_unit,'rounding',c.rounding) ORDER BY r.revision,c.rule_code,c.target_code)
          FROM control_recipe cr JOIN control_recipe_revision r ON r.control_recipe_id=cr.id JOIN control_recipe_calculation c ON c.revision_id=r.id
         WHERE cr.job_order_id=p_job),'[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION genealogy_candidate_scope(actor uuid,seeds jsonb,product_key uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp SET jit=off AS $$
 WITH RECURSIVE nodes(kind,key) AS (
   SELECT CASE WHEN x->>'key' IS NULL OR (x->>'key')::uuid='00000000-0000-0000-0000-000000000000' THEN 'missing' ELSE x->>'kind' END,
     coalesce((x->>'key')::uuid,'00000000-0000-0000-0000-000000000000') FROM jsonb_array_elements(seeds) x
   UNION
   SELECT CASE WHEN edge.key='00000000-0000-0000-0000-000000000000' THEN 'missing' ELSE edge.kind END,edge.key
   FROM nodes n CROSS JOIN LATERAL (
     -- Executions, inspections and rework on both endpoints.
     SELECT 'reg',r.id FROM stapregistratie r WHERE (n.kind='batch' AND r.batch_id=n.key) OR (n.kind='lot' AND r.lot_id=n.key)
     UNION ALL SELECT 'order',h.id FROM herbewerking h WHERE (n.kind='batch' AND h.batch_id=n.key)
        OR (n.kind='lot' AND h.lot_id=n.key) OR (n.kind='reg' AND h.stapregistratie_id=n.key)
     UNION ALL SELECT 'order',k.herbewerking_id FROM keuring k WHERE n.kind='reg' AND k.stapregistratie_id=n.key
     UNION ALL SELECT 'reg',k.stapregistratie_id FROM keuring k WHERE n.kind='order' AND k.herbewerking_id=n.key
     UNION ALL SELECT 'reg',h.stapregistratie_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT v.kind,v.key FROM rework_order_application x CROSS JOIN LATERAL (VALUES
        ('reg',x.source_registration_id),('crstep',x.requested_snapshot_id)) v(kind,key) WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'order',x.order_id FROM rework_order_application x WHERE n.kind='reg' AND x.source_registration_id=n.key
     UNION ALL SELECT v.kind,v.key FROM stapregistratie r CROSS JOIN LATERAL (VALUES
        ('batch',r.batch_id),('lot',r.lot_id),('crstep',r.control_recipe_step_id),('occurrence',r.procedural_element_id)) v(kind,key)
        WHERE n.kind='reg' AND r.id=n.key
     -- Historical execution link of a registration (0203): link revision and executed steps.
     UNION ALL SELECT 'revision',l.revision_id FROM control_recipe_execution_link l WHERE n.kind='reg' AND l.stapregistratie_id=n.key
     UNION ALL SELECT 'crstep',e.control_recipe_step_id FROM control_recipe_execution_link l
        JOIN control_recipe_execution_step e ON e.execution_link_id=l.id WHERE n.kind='reg' AND l.stapregistratie_id=n.key
     UNION ALL SELECT v.kind,v.key FROM herbewerking h CROSS JOIN LATERAL (VALUES
        ('batch',h.batch_id),('lot',h.lot_id)) v(kind,key) WHERE n.kind='order' AND h.id=n.key
     -- Lot attempts are objects of their own: a dangling application id is a node that does not resolve.
     UNION ALL SELECT 'application',t.application_id FROM lot_contract_attempt t WHERE n.kind='reg' AND t.registration_id=n.key
     UNION ALL SELECT 'reg',t.registration_id FROM lot_contract_attempt t WHERE n.kind='application' AND t.application_id=n.key
     -- F02: an application references the snapshot of its lot, which is a node of its own.
     UNION ALL SELECT v.kind,v.key FROM lot_contract_application a CROSS JOIN LATERAL (VALUES
        ('lot',a.lot_id),('snapshot',a.lot_id),('binding',a.recipe_binding_id),('occurrence',a.recipe_occurrence_id),
        ('binding',coalesce((a.application->>'source_step_id')::uuid,'00000000-0000-0000-0000-000000000000')),
        ('occurrence',coalesce((a.application->>'occurrence_id')::uuid,'00000000-0000-0000-0000-000000000000'))) v(kind,key)
        WHERE n.kind='application' AND a.id=n.key
     UNION ALL SELECT 'lot',n.key WHERE n.kind='snapshot'
     -- Lot context: members, applications, parent, every claiming work request, snapshot columns and claims.
     UNION ALL SELECT 'batch',b.id FROM batch b WHERE n.kind='lot' AND b.lot_id=n.key
     UNION ALL SELECT 'application',a.id FROM lot_contract_application a WHERE n.kind='lot' AND a.lot_id=n.key
     UNION ALL SELECT 'request',f.work_request_id FROM lot_control_recipe f WHERE n.kind='lot' AND f.lot_id=n.key
     UNION ALL SELECT 'request',w.id FROM work_request w WHERE n.kind='lot' AND w.lot_id=n.key
     -- G-H3a-B4 N01: a lot whose formation regime requires the contract needs its snapshot, whatever else
     -- vanished: a durable activation of the parent or a claiming request (a planned activation without a
     -- formed lot is not reached here), or lot requirements in the norm version (same rule as the anchor).
     UNION ALL SELECT 'snapshot',l.id FROM lot l WHERE n.kind='lot' AND l.id=n.key AND (
        EXISTS (SELECT FROM work_request x JOIN work_request_lot_activation act ON act.work_request_id=x.id
          WHERE x.lot_id=l.id OR x.id IN (SELECT f.work_request_id FROM lot_control_recipe f WHERE f.lot_id=l.id))
        -- G-H3a-B5 R01: every release that can still be traced to the lot counts, so the requirement does not
        -- vanish with the parent or the activation: the norm of the parent, of every claiming request, and
        -- the release of every member's job.
        OR EXISTS (SELECT FROM recipe_release rr WHERE rr.id IN (
            SELECT x.norm_recipe_release_id FROM lot_control_recipe f JOIN work_request x ON x.id=f.work_request_id WHERE f.lot_id=l.id
            UNION SELECT x.norm_recipe_release_id FROM work_request x WHERE x.lot_id=l.id
            UNION SELECT j.recipe_release_id FROM batch b JOIN job_order j ON j.batch_id=b.id WHERE b.lot_id=l.id)
          AND (EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=rr.recipe_version_id)
            OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=rr.recipe_version_id)
            OR EXISTS (SELECT FROM recipe_lot_material_scale sc WHERE sc.recipe_version_id=rr.recipe_version_id))))
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL (SELECT s.evidence->'candidate' AS c) cand CROSS JOIN LATERAL (VALUES
        ('request',s.work_request_id),('release',s.original_release_id),('release',s.selected_release_id),
        ('version',s.recipe_version_id),('round',s.review_round_id),('binding',s.formation_binding_id),
        ('reg',s.formation_registration_id),
        ('request',(cand.c->>'request_id')::uuid),('release',(cand.c->>'original_release_id')::uuid),
        ('release',(cand.c->>'selected_release_id')::uuid),('version',(cand.c->>'recipe_version_id')::uuid),
        ('round',(cand.c->>'review_round_id')::uuid),('binding',(cand.c#>>'{formation,step_binding_id}')::uuid),
        ('occurrence',(cand.c#>>'{formation,occurrence_id}')::uuid),
        ('request',(cand.c#>>'{source_evidence,request_id}')::uuid),
        ('release',(cand.c#>>'{source_evidence,original_release_id}')::uuid),
        ('product',(cand.c#>>'{source_evidence,product_id}')::uuid),
        -- F01: a modern lot always has its parent formation record.
        ('request',(SELECT f.work_request_id FROM lot_control_recipe f WHERE f.lot_id=s.lot_id))) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- F01: the frozen job set of a modern lot is non-empty (the writer freezes at least one job); an empty or
     -- non-array set has lost its identities and the single null element below yields 'missing'. A count that
     -- differs from the composition is a contradiction the reader reports, not a lost identity.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}')='array'
          AND jsonb_array_length(s.evidence#>'{candidate,source_evidence,jobs}')>0
          THEN s.evidence#>'{candidate,source_evidence,jobs}' ELSE '[null]' END) j(item)
        CROSS JOIN LATERAL (VALUES ('job',(j.item->>'job_id')::uuid),('revision',(j.item->>'revision_id')::uuid),
          ('batch',(j.item->>'batch_id')::uuid),('release',(j.item->>'revision_release_id')::uuid),
          ('release',(j.item->>'job_release_id')::uuid),('version',(j.item->>'recipe_version_id')::uuid)) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- Frozen lot applications: non-empty, and every claimed position has its application row.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.evidence#>'{candidate,lot_applications}')='array'
          AND jsonb_array_length(s.evidence#>'{candidate,lot_applications}')>0
          THEN s.evidence#>'{candidate,lot_applications}' ELSE '[null]' END) WITH ORDINALITY a(item,pos)
        CROSS JOIN LATERAL (VALUES ('binding',(a.item->>'source_step_id')::uuid),('occurrence',(a.item->>'occurrence_id')::uuid),
          ('application',(SELECT x.id FROM lot_contract_application x WHERE x.lot_id=s.lot_id AND x.position=a.pos))) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- F03: frozen measurement sources of every limit (formation_limits and scale_evidence). A measured,
     -- summed limit needs one source per frozen job; fixed, count and deferred limits carry an empty array.
     -- G-H3a-B4 N02: every snapshot writer since 0228 freezes both arrays and, since 0247, a sources array
     -- per limit. No non-fictive older snapshot exists (no pilot, D97), so absent arrays are 'missing'.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL (SELECT lim.item FROM jsonb_array_elements(CASE
            WHEN jsonb_typeof(s.evidence#>'{candidate,formation_limits}')='array' THEN s.evidence#>'{candidate,formation_limits}'
            ELSE '[null]' END) lim(item)
          UNION ALL SELECT lim.item FROM jsonb_array_elements(CASE
            WHEN jsonb_typeof(s.evidence#>'{candidate,scale_evidence,limits}')='array' THEN s.evidence#>'{candidate,scale_evidence,limits}'
            ELSE '[null]' END) lim(item)) l
        -- G-H3a-B5 R02: every claimed source is traversed, also beyond the frozen job count (a resolvable
        -- extra source is a contradiction, not skipped); fewer sources than participants is 'missing'.
        CROSS JOIN LATERAL (SELECT x.item FROM jsonb_array_elements(CASE
              WHEN jsonb_typeof(l.item) IS DISTINCT FROM 'object' OR jsonb_typeof(l.item->'sources') IS DISTINCT FROM 'array' THEN '[null]'
              ELSE l.item->'sources' END) x(item)
          UNION ALL SELECT NULL::jsonb WHERE jsonb_typeof(l.item)='object' AND l.item->>'basis'='measured_mass'
            AND l.item->'deferred' IS DISTINCT FROM 'true'::jsonb
            AND (jsonb_typeof(l.item->'sources') IS DISTINCT FROM 'array' OR jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}') IS DISTINCT FROM 'array'
              OR jsonb_array_length(l.item->'sources')<jsonb_array_length(s.evidence#>'{candidate,source_evidence,jobs}')
              OR jsonb_array_length(l.item->'sources')=0)) src(item)
        CROSS JOIN LATERAL (VALUES ('batch',(src.item->>'batch_id')::uuid),('reg',(src.item->>'attempt_id')::uuid),
          ('value',(src.item->>'value_id')::uuid)) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     UNION ALL SELECT 'reg',x.stapregistratie_id FROM waarde x WHERE n.kind='value' AND x.id=n.key
     -- F01: frozen composition of every reached lot. Identities by number/code; an empty or non-array
     -- composition is 'missing'. Recipe keys: required for a modern lot, and never a present non-string.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_control_recipe f
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(f.composition)='array' AND jsonb_array_length(f.composition)>0
          THEN f.composition ELSE '[null]' END) e(item)
        CROSS JOIN LATERAL (VALUES
          ('batch',(SELECT b.id FROM batch b WHERE b.batchnummer=e.item->>'batchnummer')),
          ('job',(SELECT j.id FROM job_order j WHERE j.code=e.item->>'job_order_code')),
          ('cr',(SELECT c.id FROM control_recipe c WHERE c.code=e.item->>'control_recipe_code'))) v(kind,key)
        WHERE n.kind='lot' AND f.lot_id=n.key
     UNION ALL SELECT k.kind,coalesce(CASE WHEN jsonb_typeof(e.item->k.field)='string' THEN (e.item->>k.field)::uuid END,
          '00000000-0000-0000-0000-000000000000') FROM lot_control_recipe f
        CROSS JOIN LATERAL (SELECT EXISTS (SELECT FROM lot_contract_snapshot s WHERE s.lot_id=f.lot_id) AS modern) m
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(f.composition)='array' THEN f.composition ELSE '[]' END) e(item)
        CROSS JOIN LATERAL (VALUES ('release','recipe_release_id'),('revision','control_recipe_revision_id'),
          ('version','master_recipe_version_id')) k(kind,field)
        WHERE n.kind='lot' AND f.lot_id=n.key AND (m.modern OR e.item ? k.field)
     -- Work request: production order, lot, norm, durable activation and every job, cancelled included.
     UNION ALL SELECT v.kind,v.key FROM work_request w CROSS JOIN LATERAL (VALUES
        ('po',w.production_order_id),('lot',w.lot_id),('release',w.norm_recipe_release_id)) v(kind,key) WHERE n.kind='request' AND w.id=n.key
     UNION ALL SELECT v.kind,v.key FROM work_request_lot_activation act CROSS JOIN LATERAL (VALUES
        ('release',act.original_release_id),('release',act.selected_release_id)) v(kind,key)
        WHERE n.kind='request' AND act.work_request_id=n.key
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='request' AND j.work_request_id=n.key
     -- Batch, job order and control recipe in both directions, including the actual lot of a batch.
     UNION ALL SELECT 'lot',b.lot_id FROM batch b WHERE n.kind='batch' AND b.id=n.key
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='batch' AND j.batch_id=n.key
     UNION ALL SELECT 'cr',c.id FROM control_recipe c WHERE (n.kind='batch' AND c.batch_id=n.key) OR (n.kind='job' AND c.job_order_id=n.key)
     -- F05: dispatch assigns the batch (planned -> dispatched); from then on it is required.
     UNION ALL SELECT v.kind,v.key FROM job_order j CROSS JOIN LATERAL (VALUES
        ('batch',CASE WHEN j.batch_id IS NULL AND j.status IN ('dispatched','in_execution','completed')
           THEN '00000000-0000-0000-0000-000000000000'::uuid ELSE j.batch_id END),
        ('request',j.work_request_id),('po',j.production_order_id),('release',j.recipe_release_id)) v(kind,key) WHERE n.kind='job' AND j.id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe c CROSS JOIN LATERAL (VALUES
        ('batch',c.batch_id),('job',c.job_order_id)) v(kind,key) WHERE n.kind='cr' AND c.id=n.key
     UNION ALL SELECT 'revision',rv.id FROM control_recipe_revision rv WHERE n.kind='cr' AND rv.control_recipe_id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe_revision rv CROSS JOIN LATERAL (VALUES
        ('cr',rv.control_recipe_id),('release',rv.recipe_release_id),('version',rv.recipe_version_id)) v(kind,key)
        WHERE n.kind='revision' AND rv.id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe_step st CROSS JOIN LATERAL (VALUES
        ('revision',st.revision_id),('occurrence',st.procedural_element_id)) v(kind,key) WHERE n.kind='crstep' AND st.id=n.key
     -- Recipe identities resolve to the version whose master recipe carries the product context.
     UNION ALL SELECT v.kind,v.key FROM recipe_release r CROSS JOIN LATERAL (VALUES
        ('version',r.recipe_version_id),('round',r.round_id)) v(kind,key) WHERE n.kind='release' AND r.id=n.key
     UNION ALL SELECT 'version',q.recipe_version_id FROM recipe_review_round q WHERE n.kind='round' AND q.id=n.key
     UNION ALL SELECT v.kind,v.key FROM recipe_step_binding sb CROSS JOIN LATERAL (VALUES
        ('version',sb.recipe_version_id),('occurrence',sb.procedural_element_id)) v(kind,key) WHERE n.kind='binding' AND sb.id=n.key
     UNION ALL SELECT 'version',pe.recipe_version_id FROM recipe_procedural_element pe WHERE n.kind='occurrence' AND pe.id=n.key
   ) edge(kind,key) WHERE edge.key IS NOT NULL AND n.kind<>'missing'
 ), resolved AS (
   SELECT n.kind,n.key,
     CASE n.kind
       WHEN 'missing' THEN false
       WHEN 'lot' THEN EXISTS (SELECT FROM lot WHERE id=n.key)
       WHEN 'batch' THEN EXISTS (SELECT FROM batch WHERE id=n.key)
       WHEN 'reg' THEN EXISTS (SELECT FROM stapregistratie WHERE id=n.key)
       WHEN 'order' THEN EXISTS (SELECT FROM herbewerking WHERE id=n.key)
       WHEN 'job' THEN EXISTS (SELECT FROM job_order WHERE id=n.key)
       WHEN 'cr' THEN EXISTS (SELECT FROM control_recipe WHERE id=n.key)
       WHEN 'revision' THEN EXISTS (SELECT FROM control_recipe_revision WHERE id=n.key)
       WHEN 'crstep' THEN EXISTS (SELECT FROM control_recipe_step WHERE id=n.key)
       WHEN 'request' THEN EXISTS (SELECT FROM work_request WHERE id=n.key)
       WHEN 'po' THEN EXISTS (SELECT FROM production_order WHERE id=n.key)
       WHEN 'release' THEN EXISTS (SELECT FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN EXISTS (SELECT FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
       WHEN 'round' THEN EXISTS (SELECT FROM recipe_review_round WHERE id=n.key)
       WHEN 'binding' THEN EXISTS (SELECT FROM recipe_step_binding WHERE id=n.key)
       WHEN 'occurrence' THEN EXISTS (SELECT FROM recipe_procedural_element WHERE id=n.key)
       WHEN 'application' THEN EXISTS (SELECT FROM lot_contract_application WHERE id=n.key)
       WHEN 'snapshot' THEN EXISTS (SELECT FROM lot_contract_snapshot WHERE lot_id=n.key)
       WHEN 'value' THEN EXISTS (SELECT FROM waarde WHERE id=n.key)
       WHEN 'product' THEN EXISTS (SELECT FROM product WHERE id=n.key)
       ELSE false END AS has_row,
     CASE n.kind
       WHEN 'batch' THEN (SELECT b.product_id FROM batch b WHERE b.id=n.key)
       WHEN 'reg' THEN (SELECT r.product_id FROM stapregistratie r WHERE r.id=n.key)
       WHEN 'po' THEN (SELECT o.product_id FROM production_order o WHERE o.id=n.key)
       WHEN 'release' THEN (SELECT m.product_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN (SELECT m.product_id FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
       WHEN 'product' THEN n.key
     END AS product_id
   FROM nodes n
 )
 -- Each distinct product context once (B1-F07); every non-NULL product must resolve to a product row.
 , products AS MATERIALIZED (SELECT DISTINCT product_id FROM resolved WHERE kind IN ('batch','reg','po','release','version','product'))
 -- G-H3a-B4 N02 / G-H3a-B5 R02: a fully resolved and authorized source set must also be the writer's own set
 -- (work_request_lot_formation_limits, 0247): both frozen copies and their cutoffs identical; exactly one
 -- limit per scale rule of the frozen recipe version (rule_id, category, basis, aggregation); sources only for
 -- a summed measured limit, and there per frozen participant exactly one unique batch, attempt and value:
 -- the batch's own completed attempt of the mass parameter's occurrence on the frozen revision, its value of
 -- the bound field with a control recipe parameter in the rule's unit, positive and finite, equal to the
 -- frozen measurement. Historical state at the cutoff, never current progress: received before it, not
 -- replaced before it, the last of a unique contiguous attempt history then, its inspection released by
 -- then, and no rework start at or before the occurrence between the attempt and the cutoff (unknown route
 -- position fails closed). Row times are compared with the snapshot's cutoff column, which genealogy_contract
 -- requires to equal the frozen cutoff; the frozen receipt time equals the value's row. The fictive dataset
 -- tools move evidence times together with row times (tools/testdata/kern.ts, tools/pakket/naar_nu.sql).
 , frozen_limits AS MATERIALIZED (
   SELECT s.lot_id,s.measurement_cutoff AS cutoff,s.evidence->'candidate' AS c,
     (s.evidence#>>'{candidate,recipe_version_id}')::uuid AS version_id,
     CASE WHEN jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}')='array' THEN s.evidence#>'{candidate,source_evidence,jobs}' ELSE '[]' END AS jobs,
     CASE WHEN jsonb_typeof(s.evidence#>'{candidate,formation_limits}')='array' THEN s.evidence#>'{candidate,formation_limits}' ELSE '[]' END AS limits
   FROM resolved l JOIN lot_contract_snapshot s ON s.lot_id=l.key WHERE l.kind='lot')
 , source_defects AS MATERIALIZED (
   SELECT EXISTS (
     SELECT FROM frozen_limits f WHERE
       f.c->'formation_limits' IS DISTINCT FROM f.c#>'{scale_evidence,limits}'
       OR f.c->'measurement_cutoff' IS DISTINCT FROM f.c#>'{scale_evidence,cutoff}'
       OR jsonb_typeof(f.c->'scale_rules') IS DISTINCT FROM 'array'
       OR jsonb_array_length(f.limits)<>CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN jsonb_array_length(f.c->'scale_rules') END
       -- G-H3a-B6 F01: the frozen scale rules are the version's rules field by field (the writer freezes
       -- to_jsonb(rule) plus the occurrence of its parameter), each exactly once, nothing else.
       OR (SELECT count(DISTINCT x->>'id')<>count(*) FROM jsonb_array_elements(CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN f.c->'scale_rules' ELSE '[]' END) x)
       OR EXISTS (SELECT FROM jsonb_array_elements(CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN f.c->'scale_rules' ELSE '[null]' END) x
         LEFT JOIN recipe_lot_parameter_scale r ON r.id::text=x->>'id' AND r.recipe_version_id=f.version_id
         LEFT JOIN recipe_parameter p ON (p.recipe_version_id,p.id)=(r.recipe_version_id,r.parameter_id)
         WHERE r.id IS NULL OR jsonb_typeof(x) IS DISTINCT FROM 'object'
           OR (x->>'recipe_version_id',x->>'parameter_id',x->>'category',x->>'basis',x->>'mass_parameter_id',x->>'mass_unit_id',
               x->>'aggregation',x->>'occurrence_id')
              IS DISTINCT FROM (r.recipe_version_id::text,r.parameter_id::text,r.category,r.basis,r.mass_parameter_id::text,
               r.mass_unit_id::text,r.aggregation,p.procedural_element_id::text)
           OR (CASE WHEN jsonb_typeof(x->'reference_mass')='number' THEN (x->>'reference_mass')::numeric END) IS DISTINCT FROM r.reference_mass
           OR (x ? 'reference_mass' AND jsonb_typeof(x->'reference_mass') NOT IN ('number','null'))
           -- G-H3a-B7 F01: the frozen entry is exactly the writer's row, key set included: to_jsonb(rule)
           -- carries every column, NULLs as explicit nulls, plus the occurrence of its parameter.
           OR x IS DISTINCT FROM to_jsonb(r)||jsonb_build_object('occurrence_id',p.procedural_element_id))
       OR (SELECT count(*) FROM recipe_lot_parameter_scale r WHERE r.recipe_version_id=f.version_id)
          <>CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN jsonb_array_length(f.c->'scale_rules') END
       -- the frozen limits name exactly the scale rules of the frozen version, each once
       OR (SELECT count(DISTINCT x->>'rule_id')<>count(*) FROM jsonb_array_elements(f.limits) x)
       OR (SELECT array_agg(x->>'rule_id' ORDER BY x->>'rule_id') FROM jsonb_array_elements(f.limits) x)
          IS DISTINCT FROM (SELECT array_agg(r.id::text ORDER BY r.id::text) FROM recipe_lot_parameter_scale r WHERE r.recipe_version_id=f.version_id)
       OR EXISTS (SELECT FROM jsonb_array_elements(f.limits) lim(item)
         LEFT JOIN recipe_lot_parameter_scale r ON r.id::text=lim.item->>'rule_id' AND r.recipe_version_id=f.version_id
         CROSS JOIN LATERAL (SELECT lim.item->>'basis' AS basis,
           CASE WHEN jsonb_typeof(lim.item->'deferred')='boolean' THEN (lim.item->>'deferred')::boolean END AS deferred,
           CASE WHEN jsonb_typeof(lim.item->'sources')='array' THEN lim.item->'sources' ELSE '[]' END AS sources) d
         WHERE r.id IS NULL OR d.basis IS DISTINCT FROM r.basis OR lim.item->>'category' IS DISTINCT FROM r.category
           OR lim.item->>'unit_id' IS DISTINCT FROM r.mass_unit_id::text
           OR d.deferred IS DISTINCT FROM (r.basis='measured_mass' AND r.aggregation='single_lot_attempt')
           OR (NOT (r.basis='measured_mass' AND r.aggregation='sum_participating_batches') AND jsonb_array_length(d.sources)<>0)
           OR (r.basis='measured_mass' AND r.aggregation='sum_participating_batches' AND (
             (SELECT count(DISTINCT x->>'batch_id')<>jsonb_array_length(f.jobs) OR count(DISTINCT x->>'attempt_id')<>jsonb_array_length(f.jobs)
                OR count(DISTINCT x->>'value_id')<>jsonb_array_length(f.jobs) OR count(*)<>jsonb_array_length(f.jobs)
              FROM jsonb_array_elements(d.sources) x)
             OR (SELECT array_agg(x->>'batch_id' ORDER BY x->>'batch_id') FROM jsonb_array_elements(d.sources) x)
               IS DISTINCT FROM (SELECT array_agg(j->>'batch_id' ORDER BY j->>'batch_id') FROM jsonb_array_elements(f.jobs) j)
             OR EXISTS (SELECT FROM jsonb_array_elements(d.sources) x
               LEFT JOIN stapregistratie a ON a.id=(x->>'attempt_id')::uuid
               LEFT JOIN waarde v ON v.id=(x->>'value_id')::uuid
               LEFT JOIN recipe_parameter mp ON mp.id=r.mass_parameter_id AND mp.recipe_version_id=r.recipe_version_id
               LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=r.recipe_version_id AND field.parameter_id=r.mass_parameter_id
               LEFT JOIN LATERAL (SELECT (j->>'revision_id')::uuid AS revision_id FROM jsonb_array_elements(f.jobs) j
                 WHERE j->>'batch_id'=x->>'batch_id' LIMIT 1) job ON true
               LEFT JOIN control_recipe_registration_attempt ra ON ra.registration_id=a.id
               WHERE a.batch_id IS DISTINCT FROM (x->>'batch_id')::uuid OR a.lot_id IS NOT NULL OR a.status IS DISTINCT FROM 'afgerond'
                 OR v.stapregistratie_id IS DISTINCT FROM a.id OR v.veld_id IS DISTINCT FROM field.veld_id
                 OR (x->>'measured')::numeric IS DISTINCT FROM v.gemeten OR (v.gemeten>0 AND v.gemeten<'Infinity'::numeric) IS NOT TRUE
                 OR (x->>'received_at')::timestamptz IS DISTINCT FROM v.ontvangen_op
                 OR ra.procedural_element_id IS DISTINCT FROM mp.procedural_element_id
                 -- G-H3a-B6 F01: executed on exactly the snapshot step of the mass parameter's occurrence in the
                 -- frozen revision, which is in that revision's route (writer: progress.snapshot_id).
                 OR NOT EXISTS (SELECT FROM control_recipe_execution_link link
                   JOIN control_recipe_execution_step es ON es.execution_link_id=link.id
                   JOIN control_recipe_step st ON st.id=es.control_recipe_step_id
                   JOIN control_recipe_occurrence_route(job.revision_id) route ON route.control_recipe_step_id=st.id
                   WHERE link.stapregistratie_id=a.id AND link.revision_id=job.revision_id AND st.revision_id=job.revision_id
                     AND st.procedural_element_id=mp.procedural_element_id AND route.occurrence_id=mp.procedural_element_id
                     AND st.execution_level='batch')
                 -- the full control recipe parameter context of the writer
                 OR NOT EXISTS (SELECT FROM control_recipe_parameter cp WHERE cp.revision_id=job.revision_id
                   AND cp.recipe_parameter_id=r.mass_parameter_id AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=r.mass_unit_id
                   AND cp.unit=field.veld_eenheid AND cp.veld_processtap_id=field.veld_processtap_id)
                 -- NULL-safe: an unknown time is never "before the cutoff"
                 OR (a.afgerond_ontvangen_op<f.cutoff) IS NOT TRUE OR (v.ontvangen_op<f.cutoff) IS NOT TRUE
                 OR EXISTS (SELECT FROM waarde rep WHERE rep.vervangt_waarde_id=v.id AND rep.ontvangen_op<f.cutoff)
                 -- the last of a unique, contiguous attempt history of the occurrence at the cutoff
                 OR (SELECT count(*)<>a.poging OR count(DISTINCT h.poging)<>a.poging OR max(h.poging)<>a.poging
                     FROM control_recipe_registration_attempt h JOIN stapregistratie hr ON hr.id=h.registration_id
                     WHERE h.batch_id=a.batch_id AND h.procedural_element_id=ra.procedural_element_id
                       AND coalesce(hr.gestart_ontvangen_op,hr.gestart_op)<f.cutoff)
                 OR EXISTS (SELECT FROM control_recipe_registration_attempt u JOIN stapregistratie ur ON ur.id=u.registration_id
                     WHERE u.batch_id=a.batch_id AND u.processtap_id=a.processtap_id AND u.procedural_element_id IS NULL
                       AND coalesce(ur.gestart_ontvangen_op,ur.gestart_op)<f.cutoff)
                 OR EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=a.id AND k.aangemaakt_op<f.cutoff
                     AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>=f.cutoff))
                 OR EXISTS (SELECT FROM stapregistratie rw LEFT JOIN control_recipe_registration_attempt rwa ON rwa.registration_id=rw.id
                     LEFT JOIN control_recipe_occurrence_route(job.revision_id) rr ON rr.occurrence_id=rwa.procedural_element_id
                     WHERE rw.batch_id=a.batch_id AND rw.herbewerking_start AND rw.id<>a.id
                       AND coalesce(rw.gestart_ontvangen_op,rw.gestart_op)<f.cutoff
                       AND coalesce(rw.gestart_ontvangen_op,rw.gestart_op)>=coalesce(a.gestart_ontvangen_op,a.gestart_op)
                       AND (rr.plek IS NULL OR rr.plek<=coalesce((SELECT own.plek FROM control_recipe_occurrence_route(job.revision_id) own
                         WHERE own.occurrence_id=ra.procedural_element_id),2147483647))))))))
   AS defect)
 SELECT CASE
   WHEN EXISTS (SELECT FROM resolved WHERE NOT has_row) THEN 'denied'
   WHEN EXISTS (SELECT FROM products p WHERE p.product_id IS NOT NULL AND NOT EXISTS (SELECT FROM product WHERE id=p.product_id)) THEN 'denied'
   WHEN EXISTS (SELECT FROM products WHERE authorization_read_execution(actor,product_id) IS NOT TRUE) THEN 'denied'
   WHEN EXISTS (SELECT FROM resolved l WHERE l.kind='lot' AND NOT EXISTS (SELECT FROM batch b WHERE b.lot_id=l.key))
        AND authorization_read_execution(actor,NULL) IS NOT TRUE THEN 'denied'
   WHEN (SELECT defect FROM source_defects) THEN 'inconsistent'
   -- Everything resolved and authorized: an order or recipe context of another product is a contradiction.
   WHEN product_key IS NOT NULL AND EXISTS (SELECT FROM resolved WHERE kind IN ('po','release','version','product')
                AND product_id IS DISTINCT FROM product_key) THEN 'inconsistent'
   ELSE 'authorized' END
$$;

CREATE OR REPLACE FUNCTION work_request_lot_preview(p_wr uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH evidence AS MATERIALIZED (SELECT * FROM work_request_lot_batch_evidence(p_wr))
    SELECT jsonb_build_object('work_request_id',w.id,'code',w.code,'product',p.code,
        'nominal_batch_count',w.nominal_batch_count,'status',w.status,
        'approval_required',coalesce(lr.deviation_approval_required,false),
        'batches',coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,
                    'job_status',e.job_status,'production_order_code',(SELECT x.code FROM job_order j JOIN production_order x ON x.id=j.production_order_id WHERE j.code=e.job_code),'batch_status',e.batch_status,'ready',e.ready) ORDER BY e.sequence_no) FROM evidence e),'[]'::jsonb),
        'blockers',to_jsonb(array_remove(ARRAY[
            CASE WHEN w.status<>'planned' THEN 'not_open' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status IN ('planned','dispatched','in_execution')) THEN 'job_orders_open' END,
            CASE WHEN NOT EXISTS (SELECT 1 FROM evidence e WHERE e.ready) THEN 'no_completed_batch' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed'
                               AND e.batch_status IS DISTINCT FROM 'afgekeurd' AND NOT e.ready) THEN 'batch_not_ready' END,
            -- D188: een lotcontract neemt alle batches van het lot mee; een afgekeurde batch moet er eerst uit.
            CASE WHEN EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id)
                  AND EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed' AND e.batch_status='afgekeurd') THEN 'rejected_batch' END
        ],NULL)))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN product p ON p.id=o.product_id
      LEFT JOIN recipe_release rr ON rr.id=w.norm_recipe_release_id
      LEFT JOIN recipe_lot_rule lr ON lr.recipe_version_id=rr.recipe_version_id
     WHERE w.id=p_wr
$$;

CREATE OR REPLACE FUNCTION lot_genealogy_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp SET timezone='UTC' SET jit=off AS $$
DECLARE
 actor uuid:=execution_transaction_actor(); target uuid; f lot_control_recipe; w work_request; o production_order;
 s lot_contract_snapshot; modern boolean; jobs jsonb; candidate jsonb; source_data jsonb;
 current_ids uuid[]; members uuid[]:='{}'; job_keys uuid[]:='{}'; snapshot_keys uuid[]:='{}';
 seeds jsonb:='[]'; part jsonb; original jsonb; frozen jsonb:='[]'; formation jsonb; contract jsonb; current_rows jsonb;
 state text:='recorded'; reconciliation text:='not_applicable'; result text:='complete'; exclusion text;
 has_parent boolean; selected_version uuid; route_state text; scope_state text;
 unresolved boolean; bad boolean; residue boolean; regime_required boolean; activation_ok boolean; gap boolean; regime_proven boolean;
BEGIN
 -- execution_transaction_actor takes the personal lock. Require that the
 -- same session also existed in the STABLE reader's statement snapshot.
 IF NOT EXISTS (SELECT FROM execution_session es JOIN gebruiker g ON g.id=es.user_id
   WHERE es.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256')
     AND es.user_id=actor AND es.session_version=g.session_version AND g.actief AND NOT g.gedeeld
     AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' AND es.issued_at<=statement_timestamp()
     AND es.expires_at>statement_timestamp()) THEN RETURN NULL; END IF;
 SELECT id INTO target FROM lot WHERE lotnummer=p_number;
 SELECT array_agg(id) INTO current_ids FROM batch WHERE lot_id=target;
 -- An empty (K7) lot is never a genealogy. The lot read rule itself is applied inside the candidate
 -- graph below for every lot node (all members and lot registrations), once per product (B1-F07).
 IF current_ids IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO f FROM lot_control_recipe WHERE lot_id=target;
 has_parent:=FOUND;
 SELECT * INTO s FROM lot_contract_snapshot WHERE lot_id=target;
 modern:=FOUND;
 seeds:=jsonb_build_array(jsonb_build_object('kind','lot','key',target));
 IF has_parent THEN
  SELECT * INTO STRICT w FROM work_request WHERE id=f.work_request_id;
  SELECT * INTO STRICT o FROM production_order WHERE id=w.production_order_id;
  IF w.lot_id IS DISTINCT FROM target OR w.status<>'lot_formed' OR w.nominal_batch_count<>f.nominal_batch_count
   OR NOT isfinite(f.formed_at) OR f.actual_batch_count<>jsonb_array_length(f.composition)
   OR f.actual_batch_count NOT BETWEEN 1 AND 50
   OR (f.approval_required AND f.actual_batch_count<>f.nominal_batch_count AND f.approved_by IS DISTINCT FROM f.formed_by)
   THEN state:='inconsistent'; END IF;
 -- Without a parent no formation is proven; modern residue there is a contradiction (G-H3a-B2 N04).
 -- G-H3a-B3 F06: both writers create the parent together with the claiming work request and its status
 -- transition, so a claiming work request or its activation without a parent is residue as well.
 ELSE state:=CASE WHEN modern OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
   OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target)
   OR EXISTS (SELECT FROM work_request x WHERE x.lot_id=target)
   OR EXISTS (SELECT FROM work_request_lot_activation act JOIN work_request x ON x.id=act.work_request_id WHERE x.lot_id=target)
   THEN 'inconsistent' ELSE 'unavailable' END;
 END IF;

 IF modern THEN
  candidate:=s.evidence->'candidate'; source_data:=candidate->'source_evidence'; jobs:=source_data->'jobs';
  IF jsonb_typeof(jobs) IS DISTINCT FROM 'array' OR jsonb_typeof(candidate->'lot_applications') IS DISTINCT FROM 'array'
   OR NOT EXISTS (SELECT FROM product WHERE id=(source_data->>'product_id')::uuid)
   OR authorization_read_execution(actor,(source_data->>'product_id')::uuid) IS NOT TRUE THEN RETURN NULL; END IF;
  -- Every claimed identity of the snapshot is a node of the candidate graph (unknown -> 404).
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM (VALUES
    ('request',(candidate->>'request_id')::uuid),('request',(source_data->>'request_id')::uuid),
    ('release',(candidate->>'original_release_id')::uuid),('release',(candidate->>'selected_release_id')::uuid),
    ('release',(source_data->>'original_release_id')::uuid),('version',(candidate->>'recipe_version_id')::uuid),
    ('round',(candidate->>'review_round_id')::uuid),('binding',(candidate#>>'{formation,step_binding_id}')::uuid),
    ('occurrence',(candidate#>>'{formation,occurrence_id}')::uuid)) x(k,v);
  seeds:=seeds||part;
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM jsonb_array_elements(candidate->'lot_applications') a(item)
    CROSS JOIN LATERAL (VALUES ('binding',(a.item->>'source_step_id')::uuid),('occurrence',(a.item->>'occurrence_id')::uuid)) x(k,v);
  seeds:=seeds||part;
  -- Frozen jobs: one statement. Every claim must resolve exactly (as STRICT did), and becomes a node.
  SELECT coalesce(array_agg((x.item->>'job_id')::uuid ORDER BY pos),'{}') INTO snapshot_keys
    FROM jsonb_array_elements(jobs) WITH ORDINALITY x(item,pos);
  SELECT bool_or(j.id IS NULL OR v.id IS NULL),coalesce(jsonb_agg(e.node) FILTER (WHERE e.node IS NOT NULL),'[]')
   INTO unresolved,part
   FROM jsonb_array_elements(jobs) x(item)
   LEFT JOIN job_order j ON j.id=(x.item->>'job_id')::uuid
   LEFT JOIN control_recipe_revision v ON v.id=(x.item->>'revision_id')::uuid
   LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
   LEFT JOIN LATERAL (SELECT jsonb_build_object('kind',k,'key',n) AS node FROM (VALUES
     ('batch',j.batch_id),('batch',c.batch_id),('batch',(x.item->>'batch_id')::uuid),('job',j.id),('job',c.job_order_id),
     ('cr',c.id),('revision',v.id),('request',j.work_request_id),('release',j.recipe_release_id),
     ('release',v.recipe_release_id),('release',(x.item->>'revision_release_id')::uuid),
     ('release',(x.item->>'job_release_id')::uuid),('version',v.recipe_version_id),
     ('version',(x.item->>'recipe_version_id')::uuid)) y(k,n)) e ON true;
  IF unresolved THEN RETURN NULL; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','reg','key',s.formation_registration_id));
  IF cardinality(snapshot_keys) IS DISTINCT FROM f.actual_batch_count THEN state:='inconsistent'; END IF;
 END IF;

 IF has_parent THEN
  -- Frozen composition in one statement. Unknown keys or unresolved identities: 404 (as before).
  WITH entry AS (
    SELECT e.pos,e.item,b.id AS b_id,b.batchnummer,b.product_id AS b_product,j.id AS j_id,j.code AS j_code,j.status AS j_status,
      j.work_request_id AS j_request,j.batch_id AS j_batch,j.recipe_release_id AS j_release,j.change_no AS j_change,
      c.id AS c_id,c.code AS c_code,c.batch_id AS c_batch,c.job_order_id AS c_job,
      v.id AS v_id,v.revision AS v_revision,v.recipe_release_id AS v_release,v.recipe_version_id AS v_version,
      jr.recipe_version_id AS jr_version,cv.id AS cv_id,cc.batch_id AS cv_batch,cv.recipe_release_id AS cv_release,
      cv.recipe_version_id AS cv_version,cc.id AS cv_cr,
      -- G-H3a-B5 R03: a writer stores one shape per lot; one extended entry proves the extended shape.
      bool_or(e.item ?| ARRAY['recipe_release_id','control_recipe_revision_id']) OVER () AS lot_extended,
      count(*) OVER (PARTITION BY b.id) AS batch_uses,count(*) OVER (PARTITION BY j.id) AS job_uses
    FROM jsonb_array_elements(f.composition) WITH ORDINALITY e(item,pos)
    LEFT JOIN batch b ON b.batchnummer=e.item->>'batchnummer'
    LEFT JOIN job_order j ON j.code=e.item->>'job_order_code'
    LEFT JOIN control_recipe c ON c.code=e.item->>'control_recipe_code'
    LEFT JOIN control_recipe_revision v ON v.control_recipe_id=c.id AND v.revision::text=e.item->>'revision'
    LEFT JOIN recipe_release jr ON jr.id=j.recipe_release_id
    LEFT JOIN control_recipe_revision cv ON cv.id=(e.item->>'control_recipe_revision_id')::uuid
    LEFT JOIN control_recipe cc ON cc.id=cv.control_recipe_id)
  SELECT bool_or(jsonb_typeof(item) IS DISTINCT FROM 'object' OR item - ARRAY['batchnummer','job_order_code','control_recipe_code',
      'revision','master_recipe_version_id','recipe_release_id','control_recipe_revision_id'] <> '{}'::jsonb
      OR b_id IS NULL OR j_id IS NULL OR c_id IS NULL OR (item ? 'control_recipe_revision_id' AND cv_id IS NULL)),
    bool_or(batch_uses>1 OR job_uses>1 OR j_status<>'completed'
      OR (j_request,j_batch,c_batch,c_job,b_product) IS DISTINCT FROM (w.id,b_id,b_id,j_id,o.product_id)
      -- G-H3a-B3 F08: without a revision key no revision is linked; only present keys are compared.
      OR (item ? 'revision' AND v_id IS NULL) OR v_release<>j_release OR (v_id IS NOT NULL AND jr_version IS DISTINCT FROM v_version)
      OR (item ? 'revision' AND item->'revision' IS DISTINCT FROM to_jsonb(v_revision))
      OR (item ? 'master_recipe_version_id' AND item->>'master_recipe_version_id' IS DISTINCT FROM coalesce(v_version,cv_version,jr_version)::text)
      OR (modern AND NOT item ?& ARRAY['revision','master_recipe_version_id'])
      OR (modern AND (item->>'recipe_release_id' IS DISTINCT FROM v_release::text
        OR item->>'control_recipe_revision_id' IS DISTINCT FROM v_id::text
        OR (SELECT count(*) FROM jsonb_array_elements(jobs) x WHERE x @> jsonb_build_object(
          'job_id',j_id,'job_change_no',j_change,'job_status','completed','batch_id',b_id,'batch_status','in_productie',
          'job_release_id',j_release,'revision_id',v_id,'revision_release_id',v_release,'recipe_version_id',v_version))<>1))
      -- The later non-contract writer (work_request_form_lot) also stores release and revision ids, so the
      -- composition shape is no regime discriminator. G-H3a-B4 N03: every present key is compared exactly
      -- and on its own, against what is proven without it: the release against the job release (every
      -- revision carries it, F08), the revision id against the numbered revision when that key is present,
      -- otherwise against its own control recipe and job release. A missing key is never a contradiction.
      OR (NOT modern AND item ? 'recipe_release_id' AND item->>'recipe_release_id' IS DISTINCT FROM j_release::text)
      OR (NOT modern AND item ? 'control_recipe_revision_id' AND (cv_cr IS DISTINCT FROM c_id OR cv_release IS DISTINCT FROM j_release
        OR cv_version IS DISTINCT FROM jr_version OR (v_id IS NOT NULL AND cv_id IS DISTINCT FROM v_id)))),
    -- G-H3a-B2 N05 / G-H3a-B4 N03: a snapshotless entry without one of its revision keys is missing
    -- evidence, not a contradiction: the 0185 shape lacks revision or version, the later shape one of
    -- its release or revision ids.
    bool_or(NOT modern AND (NOT item ?& ARRAY['revision','master_recipe_version_id']
      OR (lot_extended AND NOT item ?& ARRAY['recipe_release_id','control_recipe_revision_id']))),
    coalesce(array_agg(b_id ORDER BY pos),'{}'),coalesce(array_agg(j_id ORDER BY pos),'{}'),
    coalesce(jsonb_agg(jsonb_build_object('batch_id',b_id,'batch_number',batchnummer,'job_order_id',j_id,
      'job_order_code',j_code,'control_recipe_id',c_id,'control_recipe_code',c_code,'revision_id',v_id,
      'revision',v_revision,'recipe_version_id',v_version,'recipe_release_id',v_release) ORDER BY pos),'[]'),
    coalesce((SELECT jsonb_agg(jsonb_build_object('kind',k,'key',n)) FROM entry x CROSS JOIN LATERAL (VALUES
      ('batch',x.b_id),('batch',x.j_batch),('batch',x.c_batch),('batch',x.cv_batch),('job',x.j_id),('job',x.c_job),('cr',x.c_id),
      ('revision',x.v_id),('revision',x.cv_id),('request',x.j_request),('release',x.j_release),('release',x.v_release),
      ('release',x.cv_release),('release',(x.item->>'recipe_release_id')::uuid),('version',x.v_version),('version',x.cv_version),
      ('version',(x.item->>'master_recipe_version_id')::uuid)) y(k,n)
      WHERE n IS NOT NULL),'[]')
   INTO unresolved,bad,gap,members,job_keys,frozen,part FROM entry;
  IF unresolved IS NOT FALSE THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; ELSIF gap AND state='recorded' THEN state:='unavailable'; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','request','key',w.id));

  -- Work request job set W in one statement: S (selected), C (current), E (excluded).
  -- B1-F02: an exclusion is recorded only with one unique, causally ordered decision chain of existing actors.
  WITH jobset AS (
    SELECT j.*,EXISTS (SELECT FROM control_recipe cr JOIN batch bb ON bb.id=cr.batch_id
        JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id JOIN recipe_release rr ON rr.id=rv.recipe_release_id
        WHERE cr.job_order_id=j.id AND cr.batch_id=j.batch_id AND bb.product_id=o.product_id
          AND rr.id=j.recipe_release_id AND rv.recipe_version_id=rr.recipe_version_id)
        -- G-H3a-B2 N05: exactly one control recipe for this job and batch, all of its revisions on the job release.
        AND (SELECT count(*) FROM control_recipe cr WHERE cr.job_order_id=j.id OR cr.batch_id=j.batch_id)=1
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          WHERE cr.job_order_id=j.id AND rv.recipe_release_id IS DISTINCT FROM j.recipe_release_id)
        -- G-H3a-B3 F08: control_recipe_change_apply copies release AND version from its base revision, so
        -- every revision (MOC included) carries the version of the job release.
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          JOIN recipe_release rr ON rr.id=j.recipe_release_id
          WHERE cr.job_order_id=j.id AND rv.recipe_version_id IS DISTINCT FROM rr.recipe_version_id) AS chain_ok,
      j.id=ANY(job_keys) AS selected
    FROM job_order j WHERE j.work_request_id=w.id AND j.status<>'cancelled'),
  excluded AS (
    SELECT j.id,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no) AS completion_rows,
      (SELECT h.changed_at FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status)=('in_execution','completed')) AS completed_at,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status) IS DISTINCT FROM ('in_execution','completed')) AS completion_bad,
      (SELECT count(*) FROM batch_besluit d WHERE d.batch_id=j.batch_id AND d.besluit='afgekeurd') AS rejections,
      d.besloten_op AS rejected_at,d.besloten_door AS rejected_by,d.reden AS rejected_reason,
      EXISTS (SELECT FROM gebruiker g WHERE g.id=d.besloten_door) AS rejector_exists,
      EXISTS (SELECT FROM batch_besluit later WHERE later.batch_id=j.batch_id AND later.id<>d.id AND later.besloten_op>d.besloten_op) AS after_rejection,
      -- The historical writer records hold and rejection in one transaction (equal now()); any other
      -- decision at the same moment makes the order uncertain.
      EXISTS (SELECT FROM batch_besluit tie WHERE tie.batch_id=j.batch_id AND tie.id<>d.id AND tie.besloten_op=d.besloten_op
        AND tie.besluit<>'in_beoordeling') AS tie,
      -- G-H3a-B3 F07: verwerk_batch_besluit allows hold -> release/rework -> hold -> ... -> hold -> rejection.
      -- Every decision before the rejection must form that alternation in strictly increasing time (closed
      -- earlier cycles are allowed, also before completion); the last one is the terminal hold.
      (SELECT count(*)%2=1 AND bool_and(CASE WHEN q.pos%2=1 THEN q.besluit='in_beoordeling'
           ELSE q.besluit IN ('vrijgegeven','herbewerken') END AND (q.prev_at IS NULL OR q.besloten_op>q.prev_at))
       FROM (SELECT x.besluit,x.besloten_op,row_number() OVER w AS pos,lag(x.besloten_op) OVER w AS prev_at
             FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
             WINDOW w AS (ORDER BY x.besloten_op,x.id)) q) AS cycles_ok,
      last.besloten_op AS last_hold,
      -- The terminal hold: an existing actor; at the same moment as the rejection it must be the same actor
      -- (one writer transaction), otherwise the order of events is not proven (v0.5).
      (last.besluit='in_beoordeling' AND EXISTS (SELECT FROM gebruiker g WHERE g.id=last.besloten_door)
        AND (last.besloten_op<d.besloten_op OR last.besloten_door=d.besloten_door)) AS hold_ok,
      EXISTS (SELECT FROM batch bb WHERE bb.id=j.batch_id AND bb.status<>'afgekeurd') AS batch_not_rejected
    FROM jobset j LEFT JOIN batch_besluit d ON d.batch_id=j.batch_id AND d.besluit='afgekeurd'
    LEFT JOIN LATERAL (SELECT x.* FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
      ORDER BY x.besloten_op DESC,x.id DESC LIMIT 1) last ON true
    WHERE NOT j.selected),
  formation_history AS (
    SELECT count(*) AS n,bool_or((h.from_status,h.to_status,h.changed_by,h.reason)
        IS DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)) AS bad,
      min(h.changed_at) AS changed_at
    FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no),
  classified AS (
    SELECT CASE
      WHEN modern THEN 'inconsistent'
      WHEN e.completion_rows>1 OR e.completion_bad>0 OR e.rejections>1 OR fh.n>1 OR fh.bad
        OR (e.rejections=1 AND (e.batch_not_rejected OR e.after_rejection)) THEN 'inconsistent'
      WHEN e.rejections=1 AND e.completion_rows=1 AND fh.n=1 AND e.rejector_exists AND btrim(e.rejected_reason)<>''
        AND e.cycles_ok AND e.hold_ok AND NOT e.tie AND isfinite(e.completed_at) AND isfinite(e.rejected_at)
        AND isfinite(e.last_hold) AND isfinite(f.formed_at) AND isfinite(fh.changed_at)
        AND e.completed_at<e.last_hold AND e.last_hold<=e.rejected_at AND e.rejected_at<f.formed_at AND f.formed_at<=fh.changed_at
        THEN 'recorded'
      ELSE 'unavailable' END AS verdict
    FROM excluded e CROSS JOIN formation_history fh)
  SELECT bool_or(j.batch_id IS NULL),bool_or(j.status<>'completed' OR NOT j.chain_ok),bool_or(NOT j.selected),
    (SELECT CASE WHEN bool_or(verdict='inconsistent') THEN 'inconsistent' WHEN bool_or(verdict='unavailable') THEN 'unavailable'
       WHEN bool_or(verdict='recorded') THEN 'recorded' END FROM classified)
   INTO unresolved,bad,residue,exclusion FROM jobset j;
  IF unresolved THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; END IF;
  IF residue THEN
   result:='proven_exclusions';
   IF state='recorded' OR exclusion='inconsistent' THEN state:=exclusion; END IF;
  END IF;
  IF modern AND (EXISTS (SELECT unnest(snapshot_keys) EXCEPT SELECT unnest(job_keys))
    OR EXISTS (SELECT unnest(job_keys) EXCEPT SELECT unnest(snapshot_keys))) THEN state:='inconsistent'; END IF;
 END IF;

 -- B1-F03: resolve and authorize the complete typed candidate graph before any projection.
 SELECT seeds||coalesce(jsonb_agg(jsonb_build_object('kind','batch','key',x)),'[]') INTO seeds FROM unnest(current_ids) x;
 scope_state:=genealogy_candidate_scope(actor,seeds,CASE WHEN has_parent THEN o.product_id END);
 IF scope_state='inconsistent' THEN state:='inconsistent';
 ELSIF scope_state IS DISTINCT FROM 'authorized' THEN RETURN NULL; END IF;

 IF has_parent THEN
  IF w.lot_id=target AND w.status='lot_formed' THEN original:=genealogy_release(w.norm_recipe_release_id,o.product_id); END IF;
  selected_version:=coalesce(s.recipe_version_id,(original->>'recipe_version_id')::uuid);
  -- B1-F01: the writer regime is proven independently. A norm with a lot formation, parameter or
  -- material basis requires the durable activation on exactly the norm release; any modern residue
  -- (activation, application, attempt) without a snapshot contradicts the legacy regime.
  regime_required:=EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_material_scale sc WHERE sc.recipe_version_id=selected_version);
  SELECT count(*)=1 AND bool_and(act.original_release_id=w.norm_recipe_release_id AND act.selected_release_id=w.norm_recipe_release_id
      AND (NOT modern OR (act.original_release_id,act.selected_release_id)=(s.original_release_id,s.selected_release_id)))
   INTO activation_ok FROM work_request_lot_activation act WHERE act.work_request_id=w.id;
  -- G-H3a-B2 N04: residue also counts attempts whose application vanished.
  residue:=EXISTS (SELECT FROM work_request_lot_activation act WHERE act.work_request_id=w.id)
    OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
    OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target);
  -- Positive trace of the formation writer: exactly one status transition planned -> lot_formed by the
  -- forming actor with the recorded reason. Absent: evidence missing (unavailable), never a fallback.
  -- G-H3a-B3 F06: the transition is the shared trace of both writers, not the regime discriminator (that
  -- is the snapshot, the durable activation, the recipe's lot requirements and the absence of residue above). Both write it after the parent in the same
  -- transaction with clock_timestamp(): a finite moment not before formed_at. Never proof of order itself.
  SELECT CASE WHEN count(*)=0 THEN NULL ELSE count(*)=1 AND bool_and((h.from_status,h.to_status,h.changed_by,h.reason)
      IS NOT DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)
      AND isfinite(h.changed_at) AND isfinite(f.formed_at) AND h.changed_at>=f.formed_at) END
   INTO regime_proven FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no;
  IF original IS NULL OR NOT EXISTS (SELECT FROM recipe_lot_rule rule WHERE rule.recipe_version_id=selected_version
      AND rule.nominal_batch_count=f.nominal_batch_count AND rule.deviation_approval_required=f.approval_required)
    OR (modern AND (NOT regime_required OR activation_ok IS NOT TRUE))
    OR (NOT modern AND (regime_required OR residue))
    THEN state:='inconsistent'; END IF;
  IF regime_proven IS FALSE THEN state:='inconsistent';
  ELSIF regime_proven IS NULL AND state='recorded' THEN state:='unavailable'; END IF;
  IF NOT modern THEN reconciliation:=state; END IF;
 END IF;
 route_state:=state;
 IF state='recorded' THEN
  IF jsonb_typeof(f.lot_route) IS DISTINCT FROM 'array' THEN route_state:='inconsistent';
  ELSIF jsonb_array_length(f.lot_route)=0 THEN route_state:=CASE WHEN modern THEN 'inconsistent' ELSE 'unavailable' END; END IF;
  IF jsonb_typeof(f.lot_route)='array' AND EXISTS (SELECT FROM jsonb_array_elements(f.lot_route) x
      WHERE jsonb_typeof(x)<>'string' OR btrim(x#>>'{}')='') THEN route_state:='inconsistent'; END IF;
  IF modern THEN
   contract:=genealogy_contract(s,w,f,o.product_id,original);
   IF contract IS NULL THEN route_state:='inconsistent'; END IF;
  END IF;
 END IF;
 SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('batch_id',id,'batch_number',batchnummer,
    'production_order_code',(SELECT po.code FROM job_order jo JOIN production_order po ON po.id=jo.production_order_id WHERE jo.batch_id=batch.id))) ORDER BY batchnummer,id)
  INTO current_rows FROM batch WHERE id=ANY(current_ids);
 IF route_state='recorded' THEN
  SELECT jsonb_build_object('lot_id',target,'work_request_id',w.id,'work_request_code',w.code,
    'production_order_id',o.id,'production_order_code',o.code,'nominal_batch_count',f.nominal_batch_count,
    'actual_batch_count',f.actual_batch_count,'deviation_reason',genealogy_field(to_jsonb(f.deviation_reason),'not_applicable'),
    'approval_required',f.approval_required,
    'approved_by',jsonb_build_object('id',f.approved_by,'identifier',ga.gebruikersnaam,'label_kind',
       CASE WHEN ga.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'approval_at',genealogy_field(NULL),
    'formed_by',jsonb_build_object('id',f.formed_by,'identifier',gf.gebruikersnaam,'label_kind',
       CASE WHEN gf.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'formed_at',f.formed_at,'lot_route',f.lot_route)
   INTO formation FROM (SELECT) seed LEFT JOIN gebruiker ga ON ga.id=f.approved_by LEFT JOIN gebruiker gf ON gf.id=f.formed_by;
 END IF;
 RETURN jsonb_build_object('schema_version',1,'lot',jsonb_build_object('id',target,'number',p_number),'read_at',statement_timestamp(),
  'sections',jsonb_build_object('current_members',genealogy_section('recorded',current_rows),
    'formation',genealogy_section(route_state,formation),'frozen_members',genealogy_section(state,frozen),
    'original_norm_release',genealogy_section(CASE WHEN original IS NOT NULL THEN 'recorded' WHEN has_parent THEN 'inconsistent' ELSE 'unavailable' END,original),
    'contract',genealogy_section(CASE WHEN modern THEN route_state ELSE 'unavailable' END,contract),
    'legacy_membership_reconciliation',genealogy_section(reconciliation,jsonb_build_object('result',result)))
    -- G-H3a-B3 F06: a lot without parent shows its plain history only when no residue was found
    -- (state unavailable); residue makes the history inconsistent as well.
    ||genealogy_history(target,current_ids||members,modern,CASE WHEN NOT has_parent THEN
      CASE WHEN state='unavailable' THEN 'recorded' ELSE state END ELSE route_state END));
EXCEPTION WHEN no_data_found OR too_many_rows OR data_exception THEN RETURN NULL;
END $$;

REVOKE ALL ON TABLE job_order_lot_assignment FROM PUBLIC;
REVOKE ALL ON FUNCTION job_order_lot_assignment_required(),job_order_lot_match(uuid,uuid,uuid,uuid),job_order_lot_permits(uuid,uuid,uuid),
    planning_order_job_create(uuid,uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer),planning_job_lot_options(uuid),
    job_order_assign_lot(uuid,uuid,uuid,text),unassigned_lot_batches() FROM PUBLIC;
