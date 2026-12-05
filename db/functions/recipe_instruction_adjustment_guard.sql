-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_instruction_adjustment_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    IF TG_OP='UPDATE' THEN RAISE EXCEPTION 'Een markering wordt gezet of weggehaald, niet gewijzigd' USING ERRCODE='55000'; END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_instruction i JOIN recipe_procedural_element e ON e.id=i.procedural_element_id
                    WHERE i.recipe_version_id=NEW.recipe_version_id AND i.id=NEW.instruction_id AND e.kind='phase') THEN
        RAISE EXCEPTION 'Alleen een instructie bij een receptfase kan aanpasbaar zijn' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
