-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Past deze batch in dit lot: zelfde product en geen recepten die samen zijn uitgesloten.
CREATE FUNCTION job_order_lot_match(p_job uuid,p_request uuid,p_order uuid,p_version uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF (SELECT product_id FROM production_order WHERE id=p_order) IS DISTINCT FROM
       (SELECT o.product_id FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request) THEN
        RAISE EXCEPTION 'Alle batches in een lot zijn van hetzelfde product' USING ERRCODE='23514';
    END IF;
    IF EXISTS (
        SELECT 1 FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
          JOIN recipe_compatibility_rule c ON (c.recipe_version_id=r.recipe_version_id AND c.other_recipe_version_id=p_version)
                                           OR (c.other_recipe_version_id=r.recipe_version_id AND c.recipe_version_id=p_version)
         WHERE j.work_request_id=p_request AND j.status<>'cancelled' AND j.id<>p_job) THEN
        RAISE EXCEPTION 'Receptrevisies zijn expliciet incompatibel binnen één lot' USING ERRCODE='23514';
    END IF;
END $$;
