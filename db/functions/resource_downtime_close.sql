-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_downtime_close(p_id uuid,p_note text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige eindnotitie' USING ERRCODE='22023';
    END IF;
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    SELECT * INTO existing FROM stilstand WHERE id=p_id AND equipment_id IS NOT NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Middelstilstand ontbreekt' USING ERRCODE='P0002';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF existing.eind_op IS NOT NULL THEN
        IF existing.beeindigd_door IS DISTINCT FROM v_operator OR existing.eind_notitie IS DISTINCT FROM v_note THEN
            RAISE EXCEPTION 'Middelstilstand is al anders afgesloten' USING ERRCODE='40001';
        END IF;
        RETURN p_id;
    END IF;
    UPDATE stilstand SET eind_op=greatest(clock_timestamp(),begin_op),beeindigd_door=v_operator,eind_notitie=v_note
        WHERE id=p_id;
    RETURN p_id;
END $$;
