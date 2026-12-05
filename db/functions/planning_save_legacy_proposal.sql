-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen de bestaande gecontroleerde opslagfunctie mag voorstelleden wijzigen.
-- Geen nieuw lotmodel: de bestaande PoC-regels blijven voorlopig gelden.
CREATE FUNCTION planning_save_legacy_proposal(p_id uuid,p_batches uuid[],p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'planning.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 -- Serialiseer tijdelijke voorstelwijzigingen en vergrendel bestaande voorstellen.
 PERFORM pg_advisory_xact_lock(84001);
 IF p_id IS NOT NULL THEN
   PERFORM 1 FROM lot_voorstel WHERE id=p_id FOR UPDATE;
 END IF;
 PERFORM 1 FROM batch WHERE id=ANY(p_batches) ORDER BY id FOR UPDATE;
 RETURN bewaar_lot_voorstel(p_id,p_batches,p_note,actor);
END $$;

REVOKE ALL ON FUNCTION planning_save_legacy_proposal(uuid,uuid[],text),planning_cancel_legacy_proposal(int) FROM PUBLIC;
