-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Direct lot en bewijs horen bij elkaar: zonder uitgegeven werkopdracht en lotcontract bestaat het niet.
CREATE FUNCTION direct_lot_evidence_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.direct_product_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id=w.id AND j.lot_id=NEW.id
            JOIN production_order o ON o.id=w.production_order_id AND o.product_id=NEW.direct_product_id JOIN lot_contract_snapshot s ON s.lot_id=NEW.id AND s.work_request_id=w.id
            WHERE w.lot_id=NEW.id AND w.production_mode='direct_lot') THEN
        RAISE EXCEPTION 'Rechtstreeks lot % zonder uitgifte en lotcontract',NEW.lotnummer USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
