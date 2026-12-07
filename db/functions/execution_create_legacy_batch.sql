-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0178: oude operatorroute voor ongeplande batches gesloten (#120.5b, D98, D124/C4).
-- Nieuwe ongeplande batches worden server-side geweigerd, ook via oude API's, directe URL's,
-- verouderde clients en offline synchronisatie. Een batch die vóór de sluiting met hetzelfde
-- actie-ID is aangemaakt, wordt bij herhaalde synchronisatie herkend (geen dubbele verwerking).
-- Geweigerde wachtrij-invoer belandt via de API in het conflictproces (0177). Historische en
-- gestarte batches blijven ongewijzigd; plannerbatches uit de dagplanning tijdelijk (C5, #147).
CREATE OR REPLACE FUNCTION execution_create_legacy_batch(p_id uuid, p_number text, p_operator uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_existing batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'execution.batch.create',NULL,NULL,NULL)
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Geen bevoegdheid voor tijdelijke batchcreatie' USING ERRCODE='42501';
 END IF;
 IF p_id IS NOT NULL THEN
   SELECT * INTO v_existing FROM batch WHERE id=p_id;
   IF FOUND THEN
     IF v_existing.batchnummer IS DISTINCT FROM p_number OR v_existing.bron<>'operator'
        OR v_existing.aangemaakt_door IS DISTINCT FROM p_operator THEN
        RAISE EXCEPTION 'Dit id hoort bij een andere batch';
     END IF;
     RETURN v_existing.id;
   END IF;
 END IF;
 RAISE EXCEPTION 'Ongeplande batch aanmaken is gesloten (D98): start alleen vrijgegeven werk; vraag de ploegleider om werkvrijgave of spoedvrijgave'
   USING ERRCODE='55000';
END $function$;

REVOKE ALL ON FUNCTION execution_create_legacy_batch(uuid,text,uuid),execution_plan_legacy_batches(int,date,uuid,text),
 execution_batch_metadata_guard(),plan_batches(int,date,uuid,text,uuid) FROM PUBLIC;
