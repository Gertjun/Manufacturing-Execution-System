-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een volledig lot mag alleen zichtbaar zijn wanneer alle leden binnen de
-- leesbevoegdheid vallen. Lege lots vereisen onbegrensde leesbevoegdheid.
CREATE FUNCTION authorization_read_lot(p_user uuid,p_lot uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek,public AS $$
 SELECT EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
 AND CASE WHEN EXISTS (SELECT 1 FROM batch WHERE lot_id=p_lot)
 THEN NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=p_lot
                  AND NOT authorization_read_execution(p_user,b.product_id))
 ELSE authorization_read_execution(p_user,NULL) END
 AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id=p_lot
                  AND NOT authorization_read_execution(p_user,r.product_id))
$$;
