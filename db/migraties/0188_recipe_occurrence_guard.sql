-- Migratie 0188: WP5.2a, voorkom stille samenvoeging van recepttoepassingen.
-- Tijdelijke veiligheidsgrens totdat de uitvoeringsketen toepassings-ID's ondersteunt.
SET search_path = fabriek, public;

DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.recipe_release_blockers(uuid)'::regprocedure);
    nieuw:=replace(def,' SELECT ''binding_step_not_in_route''',
        ' SELECT ''binding_step_repeated_unsupported'',b.id,''Processtap ''||b.processtap_code||'' komt meerdere keren voor; afzonderlijke staptoepassingen zijn nog niet uitvoerbaar''
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.id<>b.id)
 UNION ALL
 SELECT ''binding_step_not_in_route''');
    IF nieuw=def THEN RAISE EXCEPTION '0188: vrijgaveanker ontbreekt'; END IF;
    EXECUTE nieuw;

    def:=pg_get_functiondef('fabriek.control_recipe_blockers(uuid)'::regprocedure);
    nieuw:=replace(def,'''unbound_required_phase'',''unbound_required_parameter'',''binding_step_not_in_route''',
        '''unbound_required_phase'',''unbound_required_parameter'',''binding_step_repeated_unsupported'',''binding_step_not_in_route''');
    IF nieuw=def THEN RAISE EXCEPTION '0188: werkvrijgaveanker ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;
