-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Route per product (sinds migratie 0018, D55)
-- ---------------------------------------------------------------------
-- De route van een product: de actieve stappen die het doorloopt, in volgorde (plek 1, 2, ...).
-- Zonder product, of bij een product zonder eigen route: alle actieve stappen (de standaardroute).
CREATE FUNCTION route(p_product uuid) RETURNS TABLE (processtap_id uuid, plek int) LANGUAGE sql STABLE AS $$
    SELECT s.id, (row_number() OVER (ORDER BY coalesce(ps.plek, s.volgorde), s.volgorde))::int
      FROM processtap s
      LEFT JOIN product_stap ps ON ps.processtap_id = s.id AND ps.product_id = p_product
     WHERE s.actief
       AND (ps.product_id IS NOT NULL
            -- De standaardroute (product zonder eigen route) heeft geen keuringsstappen (#80): die horen bij een product.
            OR (NOT EXISTS (SELECT 1 FROM product_stap x WHERE x.product_id = p_product) AND s.soort = 'proces'))
$$;
