-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
