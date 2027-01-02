-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Omrekening: alleen vast of lineair; geen terugval.
CREATE FUNCTION control_recipe_scale(p_value numeric,p_scaling text,p_planned numeric,p_reference numeric) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_value IS NULL THEN RETURN NULL; END IF;
    IF p_scaling='fixed' THEN RETURN p_value; END IF;
    IF p_scaling='linear' THEN
        IF p_planned IS NULL OR p_reference IS NULL OR p_reference<=0 OR p_planned<=0 THEN
            RAISE EXCEPTION 'Lineaire omrekening vereist positieve geplande en referentiehoeveelheid' USING ERRCODE='22023';
        END IF;
        RETURN round(p_value*p_planned/p_reference,6);
    END IF;
    RAISE EXCEPTION 'Rekenregel % wordt in deze fase niet ondersteund', coalesce(p_scaling,'onbekend') USING ERRCODE='0A000';
END $$;
