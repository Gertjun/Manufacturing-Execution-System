-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION unit_catalog_coherent_factors() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'unit_id',f.unit_id,'unit_code',u.code,'symbol',u.symbol,'revision',f.revision,
        'factor_numerator',f.factor_numerator::text,'factor_denominator',f.factor_denominator::text,'source_reference',f.source_reference,
        'created_by',g.gebruikersnaam,'created_at',f.created_at) ORDER BY u.code,f.revision)
      FROM measurement_unit_coherent_factor f JOIN measurement_unit u ON u.id=f.unit_id JOIN gebruiker g ON g.id=f.created_by),'[]'::jsonb);
END $$;
