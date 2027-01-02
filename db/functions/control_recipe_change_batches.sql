-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gestarte batches met Control Recipe waarvoor de lezer een wijziging mag aanvragen.
CREATE FUNCTION control_recipe_change_batches() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'job_order_code',j.code,
        'product_code',p.code,'control_recipe_code',cr.code,'current_revision',(SELECT revision FROM control_recipe_revision WHERE id=control_recipe_current_revision(b.id)),
        'open_change_id',(SELECT id FROM control_recipe_change x WHERE x.control_recipe_id=cr.id AND x.status='requested')) ORDER BY b.batchnummer)
      FROM control_recipe cr JOIN job_order j ON j.id=cr.job_order_id JOIN batch b ON b.id=cr.batch_id JOIN product p ON p.id=b.product_id
     WHERE j.status='in_execution' AND control_recipe_change_permits(actor,'control_recipe.change.request',j.id)),'[]'::jsonb);
END $$;
