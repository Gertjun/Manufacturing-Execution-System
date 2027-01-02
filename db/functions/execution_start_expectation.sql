-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 02: wat de medewerker zag toen hij startte: de hoeveelste keer deze stap wordt gedaan, en welke herbewerkingsopdracht (of geen).
-- Geteld over de hele stap; de kolom poging telt soms per receptfase en is daarvoor niet bruikbaar.
CREATE FUNCTION execution_start_expectation(p_batch uuid,p_lot uuid,p_step text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('attempt',1+(SELECT count(*) FROM stapregistratie r WHERE r.processtap_id=s.id AND (r.batch_id=p_batch OR r.lot_id=p_lot)),
        'rework_id',(SELECT h.id FROM herbewerking h WHERE h.status='open' AND h.processtap_id=s.id AND (h.batch_id=p_batch OR h.lot_id=p_lot)))
      FROM processtap s WHERE s.code=p_step
$$;

REVOKE ALL ON FUNCTION execution_start_expectation(uuid,uuid,text) FROM PUBLIC;
