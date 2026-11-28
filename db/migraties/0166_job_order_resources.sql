-- Migratie 0166: middelen, personeel en capaciteit per job order (#118.2–118.4).
-- Planning mag waarschuwen; werkvrijgave toetst. Geen fysieke reservering, geen
-- personeelsrooster als bewijs van inzet (D32/D76), geen automatische toewijzing.
SET search_path = fabriek, public;

CREATE TABLE job_order_equipment_plan (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    recipe_equipment_requirement_id uuid NOT NULL REFERENCES recipe_equipment_requirement(id),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    removed_by uuid REFERENCES gebruiker(id),
    removed_at timestamptz CHECK (removed_at IS NULL OR isfinite(removed_at)),
    CHECK ((removed_by IS NULL) = (removed_at IS NULL))
);
CREATE UNIQUE INDEX job_order_equipment_plan_active ON job_order_equipment_plan(job_order_id, recipe_equipment_requirement_id, equipment_id)
    WHERE removed_at IS NULL;
CREATE INDEX job_order_equipment_plan_equipment ON job_order_equipment_plan(equipment_id) WHERE removed_at IS NULL;

CREATE TABLE job_order_personnel_plan (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    recipe_personnel_requirement_id uuid NOT NULL REFERENCES recipe_personnel_requirement(id),
    -- Optioneel benoemd persoon; leeg = geplande behoefte zonder naam.
    user_id uuid REFERENCES gebruiker(id),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    removed_by uuid REFERENCES gebruiker(id),
    removed_at timestamptz CHECK (removed_at IS NULL OR isfinite(removed_at)),
    CHECK ((removed_by IS NULL) = (removed_at IS NULL))
);
CREATE UNIQUE INDEX job_order_personnel_plan_person ON job_order_personnel_plan(job_order_id, recipe_personnel_requirement_id, user_id)
    WHERE removed_at IS NULL AND user_id IS NOT NULL;

-- Geldige kwalificatie op een moment (zelfde regels als autorisatie, D101).
CREATE FUNCTION planning_qualified(p_user uuid,p_qualification text,p_at timestamptz) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM gebruiker u WHERE u.id=p_user AND u.actief AND NOT u.gedeeld)
       AND EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id=p_user AND q.qualification_code=p_qualification
                    AND q.valid_from<=p_at AND (q.valid_until IS NULL OR p_at<q.valid_until) AND q.revoked_at IS NULL)
$$;

-- Ligt het middel in het gebied van het work request (zelfde knooppunt of daaronder)?
CREATE FUNCTION planning_equipment_in_area(p_equipment uuid,p_hierarchy uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT h.id,h.parent_id FROM equipment e JOIN equipment_hierarchy h ON h.id=e.hierarchy_id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id FROM equipment_hierarchy h JOIN up ON h.id=up.parent_id
    )
    SELECT EXISTS (SELECT 1 FROM up WHERE id=p_hierarchy)
$$;

CREATE FUNCTION job_order_equipment_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; ctx record; req recipe_equipment_requirement%ROWTYPE; active integer;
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
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_equipment_requirement WHERE id=NEW.recipe_equipment_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Middelenvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF req.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment
        WHERE equipment_id=NEW.equipment_id AND equipment_class_id=req.equipment_class_id) THEN
        RAISE EXCEPTION 'Middel hoort niet bij de vereiste middelklasse' USING ERRCODE='23514';
    END IF;
    IF NOT planning_equipment_in_area(NEW.equipment_id,w.hierarchy_id) THEN
        RAISE EXCEPTION 'Middel ligt buiten het gebied van het lot' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_equipment_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_equipment_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal middelen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_equipment_plan_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_equipment_plan
    FOR EACH ROW EXECUTE FUNCTION job_order_equipment_plan_guard();

CREATE FUNCTION job_order_personnel_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_personnel_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Personeelsplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Personeel van vrijgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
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
END $$;
CREATE TRIGGER job_order_personnel_plan_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_personnel_plan
    FOR EACH ROW EXECUTE FUNCTION job_order_personnel_plan_guard();

CREATE TRIGGER job_order_equipment_plan_audit AFTER INSERT OR UPDATE ON job_order_equipment_plan FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_order_personnel_plan_audit AFTER INSERT OR UPDATE ON job_order_personnel_plan FOR EACH ROW EXECUTE FUNCTION log_config();

-- Een planwijziging is een wijziging van de job order (teller), zodat vrijgavebewijs
-- (job_change_no) de exacte bezetting aanwijst.
CREATE FUNCTION planning_job_touch(p_job uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    j:=planning_job_lock(p_job,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    RETURN n;
END $$;

CREATE FUNCTION planning_job_assign_equipment(p_job uuid,p_expected integer,p_requirement uuid,p_equipment uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
    n:=planning_job_touch(p_job,p_expected);
    INSERT INTO job_order_equipment_plan(job_order_id,recipe_equipment_requirement_id,equipment_id,created_by)
    VALUES (p_job,p_requirement,p_equipment,execution_transaction_actor()) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'change_no',n);
END $$;

CREATE FUNCTION planning_job_unassign_equipment(p_plan uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE job uuid; n integer;
BEGIN
    SELECT job_order_id INTO job FROM job_order_equipment_plan WHERE id=p_plan;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middelplanning' USING ERRCODE='23503'; END IF;
    n:=planning_job_touch(job,p_expected);
    UPDATE job_order_equipment_plan SET removed_at=clock_timestamp(),removed_by=execution_transaction_actor() WHERE id=p_plan;
    RETURN n;
END $$;

CREATE FUNCTION planning_job_assign_personnel(p_job uuid,p_expected integer,p_requirement uuid,p_user uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
    n:=planning_job_touch(p_job,p_expected);
    INSERT INTO job_order_personnel_plan(job_order_id,recipe_personnel_requirement_id,user_id,created_by)
    VALUES (p_job,p_requirement,p_user,execution_transaction_actor()) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'change_no',n);
END $$;

CREATE FUNCTION planning_job_unassign_personnel(p_plan uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE job uuid; n integer;
BEGIN
    SELECT job_order_id INTO job FROM job_order_personnel_plan WHERE id=p_plan;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende personeelsplanning' USING ERRCODE='23503'; END IF;
    n:=planning_job_touch(job,p_expected);
    UPDATE job_order_personnel_plan SET removed_at=clock_timestamp(),removed_by=execution_transaction_actor() WHERE id=p_plan;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------
-- Middelen- en personeelstoets per job order. p_dispatch=false geeft planningswaarschuwingen
-- (inclusief overlap met nog niet vrijgegeven werk); true geeft vrijgaveblokkades.
-- Onbekende capaciteit blijft onbekend en is nooit 'voldoende'.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_resource_findings(p_job uuid,p_dispatch boolean) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; f text[]:='{}'; r record; s jsonb; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN '{}'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    at:=greatest(j.planned_start,clock_timestamp());
    IF EXISTS (SELECT 1 FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'equipment_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'personnel_missing');
    END IF;
    FOR r IN SELECT p.equipment_id,q.equipment_class_id,q.minimum_capacity,q.capacity_unit_id,q.capacity_property_definition_id
               FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
              WHERE p.job_order_id=j.id AND p.removed_at IS NULL LOOP
        IF (SELECT status FROM equipment_status_history WHERE equipment_id=r.equipment_id ORDER BY revision DESC LIMIT 1)='blocked'
           AND NOT 'equipment_blocked'=ANY(f) THEN
            f:=array_append(f,'equipment_blocked');
        END IF;
        IF r.minimum_capacity IS NOT NULL THEN
            IF r.capacity_property_definition_id IS NULL THEN
                s:=jsonb_build_object('status','unknown');
            ELSE
                s:=equipment_suitability(r.equipment_id,r.equipment_class_id,r.capacity_property_definition_id,
                    r.capacity_unit_id,'minimum',r.minimum_capacity,true);
            END IF;
            IF s->>'status'='unsuitable' AND NOT 'capacity_insufficient'=ANY(f) THEN f:=array_append(f,'capacity_insufficient');
            ELSIF s->>'status'='unknown' AND NOT 'capacity_unknown'=ANY(f) THEN f:=array_append(f,'capacity_unknown');
            END IF;
        END IF;
        -- Overlap: bij planning met al het open werk; bij vrijgave alleen met vrijgegeven of lopend werk.
        IF EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status IN ('dispatched','in_execution')) AND NOT 'equipment_conflict'=ANY(f) THEN
            f:=array_append(f,'equipment_conflict');
        ELSIF NOT p_dispatch AND EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status='planned') AND NOT 'equipment_overlap'=ANY(f) THEN
            f:=array_append(f,'equipment_overlap');
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL
                  AND NOT planning_qualified(p.user_id,q.qualification_code,at)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    RETURN f;
END $$;

-- Planningswaarschuwingen voor bevoegde lezers; geen besluit, geen wijziging.
CREATE FUNCTION planning_job_warnings(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT x.* INTO w FROM job_order j JOIN work_request x ON x.id=j.work_request_id WHERE j.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    PERFORM planning_actor('planning.read',w.hierarchy_id,product);
    RETURN jsonb_build_object('job_order_id',p_job,'warnings',to_jsonb(planning_resource_findings(p_job,false)));
END $$;

-- Vrijgaveblokkades uitbreiden met middelen en personeel (0165 blijft verder ongewijzigd).
CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        b:=array_append(b,'no_permission');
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
    RETURN b||planning_resource_findings(p_job,true);
END $$;

REVOKE ALL ON job_order_equipment_plan, job_order_personnel_plan FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_qualified(uuid,text,timestamptz), planning_equipment_in_area(uuid,uuid),
    job_order_equipment_plan_guard(), job_order_personnel_plan_guard(), planning_job_touch(uuid,integer),
    planning_job_assign_equipment(uuid,integer,uuid,uuid), planning_job_unassign_equipment(uuid,integer),
    planning_job_assign_personnel(uuid,integer,uuid,uuid), planning_job_unassign_personnel(uuid,integer),
    planning_resource_findings(uuid,boolean), planning_job_warnings(uuid) FROM PUBLIC;
