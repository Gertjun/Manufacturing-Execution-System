-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_create_dimension(p_length smallint,p_mass smallint,p_time smallint,p_current smallint,p_temperature smallint,p_amount smallint,p_luminous smallint) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)
 VALUES(p_length,p_mass,p_time,p_current,p_temperature,p_amount,p_luminous) RETURNING id INTO target;
 RETURN target;
END $$;
