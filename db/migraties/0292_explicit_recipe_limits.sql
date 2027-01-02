-- H2, bevinding 86 (D185, 24 december 2026). D145: volledige CREATE OR REPLACE.
-- Besluit Geert: een grens hoort niet standaard bij een stap; een engineer legt hem bewust vast in het recept.
-- 1. Bij werk volgens een recept geldt de algemene stapgrens niet meer vanzelf.
-- 2. Receptvrijgave vraagt per meetveld een grens, of een vastgelegde reden waarom er geen grens is.
-- 3. De stapgrens is alleen nog een voorstel dat de engineer bewust kan overnemen.
-- Eerder vastgelegde metingen houden hun grenzen en beoordeling.
SET search_path=fabriek,public;

ALTER TABLE recipe_parameter ADD COLUMN no_limit_reason text CHECK (no_limit_reason ~ '[^[:space:]]' AND length(no_limit_reason)<=500);
COMMENT ON COLUMN recipe_parameter.no_limit_reason IS 'D185: deliberate engineering statement that this measured parameter has no limit; NULL means not stated.';

-- De algemene stapgrens (per product als die er is), uitsluitend als voorstel voor de engineer.
CREATE FUNCTION step_field_limit(p_field uuid,p_product uuid) RETURNS TABLE(lower_limit numeric,upper_limit numeric)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN vp.veld_id IS NULL THEN v.grens_min ELSE vp.grens_min END,CASE WHEN vp.veld_id IS NULL THEN v.grens_max ELSE vp.grens_max END
      FROM veld v LEFT JOIN veld_product vp ON vp.veld_id=v.id AND vp.product_id=p_product WHERE v.id=p_field
$$;

-- Hoort deze registratie bij een Control Recipe of een bevroren lotcontract?
CREATE FUNCTION registration_by_recipe(p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_execution_link x WHERE x.stapregistratie_id=p_registration)
        OR EXISTS (SELECT 1 FROM lot_contract_attempt x WHERE x.registration_id=p_registration)
$$;

-- Grenzen van een meetveld dat niet in het recept van deze registratie staat.
CREATE FUNCTION registration_field_limits(p_registration uuid,p_field uuid)
RETURNS TABLE(grens_min numeric,grens_max numeric,tolerantie numeric,tolerantie_soort text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN g.applies THEN l.grens_min END,CASE WHEN g.applies THEN l.grens_max END,CASE WHEN g.applies THEN l.tolerantie END,
           CASE WHEN g.applies THEN l.tolerantie_soort ELSE 'absoluut' END
      FROM stapregistratie r CROSS JOIN LATERAL grenzen_van(p_field,r.product_id) l
      CROSS JOIN LATERAL (SELECT
             -- Zonder recept (historisch werk) blijft alles zoals het was.
             NOT registration_by_recipe(r.id)
             -- Een vastgestelde productspecificatie is een bewust besluit van Kwaliteit.
             OR EXISTS (SELECT 1 FROM specificatie s JOIN specificatie_regel q ON q.specificatie_id=s.id
                         WHERE q.veld_id=p_field AND s.product_id=r.product_id AND s.status='vastgesteld') AS applies) g
     WHERE r.id=p_registration
$$;
COMMENT ON FUNCTION registration_field_limits(uuid,uuid) IS
'D185: limits of a field outside the recipe. With a recipe the general step limit never applies silently; an established product specification still does.';

-- limit, stated_none, specification of missing.
CREATE FUNCTION recipe_field_limit_state(p_version uuid,p_phase uuid,p_field uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id JOIN recipe_parameter_limit l ON l.parameter_id=p.id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase
                        AND l.category IN ('operating_tolerance','process_limit','specification_limit')) THEN 'limit'
        -- "Geen grens" mag een vastgestelde productspecificatie van Kwaliteit niet opzij zetten.
        WHEN EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase AND p.no_limit_reason IS NOT NULL)
         AND NOT EXISTS (SELECT 1 FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
                      JOIN specificatie s ON s.product_id=r.product_id AND s.status='vastgesteld' JOIN specificatie_regel q ON q.specificatie_id=s.id AND q.veld_id=p_field
                     WHERE v.id=p_version) THEN 'stated_none'
        WHEN NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase)
         AND EXISTS (SELECT 1 FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
                      JOIN specificatie s ON s.product_id=r.product_id AND s.status='vastgesteld' JOIN specificatie_regel q ON q.specificatie_id=s.id AND q.veld_id=p_field
                     WHERE v.id=p_version) THEN 'specification'
        ELSE 'missing' END
$$;

-- Een grens en "geen grens" sluiten elkaar uit; de laatst vastgelegde keuze geldt.
CREATE FUNCTION recipe_parameter_limit_clears_reason() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.category IN ('operating_tolerance','process_limit','specification_limit') THEN
        UPDATE recipe_parameter SET no_limit_reason=NULL WHERE id=NEW.parameter_id AND no_limit_reason IS NOT NULL;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER recipe_parameter_limit_clears_reason AFTER INSERT OR UPDATE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_parameter_limit_clears_reason();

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

CREATE OR REPLACE FUNCTION fabriek.recipe_execution_bindings_list(p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam,'execution_level',b.execution_level) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',r.plek) ORDER BY r.plek)
            FROM route(product) r JOIN processtap s ON s.id=r.processtap_id),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen,'measured_by',f.gemeten_door,
              'step_lower',sl.lower_limit::text,'step_upper',sl.upper_limit::text) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN route(product) r ON r.processtap_id=f.processtap_id CROSS JOIN LATERAL step_field_limit(f.id,product) sl WHERE f.actief),'[]'::jsonb),
        -- D185: per receptfase en meetveld of er een vastgelegde grens is.
        'field_limits',COALESCE((SELECT jsonb_agg(jsonb_build_object('procedural_element_id',b.procedural_element_id,'veld_id',f.id,
              'state',recipe_field_limit_state(v.id,b.procedural_element_id,f.id)) ORDER BY b.processtap_code,f.volgnummer)
            FROM recipe_step_binding b JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief WHERE b.recipe_version_id=v.id),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_release_blockers(p_version uuid)
 RETURNS TABLE(code text, record_id uuid, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 -- D185: een meetveld zonder eenheid (bijvoorbeeld pH) heeft niets om te koppelen.
 AND NOT (p.unit IS NULL AND EXISTS (SELECT 1 FROM recipe_parameter_binding pb WHERE pb.parameter_id=p.id AND pb.veld_eenheid IS NULL))
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Schaalregel '||r.code||' niet uitvoerbaar: '||x.why
 FROM recipe_scaling_rule r CROSS JOIN LATERAL (SELECT recipe_scaling_rule_problem(p_version,r.id) AS why) x WHERE r.recipe_version_id=p_version AND x.why IS NOT NULL
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': de parameter wordt berekend met een schaalregel'
 FROM recipe_execution_option o WHERE o.recipe_version_id=p_version AND EXISTS (SELECT 1 FROM recipe_parameter_limit l JOIN recipe_scaling_binding b ON b.parameter_limit_id=l.id
   WHERE l.recipe_version_id=p_version AND l.parameter_id=o.parameter_id AND l.category IN ('target','operating_tolerance','process_limit'))
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Middelklasse vereist een expliciete cataloguskoppeling'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.equipment_class_id IS NULL
 UNION ALL
 SELECT 'equipment_capacity_unverified',e.id,'Capaciteit vereist een expliciete eigenschapsdefinitie met dezelfde cataloguseenheid'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.minimum_capacity IS NOT NULL AND e.capacity_property_definition_id IS NULL
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
 UNION ALL
 SELECT 'unbound_required_phase',e.id,'Verplichte receptfase '||e.code||' is niet gekoppeld aan een processtap'
 FROM recipe_procedural_element e WHERE e.recipe_version_id=p_version AND e.kind='phase' AND e.required
 AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=e.id)
 UNION ALL
 SELECT 'unbound_required_parameter',p.id,'Verplichte parameter '||p.code||' is niet gekoppeld aan een invoerveld'||CASE WHEN p.data_type NOT IN ('decimal','integer') THEN ' (datatype '||p.data_type||' niet ondersteund)' ELSE '' END
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.required
 AND NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b WHERE b.recipe_version_id=p_version AND b.parameter_id=p.id)
 UNION ALL
 SELECT 'binding_step_repeated_unsupported',b.id,'Processtap '||b.processtap_code||' komt meerdere keren voor; afzonderlijke staptoepassingen zijn nog niet uitvoerbaar'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.id<>b.id)
 -- D151: een lotstap mag meer dan eens voorkomen als al haar koppelingen per lot zijn.
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.execution_level IS DISTINCT FROM 'lot')
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND ((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level IS NOT NULL AND b.execution_level IS DISTINCT FROM s.niveau))
 UNION ALL
 -- #157: wat een batchstart blokkeert, moet al bij de receptvrijgave blokkeren.
 SELECT 'binding_level_unknown',b.id,'Receptfase gekoppeld aan processtap '||b.processtap_code||' zonder vastgelegd uitvoeringsniveau (batch of lot); koppel opnieuw'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level IS NULL
 UNION ALL
 SELECT 'no_batch_phase',p_version,'Geen enkele receptfase is per batch aan een processtap gekoppeld; batches van dit recept kunnen dan niet starten'
 WHERE EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
   AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level='batch')
 UNION ALL
 SELECT 'binding_field_changed',b.id,'Invoerveld '||b.veld_code||' is gewijzigd of niet actief sinds het koppelen; koppel opnieuw'
 FROM recipe_parameter_binding b JOIN veld f ON f.id=b.veld_id
 WHERE b.recipe_version_id=p_version AND (NOT f.actief OR (f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen) IS DISTINCT FROM
   (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))
 UNION ALL
 SELECT 'binding_parameter_inconsistent',b.id,'Parameter '||p.code||' past niet meer bij invoerveld '||b.veld_code||' (datatype, eenheid of processtap)'
 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
 LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=b.recipe_version_id AND sb.procedural_element_id=p.procedural_element_id
 WHERE b.recipe_version_id=p_version AND (p.data_type NOT IN ('decimal','integer')
   OR nullif(btrim(coalesce(p.unit,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(b.veld_eenheid,'')),'')
   OR (p.procedural_element_id IS NOT NULL AND sb.processtap_id IS DISTINCT FROM b.veld_processtap_id)
   OR (p.procedural_element_id IS NULL AND NOT EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id AND x.processtap_id=b.veld_processtap_id)))
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': '||x.why
 FROM recipe_execution_option o CROSS JOIN LATERAL (SELECT recipe_execution_option_problem(o.recipe_version_id,o.parameter_id,o.target_value,o.tolerance_lower,o.tolerance_upper,o.process_lower,o.process_upper) AS why) x
 WHERE o.recipe_version_id=p_version AND x.why IS NOT NULL
 UNION ALL
 -- D149: operators registreren een materiaal via de gekoppelde grondstof.
 SELECT 'material_not_registrable',m.id,'Materiaal '||m.code||' heeft geen gekoppelde grondstof; operators kunnen het niet vastleggen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND d.raw_material_id IS NULL
   AND EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=m.procedural_element_id)
 UNION ALL
 -- D184: buiten een receptfase ziet geen enkele operator het materiaal.
 SELECT 'material_without_phase',m.id,'Materiaal '||m.code||' hoort bij geen receptfase; operators zien het niet. Kies de receptfase waarin het wordt toegevoegd'
 FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.recipe_version_id=p_version
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND e.kind IS DISTINCT FROM 'phase'
 UNION ALL
 -- D184: de operator legt per receptfase één hoeveelheid per grondstof vast.
 SELECT 'material_repeated_in_phase',m.id,'Materiaal '||m.code||' staat meer dan eens in receptfase '||e.code||'; de operator kan maar één hoeveelheid per grondstof vastleggen. Voeg de regels samen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.kind='phase'
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND EXISTS (
   SELECT 1 FROM recipe_material_requirement o JOIN material_definition_version ov ON ov.id=o.material_version_id
    WHERE o.recipe_version_id=p_version AND o.direction='input' AND o.procedural_element_id=m.procedural_element_id
      AND ov.material_definition_id=v.material_definition_id AND o.code<m.code)
 UNION ALL
 -- D184: receptmaat en invoer moeten dezelfde eenheid hebben; er wordt niets stil omgerekend.
 SELECT 'material_unit_mismatch',m.id,'Materiaal '||m.code||' staat in '||m.unit||', maar grondstof '||g.code||' wordt vastgelegd in '||coalesce(nullif(btrim(g.eenheid),''),'geen eenheid')||'; maak de eenheden gelijk'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id JOIN grondstof g ON g.id=d.raw_material_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND btrim(m.unit) IS DISTINCT FROM nullif(btrim(coalesce(g.eenheid,'')),'')
 UNION ALL
 -- D185: elk meetveld van een gekoppelde stap heeft een bewust vastgelegde grens, of een vastgelegde reden waarom er geen is.
 SELECT 'field_limit_missing',b.id,'Meetveld '||f.code||' ('||f.naam||') in receptfase '||e.code||' heeft geen vastgelegde grens; kies een grens of leg vast waarom er geen is'
 FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief
 WHERE b.recipe_version_id=p_version AND recipe_field_limit_state(p_version,b.procedural_element_id,f.id)='missing'
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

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

-- Zonder vastgelegde reden houdt de momentopname haar oude vorm; lopende beoordelingen blijven geldig.
-- D151: de MOC-momentopname bevat de lotgrondslagen van materialen.
-- fabriek.recipe_review_snapshot(uuid)
CREATE OR REPLACE FUNCTION fabriek.recipe_review_snapshot(p_version uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg((CASE WHEN x.no_limit_reason IS NULL THEN to_jsonb(x)-'no_limit_reason' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg(((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-(CASE WHEN x.material_requirement_id IS NULL THEN ARRAY['material_requirement_id','material_property_kind'] ELSE ARRAY[]::text[] END)) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) || (CASE WHEN EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_parameter_binding WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_step_binding',COALESCE((SELECT jsonb_agg((CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-'execution_level' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_step_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END)
 || (CASE WHEN EXISTS (SELECT 1 FROM recipe_instruction_adjustment WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_execution_option WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_instruction_adjustment',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction_adjustment x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_execution_option',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_execution_option x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END) || coalesce((SELECT jsonb_build_object('recipe_lot_formation',to_jsonb(f))
                 FROM recipe_lot_formation f WHERE f.recipe_version_id=v.id),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_parameter_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
              || COALESCE((SELECT jsonb_build_object('recipe_lot_material_scale',jsonb_agg(to_jsonb(s) ORDER BY s.id))
                 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=v.id HAVING count(*)>0),'{}'::jsonb)
         FROM master_recipe_version v WHERE v.id=p_version
$function$;

-- Kopiëren zet de referentieformule vóór de grenzen: een meeschalende grens heeft haar nodig.
CREATE OR REPLACE FUNCTION recipe_duplicate(p_source uuid,p_expected integer,p_new_code text,
    p_expected_latest integer,p_name text,p_description text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    source_row master_recipe_version%ROWTYPE;
    product uuid; actor uuid; recipe_id uuid; target uuid;
    tbl text; ref_key text; item jsonb; mapped jsonb; token_list jsonb;
    ids jsonb := '{}'::jsonb;
    tables CONSTANT text[] := ARRAY[
      'recipe_procedural_element','recipe_dependency','recipe_formula','recipe_parameter','recipe_parameter_limit',
      'recipe_material_requirement','recipe_equipment_requirement',
      'recipe_personnel_requirement','recipe_instruction','recipe_specification_link',
      'recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input',
      'recipe_scaling_binding','recipe_scaling_expression','recipe_step_binding',
      'recipe_parameter_binding','recipe_execution_option','recipe_instruction_adjustment',
      'recipe_lot_formation','recipe_lot_parameter_scale','recipe_lot_material_scale'];
    refs CONSTANT text[] := ARRAY['parent_id','predecessor_id','successor_id',
      'procedural_element_id','parameter_id','parameter_limit_id','formula_id',
      'material_requirement_id','rule_id','instruction_id','step_binding_id','mass_parameter_id'];
BEGIN
    SELECT r.product_id,r.id INTO product,recipe_id
      FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
      WHERE v.id=p_source;
    actor:=recipe_draft_actor(product);
    -- Zelfde identiteitsslot als recipe_create_next_version, vóór versieslot.
    PERFORM 1 FROM master_recipe WHERE id=recipe_id FOR UPDATE;
    SELECT * INTO STRICT source_row FROM master_recipe_version WHERE id=p_source FOR UPDATE;
    IF source_row.change_no IS DISTINCT FROM p_expected THEN
      RAISE EXCEPTION 'Bronrecept is ondertussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF p_new_code IS NULL THEN
      target:=recipe_create_next_version(recipe_id,p_expected_latest,p_name,p_description);
    ELSE
      IF p_expected_latest IS NOT NULL THEN
        RAISE EXCEPTION 'Nieuwe receptidentiteit vereist geen verwachte revisie' USING ERRCODE='22023';
      END IF;
      recipe_id:=recipe_create(product,p_new_code,p_name,p_description);
      SELECT id INTO STRICT target FROM master_recipe_version
        WHERE master_recipe_id=recipe_id AND revision=1;
    END IF;
    PERFORM recipe_lock_draft(target,0);

    -- Eerst alle nieuwe IDs reserveren; geen tijdelijke tabellen of caller-state.
    FOREACH tbl IN ARRAY tables LOOP
      FOR item IN EXECUTE format('SELECT to_jsonb(x) FROM fabriek.%I x WHERE recipe_version_id=$1',tbl)
        USING p_source LOOP
        IF ids ? (item->>'id') THEN
          RAISE EXCEPTION 'Dubbele interne bronidentificatie' USING ERRCODE='23514';
        END IF;
        ids:=ids || jsonb_build_object(item->>'id',gen_random_uuid());
      END LOOP;
    END LOOP;

    -- Vaste allowlist van inhoudstabellen, in FK/guard-volgorde. Catalogus-
    -- verwijzingen en overige kolommen blijven behouden; geen historische records.
    FOREACH tbl IN ARRAY tables LOOP
      FOR item IN EXECUTE format(
        'SELECT to_jsonb(x) FROM fabriek.%I x WHERE recipe_version_id=$1 %s',
        tbl,CASE WHEN tbl='recipe_procedural_element'
          THEN 'ORDER BY CASE kind WHEN ''procedure'' THEN 1 WHEN ''unit_procedure'' THEN 2 WHEN ''operation'' THEN 3 ELSE 4 END, position'
          ELSE 'ORDER BY id' END) USING p_source LOOP
        mapped:=item || jsonb_build_object('id',ids->(item->>'id'),'recipe_version_id',target);
        FOREACH ref_key IN ARRAY refs LOOP
          IF item->>ref_key IS NOT NULL THEN
            IF NOT (ids ? (item->>ref_key)) THEN
              RAISE EXCEPTION 'Interne receptverwijzing ontbreekt: %.%',tbl,ref_key USING ERRCODE='23514';
            END IF;
            mapped:=jsonb_set(mapped,ARRAY[ref_key],ids->(item->>ref_key));
          END IF;
        END LOOP;
        IF tbl='recipe_scaling_expression' THEN
          SELECT jsonb_agg(CASE WHEN t.value->>'op'='input'
            THEN jsonb_set(t.value,'{id}',COALESCE(ids->(t.value->>'id'),'null'::jsonb))
            ELSE t.value END ORDER BY t.ordinality)
          INTO token_list FROM jsonb_array_elements(item->'tokens') WITH ORDINALITY t(value,ordinality);
          mapped:=jsonb_set(mapped,'{tokens}',token_list);
        END IF;
        -- Expliciete tabelnaam uit de constante allowlist, data als parameter.
        EXECUTE format('INSERT INTO fabriek.%I SELECT (jsonb_populate_record(NULL::fabriek.%I,$1)).*',tbl,tbl)
          USING mapped;
      END LOOP;
    END LOOP;
    UPDATE master_recipe_version SET change_no=1 WHERE id=target;
    INSERT INTO recipe_duplication_origin(recipe_version_id,source_version_id,source_change_no,copied_by)
      VALUES(target,p_source,p_expected,actor);
    RETURN jsonb_build_object('recipe_id',recipe_id,'id',target,'change_no',1);
END $$;

REVOKE ALL ON FUNCTION step_field_limit(uuid,uuid),registration_by_recipe(uuid),registration_field_limits(uuid,uuid),recipe_field_limit_state(uuid,uuid,uuid),
    recipe_parameter_limit_clears_reason(),recipe_set_field_limit(uuid,integer,uuid,uuid,text,numeric,numeric,text,text) FROM PUBLIC;
