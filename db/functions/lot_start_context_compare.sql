-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_start_context_compare(p_registration uuid,p_basis uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE app uuid; used uuid[]; now_ jsonb; shown jsonb; changes_ jsonb;
BEGIN
    IF coalesce(cardinality(p_basis),0)=0 THEN RETURN; END IF;
    -- Vergelijk met de wegingen die bij deze start zijn vastgelegd, niet met wat er intussen is gecorrigeerd.
    SELECT array_agg(DISTINCT source_value_id) INTO used FROM lot_contract_applied_scale WHERE registration_id=p_registration;
    IF used IS NULL OR (used<@p_basis AND p_basis<@used) THEN RETURN; END IF;
    SELECT application_id INTO app FROM lot_contract_attempt WHERE registration_id=p_registration;
    now_:=lot_contract_context_on(app,used);
    shown:=lot_contract_context_on(app,p_basis);
    IF shown IS NULL OR now_ IS NULL THEN RAISE EXCEPTION 'De weging waarop de getoonde grenzen berusten is onbekend; open de stap opnieuw' USING ERRCODE='55000'; END IF;
    SELECT jsonb_agg(c ORDER BY c->>'kind',c->>'code') INTO changes_ FROM (
        SELECT jsonb_build_object('kind','field','code',n.x->>'veld_code','unit',n.x->>'unit','shown',o.x-'veld_code'-'parameter_code'-'unit','applied',n.x-'veld_code'-'parameter_code'-'unit') AS c
          FROM jsonb_array_elements(now_->'fields') n(x) JOIN jsonb_array_elements(shown->'fields') o(x) ON o.x->>'veld_code'=n.x->>'veld_code' WHERE o.x IS DISTINCT FROM n.x
        UNION ALL
        SELECT jsonb_build_object('kind','material','code',coalesce(n.x->>'raw_material_code',n.x->>'code'),'unit',n.x->>'unit',
                 'shown',jsonb_build_object('quantity',o.x->'quantity'),'applied',jsonb_build_object('quantity',n.x->'quantity'))
          FROM jsonb_array_elements(now_->'materials') n(x) JOIN jsonb_array_elements(shown->'materials') o(x) ON o.x->>'code'=n.x->>'code' WHERE o.x->'quantity' IS DISTINCT FROM n.x->'quantity') q;
    IF changes_ IS NULL THEN RETURN; END IF;
    INSERT INTO lot_start_context_notice(registration_id,shown_basis,changes) VALUES (p_registration,p_basis,changes_);
END $$;

REVOKE ALL ON FUNCTION lot_start_context_compare(uuid,uuid[]) FROM PUBLIC;
