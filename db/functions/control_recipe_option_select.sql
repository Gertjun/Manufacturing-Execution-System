-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Klasse 1: de uitvoerder kiest een vooraf goedgekeurde keuze, vóór de start van de stap. Direct actief, geen goedkeuring.
CREATE FUNCTION control_recipe_option_select(p_id uuid,p_batch uuid,p_parameter text,p_option text,p_remark text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
        RAISE EXCEPTION 'Een uitvoeringskeuze kan alleen bij een vrijgegeven of gestarte batch' USING ERRCODE='55000';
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
END $$;
