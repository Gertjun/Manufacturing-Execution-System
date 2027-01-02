-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Exacte decimale tekst (zoals de overige receptinhoud op de HTTP-grens); leeg = geen waarde.
CREATE FUNCTION recipe_execution_option_number(p_values jsonb,p_key text) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_values->p_key IS NULL OR jsonb_typeof(p_values->p_key)='null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(p_values->p_key)<>'string' OR p_values->>p_key !~ '^[+-]?[0-9]{1,20}(\.[0-9]{1,6})?$' THEN
        RAISE EXCEPTION 'Ongeldige waarde voor %: gebruik een getal met hoogstens 6 decimalen', p_key USING ERRCODE='22023';
    END IF;
    RETURN (p_values->>p_key)::numeric;
END $$;
