-- Meldingen voor wie meet bij Kwaliteit (D204, 28 december 2026). D145: volledige CREATE OR REPLACE.
-- 1. Wie mag meten (inspection.record) krijgt meldingen over metingen die op hem wachten; er komt geen recht bij.
-- 2. Drie nieuwe soorten: er staat een keuring klaar, een meting is te laat, en de productie staat stil door Kwaliteit.
-- 3. Zo'n melding is een taak: zij blijft staan zolang het werk open is, ook na 30 dagen, en verdwijnt als het gedaan is.
SET search_path=fabriek,public;

ALTER TABLE melding DROP CONSTRAINT melding_soort_check;
ALTER TABLE melding ADD CONSTRAINT melding_soort_check CHECK (soort IN ('buiten_grens','beoordeling','vrijgegeven','afgekeurd','lot_afgeweken','storing','herbewerking','keuring','conflict','vervroegd','recept_afgewezen','keuring_klaar','meting_te_laat','wacht_kwaliteit'));
-- Eén melding per taak, ook als twee mensen tegelijk kijken.
CREATE UNIQUE INDEX melding_quality_task ON melding(soort,bron_id) WHERE soort IN ('keuring_klaar','meting_te_laat','wacht_kwaliteit');

CREATE OR REPLACE FUNCTION notification_permits(p_user uuid,p_roles text[],p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT ('ploegleider'=ANY(p_roles) AND authorization_permits(p_user,'execution.correct',NULL,p_product,NULL))
 OR ('kwaliteit'=ANY(p_roles) AND authorization_permits(p_user,'inspection.decide',NULL,p_product,NULL))
 OR ('kwaliteit_meten'=ANY(p_roles) AND authorization_permits(p_user,'inspection.record',NULL,p_product,NULL))
 OR ('planner'=ANY(p_roles) AND authorization_permits(p_user,'planning.manage',NULL,p_product,NULL))
 OR ('productiemanager'=ANY(p_roles) AND authorization_permits(p_user,'operations.rework.order',NULL,p_product,NULL))
 OR ('process_engineer'=ANY(p_roles) AND authorization_permits(p_user,'recipe.draft.manage',NULL,p_product,NULL))
$$;
CREATE OR REPLACE FUNCTION notification_reader(p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM (SELECT NULL::uuid AS id UNION ALL SELECT id FROM product) p
                 WHERE notification_permits(p_user,ARRAY['ploegleider','kwaliteit','kwaliteit_meten','planner','productiemanager','process_engineer'],p.id))
$$;

-- Ontbreekt er nog een verplichte meting van Kwaliteit?
CREATE FUNCTION inspection_measurement_missing(p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM stapregistratie r JOIN veld v ON v.processtap_id=r.processtap_id
   WHERE r.id=p_registration AND v.actief AND v.verplicht AND v.gemeten_door='kwaliteit'
     AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id=r.id AND w.veld_id=v.id))
$$;
CREATE FUNCTION inspection_ready_key(p_number text,p_step text,p_since timestamptz) RETURNS uuid
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT md5(p_number||'|'||p_step||'|'||coalesce(extract(epoch FROM p_since)::text,''))::uuid
$$;

-- NULL: een gewone melding, geen taak. Anders: staat het werk waar de melding over gaat nog open voor deze persoon?
CREATE FUNCTION notification_task_open(p_user uuid,p_kind text,p_source uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT CASE p_kind
  WHEN 'keuring' THEN EXISTS (SELECT 1 FROM keuring k WHERE k.id=p_source AND k.status='open'
        AND (inspection_measurement_missing(k.stapregistratie_id) OR authorization_permits(p_user,'inspection.decide',NULL,p_product,NULL)))
  WHEN 'meting_te_laat' THEN EXISTS (SELECT 1 FROM keuring k WHERE k.id=p_source AND k.status='open' AND inspection_measurement_missing(k.stapregistratie_id))
  WHEN 'wacht_kwaliteit' THEN EXISTS (SELECT 1 FROM stilstand s WHERE s.id=p_source AND s.eind_op IS NULL)
  WHEN 'keuring_klaar' THEN EXISTS (SELECT 1 FROM processtap s CROSS JOIN LATERAL werkvoorraad(s.code) w
        WHERE s.actief AND s.soort='keuring' AND inspection_ready_key(w.nummer,s.code,w.sinds)=p_source)
 END
$$;

CREATE OR REPLACE FUNCTION notification_read_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN RETURN NEW; END IF;
 actor:=execution_transaction_actor();
 IF NEW.gebruiker_id IS DISTINCT FROM actor OR NOT EXISTS (
    SELECT 1 FROM melding m WHERE m.id=NEW.melding_id AND notification_permits(actor,m.voor_rollen,m.product_id)
      AND (m.aangemaakt_op>now()-interval '30 days' OR notification_task_open(actor,m.soort,m.bron_id,m.product_id))
 ) THEN RAISE EXCEPTION 'Geen persoonlijke MES-meldingsbevoegdheid' USING ERRCODE='42501'; END IF;
 NEW.gelezen_op:=clock_timestamp();
 RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION meld_keuring() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v record;
BEGIN
    SELECT s.code AS stap, b.batchnummer, l.lotnummer, pc.locatie AS hal INTO v
      FROM stapregistratie r JOIN processtap s ON s.id = r.processtap_id JOIN pc ON pc.id = r.pc_id
      LEFT JOIN batch b ON b.id = r.batch_id LEFT JOIN lot l ON l.id = r.lot_id
     WHERE r.id = NEW.stapregistratie_id;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, hal, voor_rollen, bron_id)
    VALUES ('keuring', 'let_op', format('%s %s wacht op meting van Kwaliteit', coalesce(v.batchnummer, v.lotnummer), v.stap),
            v.batchnummer, v.lotnummer, v.hal, ARRAY['kwaliteit','kwaliteit_meten'], NEW.id);
    RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION meld_stilstand() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_equipment text;
BEGIN
    SELECT s.code AS stap, s.naam AS stapnaam, o.code AS oorzaakcode, o.naam AS oorzaak, o.categorie, pc.locatie AS hal
      INTO v
      FROM processtap s, stilstand_oorzaak o LEFT JOIN pc ON pc.id = NEW.pc_id
     WHERE s.id = NEW.processtap_id AND o.id = NEW.oorzaak_id;
    SELECT code INTO v_equipment FROM equipment WHERE id=NEW.equipment_id;
    IF v.categorie = 'storing' THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('storing', 'kritiek', format('Stilstand %s %s: %s%s%s', v.stap, v.stapnaam, v.oorzaak,
                coalesce(' (' || NEW.toelichting || ')', ''),coalesce(' [middel ' || v_equipment || ']', '')),
                v.hal, ARRAY['ploegleider'], NEW.id);
    ELSIF v.oorzaakcode = 'WACHT-KW' AND NEW.eind_op IS NULL THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('wacht_kwaliteit', 'kritiek', format('%s %s staat stil en wacht op Kwaliteit%s%s', v.stap, v.stapnaam,
                coalesce(' (' || NEW.toelichting || ')', ''),coalesce(' [middel ' || v_equipment || ']', '')),
                v.hal, ARRAY['kwaliteit','kwaliteit_meten'], NEW.id);
    END IF;
    RETURN NULL;
END $$;

-- Wat door het verstrijken van de tijd of een afgeronde vorige stap een taak voor Kwaliteit wordt. De server roept dit
-- aan bij het ophalen van meldingen (elke minuut); er is geen aparte klok nodig. Een uur is afgesproken in D204.
CREATE FUNCTION quality_notifications_refresh() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT pg_try_advisory_xact_lock(hashtext('quality_notifications_refresh')) THEN RETURN; END IF;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, hal, voor_rollen, bron_id)
    SELECT 'meting_te_laat', 'kritiek', format('%s %s wacht al meer dan een uur op de meting van Kwaliteit en kan niet verder', coalesce(b.batchnummer,l.lotnummer), s.code),
           b.batchnummer, l.lotnummer, pc.locatie, ARRAY['kwaliteit','kwaliteit_meten'], k.id
      FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id JOIN processtap s ON s.id=r.processtap_id JOIN pc ON pc.id=r.pc_id
      LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id
     WHERE k.status='open' AND k.aangemaakt_op<now()-interval '1 hour' AND inspection_measurement_missing(r.id)
       AND NOT EXISTS (SELECT 1 FROM melding m WHERE m.soort='meting_te_laat' AND m.bron_id=k.id)
    ON CONFLICT DO NOTHING;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id)
    SELECT 'keuring_klaar', 'let_op', format('%s staat klaar voor %s', w.nummer, s.naam),
           CASE WHEN w.soort='batch' THEN w.nummer END, CASE WHEN w.soort='lot' THEN w.nummer END,
           ARRAY['kwaliteit_meten'], inspection_ready_key(w.nummer,s.code,w.sinds)
      FROM processtap s CROSS JOIN LATERAL werkvoorraad(s.code) w
     WHERE s.actief AND s.soort='keuring'
       AND NOT EXISTS (SELECT 1 FROM melding m WHERE m.soort='keuring_klaar' AND m.bron_id=inspection_ready_key(w.nummer,s.code,w.sinds))
    ON CONFLICT DO NOTHING;
END $$;

-- Metingen die nu al openstaan, gaan ook naar wie meet; tekst en tijd van de melding blijven gelijk.
ALTER TABLE melding DISABLE TRIGGER melding_vast;
UPDATE melding m SET voor_rollen=voor_rollen||'kwaliteit_meten'::text FROM keuring k
 WHERE m.soort='keuring' AND k.id=m.bron_id AND k.status='open' AND NOT 'kwaliteit_meten'=ANY(m.voor_rollen);
ALTER TABLE melding ENABLE TRIGGER melding_vast;

REVOKE ALL ON FUNCTION inspection_measurement_missing(uuid),inspection_ready_key(text,text,timestamptz),
    notification_task_open(uuid,text,uuid,uuid),quality_notifications_refresh() FROM PUBLIC;
