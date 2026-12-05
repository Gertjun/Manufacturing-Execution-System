-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_plan_legacy_batches(p_count int,p_day date,p_product uuid,p_note text)
RETURNS SETOF text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'planning.manage',NULL,p_product,NULL) THEN
   RAISE EXCEPTION 'Geen actuele planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN QUERY SELECT * FROM plan_batches(p_count,p_day,p_product,p_note,v_actor);
END $$;
