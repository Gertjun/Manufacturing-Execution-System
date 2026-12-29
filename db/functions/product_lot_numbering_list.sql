-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Punt 87: hoeveel lots al een nummer uit de reeks hebben, en hoeveel open lots er nog geen hebben (die krijgen het bij het instellen).
CREATE OR REPLACE FUNCTION product_lot_numbering_list() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',n.product_id,'prefix',n.prefix,'digits',n.digits,'next_number',n.next_number,'change_no',n.change_no,
        'example',n.prefix||lpad(n.next_number::text,greatest(n.digits,length(n.next_number::text)),'0'),
        'issued',(SELECT count(*) FROM lot_number x WHERE x.product_id=n.product_id))),'[]'::jsonb) FROM product_lot_numbering n
$$;
