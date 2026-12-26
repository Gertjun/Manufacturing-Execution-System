-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Uitgegeven en lopende rechtstreekse lots binnen de eigen bevoegdheid, voor het uitvoeringsoverzicht van de ploegleider.
CREATE FUNCTION direct_lot_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(x.data ORDER BY x.planned_start,x.lotnummer) FROM (
        SELECT direct_lot_read(l.lotnummer) AS data,j.planned_start,l.lotnummer FROM lot l JOIN job_order j ON j.lot_id=l.id
         WHERE l.direct_product_id IS NOT NULL AND (j.status IN ('dispatched','in_execution') OR l.status='in_productie' AND j.status='completed')) x
        WHERE x.data IS NOT NULL),'[]');
END $$;

REVOKE ALL ON FUNCTION direct_lot_overview() FROM PUBLIC;
