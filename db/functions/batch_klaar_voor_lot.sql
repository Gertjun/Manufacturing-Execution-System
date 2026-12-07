-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De oude lotgereedheid mag herhaalde definities niet groeperen tot een vrijgave.
-- De bestaande aan mes_app verleende leesfunctie behoudt dezelfde signature en resultaatvorm.
-- SECURITY DEFINER is beperkt tot deze bestaande boolean, met vast zoekpad; geen nieuwe grant.
-- Alleen de afgeschermde booleaanse controle voor de eigen batch wordt toegevoegd.
CREATE OR REPLACE FUNCTION batch_klaar_voor_lot(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND NOT EXISTS (
        SELECT 1 FROM batch_route(p_batch) r JOIN processtap s ON s.id=r.processtap_id AND s.niveau='batch'
         WHERE r.required AND NOT batch_stap_gedaan(p_batch,s.id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status='open')
$$;
