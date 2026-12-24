-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_procedure_materials_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n jsonb; b jsonb; v_status text;
BEGIN
    n:=lot_procedure_materials(p_norm_release,NULL);
    b:=lot_procedure_materials(p_batch_release,p_revision);
    IF p_revision IS NULL OR n->'blockers' IS DISTINCT FROM '[]'::jsonb OR b->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        v_status:='unproven_source';
    ELSIF n->'materials' IS DISTINCT FROM b->'materials' THEN
        v_status:='materials_differ';
    ELSE
        v_status:='materials_match';
    END IF;
    RETURN jsonb_build_object('status',v_status,'scope','materials_only','formation_authorized',false,'norm',n,'batch',b);
END $$;

COMMENT ON FUNCTION lot_procedure_materials_compare(uuid,uuid,uuid) IS
'Partial material comparison only, source quantities compared rather than applied batch amounts; no lot formation permission.';
