-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_element_order_key(p_element uuid) RETURNS integer[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
  WITH RECURSIVE chain(id,parent_id,position,depth) AS (
    SELECT e.id,e.parent_id,e.position,0 FROM recipe_procedural_element e WHERE e.id=p_element
    UNION ALL
    SELECT p.id,p.parent_id,p.position,c.depth+1 FROM recipe_procedural_element p JOIN chain c ON p.id=c.parent_id
     WHERE c.depth<16
  )
  SELECT array_agg(position ORDER BY depth DESC) FROM chain
$$;

REVOKE ALL ON FUNCTION recipe_element_order_key(uuid) FROM PUBLIC;
