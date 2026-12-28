-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
