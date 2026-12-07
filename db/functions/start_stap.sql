-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION start_stap(p_stapcode text,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_stap uuid; v_poging integer;
BEGIN
    SELECT id INTO v_stap FROM processtap WHERE code=p_stapcode;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %',p_stapcode; END IF;
    SELECT coalesce(max(poging),0)+1 INTO v_poging FROM stapregistratie
     WHERE processtap_id=v_stap AND (batch_id=p_batch OR lot_id=p_lot);
    RETURN start_stap_registreer(v_stap,p_batch,p_lot,p_pc,p_operator,p_id,v_poging,NULL,NULL);
END $$;
