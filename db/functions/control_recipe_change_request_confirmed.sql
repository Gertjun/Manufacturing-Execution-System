-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
