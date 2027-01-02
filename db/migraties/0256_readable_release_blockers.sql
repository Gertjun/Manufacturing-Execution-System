-- 0256 (W07-UX09, D153): vrijgaveblokkades noemen het onderdeel waar ze over gaan.
-- recipe_record_label geeft voor een record van een receptrevisie een leesbare naam
-- ("Materiaal LM1", "Receptfase PH1 — Mengen"); NULL als het record de revisie zelf is.
-- recipe_release_validation geeft die naam per blokkade mee als subject (alleen erbij, niets weg).
-- Beoordelingsdossier en MOC-dossier krijgen labels: per persoon de gebruikersnaam en per
-- receptrevisie "CODE revisie N", zodat de schermen geen interne ID's meer tonen.
SET search_path = fabriek, public;

CREATE FUNCTION recipe_record_label(p_version uuid,p_record uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT COALESCE(
  (SELECT CASE e.kind WHEN 'procedure' THEN 'Procedure ' WHEN 'unit_procedure' THEN 'Deelprocedure '
     WHEN 'operation' THEN 'Bewerking ' ELSE 'Receptfase ' END||e.code||' — '||e.name
     FROM recipe_procedural_element e WHERE e.id=p_record AND e.recipe_version_id=p_version),
  (SELECT 'Parameter '||p.code||' — '||p.name FROM recipe_parameter p WHERE p.id=p_record AND p.recipe_version_id=p_version),
  (SELECT CASE l.category WHEN 'target' THEN 'Doelwaarde' WHEN 'operating_tolerance' THEN 'Tolerantie'
     WHEN 'process_limit' THEN 'Procesgrens' WHEN 'specification_limit' THEN 'Specificatiegrens'
     ELSE 'Regelkaartgrens' END||' van parameter '||p.code
     FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
     WHERE l.id=p_record AND l.recipe_version_id=p_version),
  (SELECT 'Formule' FROM recipe_formula f WHERE f.id=p_record AND f.recipe_version_id=p_version),
  (SELECT 'Materiaal '||m.code FROM recipe_material_requirement m WHERE m.id=p_record AND m.recipe_version_id=p_version),
  (SELECT 'Middelenvereiste '||q.code||' ('||q.equipment_class_code||')' FROM recipe_equipment_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Personeelsvereiste '||q.code||' ('||q.qualification_code||')' FROM recipe_personnel_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Instructie '||i.code FROM recipe_instruction i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Koppeling '||e.code||' → '||b.processtap_code FROM recipe_step_binding b
     JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Veldkoppeling '||p.code||' → '||b.veld_code FROM recipe_parameter_binding b
     JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Uitvoeringskeuze '||o.code||' van parameter '||p.code FROM recipe_execution_option o
     JOIN recipe_parameter p ON p.id=o.parameter_id WHERE o.id=p_record AND o.recipe_version_id=p_version),
  (SELECT 'Schaalregel '||r.code FROM recipe_scaling_rule r WHERE r.id=p_record AND r.recipe_version_id=p_version),
  (SELECT 'Schaalinvoer '||i.code FROM recipe_scaling_input i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Afhankelijkheid '||a.code||' → '||b.code FROM recipe_dependency d
     JOIN recipe_procedural_element a ON a.id=d.predecessor_id JOIN recipe_procedural_element b ON b.id=d.successor_id
     WHERE d.id=p_record AND d.recipe_version_id=p_version),
  (SELECT 'Lotnorm' FROM recipe_lot_rule x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotvorming' FROM recipe_lot_formation x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotgrens van parameter '||p.code FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version),
  (SELECT 'Lotmateriaal '||m.code FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version))
$$;
REVOKE ALL ON FUNCTION recipe_record_label(uuid,uuid) FROM PUBLIC;

-- Leesbare namen voor personen en receptrevisies; alleen voor gebruik binnen de dossierfuncties
-- (die de toegang al controleren). Onbekende of lege ID's worden overgeslagen.
CREATE FUNCTION recipe_display_labels(p_users uuid[],p_versions uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT COALESCE((SELECT jsonb_object_agg(g.id,g.gebruikersnaam) FROM gebruiker g WHERE g.id=ANY(p_users)),'{}'::jsonb)
     || COALESCE((SELECT jsonb_object_agg(v.id,m.code||' revisie '||v.revision) FROM master_recipe_version v
          JOIN master_recipe m ON m.id=v.master_recipe_id WHERE v.id=ANY(p_versions)),'{}'::jsonb)
$$;
REVOKE ALL ON FUNCTION recipe_display_labels(uuid[],uuid[]) FROM PUBLIC;

CREATE OR REPLACE FUNCTION recipe_release_validation(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; actor uuid; n integer; state text; blockers jsonb;
BEGIN
 actor:=execution_transaction_actor();
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 IF product IS NULL THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgaveleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT change_no,lifecycle_status INTO n,state FROM master_recipe_version WHERE id=p_version FOR SHARE;
 -- Geen leestoegang tot niet-ingediende of opnieuw geopende concepten
 -- voor beoordelaars; auteurs behouden hun bestaande conceptrecht.
 IF authorization_permits(actor,'recipe.draft.manage',NULL,product,NULL) IS NOT TRUE AND
   (state='draft' OR recipe_review_read_permitted(actor,product) IS NOT TRUE OR
    NOT EXISTS (SELECT 1 FROM recipe_review_round WHERE recipe_version_id=p_version)) THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgaveleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT COALESCE(jsonb_agg(to_jsonb(b)||jsonb_build_object('subject',recipe_record_label(p_version,b.record_id))
   ORDER BY b.code,b.record_id),'[]'::jsonb) INTO blockers FROM recipe_release_blockers(p_version) b;
 RETURN jsonb_build_object('recipe_version_id',p_version,'change_no',n,'lifecycle_status',state,
 'content_valid',jsonb_array_length(blockers)=0,'blockers',blockers);
END $$;

REVOKE ALL ON FUNCTION recipe_release_validation(uuid) FROM PUBLIC;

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

CREATE OR REPLACE FUNCTION recipe_change_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,'lifecycle_status',v.lifecycle_status,
   'request',(SELECT to_jsonb(c) FROM recipe_change_request c WHERE c.recipe_version_id=v.id),
   'impacts',COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.area) FROM recipe_change_impact i WHERE i.recipe_version_id=v.id),'[]'::jsonb),
   'labels',recipe_display_labels(ARRAY(SELECT c.created_by FROM recipe_change_request c WHERE c.recipe_version_id=v.id),
     ARRAY(SELECT c.baseline_version_id FROM recipe_change_request c WHERE c.recipe_version_id=v.id)))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;
