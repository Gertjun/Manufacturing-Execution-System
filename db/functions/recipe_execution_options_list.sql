-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Persoonlijk conceptbeheer (zelfde slot en wijzigingsteller als overige receptinhoud).
CREATE FUNCTION recipe_execution_options_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'adjustable_instruction_ids',COALESCE((SELECT jsonb_agg(a.instruction_id ORDER BY a.instruction_id) FROM recipe_instruction_adjustment a WHERE a.recipe_version_id=v.id),'[]'::jsonb),
        'options',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',o.id,'parameter_id',o.parameter_id,'parameter_code',p.code,'code',o.code,'name',o.name,
              'target_value',o.target_value::text,'tolerance_lower',o.tolerance_lower::text,'tolerance_upper',o.tolerance_upper::text,
              'process_lower',o.process_lower::text,'process_upper',o.process_upper::text) ORDER BY p.code,o.code)
            FROM recipe_execution_option o JOIN recipe_parameter p ON p.id=o.parameter_id WHERE o.recipe_version_id=v.id),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $$;
