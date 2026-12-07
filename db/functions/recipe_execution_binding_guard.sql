-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0173: correctie 0172 (#120.2): routebepaling via route(product).
-- Een product zonder eigen route volgt de standaardroute (actieve processtappen, zonder keuringsstappen);
-- 0172 keek alleen naar product_stap en weigerde daardoor geldige stappen van de standaardroute.
-- Tevens: verwijderen van een parameterkoppeling faalde (niet-ingekorte AND op een veld dat alleen de stapkoppeling heeft).
CREATE OR REPLACE FUNCTION recipe_execution_binding_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s processtap%ROWTYPE; f veld%ROWTYPE; p recipe_parameter%ROWTYPE; product uuid; bound uuid;
BEGIN
    IF TG_OP='DELETE' THEN
        -- Geneste controle: PL/pgSQL kort een AND niet gegarandeerd in, en OLD verschilt per tabel.
        IF TG_TABLE_NAME='recipe_step_binding' THEN
            IF EXISTS (SELECT 1 FROM recipe_parameter_binding pb JOIN recipe_parameter rp ON rp.id=pb.parameter_id
                        WHERE pb.recipe_version_id=OLD.recipe_version_id AND rp.procedural_element_id=OLD.procedural_element_id) THEN
                RAISE EXCEPTION 'Verwijder eerst de parameterkoppelingen van deze receptfase' USING ERRCODE='23503';
            END IF;
        END IF;
        RETURN OLD;
    END IF;
    IF TG_OP='UPDATE' AND (NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id) THEN
        RAISE EXCEPTION 'Koppelingsidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=NEW.recipe_version_id;
    IF TG_TABLE_NAME='recipe_step_binding' THEN
        SELECT * INTO s FROM processtap WHERE id=NEW.processtap_id FOR SHARE;
        IF NOT FOUND OR NOT s.actief THEN
            RAISE EXCEPTION 'Processtap bestaat niet of is niet actief' USING ERRCODE='23514';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM route(product) r WHERE r.processtap_id=s.id) THEN
            RAISE EXCEPTION 'Processtap % hoort niet bij de route van het product', s.code USING ERRCODE='23514';
        END IF;
        NEW.processtap_code:=s.code; NEW.processtap_naam:=s.naam;
    ELSE
        SELECT * INTO p FROM recipe_parameter WHERE id=NEW.parameter_id AND recipe_version_id=NEW.recipe_version_id;
        SELECT * INTO f FROM veld WHERE id=NEW.veld_id FOR SHARE;
        IF NOT FOUND OR NOT f.actief THEN
            RAISE EXCEPTION 'Invoerveld bestaat niet of is niet actief' USING ERRCODE='23514';
        END IF;
        IF p.data_type NOT IN ('decimal','integer') THEN
            RAISE EXCEPTION 'Parameter % (%) is niet als meetwaarde registreerbaar; koppeling niet ondersteund', p.code, p.data_type USING ERRCODE='23514';
        END IF;
        IF nullif(btrim(coalesce(f.eenheid,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(p.unit,'')),'') THEN
            RAISE EXCEPTION 'Eenheid van veld % (%) wijkt af van parameter % (%)', f.code, coalesce(f.eenheid,'geen'), p.code, coalesce(p.unit,'geen') USING ERRCODE='23514';
        END IF;
        IF p.procedural_element_id IS NOT NULL THEN
            SELECT processtap_id INTO bound FROM recipe_step_binding
             WHERE recipe_version_id=NEW.recipe_version_id AND procedural_element_id=p.procedural_element_id;
            IF bound IS NULL THEN
                RAISE EXCEPTION 'Koppel eerst de receptfase van parameter % aan een processtap', p.code USING ERRCODE='23514';
            END IF;
            IF f.processtap_id IS DISTINCT FROM bound THEN
                RAISE EXCEPTION 'Veld % hoort niet bij de processtap van de receptfase', f.code USING ERRCODE='23514';
            END IF;
        ELSIF NOT EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=NEW.recipe_version_id AND processtap_id=f.processtap_id) THEN
            RAISE EXCEPTION 'Veld % hoort bij geen gekoppelde processtap van deze receptrevisie', f.code USING ERRCODE='23514';
        END IF;
        NEW.veld_processtap_id:=f.processtap_id; NEW.veld_code:=f.code; NEW.veld_naam:=f.naam;
        NEW.veld_soort:=f.soort; NEW.veld_eenheid:=f.eenheid; NEW.veld_decimalen:=f.decimalen;
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_execution_binding_guard(),recipe_execution_bindings_list(uuid),
    recipe_save_step_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_step_binding(uuid,integer,uuid),
    recipe_save_parameter_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_parameter_binding(uuid,integer,uuid) FROM PUBLIC;
