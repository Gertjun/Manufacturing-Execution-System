-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Invoerscherm: batches die in deze stap nog moeten starten, met de keuzes van hun parameters in deze stap.
CREATE FUNCTION control_recipe_options_for_step(p_stap text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batch_id',c.batch_id,'batchnummer',b.batchnummer,'control_recipe_code',c.code,
            'revision',r.revision,'open_change',EXISTS (SELECT 1 FROM control_recipe_change x WHERE x.control_recipe_id=c.id AND x.status='requested'),
            'parameters',(SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'unit',p.unit,
                    'current',(SELECT jsonb_object_agg(l.category,jsonb_build_object('target_value',l.target_value::text,'lower_value',l.lower_value::text,
                          'upper_value',l.upper_value::text)) FROM control_recipe_parameter_limit l
                         WHERE l.parameter_id=p.id AND l.category IN ('target','operating_tolerance','process_limit')),
                    'chosen',(SELECT x.new_value->>'option_code' FROM control_recipe_change x JOIN control_recipe_revision xr ON xr.change_id=x.id
                         WHERE x.control_recipe_id=c.id AND x.item_kind='execution_option' AND x.item_code=p.code AND x.status='activated'
                           AND xr.revision>(SELECT max(revision) FROM control_recipe_revision WHERE control_recipe_id=c.id AND baseline='release')
                         ORDER BY xr.revision DESC LIMIT 1),
                    'options',(SELECT jsonb_agg(jsonb_build_object('code',o.code,'name',o.name,'limits',o.limits) ORDER BY o.code)
                         FROM control_recipe_execution_option o WHERE o.revision_id=r.id AND o.parameter_code=p.code)) ORDER BY p.code)
                FROM control_recipe_parameter p JOIN control_recipe_step s ON s.revision_id=r.id AND s.element_code=p.element_code
               WHERE p.revision_id=r.id AND s.processtap_code=p_stap
                 AND EXISTS (SELECT 1 FROM control_recipe_execution_option o WHERE o.revision_id=r.id AND o.parameter_code=p.code))) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
        JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
       WHERE j.status IN ('dispatched','in_execution') AND control_recipe_change_permits(actor,'execution.start',j.id)
         AND EXISTS (SELECT 1 FROM control_recipe_execution_option o JOIN control_recipe_step s ON s.revision_id=r.id AND s.element_code=o.element_code
                      WHERE o.revision_id=r.id AND s.processtap_code=p_stap)
         AND NOT EXISTS (SELECT 1 FROM stapregistratie sr JOIN processtap ps ON ps.id=sr.processtap_id WHERE sr.batch_id=c.batch_id AND ps.code=p_stap)),'[]'::jsonb);
END $$;
