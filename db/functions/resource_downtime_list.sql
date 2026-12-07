-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Persoonlijke globale leesrechten, geen display-identiteit of catalogusrecht.
-- Actuele lijst, geen impliciete aggregatie van stap- en middelminuten.
CREATE FUNCTION resource_downtime_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.read',NULL,NULL,NULL) IS NOT TRUE
       AND authorization_permits(actor,'maintenance.downtime.read',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandleesbevoegdheid' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',d.id,'equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
        'step_code',s.code,'step_name',s.naam,'reason_code',o.code,'reason_name',o.naam,
        'category',o.categorie,'note',d.toelichting,'started_at',d.begin_op,
        'workstation',p.naam,'operator',op.naam) ORDER BY e.code,d.id),'[]'::jsonb)
    INTO result
    FROM stilstand d JOIN equipment e ON e.id=d.equipment_id
    JOIN processtap s ON s.id=d.processtap_id JOIN stilstand_oorzaak o ON o.id=d.oorzaak_id
    LEFT JOIN pc p ON p.id=d.pc_id LEFT JOIN operator op ON op.id=d.operator_id
    WHERE d.eind_op IS NULL;
    RETURN result;
END $$;
