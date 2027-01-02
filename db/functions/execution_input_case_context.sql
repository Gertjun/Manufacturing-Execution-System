-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION execution_input_case_context(p_case uuid,p_reader uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE c execution_input_case%ROWTYPE; start_ execution_input_case%ROWTYPE; r stapregistratie%ROWTYPE;
    registration uuid; number_ text; kind_ text; step_ text; phase jsonb;
    uuid_pattern constant text:='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
BEGIN
    SELECT * INTO c FROM execution_input_case WHERE id=p_case;
    IF NOT FOUND THEN RETURN NULL; END IF;
    number_:=c.batchnummer; step_:=c.stapcode;
    -- Vervolginvoer noemt alleen de registratie in het pad.
    registration:=substring(c.source_path FROM '^/registraties/('||uuid_pattern||')/')::uuid;
    IF registration IS NOT NULL THEN
        SELECT * INTO r FROM stapregistratie WHERE id=registration;
        IF FOUND THEN
            -- Het pad komt van de pc: buiten het leesbereik van de lezer blijft het bij wat de zaak zelf vastlegde.
            IF authorization_read_execution(p_reader,r.product_id) IS NOT TRUE THEN registration:=NULL; END IF;
        END IF;
        IF r.id IS NOT NULL AND registration IS NOT NULL THEN
            SELECT coalesce(b.batchnummer,l.lotnummer) INTO number_
              FROM (SELECT 1) one LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id;
            SELECT code INTO step_ FROM processtap WHERE id=r.processtap_id;
            phase:=control_recipe_registration(r.id)->'occurrence';
        ELSIF r.id IS NULL THEN
            -- De start is zelf geweigerd: de eigen startzaak van dezelfde persoon noemt batch en stap.
            SELECT * INTO start_ FROM execution_input_case s
             WHERE s.source_path='/registraties' AND lower(s.request_key)=registration::text AND s.user_id=c.user_id;
            IF FOUND THEN number_:=start_.batchnummer; step_:=start_.stapcode; END IF;
        END IF;
    ELSIF c.source_path='/lots' AND jsonb_typeof(c.payload->'lotnummer')='string' THEN
        number_:=left(c.payload->>'lotnummer',40);
        SELECT code INTO step_ FROM processtap WHERE is_lot_stap ORDER BY volgorde LIMIT 1;
    END IF;
    kind_:=CASE WHEN number_ LIKE 'B-%' THEN 'batch' WHEN number_ LIKE 'L-%' OR EXISTS (SELECT 1 FROM lot WHERE lotnummer=number_) THEN 'lot' END;
    RETURN jsonb_build_object('kind',kind_,'number',number_,'step_code',step_,
        'step_name',(SELECT naam FROM processtap WHERE code=step_),
        'recipe_phase',CASE WHEN jsonb_typeof(phase)='object' THEN phase END);
END $$;

REVOKE ALL ON FUNCTION execution_input_case_context(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION execution_input_case_context(uuid,uuid) IS 'Stap, batch of lot en receptfase bij een zaak met geweigerde invoer (#160 H1, D175); alleen voor de leesfuncties van zaken.';
