-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Audit van conceptverwijderingen is toegestaan voor uitsluitend deze twee
-- tabellen. Het bestaande log_config blijft ongewijzigd voor andere domeinen.
CREATE FUNCTION recipe_procedure_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE old_data jsonb; new_data jsonb; actor uuid; label text;
BEGIN
 IF TG_OP<>'INSERT' THEN old_data:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN new_data:=to_jsonb(NEW); END IF;
 actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
 IF actor IS NOT NULL THEN
   SELECT gebruikersnaam INTO label FROM gebruiker WHERE id=actor;
 ELSE
   label:='[niet persoonlijk bewezen]';
 END IF;
 INSERT INTO config_log(tabel,record_id,actie,oud,nieuw,gewijzigd_door,actor_user_id,actor_origin)
 VALUES(TG_TABLE_NAME,(coalesce(new_data,old_data)->>'id')::uuid,TG_OP,old_data,new_data,label,
        actor,CASE WHEN actor IS NULL THEN 'unverified' ELSE 'personal' END);
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
