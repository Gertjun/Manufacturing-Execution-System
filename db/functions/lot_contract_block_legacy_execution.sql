-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Generic execution paths cannot write against an activated frozen lot.
-- Formation creates its registration before the snapshot in the same transaction.
CREATE FUNCTION lot_contract_block_legacy_execution() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE new_lot uuid; old_lot uuid;
BEGIN
    IF TG_ARGV[0]='lot' THEN
        new_lot:=NEW.lot_id;
        IF TG_OP='UPDATE' THEN old_lot:=OLD.lot_id; END IF;
    ELSE
        SELECT r.lot_id INTO new_lot FROM stapregistratie r WHERE r.id=NEW.stapregistratie_id;
        IF TG_OP='UPDATE' THEN
            SELECT r.lot_id INTO old_lot FROM stapregistratie r WHERE r.id=OLD.stapregistratie_id;
        END IF;
    END IF;
    IF EXISTS (
        SELECT 1 FROM lot_contract_snapshot s JOIN work_request_lot_activation a USING (work_request_id)
        WHERE s.lot_id IN (new_lot,old_lot)
    ) THEN
        RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_contract_block_legacy_execution() FROM PUBLIC;
