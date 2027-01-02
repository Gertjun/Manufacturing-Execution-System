-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Persoonlijke planningsfuncties (reguliere planning, geen wachtwoord; D121).
-- Scope: product van de order en gebied van het work request in één grantcontrole.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_request_create(p_order uuid,p_hierarchy uuid,p_norm_release uuid,p_nominal integer,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; lvl text; actor uuid; target work_request%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_order FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.order.manage',p_hierarchy,o.product_id);
    INSERT INTO work_request(production_order_id,hierarchy_id,hierarchy_level,norm_recipe_release_id,nominal_batch_count,description,created_by)
    VALUES (p_order,p_hierarchy,lvl,p_norm_release,p_nominal,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;
