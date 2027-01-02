-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Check a frozen application and its full ordered parameter definitions, without
-- consulting live fields or recomputing limits from a current recipe release.
CREATE FUNCTION lot_contract_frozen_application_parameters(p_contract jsonb,p_position integer,p_application jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE entries jsonb; entry jsonb; semantics jsonb; definitions jsonb; parameters jsonb;
    parameter jsonb; definition jsonb; identities jsonb; categories jsonb;
BEGIN
    IF p_position IS NULL OR p_position<=0 OR jsonb_typeof(p_application) IS DISTINCT FROM 'object'
       OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_typeof(p_contract->'parameter_identities') IS DISTINCT FROM 'array'
       OR jsonb_typeof(p_contract->'parameters'->'parameters'->'applications') IS DISTINCT FROM 'array' THEN
        RETURN NULL;
    END IF;
    entries:=p_contract->'parameter_identities';
    semantics:=p_contract->'parameters'->'parameters'->'applications';
    IF p_position>jsonb_array_length(entries)
       OR jsonb_array_length(entries)<>jsonb_array_length(semantics)
       OR jsonb_array_length(entries)<>jsonb_array_length(p_contract->'lot_applications')
       OR p_application IS DISTINCT FROM (p_contract->'lot_applications'->(p_position-1)) THEN
        RETURN NULL;
    END IF;
    entry:=entries->(p_position-1);
    definitions:=semantics->(p_position-1)->'parameters';
    parameters:=entry->'parameters';
    IF jsonb_typeof(entry) IS DISTINCT FROM 'object'
       OR entry->'position' IS DISTINCT FROM to_jsonb(p_position)
       OR entry->'occurrence_id' IS DISTINCT FROM p_application->'occurrence_id'
       OR entry->'step_binding_id' IS DISTINCT FROM p_application->'source_step_id'
       OR entry->'step_id' IS DISTINCT FROM p_application->'step_id'
       OR semantics->(p_position-1)->'path' IS DISTINCT FROM p_application->'path'
       OR jsonb_typeof(definitions) IS DISTINCT FROM 'array'
       OR jsonb_typeof(parameters) IS DISTINCT FROM 'array'
       OR jsonb_array_length(parameters)<>jsonb_array_length(definitions) THEN
        RETURN NULL;
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(parameters) x
        GROUP BY x->>'field_id' HAVING count(*)>1
    ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(parameters) x
        GROUP BY x->>'recipe_parameter_id' HAVING count(*)>1
    ) THEN RETURN NULL; END IF;
    FOR parameter,definition IN
        SELECT x.item,y.item FROM jsonb_array_elements(parameters) WITH ORDINALITY x(item,ordinal)
        JOIN jsonb_array_elements(definitions) WITH ORDINALITY y(item,ordinal) USING (ordinal)
    LOOP
        identities:=parameter->'limit_identities';
        IF jsonb_typeof(parameter) IS DISTINCT FROM 'object'
           OR parameter->'definition' IS DISTINCT FROM definition
           OR parameter->>'recipe_parameter_id' IS NULL OR parameter->>'recipe_parameter_binding_id' IS NULL
           OR parameter->>'field_id' IS NULL
           OR parameter->'field_id' IS DISTINCT FROM definition->'binding'->'field_id'
           OR definition->'binding'->'step_id' IS DISTINCT FROM p_application->'step_id'
           OR jsonb_typeof(identities) IS DISTINCT FROM 'array'
           OR jsonb_typeof(definition->'limits') IS DISTINCT FROM 'array' THEN RETURN NULL; END IF;
        IF jsonb_array_length(identities)<>jsonb_array_length(definition->'limits')
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) x WHERE x->>'recipe_parameter_limit_id' IS NULL)
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) x GROUP BY x->>'recipe_parameter_limit_id' HAVING count(*)>1)
           THEN RETURN NULL; END IF;
        SELECT coalesce(jsonb_agg(x.item->'category' ORDER BY x.ordinal),'[]'::jsonb) INTO categories
            FROM jsonb_array_elements(identities) WITH ORDINALITY x(item,ordinal);
        IF categories IS DISTINCT FROM (
            SELECT coalesce(jsonb_agg(x.item->'category' ORDER BY x.ordinal),'[]'::jsonb)
            FROM jsonb_array_elements(definition->'limits') WITH ORDINALITY x(item,ordinal)
        ) THEN RETURN NULL; END IF;
    END LOOP;
    RETURN parameters;
END $$;
