-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Inhoud en herkomst blijven onveranderlijk, nu ook wie doorstuurde en of de herkomst bevestigd is (G-169-B1 V06).
CREATE OR REPLACE FUNCTION execution_input_case_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Offline invoerzaken worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.request_key,NEW.source_path,NEW.payload,NEW.pc_id,NEW.user_id,NEW.operator_id,NEW.batchnummer,NEW.stapcode,
        NEW.registered_at,NEW.received_at,NEW.http_status,NEW.reason_code,NEW.reason,NEW.submitted_by,NEW.origin_verified)
       IS DISTINCT FROM (OLD.id,OLD.request_key,OLD.source_path,OLD.payload,OLD.pc_id,OLD.user_id,OLD.operator_id,OLD.batchnummer,OLD.stapcode,
        OLD.registered_at,OLD.received_at,OLD.http_status,OLD.reason_code,OLD.reason,OLD.submitted_by,OLD.origin_verified) THEN
        RAISE EXCEPTION 'Inhoud en herkomst van een offline invoerzaak zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION execution_input_case_guard(),execution_input_case_record(uuid,uuid,uuid,text,integer,text,jsonb,text,text,text,text),
    execution_input_case_list(boolean),execution_input_case_resolve_confirmed(uuid,text,text,text) FROM PUBLIC;
