-- Migratie 0165: werkvrijgave, batchnummer bij eerste vrijgave, intrekking, annulering,
-- collectieve vrijgave en omzeilingsbeveiliging (#119, D120, D121, D122).
-- Werkvrijgave is geen productiestart en geen kwaliteitsvrijgave.
SET search_path = fabriek, public;

-- Eén batch per job order; koppeling ontstaat bij de eerste vrijgave en wijzigt nooit meer.
ALTER TABLE job_order ADD COLUMN batch_id uuid UNIQUE REFERENCES batch(id);

-- ---------------------------------------------------------------------
-- Vrijgaveverzoek (ook collectief): één persoonlijke herauthenticatie, uitkomst per batch.
-- ---------------------------------------------------------------------
CREATE TABLE work_release_request (
    id uuid PRIMARY KEY,
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(requested_at)),
    rush boolean NOT NULL,
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    valid_until timestamptz CHECK (valid_until IS NULL OR isfinite(valid_until)),
    job_order_ids uuid[] NOT NULL CHECK (cardinality(job_order_ids) BETWEEN 1 AND 100),
    CHECK (NOT rush OR reason IS NOT NULL)
);

CREATE TABLE job_dispatch (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    dispatch_no integer NOT NULL CHECK (dispatch_no > 0),
    request_id uuid NOT NULL REFERENCES work_release_request(id),
    batch_id uuid NOT NULL REFERENCES batch(id),
    released_by uuid NOT NULL REFERENCES gebruiker(id),
    released_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(released_at)),
    valid_until timestamptz CHECK (valid_until IS NULL OR (isfinite(valid_until) AND valid_until > released_at)),
    rush boolean NOT NULL,
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    -- Exacte vrijgegeven inhoud van de job order.
    job_change_no integer NOT NULL CHECK (job_change_no >= 0),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    planned_quantity numeric NOT NULL,
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    planned_start timestamptz NOT NULL,
    planned_end timestamptz NOT NULL,
    UNIQUE (job_order_id, dispatch_no),
    UNIQUE (request_id, job_order_id),
    CHECK (NOT rush OR reason IS NOT NULL)
);
CREATE INDEX job_dispatch_batch_idx ON job_dispatch(batch_id);

CREATE TABLE job_dispatch_revocation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dispatch_id uuid NOT NULL UNIQUE REFERENCES job_dispatch(id),
    revoked_by uuid NOT NULL REFERENCES gebruiker(id),
    revoked_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(revoked_at)),
    reason text NOT NULL CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000)
);

-- Uitkomst per batch van ieder verzoek, ook de niet vrijgegeven batches.
CREATE TABLE work_release_request_item (
    request_id uuid NOT NULL REFERENCES work_release_request(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    outcome text NOT NULL CHECK (outcome IN ('released','blocked')),
    blockers text[] NOT NULL DEFAULT '{}',
    dispatch_id uuid UNIQUE REFERENCES job_dispatch(id),
    PRIMARY KEY (request_id, job_order_id),
    CHECK ((outcome = 'released') = (dispatch_id IS NOT NULL AND cardinality(blockers) = 0))
);

CREATE FUNCTION work_release_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Vrijgavebewijs is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER work_release_request_immutable BEFORE UPDATE OR DELETE ON work_release_request
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER job_dispatch_immutable BEFORE UPDATE OR DELETE ON job_dispatch
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER job_dispatch_revocation_immutable BEFORE UPDATE OR DELETE ON job_dispatch_revocation
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER work_release_request_item_immutable BEFORE UPDATE OR DELETE ON work_release_request_item
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();

-- De koppeling job order → batch wordt eenmalig gezet bij vrijgave en blijft daarna gelijk.
CREATE FUNCTION job_order_batch_link_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkvrijgave' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.batch_id IS NOT NULL AND NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
        RAISE EXCEPTION 'Batchkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.batch_id IS NULL AND NEW.batch_id IS NOT NULL AND NOT (OLD.status = 'planned' AND NEW.status = 'dispatched') THEN
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkvrijgave' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'dispatched' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Vrijgegeven job order zonder batch' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_batch_link_guard BEFORE INSERT OR UPDATE ON job_order
    FOR EACH ROW EXECUTE FUNCTION job_order_batch_link_guard();

-- Actieve vrijgave: de laatste, niet ingetrokken vrijgave van een job order.
CREATE FUNCTION job_order_active_dispatch(p_job uuid) RETURNS job_dispatch
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT d.* FROM job_dispatch d
     WHERE d.job_order_id = p_job AND NOT EXISTS (SELECT 1 FROM job_dispatch_revocation r WHERE r.dispatch_id = d.id)
     ORDER BY d.dispatch_no DESC LIMIT 1
$$;

-- ---------------------------------------------------------------------
-- D120: bestaande routes kunnen de werkvrijgave niet omzeilen.
-- Geldt voor iedere databasegebruiker; batches zonder job order blijven ongewijzigd.
-- ---------------------------------------------------------------------
CREATE FUNCTION batch_work_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij werkvrijgave en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe vrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkvrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) vrijgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Werkvrijgave van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor vrijgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER batch_02_work_release BEFORE UPDATE OR DELETE ON batch
    FOR EACH ROW EXECUTE FUNCTION batch_work_release_guard();

-- Planning annuleert geen werk dat al een batchnummer heeft; dat gaat via de werkvrijgave (wachtwoord).
CREATE OR REPLACE FUNCTION planning_job_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'planned' OR j.batch_id IS NOT NULL THEN
        RAISE EXCEPTION 'Vrijgegeven werk eerst intrekken of annuleren via de werkvrijgave' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

-- ---------------------------------------------------------------------
-- Validatie per job order (gestructureerde blokkades, geen wijziging).
-- ---------------------------------------------------------------------
CREATE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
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
    -- Effectief op het geplande begin, of nu als dat begin al voorbij is.
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    RETURN b;
END $$;

-- Vooraf zichtbaar welke batches wel en niet vrijgegeven kunnen worden (geen wachtwoord).
CREATE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[];
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN work_request w ON w.id=j.work_request_id
                     JOIN production_order o ON o.id=w.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        result:=result||jsonb_build_object('job_order_id',jid,'code',(SELECT code FROM job_order WHERE id=jid),
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b));
    END LOOP;
    RETURN jsonb_build_object('items',result);
END $$;

-- Volgend batchnummer: zelfde notatie, reeks en lock als de bestaande planning (plan_batches).
CREATE FUNCTION work_release_next_batchnumber() RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE jaar text:=to_char(current_date,'YYYY'); volgend integer;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(batchnummer,8)::int),0)+1 INTO volgend FROM batch WHERE batchnummer LIKE 'B-'||jaar||'-%';
    IF volgend>9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', jaar USING ERRCODE='54000'; END IF;
    RETURN 'B-'||jaar||'-'||lpad(volgend::text,4,'0');
END $$;

-- Persoonlijke herauthenticatie zoals 0123: denied/locked als retourwaarde, de API commit die.
CREATE FUNCTION work_release_authenticate(p_actor uuid,p_password text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE name text; login record;
BEGIN
    SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    SELECT * INTO login FROM inloggen(name,p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    RETURN 'ok';
END $$;

-- ---------------------------------------------------------------------
-- Werkvrijgave (één of meer batches). p_expected is de set die volgens de
-- voorafgaande controle vrijgegeven wordt; wijkt de uitkomst af, dan niets (40001).
-- Herhaling met hetzelfde verzoek-ID geeft de vastgelegde uitkomst, zonder nieuwe nummers.
-- ---------------------------------------------------------------------
CREATE FUNCTION work_release_confirmed(p_request uuid,p_jobs uuid[],p_expected uuid[],p_rush boolean,
    p_reason text,p_valid_until timestamptz,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
        INSERT INTO work_release_request_item(request_id,job_order_id,outcome,dispatch_id) VALUES (p_request,jid,'released',did);
        items:=items||jsonb_build_object('job_order_id',jid,'outcome','released','blockers','[]'::jsonb,'batchnummer',num);
    END LOOP;
    RETURN jsonb_build_object('status','completed','items',items);
END $$;

-- Gedeelde controle voor intrekken/annuleren van vrijgegeven werk.
CREATE FUNCTION work_release_revoke_lock(p_job uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT w2.* INTO w FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=w.id FOR UPDATE;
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
END $$;

CREATE FUNCTION work_release_revoke_confirmed(p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'dispatched' THEN RAISE EXCEPTION 'Alleen vrijgegeven werk wordt ingetrokken' USING ERRCODE='55000'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekking vereist een reden' USING ERRCODE='23514'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    d:=job_order_active_dispatch(p_job);
    INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
    UPDATE job_order SET status='planned',change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    RETURN jsonb_build_object('status','revoked','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id));
END $$;

-- Annuleren van werk met batchnummer: intrekken (indien vrijgegeven), job annuleren, batch laten vervallen.
CREATE FUNCTION work_release_cancel_confirmed(p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.batch_id IS NULL OR j.status NOT IN ('planned','dispatched') THEN
        RAISE EXCEPTION 'Alleen vrijgegeven of eerder vrijgegeven werk wordt zo geannuleerd' USING ERRCODE='55000';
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
    RETURN jsonb_build_object('status','cancelled','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id));
END $$;

CREATE TRIGGER job_dispatch_audit AFTER INSERT ON job_dispatch FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_dispatch_revocation_audit AFTER INSERT ON job_dispatch_revocation FOR EACH ROW EXECUTE FUNCTION log_config();

REVOKE ALL ON work_release_request, job_dispatch, job_dispatch_revocation, work_release_request_item FROM PUBLIC;
REVOKE ALL ON FUNCTION work_release_immutable(), job_order_batch_link_guard(), job_order_active_dispatch(uuid),
    batch_work_release_guard(), work_release_blockers(uuid,uuid), work_release_preview(uuid[]),
    work_release_next_batchnumber(), work_release_authenticate(uuid,text),
    work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text),
    work_release_revoke_lock(uuid,integer), work_release_revoke_confirmed(uuid,integer,text,text),
    work_release_cancel_confirmed(uuid,integer,text,text) FROM PUBLIC;
