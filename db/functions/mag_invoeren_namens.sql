-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION mag_invoeren_namens(p_gebruiker uuid, p_operator uuid, p_pc uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = fabriek, public AS $$
    SELECT EXISTS (SELECT 1 FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id
      JOIN pc ON pc.id = p_pc AND pc.actief
      WHERE o.id = p_operator AND o.actief AND g.id = p_gebruiker
        AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen)
$$;

ALTER FUNCTION mag_invoeren_namens(uuid, uuid, uuid) SET search_path = fabriek, public;
