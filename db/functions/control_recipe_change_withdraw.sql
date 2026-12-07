-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Intrekken door de aanvrager zelf, met reden.
CREATE FUNCTION control_recipe_change_withdraw(p_change uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Intrekken vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF NOT FOUND OR c.requested_by IS DISTINCT FROM actor OR NOT control_recipe_change_permits(actor,'control_recipe.change.request',c.job_order_id) THEN
        RAISE EXCEPTION 'Alleen de aanvrager trekt een aanvraag in' USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    UPDATE control_recipe_change SET status='withdrawn',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','withdrawn');
END $$;
