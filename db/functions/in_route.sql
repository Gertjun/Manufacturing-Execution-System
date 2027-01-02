-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Hoort de stap bij de route van het product?
CREATE FUNCTION in_route(p_product uuid, p_stap uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM route(p_product) r WHERE r.processtap_id = p_stap)
$$;
