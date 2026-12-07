-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Correctie op 0164: ook een wijziging zonder inhoudelijk verschil op vrijgegeven werk weigeren,
-- zodat de teller van vrijgegeven werk alleen door werkvrijgave en uitvoering verandert.
CREATE OR REPLACE FUNCTION planning_job_update(p_id uuid,p_expected integer,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;
