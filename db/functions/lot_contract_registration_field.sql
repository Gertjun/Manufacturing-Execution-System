-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_registration_field(p_registration uuid,p_field uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT (source.evidence-'parameters')||jsonb_build_object('parameter',x.item)
    FROM (SELECT lot_contract_registration_parameters(p_registration) AS evidence) source
    CROSS JOIN LATERAL jsonb_array_elements(source.evidence->'parameters') x(item)
    WHERE x.item->>'field_id'=p_field::text
$$;

COMMENT ON FUNCTION lot_contract_registration_field(uuid,uuid) IS
'Internal exact frozen field lookup; absent or unproven is NULL, never a global fallback or applied limit.';
