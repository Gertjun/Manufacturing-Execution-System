-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.verwerk_waarde()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_permission text;
    v_grens record;
    v_cr jsonb;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (
                SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.actief
                  AND authorization_permits(o.gebruiker_id,'inspection.record',NULL,v_reg.product_id,NULL)
                  AND (v_reg.lot_id IS NULL OR NOT EXISTS (
                      SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                        AND NOT authorization_permits(o.gebruiker_id,'inspection.record',NULL,b.product_id,NULL)))
            ) THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit; actuele MES-meetbevoegdheid vereist', v_veld.code USING ERRCODE='42501';
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- 0180: Control Recipe leidend voor gekoppelde velden van een batch met Control Recipe (D124/C2).
        v_cr := control_recipe_field(NEW.stapregistratie_id, NEW.veld_id);
        IF v_cr IS NOT NULL THEN
            NEW.grens_min := coalesce((v_cr->>'process_lower')::numeric, CASE WHEN v_cr->>'process_upper' IS NULL THEN (v_cr->>'specification_lower')::numeric END);
            NEW.grens_max := coalesce((v_cr->>'process_upper')::numeric, CASE WHEN v_cr->>'process_lower' IS NULL THEN (v_cr->>'specification_upper')::numeric END);
            NEW.tolerantie := NULL; NEW.tolerantie_soort := 'absoluut'; NEW.specificatie_id := NULL;
        ELSE
        -- D185: met een recept geldt nooit stil de algemene stapgrens; alleen een vastgestelde productspecificatie telt nog mee.
        SELECT * INTO v_grens FROM registration_field_limits(NEW.stapregistratie_id, NEW.veld_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
        END IF;
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        IF v_veld.gemeten_door='kwaliteit' THEN
            IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
               OR current_setting('fabriek.conflict',true) IS DISTINCT FROM 'aan' THEN
                RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
            END IF;
            v_permission:='inspection.decide';
        ELSE
            v_permission:='execution.correct';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
        v_cr := control_recipe_measurement_json(NEW.vervangt_waarde_id);
    END IF;

    NEW.markering := CASE WHEN v_cr IS NOT NULL THEN control_recipe_markering(NEW.gemeten, v_cr)
                          ELSE bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max, NEW.tolerantie, NEW.tolerantie_soort) END;
    RETURN NEW;
END $function$;

REVOKE EXECUTE ON FUNCTION verwerk_waarde(),verwerk_grondstof_gebruik(),los_invoerconflict_op(uuid,text,uuid,text) FROM PUBLIC;
