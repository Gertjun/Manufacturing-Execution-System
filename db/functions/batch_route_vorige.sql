-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Vorige verplichte batchstap in de route van de batch (NULL bij de eerste).
CREATE FUNCTION batch_route_vorige(p_batch uuid,p_stap uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    WITH r AS (SELECT x.processtap_id,x.plek,x.required FROM batch_route(p_batch) x JOIN processtap s ON s.id=x.processtap_id AND s.niveau='batch')
    SELECT v.processtap_id FROM r v JOIN r deze ON deze.processtap_id=p_stap
     WHERE v.plek<deze.plek AND v.required ORDER BY v.plek DESC LIMIT 1
$$;
