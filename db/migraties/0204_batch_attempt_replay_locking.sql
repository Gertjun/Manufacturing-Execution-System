-- WP5.2b: serialiseer batchpogingen, toets replay op opgeslagen verzoekbewijs
-- en houd dezelfde slotvolgorde bij start, werkvrijgave en annulering.
SET search_path = fabriek, public;

DO $wp5$
DECLARE def text; nieuw text; wijziging record;
BEGIN
    FOR wijziging IN SELECT * FROM (VALUES
        ('start_geplande_batch()',
         '    IF NEW.batch_id IS NULL THEN RETURN NEW; END IF;',
         $sql$    IF NEW.batch_id IS NULL THEN RETURN NEW; END IF;
    -- Een wachtend rijslot vernieuwt een vaste transactiesnapshot niet.
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Batchregistratie vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;$sql$),
        ('work_release_revoke_lock(uuid,integer)',
         '    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;',
         $sql$    -- Work request en productieorder beschermen de batchkoppeling bij werkvrijgave.
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;$sql$),
        ('work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text)',
         '    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;',
         $sql$    -- Ook bij hervrijgave komt de bestaande batch vóór de job order.
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;$sql$),
        ('execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)',
         $sql$    SELECT s.soort INTO kind FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
     WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514'; END IF;$sql$,
         $sql$    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Compatibele replay is uitsluitend een controle van een bestaande registratie.
        SELECT s.soort INTO kind FROM processtap s WHERE s.code=p_code;
    ELSE
        SELECT s.soort INTO kind FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
         WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514'; END IF;$sql$),
        ('execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)',
         '    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id) THEN',
         $sql$    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Het 0199-bewijs is ook leidend voor expliciete starts van vóór 0203.
        IF NOT EXISTS (
            SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
            WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code
              AND a.control_recipe_step_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM execution_occurrence_request e WHERE e.registration_id=a.id)
        ) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id) THEN$sql$)
    ) AS v(fn,oud,nw) LOOP
        def:=pg_get_functiondef(('fabriek.'||wijziging.fn)::regprocedure);
        nieuw:=replace(def,wijziging.oud,wijziging.nw);
        IF nieuw=def THEN RAISE EXCEPTION '0204: anker ontbreekt in %',wijziging.fn; END IF;
        EXECUTE nieuw;
    END LOOP;
END $wp5$;
