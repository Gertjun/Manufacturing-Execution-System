-- WP5.3: an existing Lot-Control Recipe is the route source after formation.
SET search_path=fabriek,public;

CREATE FUNCTION lot_execution_route(lot_id uuid)
RETURNS TABLE(processtap_id uuid, plek integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH frozen AS (
        SELECT s.id, item.position::integer
          FROM lot_control_recipe x
          CROSS JOIN LATERAL jsonb_array_elements_text(x.lot_route) WITH ORDINALITY AS item(code,position)
          LEFT JOIN processtap s ON s.code=item.code
         WHERE x.lot_id=lot_execution_route.lot_id
    )
    SELECT f.id,f.position FROM frozen f
     WHERE (SELECT count(*)=count(DISTINCT id) FROM frozen)
    UNION ALL
    SELECT r.processtap_id,r.plek
      FROM lot l CROSS JOIN LATERAL route(lot_product(l.id)) r
      JOIN processtap s ON s.id=r.processtap_id AND s.niveau='lot'
     WHERE l.id=lot_execution_route.lot_id AND NOT EXISTS (
         SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=l.id
     )
$$;

CREATE FUNCTION lot_execution_previous(lot_id uuid, step_id uuid)
RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH execution_route AS (SELECT * FROM lot_execution_route(lot_id))
    SELECT previous.processtap_id
      FROM execution_route previous CROSS JOIN execution_route current_step
     WHERE current_step.processtap_id=step_id AND previous.plek<current_step.plek
     ORDER BY previous.plek DESC LIMIT 1
$$;

CREATE FUNCTION lot_execution_last(lot_id uuid)
RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.processtap_id FROM lot_execution_route(lot_id) r ORDER BY r.plek DESC LIMIT 1
$$;

REVOKE ALL ON FUNCTION lot_execution_route(uuid),lot_execution_previous(uuid,uuid),lot_execution_last(uuid) FROM PUBLIC;

DO $lot_route$
DECLARE edit record; definition text; updated text;
BEGIN
    FOR edit IN SELECT * FROM (VALUES
        ('controleer_stapregistratie()', 'ELSE in_route(v_product, v_stap.id) END)',
            'ELSE EXISTS (SELECT 1 FROM lot_execution_route(NEW.lot_id) r WHERE r.processtap_id=v_stap.id) END)'),
        ('controleer_stapregistratie()', 'ELSE route_vorige(v_product, v_stap.id) END;',
            'ELSE lot_execution_previous(NEW.lot_id, v_stap.id) END;'),
        ('werkvoorraad(text)', 'route_vorige(lot_product(l.id), v_stap.id)',
            'lot_execution_previous(l.id, v_stap.id)'),
        ('werk_lotstatus_bij()', 'route_laatste(lot_product(NEW.lot_id), ''lot'')',
            'lot_execution_last(NEW.lot_id)'),
        ('beslis_keuring(uuid,text,text,uuid,text)', 'route_laatste(lot_product(v_reg.lot_id), ''lot'')',
            'lot_execution_last(v_reg.lot_id)'),
        ('maak_herbewerking(text,text,text,uuid,uuid)', 'NOT in_route(lot_product(v_lot.id), v_stap.id)',
            'NOT EXISTS (SELECT 1 FROM lot_execution_route(v_lot.id) r WHERE r.processtap_id=v_stap.id)')
    ) AS edits(signature,anchor,replacement) LOOP
        definition := pg_get_functiondef(('fabriek.'||edit.signature)::regprocedure);
        updated := replace(definition,edit.anchor,edit.replacement);
        IF updated=definition THEN RAISE EXCEPTION 'Frozen lot route: expected anchor missing in %', edit.signature; END IF;
        EXECUTE updated;
    END LOOP;
END $lot_route$;

DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        GRANT EXECUTE ON FUNCTION lot_execution_route(uuid),lot_execution_previous(uuid,uuid) TO mes_app;
    END IF;
END $$;
