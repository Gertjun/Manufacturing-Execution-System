-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een kwaliteitswaarde mag alleen veranderen zolang er niet over is beslist. Vergrendelt de keuring en de registratie
-- in dezelfde volgorde als een keuringsbesluit, zodat besluit en wijziging elkaar niet kunnen passeren.
CREATE FUNCTION measurement_quality_open(p_registration uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE inspection text; registration text;
BEGIN
    SELECT k.status,r.status INTO inspection,registration FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
     WHERE r.id=p_registration FOR UPDATE OF k,r;
    IF FOUND THEN RETURN inspection='open'; END IF;
    SELECT status INTO registration FROM stapregistratie WHERE id=p_registration FOR UPDATE;
    RETURN coalesce(registration='open',false);
END $$;
