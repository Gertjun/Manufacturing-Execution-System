-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De capaciteit van een stap voor een product op een dag: de gewone capaciteit (capaciteit_stap_voor)
-- maal het percentage van een afwijking, naar beneden afgerond maar minstens 1. 0 % = 0, ook als er geen
-- gewone capaciteit is ingesteld (dan is de stap die dag dicht). NULL = niet ingesteld.
CREATE FUNCTION capaciteit_stap_op(p_stap uuid, p_product uuid, p_dag date) RETURNS int LANGUAGE sql STABLE AS $$
    SELECT CASE
             WHEN a.procent = 0 THEN 0
             WHEN g.max IS NULL THEN NULL
             WHEN a.procent IS NULL THEN g.max
             ELSE greatest(1, floor(g.max * a.procent / 100.0))::int
           END
      FROM (SELECT capaciteit_stap_voor(p_stap, p_product) AS max) g
      LEFT JOIN capaciteit_afwijking_voor(p_stap, p_product, p_dag) a ON true
$$;
