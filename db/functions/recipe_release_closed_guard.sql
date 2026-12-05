-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geen eigenaar- of approute openen voordat autorisatie en
-- besluitgebonden bevestiging zijn vastgesteld. Later vervangt de
-- gecontroleerde workflow deze guards; reguliere SQL kan niet vrijgeven.
CREATE FUNCTION recipe_release_closed_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Formele receptvrijgave en intrekking wachten op gecontroleerde besluitworkflow' USING ERRCODE='55000';
END $$;
