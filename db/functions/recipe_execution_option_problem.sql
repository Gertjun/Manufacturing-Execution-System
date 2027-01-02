-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Toets van een keuze tegen de parameter en zijn grenzen; NULL = in orde. Ook gebruikt door de vrijgaveblokkade.
CREATE FUNCTION recipe_execution_option_problem(p_version uuid,p_parameter uuid,p_target numeric,p_tol_lo numeric,p_tol_hi numeric,
    p_proc_lo numeric,p_proc_hi numeric) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE p recipe_parameter%ROWTYPE; l recipe_parameter_limit%ROWTYPE; s recipe_parameter_limit%ROWTYPE; r record; n integer:=0;
BEGIN
    SELECT * INTO p FROM recipe_parameter WHERE recipe_version_id=p_version AND id=p_parameter;
    IF NOT FOUND THEN RETURN 'onbekende parameter in deze receptversie'; END IF;
    IF p.data_type NOT IN ('decimal','integer') THEN RETURN 'parameter '||p.code||' is niet numeriek'; END IF;
    IF p.procedural_element_id IS NULL OR NOT EXISTS (SELECT 1 FROM recipe_step_binding b
            WHERE b.recipe_version_id=p_version AND b.procedural_element_id=p.procedural_element_id) THEN
        RETURN 'parameter '||p.code||' hoort bij geen receptfase die aan een processtap gekoppeld is';
    END IF;
    SELECT * INTO l FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category='target';
    IF FOUND THEN
        IF l.target_value IS NULL OR l.lower_value IS NOT NULL OR l.upper_value IS NOT NULL THEN
            RETURN 'de doelwaarde van '||p.code||' heeft een vorm die een keuze niet ondersteunt';
        END IF;
        IF p_target IS NULL THEN RETURN 'geef een doelwaarde (het recept kent er een)'; END IF;
        n:=n+1;
    ELSIF p_target IS NOT NULL THEN
        RETURN 'parameter '||p.code||' heeft geen doelwaarde';
    END IF;
    FOR r IN SELECT * FROM (VALUES ('operating_tolerance','bedieningstolerantie',p_tol_lo,p_tol_hi),('process_limit','procesgrens',p_proc_lo,p_proc_hi)) x(c,label,lo,hi) LOOP
        SELECT * INTO l FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category=r.c;
        IF FOUND THEN
            IF l.target_value IS NOT NULL OR (l.lower_value IS NULL AND l.upper_value IS NULL) THEN
                RETURN 'de '||r.label||' van '||p.code||' heeft een vorm die een keuze niet ondersteunt';
            END IF;
            IF (l.lower_value IS NULL) <> (r.lo IS NULL) OR (l.upper_value IS NULL) <> (r.hi IS NULL) THEN
                RETURN 'de '||r.label||' van de keuze heeft niet dezelfde grenzen als het recept (onder- en/of bovengrens)';
            END IF;
            IF r.lo IS NOT NULL AND r.hi IS NOT NULL AND r.lo>r.hi THEN RETURN 'ondergrens boven bovengrens ('||r.label||')'; END IF;
            IF p_target IS NOT NULL AND (p_target<r.lo OR p_target>r.hi) THEN RETURN 'doelwaarde buiten de '||r.label||' van de keuze'; END IF;
            n:=n+1;
        ELSIF r.lo IS NOT NULL OR r.hi IS NOT NULL THEN
            RETURN 'parameter '||p.code||' heeft geen '||r.label;
        END IF;
    END LOOP;
    IF n=0 THEN RETURN 'parameter '||p.code||' heeft geen doelwaarde, bedieningstolerantie of procesgrens'; END IF;
    IF p.data_type='integer' AND EXISTS (SELECT 1 FROM unnest(ARRAY[p_target,p_tol_lo,p_tol_hi,p_proc_lo,p_proc_hi]) v WHERE v IS NOT NULL AND v<>trunc(v)) THEN
        RETURN 'parameter '||p.code||' is een geheel getal';
    END IF;
    SELECT * INTO s FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND parameter_id=p.id AND category='specification_limit';
    IF FOUND AND EXISTS (SELECT 1 FROM unnest(ARRAY[p_target,p_tol_lo,p_tol_hi,p_proc_lo,p_proc_hi]) v
                          WHERE v IS NOT NULL AND (v<s.lower_value OR v>s.upper_value)) THEN
        RETURN 'waarde buiten de specificatiegrens van '||p.code;
    END IF;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION recipe_execution_option_problem(uuid,uuid,numeric,numeric,numeric,numeric,numeric),recipe_execution_option_guard(),
    recipe_instruction_adjustment_guard(),recipe_execution_options_list(uuid),recipe_set_instruction_adjustable(uuid,integer,uuid,boolean),
    recipe_execution_option_number(jsonb,text),recipe_save_execution_option(uuid,integer,uuid,uuid,text,text,jsonb),
    recipe_delete_execution_option(uuid,integer,uuid) FROM PUBLIC;
