-- Migratie 0191: WP5.2b, parameters uitsluitend uit de vastgelegde staptoepassing.
-- Historische links zonder snapshot behouden hun bestaande gedrag; geen vrijgave van herhaling.
SET search_path = fabriek, public;

CREATE FUNCTION control_recipe_registration_parameters(p_reg uuid)
RETURNS SETOF control_recipe_parameter
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT p.*
    FROM control_recipe_execution_link l
    JOIN stapregistratie a ON a.id=l.stapregistratie_id
    JOIN control_recipe_parameter p ON p.revision_id=l.revision_id
    LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
    LEFT JOIN control_recipe_step s ON s.id=e.control_recipe_step_id
    WHERE l.stapregistratie_id=p_reg AND p.veld_id IS NOT NULL
      AND p.veld_processtap_id=a.processtap_id
      AND (e.execution_link_id IS NULL OR p.element_code=s.element_code)
$$;
REVOKE ALL ON FUNCTION control_recipe_registration_parameters(uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'mes_app') THEN
        REVOKE ALL ON FUNCTION control_recipe_registration_parameters(uuid) FROM mes_app;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION control_recipe_field(p_reg uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('revision_id',p.revision_id,'parameter_id',p.id,'parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_registration_parameters(p_reg) p
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE p.veld_id=p_veld
$$;

-- Houd ook de leesprojectie van het bestaande scherm gelijk aan de selectie bij registratie.
DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.control_recipe_registration(uuid)'::regprocedure);
    nieuw:=replace(def,
        'FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL
                  AND p.veld_processtap_id=(SELECT processtap_id FROM stapregistratie WHERE id=p_reg)',
        'FROM control_recipe_registration_parameters(p_reg) p');
    IF nieuw=def THEN RAISE EXCEPTION '0191: leesprojectieanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;
