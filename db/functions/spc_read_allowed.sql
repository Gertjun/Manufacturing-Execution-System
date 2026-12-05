-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Mag deze gebruiker regelkaarten van dit doel lezen, voor dit product (NULL = alle producten)?
-- Eén concrete doelcontext, zonder scopes van verschillende grants te combineren (zoals authorization_read_execution).
CREATE OR REPLACE FUNCTION spc_read_allowed(p_user uuid, p_purpose text, p_product uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, fabriek, pg_temp AS $$
 SELECT p_purpose IN ('process','product') AND EXISTS (
   SELECT 1 FROM authorization_permission p
    WHERE p.code LIKE 'spc.' || p_purpose || '.read.%'
      AND authorization_permits(p_user, p.code, NULL, p_product, NULL))
$$;

COMMENT ON FUNCTION spc_read_allowed(uuid,text,uuid) IS
'W46-12-A: read access to control charts of one measurement purpose (process or product) for one product or, with NULL, all products.';
REVOKE ALL ON FUNCTION spc_read_allowed(uuid,text,uuid) FROM PUBLIC;
