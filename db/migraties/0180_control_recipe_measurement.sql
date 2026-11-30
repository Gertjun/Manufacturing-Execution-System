-- Migratie 0180: invoer met Control Recipe-waarden (#120.7, D124/C2).
-- Voor een batch met Control Recipe zijn de doelwaarde en grenzen van een aan een receptparameter
-- gekoppeld invoerveld die van de Control Recipe-revisie die aan de stapregistratie gekoppeld is (0176),
-- niet meer die van het veld, het product of een productspecificatie. Receptwaarden worden per meting
-- onveranderlijk vastgelegd in control_recipe_measurement, apart van de geregistreerde instelling en
-- meetwaarde. Markering voor zulke velden:
--   buiten grens       = buiten de procesgrens of buiten de specificatiegrens van de Control Recipe;
--   buiten tolerantie  = buiten de bedieningstolerantie (bereik) van de Control Recipe;
--   statistische regelgrenzen worden vastgelegd maar niet gemarkeerd (regelkaarten, fase 11).
-- waarde.grens_min/max = procesgrens, anders specificatiegrens. Een correctie houdt de receptwaarden van
-- de oorspronkelijke meting. Velden zonder receptkoppeling en batches zonder Control Recipe ongewijzigd.
SET search_path = fabriek, public;

CREATE TABLE control_recipe_measurement (
    waarde_id uuid PRIMARY KEY REFERENCES waarde(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    parameter_id uuid NOT NULL REFERENCES control_recipe_parameter(id),
    parameter_code text NOT NULL,
    unit text,
    target_value numeric,
    operating_lower numeric, operating_upper numeric,
    process_lower numeric, process_upper numeric,
    specification_lower numeric, specification_upper numeric,
    statistical_lower numeric, statistical_upper numeric,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe_measurement IS 'Receptwaarden (Control Recipe) die golden bij een meting; apart van de geregistreerde waarde (D124/C2).';
CREATE TRIGGER control_recipe_measurement_immutable BEFORE UPDATE OR DELETE ON control_recipe_measurement
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

-- Receptwaarden voor één invoerveld van een stapregistratie; NULL als er geen receptkoppeling is.
CREATE FUNCTION control_recipe_field(p_reg uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('revision_id',p.revision_id,'parameter_id',p.id,'parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_execution_link l JOIN control_recipe_parameter p ON p.revision_id=l.revision_id AND p.veld_id=p_veld
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE l.stapregistratie_id=p_reg
$$;

-- Markering tegen receptwaarden (zie kop).
CREATE FUNCTION control_recipe_markering(p_gemeten numeric,p_cr jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_gemeten < (p_cr->>'process_lower')::numeric OR p_gemeten > (p_cr->>'process_upper')::numeric
          OR p_gemeten < (p_cr->>'specification_lower')::numeric OR p_gemeten > (p_cr->>'specification_upper')::numeric THEN 'buiten_grens'
        WHEN p_gemeten < (p_cr->>'operating_lower')::numeric OR p_gemeten > (p_cr->>'operating_upper')::numeric THEN 'buiten_tolerantie'
        ELSE 'ok' END
$$;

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
                      SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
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
        -- Grenzen kopiëren zoals ze nu gelden, voor het product van de batch of het lot (sinds 0019).
        SELECT * INTO v_grens FROM grenzen_van(NEW.veld_id, v_reg.product_id);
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
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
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

-- Receptwaarden van een eerdere meting (voor correcties) in dezelfde vorm als control_recipe_field.
CREATE FUNCTION control_recipe_measurement_json(p_waarde uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT to_jsonb(m) - ARRAY['waarde_id','recorded_at'] FROM control_recipe_measurement m WHERE m.waarde_id=p_waarde
$$;

-- Vastleggen van de receptwaarden bij iedere meting (ook correcties) van een gekoppeld veld.
CREATE FUNCTION control_recipe_measurement_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v jsonb;
BEGIN
    v:=CASE WHEN NEW.vervangt_waarde_id IS NULL THEN control_recipe_field(NEW.stapregistratie_id,NEW.veld_id)
            ELSE control_recipe_measurement_json(NEW.vervangt_waarde_id) END;
    IF v IS NOT NULL THEN
        INSERT INTO control_recipe_measurement SELECT * FROM jsonb_populate_record(NULL::control_recipe_measurement,
            v||jsonb_build_object('waarde_id',NEW.id,'recorded_at',clock_timestamp()));
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER waarde_control_recipe AFTER INSERT ON waarde FOR EACH ROW EXECUTE FUNCTION control_recipe_measurement_record();

-- Leesprojectie voor het invoerscherm: geldende revisie van de registratie en receptwaarden per veld.
CREATE FUNCTION control_recipe_registration(p_reg uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL
                  AND p.veld_processtap_id=(SELECT processtap_id FROM stapregistratie WHERE id=p_reg)),'[]'::jsonb))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
$$;

REVOKE ALL ON FUNCTION control_recipe_field(uuid,uuid),control_recipe_markering(numeric,jsonb),control_recipe_measurement_json(uuid),
    control_recipe_measurement_record(),control_recipe_registration(uuid) FROM PUBLIC;
