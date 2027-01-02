-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eigen wachtwoord wijzigen (sinds migratie 0025, #76, D61): met het huidige wachtwoord, minstens 8 tekens,
-- en niet gelijk aan het huidige. Daarna is het wachtwoord niet meer tijdelijk.
CREATE FUNCTION wijzig_eigen_wachtwoord(p_gebruiker uuid, p_huidig text, p_nieuw text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_gebruiker AND actief
                      AND wachtwoord_hash = public.crypt(p_huidig, wachtwoord_hash)) THEN
        RAISE EXCEPTION 'Het huidige wachtwoord klopt niet';
    END IF;
    IF length(coalesce(p_nieuw, '')) < 8 THEN
        RAISE EXCEPTION 'Het nieuwe wachtwoord moet minstens 8 tekens hebben';
    END IF;
    IF p_nieuw = p_huidig THEN
        RAISE EXCEPTION 'Kies een ander wachtwoord dan het tijdelijke';
    END IF;
    UPDATE gebruiker SET wachtwoord_hash = wachtwoord_hash(p_nieuw), wachtwoord_wijzigen = false WHERE id = p_gebruiker;
END $$;

ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SECURITY DEFINER;
ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SET search_path = pg_catalog,fabriek,public;
ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
