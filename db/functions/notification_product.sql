-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De bestaande schrijvers noemen een batch of lot; het product volgt daaruit.
CREATE FUNCTION notification_product() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.product_id IS NULL AND NEW.batchnummer IS NOT NULL THEN SELECT product_id INTO NEW.product_id FROM batch WHERE batchnummer=NEW.batchnummer; END IF;
    IF NEW.product_id IS NULL AND NEW.lotnummer IS NOT NULL THEN SELECT lot_product(id) INTO NEW.product_id FROM lot WHERE lotnummer=NEW.lotnummer; END IF;
    RETURN NEW;
END $$;
