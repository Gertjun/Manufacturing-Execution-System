-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Control Recipe-baselines zijn onveranderlijk; een wijziging levert een nieuwe revisie' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION control_recipe_immutable(),control_recipe_scale(numeric,text,numeric,numeric),control_recipe_blockers(uuid),
    control_recipe_derive(uuid,uuid,uuid),control_recipe_read(uuid) FROM PUBLIC;
