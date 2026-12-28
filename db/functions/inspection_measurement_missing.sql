-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Ontbreekt er nog een verplichte meting van Kwaliteit?
CREATE FUNCTION inspection_measurement_missing(p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM stapregistratie r JOIN veld v ON v.processtap_id=r.processtap_id
   WHERE r.id=p_registration AND v.actief AND v.verplicht AND v.gemeten_door='kwaliteit'
     AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id=r.id AND w.veld_id=v.id))
$$;

REVOKE ALL ON FUNCTION inspection_measurement_missing(uuid),inspection_ready_key(text,text,timestamptz),
    notification_task_open(uuid,text,uuid,uuid),quality_notifications_refresh() FROM PUBLIC;
