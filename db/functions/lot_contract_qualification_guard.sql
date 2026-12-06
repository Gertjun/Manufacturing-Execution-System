-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Kwalificatietoets bij het vastleggen van de poging (start, ook bij vorming) en bij afronden door een ander.
CREATE OR REPLACE FUNCTION lot_contract_qualification_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE reg stapregistratie%ROWTYPE; registration uuid; performer uuid; act text; at timestamptz; q jsonb; pq uuid;
BEGIN
    IF TG_TABLE_NAME='lot_contract_attempt' THEN
        registration:=NEW.registration_id;
        SELECT * INTO reg FROM stapregistratie WHERE id=registration;
        act:='start'; at:=coalesce(reg.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=reg.operator_id;
    ELSE
        IF NOT (OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id)
           OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
            RETURN NULL;
        END IF;
        registration:=NEW.id; act:='complete'; at:=NEW.afgerond_op;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    END IF;
    FOR q IN SELECT x FROM jsonb_array_elements(coalesce(lot_contract_registration_requirements(registration)->'personnel','[]'::jsonb)) x LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q->>'qualification_code' USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q->>'qualification_code' AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze lotstap', q->>'qualification_description', q->>'qualification_code' USING ERRCODE='42501';
        END IF;
        INSERT INTO lot_contract_qualification_check(registration_id,requirement_code,qualification_code,performer_id,action,action_at,personnel_qualification_id)
        VALUES (registration,q->>'code',q->>'qualification_code',performer,act,at,pq)
        ON CONFLICT (registration_id,requirement_code,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION lot_contract_qualification_guard() FROM PUBLIC;
