-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Controle vooraf: met vrijgaverecht of met alleen het controlerecht (D155). Per batch zegt
-- may_release of deze persoon hem ook zelf kan vrijgeven; oudere schermen negeren dat veld (D18).
CREATE OR REPLACE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[]; area text; product uuid; may_release boolean;
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN work_request w ON w.id=j.work_request_id
                     JOIN production_order o ON o.id=w.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL)
                       OR authorization_permits(actor,'dispatch.preview',planning_area_code(w.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om de werkvrijgave te controleren; vrijgeven doet de ploegleider' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        SELECT planning_area_code(w.hierarchy_id),o.product_id INTO area,product
          FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=w.production_order_id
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
