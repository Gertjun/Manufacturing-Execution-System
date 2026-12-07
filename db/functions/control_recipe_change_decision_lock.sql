-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gedeelde controle voor goedkeuren en afwijzen: open, exacte vingerafdruk, eigen rol, geen zelfgoedkeuring.
CREATE FUNCTION control_recipe_change_decision_lock(p_change uuid,p_role text,p_fingerprint text,p_actor uuid) RETURNS control_recipe_change
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende wijzigingsaanvraag' USING ERRCODE='23503'; END IF;
    PERFORM 1 FROM job_order WHERE id=c.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=c.control_recipe_id FOR UPDATE;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF p_role IS NULL OR p_role NOT IN ('engineering','quality') THEN RAISE EXCEPTION 'Kies namens wie je beslist' USING ERRCODE='22023'; END IF;
    IF NOT control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||p_role,c.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele goedkeuringsbevoegdheid (%) voor deze aanvraag', p_role USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    IF NOT p_role=ANY(c.required_approvals) THEN
        RAISE EXCEPTION 'Voor deze aanvraag is geen goedkeuring namens % nodig', p_role USING ERRCODE='22023';
    END IF;
    IF p_fingerprint IS DISTINCT FROM c.fingerprint THEN
        RAISE EXCEPTION 'De aanvraag wijkt af van wat je hebt bekeken; bekijk haar opnieuw' USING ERRCODE='40001';
    END IF;
    IF c.requested_by=p_actor THEN RAISE EXCEPTION 'Een eigen aanvraag keur je niet zelf goed of af' USING ERRCODE='42501'; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND decided_by=p_actor) THEN
        RAISE EXCEPTION 'Iedere goedkeuring komt van een andere persoon' USING ERRCODE='42501';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND approval_role=p_role) THEN
        RAISE EXCEPTION 'Namens % is al beslist', p_role USING ERRCODE='55000';
    END IF;
    RETURN c;
END $$;
