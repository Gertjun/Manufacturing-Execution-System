-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Vastleggen door de API na een geweigerd wachtrijverzoek (buiten de teruggedraaide transactie).
-- Onbekende pc, gebruiker of operator blijft leeg; vastleggen mag niet aan herkomstdetails mislukken.
CREATE FUNCTION execution_input_case_record(p_pc uuid,p_user uuid,p_operator uuid,p_path text,p_status integer,p_reason text,
    p_payload jsonb,p_registered_at text,p_request_key text,p_batchnummer text,p_stapcode text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE id_ uuid; moment timestamptz; path text:=left(coalesce(nullif(p_path,''),'?'),200);
BEGIN
    BEGIN moment:=p_registered_at::timestamptz; EXCEPTION WHEN OTHERS THEN moment:=NULL; END;
    INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,http_status,reason_code,reason)
    VALUES (left(p_request_key,200),path,coalesce(p_payload,'{}'::jsonb),(SELECT id FROM pc WHERE id=p_pc),(SELECT id FROM gebruiker WHERE id=p_user),
            (SELECT id FROM operator WHERE id=p_operator),left(nullif(btrim(p_batchnummer),''),40),left(nullif(btrim(p_stapcode),''),20),moment,
            least(greatest(p_status,400),599),
            CASE WHEN path='/batches' AND p_status=409 AND p_reason ILIKE '%gesloten%' THEN 'legacy_unplanned_batch_closed' ELSE 'rejected_input' END,
            left(p_reason,500))
    ON CONFLICT (source_path,request_key) DO NOTHING RETURNING id INTO id_;
    IF id_ IS NULL THEN SELECT id INTO id_ FROM execution_input_case WHERE source_path=path AND request_key=left(p_request_key,200); END IF;
    RETURN id_;
END $$;
