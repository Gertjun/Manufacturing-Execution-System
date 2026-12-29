-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
