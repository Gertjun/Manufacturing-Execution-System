-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Covers additional lot-, rework- and backfill writers that insert a registration.
-- A try-lock avoids a reverse wait where a lower-level writer already owns a target lock.
CREATE FUNCTION start_request_insert_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT pg_try_advisory_xact_lock(hashtextextended('mes:start-request:' || NEW.id::text,0)) THEN
        RAISE EXCEPTION 'Registratie-ID is in verwerking' USING ERRCODE='55P03';
    END IF;
    IF EXISTS (SELECT 1 FROM start_request_outcome WHERE id=NEW.id) THEN
        RAISE EXCEPTION 'Registratie-ID heeft al een startuitkomst' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
