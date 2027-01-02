-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Inhoud van een aanvraag onveranderlijk; alleen één keer van open naar gesloten; nooit verwijderen.
CREATE FUNCTION control_recipe_change_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Wijzigingsaanvragen worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (to_jsonb(NEW) - ARRAY['status','closed_by','closed_at','closed_reason']) IS DISTINCT FROM
       (to_jsonb(OLD) - ARRAY['status','closed_by','closed_at','closed_reason']) THEN
        RAISE EXCEPTION 'Een wijzigingsaanvraag is onveranderlijk; dien een aangepaste aanvraag in' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION control_recipe_change_guard(),control_recipe_change_permits(uuid,text,uuid),control_recipe_change_target(uuid,text,text,text),
    control_recipe_change_executed(uuid,jsonb),control_recipe_change_new_value(text,jsonb,jsonb),control_recipe_change_apply(uuid,uuid),
    control_recipe_change_recheck(uuid),control_recipe_change_request_confirmed(uuid,uuid,text,text,text,integer,jsonb,text,uuid,text),
    control_recipe_change_decision_lock(uuid,text,text,uuid),control_recipe_change_approve_confirmed(uuid,text,text,text),
    control_recipe_change_reject_confirmed(uuid,text,text,text,text),control_recipe_change_withdraw(uuid,text),
    control_recipe_change_json(uuid,uuid),control_recipe_change_reader(uuid,uuid),control_recipe_change_list(boolean),
    control_recipe_change_batches(),control_recipe_change_context(uuid) FROM PUBLIC;
