-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_append_version_with_unit(p_id uuid,p_expected_revision integer,p_name text,p_class uuid,p_unit_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; current_revision integer; symbol_value text;
BEGIN
 actor:=material_manage_actor();
 PERFORM 1 FROM material_definition WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalidentiteit' USING ERRCODE='23503'; END IF;
 SELECT max(revision) INTO current_revision FROM material_definition_version WHERE material_definition_id=p_id;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected_revision THEN
   RAISE EXCEPTION 'Materiaalrevisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 SELECT symbol INTO symbol_value FROM measurement_unit WHERE id=p_unit_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende cataloguseenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,measurement_unit_id,created_by)
 VALUES(p_id,current_revision+1,p_name,p_class,symbol_value,p_unit_id,actor) RETURNING id INTO target;
 RETURN target;
END $$;
