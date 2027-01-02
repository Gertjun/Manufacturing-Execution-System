-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Intern; nog geen app-grant. Eerst identiteitbevestiging en statusworkflow.
-- Lock beide versies in vaste volgorde voordat inhoud wordt gelezen.
CREATE FUNCTION recipe_prepare_review_round(p_version uuid,p_expected integer,p_baseline_expected integer) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE baseline uuid; state text; baseline_state text; n integer; b integer; actor uuid; plan jsonb; diff jsonb; people uuid[]; required text[]; target uuid; seq integer;
BEGIN
 SELECT baseline_version_id INTO baseline FROM recipe_change_request WHERE recipe_version_id=p_version;
 IF NOT FOUND THEN RAISE EXCEPTION 'MOC-dossier ontbreekt' USING ERRCODE='23514'; END IF;
 PERFORM 1 FROM master_recipe_version WHERE id=p_version OR id=baseline ORDER BY id FOR UPDATE;
 n:=recipe_lock_draft(p_version,p_expected);
 actor:=execution_transaction_actor();
 SELECT change_no,lifecycle_status INTO b,baseline_state FROM master_recipe_version WHERE id=baseline;
 IF b IS DISTINCT FROM p_baseline_expected THEN
   RAISE EXCEPTION 'MBR-referentie is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 -- Een revisie mag de beoordelingsmatrix niet omzeilen via een willekeurig
 -- concept als referentie. Alleen eerder vrijgegeven historie is geldig.
 IF baseline IS NOT NULL AND baseline_state NOT IN ('released','superseded') THEN
   RAISE EXCEPTION 'Beoordeling vereist eerder vrijgegeven referentierevisie' USING ERRCODE='23514';
 END IF;
 plan:=recipe_review_requirements(p_version);
 diff:=recipe_compare_change(p_version);
 people:=recipe_review_contributors(p_version);
 SELECT ARRAY(SELECT DISTINCT x FROM unnest(people||ARRAY[actor]) x ORDER BY x) INTO people;
 SELECT ARRAY(SELECT jsonb_array_elements_text(plan->'required_reviews')) INTO required;
 SELECT COALESCE(max(round_no),0)+1 INTO seq FROM recipe_review_round WHERE recipe_version_id=p_version;
 INSERT INTO recipe_review_round(recipe_version_id,round_no,change_no,baseline_version_id,baseline_change_no,matrix_version,snapshot,required_reviews,contributors,created_by)
 VALUES(p_version,seq,n,baseline,b,1,jsonb_build_object('current',recipe_review_snapshot(p_version),'baseline',recipe_review_snapshot(baseline),'comparison',diff,'requirements',plan),required,people,actor)
 RETURNING id INTO target;
 RETURN target;
END $$;
