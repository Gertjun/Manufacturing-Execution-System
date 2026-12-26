-- D189 (D160/K8, bevindingen 81 en 83): lotnummers per product. De vorm is een instelling, geen vaste regel; het productnummer zit er niet in.
-- Het nummer hoort bij het lot vanaf het aanmaken in de planning. Bestaande lotnummers blijven geldig en worden nooit opnieuw gebruikt.
SET search_path=fabriek,public;

CREATE TABLE product_lot_numbering (
    product_id uuid PRIMARY KEY REFERENCES product(id),
    prefix text NOT NULL UNIQUE CHECK (prefix ~ '^[A-Z]([A-Z0-9-]{0,10}[A-Z-])?$' AND prefix !~ '^[BL]-'),
    digits integer NOT NULL CHECK (digits BETWEEN 3 AND 10),
    next_number bigint NOT NULL CHECK (next_number > 0),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0)
);
COMMENT ON TABLE product_lot_numbering IS 'D189: beginletters, aantal cijfers en teller van de lotnummers van een product. Zonder regel typt de operator het nummer zoals voorheen.';
CREATE TRIGGER product_lot_numbering_audit AFTER INSERT OR UPDATE ON product_lot_numbering FOR EACH ROW EXECUTE FUNCTION log_config();

-- Alle uitgegeven nummers, ook die van geannuleerde lots: een nummer komt nooit terug.
CREATE TABLE lot_number (
    number text PRIMARY KEY CHECK (number ~ '^[A-Z][A-Z0-9-]{2,29}$' AND number !~ '^B-'),
    product_id uuid NOT NULL REFERENCES product(id),
    work_request_id uuid NOT NULL UNIQUE REFERENCES work_request(id),
    issued_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(issued_at))
);
COMMENT ON TABLE lot_number IS 'D189: register van uitgegeven lotnummers, onveranderlijk.';
CREATE INDEX lot_number_product_idx ON lot_number(product_id);
CREATE TRIGGER lot_number_immutable BEFORE UPDATE OR DELETE ON lot_number FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

ALTER TABLE lot DROP CONSTRAINT lot_lotnummer_check;
ALTER TABLE lot ADD CONSTRAINT lot_lotnummer_check CHECK (lotnummer ~ '^[A-Z][A-Z0-9-]{2,29}$' AND lotnummer !~ '^B-');

-- Een lot krijgt het nummer dat voor zijn werkopdracht is uitgegeven, of een getypt nummer in de oude vorm.
CREATE FUNCTION lot_number_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE owner uuid;
BEGIN
    IF TG_OP='UPDATE' THEN
        IF NEW.lotnummer IS DISTINCT FROM OLD.lotnummer THEN RAISE EXCEPTION 'Een lotnummer wijzigt niet' USING ERRCODE='55000'; END IF;
        RETURN NEW;
    END IF;
    SELECT work_request_id INTO owner FROM lot_number WHERE number=NEW.lotnummer;
    IF FOUND THEN
        IF owner::text IS DISTINCT FROM current_setting('fabriek.lot_number_request',true) THEN
            RAISE EXCEPTION 'Lotnummer % hoort bij een ander lot', NEW.lotnummer USING ERRCODE='23505';
        END IF;
    ELSIF NEW.lotnummer !~ '^L-[0-9]{4}-[0-9]{4}$' THEN
        RAISE EXCEPTION 'Lotnummer % is niet uitgegeven', NEW.lotnummer USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_number_guard BEFORE INSERT OR UPDATE OF lotnummer ON lot FOR EACH ROW EXECUTE FUNCTION lot_number_guard();

-- Volgend nummer voor een lot. De regel van het product is het slot: gelijktijdige aanvragen krijgen opeenvolgende nummers.
CREATE FUNCTION lot_number_issue(p_request uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; rule product_lot_numbering%ROWTYPE; result text;
BEGIN
    SELECT o.product_id INTO product FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request;
    SELECT * INTO rule FROM product_lot_numbering WHERE product_id=product FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF length(rule.next_number::text)>rule.digits THEN
        RAISE EXCEPTION 'De lotnummers van dit product zijn op; pas de nummering aan bij Producten' USING ERRCODE='55000';
    END IF;
    result:=rule.prefix||lpad(rule.next_number::text,rule.digits,'0');
    IF EXISTS (SELECT 1 FROM lot_number WHERE number=result) OR EXISTS (SELECT 1 FROM lot WHERE lotnummer=result) THEN
        RAISE EXCEPTION 'Lotnummer % is al gebruikt; pas de nummering aan bij Producten', result USING ERRCODE='23505';
    END IF;
    INSERT INTO lot_number(number,product_id,work_request_id) VALUES (result,product,p_request);
    UPDATE product_lot_numbering SET next_number=next_number+1 WHERE product_id=product;
    RETURN result;
END $$;
CREATE FUNCTION work_request_lot_number() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM lot_number_issue(NEW.id);
    RETURN NULL;
END $$;
CREATE TRIGGER work_request_lot_number AFTER INSERT ON work_request FOR EACH ROW EXECUTE FUNCTION work_request_lot_number();

-- Het nummer waarmee een lot gevormd wordt; zet meteen de koppeling voor lot_number_guard.
CREATE FUNCTION lot_number_for(p_request uuid,p_typed text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE issued text;
BEGIN
    -- Slotvolgorde order, lot: zo kan een nummering die net wordt ingesteld dit lot niet tussendoor een nummer geven.
    PERFORM 1 FROM production_order WHERE id=(SELECT production_order_id FROM work_request WHERE id=p_request) FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=p_request FOR UPDATE;
    SELECT number INTO issued FROM lot_number WHERE work_request_id=p_request;
    IF issued IS NULL THEN RETURN p_typed; END IF;
    IF p_typed IS NOT NULL AND p_typed<>issued THEN
        RAISE EXCEPTION 'Dit lot heeft al lotnummer %; laad het scherm opnieuw', issued USING ERRCODE='22023';
    END IF;
    PERFORM set_config('fabriek.lot_number_request',p_request::text,true);
    RETURN issued;
END $$;

CREATE FUNCTION product_lot_numbering_list() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',n.product_id,'prefix',n.prefix,'digits',n.digits,'next_number',n.next_number,'change_no',n.change_no,
        'example',n.prefix||lpad(n.next_number::text,greatest(n.digits,length(n.next_number::text)),'0'))),'[]'::jsonb) FROM product_lot_numbering n
$$;

-- Instellen of wijzigen. Geldt voor nieuwe lots; open lots zonder nummer krijgen er bij de eerste keer meteen een.
CREATE FUNCTION product_lot_numbering_set(p_product uuid,p_expected integer,p_prefix text,p_digits integer,p_next bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prefix_ text:=upper(btrim(coalesce(p_prefix,''))); old product_lot_numbering%ROWTYPE; request uuid; assigned integer:=0;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'engineering.product.manage',NULL,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit product te beheren' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM product WHERE id=p_product;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend product' USING ERRCODE='23503'; END IF;
    IF prefix_ !~ '^[A-Z]([A-Z0-9-]{0,10}[A-Z-])?$' THEN
        RAISE EXCEPTION 'Beginletters: hoogstens 12 hoofdletters, cijfers of streepjes; begin met een letter en eindig niet op een cijfer' USING ERRCODE='22023';
    END IF;
    IF prefix_ ~ '^[BL]-' THEN RAISE EXCEPTION 'B- en L- zijn al in gebruik voor batchnummers en oude lotnummers' USING ERRCODE='22023'; END IF;
    IF p_digits IS NULL OR p_digits NOT BETWEEN 3 AND 10 OR p_next IS NULL OR p_next<1 OR length(p_next::text)>p_digits THEN
        RAISE EXCEPTION 'Kies 3 tot 10 cijfers en een volgend nummer dat daarin past' USING ERRCODE='22023';
    END IF;
    -- Eén wijziging tegelijk, ook als er nog geen regel is.
    PERFORM pg_advisory_xact_lock(84018,hashtext(p_product::text));
    SELECT * INTO old FROM product_lot_numbering WHERE product_id=p_product FOR UPDATE;
    IF coalesce(old.change_no,-1) IS DISTINCT FROM coalesce(p_expected,-1) THEN
        RAISE EXCEPTION 'De nummering is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM product_lot_numbering WHERE prefix=prefix_ AND product_id<>p_product) THEN
        RAISE EXCEPTION 'Een ander product gebruikt deze beginletters al' USING ERRCODE='23505';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_number n WHERE n.number ~ ('^'||prefix_||'[0-9]+$') AND substr(n.number,length(prefix_)+1)::numeric>=p_next) THEN
        RAISE EXCEPTION 'Vanaf dit nummer zijn al lotnummers uitgegeven; kies een hoger volgend nummer' USING ERRCODE='22023';
    END IF;
    INSERT INTO product_lot_numbering(product_id,prefix,digits,next_number) VALUES (p_product,prefix_,p_digits,p_next)
    ON CONFLICT (product_id) DO UPDATE SET prefix=EXCLUDED.prefix,digits=EXCLUDED.digits,next_number=EXCLUDED.next_number,change_no=product_lot_numbering.change_no+1;
    FOR request IN SELECT w.id FROM work_request w JOIN production_order o ON o.id=w.production_order_id
         WHERE o.product_id=p_product AND w.status='planned' AND NOT EXISTS (SELECT 1 FROM lot_number n WHERE n.work_request_id=w.id) ORDER BY w.created_at,w.code LOOP
        PERFORM 1 FROM work_request WHERE id=request AND status='planned' FOR UPDATE;
        CONTINUE WHEN NOT FOUND;
        PERFORM lot_number_issue(request); assigned:=assigned+1;
    END LOOP;
    RETURN (SELECT jsonb_build_object('product_id',product_id,'prefix',prefix,'digits',digits,'next_number',next_number,'change_no',change_no,'assigned',assigned)
              FROM product_lot_numbering WHERE product_id=p_product);
END $$;

CREATE OR REPLACE FUNCTION fabriek.work_request_form_lot(p_lot uuid, p_wr uuid, p_lotnummer text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registratie uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE actor uuid; w work_request%ROWTYPE; o production_order%ROWTYPE; pv jsonb; ids uuid[]; n integer; reason text:=nullif(btrim(p_reason),'');
    approval boolean; approver uuid; auth text; lotstap processtap%ROWTYPE; wn integer; vers uuid[]; batch_composition jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    -- D189: het nummer hoort al bij dit lot; een getypt nummer mag er niet van afwijken.
    p_lotnummer:=lot_number_for(p_wr,p_lotnummer);
    IF p_lot IS NULL OR p_wr IS NULL OR p_lotnummer IS NULL OR p_registratie IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, work request, lotnummer en registratie vereist' USING ERRCODE='22023';
    END IF;
    -- D148: een work request met lotactivering vormt via het bevroren lotcontract (zelfde aanvraag, D18).
    IF EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=p_wr) THEN
        RETURN execution_work_request_form_lot_contract(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie);
    END IF;
    SELECT * INTO w FROM work_request WHERE id=p_wr FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    -- Same lock order as work release, completion and rework: batch before job.
    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id)
       OR EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id) THEN
        RAISE EXCEPTION 'Bevroren lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id
                        JOIN stapregistratie r ON r.lot_id=l.id AND r.id=p_registratie AND r.poging=1
                        JOIN processtap s ON s.id=r.processtap_id AND s.is_lot_stap
                        WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot of een andere lotregistratie' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=w.id) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=w.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id)
        )
    ) THEN
        RAISE EXCEPTION 'Vrijgegeven lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    pv:=work_request_lot_preview(w.id);
    IF jsonb_array_length(pv->'blockers')>0 THEN
        RAISE EXCEPTION 'Lot kan nog niet worden gevormd: %', CASE pv->'blockers'->>0
            WHEN 'not_open' THEN 'het work request is al gevormd of geannuleerd'
            WHEN 'job_orders_open' THEN 'er lopen nog job orders; voltooi of annuleer ze eerst'
            WHEN 'no_completed_batch' THEN 'er is geen voltooide batch'
            ELSE 'een voltooide batch is nog niet klaar voor een lot' END USING ERRCODE='55000';
    END IF;
    SELECT array_agg(e.batch_id ORDER BY e.sequence_no),array_agg(DISTINCT e.recipe_version_id),
           jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,'control_recipe_code',e.control_code,
               'revision',e.revision,'master_recipe_version_id',e.recipe_version_id,'control_recipe_revision_id',e.revision_id,
               'recipe_release_id',e.recipe_release_id) ORDER BY e.sequence_no)
      INTO ids,vers,batch_composition
      FROM work_request_lot_batch_evidence(w.id) e WHERE e.ready;
    -- Gemengde revisies alleen als niet expliciet incompatibel (in elke richting).
    IF EXISTS (SELECT 1 FROM recipe_compatibility_rule c WHERE c.recipe_version_id=ANY(vers) AND c.other_recipe_version_id=ANY(vers)) THEN
        RAISE EXCEPTION 'Receptrevisies in dit lot zijn expliciet incompatibel' USING ERRCODE='23514';
    END IF;
    n:=cardinality(ids);
    approval:=(pv->>'approval_required')::boolean;
    IF n<>w.nominal_batch_count THEN
        IF reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 2000 THEN
            RAISE EXCEPTION 'Het lot heeft % batches in plaats van %; geef een reden', n, w.nominal_batch_count USING ERRCODE='22023';
        END IF;
        IF approval THEN
            IF authorization_permits(actor,'execution.correct',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
                RAISE EXCEPTION 'Het recept eist goedkeuring van een afwijkend aantal; laat de ploegleider het lot vormen' USING ERRCODE='42501';
            END IF;
            auth:=work_release_authenticate(actor,p_password);
            IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
            approver:=actor;
        END IF;
    ELSE
        reason:=NULL;
    END IF;
    SELECT * INTO lotstap FROM processtap WHERE is_lot_stap AND actief;
    INSERT INTO lot(id,lotnummer) VALUES (p_lot,p_lotnummer);
    UPDATE batch SET status='in_lot',lot_id=p_lot WHERE id=ANY(ids);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,deviation_reason,approval_required,approved_by,
        composition,lot_route,formed_by)
    VALUES (p_lot,w.id,w.nominal_batch_count,n,reason,approval,approver,
        batch_composition,
        coalesce((SELECT jsonb_agg(s.code ORDER BY r.plek) FROM route(o.product_id) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='lot'),'[]'::jsonb),
        actor);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request SET status='lot_formed',lot_id=p_lot,change_no=change_no+1 WHERE id=w.id RETURNING change_no INTO wn;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (w.id,wn,'planned','lot_formed',actor,reason);
    PERFORM set_config('fabriek.maak_lot','aan',true);
    INSERT INTO stapregistratie(id,processtap_id,lot_id,poging,pc_id,operator_id) VALUES (p_registratie,lotstap.id,p_lot,1,p_pc,p_operator);
    PERFORM set_config('fabriek.maak_lot','uit',true);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',n,'deviation',reason IS NOT NULL);
END $function$;

CREATE OR REPLACE FUNCTION work_request_lot_preview(p_wr uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH evidence AS MATERIALIZED (SELECT * FROM work_request_lot_batch_evidence(p_wr))
    SELECT jsonb_build_object('work_request_id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'product',p.code,
        'nominal_batch_count',w.nominal_batch_count,'status',w.status,
        'approval_required',coalesce(lr.deviation_approval_required,false),
        'batches',coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,
                    'job_status',e.job_status,'production_order_code',(SELECT x.code FROM job_order j JOIN production_order x ON x.id=j.production_order_id WHERE j.code=e.job_code),'batch_status',e.batch_status,'ready',e.ready) ORDER BY e.sequence_no) FROM evidence e),'[]'::jsonb),
        'blockers',to_jsonb(array_remove(ARRAY[
            CASE WHEN w.status<>'planned' THEN 'not_open' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status IN ('planned','dispatched','in_execution')) THEN 'job_orders_open' END,
            CASE WHEN NOT EXISTS (SELECT 1 FROM evidence e WHERE e.ready) THEN 'no_completed_batch' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed'
                               AND e.batch_status IS DISTINCT FROM 'afgekeurd' AND NOT e.ready) THEN 'batch_not_ready' END,
            -- D188: een lotcontract neemt alle batches van het lot mee; een afgekeurde batch moet er eerst uit.
            CASE WHEN EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id)
                  AND EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed' AND e.batch_status='afgekeurd') THEN 'rejected_batch' END
        ],NULL)))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN product p ON p.id=o.product_id
      LEFT JOIN recipe_release rr ON rr.id=w.norm_recipe_release_id
      LEFT JOIN recipe_lot_rule lr ON lr.recipe_version_id=rr.recipe_version_id
     WHERE w.id=p_wr
$$;

CREATE OR REPLACE FUNCTION planning_overview(p_include_closed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            -- D188: batches van deze order die (nog) geen lot hebben of in een lot van een andere order zitten.
            'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code)
                FROM job_order j LEFT JOIN work_request w ON w.id=j.work_request_id
               WHERE j.production_order_id=o.id AND w.production_order_id IS DISTINCT FROM o.id
                 AND planning_can_read(actor,j.hierarchy_id,o.product_id)),'[]'),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released') OR EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
                 WHERE j.production_order_id=o.id AND j.work_request_id IS NULL AND j.status='completed' AND b.lot_id IS NULL AND b.status<>'afgekeurd'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id))
                OR EXISTS (SELECT 1 FROM job_order j WHERE j.production_order_id=o.id AND planning_can_read(actor,j.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $$;

CREATE OR REPLACE FUNCTION planning_job_json(p_job uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'batch_status',b.status,'work_request_id',j.work_request_id,'work_request_code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'work_request_status',w.status,
        'production_order_id',j.production_order_id,'production_order_code',o.code,'hierarchy_id',j.hierarchy_id,'hierarchy_code',h.code,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id),
        -- D186: later gepland, uitgegeven en nog niet gestart: naar voren te halen; en het laatste besluit daarover.
        'can_advance',j.status='dispatched' AND b.status='gepland' AND b.geplande_dag>current_date,
        'advance',(SELECT jsonb_build_object('advanced_at',a.advanced_at,'advanced_by_name',ga.gebruikersnaam,'reason',a.reason,'valid_until',a.valid_until,'shift_name',a.shift_name)
                    FROM job_order_advance a JOIN gebruiker ga ON ga.id=a.advanced_by WHERE a.dispatch_id=(job_order_active_dispatch(j.id)).id
                   ORDER BY a.advanced_at DESC LIMIT 1))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
      JOIN production_order o ON o.id=j.production_order_id JOIN equipment_hierarchy h ON h.id=j.hierarchy_id
      LEFT JOIN work_request w ON w.id=j.work_request_id
     WHERE j.id=p_job
$$;

CREATE OR REPLACE FUNCTION planning_job_lot_options(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    RETURN jsonb_build_object('current_work_request_id',j.work_request_id,
        'lots',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'production_order_code',o.code,'hierarchy_code',h.code,
                'nominal_batch_count',w.nominal_batch_count,
                'batch_count',(SELECT count(*) FROM job_order x WHERE x.work_request_id=w.id AND x.status<>'cancelled')) ORDER BY w.code)
            FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
           WHERE w.status='planned' AND o.product_id=product AND w.id IS DISTINCT FROM j.work_request_id
             AND job_order_lot_permits(actor,p_job,w.id)),'[]'::jsonb));
END $$;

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

REVOKE ALL ON TABLE product_lot_numbering,lot_number FROM PUBLIC;
REVOKE ALL ON FUNCTION lot_number_guard(),lot_number_issue(uuid),work_request_lot_number(),lot_number_for(uuid,text),product_lot_numbering_list(),
    product_lot_numbering_set(uuid,integer,text,integer,bigint) FROM PUBLIC;
