-- WP5.2b: intern voltooiingscontract per batchtoepassing; geen nieuwe uitvoeringsvrijgave.
SET search_path = fabriek, public;

-- Leesprojectie: expliciete actuele revisie, bewezen poginghistorie en exacte keuring.
-- Een historische snapshot blijft bewijs voor de logische toepassing, niet voor een andere fase.
CREATE FUNCTION control_recipe_occurrence_progress(p_batch uuid,p_revision uuid)
RETURNS TABLE(snapshot_id uuid,occurrence_id uuid,route_position integer,required boolean,
              last_registration_id uuid,last_attempt integer,state text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.id,s.procedural_element_id,r.plek,s.required,a.registration_id,h.max_attempt,
           CASE WHEN h.next_attempt IS NULL THEN 'unresolved'
                WHEN a.registration_id IS NULL THEN 'pending'
                WHEN a.status='open' THEN 'running'
                WHEN a.status<>'afgerond' THEN 'not_completed'
                WHEN k.status IS NOT NULL AND k.status<>'vrijgegeven' THEN 'quality_blocked'
                ELSE 'done' END
      FROM control_recipe_occurrence_route(p_revision) r
      JOIN control_recipe_step s ON s.id=r.control_recipe_step_id
      JOIN control_recipe_step_occurrence o ON o.control_recipe_step_id=s.id AND o.batch_id=p_batch
      CROSS JOIN LATERAL control_recipe_occurrence_attempts(s.id) h
      LEFT JOIN control_recipe_registration_attempt a ON a.batch_id=p_batch
           AND a.procedural_element_id=s.procedural_element_id AND a.poging=h.max_attempt
           AND h.next_attempt IS NOT NULL
      LEFT JOIN keuring k ON k.stapregistratie_id=a.registration_id
     WHERE p_revision=control_recipe_current_revision(p_batch) AND s.execution_level='batch'
     ORDER BY r.plek
$$;

-- Voorlopig uitsluitend lineaire verplichte batchfasen zonder expliciete afhankelijkheden,
-- onbekend niveau of herwerk. Niet gebruiken als operationele start-/lotvrijgave.
CREATE FUNCTION control_recipe_occurrences_complete(p_batch uuid,p_revision uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(p_revision=control_recipe_current_revision(p_batch),false)
       AND EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND b.status='in_productie')
       AND NOT EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=p_batch AND h.released_at IS NULL)
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status IN ('open','gestart'))
       AND NOT EXISTS (SELECT 1 FROM control_recipe_revision r JOIN recipe_dependency d
                        ON d.recipe_version_id=r.recipe_version_id WHERE r.id=p_revision)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                        AND s.processtap_id IS NOT NULL AND s.execution_level IS NULL)
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s
                        JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
                        WHERE s.revision_id=p_revision AND e.kind='phase' AND s.required AND s.processtap_id IS NULL)
       AND EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                    AND s.required AND s.execution_level='batch')
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                        AND s.required AND s.execution_level='batch'
                        AND NOT EXISTS (SELECT 1 FROM control_recipe_occurrence_progress(p_batch,p_revision) p
                                         WHERE p.snapshot_id=s.id AND p.state='done'))
       AND NOT EXISTS (SELECT 1 FROM control_recipe_occurrence_progress(p_batch,p_revision) p
                        WHERE p.state NOT IN ('done','pending') OR (p.required AND p.state<>'done'))
$$;

-- De oude lotgereedheid mag herhaalde definities niet groeperen tot een vrijgave.
-- De bestaande aan mes_app verleende leesfunctie behoudt dezelfde signature en resultaatvorm.
-- SECURITY DEFINER is beperkt tot deze bestaande boolean, met vast zoekpad; geen nieuwe grant.
-- Alleen de afgeschermde booleaanse controle voor de eigen batch wordt toegevoegd.
CREATE OR REPLACE FUNCTION batch_klaar_voor_lot(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND NOT EXISTS (
        SELECT 1 FROM batch_route(p_batch) r JOIN processtap s ON s.id=r.processtap_id AND s.niveau='batch'
         WHERE r.required AND NOT batch_stap_gedaan(p_batch,s.id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status='open')
$$;

-- Geen nieuwe herwerkopdracht op een herhaalde route; bestaande persoonlijke
-- orderfunctie heeft batchslot en autorisatie al gecontroleerd voordat zij schrijft.
DO $wp5$
DECLARE def text; nieuw text; anker text;
BEGIN
    def:=pg_get_functiondef('fabriek.maak_herbewerking(text,text,text,uuid,uuid)'::regprocedure);
    anker:='        IF v_batch.status = ''in_lot'' THEN';
    nieuw:=replace(def,anker,
        '        IF control_recipe_repeats_step(control_recipe_current_revision(v_batch.id)) THEN
            RAISE EXCEPTION ''Herbewerking van herhaalde staptoepassingen is nog niet ondersteund'' USING ERRCODE=''55000'';
        END IF;
'||anker);
    IF nieuw=def THEN RAISE EXCEPTION '0206: herbewerkingsanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;

REVOKE ALL ON FUNCTION control_recipe_occurrence_progress(uuid,uuid),
    control_recipe_occurrences_complete(uuid,uuid),batch_klaar_voor_lot(uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_occurrence_progress(uuid,uuid),
            control_recipe_occurrences_complete(uuid,uuid) FROM mes_app;
    END IF;
END $$;
