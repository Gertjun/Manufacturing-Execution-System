-- D192/D193 (K12, bevindingen 78, 92, 95 en #191): een tikfout in een meting van Kwaliteit herstellen met twee personen, geen
-- vrijgave zolang er iets openstaat, na het besluit geen andere waarde meer, en een vrijwillige toelichting bij een afwijking.
SET search_path=fabriek,public;

CREATE TABLE measurement_correction_request (
    id uuid PRIMARY KEY,
    value_id uuid NOT NULL REFERENCES waarde(id),
    registration_id uuid NOT NULL REFERENCES stapregistratie(id),
    field_id uuid NOT NULL REFERENCES veld(id),
    setting numeric,
    measured numeric NOT NULL,
    reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 500),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    pc_id uuid REFERENCES pc(id)
);
CREATE INDEX measurement_correction_request_registration ON measurement_correction_request(registration_id,field_id);
CREATE INDEX measurement_correction_request_value ON measurement_correction_request(value_id);

CREATE TABLE measurement_correction_decision (
    request_id uuid PRIMARY KEY REFERENCES measurement_correction_request(id),
    decision text NOT NULL CHECK (decision IN ('accepted','rejected','withdrawn')),
    reason text CHECK (length(reason)<=500),
    decided_by uuid NOT NULL REFERENCES gebruiker(id),
    decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    replacement_value_id uuid UNIQUE REFERENCES waarde(id),
    CHECK ((decision='accepted')=(replacement_value_id IS NOT NULL)),
    CHECK (decision<>'rejected' OR length(btrim(coalesce(reason,'')))>=3)
);

CREATE TABLE measurement_note (
    id uuid PRIMARY KEY,
    value_id uuid NOT NULL REFERENCES waarde(id),
    note text NOT NULL CHECK (length(btrim(note)) BETWEEN 3 AND 500),
    written_by uuid NOT NULL REFERENCES gebruiker(id),
    written_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX measurement_note_value ON measurement_note(value_id,written_at);

CREATE FUNCTION measurement_evidence_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Meldingen, besluiten en toelichtingen bij metingen blijven bewaard' USING ERRCODE='55000';
END $$;
CREATE TRIGGER measurement_correction_request_immutable BEFORE UPDATE OR DELETE ON measurement_correction_request FOR EACH ROW EXECUTE FUNCTION measurement_evidence_immutable();
CREATE TRIGGER measurement_correction_decision_immutable BEFORE UPDATE OR DELETE ON measurement_correction_decision FOR EACH ROW EXECUTE FUNCTION measurement_evidence_immutable();
CREATE TRIGGER measurement_note_immutable BEFORE UPDATE OR DELETE ON measurement_note FOR EACH ROW EXECUTE FUNCTION measurement_evidence_immutable();
CREATE TRIGGER measurement_correction_request_truncate BEFORE TRUNCATE ON measurement_correction_request FOR EACH STATEMENT EXECUTE FUNCTION measurement_evidence_immutable();
CREATE TRIGGER measurement_correction_decision_truncate BEFORE TRUNCATE ON measurement_correction_decision FOR EACH STATEMENT EXECUTE FUNCTION measurement_evidence_immutable();
CREATE TRIGGER measurement_note_truncate BEFORE TRUNCATE ON measurement_note FOR EACH STATEMENT EXECUTE FUNCTION measurement_evidence_immutable();

-- Bevoegd voor het product van de registratie en, bij een lot, voor alle batches daarin.
CREATE FUNCTION measurement_permits(p_actor uuid,p_permission text,p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,NULL,r.product_id,NULL)
               AND (r.lot_id IS NULL OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
                    AND authorization_permits(p_actor,p_permission,NULL,b.product_id,NULL) IS NOT TRUE))
          FROM stapregistratie r WHERE r.id=p_registration),false)
$$;

-- Een kwaliteitswaarde mag alleen veranderen zolang er niet over is beslist. Vergrendelt de keuring en de registratie
-- in dezelfde volgorde als een keuringsbesluit, zodat besluit en wijziging elkaar niet kunnen passeren.
CREATE FUNCTION measurement_quality_open(p_registration uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE inspection text; registration text;
BEGIN
    SELECT k.status,r.status INTO inspection,registration FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
     WHERE r.id=p_registration FOR UPDATE OF k,r;
    IF FOUND THEN RETURN inspection='open'; END IF;
    SELECT status INTO registration FROM stapregistratie WHERE id=p_registration FOR UPDATE;
    RETURN coalesce(registration='open',false);
END $$;

-- Geldt voor elke weg naar een andere kwaliteitswaarde: melding van een tikfout en dubbele invoer.
CREATE FUNCTION measurement_quality_replacement_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.vervangt_waarde_id IS NOT NULL AND EXISTS (SELECT 1 FROM veld WHERE id=NEW.veld_id AND gemeten_door='kwaliteit')
       AND NOT measurement_quality_open(NEW.stapregistratie_id) THEN
        RAISE EXCEPTION 'Over deze stap is al beslist; een waarde van Kwaliteit verandert daarna niet meer' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER measurement_quality_replacement BEFORE INSERT ON waarde FOR EACH ROW EXECUTE FUNCTION measurement_quality_replacement_guard();

CREATE FUNCTION measurement_conflict_open_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM veld WHERE id=NEW.veld_id AND gemeten_door='kwaliteit') AND NOT measurement_quality_open(NEW.stapregistratie_id) THEN
        RAISE EXCEPTION 'Over deze stap is al beslist; een tweede waarde van Kwaliteit kan niet meer' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER measurement_conflict_open BEFORE INSERT ON invoerconflict FOR EACH ROW EXECUTE FUNCTION measurement_conflict_open_guard();

-- Geen vrijgave zolang een dubbele invoer of een gemelde tikfout openstaat. Afkeuren en herbewerken blijven mogelijk.
CREATE FUNCTION inspection_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='vrijgegeven' AND OLD.status IS DISTINCT FROM NEW.status THEN
        IF EXISTS (SELECT 1 FROM invoerconflict c WHERE c.stapregistratie_id=NEW.stapregistratie_id AND c.status='open') THEN
            RAISE EXCEPTION 'Er staat nog een dubbele invoer open; kies eerst welke waarde blijft' USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM measurement_correction_request q WHERE q.registration_id=NEW.stapregistratie_id
                    AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id)) THEN
            RAISE EXCEPTION 'Er staat nog een gemelde tikfout open; beoordeel die eerst' USING ERRCODE='55000';
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER inspection_release_guard BEFORE UPDATE ON keuring FOR EACH ROW EXECUTE FUNCTION inspection_release_guard();

CREATE FUNCTION measurement_note_add(p_id uuid,p_value uuid,p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); measurement waarde%ROWTYPE; existing measurement_note%ROWTYPE; quality boolean;
BEGIN
    IF p_id IS NULL OR length(btrim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Geef een toelichting van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('measurement_note:'||p_id,0));
    SELECT * INTO existing FROM measurement_note WHERE id=p_id;
    IF FOUND THEN
        IF (existing.value_id,existing.written_by,existing.note) IS NOT DISTINCT FROM (p_value,actor,btrim(p_note)) THEN RETURN; END IF;
        RAISE EXCEPTION 'Dit nummer hoort bij een andere toelichting' USING ERRCODE='23505';
    END IF;
    SELECT * INTO measurement FROM waarde WHERE id=p_value;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende meting' USING ERRCODE='23503'; END IF;
    SELECT gemeten_door='kwaliteit' INTO quality FROM veld WHERE id=measurement.veld_id;
    IF NOT (measurement_permits(actor,CASE WHEN quality THEN 'inspection.record' ELSE 'execution.record' END,measurement.stapregistratie_id)
         OR measurement_permits(actor,CASE WHEN quality THEN 'inspection.decide' ELSE 'execution.correct' END,measurement.stapregistratie_id)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om deze afwijking toe te lichten' USING ERRCODE='42501';
    END IF;
    IF measurement.markering='ok' THEN RAISE EXCEPTION 'Deze meting valt binnen de grenzen; een toelichting is niet nodig' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=p_value) THEN
        RAISE EXCEPTION 'Deze waarde is intussen gewijzigd; open de registratie opnieuw' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_note(id,value_id,note,written_by) VALUES(p_id,p_value,btrim(p_note),actor);
END $$;

CREATE FUNCTION measurement_correction_report(p_id uuid,p_value uuid,p_setting numeric,p_measured numeric,p_reason text,p_pc uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); measurement waarde%ROWTYPE; existing measurement_correction_request%ROWTYPE;
    field veld%ROWTYPE; r stapregistratie%ROWTYPE; subject_batch text; subject_lot text;
BEGIN
    IF p_id IS NULL OR p_measured IS NULL OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Geef de juiste waarde en een reden van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501'; END IF;
    SELECT * INTO measurement FROM waarde WHERE id=p_value;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende meting' USING ERRCODE='23503'; END IF;
    SELECT * INTO field FROM veld WHERE id=measurement.veld_id;
    IF field.gemeten_door<>'kwaliteit' THEN
        RAISE EXCEPTION 'Deze waarde is niet door Kwaliteit gemeten; een ploegleider kan haar corrigeren' USING ERRCODE='22023';
    END IF;
    IF NOT (measurement_permits(actor,'inspection.record',measurement.stapregistratie_id)
         OR measurement_permits(actor,'inspection.decide',measurement.stapregistratie_id)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om een tikfout in deze meting te melden' USING ERRCODE='42501';
    END IF;
    IF NOT measurement_quality_open(measurement.stapregistratie_id) THEN
        SELECT * INTO existing FROM measurement_correction_request WHERE id=p_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Over deze stap is al beslist; de waarde verandert niet meer. Geef een toelichting of laat herbewerken' USING ERRCODE='55000'; END IF;
    ELSE SELECT * INTO existing FROM measurement_correction_request WHERE id=p_id;
    END IF;
    IF existing.id IS NOT NULL THEN
        IF (existing.value_id,existing.setting,existing.measured,existing.reason,existing.requested_by) IS NOT DISTINCT FROM (p_value,p_setting,p_measured,btrim(p_reason),actor) THEN RETURN; END IF;
        RAISE EXCEPTION 'Dit nummer hoort bij een andere melding' USING ERRCODE='23505';
    END IF;
    IF (field.soort='procesparameter')<>(p_setting IS NOT NULL) THEN RAISE EXCEPTION 'De instelling hoort alleen bij een procesparameter' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=p_value) THEN
        RAISE EXCEPTION 'Deze waarde is intussen gewijzigd; open de registratie opnieuw' USING ERRCODE='55000';
    END IF;
    IF measurement.gemeten=p_measured AND measurement.setting IS NOT DISTINCT FROM p_setting THEN
        RAISE EXCEPTION 'De juiste waarde is gelijk aan wat er staat' USING ERRCODE='22023';
    END IF;
    IF EXISTS (SELECT 1 FROM invoerconflict c WHERE c.stapregistratie_id=measurement.stapregistratie_id AND c.veld_id=measurement.veld_id AND c.status='open') THEN
        RAISE EXCEPTION 'Dit veld is twee keer ingevuld; kies eerst welke waarde blijft' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM measurement_correction_request q WHERE q.registration_id=measurement.stapregistratie_id AND q.field_id=measurement.veld_id
                AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id)) THEN
        RAISE EXCEPTION 'Voor dit veld staat al een melding open' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_correction_request(id,value_id,registration_id,field_id,setting,measured,reason,requested_by,pc_id)
    VALUES(p_id,p_value,measurement.stapregistratie_id,measurement.veld_id,p_setting,p_measured,btrim(p_reason),actor,p_pc);
    SELECT * INTO r FROM stapregistratie WHERE id=measurement.stapregistratie_id;
    SELECT batchnummer INTO subject_batch FROM batch WHERE id=r.batch_id;
    SELECT lotnummer INTO subject_lot FROM lot WHERE id=r.lot_id;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,lotnummer,product_id,voor_rollen,bron_id)
    VALUES('conflict','let_op',format('%s %s, veld %s: tikfout gemeld door %s (staat: %s, gemeld: %s). Iemand anders van Kwaliteit beoordeelt dit in het invoerscherm.',
             (SELECT code FROM processtap WHERE id=r.processtap_id),coalesce(subject_batch,subject_lot),field.code,
             (SELECT gebruikersnaam FROM gebruiker WHERE id=actor),measurement.gemeten,p_measured),
           subject_batch,subject_lot,r.product_id,ARRAY['kwaliteit'],p_id);
END $$;

-- Beoordelen door iemand anders, met eigen wachtwoord. Een onjuist wachtwoord telt mee en komt als uitkomst terug.
CREATE FUNCTION measurement_correction_decide(p_request uuid,p_decision text,p_reason text,p_password text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); q measurement_correction_request%ROWTYPE; d measurement_correction_decision%ROWTYPE;
    login record; account text; still_open boolean; replacement uuid;
BEGIN
    IF p_decision IS NULL OR p_decision NOT IN ('accepted','rejected') THEN RAISE EXCEPTION 'Kies goedkeuren of afwijzen' USING ERRCODE='22023'; END IF;
    IF length(coalesce(p_reason,''))>500 OR (p_decision='rejected' AND length(btrim(coalesce(p_reason,'')))<3) THEN
        RAISE EXCEPTION 'Geef een reden van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    SELECT * INTO q FROM measurement_correction_request WHERE id=p_request;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende melding' USING ERRCODE='23503'; END IF;
    IF NOT measurement_permits(actor,'inspection.decide',q.registration_id) THEN
        RAISE EXCEPTION 'Alleen iemand met beslisrecht van Kwaliteit beoordeelt een tikfout' USING ERRCODE='42501';
    END IF;
    IF q.requested_by=actor THEN RAISE EXCEPTION 'Je kunt je eigen melding niet beoordelen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501'; END IF;
    SELECT gebruikersnaam INTO account FROM gebruiker WHERE id=actor;
    SELECT * INTO login FROM inloggen(account,p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF login.id IS DISTINCT FROM actor THEN RETURN 'denied'; END IF;
    still_open:=measurement_quality_open(q.registration_id);
    SELECT * INTO d FROM measurement_correction_decision WHERE request_id=p_request;
    IF FOUND THEN
        IF d.decision=p_decision AND d.decided_by=actor THEN RETURN 'decided'; END IF;
        RAISE EXCEPTION 'Deze melding is al afgehandeld' USING ERRCODE='55000';
    END IF;
    IF p_decision='accepted' THEN
        IF NOT still_open THEN RAISE EXCEPTION 'Over deze stap is al beslist; de waarde verandert niet meer' USING ERRCODE='55000'; END IF;
        IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=q.value_id) THEN
            RAISE EXCEPTION 'De waarde is intussen gewijzigd; wijs deze melding af' USING ERRCODE='55000';
        END IF;
        PERFORM set_config('fabriek.conflict','aan',true);
        INSERT INTO waarde(stapregistratie_id,veld_id,setting,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door)
        VALUES(q.registration_id,q.field_id,q.setting,q.measured,q.value_id,
               'Tikfout gemeld door '||(SELECT gebruikersnaam FROM gebruiker WHERE id=q.requested_by)||': '||q.reason,actor) RETURNING id INTO replacement;
        PERFORM set_config('fabriek.conflict','uit',true);
    END IF;
    INSERT INTO measurement_correction_decision(request_id,decision,reason,decided_by,replacement_value_id)
    VALUES(p_request,p_decision,nullif(btrim(coalesce(p_reason,'')),''),actor,replacement);
    RETURN 'decided';
END $$;

CREATE FUNCTION measurement_correction_withdraw(p_request uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); q measurement_correction_request%ROWTYPE; d measurement_correction_decision%ROWTYPE;
BEGIN
    SELECT * INTO q FROM measurement_correction_request WHERE id=p_request;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende melding' USING ERRCODE='23503'; END IF;
    IF q.requested_by<>actor THEN RAISE EXCEPTION 'Alleen wie de tikfout meldde, trekt de melding in' USING ERRCODE='42501'; END IF;
    PERFORM measurement_quality_open(q.registration_id);
    SELECT * INTO d FROM measurement_correction_decision WHERE request_id=p_request;
    IF FOUND THEN
        IF d.decision='withdrawn' THEN RETURN; END IF;
        RAISE EXCEPTION 'Deze melding is al afgehandeld' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_correction_decision(request_id,decision,decided_by) VALUES(p_request,'withdrawn',actor);
END $$;

-- Of een melding bij deze registratie hoort (ook als zij al is afgehandeld).
CREATE FUNCTION measurement_correction_belongs(p_request uuid,p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM measurement_correction_request WHERE id=p_request AND registration_id=p_registration)
$$;

-- Alleen lezen: per veld van de gevraagde registraties het recept, de toelichtingen en een openstaande melding.
CREATE FUNCTION measurement_review(p_registrations uuid[]) RETURNS TABLE(registration_id uuid,field_id uuid,recipe_code text,recipe_revision integer,notes jsonb,correction jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT w.stapregistratie_id,w.veld_id,recipe.code,recipe.revision,
        coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'note',n.note,'written_by',g.gebruikersnaam,'written_at',n.written_at,'current',n.value_id=w.id) ORDER BY n.written_at,n.id)
           FROM measurement_note n JOIN waarde v ON v.id=n.value_id JOIN gebruiker g ON g.id=n.written_by
          WHERE v.stapregistratie_id=w.stapregistratie_id AND v.veld_id=w.veld_id),'[]'::jsonb),
        (SELECT jsonb_build_object('id',q.id,'setting',q.setting,'measured',q.measured,'reason',q.reason,'requested_by',g.gebruikersnaam,'requested_at',q.requested_at)
           FROM measurement_correction_request q JOIN gebruiker g ON g.id=q.requested_by
          WHERE q.registration_id=w.stapregistratie_id AND q.field_id=w.veld_id
            AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id) LIMIT 1)
      FROM waarde_actueel w LEFT JOIN LATERAL (
        SELECT m.code,v.revision FROM control_recipe_execution_link x JOIN control_recipe_revision c ON c.id=x.revision_id
          JOIN master_recipe_version v ON v.id=c.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id WHERE x.stapregistratie_id=w.stapregistratie_id
        UNION ALL
        SELECT m.code,v.revision FROM stapregistratie r JOIN lot_contract_snapshot s ON s.lot_id=r.lot_id
          JOIN master_recipe_version v ON v.id=s.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id WHERE r.id=w.stapregistratie_id
        LIMIT 1) recipe ON true
     WHERE w.stapregistratie_id=ANY(p_registrations)
$$;

CREATE OR REPLACE FUNCTION los_invoerconflict_op(p_conflict uuid, p_keuze text, p_door uuid, p_reden text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_c     invoerconflict%ROWTYPE;
    v_reg stapregistratie%ROWTYPE;
    v_permission text;
    v_kw    boolean := false;
    v_naam  text;
    v_door  text;
    v_reden text;
BEGIN
    IF p_keuze NOT IN ('bestaand', 'nieuw') THEN
        RAISE EXCEPTION 'Kies bestaand of nieuw';
    END IF;
    SELECT * INTO v_c FROM invoerconflict WHERE id = p_conflict FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dit conflict bestaat niet'; END IF;
    IF v_c.status = p_keuze THEN RETURN; END IF;   -- opnieuw verstuurd
    IF v_c.status <> 'open' THEN
        SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = v_c.opgelost_door;
        RAISE EXCEPTION 'Dit conflict is al opgelost door %', v_door;
    END IF;
    IF v_c.veld_id IS NOT NULL THEN
        v_kw := (SELECT gemeten_door = 'kwaliteit' FROM veld WHERE id = v_c.veld_id);
    END IF;
    SELECT * INTO STRICT v_reg FROM stapregistratie WHERE id=v_c.stapregistratie_id;
    v_permission:=CASE WHEN v_kw THEN 'inspection.decide' ELSE 'execution.correct' END;
    IF NOT authorization_permits(p_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(p_door,v_permission,NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-conflictbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    -- D192: een andere waarde van Kwaliteit kiest nooit degene die haar zelf invoerde.
    IF p_keuze = 'nieuw' AND v_kw AND EXISTS (SELECT 1 FROM operator WHERE id = v_c.ingevoerd_door AND gebruiker_id = p_door) THEN
        RAISE EXCEPTION 'Je kunt je eigen tweede waarde niet kiezen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501';
    END IF;
    IF p_keuze = 'nieuw' THEN
        SELECT naam INTO v_naam FROM operator WHERE id = v_c.ingevoerd_door;
        v_reden := 'Twee keer ingevuld, gekozen voor de invoer van ' || v_naam
                   || coalesce(': ' || nullif(btrim(p_reden), ''), '');
        IF v_c.veld_id IS NOT NULL THEN
            PERFORM set_config('fabriek.conflict', 'aan', true);
            INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.veld_id, v_c.setting, v_c.gemeten, w.id, v_reden, p_door
              FROM waarde_actueel w WHERE w.stapregistratie_id = v_c.stapregistratie_id AND w.veld_id = v_c.veld_id;
            PERFORM set_config('fabriek.conflict', 'uit', true);
        ELSE
            INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, vervangt_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.grondstof_id, v_c.partij, v_c.hoeveelheid, u.id, v_reden, p_door
              FROM grondstof_gebruik_actueel u WHERE u.stapregistratie_id = v_c.stapregistratie_id AND u.grondstof_id = v_c.grondstof_id;
        END IF;
    END IF;
    UPDATE invoerconflict SET status = p_keuze, opgelost_door = p_door, opgelost_op = now(),
                              reden = left(nullif(btrim(p_reden), ''), 500)
     WHERE id = p_conflict;
END $$;

REVOKE ALL ON FUNCTION measurement_evidence_immutable(),measurement_permits(uuid,text,uuid),measurement_quality_open(uuid),
    measurement_quality_replacement_guard(),measurement_conflict_open_guard(),inspection_release_guard(),
    measurement_note_add(uuid,uuid,text),measurement_correction_report(uuid,uuid,numeric,numeric,text,uuid),
    measurement_correction_decide(uuid,text,text,text),measurement_correction_withdraw(uuid),measurement_correction_belongs(uuid,uuid),measurement_review(uuid[]) FROM PUBLIC;
