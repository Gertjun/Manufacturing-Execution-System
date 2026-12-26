-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.recipe_execution_bindings_list(p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,'direct_lot',recipe_is_direct_lot(v.id),
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam,'execution_level',b.execution_level) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',r.plek,'default_level',s.niveau,'forms_lot',s.is_lot_stap) ORDER BY r.plek)
            FROM route(product) r JOIN processtap s ON s.id=r.processtap_id),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen,'measured_by',f.gemeten_door,
              'step_lower',sl.lower_limit::text,'step_upper',sl.upper_limit::text) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN route(product) r ON r.processtap_id=f.processtap_id CROSS JOIN LATERAL step_field_limit(f.id,product) sl WHERE f.actief),'[]'::jsonb),
        -- D185: per receptfase en meetveld of er een vastgelegde grens is.
        'field_limits',COALESCE((SELECT jsonb_agg(jsonb_build_object('procedural_element_id',b.procedural_element_id,'veld_id',f.id,
              'state',recipe_field_limit_state(v.id,b.procedural_element_id,f.id)) ORDER BY b.processtap_code,f.volgnummer)
            FROM recipe_step_binding b JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief WHERE b.recipe_version_id=v.id),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $function$;
