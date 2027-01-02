-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.recipe_save_lot_rule(p_version uuid, p_expected integer, p_id uuid, p_nominal_batch_count integer, p_deviation_approval_required boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF recipe_is_direct_lot(p_version) THEN RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er is geen aantal batches' USING ERRCODE='23514'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required)
   VALUES(p_version,p_nominal_batch_count,p_deviation_approval_required) RETURNING id INTO target;
 ELSE
   UPDATE recipe_lot_rule SET nominal_batch_count=p_nominal_batch_count,deviation_approval_required=p_deviation_approval_required
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $function$;
