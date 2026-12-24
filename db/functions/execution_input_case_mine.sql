-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 54: eigen zaken met leesbare context.
-- V5: eigen geweigerde acties (zaken) met reden en afhandeling; geen inhoud van anderen.
CREATE OR REPLACE FUNCTION execution_input_case_mine() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'batchnummer',c.batchnummer,'stapcode',c.stapcode,
        'registered_at',c.registered_at,'received_at',c.received_at,'reason',c.reason,'status',c.status,'resolved_at',c.resolved_at,
        'resolution_note',c.resolution_note,'request_key',c.request_key,'context',execution_input_case_context(c.id,actor)) ORDER BY c.received_at DESC,c.id)
      FROM execution_input_case c WHERE c.user_id=actor AND (c.status='open' OR c.received_at > clock_timestamp()-interval '14 days')),'[]'::jsonb);
END $$;
