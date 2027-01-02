-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_set_instruction_adjustable(p_version uuid,p_expected integer,p_instruction uuid,p_adjustable boolean) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; n integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_adjustable IS NULL OR NOT EXISTS (SELECT 1 FROM recipe_instruction WHERE recipe_version_id=p_version AND id=p_instruction) THEN
        RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503';
    END IF;
    IF p_adjustable THEN
        INSERT INTO recipe_instruction_adjustment(recipe_version_id,instruction_id) VALUES (p_version,p_instruction) ON CONFLICT DO NOTHING;
    ELSE
        DELETE FROM recipe_instruction_adjustment WHERE recipe_version_id=p_version AND instruction_id=p_instruction;
    END IF;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n=0 THEN RETURN current_no; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;
