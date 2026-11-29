-- Migratie 0170: auditcorrectie werkvrijgave (#119, integrale audit fase 5).
-- Voor een batch buiten de eigen vrijgavebevoegdheid alleen 'no_permission', geen code of status.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
    RETURN b||planning_resource_findings(p_job,true);
END $$;

CREATE OR REPLACE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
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
        result:=result||jsonb_build_object('job_order_id',jid,
            'code',CASE WHEN b=ARRAY['no_permission'] THEN NULL ELSE (SELECT code FROM job_order WHERE id=jid) END,
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b));
    END LOOP;
    RETURN jsonb_build_object('items',result);
END $$;
