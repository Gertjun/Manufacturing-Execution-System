-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_cancel_legacy_proposal(p_number int)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'planning.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 PERFORM pg_advisory_xact_lock(84001);
 UPDATE lot_voorstel SET status='vervallen',afgesloten_op=now()
 WHERE nummer=p_number AND status='open' RETURNING id INTO target;
 IF target IS NOT NULL THEN DELETE FROM stapplanning WHERE voorstel_id=target; END IF;
 RETURN target;
END $$;
