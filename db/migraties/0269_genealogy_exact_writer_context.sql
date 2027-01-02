-- H3a-B7 (G-H3a-B6 F01-F02): complete CREATE OR REPLACE definitions (D145); 0264-0268 stay unchanged.
-- F01 the frozen scale rules field by field, the limit unit, the exact executed snapshot step in the route
-- and the full parameter context of every measured source, NULL-safe; F02 the 0210 source with its own route
-- position and both boundaries (order, then start) in finite, causal order. No new rights.
SET search_path=fabriek,public;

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
        -- G-H3a-B5 R01: every release that can still be traced to the lot counts, so the requirement does not
        -- vanish with the parent or the activation: the norm of the parent, of every claiming request, and
        -- the release of every member's job.
        OR EXISTS (SELECT FROM recipe_release rr WHERE rr.id IN (
            SELECT x.norm_recipe_release_id FROM lot_control_recipe f JOIN work_request x ON x.id=f.work_request_id WHERE f.lot_id=l.id
            UNION SELECT x.norm_recipe_release_id FROM work_request x WHERE x.lot_id=l.id
            UNION SELECT j.recipe_release_id FROM batch b JOIN job_order j ON j.batch_id=b.id WHERE b.lot_id=l.id)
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
        -- G-H3a-B5 R02: every claimed source is traversed, also beyond the frozen job count (a resolvable
        -- extra source is a contradiction, not skipped); fewer sources than participants is 'missing'.
        CROSS JOIN LATERAL (SELECT x.item FROM jsonb_array_elements(CASE
              WHEN jsonb_typeof(l.item) IS DISTINCT FROM 'object' OR jsonb_typeof(l.item->'sources') IS DISTINCT FROM 'array' THEN '[null]'
              ELSE l.item->'sources' END) x(item)
          UNION ALL SELECT NULL::jsonb WHERE jsonb_typeof(l.item)='object' AND l.item->>'basis'='measured_mass'
            AND l.item->'deferred' IS DISTINCT FROM 'true'::jsonb
            AND (jsonb_typeof(l.item->'sources') IS DISTINCT FROM 'array' OR jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}') IS DISTINCT FROM 'array'
              OR jsonb_array_length(l.item->'sources')<jsonb_array_length(s.evidence#>'{candidate,source_evidence,jobs}')
              OR jsonb_array_length(l.item->'sources')=0)) src(item)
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
 -- G-H3a-B4 N02 / G-H3a-B5 R02: a fully resolved and authorized source set must also be the writer's own set
 -- (work_request_lot_formation_limits, 0247): both frozen copies and their cutoffs identical; exactly one
 -- limit per scale rule of the frozen recipe version (rule_id, category, basis, aggregation); sources only for
 -- a summed measured limit, and there per frozen participant exactly one unique batch, attempt and value:
 -- the batch's own completed attempt of the mass parameter's occurrence on the frozen revision, its value of
 -- the bound field with a control recipe parameter in the rule's unit, positive and finite, equal to the
 -- frozen measurement. Historical state at the cutoff, never current progress: received before it, not
 -- replaced before it, the last of a unique contiguous attempt history then, its inspection released by
 -- then, and no rework start at or before the occurrence between the attempt and the cutoff (unknown route
 -- position fails closed). Row times are compared with the snapshot's cutoff column, which genealogy_contract
 -- requires to equal the frozen cutoff; the frozen receipt time equals the value's row. The fictive dataset
 -- tools move evidence times together with row times (tools/testdata/kern.ts, tools/pakket/naar_nu.sql).
 , frozen_limits AS MATERIALIZED (
   SELECT s.lot_id,s.measurement_cutoff AS cutoff,s.evidence->'candidate' AS c,
     (s.evidence#>>'{candidate,recipe_version_id}')::uuid AS version_id,
     CASE WHEN jsonb_typeof(s.evidence#>'{candidate,source_evidence,jobs}')='array' THEN s.evidence#>'{candidate,source_evidence,jobs}' ELSE '[]' END AS jobs,
     CASE WHEN jsonb_typeof(s.evidence#>'{candidate,formation_limits}')='array' THEN s.evidence#>'{candidate,formation_limits}' ELSE '[]' END AS limits
   FROM resolved l JOIN lot_contract_snapshot s ON s.lot_id=l.key WHERE l.kind='lot')
 , source_defects AS MATERIALIZED (
   SELECT EXISTS (
     SELECT FROM frozen_limits f WHERE
       f.c->'formation_limits' IS DISTINCT FROM f.c#>'{scale_evidence,limits}'
       OR f.c->'measurement_cutoff' IS DISTINCT FROM f.c#>'{scale_evidence,cutoff}'
       OR jsonb_typeof(f.c->'scale_rules') IS DISTINCT FROM 'array'
       OR jsonb_array_length(f.limits)<>CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN jsonb_array_length(f.c->'scale_rules') END
       -- G-H3a-B6 F01: the frozen scale rules are the version's rules field by field (the writer freezes
       -- to_jsonb(rule) plus the occurrence of its parameter), each exactly once, nothing else.
       OR (SELECT count(DISTINCT x->>'id')<>count(*) FROM jsonb_array_elements(CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN f.c->'scale_rules' ELSE '[]' END) x)
       OR EXISTS (SELECT FROM jsonb_array_elements(CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN f.c->'scale_rules' ELSE '[null]' END) x
         LEFT JOIN recipe_lot_parameter_scale r ON r.id::text=x->>'id' AND r.recipe_version_id=f.version_id
         LEFT JOIN recipe_parameter p ON (p.recipe_version_id,p.id)=(r.recipe_version_id,r.parameter_id)
         WHERE r.id IS NULL OR jsonb_typeof(x) IS DISTINCT FROM 'object'
           OR (x->>'recipe_version_id',x->>'parameter_id',x->>'category',x->>'basis',x->>'mass_parameter_id',x->>'mass_unit_id',
               x->>'aggregation',x->>'occurrence_id')
              IS DISTINCT FROM (r.recipe_version_id::text,r.parameter_id::text,r.category,r.basis,r.mass_parameter_id::text,
               r.mass_unit_id::text,r.aggregation,p.procedural_element_id::text)
           OR (CASE WHEN jsonb_typeof(x->'reference_mass')='number' THEN (x->>'reference_mass')::numeric END) IS DISTINCT FROM r.reference_mass
           OR (x ? 'reference_mass' AND jsonb_typeof(x->'reference_mass') NOT IN ('number','null')))
       OR (SELECT count(*) FROM recipe_lot_parameter_scale r WHERE r.recipe_version_id=f.version_id)
          <>CASE WHEN jsonb_typeof(f.c->'scale_rules')='array' THEN jsonb_array_length(f.c->'scale_rules') END
       -- the frozen limits name exactly the scale rules of the frozen version, each once
       OR (SELECT count(DISTINCT x->>'rule_id')<>count(*) FROM jsonb_array_elements(f.limits) x)
       OR (SELECT array_agg(x->>'rule_id' ORDER BY x->>'rule_id') FROM jsonb_array_elements(f.limits) x)
          IS DISTINCT FROM (SELECT array_agg(r.id::text ORDER BY r.id::text) FROM recipe_lot_parameter_scale r WHERE r.recipe_version_id=f.version_id)
       OR EXISTS (SELECT FROM jsonb_array_elements(f.limits) lim(item)
         LEFT JOIN recipe_lot_parameter_scale r ON r.id::text=lim.item->>'rule_id' AND r.recipe_version_id=f.version_id
         CROSS JOIN LATERAL (SELECT lim.item->>'basis' AS basis,
           CASE WHEN jsonb_typeof(lim.item->'deferred')='boolean' THEN (lim.item->>'deferred')::boolean END AS deferred,
           CASE WHEN jsonb_typeof(lim.item->'sources')='array' THEN lim.item->'sources' ELSE '[]' END AS sources) d
         WHERE r.id IS NULL OR d.basis IS DISTINCT FROM r.basis OR lim.item->>'category' IS DISTINCT FROM r.category
           OR lim.item->>'unit_id' IS DISTINCT FROM r.mass_unit_id::text
           OR d.deferred IS DISTINCT FROM (r.basis='measured_mass' AND r.aggregation='single_lot_attempt')
           OR (NOT (r.basis='measured_mass' AND r.aggregation='sum_participating_batches') AND jsonb_array_length(d.sources)<>0)
           OR (r.basis='measured_mass' AND r.aggregation='sum_participating_batches' AND (
             (SELECT count(DISTINCT x->>'batch_id')<>jsonb_array_length(f.jobs) OR count(DISTINCT x->>'attempt_id')<>jsonb_array_length(f.jobs)
                OR count(DISTINCT x->>'value_id')<>jsonb_array_length(f.jobs) OR count(*)<>jsonb_array_length(f.jobs)
              FROM jsonb_array_elements(d.sources) x)
             OR (SELECT array_agg(x->>'batch_id' ORDER BY x->>'batch_id') FROM jsonb_array_elements(d.sources) x)
               IS DISTINCT FROM (SELECT array_agg(j->>'batch_id' ORDER BY j->>'batch_id') FROM jsonb_array_elements(f.jobs) j)
             OR EXISTS (SELECT FROM jsonb_array_elements(d.sources) x
               LEFT JOIN stapregistratie a ON a.id=(x->>'attempt_id')::uuid
               LEFT JOIN waarde v ON v.id=(x->>'value_id')::uuid
               LEFT JOIN recipe_parameter mp ON mp.id=r.mass_parameter_id AND mp.recipe_version_id=r.recipe_version_id
               LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=r.recipe_version_id AND field.parameter_id=r.mass_parameter_id
               LEFT JOIN LATERAL (SELECT (j->>'revision_id')::uuid AS revision_id FROM jsonb_array_elements(f.jobs) j
                 WHERE j->>'batch_id'=x->>'batch_id' LIMIT 1) job ON true
               LEFT JOIN control_recipe_registration_attempt ra ON ra.registration_id=a.id
               WHERE a.batch_id IS DISTINCT FROM (x->>'batch_id')::uuid OR a.lot_id IS NOT NULL OR a.status IS DISTINCT FROM 'afgerond'
                 OR v.stapregistratie_id IS DISTINCT FROM a.id OR v.veld_id IS DISTINCT FROM field.veld_id
                 OR (x->>'measured')::numeric IS DISTINCT FROM v.gemeten OR (v.gemeten>0 AND v.gemeten<'Infinity'::numeric) IS NOT TRUE
                 OR (x->>'received_at')::timestamptz IS DISTINCT FROM v.ontvangen_op
                 OR ra.procedural_element_id IS DISTINCT FROM mp.procedural_element_id
                 -- G-H3a-B6 F01: executed on exactly the snapshot step of the mass parameter's occurrence in the
                 -- frozen revision, which is in that revision's route (writer: progress.snapshot_id).
                 OR NOT EXISTS (SELECT FROM control_recipe_execution_link link
                   JOIN control_recipe_execution_step es ON es.execution_link_id=link.id
                   JOIN control_recipe_step st ON st.id=es.control_recipe_step_id
                   JOIN control_recipe_occurrence_route(job.revision_id) route ON route.control_recipe_step_id=st.id
                   WHERE link.stapregistratie_id=a.id AND link.revision_id=job.revision_id AND st.revision_id=job.revision_id
                     AND st.procedural_element_id=mp.procedural_element_id AND route.occurrence_id=mp.procedural_element_id
                     AND st.execution_level='batch')
                 -- the full control recipe parameter context of the writer
                 OR NOT EXISTS (SELECT FROM control_recipe_parameter cp WHERE cp.revision_id=job.revision_id
                   AND cp.recipe_parameter_id=r.mass_parameter_id AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=r.mass_unit_id
                   AND cp.unit=field.veld_eenheid AND cp.veld_processtap_id=field.veld_processtap_id)
                 -- NULL-safe: an unknown time is never "before the cutoff"
                 OR (a.afgerond_ontvangen_op<f.cutoff) IS NOT TRUE OR (v.ontvangen_op<f.cutoff) IS NOT TRUE
                 OR EXISTS (SELECT FROM waarde rep WHERE rep.vervangt_waarde_id=v.id AND rep.ontvangen_op<f.cutoff)
                 -- the last of a unique, contiguous attempt history of the occurrence at the cutoff
                 OR (SELECT count(*)<>a.poging OR count(DISTINCT h.poging)<>a.poging OR max(h.poging)<>a.poging
                     FROM control_recipe_registration_attempt h JOIN stapregistratie hr ON hr.id=h.registration_id
                     WHERE h.batch_id=a.batch_id AND h.procedural_element_id=ra.procedural_element_id
                       AND coalesce(hr.gestart_ontvangen_op,hr.gestart_op)<f.cutoff)
                 OR EXISTS (SELECT FROM control_recipe_registration_attempt u JOIN stapregistratie ur ON ur.id=u.registration_id
                     WHERE u.batch_id=a.batch_id AND u.processtap_id=a.processtap_id AND u.procedural_element_id IS NULL
                       AND coalesce(ur.gestart_ontvangen_op,ur.gestart_op)<f.cutoff)
                 OR EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=a.id AND k.aangemaakt_op<f.cutoff
                     AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>=f.cutoff))
                 OR EXISTS (SELECT FROM stapregistratie rw LEFT JOIN control_recipe_registration_attempt rwa ON rwa.registration_id=rw.id
                     LEFT JOIN control_recipe_occurrence_route(job.revision_id) rr ON rr.occurrence_id=rwa.procedural_element_id
                     WHERE rw.batch_id=a.batch_id AND rw.herbewerking_start AND rw.id<>a.id
                       AND coalesce(rw.gestart_ontvangen_op,rw.gestart_op)<f.cutoff
                       AND coalesce(rw.gestart_ontvangen_op,rw.gestart_op)>=coalesce(a.gestart_ontvangen_op,a.gestart_op)
                       AND (rr.plek IS NULL OR rr.plek<=coalesce((SELECT own.plek FROM control_recipe_occurrence_route(job.revision_id) own
                         WHERE own.occurrence_id=ra.procedural_element_id),2147483647))))))))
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

CREATE OR REPLACE FUNCTION lot_genealogy_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp SET timezone='UTC' SET jit=off AS $$
DECLARE
 actor uuid:=execution_transaction_actor(); target uuid; f lot_control_recipe; w work_request; o production_order;
 s lot_contract_snapshot; modern boolean; jobs jsonb; candidate jsonb; source_data jsonb;
 current_ids uuid[]; members uuid[]:='{}'; job_keys uuid[]:='{}'; snapshot_keys uuid[]:='{}';
 seeds jsonb:='[]'; part jsonb; original jsonb; frozen jsonb:='[]'; formation jsonb; contract jsonb; current_rows jsonb;
 state text:='recorded'; reconciliation text:='not_applicable'; result text:='complete'; exclusion text;
 has_parent boolean; selected_version uuid; route_state text; scope_state text;
 unresolved boolean; bad boolean; residue boolean; regime_required boolean; activation_ok boolean; gap boolean; regime_proven boolean;
BEGIN
 -- execution_transaction_actor takes the personal lock. Require that the
 -- same session also existed in the STABLE reader's statement snapshot.
 IF NOT EXISTS (SELECT FROM execution_session es JOIN gebruiker g ON g.id=es.user_id
   WHERE es.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256')
     AND es.user_id=actor AND es.session_version=g.session_version AND g.actief AND NOT g.gedeeld
     AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' AND es.issued_at<=statement_timestamp()
     AND es.expires_at>statement_timestamp()) THEN RETURN NULL; END IF;
 SELECT id INTO target FROM lot WHERE lotnummer=p_number;
 SELECT array_agg(id) INTO current_ids FROM batch WHERE lot_id=target;
 -- An empty (K7) lot is never a genealogy. The lot read rule itself is applied inside the candidate
 -- graph below for every lot node (all members and lot registrations), once per product (B1-F07).
 IF current_ids IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO f FROM lot_control_recipe WHERE lot_id=target;
 has_parent:=FOUND;
 SELECT * INTO s FROM lot_contract_snapshot WHERE lot_id=target;
 modern:=FOUND;
 seeds:=jsonb_build_array(jsonb_build_object('kind','lot','key',target));
 IF has_parent THEN
  SELECT * INTO STRICT w FROM work_request WHERE id=f.work_request_id;
  SELECT * INTO STRICT o FROM production_order WHERE id=w.production_order_id;
  IF w.lot_id IS DISTINCT FROM target OR w.status<>'lot_formed' OR w.nominal_batch_count<>f.nominal_batch_count
   OR NOT isfinite(f.formed_at) OR f.actual_batch_count<>jsonb_array_length(f.composition)
   OR f.actual_batch_count NOT BETWEEN 1 AND 50
   OR (f.approval_required AND f.actual_batch_count<>f.nominal_batch_count AND f.approved_by IS DISTINCT FROM f.formed_by)
   THEN state:='inconsistent'; END IF;
 -- Without a parent no formation is proven; modern residue there is a contradiction (G-H3a-B2 N04).
 -- G-H3a-B3 F06: both writers create the parent together with the claiming work request and its status
 -- transition, so a claiming work request or its activation without a parent is residue as well.
 ELSE state:=CASE WHEN modern OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
   OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target)
   OR EXISTS (SELECT FROM work_request x WHERE x.lot_id=target)
   OR EXISTS (SELECT FROM work_request_lot_activation act JOIN work_request x ON x.id=act.work_request_id WHERE x.lot_id=target)
   THEN 'inconsistent' ELSE 'unavailable' END;
 END IF;

 IF modern THEN
  candidate:=s.evidence->'candidate'; source_data:=candidate->'source_evidence'; jobs:=source_data->'jobs';
  IF jsonb_typeof(jobs) IS DISTINCT FROM 'array' OR jsonb_typeof(candidate->'lot_applications') IS DISTINCT FROM 'array'
   OR NOT EXISTS (SELECT FROM product WHERE id=(source_data->>'product_id')::uuid)
   OR authorization_read_execution(actor,(source_data->>'product_id')::uuid) IS NOT TRUE THEN RETURN NULL; END IF;
  -- Every claimed identity of the snapshot is a node of the candidate graph (unknown -> 404).
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM (VALUES
    ('request',(candidate->>'request_id')::uuid),('request',(source_data->>'request_id')::uuid),
    ('release',(candidate->>'original_release_id')::uuid),('release',(candidate->>'selected_release_id')::uuid),
    ('release',(source_data->>'original_release_id')::uuid),('version',(candidate->>'recipe_version_id')::uuid),
    ('round',(candidate->>'review_round_id')::uuid),('binding',(candidate#>>'{formation,step_binding_id}')::uuid),
    ('occurrence',(candidate#>>'{formation,occurrence_id}')::uuid)) x(k,v);
  seeds:=seeds||part;
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM jsonb_array_elements(candidate->'lot_applications') a(item)
    CROSS JOIN LATERAL (VALUES ('binding',(a.item->>'source_step_id')::uuid),('occurrence',(a.item->>'occurrence_id')::uuid)) x(k,v);
  seeds:=seeds||part;
  -- Frozen jobs: one statement. Every claim must resolve exactly (as STRICT did), and becomes a node.
  SELECT coalesce(array_agg((x.item->>'job_id')::uuid ORDER BY pos),'{}') INTO snapshot_keys
    FROM jsonb_array_elements(jobs) WITH ORDINALITY x(item,pos);
  SELECT bool_or(j.id IS NULL OR v.id IS NULL),coalesce(jsonb_agg(e.node) FILTER (WHERE e.node IS NOT NULL),'[]')
   INTO unresolved,part
   FROM jsonb_array_elements(jobs) x(item)
   LEFT JOIN job_order j ON j.id=(x.item->>'job_id')::uuid
   LEFT JOIN control_recipe_revision v ON v.id=(x.item->>'revision_id')::uuid
   LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
   LEFT JOIN LATERAL (SELECT jsonb_build_object('kind',k,'key',n) AS node FROM (VALUES
     ('batch',j.batch_id),('batch',c.batch_id),('batch',(x.item->>'batch_id')::uuid),('job',j.id),('job',c.job_order_id),
     ('cr',c.id),('revision',v.id),('request',j.work_request_id),('release',j.recipe_release_id),
     ('release',v.recipe_release_id),('release',(x.item->>'revision_release_id')::uuid),
     ('release',(x.item->>'job_release_id')::uuid),('version',v.recipe_version_id),
     ('version',(x.item->>'recipe_version_id')::uuid)) y(k,n)) e ON true;
  IF unresolved THEN RETURN NULL; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','reg','key',s.formation_registration_id));
  IF cardinality(snapshot_keys) IS DISTINCT FROM f.actual_batch_count THEN state:='inconsistent'; END IF;
 END IF;

 IF has_parent THEN
  -- Frozen composition in one statement. Unknown keys or unresolved identities: 404 (as before).
  WITH entry AS (
    SELECT e.pos,e.item,b.id AS b_id,b.batchnummer,b.product_id AS b_product,j.id AS j_id,j.code AS j_code,j.status AS j_status,
      j.work_request_id AS j_request,j.batch_id AS j_batch,j.recipe_release_id AS j_release,j.change_no AS j_change,
      c.id AS c_id,c.code AS c_code,c.batch_id AS c_batch,c.job_order_id AS c_job,
      v.id AS v_id,v.revision AS v_revision,v.recipe_release_id AS v_release,v.recipe_version_id AS v_version,
      jr.recipe_version_id AS jr_version,cv.id AS cv_id,cc.batch_id AS cv_batch,cv.recipe_release_id AS cv_release,
      cv.recipe_version_id AS cv_version,cc.id AS cv_cr,
      -- G-H3a-B5 R03: a writer stores one shape per lot; one extended entry proves the extended shape.
      bool_or(e.item ?| ARRAY['recipe_release_id','control_recipe_revision_id']) OVER () AS lot_extended,
      count(*) OVER (PARTITION BY b.id) AS batch_uses,count(*) OVER (PARTITION BY j.id) AS job_uses
    FROM jsonb_array_elements(f.composition) WITH ORDINALITY e(item,pos)
    LEFT JOIN batch b ON b.batchnummer=e.item->>'batchnummer'
    LEFT JOIN job_order j ON j.code=e.item->>'job_order_code'
    LEFT JOIN control_recipe c ON c.code=e.item->>'control_recipe_code'
    LEFT JOIN control_recipe_revision v ON v.control_recipe_id=c.id AND v.revision::text=e.item->>'revision'
    LEFT JOIN recipe_release jr ON jr.id=j.recipe_release_id
    LEFT JOIN control_recipe_revision cv ON cv.id=(e.item->>'control_recipe_revision_id')::uuid
    LEFT JOIN control_recipe cc ON cc.id=cv.control_recipe_id)
  SELECT bool_or(jsonb_typeof(item) IS DISTINCT FROM 'object' OR item - ARRAY['batchnummer','job_order_code','control_recipe_code',
      'revision','master_recipe_version_id','recipe_release_id','control_recipe_revision_id'] <> '{}'::jsonb
      OR b_id IS NULL OR j_id IS NULL OR c_id IS NULL OR (item ? 'control_recipe_revision_id' AND cv_id IS NULL)),
    bool_or(batch_uses>1 OR job_uses>1 OR j_status<>'completed'
      OR (j_request,j_batch,c_batch,c_job,b_product) IS DISTINCT FROM (w.id,b_id,b_id,j_id,o.product_id)
      -- G-H3a-B3 F08: without a revision key no revision is linked; only present keys are compared.
      OR (item ? 'revision' AND v_id IS NULL) OR v_release<>j_release OR (v_id IS NOT NULL AND jr_version IS DISTINCT FROM v_version)
      OR (item ? 'revision' AND item->'revision' IS DISTINCT FROM to_jsonb(v_revision))
      OR (item ? 'master_recipe_version_id' AND item->>'master_recipe_version_id' IS DISTINCT FROM coalesce(v_version,cv_version,jr_version)::text)
      OR (modern AND NOT item ?& ARRAY['revision','master_recipe_version_id'])
      OR (modern AND (item->>'recipe_release_id' IS DISTINCT FROM v_release::text
        OR item->>'control_recipe_revision_id' IS DISTINCT FROM v_id::text
        OR (SELECT count(*) FROM jsonb_array_elements(jobs) x WHERE x @> jsonb_build_object(
          'job_id',j_id,'job_change_no',j_change,'job_status','completed','batch_id',b_id,'batch_status','in_productie',
          'job_release_id',j_release,'revision_id',v_id,'revision_release_id',v_release,'recipe_version_id',v_version))<>1))
      -- The later non-contract writer (work_request_form_lot) also stores release and revision ids, so the
      -- composition shape is no regime discriminator. G-H3a-B4 N03: every present key is compared exactly
      -- and on its own, against what is proven without it: the release against the job release (every
      -- revision carries it, F08), the revision id against the numbered revision when that key is present,
      -- otherwise against its own control recipe and job release. A missing key is never a contradiction.
      OR (NOT modern AND item ? 'recipe_release_id' AND item->>'recipe_release_id' IS DISTINCT FROM j_release::text)
      OR (NOT modern AND item ? 'control_recipe_revision_id' AND (cv_cr IS DISTINCT FROM c_id OR cv_release IS DISTINCT FROM j_release
        OR cv_version IS DISTINCT FROM jr_version OR (v_id IS NOT NULL AND cv_id IS DISTINCT FROM v_id)))),
    -- G-H3a-B2 N05 / G-H3a-B4 N03: a snapshotless entry without one of its revision keys is missing
    -- evidence, not a contradiction: the 0185 shape lacks revision or version, the later shape one of
    -- its release or revision ids.
    bool_or(NOT modern AND (NOT item ?& ARRAY['revision','master_recipe_version_id']
      OR (lot_extended AND NOT item ?& ARRAY['recipe_release_id','control_recipe_revision_id']))),
    coalesce(array_agg(b_id ORDER BY pos),'{}'),coalesce(array_agg(j_id ORDER BY pos),'{}'),
    coalesce(jsonb_agg(jsonb_build_object('batch_id',b_id,'batch_number',batchnummer,'job_order_id',j_id,
      'job_order_code',j_code,'control_recipe_id',c_id,'control_recipe_code',c_code,'revision_id',v_id,
      'revision',v_revision,'recipe_version_id',v_version,'recipe_release_id',v_release) ORDER BY pos),'[]'),
    coalesce((SELECT jsonb_agg(jsonb_build_object('kind',k,'key',n)) FROM entry x CROSS JOIN LATERAL (VALUES
      ('batch',x.b_id),('batch',x.j_batch),('batch',x.c_batch),('batch',x.cv_batch),('job',x.j_id),('job',x.c_job),('cr',x.c_id),
      ('revision',x.v_id),('revision',x.cv_id),('request',x.j_request),('release',x.j_release),('release',x.v_release),
      ('release',x.cv_release),('release',(x.item->>'recipe_release_id')::uuid),('version',x.v_version),('version',x.cv_version),
      ('version',(x.item->>'master_recipe_version_id')::uuid)) y(k,n)
      WHERE n IS NOT NULL),'[]')
   INTO unresolved,bad,gap,members,job_keys,frozen,part FROM entry;
  IF unresolved IS NOT FALSE THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; ELSIF gap AND state='recorded' THEN state:='unavailable'; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','request','key',w.id));

  -- Work request job set W in one statement: S (selected), C (current), E (excluded).
  -- B1-F02: an exclusion is recorded only with one unique, causally ordered decision chain of existing actors.
  WITH jobset AS (
    SELECT j.*,EXISTS (SELECT FROM control_recipe cr JOIN batch bb ON bb.id=cr.batch_id
        JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id JOIN recipe_release rr ON rr.id=rv.recipe_release_id
        WHERE cr.job_order_id=j.id AND cr.batch_id=j.batch_id AND bb.product_id=o.product_id
          AND rr.id=j.recipe_release_id AND rv.recipe_version_id=rr.recipe_version_id)
        -- G-H3a-B2 N05: exactly one control recipe for this job and batch, all of its revisions on the job release.
        AND (SELECT count(*) FROM control_recipe cr WHERE cr.job_order_id=j.id OR cr.batch_id=j.batch_id)=1
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          WHERE cr.job_order_id=j.id AND rv.recipe_release_id IS DISTINCT FROM j.recipe_release_id)
        -- G-H3a-B3 F08: control_recipe_change_apply copies release AND version from its base revision, so
        -- every revision (MOC included) carries the version of the job release.
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          JOIN recipe_release rr ON rr.id=j.recipe_release_id
          WHERE cr.job_order_id=j.id AND rv.recipe_version_id IS DISTINCT FROM rr.recipe_version_id) AS chain_ok,
      j.id=ANY(job_keys) AS selected
    FROM job_order j WHERE j.work_request_id=w.id AND j.status<>'cancelled'),
  excluded AS (
    SELECT j.id,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no) AS completion_rows,
      (SELECT h.changed_at FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status)=('in_execution','completed')) AS completed_at,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status) IS DISTINCT FROM ('in_execution','completed')) AS completion_bad,
      (SELECT count(*) FROM batch_besluit d WHERE d.batch_id=j.batch_id AND d.besluit='afgekeurd') AS rejections,
      d.besloten_op AS rejected_at,d.besloten_door AS rejected_by,d.reden AS rejected_reason,
      EXISTS (SELECT FROM gebruiker g WHERE g.id=d.besloten_door) AS rejector_exists,
      EXISTS (SELECT FROM batch_besluit later WHERE later.batch_id=j.batch_id AND later.id<>d.id AND later.besloten_op>d.besloten_op) AS after_rejection,
      -- The historical writer records hold and rejection in one transaction (equal now()); any other
      -- decision at the same moment makes the order uncertain.
      EXISTS (SELECT FROM batch_besluit tie WHERE tie.batch_id=j.batch_id AND tie.id<>d.id AND tie.besloten_op=d.besloten_op
        AND tie.besluit<>'in_beoordeling') AS tie,
      -- G-H3a-B3 F07: verwerk_batch_besluit allows hold -> release/rework -> hold -> ... -> hold -> rejection.
      -- Every decision before the rejection must form that alternation in strictly increasing time (closed
      -- earlier cycles are allowed, also before completion); the last one is the terminal hold.
      (SELECT count(*)%2=1 AND bool_and(CASE WHEN q.pos%2=1 THEN q.besluit='in_beoordeling'
           ELSE q.besluit IN ('vrijgegeven','herbewerken') END AND (q.prev_at IS NULL OR q.besloten_op>q.prev_at))
       FROM (SELECT x.besluit,x.besloten_op,row_number() OVER w AS pos,lag(x.besloten_op) OVER w AS prev_at
             FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
             WINDOW w AS (ORDER BY x.besloten_op,x.id)) q) AS cycles_ok,
      last.besloten_op AS last_hold,
      -- The terminal hold: an existing actor; at the same moment as the rejection it must be the same actor
      -- (one writer transaction), otherwise the order of events is not proven (v0.5).
      (last.besluit='in_beoordeling' AND EXISTS (SELECT FROM gebruiker g WHERE g.id=last.besloten_door)
        AND (last.besloten_op<d.besloten_op OR last.besloten_door=d.besloten_door)) AS hold_ok,
      EXISTS (SELECT FROM batch bb WHERE bb.id=j.batch_id AND bb.status<>'afgekeurd') AS batch_not_rejected
    FROM jobset j LEFT JOIN batch_besluit d ON d.batch_id=j.batch_id AND d.besluit='afgekeurd'
    LEFT JOIN LATERAL (SELECT x.* FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
      ORDER BY x.besloten_op DESC,x.id DESC LIMIT 1) last ON true
    WHERE NOT j.selected),
  formation_history AS (
    SELECT count(*) AS n,bool_or((h.from_status,h.to_status,h.changed_by,h.reason)
        IS DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)) AS bad,
      min(h.changed_at) AS changed_at
    FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no),
  classified AS (
    SELECT CASE
      WHEN modern THEN 'inconsistent'
      WHEN e.completion_rows>1 OR e.completion_bad>0 OR e.rejections>1 OR fh.n>1 OR fh.bad
        OR (e.rejections=1 AND (e.batch_not_rejected OR e.after_rejection)) THEN 'inconsistent'
      WHEN e.rejections=1 AND e.completion_rows=1 AND fh.n=1 AND e.rejector_exists AND btrim(e.rejected_reason)<>''
        AND e.cycles_ok AND e.hold_ok AND NOT e.tie AND isfinite(e.completed_at) AND isfinite(e.rejected_at)
        AND isfinite(e.last_hold) AND isfinite(f.formed_at) AND isfinite(fh.changed_at)
        AND e.completed_at<e.last_hold AND e.last_hold<=e.rejected_at AND e.rejected_at<f.formed_at AND f.formed_at<=fh.changed_at
        THEN 'recorded'
      ELSE 'unavailable' END AS verdict
    FROM excluded e CROSS JOIN formation_history fh)
  SELECT bool_or(j.batch_id IS NULL),bool_or(j.status<>'completed' OR NOT j.chain_ok),bool_or(NOT j.selected),
    (SELECT CASE WHEN bool_or(verdict='inconsistent') THEN 'inconsistent' WHEN bool_or(verdict='unavailable') THEN 'unavailable'
       WHEN bool_or(verdict='recorded') THEN 'recorded' END FROM classified)
   INTO unresolved,bad,residue,exclusion FROM jobset j;
  IF unresolved THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; END IF;
  IF residue THEN
   result:='proven_exclusions';
   IF state='recorded' OR exclusion='inconsistent' THEN state:=exclusion; END IF;
  END IF;
  IF modern AND (EXISTS (SELECT unnest(snapshot_keys) EXCEPT SELECT unnest(job_keys))
    OR EXISTS (SELECT unnest(job_keys) EXCEPT SELECT unnest(snapshot_keys))) THEN state:='inconsistent'; END IF;
 END IF;

 -- B1-F03: resolve and authorize the complete typed candidate graph before any projection.
 SELECT seeds||coalesce(jsonb_agg(jsonb_build_object('kind','batch','key',x)),'[]') INTO seeds FROM unnest(current_ids) x;
 scope_state:=genealogy_candidate_scope(actor,seeds,CASE WHEN has_parent THEN o.product_id END);
 IF scope_state='inconsistent' THEN state:='inconsistent';
 ELSIF scope_state IS DISTINCT FROM 'authorized' THEN RETURN NULL; END IF;

 IF has_parent THEN
  IF w.lot_id=target AND w.status='lot_formed' THEN original:=genealogy_release(w.norm_recipe_release_id,o.product_id); END IF;
  selected_version:=coalesce(s.recipe_version_id,(original->>'recipe_version_id')::uuid);
  -- B1-F01: the writer regime is proven independently. A norm with a lot formation, parameter or
  -- material basis requires the durable activation on exactly the norm release; any modern residue
  -- (activation, application, attempt) without a snapshot contradicts the legacy regime.
  regime_required:=EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_material_scale sc WHERE sc.recipe_version_id=selected_version);
  SELECT count(*)=1 AND bool_and(act.original_release_id=w.norm_recipe_release_id AND act.selected_release_id=w.norm_recipe_release_id
      AND (NOT modern OR (act.original_release_id,act.selected_release_id)=(s.original_release_id,s.selected_release_id)))
   INTO activation_ok FROM work_request_lot_activation act WHERE act.work_request_id=w.id;
  -- G-H3a-B2 N04: residue also counts attempts whose application vanished.
  residue:=EXISTS (SELECT FROM work_request_lot_activation act WHERE act.work_request_id=w.id)
    OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
    OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target);
  -- Positive trace of the formation writer: exactly one status transition planned -> lot_formed by the
  -- forming actor with the recorded reason. Absent: evidence missing (unavailable), never a fallback.
  -- G-H3a-B3 F06: the transition is the shared trace of both writers, not the regime discriminator (that
  -- is the snapshot, the durable activation, the recipe's lot requirements and the absence of residue above). Both write it after the parent in the same
  -- transaction with clock_timestamp(): a finite moment not before formed_at. Never proof of order itself.
  SELECT CASE WHEN count(*)=0 THEN NULL ELSE count(*)=1 AND bool_and((h.from_status,h.to_status,h.changed_by,h.reason)
      IS NOT DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)
      AND isfinite(h.changed_at) AND isfinite(f.formed_at) AND h.changed_at>=f.formed_at) END
   INTO regime_proven FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no;
  IF original IS NULL OR NOT EXISTS (SELECT FROM recipe_lot_rule rule WHERE rule.recipe_version_id=selected_version
      AND rule.nominal_batch_count=f.nominal_batch_count AND rule.deviation_approval_required=f.approval_required)
    OR (modern AND (NOT regime_required OR activation_ok IS NOT TRUE))
    OR (NOT modern AND (regime_required OR residue))
    THEN state:='inconsistent'; END IF;
  IF regime_proven IS FALSE THEN state:='inconsistent';
  ELSIF regime_proven IS NULL AND state='recorded' THEN state:='unavailable'; END IF;
  IF NOT modern THEN reconciliation:=state; END IF;
 END IF;
 route_state:=state;
 IF state='recorded' THEN
  IF jsonb_typeof(f.lot_route) IS DISTINCT FROM 'array' THEN route_state:='inconsistent';
  ELSIF jsonb_array_length(f.lot_route)=0 THEN route_state:=CASE WHEN modern THEN 'inconsistent' ELSE 'unavailable' END; END IF;
  IF jsonb_typeof(f.lot_route)='array' AND EXISTS (SELECT FROM jsonb_array_elements(f.lot_route) x
      WHERE jsonb_typeof(x)<>'string' OR btrim(x#>>'{}')='') THEN route_state:='inconsistent'; END IF;
  IF modern THEN
   contract:=genealogy_contract(s,w,f,o.product_id,original);
   IF contract IS NULL THEN route_state:='inconsistent'; END IF;
  END IF;
 END IF;
 SELECT jsonb_agg(jsonb_build_object('batch_id',id,'batch_number',batchnummer) ORDER BY batchnummer,id)
  INTO current_rows FROM batch WHERE id=ANY(current_ids);
 IF route_state='recorded' THEN
  SELECT jsonb_build_object('lot_id',target,'work_request_id',w.id,'work_request_code',w.code,
    'production_order_id',o.id,'production_order_code',o.code,'nominal_batch_count',f.nominal_batch_count,
    'actual_batch_count',f.actual_batch_count,'deviation_reason',genealogy_field(to_jsonb(f.deviation_reason),'not_applicable'),
    'approval_required',f.approval_required,
    'approved_by',jsonb_build_object('id',f.approved_by,'identifier',ga.gebruikersnaam,'label_kind',
       CASE WHEN ga.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'approval_at',genealogy_field(NULL),
    'formed_by',jsonb_build_object('id',f.formed_by,'identifier',gf.gebruikersnaam,'label_kind',
       CASE WHEN gf.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'formed_at',f.formed_at,'lot_route',f.lot_route)
   INTO formation FROM (SELECT) seed LEFT JOIN gebruiker ga ON ga.id=f.approved_by LEFT JOIN gebruiker gf ON gf.id=f.formed_by;
 END IF;
 RETURN jsonb_build_object('schema_version',1,'lot',jsonb_build_object('id',target,'number',p_number),'read_at',statement_timestamp(),
  'sections',jsonb_build_object('current_members',genealogy_section('recorded',current_rows),
    'formation',genealogy_section(route_state,formation),'frozen_members',genealogy_section(state,frozen),
    'original_norm_release',genealogy_section(CASE WHEN original IS NOT NULL THEN 'recorded' WHEN has_parent THEN 'inconsistent' ELSE 'unavailable' END,original),
    'contract',genealogy_section(CASE WHEN modern THEN route_state ELSE 'unavailable' END,contract),
    'legacy_membership_reconciliation',genealogy_section(reconciliation,jsonb_build_object('result',result)))
    -- G-H3a-B3 F06: a lot without parent shows its plain history only when no residue was found
    -- (state unavailable); residue makes the history inconsistent as well.
    ||genealogy_history(target,current_ids||members,modern,CASE WHEN NOT has_parent THEN
      CASE WHEN state='unavailable' THEN 'recorded' ELSE state END ELSE route_state END));
EXCEPTION WHEN no_data_found OR too_many_rows OR data_exception THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION genealogy_history(target uuid,members uuid[],modern boolean,state text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp SET jit=off AS $$
DECLARE registrations jsonb; orders jsonb; decisions jsonb; history_state text:=state; decision_state text:=state; bad_time boolean;
BEGIN
 IF state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('decision_id',d.id,'batch_id',d.batch_id,'decision',d.besluit,
    'reason',d.reden,'decided_by',jsonb_build_object('id',d.besloten_door,'identifier',g.gebruikersnaam,
      'label_kind',CASE WHEN g.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),'decided_at',d.besloten_op)
    ORDER BY d.besloten_op,d.id),'[]'),bool_or(NOT isfinite(d.besloten_op))
   INTO decisions,bad_time FROM batch_besluit d LEFT JOIN gebruiker g ON g.id=d.besloten_door WHERE d.batch_id=ANY(members);
  IF bad_time THEN decision_state:='inconsistent'; END IF;

  IF EXISTS (
    SELECT FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id
    LEFT JOIN herbewerking h ON h.id=k.herbewerking_id
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id
    LEFT JOIN lot_contract_application a ON a.id=t.application_id
    LEFT JOIN recipe_step_binding sb ON sb.id=a.recipe_binding_id
    LEFT JOIN lot_contract_snapshot s ON s.lot_id=r.lot_id
    WHERE (r.batch_id=ANY(members) OR r.lot_id=target) AND (
      (r.batch_id IS NULL)=(r.lot_id IS NULL)
      OR (k.status='herbewerken')<>(k.herbewerking_id IS NOT NULL)
      OR (k.status='open')<>(k.besloten_op IS NULL)
      OR (k.status IN ('herbewerken','afgekeurd') AND nullif(btrim(k.reden),'') IS NULL)
      OR (k.herbewerking_id IS NOT NULL AND (h.batch_id,h.lot_id) IS DISTINCT FROM (r.batch_id,r.lot_id))
      OR (r.lot_id IS NOT NULL AND modern AND a.id IS NULL)
      OR (t.registration_id IS NOT NULL AND (NOT modern OR r.batch_id IS NOT NULL
          OR (a.lot_id,t.attempt_no,a.application->>'step_id') IS DISTINCT FROM (r.lot_id,r.poging,r.processtap_id::text)
          OR (sb.processtap_id,sb.procedural_element_id,sb.execution_level) IS DISTINCT FROM (r.processtap_id,a.recipe_occurrence_id,'lot')
          OR (r.procedural_element_id IS NOT NULL AND r.procedural_element_id IS DISTINCT FROM a.recipe_occurrence_id)
          OR a.application->>'occurrence_id' IS DISTINCT FROM a.recipe_occurrence_id::text
          OR a.application->>'source_step_id' IS DISTINCT FROM a.recipe_binding_id::text
          -- G-H3a-B2 N06: writer invariants of lot_contract_attempt_insert_guard.
          OR s.lot_id IS NULL OR r.gestart_op<s.measurement_cutoff
          OR (t.registration_id=s.formation_registration_id) IS DISTINCT FROM (a.recipe_binding_id=s.formation_binding_id AND t.attempt_no=1)
          OR (SELECT count(*)<>max(x.attempt_no) OR min(x.attempt_no)<>1 FROM lot_contract_attempt x WHERE x.application_id=a.id)
          -- G-H3a-B3 F09: the guard refuses a next attempt while an earlier one is open; registrations do
          -- not reopen, so an open earlier attempt beside a later one contradicts the writer.
          OR EXISTS (SELECT FROM lot_contract_attempt x JOIN stapregistratie xr ON xr.id=x.registration_id
             WHERE x.application_id=a.id AND x.attempt_no<t.attempt_no AND xr.status='open')
          -- v0.3: a lot attempt is registered in the product context of the frozen contract.
          OR r.product_id::text IS DISTINCT FROM s.evidence#>>'{candidate,source_evidence,product_id}'))
      OR (SELECT count(*) FROM lot_contract_attempt other WHERE other.registration_id=r.id)>1
    )
  ) OR EXISTS (
    SELECT FROM herbewerking h LEFT JOIN stapregistratie f ON f.id=h.stapregistratie_id
    LEFT JOIN rework_order_application x ON x.order_id=h.id
    LEFT JOIN stapregistratie src ON src.id=x.source_registration_id
    LEFT JOIN control_recipe_step st ON st.id=x.requested_snapshot_id
    LEFT JOIN control_recipe_revision v ON v.id=st.revision_id LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
    WHERE (h.batch_id=ANY(members) OR h.lot_id=target) AND (
      (h.batch_id IS NULL)=(h.lot_id IS NULL)
      OR (h.status='gestart')<>(h.stapregistratie_id IS NOT NULL)
      OR (h.status='ingetrokken')<>(h.ingetrokken_reden IS NOT NULL)
      OR (h.status='gestart' AND (f.batch_id,f.lot_id,f.processtap_id,f.herbewerking_start)
        IS DISTINCT FROM (h.batch_id,h.lot_id,h.processtap_id,true))
      OR (SELECT count(*) FROM herbewerking other WHERE other.stapregistratie_id=h.stapregistratie_id)>1
      OR (SELECT count(*) FROM keuring k WHERE k.herbewerking_id=h.id)>1
      OR (SELECT count(*) FROM rework_order_application other WHERE other.order_id=h.id)>1
      OR EXISTS (SELECT FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
          WHERE k.herbewerking_id=h.id AND (r.batch_id,r.lot_id) IS DISTINCT FROM (h.batch_id,h.lot_id))
      OR (x.order_id IS NOT NULL AND (h.batch_id IS NULL OR src.status IS DISTINCT FROM 'afgerond'
        OR st.execution_level IS DISTINCT FROM 'batch'
        -- G-H3a-B3 F10: 0210 keys the source on the logical occurrence of the requested snapshot, not on
        -- the physical step or the snapshot id: after a valid MOC revision the requested snapshot belongs to
        -- the newer revision while the source registration keeps its historical execution link.
        OR NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra WHERE ra.registration_id=src.id
           AND ra.procedural_element_id=st.procedural_element_id AND ra.batch_id=h.batch_id
           AND (ra.processtap_id,ra.poging)=(src.processtap_id,src.poging))
        -- The source was completed when the order was created.
        OR src.afgerond_op IS NULL OR NOT isfinite(src.afgerond_op) OR src.afgerond_op>h.aangemaakt_op
        -- G-H3a-B6 F02: both boundaries are finite and causal (order, then start); the requested snapshot's own
        -- position in its revision's route is proven on its own, not only when a rework start exists.
        OR isfinite(h.aangemaakt_op) IS NOT TRUE
        OR (h.status='gestart' AND (isfinite(f.gestart_op) IS NOT TRUE OR f.gestart_op<h.aangemaakt_op))
        OR NOT EXISTS (SELECT FROM control_recipe_occurrence_route(st.revision_id) own
           WHERE own.control_recipe_step_id=st.id AND own.occurrence_id=st.procedural_element_id)
        -- G-H3a-B4 N04: the 0210 writer required progress.state='done' for this source at order time; that is
        -- re-proven from history, never from current progress. 0203: the attempts of this occurrence known
        -- then (other than the follow-up) are unique and contiguous 1..n with the source as n.
        OR (SELECT count(*)<>src.poging OR count(DISTINCT ra.poging)<>src.poging OR min(ra.poging)<>1 OR max(ra.poging)<>src.poging
            FROM control_recipe_registration_attempt ra JOIN stapregistratie rr ON rr.id=ra.registration_id
            WHERE ra.batch_id=h.batch_id AND ra.procedural_element_id=st.procedural_element_id
              AND (rr.gestart_op<=CASE WHEN h.status='gestart' THEN greatest(h.aangemaakt_op,f.gestart_op) ELSE h.aangemaakt_op END
                OR rr.id=src.id) AND rr.id IS DISTINCT FROM f.id)
        -- Quality: an inspection of the source that existed at order time was released by then; G-H3a-B5 R04:
        -- the start trigger re-checks done, so the same holds at the follow-up's start.
        OR EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=src.id AND k.aangemaakt_op<=h.aangemaakt_op
           AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>h.aangemaakt_op))
        OR (h.status='gestart' AND EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=src.id AND k.aangemaakt_op<=f.gestart_op
           AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>f.gestart_op)))
        -- Rework invalidation (control_recipe_occurrence_progress): no rework start at or before this occurrence
        -- in the route of the requested snapshot's revision, started before the order and not before the
        -- source; unknown position or timestamps fail closed.
        OR EXISTS (SELECT FROM stapregistratie rw LEFT JOIN control_recipe_registration_attempt ra ON ra.registration_id=rw.id
           LEFT JOIN control_recipe_occurrence_route(st.revision_id) rr ON rr.occurrence_id=ra.procedural_element_id
           WHERE rw.batch_id=h.batch_id AND rw.herbewerking_start AND rw.id<>src.id AND rw.id IS DISTINCT FROM f.id
             AND rw.gestart_op<=CASE WHEN h.status='gestart' THEN greatest(h.aangemaakt_op,f.gestart_op) ELSE h.aangemaakt_op END
             -- unknown own or other route position fails closed (R04)
             AND (rr.plek IS NULL OR rr.plek<=coalesce((SELECT own.plek FROM control_recipe_occurrence_route(st.revision_id) own
               WHERE own.occurrence_id=st.procedural_element_id),2147483647))
             AND coalesce(coalesce(rw.gestart_ontvangen_op,rw.gestart_op)>=coalesce(src.gestart_ontvangen_op,src.gestart_op),true))
        OR EXISTS (SELECT FROM control_recipe_registration_attempt unknown JOIN stapregistratie ur ON ur.id=unknown.registration_id
           WHERE unknown.batch_id=h.batch_id AND unknown.processtap_id=src.processtap_id AND unknown.procedural_element_id IS NULL
             AND ur.gestart_op<=CASE WHEN h.status='gestart' THEN greatest(h.aangemaakt_op,f.gestart_op) ELSE h.aangemaakt_op END
             AND ur.id IS DISTINCT FROM f.id)
        OR (h.status='gestart' AND NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra
           WHERE ra.registration_id=f.id AND ra.procedural_element_id=st.procedural_element_id AND ra.batch_id=h.batch_id
             AND (ra.processtap_id,ra.poging)=(f.processtap_id,f.poging)))
        OR (src.batch_id,c.batch_id,st.processtap_id,src.processtap_id)
        IS DISTINCT FROM (h.batch_id,h.batch_id,h.processtap_id,h.processtap_id)
        -- 0210 start trigger: the follow-up is the next attempt on exactly the requested snapshot.
        OR (h.status='gestart' AND (f.id=src.id OR f.control_recipe_step_id IS DISTINCT FROM st.id
          OR f.poging IS DISTINCT FROM src.poging+1))))
    )
  ) THEN history_state:='inconsistent'; END IF;
 END IF;
 IF history_state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('registration_id',r.id,'subject_id',coalesce(r.batch_id,r.lot_id),
    'subject_kind',CASE WHEN r.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'product_id',r.product_id,'step_id',r.processtap_id,'attempt_no',r.poging,
    'application',jsonb_build_object('status',CASE WHEN a.id IS NOT NULL THEN 'recorded' WHEN r.batch_id IS NULL THEN 'unknown' ELSE 'not_applicable' END,
      'value',CASE WHEN a.id IS NOT NULL THEN jsonb_build_object('application_id',a.id,'binding_id',a.recipe_binding_id,'occurrence_id',a.recipe_occurrence_id) END),
    'status',r.status,'started_at',r.gestart_op,
    'completed_at',jsonb_build_object('status',CASE WHEN r.afgerond_op IS NOT NULL THEN 'recorded' WHEN r.status='open' THEN 'not_applicable' ELSE 'unknown' END,'value',r.afgerond_op),
    'inspection',jsonb_build_object('status',CASE WHEN k.id IS NULL THEN 'not_applicable' ELSE 'recorded' END,'data',CASE WHEN k.id IS NOT NULL THEN
      jsonb_build_object('inspection_id',k.id,'registration_id',r.id,'status',k.status,'created_at',k.aangemaakt_op,
      'decided_by',jsonb_build_object('id',k.besloten_door,'identifier',gk.gebruikersnaam,'label_kind',CASE WHEN gk.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
      'decided_at',jsonb_build_object('status',CASE WHEN k.besloten_op IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',k.besloten_op),
      'reason',jsonb_build_object('status',CASE WHEN k.reden IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',k.reden),
      'rework_id',k.herbewerking_id) END))
    ORDER BY coalesce(r.batch_id,r.lot_id),r.gestart_op,r.id),'[]') INTO registrations
    FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id LEFT JOIN gebruiker gk ON gk.id=k.besloten_door
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id LEFT JOIN lot_contract_application a ON a.id=t.application_id
    WHERE r.batch_id=ANY(members) OR r.lot_id=target;
  SELECT coalesce(jsonb_agg(jsonb_build_object('rework_id',h.id,'subject_id',coalesce(h.batch_id,h.lot_id),
    'subject_kind',CASE WHEN h.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'target_step_id',h.processtap_id,'status',h.status,'reason',h.reden,
    'created_by',jsonb_build_object('id',h.aangemaakt_door,'identifier',gc.gebruikersnaam,'label_kind',CASE WHEN gc.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'created_at',h.aangemaakt_op,
    'withdrawn_by',jsonb_build_object('id',h.ingetrokken_door,'identifier',gw.gebruikersnaam,'label_kind',CASE WHEN gw.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'withdrawn_at',jsonb_build_object('status',CASE WHEN h.ingetrokken_op IS NOT NULL THEN 'recorded' WHEN h.status='ingetrokken' THEN 'unknown' ELSE 'not_applicable' END,'value',h.ingetrokken_op),
    'withdrawal_reason',jsonb_build_object('status',CASE WHEN h.ingetrokken_reden IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',h.ingetrokken_reden),
    'origin_inspection',jsonb_build_object('status',CASE WHEN k.id IS NOT NULL THEN 'recorded' ELSE 'unknown' END,'value',CASE WHEN k.id IS NOT NULL THEN jsonb_build_object('inspection_id',k.id) END),
    'followup_registration',jsonb_build_object('status',CASE WHEN r.id IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',CASE WHEN r.id IS NOT NULL THEN jsonb_build_object(
      'registration_id',r.id,'attempt_no',r.poging) END)) ORDER BY h.aangemaakt_op,h.id),'[]') INTO orders
    FROM herbewerking h LEFT JOIN keuring k ON k.herbewerking_id=h.id
    LEFT JOIN stapregistratie r ON r.id=h.stapregistratie_id
    LEFT JOIN gebruiker gc ON gc.id=h.aangemaakt_door LEFT JOIN gebruiker gw ON gw.id=h.ingetrokken_door
    WHERE h.batch_id=ANY(members) OR h.lot_id=target;
 END IF;
 RETURN jsonb_build_object('registrations',genealogy_section(history_state,registrations),
   'rework_orders',genealogy_section(history_state,orders),'batch_decisions',genealogy_section(decision_state,decisions));
END $$;

REVOKE ALL ON FUNCTION genealogy_candidate_scope(uuid,jsonb,uuid),genealogy_history(uuid,uuid[],boolean,text),
 lot_genealogy_read(text) FROM PUBLIC;
