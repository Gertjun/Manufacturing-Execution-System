-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De route toetst het invoerrecht op de registratie. Een tweede bevestiging verandert niets.
CREATE FUNCTION lot_start_context_acknowledge(p_registration uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); product uuid;
BEGIN
    SELECT product_id INTO product FROM stapregistratie WHERE id=p_registration;
    IF actor IS NULL OR authorization_permits(actor,'execution.record',NULL,product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze melding te bevestigen' USING ERRCODE='42501';
    END IF;
    UPDATE lot_start_context_notice SET acknowledged_by=actor,acknowledged_at=clock_timestamp() WHERE registration_id=p_registration AND acknowledged_at IS NULL;
END $$;

REVOKE ALL ON FUNCTION lot_start_context_acknowledge(uuid) FROM PUBLIC;
