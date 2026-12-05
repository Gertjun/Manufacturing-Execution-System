-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_transition_sources(p_request uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('request_id',w.id,'request_change_no',w.change_no,
        'original_release_id',w.norm_recipe_release_id,'product_id',o.product_id,
        'jobs',coalesce((
            SELECT jsonb_agg(jsonb_build_object('job_id',j.id,'job_change_no',j.change_no,
                'job_status',j.status,'batch_id',b.id,'batch_status',b.status,
                'job_release_id',j.recipe_release_id,'revision_id',r.id,
                'revision_release_id',r.recipe_release_id,'recipe_version_id',r.recipe_version_id)
                ORDER BY j.sequence,j.id)
              FROM job_order j LEFT JOIN batch b ON b.id=j.batch_id
              LEFT JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
              LEFT JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id) AND r.control_recipe_id=c.id
              AND EXISTS (SELECT 1 FROM recipe_release rr WHERE rr.id=r.recipe_release_id AND rr.recipe_version_id=r.recipe_version_id)
             WHERE j.work_request_id=w.id AND j.status<>'cancelled'
        ),'[]'::jsonb))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request
$$;

REVOKE ALL ON FUNCTION work_request_lot_transition_sources(uuid),
    work_request_lot_transition_permitted(uuid,text,uuid),
    work_request_lot_transition_confirm(uuid,uuid,uuid,jsonb,text,text) FROM PUBLIC;
