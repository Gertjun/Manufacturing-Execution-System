-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De afwijking die op een dag voor een stap en product geldt: het laagste percentage (NULL = geen).
CREATE FUNCTION capaciteit_afwijking_voor(p_stap uuid, p_product uuid, p_dag date)
RETURNS TABLE (procent int, reden text) LANGUAGE sql STABLE AS $$
    SELECT a.procent, a.reden FROM capaciteit_afwijking a
     WHERE a.actief AND p_dag BETWEEN a.van AND a.tot
       AND (a.processtap_id IS NULL OR a.processtap_id = p_stap)
       AND (a.product_id IS NULL OR a.product_id = p_product)
     ORDER BY a.procent, a.van, a.reden LIMIT 1
$$;
