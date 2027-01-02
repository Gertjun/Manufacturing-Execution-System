-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION measurement_evidence_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Meldingen, besluiten en toelichtingen bij metingen blijven bewaard' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION measurement_evidence_immutable(),measurement_permits(uuid,text,uuid),measurement_quality_open(uuid),
    measurement_quality_replacement_guard(),measurement_conflict_open_guard(),inspection_release_guard(),
    measurement_note_add(uuid,uuid,text),measurement_correction_report(uuid,uuid,numeric,numeric,text,uuid),
    measurement_correction_decide(uuid,text,text,text),measurement_correction_withdraw(uuid),measurement_correction_belongs(uuid,uuid),measurement_review(uuid[]) FROM PUBLIC;
