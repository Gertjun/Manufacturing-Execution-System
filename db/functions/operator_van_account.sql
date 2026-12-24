-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen een bestaande actieve persoonlijke koppeling teruggeven.
-- Inloggen creëert nooit meer een personeelsidentiteit.
CREATE OR REPLACE FUNCTION operator_van_account(p_gebruiker uuid)
RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog,fabriek,pg_temp AS $$
    SELECT o.id FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id
    WHERE g.id=p_gebruiker AND g.actief AND NOT g.gedeeld AND o.actief
$$;

ALTER FUNCTION operator_van_account(uuid) SET search_path = fabriek, public;
ALTER FUNCTION operator_van_account(uuid) SET search_path = pg_catalog,fabriek,pg_temp;
