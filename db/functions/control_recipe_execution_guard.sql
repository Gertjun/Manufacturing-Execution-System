-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid; blocked text; moment timestamptz; occurrence uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    -- 0181: gedeeld slot; een keuze, wijziging of vasthouden (exclusief slot) en de start van een stap kruisen elkaar niet.
    IF TG_OP='INSERT' THEN PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        -- Moment van de handeling op het apparaat (offline wachtrij), anders nu; ouder dan 12 uur telt als nu.
        moment:=CASE WHEN heeft_apparaat_moment() THEN execution_offline_moment() ELSE clock_timestamp() END;
        -- U3/V4: tijdens vasthouden start geen nieuwe stap; een offline start van daarvóór telt wel.
        IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=NEW.batch_id AND h.released_at IS NULL AND h.held_at<=moment) THEN
            RAISE EXCEPTION 'De batch wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven' USING ERRCODE='55000';
        END IF;
        -- U2/V4: geen middel dat op het moment van de start geblokkeerd was.
        -- Capture resolves and validates the unique applicable phase; a rejected start rolls back the link.
        INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (NEW.id,rev);
        SELECT e.control_recipe_step_id INTO occurrence FROM control_recipe_execution_step e
          JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=NEW.id;
        IF occurrence IS NULL THEN
            blocked:=control_recipe_step_blocked_at(rev,NEW.processtap_id,moment);
        ELSE
            SELECT string_agg(DISTINCT e.equipment_code,', ') INTO blocked
              FROM control_recipe_equipment_for_scope(rev,control_recipe_occurrence_scope(occurrence)) e
             WHERE (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.equipment_id AND h.created_at<=moment
                     ORDER BY h.revision DESC LIMIT 1)='blocked';
        END IF;
        IF blocked IS NOT NULL THEN
            RAISE EXCEPTION 'Middel % is geblokkeerd; deze stap kan niet starten', blocked USING ERRCODE='55000';
        END IF;
        act:='start'; at:=coalesce(NEW.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.operator_id;
    ELSIF OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id THEN
        act:='complete'; at:=NEW.afgerond_op;
        SELECT revision_id INTO rev FROM control_recipe_execution_link WHERE stapregistratie_id=NEW.id;
        IF rev IS NULL THEN RETURN NULL; END IF;
        SELECT e.control_recipe_step_id INTO occurrence FROM control_recipe_execution_step e
          JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=NEW.id;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    ELSE
        RETURN NULL;
    END IF;
    FOR q IN SELECT p.* FROM control_recipe_personnel_requirement p WHERE p.revision_id=rev AND (p.element_code IS NULL OR CASE WHEN occurrence IS NOT NULL
              THEN p.element_code=ANY(control_recipe_occurrence_scope(occurrence))
              ELSE EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=rev AND s.element_code=p.element_code AND s.processtap_id=NEW.processtap_id) END) LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q.qualification_code USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q.qualification_code AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze handeling', q.qualification_description, q.qualification_code USING ERRCODE='42501';
        END IF;
        INSERT INTO control_recipe_qualification_check(stapregistratie_id,revision_id,personnel_requirement_id,performer_id,action,action_at,result,personnel_qualification_id)
        VALUES (NEW.id,rev,q.id,performer,act,at,
                CASE WHEN cardinality(q.planned_user_ids)>0 AND NOT performer=ANY(q.planned_user_ids) THEN 'qualified_not_planned' ELSE 'qualified' END,pq)
        ON CONFLICT (stapregistratie_id,personnel_requirement_id,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;
