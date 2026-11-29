-- Migratie 0164: work requests (toekomstig lot) en job orders (batch) (#118.1, D121).
-- Eén work request per toekomstig lot, één job order per batch. Processtappen blijven
-- onderdeel van recept en uitvoering (ISA-88); geen job order per stap. Geen werkvrijgave,
-- batchkoppeling of lotvorming in deze migratie.
SET search_path = fabriek, public;

ALTER TABLE planning_code_counter DROP CONSTRAINT planning_code_counter_prefix_check;
ALTER TABLE planning_code_counter ADD CONSTRAINT planning_code_counter_prefix_check CHECK (prefix IN ('PO','WS','WR','JO'));

-- ---------------------------------------------------------------------
-- Work request: wat samen één lot wordt. Gebied expliciet; schedulelidmaatschap volgt
-- uit gebied en periode van gepubliceerde schedules (geen kopie bij nieuwe revisie).
-- ---------------------------------------------------------------------
CREATE TABLE work_request (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^WR-[0-9]{4}-[0-9]{4}$'),
    production_order_id uuid NOT NULL REFERENCES production_order(id),
    hierarchy_id uuid NOT NULL,
    hierarchy_level text NOT NULL CHECK (hierarchy_level IN ('area','cell')),
    -- Toegepaste lotnorm expliciet: de lotregel van deze vrijgegeven revisie (0107), geen automatische keuze.
    norm_recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    nominal_batch_count integer NOT NULL CHECK (nominal_batch_count BETWEEN 1 AND 50),
    deviation_reason text CHECK (deviation_reason ~ '[^[:space:]]' AND length(deviation_reason) <= 2000),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','lot_formed','cancelled')),
    lot_id uuid UNIQUE REFERENCES lot(id),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    FOREIGN KEY (hierarchy_id, hierarchy_level) REFERENCES equipment_hierarchy(id, level),
    CHECK ((status = 'lot_formed') = (lot_id IS NOT NULL))
);
CREATE INDEX work_request_order_idx ON work_request(production_order_id);

CREATE TABLE work_request_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    work_request_id uuid NOT NULL REFERENCES work_request(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('planned','lot_formed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('planned','lot_formed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (work_request_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'planned' AND change_no = 0)
        OR (from_status, to_status) IN (('planned','lot_formed'),('planned','cancelled'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

-- ---------------------------------------------------------------------
-- Job order: één batch op één exacte receptvrijgave.
-- Statussen na 'planned' worden uitsluitend door werkvrijgave/uitvoering gezet (#119, fase 6).
-- ---------------------------------------------------------------------
CREATE TABLE job_order (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^JO-[0-9]{4}-[0-9]{4}$'),
    work_request_id uuid NOT NULL REFERENCES work_request(id),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    planned_quantity numeric NOT NULL
        CHECK (planned_quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) AND planned_quantity > 0),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    planned_start timestamptz NOT NULL CHECK (isfinite(planned_start)),
    planned_end timestamptz NOT NULL CHECK (isfinite(planned_end)),
    sequence integer NOT NULL CHECK (sequence > 0),
    status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','dispatched','in_execution','completed','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    CHECK (planned_end > planned_start)
);
CREATE INDEX job_order_request_idx ON job_order(work_request_id);
CREATE INDEX job_order_release_idx ON job_order(recipe_release_id);
CREATE UNIQUE INDEX job_order_sequence_open ON job_order(work_request_id, sequence) WHERE status <> 'cancelled';

CREATE TABLE job_order_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('planned','dispatched','in_execution','completed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('planned','dispatched','in_execution','completed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (job_order_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'planned' AND change_no = 0)
        OR (from_status, to_status) IN (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),
                                        ('dispatched','in_execution'),('in_execution','completed'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL),
    CHECK (NOT (from_status = 'dispatched' AND to_status = 'planned') OR reason IS NOT NULL)
);

-- Releasecontext van een job order: product, receptversie en eenheid van de referentieformule.
CREATE FUNCTION planning_release_context(p_release uuid, OUT product_id uuid, OUT master_recipe_id uuid,
    OUT recipe_version_id uuid, OUT unit_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT m.product_id, m.id, r.recipe_version_id, f.reference_unit_id
      FROM recipe_release r JOIN master_recipe m ON m.id = r.master_recipe_id
      LEFT JOIN recipe_formula f ON f.recipe_version_id = r.recipe_version_id
     WHERE r.id = p_release
$$;

CREATE FUNCTION work_request_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
    IF NEW.status = 'lot_formed' THEN
        RAISE EXCEPTION 'Lotvorming volgt met de uitvoering (fase 6)' USING ERRCODE='0A000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_request_guard BEFORE INSERT OR UPDATE OR DELETE ON work_request
    FOR EACH ROW EXECUTE FUNCTION work_request_guard();

-- Een job order hoort bij het product van de order, gebruikt de op het geplande begin
-- effectieve vrijgave van zijn recept, de eenheid van de referentieformule (D117) en
-- botst niet met een incompatibiliteitsregel van een andere batch in hetzelfde toekomstige lot.
CREATE FUNCTION job_order_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE wr work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; effective uuid;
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
    ELSE
        IF (NEW.id, NEW.code, NEW.work_request_id, NEW.created_at, NEW.created_by)
           IS DISTINCT FROM (OLD.id, OLD.code, OLD.work_request_id, OLD.created_at, OLD.created_by) THEN
            RAISE EXCEPTION 'Identiteit van een job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.change_no <> OLD.change_no + 1 THEN
            RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
        END IF;
        IF OLD.status IN ('completed','cancelled') THEN
            RAISE EXCEPTION 'Afgeronde of geannuleerde job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
            (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),('dispatched','in_execution'),('in_execution','completed')) THEN
            RAISE EXCEPTION 'Ongeldige statusovergang job order' USING ERRCODE='22023';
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
    SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    IF wr.status <> 'planned' THEN
        RAISE EXCEPTION 'Work request is niet meer in planning' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = wr.production_order_id;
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
    IF EXISTS (
        SELECT 1 FROM job_order j JOIN recipe_release r ON r.id = j.recipe_release_id
         JOIN recipe_compatibility_rule c ON (c.recipe_version_id = r.recipe_version_id AND c.other_recipe_version_id = ctx.recipe_version_id)
                                          OR (c.other_recipe_version_id = r.recipe_version_id AND c.recipe_version_id = ctx.recipe_version_id)
         WHERE j.work_request_id = NEW.work_request_id AND j.status <> 'cancelled' AND j.id <> NEW.id) THEN
        RAISE EXCEPTION 'Receptrevisies zijn expliciet incompatibel binnen één lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order
    FOR EACH ROW EXECUTE FUNCTION job_order_guard();

-- Statushistorie als keten, zoals 0162.
CREATE FUNCTION work_request_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; prev work_request_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000'; END IF;
    SELECT * INTO w FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO prev FROM work_request_status_history WHERE work_request_id = NEW.work_request_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> w.status OR NEW.change_no <> w.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op het work request' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_request_history_guard BEFORE INSERT OR UPDATE OR DELETE ON work_request_status_history
    FOR EACH ROW EXECUTE FUNCTION work_request_history_guard();

CREATE FUNCTION job_order_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; prev job_order_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id = NEW.job_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO prev FROM job_order_status_history WHERE job_order_id = NEW.job_order_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> j.status OR NEW.change_no <> j.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de job order' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_history_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_status_history
    FOR EACH ROW EXECUTE FUNCTION job_order_history_guard();

CREATE FUNCTION work_request_history_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_request%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_request WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_request_status_history WHERE work_request_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status OR (TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_request_status_history WHERE work_request_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status)) THEN
        RAISE EXCEPTION 'Work request % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER work_request_history_required AFTER INSERT OR UPDATE ON work_request
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION work_request_history_required();

CREATE FUNCTION job_order_history_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur job_order%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM job_order WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM job_order_status_history WHERE job_order_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status OR (TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM job_order_status_history WHERE job_order_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status)) THEN
        RAISE EXCEPTION 'Job order % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER job_order_history_required AFTER INSERT OR UPDATE ON job_order
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION job_order_history_required();

-- Order afsluiten of annuleren alleen als al het werk is afgerond of geannuleerd.
CREATE FUNCTION production_order_open_work_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id = w.id
         WHERE w.production_order_id = NEW.id AND j.status NOT IN ('completed','cancelled')) THEN
        RAISE EXCEPTION 'Order heeft nog open job orders; annuleer of rond die eerst af' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_open_work_guard BEFORE UPDATE OF status ON production_order
    FOR EACH ROW EXECUTE FUNCTION production_order_open_work_guard();

CREATE TRIGGER work_request_audit AFTER INSERT OR UPDATE ON work_request FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_order_audit AFTER INSERT OR UPDATE ON job_order FOR EACH ROW EXECUTE FUNCTION log_config();

-- ---------------------------------------------------------------------
-- Persoonlijke planningsfuncties (reguliere planning, geen wachtwoord; D121).
-- Scope: product van de order en gebied van het work request in één grantcontrole.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_request_create(p_order uuid,p_hierarchy uuid,p_norm_release uuid,p_nominal integer,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; lvl text; actor uuid; target work_request%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_order FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.order.manage',p_hierarchy,o.product_id);
    INSERT INTO work_request(production_order_id,hierarchy_id,hierarchy_level,norm_recipe_release_id,nominal_batch_count,description,created_by)
    VALUES (p_order,p_hierarchy,lvl,p_norm_release,p_nominal,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

CREATE FUNCTION planning_request_lock(p_id uuid,p_expected integer) RETURNS work_request
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT o.product_id INTO product FROM work_request x JOIN production_order o ON o.id=x.production_order_id WHERE x.id=p_id;
    PERFORM 1 FROM production_order o JOIN work_request x ON x.production_order_id=o.id WHERE x.id=p_id FOR UPDATE OF o;
    SELECT * INTO w FROM work_request WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',w.hierarchy_id,product);
    IF p_expected IS NOT NULL AND w.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work request is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN w;
END $$;

CREATE FUNCTION planning_request_update(p_id uuid,p_expected integer,p_deviation_reason text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; result_no integer;
BEGIN
    w:=planning_request_lock(p_id,p_expected);
    UPDATE work_request SET deviation_reason=nullif(btrim(p_deviation_reason),''),description=coalesce(p_description,''),change_no=w.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE FUNCTION planning_request_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; actor uuid; result_no integer;
BEGIN
    w:=planning_request_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE work_request SET status='cancelled',change_no=w.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

CREATE FUNCTION planning_job_create(p_request uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target job_order%ROWTYPE;
BEGIN
    PERFORM planning_request_lock(p_request,NULL);
    actor:=execution_transaction_actor();
    INSERT INTO job_order(work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by)
    VALUES (p_request,p_release,p_quantity,p_unit,p_start,p_end,p_sequence,actor) RETURNING * INTO target;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

CREATE FUNCTION planning_job_lock(p_id uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; req uuid;
BEGIN
    SELECT work_request_id INTO req FROM job_order WHERE id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    PERFORM planning_request_lock(req,NULL);
    SELECT * INTO j FROM job_order WHERE id=p_id FOR UPDATE;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN j;
END $$;

CREATE FUNCTION planning_job_update(p_id uuid,p_expected integer,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

-- Annuleren van nog niet vrijgegeven werk; vrijgegeven werk eerst intrekken (#119, wachtwoord).
CREATE FUNCTION planning_job_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk eerst intrekken via de werkvrijgave' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

REVOKE ALL ON work_request, work_request_status_history, job_order, job_order_status_history FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_release_context(uuid), work_request_guard(), job_order_guard(),
    work_request_history_guard(), job_order_history_guard(), work_request_history_required(), job_order_history_required(),
    production_order_open_work_guard(),
    planning_request_create(uuid,uuid,uuid,integer,text), planning_request_lock(uuid,integer),
    planning_request_update(uuid,integer,text,text), planning_request_cancel(uuid,integer,text),
    planning_job_create(uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer), planning_job_lock(uuid,integer),
    planning_job_update(uuid,integer,uuid,numeric,uuid,timestamptz,timestamptz,integer),
    planning_job_cancel(uuid,integer,text) FROM PUBLIC;
