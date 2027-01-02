-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_scaling_expression_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE token jsonb; op text; input_id uuid; depth integer:=0; v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND (NEW.id,NEW.recipe_version_id,NEW.rule_id) IS DISTINCT FROM (OLD.id,OLD.recipe_version_id,OLD.rule_id) THEN
   RAISE EXCEPTION 'Formule-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 IF jsonb_typeof(NEW.tokens) IS DISTINCT FROM 'array' THEN
   RAISE EXCEPTION 'Schaalformule vereist een tokenlijst' USING ERRCODE='23514';
 END IF;
 IF jsonb_array_length(NEW.tokens) NOT BETWEEN 1 AND 128 THEN
   RAISE EXCEPTION 'Schaalformule vereist 1 tot 128 tokens' USING ERRCODE='23514';
 END IF;
 FOR token IN SELECT value FROM jsonb_array_elements(NEW.tokens) LOOP
   IF jsonb_typeof(token) IS DISTINCT FROM 'object' THEN
     RAISE EXCEPTION 'Ongeldig schaalformuletoken' USING ERRCODE='23514';
   END IF;
   op:=token->>'op';
   IF op='input' AND jsonb_typeof(token->'id')='string' AND token= jsonb_build_object('op','input','id',token->>'id') THEN
     BEGIN
       input_id:=(token->>'id')::uuid;
     EXCEPTION WHEN invalid_text_representation THEN
       RAISE EXCEPTION 'Ongeldige schaalinvoer-ID' USING ERRCODE='23514';
     END;
     IF NOT EXISTS (SELECT 1 FROM recipe_scaling_input i WHERE i.id=input_id AND i.recipe_version_id=v AND i.rule_id=NEW.rule_id) THEN
       RAISE EXCEPTION 'Schaalformule vereist invoer uit dezelfde regel' USING ERRCODE='23514';
     END IF;
     depth:=depth+1;
   ELSIF op IN ('add','subtract','multiply','divide','power') AND token=jsonb_build_object('op',op) THEN
     IF depth<2 THEN RAISE EXCEPTION 'Onvoldoende operanden in schaalformule' USING ERRCODE='23514'; END IF;
     depth:=depth-1;
   ELSE
     RAISE EXCEPTION 'Onbekend of ongeldig schaalformuletoken' USING ERRCODE='23514';
   END IF;
 END LOOP;
 IF depth<>1 THEN RAISE EXCEPTION 'Schaalformule vereist precies één resultaat' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_scaling_expression_guard(),recipe_scaling_expression_dependency_guard(),
 recipe_save_scaling_expression(uuid,integer,uuid,jsonb),recipe_delete_scaling_expression(uuid,integer,uuid),
 recipe_scaling_list(uuid) FROM PUBLIC;
