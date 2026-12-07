-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Statische volledigheid van een regel (R6); NULL = uitvoerbaar in de pilot.
CREATE FUNCTION recipe_scaling_rule_problem(p_version uuid,p_rule uuid) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE e recipe_scaling_expression%ROWTYPE; t jsonb; prev jsonb; x record; n integer:=0;
BEGIN
    SELECT * INTO e FROM recipe_scaling_expression WHERE recipe_version_id=p_version AND rule_id=p_rule;
    IF NOT FOUND THEN RETURN 'formule ontbreekt'; END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=p_version AND rule_id=p_rule) THEN RETURN 'uitvoerkoppeling ontbreekt'; END IF;
    IF EXISTS (SELECT 1 FROM recipe_scaling_binding b JOIN recipe_parameter_limit l ON l.id=b.parameter_limit_id
                WHERE b.recipe_version_id=p_version AND b.rule_id=p_rule AND l.category<>'target') THEN
        RETURN 'gekoppeld aan een grens met onder- en bovengrens; alleen een doelwaarde of geplande hoeveelheid kan worden berekend';
    END IF;
    FOR x IN SELECT i.* FROM recipe_scaling_input i WHERE i.recipe_version_id=p_version AND i.rule_id=p_rule LOOP
        IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(e.tokens) k WHERE k.value->>'op'='input' AND k.value->>'id'=x.id::text) THEN
            RETURN 'invoer '||x.code||' wordt niet gebruikt';
        END IF;
        IF x.source_kind='equipment_property' AND x.equipment_property_definition_id IS NULL THEN
            RETURN 'middeleigenschap '||x.code||' is niet gekoppeld aan de catalogus';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM measurement_unit_coherent_factor WHERE unit_id=x.unit_id) THEN
            RETURN 'eenheid van invoer '||x.code||' heeft geen SI-factor';
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM measurement_unit_coherent_factor f JOIN recipe_scaling_rule r ON r.output_unit_id=f.unit_id WHERE r.id=p_rule) THEN
        RETURN 'uitvoereenheid heeft geen SI-factor';
    END IF;
    FOR t IN SELECT value FROM jsonb_array_elements(e.tokens) LOOP
        IF t->>'op'='power' AND (prev IS NULL OR prev->>'op'<>'input' OR NOT EXISTS (SELECT 1 FROM recipe_scaling_input i WHERE i.id=(prev->>'id')::uuid
                AND i.source_kind='constant' AND i.constant_value=trunc(i.constant_value) AND i.constant_value BETWEEN -10 AND 10)) THEN
            RETURN 'macht alleen met een constante, gehele exponent van -10 tot 10';
        END IF;
        prev:=t;
    END LOOP;
    RETURN NULL;
END $$;
