-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_actor(p_permission text,p_hierarchy uuid,p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,p_permission,
         CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele planningsbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;
