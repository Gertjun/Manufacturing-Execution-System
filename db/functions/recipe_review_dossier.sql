-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Exacte snapshot als TEXT: de JSONB-getallen mogen niet ongemerkt door
-- JavaScript Number worden afgerond. HTTP retourneert deze tekst expliciet.
CREATE OR REPLACE FUNCTION recipe_review_dossier(p_round uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; product uuid; r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; result jsonb;
BEGIN
 actor:=execution_transaction_actor();
 SELECT m.product_id INTO product FROM recipe_review_round rr JOIN master_recipe_version x ON x.id=rr.recipe_version_id
 JOIN master_recipe m ON m.id=x.master_recipe_id WHERE rr.id=p_round;
 IF recipe_review_read_permitted(actor,product) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-beoordelingsleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=p_round;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR SHARE;
 SELECT jsonb_build_object(
 'round', (to_jsonb(r)-'snapshot') || jsonb_build_object('snapshot_text',r.snapshot::text),
 'lifecycle_status',v.lifecycle_status,
 'is_current',v.lifecycle_status IN ('in_review','approved','released','withdrawn')
     AND v.change_no=r.change_no
     AND NOT EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no),
 'decisions',COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.decided_at,d.id) FROM recipe_review_decision d WHERE d.round_id=r.id),'[]'::jsonb),
 'release',(SELECT to_jsonb(z) FROM recipe_release z WHERE z.round_id=r.id),
 'withdrawal',(SELECT to_jsonb(w) FROM recipe_release z JOIN recipe_release_withdrawal w ON w.release_id=z.id WHERE z.round_id=r.id),
 'labels',recipe_display_labels(
     ARRAY[r.created_by]||r.contributors
       ||ARRAY(SELECT d.reviewer_id FROM recipe_review_decision d WHERE d.round_id=r.id)
       ||ARRAY(SELECT z.released_by FROM recipe_release z WHERE z.round_id=r.id)
       ||ARRAY(SELECT w.withdrawn_by FROM recipe_release z JOIN recipe_release_withdrawal w ON w.release_id=z.id WHERE z.round_id=r.id),
     ARRAY[r.recipe_version_id,r.baseline_version_id])
 ) INTO result;
 RETURN result;
END $$;
