-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Leesbare weergave van een aanvraag met goedkeuringen en wat de lezer zelf mag doen.
CREATE FUNCTION control_recipe_change_json(p_change uuid,p_actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',c.id,'batchnummer',b.batchnummer,'batch_id',c.batch_id,'job_order_code',j.code,
        'control_recipe_code',cr.code,'base_revision',r.revision,'recipe_version_id',c.recipe_version_id,'mbr_revision',v.revision,
        'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,'limit_category',c.limit_category,
        'element_code',c.element_code,'processtap_code',c.processtap_code,'unit',c.unit,'old_value',c.old_value,'new_value',c.new_value,
        'reason',c.reason,'required_approvals',to_jsonb(c.required_approvals),'fingerprint',c.fingerprint,'supersedes_id',c.supersedes_id,
        'requested_by',g.gebruikersnaam,'requested_at',c.requested_at,'status',c.status,'closed_by',z.gebruikersnaam,'closed_at',c.closed_at,
        'closed_reason',c.closed_reason,'own',c.requested_by=p_actor,
        'result_revision',(SELECT revision FROM control_recipe_revision WHERE change_id=c.id),
        'decisions',coalesce((SELECT jsonb_agg(jsonb_build_object('role',a.approval_role,'decision',a.decision,'by',u.gebruikersnaam,
              'at',a.decided_at,'reason',a.reason) ORDER BY a.decided_at) FROM control_recipe_change_approval a JOIN gebruiker u ON u.id=a.decided_by
              WHERE a.change_id=c.id),'[]'::jsonb),
        'can_decide',to_jsonb(ARRAY(SELECT x FROM unnest(c.required_approvals) x
              WHERE c.status='requested' AND c.requested_by<>p_actor
                AND control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||x,c.job_order_id)
                AND NOT EXISTS (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND (a.approval_role=x OR a.decided_by=p_actor))
              ORDER BY x)))
      FROM control_recipe_change c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe cr ON cr.id=c.control_recipe_id JOIN control_recipe_revision r ON r.id=c.base_revision_id
      JOIN master_recipe_version v ON v.id=c.recipe_version_id JOIN gebruiker g ON g.id=c.requested_by
      LEFT JOIN gebruiker z ON z.id=c.closed_by WHERE c.id=p_change
$$;
