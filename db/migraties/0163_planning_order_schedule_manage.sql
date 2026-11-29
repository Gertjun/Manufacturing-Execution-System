-- Migratie 0163: rechten fase 5 en persoonlijk beheer productieorders en work schedules (#117.3, D121).
SET search_path = fabriek, public;

-- D121: werkvrijgave is een eigen bevoegdheid, los van receptvrijgave (recipe.release)
-- en kwaliteitsvrijgave. Shift Supervisor geeft standaard vrij en trekt in; Manufacturing
-- Manager trekt in. Planner en manager geven alleen vrij met de afzonderlijke rol
-- work_release_delegate. Geen automatische grants.
INSERT INTO authorization_role(code,domain) VALUES ('work_release_delegate','operations');
INSERT INTO authorization_permission(code,domain) VALUES
 ('planning.read','operations'),
 ('planning.order.manage','operations'),
 ('planning.schedule.manage','operations'),
 ('dispatch.release','operations'),
 ('dispatch.revoke','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('production_planner','planning.read'),('shift_supervisor','planning.read'),('manufacturing_manager','planning.read'),
 ('production_planner','planning.order.manage'),
 ('production_planner','planning.schedule.manage'),
 ('shift_supervisor','dispatch.release'),('work_release_delegate','dispatch.release'),
 ('shift_supervisor','dispatch.revoke'),('manufacturing_manager','dispatch.revoke');

-- Correctie op 0162: de uitgestelde historiecontrole draait bij commit, buiten de persoonlijke
-- functie en dus onder de beperkte applicatierol. Eigenaarrechten zijn nodig om de order te lezen;
-- de functie doet niets anders dan controleren.
ALTER FUNCTION production_order_history_required() SECURITY DEFINER;
ALTER FUNCTION work_schedule_history_required() SECURITY DEFINER;

-- Gebiedscode uitsluitend uit de expliciete scopemapping van het area boven het knooppunt (0136).
CREATE FUNCTION planning_area_code(p_hierarchy uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=p_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id WHERE a.level='area'
$$;

CREATE FUNCTION planning_actor(p_permission text,p_hierarchy uuid,p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,p_permission,
         CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele planningsbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

CREATE TRIGGER production_order_audit AFTER INSERT OR UPDATE ON production_order
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER work_schedule_audit AFTER INSERT OR UPDATE ON work_schedule
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- ---------------------------------------------------------------------
-- Productieorders: reguliere planningshandelingen, geen wachtwoord (D121).
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_order_create(p_product uuid,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target production_order%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM product WHERE id=p_product AND actief) THEN
        RAISE EXCEPTION 'Onbekend of uitgezet product' USING ERRCODE='23503';
    END IF;
    actor:=planning_actor('planning.order.manage',NULL,p_product);
    INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,external_reference,description,created_by)
    VALUES (p_product,p_quantity,p_unit,p_due,p_priority,nullif(btrim(p_external),''),coalesce(p_description,''),actor)
    RETURNING * INTO target;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

-- Gedeelde lock- en scopecontrole; actuele productscope van de order is leidend.
CREATE FUNCTION planning_order_lock(p_id uuid,p_expected integer) RETURNS production_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',NULL,o.product_id);
    IF o.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Productieorder is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN o;
END $$;

CREATE FUNCTION planning_order_update(p_id uuid,p_expected integer,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; result_no integer;
BEGIN
    o:=planning_order_lock(p_id,p_expected);
    UPDATE production_order SET requested_quantity=p_quantity,measurement_unit_id=p_unit,due_at=p_due,priority=p_priority,
        external_reference=nullif(btrim(p_external),''),description=coalesce(p_description,''),change_no=o.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE FUNCTION planning_order_transition(p_id uuid,p_expected integer,p_to text,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    IF p_to NOT IN ('released','closed','cancelled') THEN
        RAISE EXCEPTION 'Onbekende orderovergang' USING ERRCODE='22023';
    END IF;
    o:=planning_order_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF p_to='cancelled' AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514';
    END IF;
    UPDATE production_order SET status=p_to,change_no=o.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,o.status,p_to,actor,nullif(btrim(p_reason),''));
    RETURN result_no;
END $$;

CREATE FUNCTION planning_order_release(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'released',NULL)
$$;
CREATE FUNCTION planning_order_close(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'closed',p_reason)
$$;
CREATE FUNCTION planning_order_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'cancelled',p_reason)
$$;

-- ---------------------------------------------------------------------
-- Work schedules: gebiedsscope uit de expliciete scopemapping.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_schedule_create(p_hierarchy uuid,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; lvl text; target work_schedule%ROWTYPE;
BEGIN
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.schedule.manage',p_hierarchy,NULL);
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,description,created_by)
    VALUES (p_hierarchy,lvl,p_from,p_until,1,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',1,'change_no',0);
END $$;

CREATE FUNCTION planning_schedule_lock(p_id uuid,p_expected integer) RETURNS work_schedule
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE;
BEGIN
    SELECT * INTO s FROM work_schedule WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende work schedule' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.schedule.manage',s.hierarchy_id,NULL);
    IF s.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work schedule is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN s;
END $$;

CREATE FUNCTION planning_schedule_update(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    UPDATE work_schedule SET period_from=p_from,period_until=p_until,description=coalesce(p_description,''),change_no=s.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

-- Nieuwe conceptrevisie van een gepubliceerde schedule (zelfde gebied, expliciete voorganger).
CREATE FUNCTION planning_schedule_revise(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; target work_schedule%ROWTYPE;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,description,created_by)
    VALUES (s.hierarchy_id,s.hierarchy_level,p_from,p_until,s.revision+1,s.id,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',target.revision,'change_no',0);
END $$;

-- Publiceren: een voorganger wordt in dezelfde transactie vervangen (lockvolgorde voorganger, opvolger).
CREATE FUNCTION planning_schedule_publish(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE pred_id uuid; pred work_schedule%ROWTYPE; s work_schedule%ROWTYPE; actor uuid; result_no integer; pred_no integer;
BEGIN
    SELECT supersedes_id INTO pred_id FROM work_schedule WHERE id=p_id;
    IF pred_id IS NOT NULL THEN
        SELECT * INTO pred FROM work_schedule WHERE id=pred_id FOR UPDATE;
    END IF;
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF s.status<>'draft' THEN RAISE EXCEPTION 'Alleen een concept wordt gepubliceerd' USING ERRCODE='22023'; END IF;
    IF pred_id IS NOT NULL THEN
        UPDATE work_schedule SET status='superseded',change_no=pred.change_no+1 WHERE id=pred_id RETURNING change_no INTO pred_no;
        INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (pred_id,pred_no,'published','superseded',actor,'Vervangen door '||s.code);
    END IF;
    UPDATE work_schedule SET status='published',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (p_id,result_no,'draft','published',actor);
    RETURN result_no;
END $$;

CREATE FUNCTION planning_schedule_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE work_schedule SET status='cancelled',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,s.status,'cancelled',actor,p_reason);
    RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION planning_area_code(uuid),planning_actor(text,uuid,uuid),
    planning_order_create(uuid,numeric,uuid,timestamptz,integer,text,text),planning_order_lock(uuid,integer),
    planning_order_update(uuid,integer,numeric,uuid,timestamptz,integer,text,text),
    planning_order_transition(uuid,integer,text,text),planning_order_release(uuid,integer),
    planning_order_close(uuid,integer,text),planning_order_cancel(uuid,integer,text),
    planning_schedule_create(uuid,timestamptz,timestamptz,text),planning_schedule_lock(uuid,integer),
    planning_schedule_update(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_revise(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_publish(uuid,integer),planning_schedule_cancel(uuid,integer,text) FROM PUBLIC;
