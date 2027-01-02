-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_calculation_copy() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE prev uuid;
BEGIN
    IF NEW.baseline<>'release' THEN
        SELECT id INTO prev FROM control_recipe_revision WHERE control_recipe_id=NEW.control_recipe_id AND revision<NEW.revision ORDER BY revision DESC LIMIT 1;
        INSERT INTO control_recipe_calculation(revision_id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit,rounding)
        SELECT NEW.id,rule_id,rule_code,target_kind,target_code,inputs,si_result,unrounded,result,output_unit,rounding FROM control_recipe_calculation WHERE revision_id=prev;
    END IF;
    RETURN NULL;
END $$;
