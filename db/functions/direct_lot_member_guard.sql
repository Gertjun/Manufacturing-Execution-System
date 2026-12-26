-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een direct lot krijgt nooit batches, en zijn product staat vast.
CREATE FUNCTION direct_lot_member_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_TABLE_NAME='lot' THEN
        IF NEW.direct_product_id IS DISTINCT FROM OLD.direct_product_id THEN RAISE EXCEPTION 'De productiewijze van een lot ligt vast' USING ERRCODE='55000'; END IF;
    ELSIF NEW.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM lot WHERE id=NEW.lot_id AND direct_product_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Dit lot is rechtstreeks gemaakt en heeft geen batches' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
