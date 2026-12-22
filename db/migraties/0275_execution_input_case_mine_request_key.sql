-- #161 (besluit Geert, keuze A, 14 december 2026): de pc ruimt een lokaal bewaarde, door de server geweigerde
-- wachtrijactie pas op zodra de centrale zaak is afgehandeld. Daarvoor geeft "mijn zaken" ook de verzoeksleutel
-- (de id van de actie of de bestaande hash, D124/C4) terug. Alleen een extra veld: oudere invoerschermen negeren
-- het (D18). Volledige CREATE OR REPLACE (D145); geen nieuwe rechten.
SET search_path=fabriek,public;

-- V5: eigen geweigerde acties (zaken) met reden en afhandeling; geen inhoud van anderen.
CREATE OR REPLACE FUNCTION execution_input_case_mine() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'batchnummer',c.batchnummer,'stapcode',c.stapcode,
        'registered_at',c.registered_at,'received_at',c.received_at,'reason',c.reason,'status',c.status,'resolved_at',c.resolved_at,
        'resolution_note',c.resolution_note,'request_key',c.request_key) ORDER BY c.received_at DESC,c.id)
      FROM execution_input_case c WHERE c.user_id=actor AND (c.status='open' OR c.received_at > clock_timestamp()-interval '14 days')),'[]'::jsonb);
END $$;
