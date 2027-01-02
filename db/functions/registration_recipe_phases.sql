-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 127: geschiedenis per receptfase. `poging` telt per processtap; komt dezelfde stap vaker in het recept voor, dan is dat iets
-- anders dan een nieuwe poging na herbewerking. attempt_no telt daarom binnen dezelfde receptfase. Zonder recept: geen regel.
-- De aanroepende route toetst het leesrecht op de batch of het lot.
CREATE FUNCTION registration_recipe_phases(p_registrations uuid[]) RETURNS TABLE(registration_id uuid,recipe_phase jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT x.id,x.occurrence||jsonb_build_object('attempt_no',coalesce(
             (SELECT t.attempt_no FROM lot_contract_attempt t WHERE t.registration_id=x.id),
             (SELECT count(*)::integer FROM control_recipe_registration_attempt a JOIN control_recipe_registration_attempt b
                 ON b.batch_id=a.batch_id AND b.procedural_element_id=a.procedural_element_id
               WHERE a.registration_id=x.id AND a.procedural_element_id IS NOT NULL AND b.poging<=a.poging
              HAVING count(*)>0)))
      FROM (SELECT r.id,control_recipe_registration(r.id)->'occurrence' AS occurrence
              FROM (SELECT DISTINCT unnest(p_registrations) AS id) r) x
     WHERE jsonb_typeof(x.occurrence)='object'
$$;

REVOKE ALL ON FUNCTION registration_recipe_phases(uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION registration_recipe_phases(uuid[]) IS 'Receptfase, voorkomen en poging binnen die fase per registratie (#160 H1, D175).';
