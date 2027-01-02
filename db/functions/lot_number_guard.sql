-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een lot krijgt het nummer dat voor zijn werkopdracht is uitgegeven, of een getypt nummer in de oude vorm.
CREATE FUNCTION lot_number_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE owner uuid;
BEGIN
    IF TG_OP='UPDATE' THEN
        IF NEW.lotnummer IS DISTINCT FROM OLD.lotnummer THEN RAISE EXCEPTION 'Een lotnummer wijzigt niet' USING ERRCODE='55000'; END IF;
        RETURN NEW;
    END IF;
    SELECT work_request_id INTO owner FROM lot_number WHERE number=NEW.lotnummer;
    IF FOUND THEN
        IF owner::text IS DISTINCT FROM current_setting('fabriek.lot_number_request',true) THEN
            RAISE EXCEPTION 'Lotnummer % hoort bij een ander lot', NEW.lotnummer USING ERRCODE='23505';
        END IF;
    ELSIF NEW.lotnummer !~ '^L-[0-9]{4}-[0-9]{4}$' THEN
        RAISE EXCEPTION 'Lotnummer % is niet uitgegeven', NEW.lotnummer USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_number_guard(),lot_number_issue(uuid),work_request_lot_number(),lot_number_for(uuid,text),product_lot_numbering_list(),
    product_lot_numbering_set(uuid,integer,text,integer,bigint) FROM PUBLIC;
