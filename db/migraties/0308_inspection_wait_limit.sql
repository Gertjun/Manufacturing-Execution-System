-- Per product en keuring instelbaar na hoeveel tijd een meting van Kwaliteit te laat is (D205, 28 december 2026). D145: volledige CREATE OR REPLACE.
-- 1. Zonder eigen regel geldt 60 minuten. Wie over keuringen van een product mag besluiten, stelt de tijd in.
-- 2. De tijd telt ook voor een keuring die klaarstaat en nog door niemand is gestart.
SET search_path=fabriek,public;

CREATE TABLE inspection_wait_limit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id uuid NOT NULL REFERENCES product(id),
    processtap_id uuid NOT NULL REFERENCES processtap(id),
    wait_minutes integer NOT NULL CHECK (wait_minutes BETWEEN 5 AND 10080),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    UNIQUE (product_id,processtap_id)
);
COMMENT ON TABLE inspection_wait_limit IS 'D205: na hoeveel minuten een meting van Kwaliteit te laat is, per product en keuring. Zonder regel geldt 60 minuten.';
CREATE INDEX inspection_wait_limit_step_idx ON inspection_wait_limit(processtap_id);
CREATE TRIGGER inspection_wait_limit_audit AFTER INSERT OR UPDATE ON inspection_wait_limit FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION inspection_wait_minutes(p_product uuid,p_step uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT coalesce((SELECT wait_minutes FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step),60)
$$;
CREATE FUNCTION inspection_wait_text(p_minutes integer) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT CASE WHEN p_minutes%1440=0 THEN p_minutes/1440||CASE WHEN p_minutes=1440 THEN ' dag' ELSE ' dagen' END
             WHEN p_minutes%60=0 THEN p_minutes/60||' uur' ELSE p_minutes||' minuten' END
$$;

-- Keuringen die klaarstaan en nog niet zijn gestart, met het product.
CREATE FUNCTION inspection_ready() RETURNS TABLE(source_id uuid,step_id uuid,step_code text,step_name text,kind text,number text,product_id uuid,since timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT inspection_ready_key(w.nummer,s.code,w.sinds),s.id,s.code,s.naam,w.soort,w.nummer,
        CASE WHEN w.soort='batch' THEN (SELECT b.product_id FROM batch b WHERE b.batchnummer=w.nummer)
             ELSE (SELECT lot_product(l.id) FROM lot l WHERE l.lotnummer=w.nummer) END,w.sinds
   FROM processtap s CROSS JOIN LATERAL werkvoorraad(s.code) w WHERE s.actief AND s.soort='keuring'
$$;

-- Alle keuringen per product: volgens de route, het geldende recept, of met een eerder ingestelde tijd.
CREATE FUNCTION inspection_wait_limit_list(p_user uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH combination AS (
   SELECT p.id AS product_id,r.processtap_id FROM product p CROSS JOIN LATERAL route(p.id) r WHERE p.actief
   UNION SELECT p.id,b.processtap_id FROM product p JOIN recipe_step_binding b ON b.recipe_version_id=product_recipe_version(p.id) WHERE p.actief
   UNION SELECT product_id,processtap_id FROM inspection_wait_limit)
 SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',p.id,'product',p.code,'product_name',p.naam,'step_id',s.id,'step',s.code,'step_name',s.naam,
        'inspection_step',s.soort='keuring','wait_minutes',coalesce(l.wait_minutes,60),'change_no',l.change_no,
        'can_change',authorization_permits(p_user,'inspection.decide',NULL,p.id,NULL)) ORDER BY p.code,s.volgorde),'[]'::jsonb)
   FROM combination c JOIN product p ON p.id=c.product_id JOIN processtap s ON s.id=c.processtap_id
   LEFT JOIN inspection_wait_limit l ON l.product_id=p.id AND l.processtap_id=s.id
  WHERE s.actief AND stap_meet_kwaliteit(s.id) AND authorization_read_execution(p_user,p.id)
$$;

CREATE FUNCTION inspection_wait_limit_set(p_product uuid,p_step uuid,p_expected integer,p_minutes integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; old inspection_wait_limit%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'inspection.decide',NULL,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Alleen wie over keuringen van dit product besluit, stelt de wachttijd in' USING ERRCODE='42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM product WHERE id=p_product) THEN RAISE EXCEPTION 'Onbekend product' USING ERRCODE='23503'; END IF;
    IF stap_meet_kwaliteit(p_step) IS NOT TRUE THEN RAISE EXCEPTION 'In deze stap meet Kwaliteit niets' USING ERRCODE='22023'; END IF;
    IF p_minutes IS NULL OR p_minutes NOT BETWEEN 5 AND 10080 THEN
        RAISE EXCEPTION 'Kies een tijd van 5 minuten tot 7 dagen' USING ERRCODE='22023';
    END IF;
    -- Eén wijziging tegelijk, ook als er nog geen regel is.
    PERFORM pg_advisory_xact_lock(84020,hashtext(p_product::text||p_step::text));
    SELECT * INTO old FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step FOR UPDATE;
    IF old.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'De wachttijd is intussen gewijzigd; laad het scherm opnieuw' USING ERRCODE='40001';
    END IF;
    IF old.wait_minutes IS DISTINCT FROM p_minutes THEN
        INSERT INTO inspection_wait_limit(product_id,processtap_id,wait_minutes) VALUES (p_product,p_step,p_minutes)
        ON CONFLICT (product_id,processtap_id) DO UPDATE SET wait_minutes=EXCLUDED.wait_minutes,change_no=inspection_wait_limit.change_no+1;
    END IF;
    RETURN (SELECT jsonb_build_object('wait_minutes',wait_minutes,'change_no',change_no) FROM inspection_wait_limit WHERE product_id=p_product AND processtap_id=p_step);
END $$;

-- Wordt de tijd langer gezet, dan verdwijnt een melding die nu nog niet te laat is en komt zij later terug.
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
 END
$$;

CREATE OR REPLACE FUNCTION quality_notifications_refresh() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT pg_try_advisory_xact_lock(hashtext('quality_notifications_refresh')) THEN RETURN; END IF;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, hal, voor_rollen, bron_id)
    SELECT 'meting_te_laat', 'kritiek', format('%s %s wacht al meer dan %s op de meting van Kwaliteit en kan niet verder', coalesce(b.batchnummer,l.lotnummer), s.code, inspection_wait_text(x.minutes)),
           b.batchnummer, l.lotnummer, pc.locatie, ARRAY['kwaliteit','kwaliteit_meten'], k.id
      FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id JOIN processtap s ON s.id=r.processtap_id JOIN pc ON pc.id=r.pc_id
      CROSS JOIN LATERAL (SELECT inspection_wait_minutes(r.product_id,r.processtap_id) AS minutes) x
      LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id
     WHERE k.status='open' AND k.aangemaakt_op<now()-make_interval(mins=>x.minutes) AND inspection_measurement_missing(r.id)
       AND NOT EXISTS (SELECT 1 FROM melding m WHERE m.soort='meting_te_laat' AND m.bron_id=k.id)
    ON CONFLICT DO NOTHING;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id)
    SELECT v.soort, v.ernst, v.tekst, CASE WHEN w.kind='batch' THEN w.number END, CASE WHEN w.kind='lot' THEN w.number END, v.rollen, w.source_id
      FROM inspection_ready() w
      CROSS JOIN LATERAL (SELECT inspection_wait_minutes(w.product_id,w.step_id) AS minutes) x
      CROSS JOIN LATERAL (VALUES
        ('keuring_klaar','let_op',format('%s staat klaar voor %s',w.number,w.step_name),ARRAY['kwaliteit_meten'],true),
        ('meting_te_laat','kritiek',format('%s wacht al meer dan %s op %s en kan niet verder',w.number,inspection_wait_text(x.minutes),w.step_name),
           ARRAY['kwaliteit','kwaliteit_meten'],w.since<now()-make_interval(mins=>x.minutes))) v(soort,ernst,tekst,rollen,nodig)
     WHERE v.nodig AND NOT EXISTS (SELECT 1 FROM melding m WHERE m.soort=v.soort AND m.bron_id=w.source_id)
    ON CONFLICT DO NOTHING;
END $$;

REVOKE ALL ON TABLE inspection_wait_limit FROM PUBLIC;
REVOKE ALL ON FUNCTION inspection_wait_minutes(uuid,uuid),inspection_wait_text(integer),inspection_ready(),
    inspection_wait_limit_list(uuid),inspection_wait_limit_set(uuid,uuid,integer,integer) FROM PUBLIC;
