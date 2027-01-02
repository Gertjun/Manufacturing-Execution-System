-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_change_reject_confirmed(p_change uuid,p_role text,p_fingerprint text,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Afwijzen vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by,reason) VALUES (c.id,p_role,'rejected',c.fingerprint,actor,btrim(p_reason));
    UPDATE control_recipe_change SET status='rejected',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','rejected');
END $$;
