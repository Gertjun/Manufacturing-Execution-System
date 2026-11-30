-- Migratie 0176: startbaseline en kwalificatiecontrole bij uitvoering (#120.4, D124/C1 en C6).
-- Bij de daadwerkelijke batchstart worden de startvoorwaarden opnieuw getoetst (vrijgave, geldigheid,
-- recept, ongewijzigde veldkoppeling, geen geblokkeerd toegewezen middel) en ontstaat een onveranderlijke
-- startbaseline van de Control Recipe. Iedere stapregistratie van een batch met Control Recipe wordt aan
-- de geldende revisie gekoppeld. Kwalificaties uit de Control Recipe worden bij start en bij afronding
-- door een andere persoon getoetst op het moment van de handeling (geldig, niet verlopen, niet ingetrokken);
-- ontbreekt een vereiste kwalificatie of is de uitvoerder niet vast te stellen, dan wordt geweigerd.
-- Een andere gekwalificeerde persoon dan gepland mag, met vastgelegde afwijking. Geen override.
-- Batches zonder Control Recipe (oude routes, tijdelijke dagplanninguitzondering C5) blijven ongewijzigd.
SET search_path = fabriek, public;

CREATE TABLE control_recipe_execution_link (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id uuid NOT NULL UNIQUE REFERENCES stapregistratie(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe_execution_link IS 'Welke Control Recipe-revisie gold bij welke stapregistratie (EBR-basis, D124/C1, M06).';

CREATE TABLE control_recipe_qualification_check (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id uuid NOT NULL REFERENCES stapregistratie(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    personnel_requirement_id uuid NOT NULL REFERENCES control_recipe_personnel_requirement(id),
    performer_id uuid NOT NULL REFERENCES gebruiker(id),
    action text NOT NULL CHECK (action IN ('start','complete')),
    action_at timestamptz NOT NULL,
    result text NOT NULL CHECK (result IN ('qualified','qualified_not_planned')),
    personnel_qualification_id uuid NOT NULL REFERENCES personnel_qualification(id),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (stapregistratie_id, personnel_requirement_id, action)
);
COMMENT ON TABLE control_recipe_qualification_check IS 'Kwalificatietoets per uitvoeringshandeling met gebruikte kwalificatie en afwijking van de geplande persoon (D124/C6).';

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['control_recipe_execution_link','control_recipe_qualification_check'] LOOP
        EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable()', t||'_immutable', t);
    END LOOP;
END $$;

-- Actuele revisie van de Control Recipe van een batch (laatste revisie).
CREATE FUNCTION control_recipe_current_revision(p_batch uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.id FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.batch_id=p_batch ORDER BY r.revision DESC LIMIT 1
$$;

-- Startvoorwaarden bovenop de vrijgave: koppeling nog geldig en geen geblokkeerd toegewezen middel.
CREATE FUNCTION control_recipe_start_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; f text[]:='{}';
BEGIN
    SELECT r.id INTO rev FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF rev IS NULL THEN RETURN ARRAY['control_recipe_missing']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_parameter cp
                 JOIN control_recipe_revision r ON r.id=cp.revision_id
                 JOIN recipe_parameter_binding b ON b.recipe_version_id=r.recipe_version_id AND b.parameter_id=cp.recipe_parameter_id
                 LEFT JOIN veld v ON v.id=b.veld_id
                WHERE cp.revision_id=rev AND (v.id IS NULL OR NOT v.actief OR (v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen) IS DISTINCT FROM
                      (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))) THEN
        f:=array_append(f,'binding_field_changed');
    END IF;
    IF 'equipment_blocked' = ANY (planning_resource_findings(p_job,true)) THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $$;

-- Onveranderlijke startbaseline: exacte kopie van de geldende vrijgavebaseline, persoonlijk vastgelegd.
CREATE FUNCTION control_recipe_start_baseline(p_job uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT r.* INTO src FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF src.id IS NULL THEN RAISE EXCEPTION 'Geen Control Recipe voor de actieve werkvrijgave' USING ERRCODE='55000'; END IF;
    IF p_actor IS NULL THEN RAISE EXCEPTION 'Startbaseline vereist een persoonlijke uitvoerder' USING ERRCODE='42501'; END IF;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by)
    VALUES (src.control_recipe_id,n,'start',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,l.target_value,l.lower_value,l.upper_value
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $$;

-- Kwalificatietoets en revisiekoppeling per uitvoeringshandeling (na de bestaande stapcontroles).
CREATE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (NEW.id,rev);
        act:='start'; at:=coalesce(NEW.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.operator_id;
    ELSIF OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id THEN
        act:='complete'; at:=NEW.afgerond_op;
        SELECT revision_id INTO rev FROM control_recipe_execution_link WHERE stapregistratie_id=NEW.id;
        IF rev IS NULL THEN RETURN NULL; END IF;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    ELSE
        RETURN NULL;
    END IF;
    FOR q IN SELECT p.* FROM control_recipe_personnel_requirement p WHERE p.revision_id=rev AND (p.element_code IS NULL OR EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=rev AND s.element_code=p.element_code AND s.processtap_id=NEW.processtap_id)) LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q.qualification_code USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q.qualification_code AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze handeling', q.qualification_description, q.qualification_code USING ERRCODE='42501';
        END IF;
        INSERT INTO control_recipe_qualification_check(stapregistratie_id,revision_id,personnel_requirement_id,performer_id,action,action_at,result,personnel_qualification_id)
        VALUES (NEW.id,rev,q.id,performer,act,at,
                CASE WHEN cardinality(q.planned_user_ids)>0 AND NOT performer=ANY(q.planned_user_ids) THEN 'qualified_not_planned' ELSE 'qualified' END,pq)
        ON CONFLICT (stapregistratie_id,personnel_requirement_id,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;
CREATE TRIGGER stapregistratie_control_recipe AFTER INSERT OR UPDATE OF afgerond_op ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION control_recipe_execution_guard();


-- Batchstart: startvoorwaarden en startbaseline.
CREATE OR REPLACE FUNCTION fabriek.batch_work_release_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij werkvrijgave en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe vrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkvrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) vrijgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Werkvrijgave van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        -- 0176: startvoorwaarden en onveranderlijke startbaseline (D124/C1); batches zonder Control Recipe ongewijzigd.
        IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN
            IF cardinality(control_recipe_start_findings(j.id))>0 THEN
                RAISE EXCEPTION 'Startvoorwaarden voor batch % niet voldaan: %', OLD.batchnummer, array_to_string(control_recipe_start_findings(j.id),', ') USING ERRCODE='55000';
            END IF;
            PERFORM control_recipe_start_baseline(j.id,actor);
        END IF;
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor vrijgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;

REVOKE ALL ON FUNCTION control_recipe_current_revision(uuid),control_recipe_start_findings(uuid),control_recipe_start_baseline(uuid,uuid),control_recipe_execution_guard() FROM PUBLIC;
