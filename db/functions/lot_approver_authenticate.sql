-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Naam en wachtwoord van de goedkeurder. Een mislukte poging telt mee als inlogpoging en komt als uitkomst terug, zodat hij bewaard blijft.
CREATE FUNCTION lot_approver_authenticate(p_name text,p_password text,p_area text,p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE login record; account uuid;
BEGIN
    PERFORM execution_transaction_actor();
    SELECT * INTO login FROM inloggen(btrim(p_name),p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
    SELECT id INTO account FROM gebruiker WHERE id=login.id AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen;
    IF account IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
    IF authorization_permits(account,'execution.correct',p_area,p_product,NULL) IS NOT TRUE THEN
        RETURN jsonb_build_object('status','not_permitted');
    END IF;
    RETURN jsonb_build_object('status','ok','id',account);
END $$;
