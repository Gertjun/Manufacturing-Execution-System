-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_occurrence_start_selection(p_batch uuid,p_revision uuid,p_step uuid)
RETURNS integer LANGUAGE plpgsql VOLATILE
SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_recipe uuid; v_level text; v_attempt integer;
BEGIN
    SELECT id INTO v_recipe FROM control_recipe WHERE batch_id=p_batch FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen Control Recipe voor deze batch' USING ERRCODE='23514';
    END IF;
    IF p_revision IS NULL OR p_revision IS DISTINCT FROM control_recipe_current_revision(p_batch) THEN
        RAISE EXCEPTION 'Control Recipe-revisie is ondertussen gewijzigd' USING ERRCODE='40001';
    END IF;
    SELECT s.execution_level INTO v_level
      FROM control_recipe_step s JOIN control_recipe_revision r ON r.id=s.revision_id
     WHERE s.id=p_step AND s.revision_id=p_revision AND r.control_recipe_id=v_recipe
       AND s.processtap_id IS NOT NULL;
    IF NOT FOUND OR v_level IS DISTINCT FROM 'batch' THEN
        RAISE EXCEPTION 'Geen geldige batchtoepassing in deze Control Recipe-revisie' USING ERRCODE='23514';
    END IF;
    SELECT a.next_attempt INTO v_attempt FROM control_recipe_occurrence_attempts(p_step) a;
    IF v_attempt IS NULL THEN
        RAISE EXCEPTION 'Poginghistorie van deze toepassing is niet eenduidig' USING ERRCODE='55000';
    END IF;
    RETURN v_attempt;
END $$;

COMMENT ON FUNCTION control_recipe_occurrence_start_selection(uuid,uuid,uuid) IS
'Interne selectie onder exclusief CR-slot tot transactie-einde; geen starttoestemming. Bestaande route, autorisatie, pogingindex en vrijgavepoort blijven actief.';
REVOKE ALL ON FUNCTION control_recipe_occurrence_start_selection(uuid,uuid,uuid) FROM PUBLIC;
