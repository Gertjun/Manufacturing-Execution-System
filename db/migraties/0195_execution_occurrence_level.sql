-- Migratie 0195: WP5.2b, expliciet uitvoeringsniveau per recepttoepassing.
-- Historisch onbekend blijft NULL; geen backfill of wijziging van vrijgavebewijs.
SET search_path = fabriek, public;

ALTER TABLE recipe_step_binding ADD COLUMN execution_level text
    CHECK (execution_level IN ('batch','lot'));
ALTER TABLE control_recipe_step ADD COLUMN execution_level text
    CHECK (execution_level IS NULL OR (execution_level IN ('batch','lot') AND processtap_id IS NOT NULL));
COMMENT ON COLUMN recipe_step_binding.execution_level IS
'Vastgelegd batch- of lotniveau van de recepttoepassing; NULL = historisch niet vastgelegd.';
COMMENT ON COLUMN control_recipe_step.execution_level IS
'Onveranderlijk niveau uit de receptbinding of bronbaseline; NULL = onbekend of niet gekoppeld.';

-- De bestaande persoonlijke API initialiseert nieuwe bindingen met het huidige
-- definitieniveau. Bij opnieuw koppelen aan een andere definitie wordt dit opnieuw
-- vastgelegd. Een ongewijzigde historische binding wordt niet stil aangevuld.
DO $wp5$
DECLARE r record; def text; nieuw text;
BEGIN
    FOR r IN SELECT * FROM (VALUES
      ('recipe_save_step_binding(uuid,integer,uuid,uuid,uuid)',
       'INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam)',
       'INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level)'),
      ('recipe_save_step_binding(uuid,integer,uuid,uuid,uuid)',
       'VALUES(p_version,p_procedural_element_id,p_processtap_id,''-'',''-'')',
       'VALUES(p_version,p_procedural_element_id,p_processtap_id,''-'',''-'',(SELECT niveau FROM processtap WHERE id=p_processtap_id))'),
      ('recipe_save_step_binding(uuid,integer,uuid,uuid,uuid)',
       'SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id',
       'SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id,execution_level=CASE WHEN processtap_id IS DISTINCT FROM p_processtap_id THEN (SELECT niveau FROM processtap WHERE id=p_processtap_id) ELSE execution_level END'),
      ('recipe_review_snapshot(uuid)',
       'jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_step_binding x',
       'jsonb_agg((CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-''execution_level'' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_step_binding x'),
      ('recipe_comparison_rows(uuid)',
       'to_jsonb(x)-ARRAY[''id'',''recipe_version_id'',''procedural_element_id'',''processtap_id'']) || jsonb_build_object(''element_code'',',
       '(CASE WHEN x.execution_level IS NULL THEN to_jsonb(x)-''execution_level'' ELSE to_jsonb(x) END)-ARRAY[''id'',''recipe_version_id'',''procedural_element_id'',''processtap_id'']) || jsonb_build_object(''element_code'','),
      ('recipe_execution_bindings_list(uuid)',
       '''processtap_naam'',b.processtap_naam) ORDER BY e.code',
       '''processtap_naam'',b.processtap_naam,''execution_level'',b.execution_level) ORDER BY e.code'),
      ('recipe_release_blockers(uuid)',
       '(s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam)',
       '((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level IS NOT NULL AND b.execution_level IS DISTINCT FROM s.niveau))'),
      ('control_recipe_derive(uuid,uuid,uuid)',
       'sb.processtap_id,sb.processtap_code,sb.processtap_naam',
       'sb.processtap_id,sb.processtap_code,sb.processtap_naam,sb.execution_level'),
      ('control_recipe_start_baseline(uuid,uuid)',
       'processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id',
       'processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id'),
      ('control_recipe_change_apply(uuid,uuid)',
       'processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id',
       'processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id'),
      ('control_recipe_start_findings(uuid)',
       'IF rev IS NULL THEN RETURN ARRAY[''control_recipe_missing'']; END IF;',
       'IF rev IS NULL THEN RETURN ARRAY[''control_recipe_missing'']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
               WHERE x.revision_id=rev AND x.execution_level IS NOT NULL AND x.execution_level IS DISTINCT FROM s.niveau) THEN
        f:=array_append(f,''binding_step_changed'');
    END IF;')
    ) v(fn,oud,nw) LOOP
        def:=pg_get_functiondef(('fabriek.'||r.fn)::regprocedure);
        nieuw:=replace(def,r.oud,r.nw);
        IF nieuw=def THEN RAISE EXCEPTION '0195: anker ontbreekt in %',r.fn; END IF;
        EXECUTE nieuw;
    END LOOP;
    FOR r IN SELECT unnest(ARRAY['control_recipe_derive(uuid,uuid,uuid)','control_recipe_start_baseline(uuid,uuid)','control_recipe_change_apply(uuid,uuid)']) AS fn LOOP
        def:=pg_get_functiondef(('fabriek.'||r.fn)::regprocedure);
        nieuw:=replace(def,
          'INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)',
          'INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)');
        IF nieuw=def THEN RAISE EXCEPTION '0195: kopieeranker ontbreekt in %',r.fn; END IF;
        EXECUTE nieuw;
    END LOOP;
END $wp5$;
