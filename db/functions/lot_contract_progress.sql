-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voortgang per lottoepassing, in receptvolgorde.
CREATE FUNCTION lot_contract_progress(p_lot uuid)
RETURNS TABLE(application_id uuid,"position" integer,step_id uuid,occurrence_id uuid,repeat_no integer,repeat_count integer,
    last_registration_id uuid,attempt_no integer,state text,completed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE app record; r stapregistratie%ROWTYPE; previous_done timestamptz:=NULL; chain boolean:=true; att integer;
BEGIN
    FOR app IN SELECT a.id,a.position,(a.application->>'step_id')::uuid AS step,a.recipe_occurrence_id,
            row_number() OVER (PARTITION BY a.application->>'step_id' ORDER BY a.position)::integer AS rn,
            count(*) OVER (PARTITION BY a.application->>'step_id')::integer AS rc
          FROM lot_contract_application a WHERE a.lot_id=p_lot ORDER BY a.position LOOP
        r:=NULL; att:=NULL;
        SELECT s.*,x.attempt_no INTO r FROM lot_contract_attempt x JOIN stapregistratie s ON s.id=x.registration_id
         WHERE x.application_id=app.id ORDER BY x.attempt_no DESC LIMIT 1;
        SELECT x.attempt_no INTO att FROM lot_contract_attempt x WHERE x.registration_id=r.id;
        application_id:=app.id; "position":=app.position; step_id:=app.step; occurrence_id:=app.recipe_occurrence_id;
        repeat_no:=app.rn; repeat_count:=app.rc; last_registration_id:=r.id; attempt_no:=att; completed_at:=NULL;
        IF r.id IS NULL OR r.status='afgebroken' THEN state:='todo';
        ELSIF r.status='open' THEN state:='open';
        ELSIF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id=r.id AND k.status<>'vrijgegeven') THEN state:='quality';
        ELSIF chain AND (previous_done IS NULL OR r.gestart_op>=previous_done) THEN state:='done'; completed_at:=r.afgerond_op;
        ELSE state:='todo';
        END IF;
        -- Een latere toepassing telt pas als gedaan als ze na de vorige is gestart (herbewerking maakt latere ongeldig).
        IF state='done' THEN previous_done:=r.afgerond_op; ELSE chain:=false; END IF;
        RETURN NEXT;
    END LOOP;
END $$;

COMMENT ON FUNCTION lot_contract_progress(uuid) IS
'D151: progress per frozen lot application in recipe order (todo, open, quality, done); a later application is only done when started after the previous one completed.';
REVOKE ALL ON FUNCTION lot_contract_progress(uuid),lot_registration_is_last(uuid) FROM PUBLIC;
