-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- An absent decision or uncertain ordering cannot establish corruption.
CREATE OR REPLACE FUNCTION genealogy_exclusion(job job_order,request work_request,parent lot_control_recipe) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE completion job_order_status_history; formation work_request_status_history; rejection batch_besluit;
BEGIN
 SELECT * INTO completion FROM job_order_status_history WHERE job_order_id=job.id AND change_no=job.change_no;
 SELECT * INTO formation FROM work_request_status_history WHERE work_request_id=request.id AND change_no=request.change_no;
 SELECT * INTO rejection FROM batch_besluit WHERE batch_id=job.batch_id AND besluit='afgekeurd';
 IF (completion.job_order_id IS NOT NULL AND (completion.from_status,completion.to_status) IS DISTINCT FROM ('in_execution'::text,'completed'::text))
 OR (formation.work_request_id IS NOT NULL AND (formation.from_status,formation.to_status,formation.changed_by,formation.reason)
    IS DISTINCT FROM ('planned'::text,'lot_formed'::text,parent.formed_by,parent.deviation_reason))
 OR (rejection.id IS NOT NULL AND (EXISTS (SELECT FROM batch WHERE id=job.batch_id AND status<>'afgekeurd')
   OR EXISTS (SELECT FROM batch_besluit d WHERE d.batch_id=job.batch_id AND d.id<>rejection.id
              AND (d.besluit='afgekeurd' OR d.besloten_op>rejection.besloten_op)))) THEN RETURN 'inconsistent'; END IF;
 IF isfinite(completion.changed_at) AND isfinite(rejection.besloten_op) AND isfinite(parent.formed_at)
 AND isfinite(formation.changed_at) AND completion.changed_at<rejection.besloten_op
 AND rejection.besloten_op<parent.formed_at AND parent.formed_at<=formation.changed_at
 AND rejection.besloten_door IS NOT NULL AND btrim(rejection.reden)<>''
 AND EXISTS (SELECT FROM batch_besluit d WHERE d.batch_id=job.batch_id AND d.besluit='in_beoordeling'
             AND d.besloten_op<=rejection.besloten_op)
 THEN RETURN 'recorded'; END IF;
 RETURN 'unavailable';
END $$;
