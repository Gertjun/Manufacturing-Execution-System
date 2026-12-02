-- 0202: uitsluitend aantoonbare receptfase uit de onveranderlijke uitvoeringssnapshot.
-- Wijzig de actuele functiedefinitie, behoud de selecties uit 0191 en 0193.
SET search_path = fabriek, public;
DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.control_recipe_registration(uuid)'::regprocedure);
    IF position('control_recipe_registration_equipment(p_reg)' IN def)=0 THEN
        RAISE EXCEPTION '0202: exacte middelenprojectie ontbreekt';
    END IF;
    nieuw:=replace(def,
        $anchor$'current_revision',(SELECT$anchor$,
        $replacement$'occurrence',(SELECT jsonb_build_object('element_code',cs.element_code,'element_name',cs.element_name)
            FROM control_recipe_execution_step es JOIN control_recipe_step cs ON cs.id=es.control_recipe_step_id
            WHERE es.execution_link_id=l.id AND cs.revision_id=r.id),
        'current_revision',(SELECT$replacement$);
    IF nieuw=def THEN RAISE EXCEPTION '0202: projectieanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;
