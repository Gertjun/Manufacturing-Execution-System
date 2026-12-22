-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- #181: de lopende herbewerking van een batch, tot alle verplichte stappen opnieuw zijn gedaan en gekeurd. Zelfde maatstaf als de
-- lotvorming (batch_stap_gedaan). status: open = nog te starten, running = bezig, quality = wacht op Kwaliteit.
CREATE FUNCTION batch_rework(p_batch uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT jsonb_build_object('processtap_code',s.code,'processtap_name',s.naam,'reason',h.reden,'ordered_at',h.aangemaakt_op,
        'status',CASE WHEN h.status='open' THEN 'open'
            WHEN NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.status='open')
             AND EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE r.batch_id=p_batch AND k.status='open') THEN 'quality'
            ELSE 'running' END)
      FROM (SELECT * FROM herbewerking WHERE batch_id=p_batch AND status IN ('open','gestart') ORDER BY (status='open') DESC,aangemaakt_op DESC,id LIMIT 1) h
      JOIN processtap s ON s.id=h.processtap_id JOIN batch b ON b.id=p_batch
     WHERE b.status IN ('in_productie','in_beoordeling')
       AND (h.status='open' OR EXISTS (SELECT 1 FROM batch_route(p_batch) x JOIN processtap ps ON ps.id=x.processtap_id AND ps.niveau='batch'
                                        WHERE x.required AND NOT batch_stap_gedaan(p_batch,ps.id)))
$$;

REVOKE ALL ON FUNCTION batch_rework(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_rework(uuid) IS 'Lopende herbewerking van een batch met stap, reden en stand; NULL als alles opnieuw is gedaan en gekeurd (#181, D176).';
