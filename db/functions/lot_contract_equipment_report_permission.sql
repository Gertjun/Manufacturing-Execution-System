-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_equipment_report_permission(p_case uuid, p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE lot_ uuid;
BEGIN
    SELECT r.lot_id INTO lot_ FROM lot_contract_equipment_report x JOIN stapregistratie r ON r.id=x.registration_id WHERE x.case_id=p_case;
    IF lot_ IS NULL OR NOT EXISTS (SELECT 1 FROM lot_scope_products(lot_) b WHERE true) OR EXISTS (SELECT 1 FROM lot_scope_products(lot_) b WHERE true
               AND authorization_permits(p_actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om over dit gemelde middel te beslissen' USING ERRCODE='42501';
    END IF;
END $function$;

REVOKE ALL ON FUNCTION lot_contract_equipment_report_permission(uuid,uuid) FROM PUBLIC;
