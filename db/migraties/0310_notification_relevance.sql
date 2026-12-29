-- Meldingen alleen zolang ze ertoe doen (D207, bevindingen 32, 75, 77 en 131). D145: volledige CREATE OR REPLACE.
-- 1. Een melding over open werk verdwijnt zodra het werk is gedaan, en blijft staan zolang het openstaat (ook na 30 dagen).
-- 2. Niemand krijgt een melding van zijn eigen besluit.
-- 3. Het besluit heet vrijgegeven of afgekeurd, niet "keurresultaat OK" of "NOK" (D203).
SET search_path=fabriek,public;

ALTER TABLE melding ADD COLUMN actor_id uuid REFERENCES gebruiker(id);
COMMENT ON COLUMN melding.actor_id IS 'D207: wie de handeling deed waar de melding over gaat; die persoon krijgt haar niet.';

-- NULL: gewoon nieuws, 30 dagen te zien. Waar of onwaar: een taak, die telt zolang het werk openstaat.
CREATE OR REPLACE FUNCTION notification_task_open(p_user uuid,p_kind text,p_source uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT CASE p_kind
  WHEN 'keuring' THEN EXISTS (SELECT 1 FROM keuring k WHERE k.id=p_source AND k.status='open'
        AND (inspection_measurement_missing(k.stapregistratie_id) OR authorization_permits(p_user,'inspection.decide',NULL,p_product,NULL)))
  WHEN 'meting_te_laat' THEN EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE k.id=p_source AND k.status='open'
        AND inspection_measurement_missing(r.id) AND k.aangemaakt_op<now()-make_interval(mins=>inspection_wait_minutes(r.product_id,r.processtap_id)))
     OR EXISTS (SELECT 1 FROM inspection_ready() w WHERE w.source_id=p_source AND w.since<now()-make_interval(mins=>inspection_wait_minutes(w.product_id,w.step_id)))
  WHEN 'wacht_kwaliteit' THEN EXISTS (SELECT 1 FROM stilstand s WHERE s.id=p_source AND s.eind_op IS NULL)
  WHEN 'keuring_klaar' THEN EXISTS (SELECT 1 FROM inspection_ready() w WHERE w.source_id=p_source)
  -- De batch staat nog in beoordeling, en dit is het laatste besluit erover.
  WHEN 'beoordeling' THEN EXISTS (SELECT 1 FROM batch_besluit d JOIN batch b ON b.id=d.batch_id WHERE d.id=p_source AND b.status='in_beoordeling'
        AND NOT EXISTS (SELECT 1 FROM batch_besluit x WHERE x.batch_id=d.batch_id AND x.besloten_op>d.besloten_op))
  -- De herbewerking is nog niet gestart of ingetrokken.
  WHEN 'herbewerking' THEN EXISTS (SELECT 1 FROM herbewerking h WHERE h.id=p_source AND h.status='open')
  -- De waarde geldt nog en de batch of het lot is nog niet klaar.
  WHEN 'buiten_grens' THEN EXISTS (SELECT 1 FROM waarde_actueel w JOIN stapregistratie r ON r.id=w.stapregistratie_id
        LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id
        WHERE w.id=p_source AND (b.status IN ('in_productie','in_beoordeling') OR l.status='in_productie'))
  -- Het recept is na de afwijzing nog niet opnieuw ingediend.
  WHEN 'recept_afgewezen' THEN EXISTS (SELECT 1 FROM master_recipe_version v WHERE v.id=p_source AND v.lifecycle_status='draft')
 END
$$;

CREATE OR REPLACE FUNCTION meld_besluit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v_nr   text;
    v_door text;
BEGIN
    -- Herbewerken: de melding komt van de herbewerking zelf (meld_herbewerking).
    IF NEW.besluit = 'herbewerken' THEN RETURN NULL; END IF;
    SELECT batchnummer INTO v_nr FROM batch WHERE id = NEW.batch_id;
    SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = NEW.besloten_door;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, voor_rollen, bron_id, actor_id)
    VALUES (CASE NEW.besluit WHEN 'in_beoordeling' THEN 'beoordeling' ELSE NEW.besluit END,
            CASE NEW.besluit WHEN 'afgekeurd' THEN 'kritiek' WHEN 'in_beoordeling' THEN 'let_op' ELSE 'info' END,
            format('%s %s door %s: %s', v_nr,
                   CASE NEW.besluit WHEN 'in_beoordeling' THEN 'in beoordeling gezet' ELSE NEW.besluit END, v_door, NEW.reden),
            v_nr,
            CASE NEW.besluit WHEN 'in_beoordeling' THEN ARRAY['ploegleider','kwaliteit','productiemanager']
                             WHEN 'vrijgegeven' THEN ARRAY['ploegleider','productiemanager']
                             ELSE ARRAY['ploegleider','planner','productiemanager'] END,
            NEW.id, NEW.besloten_door);
    RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION meld_herbewerking() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v_nr   text;
    v_door text;
BEGIN
    IF NEW.aangemaakt_door IS NULL THEN RETURN NULL; END IF;
    SELECT coalesce(b.batchnummer, l.lotnummer) INTO v_nr
      FROM (SELECT NEW.batch_id AS b, NEW.lot_id AS l) x LEFT JOIN batch b ON b.id = x.b LEFT JOIN lot l ON l.id = x.l;
    SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = NEW.aangemaakt_door;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id, actor_id)
    VALUES ('herbewerking', 'let_op',
            format('%s terug naar %s (herbewerking) door %s: %s', v_nr, (SELECT code FROM processtap WHERE id = NEW.processtap_id), v_door, NEW.reden),
            CASE WHEN NEW.batch_id IS NOT NULL THEN v_nr END, CASE WHEN NEW.lot_id IS NOT NULL THEN v_nr END,
            ARRAY['ploegleider','planner','kwaliteit','productiemanager'], NEW.id, NEW.aangemaakt_door);
    RETURN NULL;
END $$;
