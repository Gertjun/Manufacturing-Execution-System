-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Keuzelijsten voor planning: vrijgegeven receptrevisies van een product en planbare gebieden.
CREATE FUNCTION planning_references(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF NOT planning_can_read(actor,NULL,p_product) AND NOT EXISTS (SELECT 1 FROM resource_area_scope sc
         WHERE planning_can_read(actor,sc.hierarchy_id,p_product)) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor dit product' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object(
        'releases',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'recipe_code',m.code,'revision',v.revision,
                'effective_from',r.effective_from,'withdrawn',EXISTS(SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=r.id),
                'nominal_batch_count',l.nominal_batch_count,'reference_quantity',f.reference_quantity::text,
                'measurement_unit_id',f.reference_unit_id,'unit',u.symbol) ORDER BY m.code,v.revision)
            FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
            LEFT JOIN recipe_lot_rule l ON l.recipe_version_id=v.id LEFT JOIN recipe_formula f ON f.recipe_version_id=v.id
            LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id
           WHERE m.product_id=p_product),'[]'),
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name,'level',h.level) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level IN ('area','cell') AND planning_can_read(actor,h.id,p_product)),'[]'));
END $$;
