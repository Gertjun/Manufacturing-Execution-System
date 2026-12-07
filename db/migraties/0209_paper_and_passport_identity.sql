-- The passport carries the exact registration of each original or corrected value.
SET search_path = fabriek, pg_catalog;

CREATE OR REPLACE VIEW fabriek.lotpaspoort AS
SELECT l.lotnummer,
       coalesce(b.batchnummer, l.lotnummer)  AS batch_of_lot,
       s.code      AS stap,
       s.volgorde,
       r.poging,
       r.herbewerking_start,
       r.reden     AS herbewerking_reden,
       v.code      AS veld,
       v.naam      AS veldnaam,
       v.eenheid,
       w.setting,
       w.gemeten,
       w.grens_min, w.grens_max, w.tolerantie, w.tolerantie_soort,
       w.markering,
       (w.vervangt_waarde_id IS NOT NULL) AS gecorrigeerd,
       o.naam      AS operator,
       p.naam      AS pc,
       r.afgerond_op,
       v.decimalen,   -- sinds migratie 0015
       (r.nageleverd_door IS NOT NULL) AS nageleverd,
       r.id AS registration_id
FROM lot l
JOIN stapregistratie r
  ON r.lot_id = l.id
  OR r.batch_id IN (SELECT id FROM batch WHERE lot_id = l.id)
LEFT JOIN batch b ON b.id = r.batch_id
JOIN processtap s ON s.id = r.processtap_id
JOIN waarde_actueel w ON w.stapregistratie_id = r.id
JOIN veld v ON v.id = w.veld_id
JOIN operator o ON o.id = r.operator_id
JOIN pc p ON p.id = r.pc_id;

-- A paper entry preserves the original operator as historical evidence. The
-- authenticated transcriber remains responsible for authorization and audit.
CREATE OR REPLACE FUNCTION fabriek.lever_stap_na(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid, p_begin timestamp with time zone, p_eind timestamp with time zone, p_reden text, p_gebruiker uuid, p_waarden jsonb, p_grondstoffen jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_reden  text := nullif(btrim(p_reden), '');
    v_stap   processtap%ROWTYPE;
    v_batch  uuid;
    paper_revision uuid;
    paper_snapshot uuid;
    paper_occurrence uuid;
    paper_attempt integer;
    paper_level text;
    v_lot    uuid;
    v_ids    uuid[];
    v_vorige timestamptz;
    v_reg    uuid;
    v_oud    text := current_setting('fabriek.moment', true);
    v_w      jsonb;
    v_veld   uuid;
    v_gs     uuid;
    v_products uuid[];
    v_product uuid;
BEGIN
    IF v_reden IS NULL THEN
        RAISE EXCEPTION 'Geef een reden voor het nainvoeren';
    END IF;
    IF p_begin IS NULL OR p_eind IS NULL OR p_eind <= p_begin THEN
        RAISE EXCEPTION 'Het einde moet na het begin liggen';
    END IF;
    IF p_eind > clock_timestamp() THEN
        RAISE EXCEPTION 'Het einde ligt in de toekomst';
    END IF;
    IF p_begin < clock_timestamp() - interval '7 days' THEN
        RAISE EXCEPTION 'Nainvoeren kan tot 7 dagen terug';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;
    IF v_stap.soort = 'keuring' THEN
        RAISE EXCEPTION 'Stap % is een keuring; die doet Kwaliteit in het invoerscherm', p_stapcode;
    END IF;

    IF v_stap.is_lot_stap THEN
        SELECT array_agg(b.id), max((SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id))
          INTO v_ids, v_vorige
          FROM batch b WHERE b.batchnummer = ANY(p_batches);
        IF coalesce(cardinality(v_ids), 0) <> coalesce(cardinality(p_batches), 0) THEN
            RAISE EXCEPTION 'Onbekend batchnummer: %',
                (SELECT string_agg(x, ', ') FROM unnest(p_batches) x WHERE NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer = x));
        END IF;
    ELSIF v_stap.niveau = 'batch' THEN
        SELECT id INTO v_batch FROM batch WHERE batchnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_nummer; END IF;
        SELECT max(afgerond_op) INTO v_vorige FROM stapregistratie WHERE batch_id = v_batch;
    ELSE
        SELECT id INTO v_lot FROM lot WHERE lotnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lotnummer %', p_nummer; END IF;
        SELECT max(r.afgerond_op) INTO v_vorige FROM stapregistratie r
         WHERE r.lot_id = v_lot OR r.batch_id IN (SELECT b.id FROM batch b WHERE b.lot_id = v_lot);
    END IF;
    IF v_vorige IS NOT NULL AND p_begin < v_vorige THEN
        RAISE EXCEPTION 'Het begin ligt vóór het einde van de vorige stap (%)', to_char(v_vorige, 'DD-MM-YYYY HH24:MI');
    END IF;

    -- Ook het eigenaarspad controleert de inhoudelijke MES-bevoegdheden.
    -- De oorspronkelijke operator is een historische verklaring, niet de actor.
    IF v_stap.is_lot_stap THEN
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE id=ANY(v_ids);
    ELSIF v_batch IS NOT NULL THEN
        SELECT ARRAY[product_id] INTO v_products FROM batch WHERE id=v_batch;
    ELSE
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
    END IF;
    IF coalesce(cardinality(v_products),0)=0 THEN
        RAISE EXCEPTION 'Geen batches voor papieren nalevering';
    END IF;
    FOREACH v_product IN ARRAY v_products LOOP
        IF NOT authorization_permits(p_gebruiker,'execution.correct',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.start',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.record',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.complete',NULL,v_product,NULL)
           OR (v_stap.is_lot_stap AND NOT authorization_permits(p_gebruiker,'execution.lot.create',NULL,v_product,NULL)) THEN
            RAISE EXCEPTION 'Geen actuele MES-bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
        JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode'
        WHERE f.gemeten_door='kwaliteit') THEN
        RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
    END IF;

    -- Starten met de tijd van het papier (zie apparaat_moment).
    PERFORM set_config('fabriek.moment', p_begin::text, true);
    IF v_stap.is_lot_stap THEN
        v_lot := maak_lot(p_nummer, v_ids, p_pc, p_operator, NULL, NULL, 'Nageleverd van papier: ' || v_reden);
        UPDATE lot SET aangemaakt_op = p_begin WHERE id = v_lot;
        SELECT id INTO v_reg FROM stapregistratie WHERE lot_id = v_lot AND processtap_id = v_stap.id;
    ELSE
        IF v_batch IS NOT NULL AND batch_has_control_recipe(v_batch) THEN
            PERFORM 1 FROM batch WHERE id=v_batch FOR UPDATE;
            PERFORM 1 FROM job_order WHERE batch_id=v_batch FOR UPDATE;
            PERFORM 1 FROM control_recipe WHERE batch_id=v_batch FOR UPDATE;
            paper_revision := control_recipe_current_revision(v_batch);
            IF control_recipe_repeats_step(paper_revision) THEN
                RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
            END IF;
            SELECT s.id,s.procedural_element_id,s.execution_level INTO paper_snapshot,paper_occurrence,paper_level
              FROM control_recipe_step s WHERE s.revision_id=paper_revision
               AND s.processtap_id=v_stap.id;
            IF paper_snapshot IS NULL OR paper_occurrence IS NULL OR paper_level='lot' THEN
                RAISE EXCEPTION 'Geen eenduidige batchtoepassing voor papieren nalevering' USING ERRCODE='23514';
            END IF;
            IF paper_level IS NULL THEN
                -- Historical bindings recorded no level. Keep their compatibility path.
                v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
            ELSE
                paper_attempt := control_recipe_occurrence_start_selection(v_batch,paper_revision,paper_snapshot);
                v_reg := start_stap_registreer(v_stap.id,v_batch,NULL,p_pc,p_operator,NULL,paper_attempt,paper_snapshot,paper_occurrence);
            END IF;
        ELSE
            v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
        END IF;
    END IF;
    UPDATE stapregistratie SET nageleverd_door = p_gebruiker, nageleverd_reden = v_reden, nageleverd_op = clock_timestamp()
     WHERE id = v_reg;

    -- Waarden, grondstoffen en afronden met het einde van het papier.
    PERFORM set_config('fabriek.moment', p_eind::text, true);
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_waarden, '[]'::jsonb)) LOOP
        SELECT id INTO v_veld FROM veld WHERE processtap_id = v_stap.id AND code = v_w ->> 'veldcode' AND actief;
        IF NOT FOUND THEN RAISE EXCEPTION 'Veld % hoort niet bij stap %', v_w ->> 'veldcode', p_stapcode; END IF;
        INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door)
        VALUES (v_reg, v_veld, (v_w ->> 'setting')::numeric, (v_w ->> 'gemeten')::numeric, p_operator);
    END LOOP;
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_grondstoffen, '[]'::jsonb)) LOOP
        SELECT id INTO v_gs FROM grondstof WHERE code = v_w ->> 'code';
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende grondstof %', v_w ->> 'code'; END IF;
        INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, ingevoerd_door)
        VALUES (v_reg, v_gs, v_w ->> 'partij', (v_w ->> 'hoeveelheid')::numeric, p_operator);
    END LOOP;
    PERFORM rond_stap_af(v_reg, p_operator, p_pc);

    INSERT INTO config_log (tabel, record_id, actie, nieuw)
    VALUES ('nalevering', v_reg, 'INSERT', jsonb_build_object(
        'stap', p_stapcode, 'nummer', p_nummer, 'batches', p_batches, 'begin', p_begin, 'eind', p_eind, 'reden', v_reden,
        'operator', (SELECT naam FROM operator WHERE id = p_operator), 'pc', (SELECT naam FROM pc WHERE id = p_pc)));
    PERFORM set_config('fabriek.moment', coalesce(v_oud, ''), true);
    RETURN v_reg;
END $function$;
