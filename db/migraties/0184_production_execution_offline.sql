-- Migratie 0184: offline werkpakket, tijdstipregel bij synchronisatie en eigen zaken (#122, D129).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §20.
--   V1/V2: werkpakket per vrijgegeven of gestarte batch met Control Recipe binnen de scope van de
--          ingelogde persoon; offline geldig tot het vroegste van einde vrijgave, 12 uur na ophalen en
--          einde persoonlijke sessie.
--   V4:    vasthouden, middelblokkade en einde werkvrijgave tellen vanaf hun tijdstip: een offline
--          actie met een apparaattijd van daarvóór (binnen 12 uur) wordt verwerkt. Intrekking,
--          annulering en receptintrekking worden niet teruggedraaid: zo'n start wordt altijd een zaak.
--   V5:    de uitvoerder ziet zijn eigen geweigerde acties met reden en afhandeling.
SET search_path = fabriek, public;

-- Apparaattijd die voor de tijdstipregel telt: alleen binnen het offline venster van 12 uur.
CREATE FUNCTION execution_offline_moment() RETURNS timestamptz
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE m timestamptz:=apparaat_moment(); nu timestamptz:=clock_timestamp();
BEGIN
    IF m < nu - interval '12 hours' THEN RETURN nu; END IF;
    RETURN m;
END $$;

-- Receptwaarden van een veld in een bepaalde revisie (zoals control_recipe_field, zonder registratie).
CREATE FUNCTION control_recipe_revision_field(p_rev uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_parameter p
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE p.revision_id=p_rev AND p.veld_id=p_veld
$$;

-- Instructies van een stap in een revisie (receptfase en hogere niveaus), zoals control_recipe_step_instructions.
CREATE FUNCTION control_recipe_revision_instructions(p_rev uuid,p_stap uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',
           EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=v.id AND s.processtap_id=p_stap AND s.element_code=i->>'element_code'),
           (i->>'position')::integer,i->>'text',(i->>'confirmation_required')::boolean
      FROM control_recipe_revision v CROSS JOIN LATERAL jsonb_array_elements(v.instructions) i
     WHERE v.id=p_rev AND i->>'element_code'=ANY(control_recipe_step_scope(p_rev,p_stap))
$$;

-- V4: blokkade van een middel op een tijdstip (de status die toen gold).
CREATE FUNCTION control_recipe_step_blocked_at(p_rev uuid,p_stap uuid,p_at timestamptz) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT string_agg(DISTINCT e.equipment_code,', ') FROM control_recipe_step_equipment(p_rev,p_stap) e
     WHERE (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.equipment_id AND h.created_at<=p_at
             ORDER BY h.revision DESC LIMIT 1)='blocked'
$$;

-- V4 in de stapstart: vasthouden en middelblokkade tellen vanaf hun tijdstip (apparaattijd binnen 12 uur).
CREATE OR REPLACE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid; blocked text; moment timestamptz;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    -- 0181: gedeeld slot; een keuze, wijziging of vasthouden (exclusief slot) en de start van een stap kruisen elkaar niet.
    IF TG_OP='INSERT' THEN PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        -- Moment van de handeling op het apparaat (offline wachtrij), anders nu; ouder dan 12 uur telt als nu.
        moment:=CASE WHEN heeft_apparaat_moment() THEN execution_offline_moment() ELSE clock_timestamp() END;
        -- U3/V4: tijdens vasthouden start geen nieuwe stap; een offline start van daarvóór telt wel.
        IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=NEW.batch_id AND h.released_at IS NULL AND h.held_at<=moment) THEN
            RAISE EXCEPTION 'De batch wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven' USING ERRCODE='55000';
        END IF;
        -- U2/V4: geen middel dat op het moment van de start geblokkeerd was.
        blocked:=control_recipe_step_blocked_at(rev,NEW.processtap_id,moment);
        IF blocked IS NOT NULL THEN
            RAISE EXCEPTION 'Middel % is geblokkeerd; deze stap kan niet starten', blocked USING ERRCODE='55000';
        END IF;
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

-- V4 bij de batchstart: het einde van de werkvrijgave telt vanaf het moment van de (offline) start.
-- Intrekking en receptintrekking blijven op servertijd: die worden nooit teruggedraaid (D129).
CREATE OR REPLACE FUNCTION batch_work_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
        IF d.valid_until IS NOT NULL AND d.valid_until <= execution_offline_moment() THEN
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
END $$;

-- V4: startvoorwaarde middelblokkade op het moment van de (offline) batchstart; overige ongewijzigd (0176).
CREATE OR REPLACE FUNCTION control_recipe_start_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; f text[]:='{}'; moment timestamptz:=execution_offline_moment();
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
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=p_job AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id AND h.created_at<=moment
                      ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $$;

-- V1/V2: offline werkpakket voor de ingelogde persoon.
CREATE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch' GROUP BY w.nummer) x;
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',1,'issued_at',issued,'offline_valid_until',until_,
      'batches',coalesce((SELECT jsonb_agg(x ORDER BY x->>'batchnummer') FROM (
        SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,
            'product',(SELECT code FROM product WHERE id=b.product_id),'job_order_code',j.code,'job_status',j.status,
            'state',control_recipe_state(b.id),'ready_steps',coalesce(ready->b.batchnummer,'[]'::jsonb),
            'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL),
            'valid_until',least(until_,coalesce((job_order_active_dispatch(j.id)).valid_until,until_)),
            'control_recipe',jsonb_build_object('code',c.code,'revision',r.revision),
            'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('processtap_code',st.processtap_code,
                  'fields',coalesce((SELECT jsonb_agg(control_recipe_revision_field(r.id,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                          FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL AND p.veld_processtap_id=st.processtap_id),'[]'::jsonb),
                  'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                          'confirmation_required',i.confirmation_required) ORDER BY i.phase,i.element_code,i.pos)
                          FROM control_recipe_revision_instructions(r.id,st.processtap_id) i),'[]'::jsonb),
                  'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                          ORDER BY e.requirement_code,e.equipment_code) FROM control_recipe_step_equipment(r.id,st.processtap_id) e),'[]'::jsonb))
                  ORDER BY st.processtap_code)
                FROM (SELECT DISTINCT s.processtap_id,s.processtap_code FROM control_recipe_step s WHERE s.revision_id=r.id AND s.processtap_id IS NOT NULL) st),'[]'::jsonb)) AS x
          FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
          JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
         WHERE j.status IN ('dispatched','in_execution') AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

-- V5: eigen geweigerde acties (zaken) met reden en afhandeling; geen inhoud van anderen.
CREATE FUNCTION execution_input_case_mine() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'batchnummer',c.batchnummer,'stapcode',c.stapcode,
        'registered_at',c.registered_at,'received_at',c.received_at,'reason',c.reason,'status',c.status,'resolved_at',c.resolved_at,
        'resolution_note',c.resolution_note) ORDER BY c.received_at DESC,c.id)
      FROM execution_input_case c WHERE c.user_id=actor AND (c.status='open' OR c.received_at > clock_timestamp()-interval '14 days')),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION execution_offline_moment(),control_recipe_revision_field(uuid,uuid),control_recipe_revision_instructions(uuid,uuid),
    control_recipe_step_blocked_at(uuid,uuid,timestamptz),production_execution_package(),execution_input_case_mine() FROM PUBLIC;
