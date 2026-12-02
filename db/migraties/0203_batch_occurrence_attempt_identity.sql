-- WP5.2b: exacte toepassingsidentiteit vóór registratiecontrole; 0188 blijft de vrijgavepoort.
SET search_path = fabriek, public;

ALTER TABLE stapregistratie
    ADD COLUMN control_recipe_step_id uuid REFERENCES control_recipe_step(id),
    ADD COLUMN procedural_element_id uuid REFERENCES recipe_procedural_element(id),
    ADD CONSTRAINT stapreg_batchtoepassing CHECK (
        (control_recipe_step_id IS NULL AND procedural_element_id IS NULL) OR
        (control_recipe_step_id IS NOT NULL AND procedural_element_id IS NOT NULL
            AND batch_id IS NOT NULL AND lot_id IS NULL));
COMMENT ON COLUMN stapregistratie.control_recipe_step_id IS
    'Exacte Control Recipe-stapsnapshot bij expliciete batchstart; NULL voor compatibiliteit en lot.';
COMMENT ON COLUMN stapregistratie.procedural_element_id IS
    'Stabiele MBR-toepassing binnen de batch, ook na een Control Recipe-revisiewissel.';

-- Bestaande rijen blijven in de compatibiliteitsindex. De startcontrole overbrugt beide
-- categorieën onder batchslot met opgeslagen bewijs; een ontbrekende mapping wordt niet ingevuld.
CREATE UNIQUE INDEX stapreg_uniek_batchtoepassing ON stapregistratie(batch_id,procedural_element_id,poging)
    WHERE procedural_element_id IS NOT NULL;
DROP INDEX stapreg_uniek_batch;
CREATE UNIQUE INDEX stapreg_uniek_batch ON stapregistratie(processtap_id,batch_id,poging)
    WHERE batch_id IS NOT NULL AND procedural_element_id IS NULL;

CREATE FUNCTION control_recipe_repeats_step(p_revision uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step WHERE revision_id=p_revision AND processtap_id IS NOT NULL
                   GROUP BY processtap_id HAVING count(*)>1)
$$;

-- De exacte 0190-koppeling moet bij de registratie horen. Bij expliciete registraties
-- moet ze ook overeenkomen met de rij zelf. Een afgeleide kandidaat uit 0189 telt niet.
CREATE VIEW control_recipe_registration_attempt AS
SELECT a.id AS registration_id,a.batch_id,a.processtap_id,a.poging,a.status,
       x.occurrence_id AS procedural_element_id
FROM stapregistratie a
LEFT JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
LEFT JOIN control_recipe_step_occurrence x
  ON x.control_recipe_step_id=e.control_recipe_step_id AND x.batch_id=a.batch_id
     AND x.processtap_id=a.processtap_id AND l.revision_id=x.revision_id
     AND (a.control_recipe_step_id IS NULL OR
          (a.control_recipe_step_id=e.control_recipe_step_id AND a.procedural_element_id=x.occurrence_id))
WHERE a.batch_id IS NOT NULL;
COMMENT ON VIEW control_recipe_registration_attempt IS
    'Batchpogingen met logische toepassing uit expliciete identiteit of exacte 0190-link; onbekende historie blijft NULL.';

CREATE OR REPLACE FUNCTION control_recipe_occurrence_attempts(p_step uuid)
RETURNS TABLE(registration_count bigint,max_attempt integer,next_attempt integer,unresolved_history boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT a.n,a.last_attempt,
           CASE WHEN NOT a.unresolved AND a.n=a.distinct_n AND a.n=coalesce(a.last_attempt,0)
                THEN coalesce(a.last_attempt,0)+1 END,
           a.unresolved
    FROM control_recipe_step_occurrence t
    CROSS JOIN LATERAL (
        SELECT count(*) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS n,
               count(DISTINCT h.poging) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS distinct_n,
               max(h.poging) FILTER (WHERE h.procedural_element_id=t.occurrence_id) AS last_attempt,
               count(*) FILTER (WHERE h.procedural_element_id IS NULL)>0 AS unresolved
          FROM control_recipe_registration_attempt h
         WHERE h.batch_id=t.batch_id
           AND (h.procedural_element_id=t.occurrence_id OR h.processtap_id=t.processtap_id)
    ) a
    WHERE t.control_recipe_step_id=p_step
$$;

-- Exacte voorgangercontrole voor de interne, herhaalde route. Herbewerkingsopdrachten
-- gebruiken nog processtapcodes en zijn voor zo'n route geblokkeerd.
CREATE FUNCTION control_recipe_occurrence_done(p_batch uuid,p_step uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (
        SELECT 1 FROM control_recipe_step_occurrence s
        JOIN control_recipe_registration_attempt a ON a.batch_id=s.batch_id AND a.procedural_element_id=s.occurrence_id
        CROSS JOIN LATERAL control_recipe_occurrence_attempts(s.control_recipe_step_id) h
        WHERE s.control_recipe_step_id=p_step AND s.batch_id=p_batch AND h.next_attempt IS NOT NULL
          AND a.poging=h.max_attempt AND a.status='afgerond'
          AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id=a.registration_id AND k.status<>'vrijgegeven'))
$$;

CREATE OR REPLACE FUNCTION start_geplande_batch() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_batch batch%ROWTYPE; v_revision uuid; v_step control_recipe_step%ROWTYPE; v_eerste uuid; v_eerste_snapshot uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NEW; END IF;
    SELECT * INTO v_batch FROM batch WHERE id=NEW.batch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
    -- De baseline wijzigt onder batchslot. Net als bij MOC komt het job-orderslot vóór het CR-slot.
    PERFORM 1 FROM job_order WHERE batch_id=NEW.batch_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE;
    v_revision:=control_recipe_current_revision(NEW.batch_id);

    IF NEW.control_recipe_step_id IS NOT NULL OR NEW.procedural_element_id IS NOT NULL THEN
        SELECT s.* INTO v_step FROM control_recipe_step s
          JOIN control_recipe_revision r ON r.id=s.revision_id
          JOIN control_recipe c ON c.id=r.control_recipe_id AND c.batch_id=NEW.batch_id
          JOIN recipe_procedural_element p ON p.id=s.procedural_element_id AND p.recipe_version_id=r.recipe_version_id
         WHERE s.id=NEW.control_recipe_step_id AND p.kind='phase';
        IF NOT FOUND OR NEW.lot_id IS NOT NULL
           OR v_step.procedural_element_id IS DISTINCT FROM NEW.procedural_element_id
           OR v_step.processtap_id IS DISTINCT FROM NEW.processtap_id
           OR v_step.execution_level IS DISTINCT FROM 'batch' THEN
            RAISE EXCEPTION 'Ongeldige batchtoepassingsidentiteit' USING ERRCODE='23514';
        END IF;
        IF v_step.revision_id IS DISTINCT FROM v_revision THEN
            RAISE EXCEPTION 'Control Recipe-revisie is ondertussen gewijzigd' USING ERRCODE='40001';
        END IF;
    ELSE
        IF control_recipe_repeats_step(v_revision) THEN
            RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
        END IF;
        -- Een oude client mag dezelfde eenduidige toepassing vervolgen. Wisseling van
        -- logische identiteit of terugval naar een route zonder exact bewijs is een conflict.
        IF EXISTS (
            SELECT 1 FROM stapregistratie a
             WHERE a.batch_id=NEW.batch_id AND a.processtap_id=NEW.processtap_id
               AND a.procedural_element_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=v_revision
                   AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch'
                   AND s.procedural_element_id=a.procedural_element_id)
        ) THEN
            RAISE EXCEPTION 'Processtapcode past niet bij eerder vastgelegde batchtoepassing' USING ERRCODE='23514';
        END IF;
    END IF;

    IF v_batch.status='gepland' THEN
        IF NEW.control_recipe_step_id IS NOT NULL AND control_recipe_repeats_step(v_revision) THEN
            SELECT x.control_recipe_step_id,x.processtap_id INTO v_eerste_snapshot,v_eerste
              FROM control_recipe_occurrence_route(v_revision) x
              JOIN control_recipe_step s ON s.id=x.control_recipe_step_id AND s.execution_level='batch'
             ORDER BY x.plek LIMIT 1;
        ELSE
            v_eerste:=batch_route_eerste(NEW.batch_id);
        END IF;
        IF NEW.processtap_id IS DISTINCT FROM v_eerste OR
           (v_eerste_snapshot IS NOT NULL AND v_eerste_snapshot IS DISTINCT FROM NEW.control_recipe_step_id) THEN
            RAISE EXCEPTION 'Deze batch is gepland en nog niet gestart; begin met %',
                (SELECT code FROM processtap WHERE id=v_eerste);
        END IF;
        UPDATE batch SET status='in_productie' WHERE id=NEW.batch_id;
        IF NEW.control_recipe_step_id IS NOT NULL THEN
            SELECT s.id INTO NEW.control_recipe_step_id
              FROM control_recipe_step s
             WHERE s.revision_id=control_recipe_current_revision(NEW.batch_id)
               AND s.procedural_element_id=NEW.procedural_element_id
               AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch';
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Batchtoepassing ontbreekt in de startbaseline' USING ERRCODE='23514';
            END IF;
        END IF;
    ELSIF v_batch.status='vervallen' THEN
        RAISE EXCEPTION 'Deze batch is vervallen en kan niet starten';
    END IF;
    UPDATE batch SET gestart_op=coalesce(gestart_op,NEW.gestart_op) WHERE id=NEW.batch_id AND gestart_op IS NULL;
    RETURN NEW;
END $$;

DO $wp5$
DECLARE def text; nieuw text; r record;
BEGIN
    -- Behoud ook de wijzigingen uit 0185 in de bestaande registratiecontrole.
    FOR r IN SELECT * FROM (VALUES
        ('v_opdracht    herbewerking%ROWTYPE;', $new$v_opdracht    herbewerking%ROWTYPE;
    v_next_attempt integer;
    v_revision uuid;
    v_repeated boolean := false;
    v_previous_snapshot uuid;
    v_own_open boolean;$new$),
        ('    -- Volgnummer van de poging.
    IF NEW.batch_id IS NOT NULL THEN', $new$    -- Expliciete pogingen volgen de toepassing en het exacte historische bewijs.
    IF NEW.control_recipe_step_id IS NOT NULL THEN
        SELECT s.revision_id INTO STRICT v_revision FROM control_recipe_step s WHERE s.id=NEW.control_recipe_step_id;
        v_repeated:=control_recipe_repeats_step(v_revision);
        SELECT a.next_attempt INTO v_next_attempt FROM control_recipe_occurrence_attempts(NEW.control_recipe_step_id) a;
        IF v_next_attempt IS NULL THEN
            RAISE EXCEPTION 'Poginghistorie van deze toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        v_max_poging:=nullif(v_next_attempt-1,0);
    ELSIF NEW.batch_id IS NOT NULL THEN$new$),
        ('    IF FOUND THEN
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN', $new$    IF v_repeated AND (FOUND OR NEW.herbewerking_start OR NEW.poging>1) THEN
        RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen is nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF FOUND THEN
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN$new$),
        ('    -- Niets openzetten als dezelfde stap nog open staat.', $new$    -- Interne herhaalde route: processtapcode identificeert de positie en open poging niet.
    IF v_repeated THEN
        SELECT EXISTS (SELECT 1 FROM control_recipe_registration_attempt a WHERE a.batch_id=NEW.batch_id
                        AND a.procedural_element_id=NEW.procedural_element_id AND a.status='open') INTO v_own_open;
        IF v_own_open THEN
            RAISE EXCEPTION 'Deze staptoepassing staat nog open' USING ERRCODE='55000';
        END IF;
        SELECT p.control_recipe_step_id INTO v_previous_snapshot
          FROM control_recipe_occurrence_route(v_revision) p
          JOIN control_recipe_occurrence_route(v_revision) x ON x.control_recipe_step_id=NEW.control_recipe_step_id
          JOIN control_recipe_step s ON s.id=p.control_recipe_step_id
          JOIN processtap d ON d.id=p.processtap_id
         WHERE p.required AND p.plek<x.plek AND (s.execution_level='batch' OR d.niveau='batch')
         ORDER BY p.plek DESC LIMIT 1;
        IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_step s WHERE s.id=v_previous_snapshot AND s.execution_level='batch'
        ) THEN
            RAISE EXCEPTION 'Uitvoeringsniveau van vorige verplichte toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        IF v_previous_snapshot IS NOT NULL AND NOT control_recipe_occurrence_done(NEW.batch_id,v_previous_snapshot) THEN
            RAISE EXCEPTION 'Vorige verplichte batchtoepassing moet eerst afgerond en vrijgegeven zijn' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;

    -- Niets openzetten als dezelfde stap nog open staat.$new$)
    ) AS a(oud,nieuw) LOOP
        def:=pg_get_functiondef('fabriek.controleer_stapregistratie()'::regprocedure);
        nieuw:=replace(def,r.oud,r.nieuw);
        IF nieuw=def THEN RAISE EXCEPTION '0203: registratiecontroleanker ontbreekt: %',r.oud; END IF;
        EXECUTE nieuw;
    END LOOP;

    def:=pg_get_functiondef('fabriek.bewaak_stapregistratie()'::regprocedure);
    nieuw:=replace(def,
        '(NEW.processtap_id, NEW.batch_id, NEW.lot_id, NEW.poging) IS DISTINCT FROM
       (OLD.processtap_id, OLD.batch_id, OLD.lot_id, OLD.poging)',
        '(NEW.processtap_id, NEW.batch_id, NEW.lot_id, NEW.poging, NEW.control_recipe_step_id, NEW.procedural_element_id) IS DISTINCT FROM
       (OLD.processtap_id, OLD.batch_id, OLD.lot_id, OLD.poging, OLD.control_recipe_step_id, OLD.procedural_element_id)');
    IF nieuw=def THEN RAISE EXCEPTION '0203: onveranderlijkheidsanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;

CREATE OR REPLACE FUNCTION control_recipe_execution_step_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE candidate uuid; candidates bigint; status text;
BEGIN
    SELECT a.control_recipe_step_id INTO STRICT candidate FROM stapregistratie a WHERE a.id=NEW.stapregistratie_id;
    IF candidate IS NOT NULL THEN
        -- 0190 controleert dat de expliciete snapshot bij de vastgelegde revisie hoort.
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id) VALUES (NEW.id,candidate);
        RETURN NULL;
    END IF;
    SELECT o.control_recipe_step_id,o.candidate_count,o.resolution INTO STRICT candidate,candidates,status
      FROM control_recipe_execution_occurrence o WHERE o.stapregistratie_id=NEW.stapregistratie_id;
    IF status='resolved' AND candidates=1 THEN
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id) VALUES (NEW.id,candidate);
    ELSIF status<>'unresolved' OR candidates<>0 OR EXISTS (
        SELECT 1 FROM control_recipe_step_occurrence o WHERE o.revision_id=NEW.revision_id
    ) THEN
        RAISE EXCEPTION 'Geen eenduidige staptoepassing in vastgelegde Control Recipe-revisie (%)',status
            USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

-- De additieve startkern laat zowel expliciete als compatibele starts dezelfde triggers
-- en onmiddellijke afronding van een keuringsstap doorlopen.
CREATE FUNCTION start_stap_registreer(p_stap uuid,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,
    p_id uuid,p_poging integer,p_snapshot uuid,p_toepassing uuid)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_reg uuid;
BEGIN
    INSERT INTO stapregistratie (id,processtap_id,batch_id,lot_id,poging,pc_id,operator_id,
                                control_recipe_step_id,procedural_element_id)
    VALUES (coalesce(p_id,gen_random_uuid()),p_stap,p_batch,p_lot,p_poging,p_pc,p_operator,p_snapshot,p_toepassing)
    RETURNING id INTO v_reg;
    IF (SELECT soort FROM processtap WHERE id=p_stap)='keuring' THEN
        PERFORM rond_stap_af(v_reg,p_operator,p_pc);
    END IF;
    RETURN v_reg;
END $$;

CREATE OR REPLACE FUNCTION start_stap(p_stapcode text,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_stap uuid; v_poging integer;
BEGIN
    SELECT id INTO v_stap FROM processtap WHERE code=p_stapcode;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %',p_stapcode; END IF;
    SELECT coalesce(max(poging),0)+1 INTO v_poging FROM stapregistratie
     WHERE processtap_id=v_stap AND (batch_id=p_batch OR lot_id=p_lot);
    RETURN start_stap_registreer(v_stap,p_batch,p_lot,p_pc,p_operator,p_id,v_poging,NULL,NULL);
END $$;

DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.control_recipe_occurrence_start(uuid,uuid,uuid,uuid,uuid,uuid)'::regprocedure);
    nieuw:=replace(def,
        '    v_attempt:=control_recipe_occurrence_start_selection(p_batch,p_revision,p_step);',
        '    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    v_attempt:=control_recipe_occurrence_start_selection(p_batch,p_revision,p_step);');
    IF nieuw=def THEN RAISE EXCEPTION '0203: selectieanker ontbreekt'; END IF;
    def:=nieuw;
    nieuw:=replace(def,
        '    -- Gebruik de bestaande persoonlijke route inclusief startbaseline en alle triggers.
    v_reg:=execution_step_start(v_step.code,p_batch,NULL,p_pc,p_operator,p_id);',
        '    v_reg:=start_stap_registreer(v_step.id,p_batch,NULL,p_pc,p_operator,p_id,v_attempt,p_step,v_occurrence);');
    IF nieuw=def THEN RAISE EXCEPTION '0203: startanker ontbreekt'; END IF;
    def:=nieuw;
    nieuw:=replace(def,'     WHERE a.id=v_reg;', '     WHERE a.id=v_reg AND a.control_recipe_step_id=s.id AND a.procedural_element_id=v_occurrence;');
    IF nieuw=def THEN RAISE EXCEPTION '0203: startpostconditie ontbreekt'; END IF;
    EXECUTE nieuw;

    -- De bestaande smalle runtime-interface blijft gesloten voor herhaalde routes.
    -- Bewaar exacte replay vóór deze nieuwe-startcontrole.
    def:=pg_get_functiondef('fabriek.execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)'::regprocedure);
    nieuw:=replace(def, '    reg:=control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);',
        '    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=p_batch FOR UPDATE;
    IF control_recipe_repeats_step(control_recipe_current_revision(p_batch)) THEN
        RAISE EXCEPTION ''Herhaalde staptoepassingen zijn nog niet vrijgegeven'' USING ERRCODE=''55000'';
    END IF;
    reg:=control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);');
    IF nieuw=def THEN RAISE EXCEPTION '0203: runtimeanker ontbreekt'; END IF;
    EXECUTE nieuw;

    -- De bestaande codegebaseerde afronding kan een interne herhaalde route niet afsluiten.
    def:=pg_get_functiondef('fabriek.control_recipe_phases_complete(uuid)'::regprocedure);
    nieuw:=replace(def,'    SELECT EXISTS (SELECT 1 FROM control_recipe_step',
        '    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND EXISTS (SELECT 1 FROM control_recipe_step');
    IF nieuw=def THEN RAISE EXCEPTION '0203: afrondingsanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;

REVOKE ALL ON control_recipe_registration_attempt FROM PUBLIC;
REVOKE ALL ON FUNCTION control_recipe_repeats_step(uuid),control_recipe_occurrence_done(uuid,uuid),
    start_stap_registreer(uuid,uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON control_recipe_registration_attempt FROM mes_app;
        REVOKE ALL ON FUNCTION control_recipe_repeats_step(uuid),control_recipe_occurrence_done(uuid,uuid),
            start_stap_registreer(uuid,uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid) FROM mes_app;
    END IF;
END $$;
