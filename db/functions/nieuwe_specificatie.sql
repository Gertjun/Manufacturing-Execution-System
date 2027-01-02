-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Nieuwe versie als concept, met de regels van de geldige versie. Bestaat er al een concept, dan dat.
CREATE FUNCTION nieuwe_specificatie(p_product uuid, p_stap uuid, p_door uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_id uuid;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_door AND actief AND rol IN ('kwaliteit', 'beheerder')) THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de beheerder beheert specificaties';
    END IF;
    IF NOT in_route(p_product, p_stap) THEN
        RAISE EXCEPTION 'Deze keuringsstap hoort niet bij de route van het product';
    END IF;
    SELECT id INTO v_id FROM specificatie WHERE product_id = p_product AND processtap_id = p_stap AND status = 'concept';
    IF FOUND THEN RETURN v_id; END IF;
    INSERT INTO specificatie (product_id, processtap_id, versie, aangemaakt_door)
    VALUES (p_product, p_stap,
            coalesce((SELECT max(versie) FROM specificatie WHERE product_id = p_product AND processtap_id = p_stap), 0) + 1, p_door)
    RETURNING id INTO v_id;
    INSERT INTO specificatie_regel (specificatie_id, veld_id, grens_min, grens_max)
    SELECT v_id, r.veld_id, r.grens_min, r.grens_max
      FROM specificatie_regel r JOIN specificatie x ON x.id = r.specificatie_id JOIN veld v ON v.id = r.veld_id
     WHERE x.product_id = p_product AND x.processtap_id = p_stap AND x.status = 'vastgesteld' AND v.actief;
    RETURN v_id;
END $$;
