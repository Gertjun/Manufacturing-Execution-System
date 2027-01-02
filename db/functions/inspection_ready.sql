-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Keuringen die klaarstaan en nog niet zijn gestart, met het product.
CREATE FUNCTION inspection_ready() RETURNS TABLE(source_id uuid,step_id uuid,step_code text,step_name text,kind text,number text,product_id uuid,since timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT inspection_ready_key(w.nummer,s.code,w.sinds),s.id,s.code,s.naam,w.soort,w.nummer,
        CASE WHEN w.soort='batch' THEN (SELECT b.product_id FROM batch b WHERE b.batchnummer=w.nummer)
             ELSE (SELECT lot_product(l.id) FROM lot l WHERE l.lotnummer=w.nummer) END,w.sinds
   FROM processtap s CROSS JOIN LATERAL werkvoorraad(s.code) w WHERE s.actief AND s.soort='keuring'
$$;
