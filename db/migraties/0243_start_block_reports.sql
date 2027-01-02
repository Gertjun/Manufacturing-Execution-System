-- 0243 (#157 deel 2): startblokkade melden en, alleen bij een blokkade door instellingen, doorgaan op papier.
-- Iedere persoon met uitvoeringsrecht kan een blokkade melden; Beheer telt de meldingen per reden.
-- De ploegleider (execution.correct) kan bij een blokkade door instellingen een uitwijk naar papier vastleggen.
-- Die uitwijk opent geen achterdeur: nainvoeren blijft dezelfde receptcontrole doorlopen en kan pas als het
-- recept van de batch is hersteld. Blokkades over wie en welke gegevens hebben nooit een uitwijk.
SET search_path = fabriek, public;

CREATE TABLE start_block_report (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id uuid NOT NULL REFERENCES batch(id),
    processtap_id uuid NOT NULL REFERENCES processtap(id),
    reason_code text NOT NULL CHECK (reason_code IN ('application_ambiguous','other')),
    configuration_block boolean NOT NULL,
    detail text CHECK (detail IS NULL OR length(btrim(detail)) BETWEEN 1 AND 500),
    reported_by uuid NOT NULL REFERENCES gebruiker(id),
    reported_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    pc_id uuid REFERENCES pc(id)
);
CREATE INDEX start_block_report_time ON start_block_report(reported_at DESC, id);
CREATE INDEX start_block_report_batch ON start_block_report(batch_id);
COMMENT ON TABLE start_block_report IS
'#157: append-only report of a start that the floor could not make. configuration_block is decided by the database at report time.';

CREATE TABLE paper_fallback (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    report_id uuid NOT NULL UNIQUE REFERENCES start_block_report(id),
    reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
    decided_by uuid NOT NULL REFERENCES gebruiker(id),
    decided_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE paper_fallback IS
'#157: append-only decision by a shift leader to continue on the paper form after a configuration block. Grants no execution right; paper entry keeps the normal recipe checks.';

CREATE TRIGGER start_block_report_immutable BEFORE UPDATE OR DELETE
    ON start_block_report FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
CREATE TRIGGER paper_fallback_immutable BEFORE UPDATE OR DELETE
    ON paper_fallback FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

-- Een blokkade door instellingen: de batch heeft een Control Recipe en de actuele revisie legt voor deze
-- processtap niet precies één receptfase per batch vast. Zelfde regel als het invoerscherm en de nalevering.
CREATE OR REPLACE FUNCTION start_block_is_configuration(p_batch uuid, p_step uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT batch_has_control_recipe(p_batch)
       AND (SELECT count(*) FROM control_recipe_step s
             WHERE s.revision_id=control_recipe_current_revision(p_batch)
               AND s.processtap_id=p_step AND s.execution_level='batch')<>1
$$;

CREATE OR REPLACE FUNCTION start_block_report_create(p_batch_number text, p_step_code text, p_reason_code text, p_detail text, p_pc uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE; v_step processtap%ROWTYPE; v_configuration boolean; v_id uuid;
BEGIN
    v_actor:=execution_transaction_actor();
    IF p_reason_code IS NULL OR p_reason_code NOT IN ('application_ambiguous','other') THEN
        RAISE EXCEPTION 'Onbekende reden voor een startblokkade' USING ERRCODE='22023';
    END IF;
    IF p_detail IS NOT NULL AND length(btrim(p_detail)) NOT BETWEEN 1 AND 500 THEN
        RAISE EXCEPTION 'Toelichting is hoogstens 500 tekens' USING ERRCODE='22023';
    END IF;
    IF p_reason_code='other' AND p_detail IS NULL THEN
        RAISE EXCEPTION 'Beschrijf kort wat de start tegenhoudt' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_batch FROM batch WHERE batchnummer=p_batch_number;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_batch_number USING ERRCODE='22023'; END IF;
    SELECT * INTO v_step FROM processtap WHERE code=p_step_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_step_code USING ERRCODE='22023'; END IF;
    IF NOT (authorization_permits(v_actor,'execution.start',NULL,v_batch.product_id,NULL)
            OR authorization_permits(v_actor,'execution.record',NULL,v_batch.product_id,NULL)
            OR authorization_permits(v_actor,'execution.correct',NULL,v_batch.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om voor dit product een blokkade te melden' USING ERRCODE='42501';
    END IF;
    IF p_pc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc) THEN
        RAISE EXCEPTION 'Onbekend werkstation' USING ERRCODE='22023';
    END IF;
    -- De database beslist of het een blokkade door instellingen is, niet het scherm.
    v_configuration:=p_reason_code='application_ambiguous' AND start_block_is_configuration(v_batch.id,v_step.id);
    INSERT INTO start_block_report(batch_id,processtap_id,reason_code,configuration_block,detail,reported_by,pc_id)
    VALUES (v_batch.id,v_step.id,p_reason_code,v_configuration,nullif(btrim(coalesce(p_detail,'')),''),v_actor,p_pc)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('id',v_id,'configuration_block',v_configuration,
        'paper_fallback_allowed',v_configuration AND authorization_permits(v_actor,'execution.correct',NULL,v_batch.product_id,NULL));
END $$;

CREATE OR REPLACE FUNCTION paper_fallback_create(p_report uuid, p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_report start_block_report%ROWTYPE; v_product uuid; v_id uuid;
BEGIN
    v_actor:=execution_transaction_actor();
    IF length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 500 THEN
        RAISE EXCEPTION 'Geef een reden voor doorgaan op papier' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_report FROM start_block_report WHERE id=p_report FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende blokkademelding' USING ERRCODE='22023'; END IF;
    SELECT product_id INTO v_product FROM batch WHERE id=v_report.batch_id;
    IF NOT authorization_permits(v_actor,'execution.correct',NULL,v_product,NULL) THEN
        RAISE EXCEPTION 'Alleen een ploegleider kan doorgaan op papier vastleggen' USING ERRCODE='42501';
    END IF;
    -- Alleen bij een blokkade door instellingen, en alleen zolang die blokkade nog bestaat.
    IF NOT v_report.configuration_block OR NOT start_block_is_configuration(v_report.batch_id,v_report.processtap_id) THEN
        RAISE EXCEPTION 'Doorgaan op papier kan alleen bij een blokkade door de receptinstellingen die nog bestaat' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM paper_fallback WHERE report_id=p_report) THEN
        RAISE EXCEPTION 'Voor deze melding is al doorgaan op papier vastgelegd' USING ERRCODE='23505';
    END IF;
    INSERT INTO paper_fallback(report_id,reason,decided_by) VALUES (p_report,btrim(p_reason),v_actor) RETURNING id INTO v_id;
    RETURN v_id;
END $$;

-- Overzicht voor Beheer: per reden, product en stap, met het aantal uitwijken naar papier.
CREATE OR REPLACE FUNCTION start_block_overview(p_days integer)
RETURNS TABLE(reason_code text, configuration_block boolean, product_code text, step_code text, step_name text,
              reports bigint, paper_fallbacks bigint, last_reported_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.reason_code, r.configuration_block, p.code, s.code, s.naam,
           count(*), count(f.id), max(r.reported_at)
      FROM start_block_report r
      JOIN batch b ON b.id=r.batch_id JOIN product p ON p.id=b.product_id JOIN processtap s ON s.id=r.processtap_id
      LEFT JOIN paper_fallback f ON f.report_id=r.id
     WHERE r.reported_at >= clock_timestamp()-make_interval(days=>least(greatest(coalesce(p_days,30),1),366))
     GROUP BY 1,2,3,4,5
     ORDER BY count(*) DESC, max(r.reported_at) DESC
$$;

REVOKE ALL ON start_block_report, paper_fallback FROM PUBLIC;
REVOKE ALL ON FUNCTION start_block_is_configuration(uuid,uuid), start_block_report_create(text,text,text,text,uuid),
    paper_fallback_create(uuid,text), start_block_overview(integer) FROM PUBLIC;
