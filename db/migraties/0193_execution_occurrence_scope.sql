-- Migratie 0193: WP5.2b, middelen, instructies en kwalificaties per exacte staptoepassing.
-- 0188 blijft actief: geen herhaalde processtappen vrijgeven; legacy zonder snapshot behoudt gedrag.
SET search_path = fabriek, public;

CREATE FUNCTION control_recipe_occurrence_scope(p_step uuid) RETURNS text[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT e.id,e.parent_id,e.code,e.recipe_version_id
          FROM control_recipe_step s JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
          JOIN control_recipe_revision r ON r.id=s.revision_id AND r.recipe_version_id=e.recipe_version_id
         WHERE s.id=p_step
        UNION
        SELECT e.id,e.parent_id,e.code,e.recipe_version_id FROM up
          JOIN recipe_procedural_element e ON e.id=up.parent_id AND e.recipe_version_id=up.recipe_version_id)
    SELECT coalesce(array_agg(DISTINCT code ORDER BY code),'{}') FROM up
$$;

CREATE FUNCTION control_recipe_equipment_for_scope(p_rev uuid,p_scope text[])
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT q.code,e.code,(x->>'equipment_id')::uuid,x->>'equipment_code',
           coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=(x->>'equipment_id')::uuid
                      ORDER BY h.revision DESC LIMIT 1),'available')
      FROM control_recipe_revision v CROSS JOIN LATERAL jsonb_array_elements(v.equipment) x
      JOIN recipe_equipment_requirement q ON q.recipe_version_id=v.recipe_version_id AND q.code=x->>'requirement_code'
      JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE v.id=p_rev AND e.code=ANY(p_scope)
$$;

CREATE OR REPLACE FUNCTION control_recipe_step_equipment(p_rev uuid,p_stap uuid)
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT * FROM control_recipe_equipment_for_scope(p_rev,control_recipe_step_scope(p_rev,p_stap))
$$;

CREATE FUNCTION control_recipe_registration_equipment(p_reg uuid)
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT m.* FROM control_recipe_execution_link l
      JOIN stapregistratie a ON a.id=l.stapregistratie_id
      LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      CROSS JOIN LATERAL control_recipe_equipment_for_scope(l.revision_id,
          CASE WHEN e.execution_link_id IS NOT NULL THEN control_recipe_occurrence_scope(e.control_recipe_step_id)
               ELSE control_recipe_step_scope(l.revision_id,a.processtap_id) END) m
     WHERE l.stapregistratie_id=p_reg
$$;

CREATE OR REPLACE FUNCTION control_recipe_step_instructions(p_reg uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',
           CASE WHEN e.execution_link_id IS NOT NULL THEN i->>'element_code'=x.element_code
                ELSE EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=l.revision_id AND s.processtap_id=r.processtap_id
                    AND s.element_code=i->>'element_code') END,
           (i->>'position')::integer,i->>'text',(i->>'confirmation_required')::boolean
      FROM stapregistratie r JOIN control_recipe_execution_link l ON l.stapregistratie_id=r.id
      JOIN control_recipe_revision v ON v.id=l.revision_id
      LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      LEFT JOIN control_recipe_step x ON x.id=e.control_recipe_step_id
      CROSS JOIN LATERAL jsonb_array_elements(v.instructions) i
     WHERE r.id=p_reg AND i->>'element_code'=ANY(CASE WHEN e.execution_link_id IS NOT NULL THEN control_recipe_occurrence_scope(e.control_recipe_step_id)
                  ELSE control_recipe_step_scope(l.revision_id,r.processtap_id) END)
$$;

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

-- Behoud de parameterselectie uit 0191; verander alleen de middelenprojectie.
DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.control_recipe_registration(uuid)'::regprocedure);
    nieuw:=replace(def,
        'control_recipe_step_equipment(r.id,(SELECT processtap_id FROM stapregistratie WHERE id=p_reg))',
        'control_recipe_registration_equipment(p_reg)');
    IF nieuw=def THEN RAISE EXCEPTION '0193: middelenprojectieanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;

REVOKE ALL ON FUNCTION control_recipe_occurrence_scope(uuid),control_recipe_equipment_for_scope(uuid,text[]),control_recipe_registration_equipment(uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_occurrence_scope(uuid),control_recipe_equipment_for_scope(uuid,text[]),control_recipe_registration_equipment(uuid) FROM mes_app;
    END IF;
END $$;
