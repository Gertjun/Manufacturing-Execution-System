-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0168: menusignaal en productkeuze werkplanning (#117.5).
-- Geen machtiging: iedere handeling toetst opnieuw de concrete scope.

-- Ook een gebiedsgebonden planner of supervisor ziet het onderdeel (de UI-projectie kent alleen
-- globale en productrechten). Zelfde opzet als resource_status_access (0153).
CREATE FUNCTION planning_access() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN EXISTS (SELECT 1 FROM product p WHERE p.actief AND planning_can_read(actor,NULL,p.id))
        OR EXISTS (SELECT 1 FROM resource_area_scope s CROSS JOIN product p WHERE p.actief AND planning_can_read(actor,s.hierarchy_id,p.id));
END $$;

REVOKE ALL ON FUNCTION planning_access(), planning_products() FROM PUBLIC;
