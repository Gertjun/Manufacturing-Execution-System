-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION notification_read_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN RETURN NEW; END IF;
 actor:=execution_transaction_actor();
 IF NEW.gebruiker_id IS DISTINCT FROM actor OR NOT EXISTS (
    SELECT 1 FROM melding m WHERE m.id=NEW.melding_id AND notification_permits(actor,m.voor_rollen,m.product_id)
      AND (m.aangemaakt_op>now()-interval '30 days' OR notification_task_open(actor,m.soort,m.bron_id,m.product_id))
 ) THEN RAISE EXCEPTION 'Geen persoonlijke MES-meldingsbevoegdheid' USING ERRCODE='42501'; END IF;
 NEW.gelezen_op:=clock_timestamp();
 RETURN NEW;
END $$;
