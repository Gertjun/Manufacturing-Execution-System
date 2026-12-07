-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
