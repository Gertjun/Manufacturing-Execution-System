-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_candidate_scope(actor uuid,seeds jsonb,product_key uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH RECURSIVE nodes(kind,key) AS (
   SELECT x->>'kind',(x->>'key')::uuid FROM jsonb_array_elements(seeds) x
   UNION
   SELECT edge.kind,edge.key FROM nodes n CROSS JOIN LATERAL (
     -- Executions, inspections and rework on both endpoints (unchanged from 0263).
     SELECT 'reg',r.id FROM stapregistratie r WHERE (n.kind='batch' AND r.batch_id=n.key) OR (n.kind='lot' AND r.lot_id=n.key)
     UNION ALL SELECT 'order',h.id FROM herbewerking h WHERE (n.kind='batch' AND h.batch_id=n.key)
        OR (n.kind='lot' AND h.lot_id=n.key) OR (n.kind='reg' AND h.stapregistratie_id=n.key)
     UNION ALL SELECT 'order',k.herbewerking_id FROM keuring k WHERE n.kind='reg' AND k.stapregistratie_id=n.key
     UNION ALL SELECT 'reg',k.stapregistratie_id FROM keuring k WHERE n.kind='order' AND k.herbewerking_id=n.key
     UNION ALL SELECT 'reg',h.stapregistratie_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'reg',x.source_registration_id FROM rework_order_application x WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'order',x.order_id FROM rework_order_application x WHERE n.kind='reg' AND x.source_registration_id=n.key
     UNION ALL SELECT 'crstep',x.requested_snapshot_id FROM rework_order_application x WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'crstep',r.control_recipe_step_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'batch',r.batch_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'lot',r.lot_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'batch',h.batch_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'lot',h.lot_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'lot',a.lot_id FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
        WHERE n.kind='reg' AND t.registration_id=n.key
     UNION ALL SELECT 'reg',t.registration_id FROM lot_contract_application a JOIN lot_contract_attempt t ON t.application_id=a.id
        WHERE n.kind='lot' AND a.lot_id=n.key
     -- Lot context: members, parent, snapshot, applications, every work request claiming the lot.
     UNION ALL SELECT 'batch',b.id FROM batch b WHERE n.kind='lot' AND b.lot_id=n.key
     UNION ALL SELECT 'request',f.work_request_id FROM lot_control_recipe f WHERE n.kind='lot' AND f.lot_id=n.key
     UNION ALL SELECT 'request',w.id FROM work_request w WHERE n.kind='lot' AND w.lot_id=n.key
     UNION ALL SELECT v.kind,v.key FROM lot_contract_snapshot s CROSS JOIN LATERAL (VALUES
        ('request',s.work_request_id),('release',s.original_release_id),('release',s.selected_release_id),
        ('version',s.recipe_version_id),('round',s.review_round_id),('binding',s.formation_binding_id),
        ('reg',s.formation_registration_id)) v(kind,key) WHERE n.kind='lot' AND s.lot_id=n.key
     UNION ALL SELECT v.kind,v.key FROM lot_contract_application a CROSS JOIN LATERAL (VALUES
        ('binding',a.recipe_binding_id),('occurrence',a.recipe_occurrence_id)) v(kind,key) WHERE n.kind='lot' AND a.lot_id=n.key
     -- Work request: lot, norm, durable activation (both releases) and every job, cancelled included.
     UNION ALL SELECT v.kind,v.key FROM work_request w CROSS JOIN LATERAL (VALUES
        ('lot',w.lot_id),('release',w.norm_recipe_release_id)) v(kind,key) WHERE n.kind='request' AND w.id=n.key
     UNION ALL SELECT v.kind,v.key FROM work_request_lot_activation act CROSS JOIN LATERAL (VALUES
        ('release',act.original_release_id),('release',act.selected_release_id)) v(kind,key)
        WHERE n.kind='request' AND act.work_request_id=n.key
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='request' AND j.work_request_id=n.key
     -- Batch, job order and control recipe in both directions, including deviating endpoints.
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='batch' AND j.batch_id=n.key
     UNION ALL SELECT 'cr',c.id FROM control_recipe c WHERE (n.kind='batch' AND c.batch_id=n.key) OR (n.kind='job' AND c.job_order_id=n.key)
     UNION ALL SELECT v.kind,v.key FROM job_order j CROSS JOIN LATERAL (VALUES
        ('batch',j.batch_id),('request',j.work_request_id),('release',j.recipe_release_id)) v(kind,key) WHERE n.kind='job' AND j.id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe c CROSS JOIN LATERAL (VALUES
        ('batch',c.batch_id),('job',c.job_order_id)) v(kind,key) WHERE n.kind='cr' AND c.id=n.key
     UNION ALL SELECT 'revision',rv.id FROM control_recipe_revision rv WHERE n.kind='cr' AND rv.control_recipe_id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe_revision rv CROSS JOIN LATERAL (VALUES
        ('cr',rv.control_recipe_id),('release',rv.recipe_release_id),('version',rv.recipe_version_id)) v(kind,key)
        WHERE n.kind='revision' AND rv.id=n.key
     UNION ALL SELECT 'revision',st.revision_id FROM control_recipe_step st WHERE n.kind='crstep' AND st.id=n.key
     -- Recipe identities resolve to the version whose master recipe carries the product context.
     UNION ALL SELECT 'version',r.recipe_version_id FROM recipe_release r WHERE n.kind='release' AND r.id=n.key
     UNION ALL SELECT 'version',q.recipe_version_id FROM recipe_review_round q WHERE n.kind='round' AND q.id=n.key
     UNION ALL SELECT 'version',sb.recipe_version_id FROM recipe_step_binding sb WHERE n.kind='binding' AND sb.id=n.key
     UNION ALL SELECT 'version',pe.recipe_version_id FROM recipe_procedural_element pe WHERE n.kind='occurrence' AND pe.id=n.key
   ) edge(kind,key) WHERE n.key IS NOT NULL AND edge.key IS NOT NULL
 ), resolved AS (
   -- has_row: the referenced row exists. scoped: a product context must be read-authorized (NULL = proven productless).
   SELECT n.kind,n.key,
     CASE n.kind
       WHEN 'lot' THEN EXISTS (SELECT FROM lot WHERE id=n.key)
       WHEN 'batch' THEN EXISTS (SELECT FROM batch WHERE id=n.key)
       WHEN 'reg' THEN EXISTS (SELECT FROM stapregistratie WHERE id=n.key)
       WHEN 'order' THEN EXISTS (SELECT FROM herbewerking WHERE id=n.key)
       WHEN 'job' THEN EXISTS (SELECT FROM job_order WHERE id=n.key)
       WHEN 'cr' THEN EXISTS (SELECT FROM control_recipe WHERE id=n.key)
       WHEN 'revision' THEN EXISTS (SELECT FROM control_recipe_revision WHERE id=n.key)
       WHEN 'crstep' THEN EXISTS (SELECT FROM control_recipe_step WHERE id=n.key)
       WHEN 'request' THEN EXISTS (SELECT FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=n.key)
       WHEN 'release' THEN EXISTS (SELECT FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN EXISTS (SELECT FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
       WHEN 'round' THEN EXISTS (SELECT FROM recipe_review_round WHERE id=n.key)
       WHEN 'binding' THEN EXISTS (SELECT FROM recipe_step_binding WHERE id=n.key)
       WHEN 'occurrence' THEN EXISTS (SELECT FROM recipe_procedural_element WHERE id=n.key)
       ELSE false END AS has_row,
     CASE n.kind
       WHEN 'batch' THEN (SELECT b.product_id FROM batch b WHERE b.id=n.key)
       WHEN 'reg' THEN (SELECT r.product_id FROM stapregistratie r WHERE r.id=n.key)
       WHEN 'request' THEN (SELECT o.product_id FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=n.key)
       WHEN 'release' THEN (SELECT m.product_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN (SELECT m.product_id FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
     END AS product_id
   FROM nodes n
 )
 -- B1-F07: authorize each distinct product context once (not per node or member). The lot rule is the
 -- rule of authorization_read_lot: every member batch and lot registration is a node through the lot
 -- edges above, so their products are checked here; an empty lot needs the unbounded grant.
 , products AS MATERIALIZED (SELECT DISTINCT product_id FROM resolved WHERE kind IN ('batch','reg','request','release','version'))
 SELECT CASE
   WHEN EXISTS (SELECT FROM resolved WHERE key IS NULL OR NOT has_row) THEN 'denied'
   WHEN EXISTS (SELECT FROM products WHERE authorization_read_execution(actor,product_id) IS NOT TRUE) THEN 'denied'
   WHEN EXISTS (SELECT FROM resolved l WHERE l.kind='lot' AND NOT EXISTS (SELECT FROM batch b WHERE b.lot_id=l.key))
        AND authorization_read_execution(actor,NULL) IS NOT TRUE THEN 'denied'
   -- Everything is authorized: a recipe or order context of another product is a contradiction, not a secret.
   WHEN product_key IS NOT NULL AND EXISTS (SELECT FROM resolved WHERE kind IN ('request','release','version')
                AND product_id IS DISTINCT FROM product_key) THEN 'inconsistent'
   ELSE 'authorized' END
$$;

REVOKE ALL ON FUNCTION genealogy_candidate_scope(uuid,jsonb,uuid),genealogy_actor(uuid),
 genealogy_history(uuid,uuid[],boolean,text),lot_genealogy_read(text) FROM PUBLIC;
