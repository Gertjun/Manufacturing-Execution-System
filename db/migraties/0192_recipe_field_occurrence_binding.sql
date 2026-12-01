-- Migratie 0192: WP5.2b, veldbinding per receptfase.
-- Behoud lifecycle, bestaande auditmomentopnamen en vrijgavepoort 0188.
SET search_path = fabriek, public;

ALTER TABLE recipe_parameter_binding DROP CONSTRAINT recipe_parameter_binding_recipe_version_id_veld_id_key;
CREATE INDEX recipe_parameter_binding_field_lookup ON recipe_parameter_binding(recipe_version_id,veld_id);

CREATE FUNCTION recipe_parameter_binding_occurrence_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE phase_id uuid;
BEGIN
    -- Serialiseer alle conceptmutaties van dezelfde versie zoals de lifecycleguard.
    PERFORM 1 FROM master_recipe_version WHERE id=NEW.recipe_version_id FOR UPDATE;
    SELECT procedural_element_id INTO STRICT phase_id FROM recipe_parameter
      WHERE recipe_version_id=NEW.recipe_version_id AND id=NEW.parameter_id;
    IF EXISTS (
        SELECT 1 FROM recipe_parameter_binding b
        JOIN recipe_parameter p ON p.id=b.parameter_id AND p.recipe_version_id=b.recipe_version_id
        WHERE b.recipe_version_id=NEW.recipe_version_id AND b.veld_id=NEW.veld_id
          AND p.procedural_element_id=phase_id AND b.id<>NEW.id
    ) THEN
        RAISE EXCEPTION 'Invoerveld is al gekoppeld binnen deze receptfase' USING ERRCODE='23505';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER recipe_parameter_binding_occurrence_guard
BEFORE INSERT OR UPDATE ON recipe_parameter_binding
FOR EACH ROW EXECUTE FUNCTION recipe_parameter_binding_occurrence_guard();

CREATE FUNCTION recipe_parameter_bound_phase_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.procedural_element_id IS DISTINCT FROM OLD.procedural_element_id THEN
        PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
        IF EXISTS (SELECT 1 FROM recipe_parameter_binding b
                   WHERE b.recipe_version_id=OLD.recipe_version_id AND b.parameter_id=OLD.id) THEN
            RAISE EXCEPTION 'Verwijder eerst de veldkoppeling voordat de receptfase verandert' USING ERRCODE='23514';
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER recipe_parameter_bound_phase_guard BEFORE UPDATE ON recipe_parameter
FOR EACH ROW EXECUTE FUNCTION recipe_parameter_bound_phase_guard();
REVOKE ALL ON FUNCTION recipe_parameter_binding_occurrence_guard(),recipe_parameter_bound_phase_guard() FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'mes_app') THEN
        REVOKE ALL ON FUNCTION recipe_parameter_binding_occurrence_guard(),recipe_parameter_bound_phase_guard() FROM mes_app;
    END IF;
END $$;
