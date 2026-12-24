-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_review_evidence_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Beoordelingsbewijs is onveranderlijk' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION recipe_review_evidence_immutable(),recipe_review_contributors(uuid),
 recipe_review_snapshot(uuid),recipe_prepare_review_round(uuid,integer,integer),recipe_review_decision_guard() FROM PUBLIC;
