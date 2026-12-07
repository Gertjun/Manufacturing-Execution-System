-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0185: route volgens de Control Recipe en lotvorming uit een work request (#104/#105, D130).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §21.
--   L1: een batch met Control Recipe volgt de gekoppelde stappen van zijn geldende revisie in
--       procedurevolgorde (vast bij de vrijgave); een latere wijziging van de productroute raakt hem
--       niet. Facultatieve receptfasen mogen, maar houden de volgende stap niet tegen. Batches zonder
--       Control Recipe volgen de productroute zoals voorheen.
--   L2: lot = work request. Alleen in de lotstap, met verbinding: alle voltooide batches van het work
--       request, geen lopende job order meer; afwijking van de norm met reden en, als het recept
--       goedkeuring eist, door de ploegleider (execution.correct) met wachtwoord. Lot-Control Recipe
--       (samenstelling, norm, werkelijk aantal, revisies, lotroute) onveranderlijk.
--   L3: lotstappen volgen de productroute; de lot-Control Recipe legt vast welke golden.
-- Bestaande functies worden op precies benoemde plekken aangepast (controle op de oude tekst).

-- L1: route van een batch. Control Recipe: gekoppelde stappen van de geldende revisie, volgorde van de
-- procedureboom (positie per niveau). Zonder Control Recipe, of een Control Recipe zonder gekoppelde stap
-- (recept vrijgegeven vóór de koppelplicht van 0174): de productroute (alles verplicht).
-- SECURITY DEFINER: de werkvoorraad draait als de app; alleen deze leesfunctie ziet de Control Recipe-stappen.
CREATE FUNCTION batch_route(p_batch uuid) RETURNS TABLE(processtap_id uuid, plek integer, required boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    WITH RECURSIVE rev AS (
        SELECT v.id, v.recipe_version_id FROM control_recipe_revision v WHERE v.id=control_recipe_current_revision(p_batch)),
    tree AS (
        SELECT e.id,ARRAY[e.position] AS pad FROM recipe_procedural_element e JOIN rev ON e.recipe_version_id=rev.recipe_version_id
         WHERE e.parent_id IS NULL
        UNION ALL
        SELECT c.id,t.pad||c.position FROM tree t JOIN recipe_procedural_element c ON c.parent_id=t.id),
    cr AS (
        SELECT s.processtap_id,min(t.pad) AS pad,bool_or(s.required) AS required
          FROM control_recipe_step s JOIN rev ON s.revision_id=rev.id JOIN tree t ON t.id=s.procedural_element_id
         WHERE s.processtap_id IS NOT NULL GROUP BY s.processtap_id)
    SELECT cr.processtap_id,(row_number() OVER (ORDER BY cr.pad))::integer,cr.required FROM cr
    UNION ALL
    SELECT r.processtap_id,r.plek,true FROM batch b CROSS JOIN LATERAL route(b.product_id) r
     WHERE b.id=p_batch AND NOT EXISTS (SELECT 1 FROM cr)
$$;

REVOKE ALL ON FUNCTION batch_route(uuid),batch_has_control_recipe(uuid),batch_in_route(uuid,uuid),batch_route_vorige(uuid,uuid),batch_route_eerste(uuid),
    work_request_lot_preview(uuid),work_request_lot_candidates(),work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid),
    lot_control_recipe_read(text) FROM PUBLIC;
