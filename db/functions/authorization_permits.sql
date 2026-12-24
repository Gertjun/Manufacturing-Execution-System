-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION authorization_permits(p_user uuid, p_permission text, p_area text, p_product uuid, p_equipment text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek, public AS $$
    WITH grants AS (
      SELECT g.*, r.domain FROM authorization_grant g JOIN authorization_role r ON r.code = g.role_code
       WHERE g.user_id = p_user AND g.valid_from <= now()
         AND (g.valid_until IS NULL OR now() < g.valid_until) AND g.revoked_at IS NULL
    )
    SELECT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen)
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain IN ('technical','security'))
                AND EXISTS (SELECT 1 FROM grants WHERE domain NOT IN ('technical','security')))
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain = 'technical')
                AND EXISTS (SELECT 1 FROM grants WHERE domain = 'security'))
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain = 'display')
                AND EXISTS (SELECT 1 FROM grants WHERE domain <> 'display'))
       AND EXISTS (
         SELECT 1 FROM grants g JOIN authorization_role_permission rp ON rp.role_code = g.role_code
         JOIN authorization_permission p ON p.code = rp.permission_code AND p.domain = g.domain
         WHERE p.code = p_permission
           AND (g.area_code IS NULL OR g.area_code = p_area)
           AND (g.product_id IS NULL OR g.product_id = p_product)
           AND (g.equipment_code IS NULL OR g.equipment_code = p_equipment))
       AND NOT EXISTS (
         SELECT 1 FROM activity_qualification aq WHERE aq.permission_code = p_permission
           AND NOT EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id = p_user
             AND q.qualification_code = aq.qualification_code AND q.valid_from <= now()
             AND (q.valid_until IS NULL OR now() < q.valid_until) AND q.revoked_at IS NULL))
$$;
