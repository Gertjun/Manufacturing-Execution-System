-- Migratie 0198: smalle persoonlijke startinterface voor de API.
-- Geen vrijgave van herhaalde toepassingen; bestaande route blijft compatibel.
SET search_path = fabriek, public;

CREATE FUNCTION execution_occurrence_start(p_code text,p_batch uuid,p_revision uuid,p_step uuid,
    p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Verifieer de aangeleverde processtapcode; de interne functie controleert
    -- vervolgens persoonlijke autorisatie, batchscope en actuele revisie.
    IF NOT EXISTS (SELECT 1 FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
                   WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code) THEN
        RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514';
    END IF;
    RETURN control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);
END $$;
REVOKE ALL ON FUNCTION execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        GRANT EXECUTE ON FUNCTION execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid) TO mes_app;
    END IF;
END $$;
