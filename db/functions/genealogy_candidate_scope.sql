-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- G-H3a-B3 F01-F05: the candidate graph follows, for EVERY reachable object, the same actual and claimed
-- endpoints as before (round, occurrence, execution link, JSON claims, batch -> lot, attempts) and adds:
--  * F01 the required claims of every reached lot by regime: a lot with a snapshot (modern) must carry the
--    release, revision and version in every composition entry and a non-empty job set of the same size;
--    a key that is present but not a string never vanishes. Absent legacy keys stay absent.
--  * F02 an application points to the snapshot of its lot (0229 FK): a typed snapshot node.
--  * F03 the frozen measurement sources of formation_limits and scale_evidence (batch, registration, value)
--    with the cardinality of their basis; fixed, count and deferred limits legitimately carry none.
--  * F04 a required claim that is absent becomes the explicit kind 'missing', which never resolves,
--    independent of any row. The nil UUID never denotes an object: a nil key is 'missing' as well.
--  * F05 a dispatched, running or completed job must have its batch; a planned or cancelled job need not.
-- jit=off (planner setting only, no rights): the recursive estimate would otherwise trigger JIT compilation.
CREATE OR REPLACE FUNCTION genealogy_candidate_scope(actor uuid,seeds jsonb,product_key uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp SET jit=off AS $$
 WITH RECURSIVE nodes(kind,key) AS (
   SELECT CASE WHEN x->>'key' IS NULL OR (x->>'key')::uuid='00000000-0000-0000-0000-000000000000' THEN 'missing' ELSE x->>'kind' END,
     coalesce((x->>'key')::uuid,'00000000-0000-0000-0000-000000000000') FROM jsonb_array_elements(seeds) x
   UNION
   SELECT CASE WHEN edge.key='00000000-0000-0000-0000-000000000000' THEN 'missing' ELSE edge.kind END,edge.key
   FROM nodes n CROSS JOIN LATERAL (
     -- Executions, inspections and rework on both endpoints.
     SELECT 'reg',r.id FROM stapregistratie r WHERE (n.kind='batch' AND r.batch_id=n.key) OR (n.kind='lot' AND r.lot_id=n.key)
     UNION ALL SELECT 'order',h.id FROM herbewerking h WHERE (n.kind='batch' AND h.batch_id=n.key)
        OR (n.kind='lot' AND h.lot_id=n.key) OR (n.kind='reg' AND h.stapregistratie_id=n.key)
     UNION ALL SELECT 'order',k.herbewerking_id FROM keuring k WHERE n.kind='reg' AND k.stapregistratie_id=n.key
     UNION ALL SELECT 'reg',k.stapregistratie_id FROM keuring k WHERE n.kind='order' AND k.herbewerking_id=n.key
     UNION ALL SELECT 'reg',h.stapregistratie_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT v.kind,v.key FROM rework_order_application x CROSS JOIN LATERAL (VALUES
        ('reg',x.source_registration_id),('crstep',x.requested_snapshot_id)) v(kind,key) WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'order',x.order_id FROM rework_order_application x WHERE n.kind='reg' AND x.source_registration_id=n.key
     UNION ALL SELECT v.kind,v.key FROM stapregistratie r CROSS JOIN LATERAL (VALUES
        ('batch',r.batch_id),('lot',r.lot_id),('crstep',r.control_recipe_step_id),('occurrence',r.procedural_element_id)) v(kind,key)
        WHERE n.kind='reg' AND r.id=n.key
     -- Historical execution link of a registration (0203): link revision and executed steps.
     UNION ALL SELECT 'revision',l.revision_id FROM control_recipe_execution_link l WHERE n.kind='reg' AND l.stapregistratie_id=n.key
     UNION ALL SELECT 'crstep',e.control_recipe_step_id FROM control_recipe_execution_link l
        JOIN control_recipe_execution_step e ON e.execution_link_id=l.id WHERE n.kind='reg' AND l.stapregistratie_id=n.key
     UNION ALL SELECT v.kind,v.key FROM herbewerking h CROSS JOIN LATERAL (VALUES
        ('batch',h.batch_id),('lot',h.lot_id)) v(kind,key) WHERE n.kind='order' AND h.id=n.key
     -- Lot attempts are objects of their own: a dangling application id is a node that does not resolve.
     UNION ALL SELECT 'application',t.application_id FROM lot_contract_attempt t WHERE n.kind='reg' AND t.registration_id=n.key
     UNION ALL SELECT 'reg',t.registration_id FROM lot_contract_attempt t WHERE n.kind='application' AND t.application_id=n.key
     -- F02: an application references the snapshot of its lot, which is a node of its own.
     UNION ALL SELECT v.kind,v.key FROM lot_contract_application a CROSS JOIN LATERAL (VALUES
        ('lot',a.lot_id),('snapshot',a.lot_id),('binding',a.recipe_binding_id),('occurrence',a.recipe_occurrence_id),
        ('binding',coalesce((a.application->>'source_step_id')::uuid,'00000000-0000-0000-0000-000000000000')),
        ('occurrence',coalesce((a.application->>'occurrence_id')::uuid,'00000000-0000-0000-0000-000000000000'))) v(kind,key)
        WHERE n.kind='application' AND a.id=n.key
     UNION ALL SELECT 'lot',n.key WHERE n.kind='snapshot'
     -- Lot context: members, applications, parent, every claiming work request, snapshot columns and claims.
     UNION ALL SELECT 'batch',b.id FROM batch b WHERE n.kind='lot' AND b.lot_id=n.key
     UNION ALL SELECT 'application',a.id FROM lot_contract_application a WHERE n.kind='lot' AND a.lot_id=n.key
     UNION ALL SELECT 'request',f.work_request_id FROM lot_control_recipe f WHERE n.kind='lot' AND f.lot_id=n.key
     UNION ALL SELECT 'request',w.id FROM work_request w WHERE n.kind='lot' AND w.lot_id=n.key
     -- G-H3a-B4 N01: a lot whose formation regime requires the contract needs its snapshot, whatever else
     -- vanished: a durable activation of the parent or a claiming request (a planned activation without a
     -- formed lot is not reached here), or lot requirements in the norm version (same rule as the anchor).
     UNION ALL SELECT 'snapshot',l.id FROM lot l WHERE n.kind='lot' AND l.id=n.key AND (
        EXISTS (SELECT FROM work_request x JOIN work_request_lot_activation act ON act.work_request_id=x.id
          WHERE x.lot_id=l.id OR x.id IN (SELECT f.work_request_id FROM lot_control_recipe f WHERE f.lot_id=l.id))
        OR EXISTS (SELECT FROM lot_control_recipe f JOIN work_request x ON x.id=f.work_request_id
          JOIN recipe_release rr ON rr.id=x.norm_recipe_release_id WHERE f.lot_id=l.id
          AND (EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=rr.recipe_version_id)
            OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=rr.recipe_version_id)
            OR EXISTS (SELECT FROM recipe_lot_material_scale sc WHERE sc.recipe_version_id=rr.recipe_version_id))))
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL (SELECT s.evidence->'candidate' AS c) cand CROSS JOIN LATERAL (VALUES
        ('request',s.work_request_id),('release',s.original_release_id),('release',s.selected_release_id),
        ('version',s.recipe_version_id),('round',s.review_round_id),('binding',s.formation_binding_id),
        ('reg',s.formation_registration_id),
        ('request',(cand.c->>'request_id')::uuid),('release',(cand.c->>'original_release_id')::uuid),
        ('release',(cand.c->>'selected_release_id')::uuid),('version',(cand.c->>'recipe_version_id')::uuid),
        ('round',(cand.c->>'review_round_id')::uuid),('binding',(cand.c#>>'{formation,step_binding_id}')::uuid),
        ('occurrence',(cand.c#>>'{formation,occurrence_id}')::uuid),
        ('request',(cand.c#>>'{source_evidence,request_id}')::uuid),
        ('release',(cand.c#>>'{source_evidence,original_release_id}')::uuid),
        ('product',(cand.c#>>'{source_evidence,product_id}')::uuid),
        -- F01: a modern lot always has its parent formation record.
        ('request',(SELECT f.work_request_id FROM lot_control_recipe f WHERE f.lot_id=s.lot_id))) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- F01: the frozen job set of a modern lot is non-empty (the writer freezes at least one job); an empty or
     -- non-array set has lost its identities and the single null element below yields 'missing'. A count that
     -- differs from the composition is a contradiction the reader reports, not a lost identity.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}')='array'
          AND jsonb_array_length(s.evidence#>'{candidate,source_evidence,jobs}')>0
          THEN s.evidence#>'{candidate,source_evidence,jobs}' ELSE '[null]' END) j(item)
        CROSS JOIN LATERAL (VALUES ('job',(j.item->>'job_id')::uuid),('revision',(j.item->>'revision_id')::uuid),
          ('batch',(j.item->>'batch_id')::uuid),('release',(j.item->>'revision_release_id')::uuid),
          ('release',(j.item->>'job_release_id')::uuid),('version',(j.item->>'recipe_version_id')::uuid)) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- Frozen lot applications: non-empty, and every claimed position has its application row.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.evidence#>'{candidate,lot_applications}')='array'
          AND jsonb_array_length(s.evidence#>'{candidate,lot_applications}')>0
          THEN s.evidence#>'{candidate,lot_applications}' ELSE '[null]' END) WITH ORDINALITY a(item,pos)
        CROSS JOIN LATERAL (VALUES ('binding',(a.item->>'source_step_id')::uuid),('occurrence',(a.item->>'occurrence_id')::uuid),
          ('application',(SELECT x.id FROM lot_contract_application x WHERE x.lot_id=s.lot_id AND x.position=a.pos))) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     -- F03: frozen measurement sources of every limit (formation_limits and scale_evidence). A measured,
     -- summed limit needs one source per frozen job; fixed, count and deferred limits carry an empty array.
     -- G-H3a-B4 N02: every snapshot writer since 0228 freezes both arrays and, since 0247, a sources array
     -- per limit. No non-fictive older snapshot exists (no pilot, D97), so absent arrays are 'missing'.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_contract_snapshot s
        CROSS JOIN LATERAL (SELECT lim.item FROM jsonb_array_elements(CASE
            WHEN jsonb_typeof(s.evidence#>'{candidate,formation_limits}')='array' THEN s.evidence#>'{candidate,formation_limits}'
            ELSE '[null]' END) lim(item)
          UNION ALL SELECT lim.item FROM jsonb_array_elements(CASE
            WHEN jsonb_typeof(s.evidence#>'{candidate,scale_evidence,limits}')='array' THEN s.evidence#>'{candidate,scale_evidence,limits}'
            ELSE '[null]' END) lim(item)) l
        CROSS JOIN LATERAL jsonb_array_elements(CASE
            WHEN jsonb_typeof(l.item) IS DISTINCT FROM 'object' THEN '[null]'
            WHEN l.item->>'basis'='measured_mass' AND l.item->'deferred' IS DISTINCT FROM 'true'::jsonb
              AND (jsonb_typeof(l.item->'sources') IS DISTINCT FROM 'array' OR jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}') IS DISTINCT FROM 'array'
                OR jsonb_array_length(l.item->'sources')<>jsonb_array_length(s.evidence#>'{candidate,source_evidence,jobs}')
                OR jsonb_array_length(l.item->'sources')=0) THEN '[null]'
            WHEN jsonb_typeof(l.item->'sources')='array' THEN l.item->'sources'
            ELSE '[null]' END) src(item)
        CROSS JOIN LATERAL (VALUES ('batch',(src.item->>'batch_id')::uuid),('reg',(src.item->>'attempt_id')::uuid),
          ('value',(src.item->>'value_id')::uuid)) v(kind,key)
        WHERE n.kind='lot' AND s.lot_id=n.key
     UNION ALL SELECT 'reg',x.stapregistratie_id FROM waarde x WHERE n.kind='value' AND x.id=n.key
     -- F01: frozen composition of every reached lot. Identities by number/code; an empty or non-array
     -- composition is 'missing'. Recipe keys: required for a modern lot, and never a present non-string.
     UNION ALL SELECT v.kind,coalesce(v.key,'00000000-0000-0000-0000-000000000000') FROM lot_control_recipe f
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(f.composition)='array' AND jsonb_array_length(f.composition)>0
          THEN f.composition ELSE '[null]' END) e(item)
        CROSS JOIN LATERAL (VALUES
          ('batch',(SELECT b.id FROM batch b WHERE b.batchnummer=e.item->>'batchnummer')),
          ('job',(SELECT j.id FROM job_order j WHERE j.code=e.item->>'job_order_code')),
          ('cr',(SELECT c.id FROM control_recipe c WHERE c.code=e.item->>'control_recipe_code'))) v(kind,key)
        WHERE n.kind='lot' AND f.lot_id=n.key
     UNION ALL SELECT k.kind,coalesce(CASE WHEN jsonb_typeof(e.item->k.field)='string' THEN (e.item->>k.field)::uuid END,
          '00000000-0000-0000-0000-000000000000') FROM lot_control_recipe f
        CROSS JOIN LATERAL (SELECT EXISTS (SELECT FROM lot_contract_snapshot s WHERE s.lot_id=f.lot_id) AS modern) m
        CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(f.composition)='array' THEN f.composition ELSE '[]' END) e(item)
        CROSS JOIN LATERAL (VALUES ('release','recipe_release_id'),('revision','control_recipe_revision_id'),
          ('version','master_recipe_version_id')) k(kind,field)
        WHERE n.kind='lot' AND f.lot_id=n.key AND (m.modern OR e.item ? k.field)
     -- Work request: production order, lot, norm, durable activation and every job, cancelled included.
     UNION ALL SELECT v.kind,v.key FROM work_request w CROSS JOIN LATERAL (VALUES
        ('po',w.production_order_id),('lot',w.lot_id),('release',w.norm_recipe_release_id)) v(kind,key) WHERE n.kind='request' AND w.id=n.key
     UNION ALL SELECT v.kind,v.key FROM work_request_lot_activation act CROSS JOIN LATERAL (VALUES
        ('release',act.original_release_id),('release',act.selected_release_id)) v(kind,key)
        WHERE n.kind='request' AND act.work_request_id=n.key
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='request' AND j.work_request_id=n.key
     -- Batch, job order and control recipe in both directions, including the actual lot of a batch.
     UNION ALL SELECT 'lot',b.lot_id FROM batch b WHERE n.kind='batch' AND b.id=n.key
     UNION ALL SELECT 'job',j.id FROM job_order j WHERE n.kind='batch' AND j.batch_id=n.key
     UNION ALL SELECT 'cr',c.id FROM control_recipe c WHERE (n.kind='batch' AND c.batch_id=n.key) OR (n.kind='job' AND c.job_order_id=n.key)
     -- F05: dispatch assigns the batch (planned -> dispatched); from then on it is required.
     UNION ALL SELECT v.kind,v.key FROM job_order j CROSS JOIN LATERAL (VALUES
        ('batch',CASE WHEN j.batch_id IS NULL AND j.status IN ('dispatched','in_execution','completed')
           THEN '00000000-0000-0000-0000-000000000000'::uuid ELSE j.batch_id END),
        ('request',j.work_request_id),('release',j.recipe_release_id)) v(kind,key) WHERE n.kind='job' AND j.id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe c CROSS JOIN LATERAL (VALUES
        ('batch',c.batch_id),('job',c.job_order_id)) v(kind,key) WHERE n.kind='cr' AND c.id=n.key
     UNION ALL SELECT 'revision',rv.id FROM control_recipe_revision rv WHERE n.kind='cr' AND rv.control_recipe_id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe_revision rv CROSS JOIN LATERAL (VALUES
        ('cr',rv.control_recipe_id),('release',rv.recipe_release_id),('version',rv.recipe_version_id)) v(kind,key)
        WHERE n.kind='revision' AND rv.id=n.key
     UNION ALL SELECT v.kind,v.key FROM control_recipe_step st CROSS JOIN LATERAL (VALUES
        ('revision',st.revision_id),('occurrence',st.procedural_element_id)) v(kind,key) WHERE n.kind='crstep' AND st.id=n.key
     -- Recipe identities resolve to the version whose master recipe carries the product context.
     UNION ALL SELECT v.kind,v.key FROM recipe_release r CROSS JOIN LATERAL (VALUES
        ('version',r.recipe_version_id),('round',r.round_id)) v(kind,key) WHERE n.kind='release' AND r.id=n.key
     UNION ALL SELECT 'version',q.recipe_version_id FROM recipe_review_round q WHERE n.kind='round' AND q.id=n.key
     UNION ALL SELECT v.kind,v.key FROM recipe_step_binding sb CROSS JOIN LATERAL (VALUES
        ('version',sb.recipe_version_id),('occurrence',sb.procedural_element_id)) v(kind,key) WHERE n.kind='binding' AND sb.id=n.key
     UNION ALL SELECT 'version',pe.recipe_version_id FROM recipe_procedural_element pe WHERE n.kind='occurrence' AND pe.id=n.key
   ) edge(kind,key) WHERE edge.key IS NOT NULL AND n.kind<>'missing'
 ), resolved AS (
   SELECT n.kind,n.key,
     CASE n.kind
       WHEN 'missing' THEN false
       WHEN 'lot' THEN EXISTS (SELECT FROM lot WHERE id=n.key)
       WHEN 'batch' THEN EXISTS (SELECT FROM batch WHERE id=n.key)
       WHEN 'reg' THEN EXISTS (SELECT FROM stapregistratie WHERE id=n.key)
       WHEN 'order' THEN EXISTS (SELECT FROM herbewerking WHERE id=n.key)
       WHEN 'job' THEN EXISTS (SELECT FROM job_order WHERE id=n.key)
       WHEN 'cr' THEN EXISTS (SELECT FROM control_recipe WHERE id=n.key)
       WHEN 'revision' THEN EXISTS (SELECT FROM control_recipe_revision WHERE id=n.key)
       WHEN 'crstep' THEN EXISTS (SELECT FROM control_recipe_step WHERE id=n.key)
       WHEN 'request' THEN EXISTS (SELECT FROM work_request WHERE id=n.key)
       WHEN 'po' THEN EXISTS (SELECT FROM production_order WHERE id=n.key)
       WHEN 'release' THEN EXISTS (SELECT FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN EXISTS (SELECT FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
       WHEN 'round' THEN EXISTS (SELECT FROM recipe_review_round WHERE id=n.key)
       WHEN 'binding' THEN EXISTS (SELECT FROM recipe_step_binding WHERE id=n.key)
       WHEN 'occurrence' THEN EXISTS (SELECT FROM recipe_procedural_element WHERE id=n.key)
       WHEN 'application' THEN EXISTS (SELECT FROM lot_contract_application WHERE id=n.key)
       WHEN 'snapshot' THEN EXISTS (SELECT FROM lot_contract_snapshot WHERE lot_id=n.key)
       WHEN 'value' THEN EXISTS (SELECT FROM waarde WHERE id=n.key)
       WHEN 'product' THEN EXISTS (SELECT FROM product WHERE id=n.key)
       ELSE false END AS has_row,
     CASE n.kind
       WHEN 'batch' THEN (SELECT b.product_id FROM batch b WHERE b.id=n.key)
       WHEN 'reg' THEN (SELECT r.product_id FROM stapregistratie r WHERE r.id=n.key)
       WHEN 'po' THEN (SELECT o.product_id FROM production_order o WHERE o.id=n.key)
       WHEN 'release' THEN (SELECT m.product_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE r.id=n.key)
       WHEN 'version' THEN (SELECT m.product_id FROM master_recipe_version v JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=n.key)
       WHEN 'product' THEN n.key
     END AS product_id
   FROM nodes n
 )
 -- Each distinct product context once (B1-F07); every non-NULL product must resolve to a product row.
 , products AS MATERIALIZED (SELECT DISTINCT product_id FROM resolved WHERE kind IN ('batch','reg','po','release','version','product'))
 -- G-H3a-B4 N02: a fully resolved and authorized source set must also be the writer's set
 -- (work_request_lot_formation_limits): both frozen copies identical, one limit per frozen rule, a known
 -- basis, sources only for a summed measured limit, and there exactly one unique batch, attempt and value per
 -- frozen participant, linked as batch -> its own batch attempt -> its own value, equal to the frozen
 -- measurement, received before the cutoff and not replaced before it. Otherwise: a contradiction.
 , source_defects AS MATERIALIZED (
   SELECT EXISTS (
     SELECT FROM resolved l JOIN lot_contract_snapshot s ON s.lot_id=l.key
     CROSS JOIN LATERAL (SELECT s.evidence->'candidate' AS c,
       CASE WHEN jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}')='array' THEN s.evidence#>'{candidate,source_evidence,jobs}' ELSE '[]' END AS jobs,
       CASE WHEN jsonb_typeof(s.evidence#>'{candidate,formation_limits}')='array' THEN s.evidence#>'{candidate,formation_limits}' ELSE '[]' END AS limits) cand
     WHERE l.kind='lot' AND (
       cand.c->'formation_limits' IS DISTINCT FROM cand.c#>'{scale_evidence,limits}'
       OR jsonb_typeof(cand.c->'scale_rules') IS DISTINCT FROM 'array'
       OR jsonb_array_length(cand.limits)<>CASE WHEN jsonb_typeof(cand.c->'scale_rules')='array' THEN jsonb_array_length(cand.c->'scale_rules') END
       OR EXISTS (SELECT FROM jsonb_array_elements(cand.limits) lim(item)
         CROSS JOIN LATERAL (SELECT lim.item->>'basis' AS basis,
           CASE WHEN jsonb_typeof(lim.item->'deferred')='boolean' THEN (lim.item->>'deferred')::boolean END AS deferred,
           CASE WHEN jsonb_typeof(lim.item->'sources')='array' THEN lim.item->'sources' ELSE '[]' END AS sources) d
         WHERE d.basis IS NULL OR d.basis NOT IN ('fixed','batch_count','measured_mass') OR d.deferred IS NULL
           OR (d.deferred AND d.basis<>'measured_mass')
           OR (NOT (d.basis='measured_mass' AND NOT d.deferred) AND jsonb_array_length(d.sources)<>0)
           OR (d.basis='measured_mass' AND NOT d.deferred AND (
             (SELECT count(DISTINCT x->>'batch_id')<>jsonb_array_length(cand.jobs) OR count(DISTINCT x->>'attempt_id')<>jsonb_array_length(cand.jobs)
                OR count(DISTINCT x->>'value_id')<>jsonb_array_length(cand.jobs) OR count(*)<>jsonb_array_length(cand.jobs)
              FROM jsonb_array_elements(d.sources) x)
             OR (SELECT array_agg(x->>'batch_id' ORDER BY x->>'batch_id') FROM jsonb_array_elements(d.sources) x)
               IS DISTINCT FROM (SELECT array_agg(j->>'batch_id' ORDER BY j->>'batch_id') FROM jsonb_array_elements(cand.jobs) j)
             OR EXISTS (SELECT FROM jsonb_array_elements(d.sources) x
               LEFT JOIN stapregistratie a ON a.id=(x->>'attempt_id')::uuid
               LEFT JOIN waarde v ON v.id=(x->>'value_id')::uuid
               WHERE a.batch_id IS DISTINCT FROM (x->>'batch_id')::uuid OR a.lot_id IS NOT NULL OR a.status IS DISTINCT FROM 'afgerond'
                 OR v.stapregistratie_id IS DISTINCT FROM a.id
                 OR (x->>'measured')::numeric IS DISTINCT FROM v.gemeten
                 OR (x->>'received_at')::timestamptz IS DISTINCT FROM v.ontvangen_op
                 OR NOT (a.afgerond_ontvangen_op<(cand.c->>'measurement_cutoff')::timestamptz)
                 OR NOT (v.ontvangen_op<(cand.c->>'measurement_cutoff')::timestamptz)
                 OR EXISTS (SELECT FROM waarde r WHERE r.vervangt_waarde_id=v.id
                   AND r.ontvangen_op<(cand.c->>'measurement_cutoff')::timestamptz)))))))
   AS defect)
 SELECT CASE
   WHEN EXISTS (SELECT FROM resolved WHERE NOT has_row) THEN 'denied'
   WHEN EXISTS (SELECT FROM products p WHERE p.product_id IS NOT NULL AND NOT EXISTS (SELECT FROM product WHERE id=p.product_id)) THEN 'denied'
   WHEN EXISTS (SELECT FROM products WHERE authorization_read_execution(actor,product_id) IS NOT TRUE) THEN 'denied'
   WHEN EXISTS (SELECT FROM resolved l WHERE l.kind='lot' AND NOT EXISTS (SELECT FROM batch b WHERE b.lot_id=l.key))
        AND authorization_read_execution(actor,NULL) IS NOT TRUE THEN 'denied'
   WHEN (SELECT defect FROM source_defects) THEN 'inconsistent'
   -- Everything resolved and authorized: an order or recipe context of another product is a contradiction.
   WHEN product_key IS NOT NULL AND EXISTS (SELECT FROM resolved WHERE kind IN ('po','release','version','product')
                AND product_id IS DISTINCT FROM product_key) THEN 'inconsistent'
   ELSE 'authorized' END
$$;

REVOKE ALL ON FUNCTION genealogy_candidate_scope(uuid,jsonb,uuid),genealogy_actor(uuid),
 genealogy_history(uuid,uuid[],boolean,text),lot_genealogy_read(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION genealogy_candidate_scope(uuid,jsonb,uuid),genealogy_history(uuid,uuid[],boolean,text),
 lot_genealogy_read(text) FROM PUBLIC;
