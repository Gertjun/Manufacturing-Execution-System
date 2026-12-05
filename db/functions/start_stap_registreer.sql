-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De additieve startkern laat zowel expliciete als compatibele starts dezelfde triggers
-- en onmiddellijke afronding van een keuringsstap doorlopen.
CREATE FUNCTION start_stap_registreer(p_stap uuid,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,
    p_id uuid,p_poging integer,p_snapshot uuid,p_toepassing uuid)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_reg uuid;
BEGIN
    INSERT INTO stapregistratie (id,processtap_id,batch_id,lot_id,poging,pc_id,operator_id,
                                control_recipe_step_id,procedural_element_id)
    VALUES (coalesce(p_id,gen_random_uuid()),p_stap,p_batch,p_lot,p_poging,p_pc,p_operator,p_snapshot,p_toepassing)
    RETURNING id INTO v_reg;
    IF (SELECT soort FROM processtap WHERE id=p_stap)='keuring' THEN
        PERFORM rond_stap_af(v_reg,p_operator,p_pc);
    END IF;
    RETURN v_reg;
END $$;
