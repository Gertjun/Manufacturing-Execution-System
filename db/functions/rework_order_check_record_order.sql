-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- The order check ran inside control_recipe_occurrence_rework_order before it inserted the application; this
-- AFTER trigger fires after that check, so every row the check could see was received before checked_at.
CREATE FUNCTION rework_order_check_record_order() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    INSERT INTO rework_order_check(order_id,boundary,checked_at) VALUES (NEW.order_id,'order',clock_timestamp());
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION rework_order_check_record_order(),rework_order_check_record_start() FROM PUBLIC;
