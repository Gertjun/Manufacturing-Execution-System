-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION rework_application_choices(batch_number text)
RETURNS TABLE(step_code text, application jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.processtap_code,
           CASE WHEN p.state='done' AND NOT control_recipe_repeats_step(r.id) AND b.status='in_productie' THEN
               jsonb_build_object('revision_id',r.id,'snapshot_id',s.id,'registration_id',p.last_registration_id)
           END
      FROM batch b JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id)
      JOIN control_recipe_step s ON s.revision_id=r.id AND s.execution_level='batch'
      LEFT JOIN control_recipe_occurrence_progress(b.id,r.id) p ON p.snapshot_id=s.id
     WHERE b.batchnummer=batch_number AND b.status='in_productie' AND rework_order_permission(execution_transaction_actor(),b.id,NULL)
$$;

REVOKE ALL ON FUNCTION rework_application_choices(text),
    occurrence_rework_order_confirmed(text,text,uuid,uuid,uuid,text,uuid,text) FROM PUBLIC;
