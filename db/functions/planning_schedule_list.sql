-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_schedule_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'hierarchy_id',s.hierarchy_id,'hierarchy_code',h.code,
            'period_from',s.period_from,'period_until',s.period_until,'revision',s.revision,'supersedes_id',s.supersedes_id,
            'description',s.description,'status',s.status,'change_no',s.change_no) ORDER BY h.code,s.period_from,s.revision)
        FROM work_schedule s JOIN equipment_hierarchy h ON h.id=s.hierarchy_id
       WHERE planning_can_read(actor,s.hierarchy_id,NULL)),'[]');
END $$;
