-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION execution_step_complete(p_registration uuid,p_operator uuid,p_pc uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=p_registration FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende registratie'; END IF;
 -- #180: dezelfde afronding nog eens (zelfde persoonlijke operator, zelfde pc): niets doen. Vóór de statuscontrole van
 -- batch of lot, want die kan na de laatste stap al veranderd zijn. Er verandert niets, dus geen nieuwe bevoegdheidstoets.
 IF v_reg.status='afgerond' AND v_reg.afgerond_door=p_operator AND v_reg.afgerond_pc_id=p_pc THEN
   RETURN;
 END IF;
 PERFORM execution_step_permission(v_actor,v_reg.batch_id,v_reg.lot_id,'execution.complete',true);
 IF EXISTS (SELECT 1 FROM invoerconflict WHERE stapregistratie_id=p_registration AND status='open') THEN
   RAISE EXCEPTION 'Open invoerconflict blokkeert afronding';
 END IF;
 PERFORM rond_stap_af(p_registration,p_operator,p_pc);
END $$;

ALTER FUNCTION execution_step_complete(uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;
COMMENT ON FUNCTION execution_step_complete(uuid,uuid,uuid) IS
    'D174 (#180): completes a step; the same completion again (same operator, same pc) is a no-op.';
