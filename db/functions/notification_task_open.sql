-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
