-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén bewuste keuze per meetveld: stapgrens overnemen (step), eigen grens (own) of geen grens met reden (none).
-- Staat het veld nog niet in het recept, dan worden parameter en koppeling in dezelfde stap gemaakt.
CREATE FUNCTION recipe_set_field_limit(p_version uuid,p_expected integer,p_phase uuid,p_field uuid,p_choice text,
    p_lower numeric,p_upper numeric,p_scaling text,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; f veld%ROWTYPE; b recipe_step_binding%ROWTYPE; product uuid; target uuid; unit_id uuid; n integer; lo numeric; hi numeric; scale text; new_code text;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_choice IS NULL OR p_choice NOT IN ('step','own','none') THEN RAISE EXCEPTION 'Kies stapgrens, eigen grens of geen grens' USING ERRCODE='22023'; END IF;
    SELECT * INTO b FROM recipe_step_binding WHERE recipe_version_id=p_version AND procedural_element_id=p_phase;
    SELECT * INTO f FROM veld WHERE id=p_field AND actief;
    IF b.id IS NULL OR f.id IS NULL OR f.processtap_id IS DISTINCT FROM b.processtap_id THEN
        RAISE EXCEPTION 'Dit meetveld hoort niet bij de processtap van deze receptfase' USING ERRCODE='23514';
    END IF;
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    IF p_choice='step' THEN
        SELECT lower_limit,upper_limit INTO lo,hi FROM step_field_limit(p_field,product); scale:='fixed';
        IF lo IS NULL AND hi IS NULL THEN RAISE EXCEPTION 'Meetveld % heeft geen stapgrens om over te nemen', f.code USING ERRCODE='23514'; END IF;
    ELSIF p_choice='own' THEN
        lo:=p_lower; hi:=p_upper; scale:=p_scaling;
        IF lo IS NULL AND hi IS NULL THEN RAISE EXCEPTION 'Geef een ondergrens, een bovengrens of allebei' USING ERRCODE='23514'; END IF;
        IF scale IS NULL OR scale NOT IN ('fixed','linear') THEN RAISE EXCEPTION 'Kies of de grens vast is of meeschaalt met de hoeveelheid' USING ERRCODE='22023'; END IF;
        IF scale='linear' AND b.execution_level='lot' THEN
            RAISE EXCEPTION 'Een lotgrens schaalt via de lotgrondslag; kies hier vast en leg de grondslag vast bij de lotinstellingen' USING ERRCODE='23514';
        END IF;
    ELSIF btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Leg vast waarom dit meetveld geen grens heeft' USING ERRCODE='23514';
    ELSIF EXISTS (SELECT 1 FROM specificatie s JOIN specificatie_regel q ON q.specificatie_id=s.id AND q.veld_id=p_field WHERE s.product_id=product AND s.status='vastgesteld') THEN
        RAISE EXCEPTION 'Voor meetveld % geldt een productspecificatie van Kwaliteit; "geen grens" kan hier niet', f.code USING ERRCODE='23514';
    END IF;
    SELECT p.id INTO target FROM recipe_parameter_binding x JOIN recipe_parameter p ON p.id=x.parameter_id
     WHERE x.recipe_version_id=p_version AND x.veld_id=p_field AND p.procedural_element_id=p_phase;
    IF target IS NULL THEN
        IF nullif(btrim(coalesce(f.eenheid,'')),'') IS NOT NULL THEN
            -- Eerst de eenheid die deze receptversie zelf al gebruikt; anders de enige met dit symbool.
            SELECT count(*),(array_agg(u.id))[1] INTO n,unit_id FROM measurement_unit u WHERE u.symbol=btrim(f.eenheid) AND u.id IN (
                SELECT measurement_unit_id FROM recipe_parameter WHERE recipe_version_id=p_version
                UNION SELECT reference_unit_id FROM recipe_formula WHERE recipe_version_id=p_version);
            IF n<>1 THEN
                SELECT count(*),(array_agg(id))[1] INTO n,unit_id FROM measurement_unit WHERE symbol=btrim(f.eenheid);
            END IF;
            IF n<>1 THEN
                RAISE EXCEPTION 'Eenheid % van meetveld % staat niet, of vaker dan één keer, in de eenhedencatalogus; leg de eenheid vast of maak de parameter zelf aan', f.eenheid, f.code USING ERRCODE='23514';
            END IF;
        END IF;
        new_code:=regexp_replace(f.code,'[^A-Za-z0-9]','_','g');
        IF EXISTS (SELECT 1 FROM recipe_parameter WHERE recipe_version_id=p_version AND code=new_code) THEN new_code:=left(new_code||'_'||b.processtap_code||'_'||substr(p_phase::text,1,4),100); END IF;
        INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id)
        VALUES (p_version,p_phase,new_code,f.naam,'decimal',nullif(btrim(coalesce(f.eenheid,'')),''),CASE WHEN b.execution_level='lot' THEN 'per lot' ELSE 'per batch' END,f.verplicht,f.gemeten_door,false,unit_id)
        RETURNING id INTO target;
        INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort)
        VALUES (p_version,target,p_field,f.processtap_id,'-','-','-');
    END IF;
    IF p_choice='none' THEN
        IF EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE parameter_id=target AND category IN ('operating_tolerance','process_limit','specification_limit')) THEN
            RAISE EXCEPTION 'Dit meetveld heeft al een grens; verwijder die eerst bij Parameters' USING ERRCODE='23514';
        END IF;
        UPDATE recipe_parameter SET no_limit_reason=btrim(p_reason) WHERE id=target;
    ELSE
        UPDATE recipe_parameter_limit SET lower_value=lo,upper_value=hi,scaling=scale WHERE recipe_version_id=p_version AND parameter_id=target AND category='process_limit';
        IF NOT FOUND THEN
            INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling)
            SELECT p_version,target,p.data_type,'process_limit',lo,hi,scale FROM recipe_parameter p WHERE p.id=target;
        END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;
