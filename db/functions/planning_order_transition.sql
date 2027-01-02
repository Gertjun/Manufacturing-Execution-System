-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_order_transition(p_id uuid,p_expected integer,p_to text,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    IF p_to NOT IN ('released','closed','cancelled') THEN
        RAISE EXCEPTION 'Onbekende orderovergang' USING ERRCODE='22023';
    END IF;
    o:=planning_order_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF p_to='cancelled' AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514';
    END IF;
    UPDATE production_order SET status=p_to,change_no=o.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,o.status,p_to,actor,nullif(btrim(p_reason),''));
    RETURN result_no;
END $$;
