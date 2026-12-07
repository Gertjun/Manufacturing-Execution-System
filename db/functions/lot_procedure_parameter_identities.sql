-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_procedure_parameter_identities(p_release uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; structure jsonb; semantics jsonb; step jsonb; position_no integer;
    definitions jsonb; definition jsonb; parameter_identity jsonb; limit_ids jsonb;
    applications jsonb:='[]'::jsonb; identities jsonb; parameter_count integer;
BEGIN
    SELECT r.recipe_version_id INTO version_id FROM recipe_release r WHERE r.id=p_release;
    structure:=lot_procedure_structure(p_release,NULL);
    semantics:=lot_procedure_parameters(p_release,NULL);
    IF version_id IS NULL OR structure->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR semantics->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR jsonb_typeof(structure->'lot_steps') IS DISTINCT FROM 'array'
       OR jsonb_typeof(semantics->'parameters'->'applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(structure->'lot_steps')=0
       OR jsonb_array_length(structure->'lot_steps')
          <>jsonb_array_length(semantics->'parameters'->'applications') THEN
        RETURN NULL;
    END IF;
    FOR step,position_no IN
        SELECT x.item,x.ordinal::integer FROM jsonb_array_elements(structure->'lot_steps')
          WITH ORDINALITY AS x(item,ordinal) ORDER BY x.ordinal
    LOOP
        definitions:=semantics->'parameters'->'applications'->(position_no-1);
        IF definitions->'path' IS DISTINCT FROM step->'path'
           OR jsonb_typeof(definitions->'parameters') IS DISTINCT FROM 'array' THEN
            RETURN NULL;
        END IF;
        identities:='[]'::jsonb;
        FOR definition IN SELECT x.item FROM jsonb_array_elements(definitions->'parameters') x(item)
        LOOP
            -- Do not resolve via current global field names, codes or route.
            SELECT count(*), (jsonb_agg(jsonb_build_object(
                     'recipe_parameter_id',p.id,'recipe_parameter_binding_id',b.id,'field_id',b.veld_id,
                     'definition',definition))->0)
              INTO parameter_count,parameter_identity
              FROM recipe_parameter p JOIN recipe_parameter_binding b
                ON (b.recipe_version_id,b.parameter_id)=(p.recipe_version_id,p.id)
              WHERE p.recipe_version_id=version_id AND p.procedural_element_id::text=step->>'occurrence_id'
                AND p.code=definition->>'code' AND b.veld_id::text=definition->'binding'->>'field_id'
                AND b.veld_processtap_id::text=step->>'step_id';
            IF parameter_count<>1 OR jsonb_typeof(definition->'limits') IS DISTINCT FROM 'array'
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) i
                          WHERE i->>'field_id'=parameter_identity->>'field_id'
                             OR i->>'recipe_parameter_id'=parameter_identity->>'recipe_parameter_id') THEN
                RETURN NULL;
            END IF;
            SELECT coalesce(jsonb_agg(jsonb_build_object('recipe_parameter_limit_id',l.id,'category',l.category)
                          ORDER BY x.ordinal),'[]'::jsonb) INTO limit_ids
              FROM jsonb_array_elements(definition->'limits') WITH ORDINALITY x(item,ordinal)
              JOIN recipe_parameter_limit l ON l.recipe_version_id=version_id
                AND l.parameter_id::text=parameter_identity->>'recipe_parameter_id'
                AND l.category=x.item->>'category';
            IF jsonb_array_length(limit_ids)<>jsonb_array_length(definition->'limits') THEN
                RETURN NULL;
            END IF;
            identities:=identities||jsonb_build_array(parameter_identity||jsonb_build_object('limit_identities',limit_ids));
        END LOOP;
        IF jsonb_array_length(identities)<>(SELECT count(*) FROM recipe_parameter p
              WHERE p.recipe_version_id=version_id AND p.procedural_element_id::text=step->>'occurrence_id') THEN
            RETURN NULL;
        END IF;
        applications:=applications||jsonb_build_array(jsonb_build_object(
            'occurrence_id',step->'occurrence_id','step_binding_id',step->'source_step_id',
            'step_id',step->'step_id','position',position_no,'parameters',identities));
    END LOOP;
    RETURN applications;
END $$;

COMMENT ON FUNCTION lot_procedure_parameter_identities(uuid) IS
'Exact released lot application source parameter, binding and limit identities with frozen definitions. NULL means unproven; empty parameters per known application are explicit. No applied limit or execution authorization.';
REVOKE ALL ON FUNCTION lot_procedure_parameter_identities(uuid) FROM PUBLIC;
