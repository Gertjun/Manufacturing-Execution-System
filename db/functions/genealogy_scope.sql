-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Traverse both endpoints of claims, including claims pointing into this lot.
-- UNION (not UNION ALL) in the recursive term terminates cycles.
CREATE OR REPLACE FUNCTION genealogy_scope(actor uuid,target uuid,candidates uuid[],extra_regs uuid[]) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH RECURSIVE nodes(kind,key) AS (
   SELECT * FROM (SELECT 'batch'::text,unnest(candidates) UNION SELECT 'lot',target
                  UNION SELECT 'reg',unnest(extra_regs)) seed
   UNION
   SELECT edge.* FROM nodes n CROSS JOIN LATERAL (
     SELECT 'reg',r.id FROM stapregistratie r WHERE (n.kind='batch' AND r.batch_id=n.key) OR (n.kind='lot' AND r.lot_id=n.key)
     UNION ALL SELECT 'order',h.id FROM herbewerking h WHERE (n.kind='batch' AND h.batch_id=n.key)
        OR (n.kind='lot' AND h.lot_id=n.key) OR (n.kind='reg' AND h.stapregistratie_id=n.key)
     UNION ALL SELECT 'order',k.herbewerking_id FROM keuring k WHERE n.kind='reg' AND k.stapregistratie_id=n.key
     UNION ALL SELECT 'reg',k.stapregistratie_id FROM keuring k WHERE n.kind='order' AND k.herbewerking_id=n.key
     UNION ALL SELECT 'reg',h.stapregistratie_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'reg',x.source_registration_id FROM rework_order_application x WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'order',x.order_id FROM rework_order_application x WHERE n.kind='reg' AND x.source_registration_id=n.key
     UNION ALL SELECT 'batch',c.batch_id FROM rework_order_application x JOIN control_recipe_step st ON st.id=x.requested_snapshot_id
        JOIN control_recipe_revision v ON v.id=st.revision_id JOIN control_recipe c ON c.id=v.control_recipe_id
        WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'lot',a.lot_id FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
        WHERE n.kind='reg' AND t.registration_id=n.key
     UNION ALL SELECT 'reg',t.registration_id FROM lot_contract_application a JOIN lot_contract_attempt t ON t.application_id=a.id
        WHERE n.kind='lot' AND a.lot_id=n.key
     UNION ALL SELECT 'batch',r.batch_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'lot',r.lot_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'batch',h.batch_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'lot',h.lot_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
   ) edge(kind,key) WHERE edge.key IS NOT NULL
 ), contexts AS (
    SELECT b.product_id,b.id IS NOT NULL AS resolved FROM nodes n LEFT JOIN batch b ON b.id=n.key WHERE n.kind='batch'
    UNION SELECT r.product_id,r.id IS NOT NULL FROM nodes n LEFT JOIN stapregistratie r ON r.id=n.key WHERE n.kind='reg'
 )
 SELECT NOT EXISTS (SELECT FROM contexts WHERE NOT resolved OR authorization_read_execution(actor,product_id) IS NOT TRUE)
 AND NOT EXISTS (SELECT FROM nodes WHERE kind='lot' AND authorization_read_lot(actor,key) IS NOT TRUE)
$$;
