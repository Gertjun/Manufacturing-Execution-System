-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0171: officiële batchnummeruitgifte onafhankelijk van vrij ingevoerde nummers (R-F5-01, D123).
-- Tot nu telde de werkvrijgave door vanaf het hoogste bestaande nummer van het jaar. Een via de tijdelijke
-- operatorroute ingetypt hoog nummer (bijvoorbeeld B-JJJJ-9999) blokkeerde daardoor alle werkvrijgaven.
-- Nu: volgende nummer na het hoogste officieel uitgegeven nummer (batches met een job order, ook geannuleerde),
-- en ieder nummer dat al bestaat wordt overgeslagen. Notatie, lock en transactie ongewijzigd; jaar in fabriekstijd.
CREATE OR REPLACE FUNCTION work_release_next_batchnumber() RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE jaar text; volgend integer; kandidaat text;
BEGIN
    jaar:=to_char(clock_timestamp() AT TIME ZONE fabriekstijdzone(),'YYYY');
    -- Zelfde lock als de bestaande batchcreatie: geen nummer kan tussen controle en aanmaak ontstaan.
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(b.batchnummer,8)::int),0)+1 INTO volgend
      FROM batch b JOIN job_order j ON j.batch_id=b.id
     WHERE b.batchnummer LIKE 'B-'||jaar||'-%';
    LOOP
        IF volgend>9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', jaar USING ERRCODE='54000'; END IF;
        kandidaat:='B-'||jaar||'-'||lpad(volgend::text,4,'0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer=kandidaat);
        volgend:=volgend+1;
    END LOOP;
    RETURN kandidaat;
END $$;
