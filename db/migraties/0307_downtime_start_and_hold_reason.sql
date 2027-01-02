-- Uitvoering tijdens stilstand en meer uitleg op het invoerscherm (D203 en D204, 28 december 2026).
-- 1. Een stap start niet zolang er voor die stap een stilstand loopt. Invoer die later binnenkomt (offline pc, van papier) blijft
--    welkom: die start was er al (D18). Een stilstand van alleen een machine houdt de stap niet tegen.
-- 2. De reden van vasthouden is te lezen door wie de batch of het lot al mag zien.
-- 3. Per stap te zien wat er voor een latere dag is uitgegeven.
SET search_path=fabriek,public;

CREATE FUNCTION step_start_downtime_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_cause text; v_step text;
BEGIN
    IF NEW.nageleverd_door IS NOT NULL OR NEW.gestart_op < now()-interval '2 minutes' THEN RETURN NULL; END IF;
    SELECT o.naam, s.naam INTO v_cause, v_step
      FROM stilstand x JOIN stilstand_oorzaak o ON o.id=x.oorzaak_id JOIN processtap s ON s.id=x.processtap_id
     WHERE x.processtap_id=NEW.processtap_id AND x.equipment_id IS NULL AND x.eind_op IS NULL AND x.begin_op<=NEW.gestart_op;
    IF FOUND THEN
        RAISE EXCEPTION '% staat stil (%). Beëindig eerst de stilstand; daarna kan de stap starten.', v_step, v_cause USING ERRCODE='55000';
    END IF;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION step_start_downtime_guard() FROM PUBLIC;
CREATE TRIGGER step_start_downtime_guard AFTER INSERT ON stapregistratie FOR EACH ROW EXECUTE FUNCTION step_start_downtime_guard();

CREATE FUNCTION execution_hold_reason(p_number text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT h.reason FROM batch b JOIN batch_execution_hold h ON h.batch_id=b.id WHERE b.batchnummer=p_number AND h.released_at IS NULL
    UNION ALL
    SELECT h.reason FROM lot l JOIN lot_execution_hold h ON h.lot_id=l.id WHERE l.lotnummer=p_number AND h.released_at IS NULL
    LIMIT 1
$$;
COMMENT ON FUNCTION execution_hold_reason(text) IS 'D204: reden van vasthouden bij een batch of lot dat de lezer al mag zien; de API toetst het leesrecht.';
REVOKE ALL ON FUNCTION execution_hold_reason(text) FROM PUBLIC;

CREATE FUNCTION work_planned_later(p_step text) RETURNS TABLE(batch_number text, product_code text, product_name text, planned_day date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.batchnummer, p.code, p.naam, b.geplande_dag
      FROM processtap s JOIN batch b ON b.status='gepland' AND b.geplande_dag>current_date LEFT JOIN product p ON p.id=b.product_id
     WHERE s.code=p_step AND s.actief AND NOT s.is_lot_stap
       AND EXISTS (SELECT 1 FROM batch_execution_route(b.id) r WHERE r.processtap_id=s.id) AND batch_route_vorige(b.id,s.id) IS NULL
       AND work_release_startable(b.id) AND NOT batch_advanced(b.id)
     ORDER BY b.geplande_dag, b.batchnummer LIMIT 20
$$;
COMMENT ON FUNCTION work_planned_later(text) IS 'D204: uitgegeven werk voor een latere dag dat in deze stap begint; alleen om te tonen.';
REVOKE ALL ON FUNCTION work_planned_later(text) FROM PUBLIC;

