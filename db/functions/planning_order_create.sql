-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Productieorders: reguliere planningshandelingen, geen wachtwoord (D121).
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_order_create(p_product uuid,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target production_order%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM product WHERE id=p_product AND actief) THEN
        RAISE EXCEPTION 'Onbekend of uitgezet product' USING ERRCODE='23503';
    END IF;
    actor:=planning_actor('planning.order.manage',NULL,p_product);
    INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,external_reference,description,created_by)
    VALUES (p_product,p_quantity,p_unit,p_due,p_priority,nullif(btrim(p_external),''),coalesce(p_description,''),actor)
    RETURNING * INTO target;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;
