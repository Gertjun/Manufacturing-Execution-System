-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Aanvragen binnen de eigen scope (aanvragers en beoordelaars).
CREATE FUNCTION control_recipe_change_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_change_json(c.id,actor) ORDER BY c.requested_at DESC,c.id)
      FROM control_recipe_change c WHERE (NOT coalesce(p_open_only,true) OR c.status='requested')
       AND control_recipe_change_reader(actor,c.job_order_id)),'[]'::jsonb);
END $$;
