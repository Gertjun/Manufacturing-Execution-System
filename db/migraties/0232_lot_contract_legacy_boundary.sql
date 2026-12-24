-- WP5.3: a released explicit lot contract cannot be consumed by the legacy writer.
SET search_path=fabriek,public;

DO $formation_boundary$
DECLARE definition text; updated text; edit record;
BEGIN
    definition:=pg_get_functiondef('fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)'::regprocedure);
    FOR edit IN SELECT * FROM (VALUES
        ($old$    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN$old$,
         $new$    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id) THEN
        RAISE EXCEPTION 'Bevroren lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN$new$),
        ($old$    pv:=work_request_lot_preview(w.id);$old$,
         $new$    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=w.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
        )
    ) THEN
        RAISE EXCEPTION 'Vrijgegeven lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    pv:=work_request_lot_preview(w.id);$new$)
    ) AS edits(anchor,replacement) LOOP
        updated:=replace(definition,edit.anchor,edit.replacement);
        IF updated=definition THEN RAISE EXCEPTION '0232: expected legacy formation anchor missing'; END IF;
        definition:=updated;
    END LOOP;
    EXECUTE definition;
END $formation_boundary$;
