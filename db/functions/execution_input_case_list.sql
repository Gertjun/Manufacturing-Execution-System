-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 54: idem voor de beoordelaar.
-- De beoordelaar ziet ook wie achtergebleven invoer doorstuurde (nieuw veld; de overige velden zijn gelijk aan 0177).
CREATE OR REPLACE FUNCTION execution_input_case_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'payload',c.payload,'pc',p.naam,'user',g.gebruikersnaam,
        'operator',o.naam,'batchnummer',c.batchnummer,'stapcode',c.stapcode,'registered_at',c.registered_at,'received_at',c.received_at,
        'http_status',c.http_status,'reason_code',c.reason_code,'reason',c.reason,'status',c.status,
        'resolved_by',r.gebruikersnaam,'resolved_at',c.resolved_at,'resolution_note',c.resolution_note,'submitted_by',s.gebruikersnaam,
        'origin_verified',c.origin_verified,'context',execution_input_case_context(c.id,actor)) ORDER BY c.received_at,c.id)
      FROM execution_input_case c LEFT JOIN pc p ON p.id=c.pc_id LEFT JOIN gebruiker g ON g.id=c.user_id LEFT JOIN operator o ON o.id=c.operator_id
      LEFT JOIN gebruiker r ON r.id=c.resolved_by LEFT JOIN gebruiker s ON s.id=c.submitted_by WHERE NOT p_open_only OR c.status='open'),'[]'::jsonb);
END $$;
