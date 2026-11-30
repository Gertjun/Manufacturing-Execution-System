-- Migratie 0186: Batches plannen en lotvoorstellen maken geen nieuw werk meer (#147, D130/L4).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §21 (L4).
--   Nieuwe batches ontstaan alleen nog bij de werkvrijgave (0165/0175, eigen INSERT).
--   plan_batches en bewaar_lot_voorstel weigeren voortaan iedere aanroep die niet van de eigenaar van
--   het schema komt; ook een eigenaarsessie met SET ROLE (bijvoorbeeld mes_app) wordt geweigerd.
--   De applicatie draait nooit als eigenaar (D24); fixtures en tools/genereer_testdata.py wel.
--   Bestaande plannerbatches en lotvoorstellen blijven zichtbaar, verschuifbaar, startbaar,
--   afrondbaar en kunnen vervallen. Stappen plannen en capaciteit per stap blijven.
SET search_path = fabriek, public;

CREATE FUNCTION legacy_planning_retired_guard(p_wat text) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF session_user = (SELECT pg_get_userbyid(n.nspowner) FROM pg_namespace n WHERE n.nspname = 'fabriek')
       AND current_setting('role') IN ('none', session_user::text) THEN
        RETURN;
    END IF;
    IF p_wat = 'batches' THEN
        RAISE EXCEPTION 'Batches plannen maakt geen nieuwe batches meer (D130): een nieuwe batch ontstaat alleen bij de werkvrijgave (Productieorders en werkvrijgave)'
            USING ERRCODE = '55000';
    END IF;
    RAISE EXCEPTION 'Lotvoorstellen maken of wijzigen kan niet meer (D130): een lot ontstaat uit een work request in de lotstap; een open voorstel kun je nog gebruiken of laten vervallen'
        USING ERRCODE = '55000';
END $$;
COMMENT ON FUNCTION legacy_planning_retired_guard(text) IS 'D130/L4: weigert nieuwe plannerbatches en lotvoorstellen, behalve voor de schema-eigenaar zonder SET ROLE (fixtures, testdata).';

-- Gerichte aanpassing: de controle komt vóór alle andere controles; de oude tekst moet precies voorkomen.
DO $$
DECLARE r record; def text; nieuw text;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('plan_batches(integer,date,uuid,text,uuid)',
         'BEGIN
    IF p_aantal IS NULL OR p_aantal < 1 OR p_aantal > 50 THEN',
         'BEGIN
    PERFORM legacy_planning_retired_guard(''batches'');
    IF p_aantal IS NULL OR p_aantal < 1 OR p_aantal > 50 THEN'),
        ('bewaar_lot_voorstel(uuid,uuid[],text,uuid)',
         'BEGIN
    IF cardinality(p_batches) <> 4 OR',
         'BEGIN
    PERFORM legacy_planning_retired_guard(''lotvoorstel'');
    IF cardinality(p_batches) <> 4 OR')
    ) x(fn,oud,nw) LOOP
        def:=pg_get_functiondef(('fabriek.'||r.fn)::regprocedure);
        nieuw:=replace(def,r.oud,r.nw);
        IF nieuw=def THEN RAISE EXCEPTION '0186: tekst niet gevonden in %: %', r.fn, r.oud; END IF;
        EXECUTE nieuw;
    END LOOP;
END $$;

REVOKE ALL ON FUNCTION legacy_planning_retired_guard(text) FROM PUBLIC;
