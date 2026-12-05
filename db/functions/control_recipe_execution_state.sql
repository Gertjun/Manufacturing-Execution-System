-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Lezen: wie de batch mag uitvoeren of vasthouden, of planning leest.
CREATE FUNCTION control_recipe_execution_state(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; b uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT c.batch_id INTO b FROM control_recipe c WHERE c.job_order_id=p_job;
    IF b IS NULL THEN RETURN NULL; END IF;
    IF NOT (control_recipe_change_permits(actor,'execution.hold',p_job) OR control_recipe_change_permits(actor,'execution.start',p_job)
            OR control_recipe_change_permits(actor,'planning.read',p_job)) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch te lezen' USING ERRCODE='42501';
    END IF;
    RETURN control_recipe_execution_state_json(b);
END $$;
