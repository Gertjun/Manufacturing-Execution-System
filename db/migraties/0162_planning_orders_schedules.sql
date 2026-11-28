-- Migratie 0162: intern fundament productieorders en work schedules (#117.2, D120).
-- Alleen structuur en databaseregels; geen app-rechten, geen koppeling met legacy-planning.
SET search_path = fabriek, public;

-- Codes worden door de database uitgegeven: per soort en kalenderjaar (Europe/Amsterdam)
-- oplopend, onveranderlijk en nooit hergebruikt. Rijlock via INSERT ... ON CONFLICT.
CREATE TABLE planning_code_counter (
    prefix text NOT NULL CHECK (prefix IN ('PO','WS')),
    year integer NOT NULL CHECK (year BETWEEN 2000 AND 9999),
    last_no integer NOT NULL CHECK (last_no BETWEEN 1 AND 9999),
    PRIMARY KEY (prefix, year)
);

CREATE FUNCTION planning_issue_code(p_prefix text, p_at timestamptz) RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE y integer; n integer;
BEGIN
    IF p_at IS NULL OR NOT isfinite(p_at) THEN
        RAISE EXCEPTION 'Ongeldig tijdstip voor code' USING ERRCODE='22023';
    END IF;
    y := extract(year FROM (p_at AT TIME ZONE 'Europe/Amsterdam'))::integer;
    SELECT last_no INTO n FROM planning_code_counter WHERE prefix=p_prefix AND year=y FOR UPDATE;
    IF n >= 9999 THEN
        RAISE EXCEPTION 'Codes % voor % zijn op', p_prefix, y USING ERRCODE='54000';
    END IF;
    INSERT INTO planning_code_counter(prefix, year, last_no) VALUES (p_prefix, y, 1)
    ON CONFLICT (prefix, year) DO UPDATE SET last_no = planning_code_counter.last_no + 1
    RETURNING last_no INTO n;
    RETURN p_prefix || '-' || y || '-' || lpad(n::text, 4, '0');
END $$;

-- ---------------------------------------------------------------------
-- Productieorder: vraag (wat, hoeveel, wanneer gereed). Geen batch, geen recept.
-- ---------------------------------------------------------------------
CREATE TABLE production_order (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^PO-[0-9]{4}-[0-9]{4}$'),
    product_id uuid NOT NULL REFERENCES product(id),
    requested_quantity numeric NOT NULL
        CHECK (requested_quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) AND requested_quantity > 0),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    due_at timestamptz NOT NULL CHECK (isfinite(due_at)),
    priority integer NOT NULL CHECK (priority BETWEEN 1 AND 9),
    external_reference text CHECK (external_reference = btrim(external_reference) AND external_reference ~ '[^[:space:]]' AND length(external_reference) <= 100),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','released','closed','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id)
);
CREATE INDEX production_order_product_idx ON production_order(product_id);
CREATE INDEX production_order_open_due_idx ON production_order(due_at) WHERE status IN ('draft','released');

CREATE TABLE production_order_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    production_order_id uuid NOT NULL REFERENCES production_order(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('draft','released','closed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('draft','released','closed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (production_order_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'draft' AND change_no = 0)
        OR (from_status, to_status) IN (('draft','released'),('draft','cancelled'),('released','closed'),('released','cancelled'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

CREATE FUNCTION production_order_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Productieorder wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Ordercode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'draft' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe productieorder start als concept' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('PO', NEW.created_at);
        RETURN NEW;
    END IF;
    IF NEW.id <> OLD.id OR NEW.code <> OLD.code OR NEW.created_at <> OLD.created_at OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Identiteit van een productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status IN ('closed','cancelled') THEN
        RAISE EXCEPTION 'Afgesloten of geannuleerde productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    -- Wat er gevraagd wordt ligt vast zodra de order planbaar is.
    IF OLD.status <> 'draft' AND (NEW.product_id <> OLD.product_id OR NEW.requested_quantity <> OLD.requested_quantity
        OR NEW.measurement_unit_id <> OLD.measurement_unit_id) THEN
        RAISE EXCEPTION 'Product en hoeveelheid liggen vast na vrijgave voor planning' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
        (('draft','released'),('draft','cancelled'),('released','closed'),('released','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang productieorder' USING ERRCODE='22023';
    END IF;
    IF NEW.status IN ('closed','cancelled') AND (NEW.product_id, NEW.requested_quantity, NEW.measurement_unit_id, NEW.due_at,
        NEW.priority, NEW.external_reference, NEW.description) IS DISTINCT FROM (OLD.product_id, OLD.requested_quantity,
        OLD.measurement_unit_id, OLD.due_at, OLD.priority, OLD.external_reference, OLD.description) THEN
        RAISE EXCEPTION 'Afsluiten of annuleren wijzigt geen inhoud' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_guard
    BEFORE INSERT OR UPDATE OR DELETE ON production_order
    FOR EACH ROW EXECUTE FUNCTION production_order_guard();

-- Statushistorie is een keten: elke regel volgt de vorige op en beschrijft de actuele stand.
CREATE FUNCTION production_order_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; prev production_order_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503';
    END IF;
    SELECT * INTO prev FROM production_order_status_history
     WHERE production_order_id = NEW.production_order_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> o.status OR NEW.change_no <> o.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de productieorder' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_history_guard
    BEFORE INSERT OR UPDATE OR DELETE ON production_order_status_history
    FOR EACH ROW EXECUTE FUNCTION production_order_history_guard();

-- Bij commit moet iedere aanmaak en statuswijziging een passende historieregel hebben.
CREATE FUNCTION production_order_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur production_order%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM production_order WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM production_order_status_history
     WHERE production_order_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Productieorder % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM production_order_status_history
         WHERE production_order_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging productieorder % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER production_order_history_required
    AFTER INSERT OR UPDATE ON production_order DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION production_order_history_required();

-- ---------------------------------------------------------------------
-- Work schedule: gepubliceerde planning voor een gebied en periode.
-- Elke rij is een revisie; een nieuwe revisie vervangt de vorige expliciet.
-- ---------------------------------------------------------------------
CREATE TABLE work_schedule (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^WS-[0-9]{4}-[0-9]{4}$'),
    hierarchy_id uuid NOT NULL,
    hierarchy_level text NOT NULL CHECK (hierarchy_level IN ('area','cell')),
    period_from timestamptz NOT NULL CHECK (isfinite(period_from)),
    period_until timestamptz NOT NULL CHECK (isfinite(period_until)),
    revision integer NOT NULL CHECK (revision > 0),
    supersedes_id uuid REFERENCES work_schedule(id),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','superseded','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    FOREIGN KEY (hierarchy_id, hierarchy_level) REFERENCES equipment_hierarchy(id, level),
    CHECK (period_until > period_from),
    CHECK ((revision = 1) = (supersedes_id IS NULL)),
    CONSTRAINT work_schedule_published_no_overlap EXCLUDE USING gist
        (hierarchy_id WITH =, tstzrange(period_from, period_until, '[)') WITH &&) WHERE (status = 'published')
);
CREATE INDEX work_schedule_hierarchy_idx ON work_schedule(hierarchy_id, period_from);
-- Hoogstens één niet-geannuleerde opvolger per revisie; een geannuleerd concept blokkeert niets.
CREATE UNIQUE INDEX work_schedule_one_successor ON work_schedule(supersedes_id) WHERE supersedes_id IS NOT NULL AND status <> 'cancelled';

CREATE TABLE work_schedule_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    work_schedule_id uuid NOT NULL REFERENCES work_schedule(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('draft','published','superseded','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('draft','published','superseded','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (work_schedule_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'draft' AND change_no = 0)
        OR (from_status, to_status) IN (('draft','published'),('draft','cancelled'),('published','superseded'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

CREATE FUNCTION work_schedule_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE pred work_schedule%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Work schedule wordt niet verwijderd' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Schedulecode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'draft' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe schedule start als concept' USING ERRCODE='22023';
        END IF;
        IF NEW.supersedes_id IS NOT NULL THEN
            SELECT * INTO pred FROM work_schedule WHERE id = NEW.supersedes_id FOR UPDATE;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Onbekende vorige schedulerevisie' USING ERRCODE='23503';
            END IF;
            IF pred.status <> 'published' OR NEW.revision <> pred.revision + 1 OR NEW.hierarchy_id <> pred.hierarchy_id THEN
                RAISE EXCEPTION 'Nieuwe revisie volgt een gepubliceerde revisie van hetzelfde gebied op' USING ERRCODE='22023';
            END IF;
        END IF;
        NEW.code := planning_issue_code('WS', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.hierarchy_id, NEW.hierarchy_level, NEW.revision, NEW.supersedes_id, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.hierarchy_id, OLD.hierarchy_level, OLD.revision, OLD.supersedes_id, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit van een schedulerevisie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status <> 'draft' AND (NEW.period_from, NEW.period_until, NEW.description)
       IS DISTINCT FROM (OLD.period_from, OLD.period_until, OLD.description) THEN
        RAISE EXCEPTION 'Gepubliceerde schedule is bevroren; maak een nieuwe revisie' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
        (('draft','published'),('draft','cancelled'),('published','superseded')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work schedule' USING ERRCODE='22023';
    END IF;
    IF OLD.status IN ('superseded','cancelled') THEN
        RAISE EXCEPTION 'Vervangen of geannuleerde schedule is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_schedule_guard
    BEFORE INSERT OR UPDATE OR DELETE ON work_schedule
    FOR EACH ROW EXECUTE FUNCTION work_schedule_guard();

CREATE FUNCTION work_schedule_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; prev work_schedule_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT * INTO s FROM work_schedule WHERE id = NEW.work_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende work schedule' USING ERRCODE='23503';
    END IF;
    SELECT * INTO prev FROM work_schedule_status_history
     WHERE work_schedule_id = NEW.work_schedule_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> s.status OR NEW.change_no <> s.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de schedule' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_schedule_history_guard
    BEFORE INSERT OR UPDATE OR DELETE ON work_schedule_status_history
    FOR EACH ROW EXECUTE FUNCTION work_schedule_history_guard();

-- Bij commit: historie aanwezig, en vervangen alleen als de opvolger gepubliceerd is.
CREATE FUNCTION work_schedule_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_schedule%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_schedule WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_schedule_status_history
     WHERE work_schedule_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Schedule % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_schedule_status_history
         WHERE work_schedule_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging schedule % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF cur.status = 'superseded' AND NOT EXISTS (
        SELECT 1 FROM work_schedule WHERE supersedes_id = cur.id AND status = 'published') THEN
        RAISE EXCEPTION 'Schedule % is vervangen zonder gepubliceerde opvolger', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER work_schedule_history_required
    AFTER INSERT OR UPDATE ON work_schedule DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION work_schedule_history_required();

REVOKE ALL ON planning_code_counter, production_order, production_order_status_history,
    work_schedule, work_schedule_status_history FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_issue_code(text,timestamptz), production_order_guard(), production_order_history_guard(),
    production_order_history_required(), work_schedule_guard(), work_schedule_history_guard(),
    work_schedule_history_required() FROM PUBLIC;
