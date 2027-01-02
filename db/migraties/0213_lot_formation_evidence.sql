-- WP5.3: preview and formation use the same completed jobs and exact recipe evidence.
SET search_path=fabriek,public;

CREATE FUNCTION work_request_lot_batch_evidence(request_id uuid)
RETURNS TABLE(batch_id uuid, batch_number text, batch_status text, job_code text, job_status text,
              sequence_no integer, control_code text, revision integer, revision_id uuid, recipe_version_id uuid,
              recipe_release_id uuid, ready boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.id,b.batchnummer,b.status,j.code,j.status,j.sequence,c.code,r.revision,r.id,r.recipe_version_id,r.recipe_release_id,
           CASE WHEN j.status='completed' AND b.status='in_productie' AND b.lot_id IS NULL
                     AND b.product_id=o.product_id AND release.id IS NOT NULL
                THEN batch_klaar_voor_lot(b.id) ELSE false END
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id
      JOIN job_order j ON j.work_request_id=w.id AND j.status<>'cancelled'
      LEFT JOIN batch b ON b.id=j.batch_id
      LEFT JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
      LEFT JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id) AND r.control_recipe_id=c.id
      LEFT JOIN recipe_release release ON release.id=j.recipe_release_id AND release.id=r.recipe_release_id
                                     AND release.recipe_version_id=r.recipe_version_id
     WHERE w.id=request_id
$$;

REVOKE ALL ON FUNCTION work_request_lot_batch_evidence(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION work_request_lot_preview(p_wr uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH evidence AS MATERIALIZED (SELECT * FROM work_request_lot_batch_evidence(p_wr))
    SELECT jsonb_build_object('work_request_id',w.id,'code',w.code,'product',p.code,
        'nominal_batch_count',w.nominal_batch_count,'status',w.status,
        'approval_required',coalesce(lr.deviation_approval_required,false),
        'batches',coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,
                    'job_status',e.job_status,'batch_status',e.batch_status,'ready',e.ready) ORDER BY e.sequence_no) FROM evidence e),'[]'::jsonb),
        'blockers',to_jsonb(array_remove(ARRAY[
            CASE WHEN w.status<>'planned' THEN 'not_open' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status IN ('planned','dispatched','in_execution')) THEN 'job_orders_open' END,
            CASE WHEN NOT EXISTS (SELECT 1 FROM evidence e WHERE e.ready) THEN 'no_completed_batch' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed'
                               AND e.batch_status IS DISTINCT FROM 'afgekeurd' AND NOT e.ready) THEN 'batch_not_ready' END
        ],NULL)))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN product p ON p.id=o.product_id
      LEFT JOIN recipe_release rr ON rr.id=w.norm_recipe_release_id
      LEFT JOIN recipe_lot_rule lr ON lr.recipe_version_id=rr.recipe_version_id
     WHERE w.id=p_wr
$$;

DO $formation$
DECLARE edit record; definition text; updated text;
BEGIN
    definition := pg_get_functiondef('fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)'::regprocedure);
    FOR edit IN SELECT * FROM (VALUES
      ($old$wn integer; vers uuid[];$old$, $new$wn integer; vers uuid[]; batch_composition jsonb;$new$),
      ($old$    actor:=execution_transaction_actor();$old$,
       $new$    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;$new$),
      ($old$    -- Herhaling (zelfde lot-ID): de vastgelegde uitkomst, zonder nieuwe gegevens.
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
$old$, ''),
      ($old$    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;$old$,
       $new$    -- Same lock order as work release, completion and rework: batch before job.
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id
                        JOIN stapregistratie r ON r.lot_id=l.id AND r.id=p_registratie AND r.poging=1
                        JOIN processtap s ON s.id=r.processtap_id AND s.is_lot_stap
                        WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot of een andere lotregistratie' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=w.id) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;$new$),
      ($old$    SELECT array_agg(b.id ORDER BY j.sequence),array_agg(DISTINCT r.recipe_version_id) INTO ids,vers
      FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN control_recipe c ON c.batch_id=b.id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id)
     WHERE j.work_request_id=w.id AND j.status='completed' AND b.status='in_productie';
    PERFORM 1 FROM batch WHERE id=ANY(ids) ORDER BY id FOR UPDATE;$old$,
       $new$    SELECT array_agg(e.batch_id ORDER BY e.sequence_no),array_agg(DISTINCT e.recipe_version_id),
           jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,'control_recipe_code',e.control_code,
               'revision',e.revision,'master_recipe_version_id',e.recipe_version_id,'control_recipe_revision_id',e.revision_id,
               'recipe_release_id',e.recipe_release_id) ORDER BY e.sequence_no)
      INTO ids,vers,batch_composition
      FROM work_request_lot_batch_evidence(w.id) e WHERE e.ready;$new$),
      ($old$        (SELECT jsonb_agg(jsonb_build_object('batchnummer',b.batchnummer,'job_order_code',j.code,'control_recipe_code',c.code,
                'revision',r.revision,'master_recipe_version_id',r.recipe_version_id) ORDER BY j.sequence)
           FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN control_recipe c ON c.batch_id=b.id
           JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id) WHERE b.id=ANY(ids)),$old$,
       $new$        batch_composition,$new$)
    ) AS edits(anchor,replacement) LOOP
        updated := replace(definition,edit.anchor,edit.replacement);
        IF updated=definition THEN RAISE EXCEPTION 'Lot formation: expected anchor missing in %', edit.anchor; END IF;
        definition := updated;
    END LOOP;
    EXECUTE definition;
END $formation$;
