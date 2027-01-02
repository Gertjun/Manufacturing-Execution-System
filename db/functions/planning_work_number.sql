-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Het nummer waaronder de vloer dit werk kent; zonder nummer de opdracht.
CREATE FUNCTION planning_work_number(p_job uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT coalesce((SELECT b.batchnummer FROM batch b WHERE b.id=j.batch_id),(SELECT l.lotnummer FROM lot l WHERE l.id=j.lot_id),j.code) FROM job_order j WHERE j.id=p_job
$$;
