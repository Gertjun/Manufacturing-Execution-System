-- Migratie 0197: interne atomaire start met expliciete toepassingsidentiteit.
-- Bestaande route, vrijgaveblokkade 0188 en unieke pogingindex blijven actief.
SET search_path = fabriek, public;

CREATE FUNCTION control_recipe_occurrence_start(p_batch uuid,p_revision uuid,p_step uuid,
    p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql VOLATILE
SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_step processtap%ROWTYPE; v_occurrence uuid; v_attempt integer;
    v_reg uuid; v_actual record;
BEGIN
    v_actor:=execution_transaction_actor();
    IF p_id IS NULL THEN RAISE EXCEPTION 'Registratie-ID vereist' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT s.* INTO v_step FROM processtap s JOIN control_recipe_step x ON x.processtap_id=s.id
     WHERE x.id=p_step AND s.actief AND NOT s.is_lot_stap;
    IF NOT FOUND OR v_step.niveau IS DISTINCT FROM 'batch' THEN
        RAISE EXCEPTION 'Geen geldige batchprocesstap' USING ERRCODE='23514';
    END IF;
    -- Zelfde slotvolgorde als de bestaande persoonlijke route: batch vóór CR.
    PERFORM execution_step_permission(v_actor,p_batch,NULL,
        CASE WHEN v_step.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
    v_attempt:=control_recipe_occurrence_start_selection(p_batch,p_revision,p_step);
    SELECT procedural_element_id INTO STRICT v_occurrence FROM control_recipe_step WHERE id=p_step;
    -- Gebruik de bestaande persoonlijke route inclusief startbaseline en alle triggers.
    v_reg:=execution_step_start(v_step.code,p_batch,NULL,p_pc,p_operator,p_id);
    SELECT a.poging,a.batch_id,a.processtap_id,a.operator_id,a.pc_id,
           s.procedural_element_id,s.execution_level,l.revision_id,r.control_recipe_id
      INTO v_actual
      FROM stapregistratie a
      JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
      JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      JOIN control_recipe_step s ON s.id=e.control_recipe_step_id AND s.revision_id=l.revision_id
      JOIN control_recipe_revision r ON r.id=l.revision_id
     WHERE a.id=v_reg;
    IF NOT FOUND OR v_reg IS DISTINCT FROM p_id
       OR v_actual.batch_id IS DISTINCT FROM p_batch
       OR v_actual.processtap_id IS DISTINCT FROM v_step.id
       OR v_actual.operator_id IS DISTINCT FROM p_operator
       OR v_actual.pc_id IS DISTINCT FROM p_pc
       OR v_actual.procedural_element_id IS DISTINCT FROM v_occurrence
       OR v_actual.execution_level IS DISTINCT FROM 'batch'
       OR v_actual.poging IS DISTINCT FROM v_attempt
       OR v_actual.revision_id IS DISTINCT FROM control_recipe_current_revision(p_batch)
       OR v_actual.control_recipe_id IS DISTINCT FROM
          (SELECT control_recipe_id FROM control_recipe_revision WHERE id=p_revision) THEN
        RAISE EXCEPTION 'Startregistratie wijkt af van geselecteerde staptoepassing of poging' USING ERRCODE='23514';
    END IF;
    RETURN v_reg;
END $$;
COMMENT ON FUNCTION control_recipe_occurrence_start(uuid,uuid,uuid,uuid,uuid,uuid) IS
'Interne atomaire batchstart; bestaande persoonlijke controles en vrijgavepoort blijven actief. Geen runtimegrant of offline replay-interface.';
REVOKE ALL ON FUNCTION control_recipe_occurrence_start(uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_occurrence_start(uuid,uuid,uuid,uuid,uuid,uuid) FROM mes_app;
    END IF;
END $$;
