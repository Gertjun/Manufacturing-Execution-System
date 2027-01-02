-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_registration_parameters(p_registration uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE contract jsonb; target lot_contract_application%ROWTYPE; attempt lot_contract_attempt%ROWTYPE;
    snapshot lot_contract_snapshot%ROWTYPE; parameters jsonb;
BEGIN
    SELECT * INTO attempt FROM lot_contract_attempt WHERE registration_id=p_registration;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=attempt.application_id;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    IF snapshot.lot_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM stapregistratie r WHERE r.id=p_registration AND r.lot_id=target.lot_id
          AND r.batch_id IS NULL AND r.processtap_id::text=target.application->>'step_id'
          AND r.poging=attempt.attempt_no AND r.gestart_op>=snapshot.measurement_cutoff
    ) OR coalesce(p_registration=snapshot.formation_registration_id,false) IS DISTINCT FROM
          coalesce(target.recipe_binding_id=snapshot.formation_binding_id AND attempt.attempt_no=1,false) THEN
        RETURN NULL;
    END IF;
    contract:=snapshot.evidence->'candidate';
    IF target.recipe_occurrence_id::text IS DISTINCT FROM target.application->>'occurrence_id'
       OR target.recipe_binding_id::text IS DISTINCT FROM target.application->>'source_step_id'
       OR contract->>'selected_release_id' IS DISTINCT FROM snapshot.selected_release_id::text
       OR contract->>'recipe_version_id' IS DISTINCT FROM snapshot.recipe_version_id::text THEN
        RETURN NULL;
    END IF;
    parameters:=lot_contract_frozen_application_parameters(contract,target.position,target.application);
    IF parameters IS NULL THEN RETURN NULL; END IF;
    RETURN jsonb_build_object('lot_id',target.lot_id,'application_id',target.id,
        'registration_id',p_registration,'attempt_no',attempt.attempt_no,
        'selected_release_id',snapshot.selected_release_id,'parameters',parameters);
END $function$;

COMMENT ON FUNCTION lot_contract_registration_parameters(uuid) IS
'Internal frozen source parameters for an exact lot registration and attempt. NULL means unproven; empty parameters are explicit. No global field fallback or runtime authorization.';
