-- Migratie 0190: WP5.2b, bevries exacte staptoepassing bij nieuwe uitvoeringslink.
-- De tijdelijke vrijgavepoort 0188 blijft actief. Geen wijziging van historische feiten.
SET search_path = fabriek, public;

CREATE TABLE control_recipe_execution_step (
    execution_link_id uuid PRIMARY KEY REFERENCES control_recipe_execution_link(id),
    control_recipe_step_id uuid NOT NULL REFERENCES control_recipe_step(id),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe_execution_step IS
'Onveranderlijke exacte Control Recipe-stapsnapshot bij nieuwe batchuitvoering; historische links worden niet herschreven.';
CREATE INDEX control_recipe_execution_step_snapshot ON control_recipe_execution_step(control_recipe_step_id);

CREATE FUNCTION control_recipe_execution_step_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM control_recipe_execution_link l
        JOIN stapregistratie s ON s.id=l.stapregistratie_id
        JOIN control_recipe_revision r ON r.id=l.revision_id
        JOIN control_recipe c ON c.id=r.control_recipe_id
        JOIN control_recipe_step x ON x.id=NEW.control_recipe_step_id
        WHERE l.id=NEW.execution_link_id AND x.revision_id=l.revision_id
          AND x.processtap_id=s.processtap_id AND s.batch_id=c.batch_id AND s.lot_id IS NULL
    ) THEN
        RAISE EXCEPTION 'Staptoepassing past niet bij uitvoeringslink, revisie of batch' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER control_recipe_execution_step_guard BEFORE INSERT ON control_recipe_execution_step
FOR EACH ROW EXECUTE FUNCTION control_recipe_execution_step_guard();
CREATE TRIGGER control_recipe_execution_step_immutable BEFORE UPDATE OR DELETE ON control_recipe_execution_step
FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION control_recipe_execution_step_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE candidate uuid; candidates bigint; status text;
BEGIN
    SELECT o.control_recipe_step_id,o.candidate_count,o.resolution
      INTO STRICT candidate,candidates,status
      FROM control_recipe_execution_occurrence o WHERE o.stapregistratie_id=NEW.stapregistratie_id;
    IF status='resolved' AND candidates=1 THEN
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id)
        VALUES (NEW.id,candidate);
    ELSIF status='unresolved' AND candidates=0 AND NOT EXISTS (
        SELECT 1 FROM control_recipe_step_occurrence o WHERE o.revision_id=NEW.revision_id
    ) THEN
        -- Bestaande compatibiliteitsroute 0185: geen gekoppelde fasen in deze revisie.
        -- Geen fictieve momentopname aanmaken; ambiguïteit en scopefouten blijven geblokkeerd.
        RETURN NULL;
    ELSE
        RAISE EXCEPTION 'Geen eenduidige staptoepassing in vastgelegde Control Recipe-revisie (%)',status
            USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER control_recipe_execution_step_capture AFTER INSERT ON control_recipe_execution_link
FOR EACH ROW EXECUTE FUNCTION control_recipe_execution_step_capture();
REVOKE ALL ON control_recipe_execution_step FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'mes_app') THEN
        REVOKE ALL ON control_recipe_execution_step FROM mes_app;
    END IF;
END $$;
REVOKE ALL ON FUNCTION control_recipe_execution_step_guard(),control_recipe_execution_step_capture() FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_execution_step_guard(),control_recipe_execution_step_capture() FROM mes_app;
    END IF;
END $$;
