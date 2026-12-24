-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Goedkeuren; na de laatste vereiste goedkeuring hercontrole en activering in dezelfde transactie.
CREATE FUNCTION control_recipe_change_approve_confirmed(p_change uuid,p_role text,p_fingerprint text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text; why text; rev uuid; missing text[];
BEGIN
    actor:=execution_transaction_actor();
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by) VALUES (c.id,p_role,'approved',c.fingerprint,actor);
    missing:=ARRAY(SELECT r FROM unnest(c.required_approvals) r WHERE NOT EXISTS
        (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND a.approval_role=r AND a.decision='approved') ORDER BY r);
    IF cardinality(missing)>0 THEN RETURN jsonb_build_object('status','approved','missing',to_jsonb(missing)); END IF;
    why:=control_recipe_change_recheck(c.id);
    IF why IS NOT NULL THEN
        UPDATE control_recipe_change SET status='expired',closed_by=actor,closed_at=clock_timestamp(),closed_reason=why WHERE id=c.id;
        RETURN jsonb_build_object('status','expired','reason',why);
    END IF;
    rev:=control_recipe_change_apply(c.id,actor);
    UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=c.id;
    RETURN jsonb_build_object('status','activated','revision',(SELECT revision FROM control_recipe_revision WHERE id=rev));
END $$;
