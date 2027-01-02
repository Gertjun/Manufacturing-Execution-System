-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
