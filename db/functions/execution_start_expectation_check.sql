-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen direct na het vastleggen van een nieuwe start, in dezelfde transactie; bij opnieuw versturen bestaat de registratie al.
CREATE FUNCTION execution_start_expectation_check(p_registration uuid,p_attempt integer,p_rework uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM stapregistratie r LEFT JOIN herbewerking h ON h.stapregistratie_id=r.id
                    WHERE r.id=p_registration AND h.id IS NOT DISTINCT FROM p_rework
                      AND p_attempt=(SELECT count(*) FROM stapregistratie o WHERE o.processtap_id=r.processtap_id AND (o.batch_id=r.batch_id OR o.lot_id=r.lot_id))) THEN
        RAISE EXCEPTION 'Deze stap is intussen opnieuw besteld of al gedaan; je start hoorde bij een eerdere stand. Open de stap opnieuw' USING ERRCODE='55000';
    END IF;
END $$;

REVOKE ALL ON FUNCTION execution_start_expectation_check(uuid,integer,uuid) FROM PUBLIC;
