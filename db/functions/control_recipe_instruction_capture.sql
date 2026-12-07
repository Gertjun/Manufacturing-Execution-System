-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_instruction_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.baseline='release' THEN
        NEW.instructions:=coalesce((SELECT jsonb_agg(i.value||jsonb_build_object('adjustable',EXISTS (
                SELECT 1 FROM recipe_instruction_adjustment a JOIN recipe_instruction ri ON ri.id=a.instruction_id
                 WHERE a.recipe_version_id=NEW.recipe_version_id AND ri.code=i.value->>'code')) ORDER BY i.n)
            FROM jsonb_array_elements(NEW.instructions) WITH ORDINALITY i(value,n)),'[]'::jsonb);
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION control_recipe_instruction_capture(),control_recipe_option_capture(),control_recipe_option_qualification(uuid,text,uuid),
    control_recipe_option_select(uuid,uuid,text,text,text),control_recipe_options_for_step(text) FROM PUBLIC;
