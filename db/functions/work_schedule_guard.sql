-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
