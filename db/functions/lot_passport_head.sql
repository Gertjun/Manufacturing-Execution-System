-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De API toetst eerst of de persoon het lot mag zien, net als bij batch_work_context.
CREATE FUNCTION lot_passport_head(p_number text)
RETURNS TABLE(product text,product_name text,order_code text,planned_batches integer,formed_by text,formed_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT p.code,p.naam,
        (SELECT string_agg(DISTINCT o.code,', ' ORDER BY o.code) FROM job_order j JOIN production_order o ON o.id=j.production_order_id
          WHERE j.lot_id=l.id OR j.batch_id IN (SELECT id FROM batch WHERE lot_id=l.id)),
        (SELECT c.nominal_batch_count FROM lot_control_recipe c WHERE c.lot_id=l.id),
        -- Zonder vastgelegde vorming (ouder lot): wie de samenvoegstap startte.
        coalesce(c.name,f.name),coalesce(c.formed_at,f.started)
   FROM lot l LEFT JOIN product p ON p.id=lot_product(l.id)
   LEFT JOIN LATERAL (SELECT g.gebruikersnaam AS name,x.formed_at FROM lot_control_recipe x JOIN gebruiker g ON g.id=x.formed_by WHERE x.lot_id=l.id) c ON true
   LEFT JOIN LATERAL (SELECT o.naam AS name,r.gestart_op AS started FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id JOIN operator o ON o.id=r.operator_id
                       WHERE r.lot_id=l.id AND s.is_lot_stap AND l.direct_product_id IS NULL ORDER BY r.gestart_op,r.id LIMIT 1) f ON true
  WHERE l.lotnummer=p_number
$$;

REVOKE ALL ON FUNCTION lot_passport_head(text) FROM PUBLIC;
