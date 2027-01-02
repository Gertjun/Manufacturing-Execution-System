-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_snapshot_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE contract jsonb:=NEW.evidence->'candidate'; sources jsonb; formation jsonb;
    parent lot_control_recipe%ROWTYPE; request work_request%ROWTYPE; binding recipe_step_binding%ROWTYPE;
    source_count integer; unique_batches integer; unique_jobs integer; actual_count integer;
    source_revisions jsonb; formed_revisions jsonb; direct boolean;
BEGIN
    IF NEW.evidence->>'status' IS DISTINCT FROM 'projected'
       OR NEW.evidence->'formation_authorized' IS DISTINCT FROM 'false'::jsonb
       OR NEW.evidence->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR jsonb_typeof(contract) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Onbewezen lotcontract' USING ERRCODE='23514';
    END IF;
    sources:=contract->'source_evidence';
    SELECT production_mode='direct_lot' INTO direct FROM work_request WHERE id=NEW.work_request_id;
    -- D199: een rechtstreeks lot heeft geen vorming; dat staat zowel in de werkopdracht als in het bevroren contract.
    IF direct IS DISTINCT FROM (contract->>'production_mode' IS NOT DISTINCT FROM 'direct_lot') OR direct IS DISTINCT FROM (NEW.formation_binding_id IS NULL) THEN
        RAISE EXCEPTION 'Productiewijze van het lotcontract wijkt af' USING ERRCODE='23514';
    END IF;
    formation:=contract->'formation';
    IF jsonb_typeof(sources->'jobs') IS DISTINCT FROM 'array'
       OR jsonb_typeof(formation) IS DISTINCT FROM (CASE WHEN direct THEN 'null' ELSE 'object' END)
       OR jsonb_typeof(contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'formation_limits') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'scale_rules') IS DISTINCT FROM 'array'
       OR contract->'procedure_evidence'->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Onvolledig lotcontract' USING ERRCODE='23514';
    END IF;
    IF ROW(contract->>'request_id',contract->>'original_release_id',contract->>'selected_release_id',
           contract->>'recipe_version_id',contract->>'review_round_id',
           formation->>'step_binding_id',(contract->>'measurement_cutoff')::timestamptz)
       IS DISTINCT FROM ROW(NEW.work_request_id::text,NEW.original_release_id::text,NEW.selected_release_id::text,
           NEW.recipe_version_id::text,NEW.review_round_id::text,
           NEW.formation_binding_id::text,NEW.measurement_cutoff) THEN
        RAISE EXCEPTION 'Lotcontractidentiteit wijkt af' USING ERRCODE='23514';
    END IF;
    SELECT * INTO parent FROM lot_control_recipe WHERE lot_id=NEW.lot_id;
    SELECT * INTO request FROM work_request WHERE id=NEW.work_request_id;
    SELECT * INTO binding FROM recipe_step_binding WHERE id=NEW.formation_binding_id AND recipe_version_id=NEW.recipe_version_id;
    IF parent.work_request_id IS DISTINCT FROM NEW.work_request_id
       OR request.lot_id IS DISTINCT FROM NEW.lot_id OR request.status IS DISTINCT FROM (CASE WHEN direct THEN 'lot_issued' ELSE 'lot_formed' END)
       OR request.norm_recipe_release_id IS DISTINCT FROM NEW.original_release_id
       OR sources->>'request_id' IS DISTINCT FROM NEW.work_request_id::text
       OR sources->>'original_release_id' IS DISTINCT FROM NEW.original_release_id::text
       OR (sources->>'request_change_no')::integer+(CASE WHEN direct THEN 0 ELSE 1 END) IS DISTINCT FROM request.change_no
       OR NEW.measurement_cutoff>parent.formed_at
       OR NEW.recorded_at<parent.formed_at OR NEW.recorded_at>clock_timestamp() THEN
        RAISE EXCEPTION 'Lotcontract hoort niet bij het gevormde work request' USING ERRCODE='23514';
    END IF;
    IF direct THEN
        IF NOT EXISTS (SELECT 1 FROM recipe_release r WHERE (r.id,r.recipe_version_id,r.round_id)=(NEW.selected_release_id,NEW.recipe_version_id,NEW.review_round_id))
           OR NOT recipe_is_direct_lot(NEW.recipe_version_id) OR parent.actual_batch_count<>0 OR sources->'jobs' IS DISTINCT FROM '[]'::jsonb
           OR EXISTS (SELECT 1 FROM batch WHERE lot_id=NEW.lot_id)
           OR NOT EXISTS (SELECT 1 FROM job_order j JOIN production_order o ON o.id=j.production_order_id JOIN lot l ON l.id=NEW.lot_id AND l.direct_product_id=o.product_id
                WHERE j.id::text=sources->'direct_job'->>'job_id' AND j.work_request_id=NEW.work_request_id AND j.lot_id=NEW.lot_id AND j.recipe_release_id=NEW.selected_release_id
                  AND j.planned_quantity=(sources->'direct_job'->>'planned_quantity')::numeric AND j.measurement_unit_id::text=sources->'direct_job'->>'measurement_unit_id'
                  AND contract->'formation_limits'=direct_lot_scales(NEW.recipe_version_id,j.planned_quantity)->'limits'
                  AND contract->'material_quantities'=direct_lot_scales(NEW.recipe_version_id,j.planned_quantity)->'quantities') THEN
            RAISE EXCEPTION 'Contract van een rechtstreeks lot wijkt af van de uitgifte' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_release r WHERE (r.id,r.recipe_version_id,r.round_id)
                   =(NEW.selected_release_id,NEW.recipe_version_id,NEW.review_round_id))
       OR NOT EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE (f.recipe_version_id,f.step_binding_id)
                      =(NEW.recipe_version_id,NEW.formation_binding_id))
       OR binding.execution_level IS DISTINCT FROM 'lot'
       OR formation->>'occurrence_id' IS DISTINCT FROM binding.procedural_element_id::text
       OR formation->>'step_id' IS DISTINCT FROM binding.processtap_id::text
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(contract->'lot_applications') x
                      WHERE x->>'source_step_id'=NEW.formation_binding_id::text
                        AND x->>'occurrence_id'=binding.procedural_element_id::text)
       OR NOT EXISTS (SELECT 1 FROM stapregistratie a WHERE a.id=NEW.formation_registration_id
                      AND a.lot_id=NEW.lot_id AND a.batch_id IS NULL
                      AND a.processtap_id=binding.processtap_id AND a.poging=1) THEN
        RAISE EXCEPTION 'Lotcontract heeft geen exacte vormingsregistratie' USING ERRCODE='23514';
    END IF;
    SELECT count(*),count(DISTINCT x->>'batch_id'),count(DISTINCT x->>'job_id'),
           jsonb_agg(jsonb_build_array(x->>'revision_id',x->>'revision_release_id') ORDER BY x->>'revision_id',x->>'revision_release_id')
      INTO source_count,unique_batches,unique_jobs,source_revisions
      FROM jsonb_array_elements(sources->'jobs') x;
    SELECT count(*) INTO actual_count FROM batch WHERE lot_id=NEW.lot_id;
    SELECT jsonb_agg(jsonb_build_array(x->>'control_recipe_revision_id',x->>'recipe_release_id')
                     ORDER BY x->>'control_recipe_revision_id',x->>'recipe_release_id')
      INTO formed_revisions FROM jsonb_array_elements(parent.composition) x;
    IF source_count IS DISTINCT FROM parent.actual_batch_count
       OR unique_batches<>source_count OR unique_jobs<>source_count OR actual_count<>source_count
       OR source_revisions IS DISTINCT FROM formed_revisions
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(sources->'jobs') x
           WHERE NOT EXISTS (
               SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
               JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
               JOIN control_recipe_revision r ON r.control_recipe_id=c.id AND r.id=(x->>'revision_id')::uuid
               WHERE j.id=(x->>'job_id')::uuid AND j.work_request_id=NEW.work_request_id
                 AND b.id=(x->>'batch_id')::uuid AND b.lot_id=NEW.lot_id
                 AND j.status='completed' AND j.recipe_release_id=r.recipe_release_id
                 AND r.recipe_release_id=(x->>'revision_release_id')::uuid
                 AND r.recipe_version_id=(x->>'recipe_version_id')::uuid
           )
       ) THEN
        RAISE EXCEPTION 'Lotcontract heeft afwijkende deelnemers of bronrevisies' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

REVOKE ALL ON FUNCTION lot_contract_snapshot_insert_guard() FROM PUBLIC;
