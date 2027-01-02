-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0184: offline werkpakket, tijdstipregel bij synchronisatie en eigen zaken (#122, D129).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §20.
--   V1/V2: werkpakket per vrijgegeven of gestarte batch met Control Recipe binnen de scope van de
--          ingelogde persoon; offline geldig tot het vroegste van einde vrijgave, 12 uur na ophalen en
--          einde persoonlijke sessie.
--   V4:    vasthouden, middelblokkade en einde werkvrijgave tellen vanaf hun tijdstip: een offline
--          actie met een apparaattijd van daarvóór (binnen 12 uur) wordt verwerkt. Intrekking,
--          annulering en receptintrekking worden niet teruggedraaid: zo'n start wordt altijd een zaak.
--   V5:    de uitvoerder ziet zijn eigen geweigerde acties met reden en afhandeling.

-- Apparaattijd die voor de tijdstipregel telt: alleen binnen het offline venster van 12 uur.
CREATE FUNCTION execution_offline_moment() RETURNS timestamptz
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE m timestamptz:=apparaat_moment(); nu timestamptz:=clock_timestamp();
BEGIN
    IF m < nu - interval '12 hours' THEN RETURN nu; END IF;
    RETURN m;
END $$;

REVOKE ALL ON FUNCTION execution_offline_moment(),control_recipe_revision_field(uuid,uuid),control_recipe_revision_instructions(uuid,uuid),
    control_recipe_step_blocked_at(uuid,uuid,timestamptz),production_execution_package(),execution_input_case_mine() FROM PUBLIC;
