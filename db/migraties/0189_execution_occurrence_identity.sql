-- Migratie 0189: WP5.2b, expliciete afgeleide identiteit per batchstaptoepassing.
-- Geen historische registratie wijzigen en geen herhaalde toepassing vrijgeven.
SET search_path = fabriek, public;

CREATE VIEW control_recipe_step_occurrence AS
SELECT c.id AS control_recipe_id, c.batch_id, r.id AS revision_id,
       s.id AS control_recipe_step_id, s.procedural_element_id AS occurrence_id,
       s.element_code, s.element_name, s.processtap_id, s.processtap_code
FROM control_recipe c
JOIN control_recipe_revision r ON r.control_recipe_id=c.id
JOIN control_recipe_step s ON s.revision_id=r.id
WHERE s.processtap_id IS NOT NULL;
COMMENT ON VIEW control_recipe_step_occurrence IS
'Batchtoepassing: identiteit (control_recipe_id, occurrence_id), exacte snapshot (revision_id, control_recipe_step_id).';

CREATE VIEW control_recipe_execution_occurrence AS
SELECT l.stapregistratie_id, l.revision_id, c.id AS control_recipe_id,
       c.batch_id, s.processtap_id, m.candidate_count,
       CASE WHEN s.batch_id IS DISTINCT FROM c.batch_id OR s.lot_id IS NOT NULL THEN 'scope_mismatch'
            WHEN m.candidate_count=0 THEN 'unresolved'
            WHEN m.candidate_count>1 THEN 'ambiguous'
            ELSE 'resolved' END AS resolution,
       CASE WHEN s.batch_id=c.batch_id AND s.lot_id IS NULL AND m.candidate_count=1
            THEN m.occurrence_id END AS occurrence_id,
       CASE WHEN s.batch_id=c.batch_id AND s.lot_id IS NULL AND m.candidate_count=1
            THEN m.control_recipe_step_id END AS control_recipe_step_id
FROM control_recipe_execution_link l
JOIN stapregistratie s ON s.id=l.stapregistratie_id
JOIN control_recipe_revision r ON r.id=l.revision_id
JOIN control_recipe c ON c.id=r.control_recipe_id
CROSS JOIN LATERAL (
    SELECT count(*) AS candidate_count,
           (array_agg(o.occurrence_id ORDER BY o.occurrence_id))[1] AS occurrence_id,
           (array_agg(o.control_recipe_step_id ORDER BY o.control_recipe_step_id))[1] AS control_recipe_step_id
    FROM control_recipe_step_occurrence o
    WHERE o.revision_id=l.revision_id AND o.processtap_id=s.processtap_id
) m;
COMMENT ON VIEW control_recipe_execution_occurrence IS
'Afgeleide historische koppeling uitsluitend bij unieke kandidaat in vastgelegde revisie; geen keuze bij ambiguiteit of scopeconflict.';
REVOKE ALL ON control_recipe_step_occurrence, control_recipe_execution_occurrence FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'mes_app') THEN
        REVOKE ALL ON control_recipe_step_occurrence, control_recipe_execution_occurrence FROM mes_app;
    END IF;
END $$;
