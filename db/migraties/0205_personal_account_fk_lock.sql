-- Persoonlijke handelingen blijven per account geserialiseerd. Een batchstart
-- moet tegelijk een bestaande verwijzing naar de planner kunnen controleren.
SET search_path = fabriek, public;
DO $wp5$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.execution_bind_transaction(text,uuid)'::regprocedure);
    nieuw:=replace(def,'FOR UPDATE OF g;', 'FOR NO KEY UPDATE OF g;');
    IF nieuw=def THEN RAISE EXCEPTION '0205: accountslot ontbreekt'; END IF;
    EXECUTE nieuw;
END $wp5$;
