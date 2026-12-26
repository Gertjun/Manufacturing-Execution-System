-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen lezen: per veld van de gevraagde registraties het recept, de toelichtingen en een openstaande melding.
CREATE FUNCTION measurement_review(p_registrations uuid[]) RETURNS TABLE(registration_id uuid,field_id uuid,recipe_code text,recipe_revision integer,notes jsonb,correction jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT w.stapregistratie_id,w.veld_id,recipe.code,recipe.revision,
        coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'note',n.note,'written_by',g.gebruikersnaam,'written_at',n.written_at,'current',n.value_id=w.id) ORDER BY n.written_at,n.id)
           FROM measurement_note n JOIN waarde v ON v.id=n.value_id JOIN gebruiker g ON g.id=n.written_by
          WHERE v.stapregistratie_id=w.stapregistratie_id AND v.veld_id=w.veld_id),'[]'::jsonb),
        (SELECT jsonb_build_object('id',q.id,'setting',q.setting,'measured',q.measured,'reason',q.reason,'requested_by',g.gebruikersnaam,'requested_at',q.requested_at)
           FROM measurement_correction_request q JOIN gebruiker g ON g.id=q.requested_by
          WHERE q.registration_id=w.stapregistratie_id AND q.field_id=w.veld_id
            AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id) LIMIT 1)
      FROM waarde_actueel w LEFT JOIN LATERAL (
        SELECT m.code,v.revision FROM control_recipe_execution_link x JOIN control_recipe_revision c ON c.id=x.revision_id
          JOIN master_recipe_version v ON v.id=c.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id WHERE x.stapregistratie_id=w.stapregistratie_id
        UNION ALL
        SELECT m.code,v.revision FROM stapregistratie r JOIN lot_contract_snapshot s ON s.lot_id=r.lot_id
          JOIN master_recipe_version v ON v.id=s.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id WHERE r.id=w.stapregistratie_id
        LIMIT 1) recipe ON true
     WHERE w.stapregistratie_id=ANY(p_registrations)
$$;
