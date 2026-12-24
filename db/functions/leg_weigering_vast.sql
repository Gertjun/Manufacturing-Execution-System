-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Vastleggen; onbekende pc, gebruiker of operator blijft leeg in plaats van een fout te geven,
-- en te lange teksten worden ingekort: het vastleggen zelf mag nooit mislukken.
CREATE FUNCTION leg_weigering_vast(p_pc uuid, p_gebruiker uuid, p_operator uuid, p_pad text, p_status int,
                                   p_fout text, p_stapcode text, p_batchnummer text) RETURNS void LANGUAGE sql AS $$
    INSERT INTO geweigerde_invoer (pc_id, gebruiker_id, operator_id, pad, status, fout, stapcode, batchnummer)
    VALUES ((SELECT id FROM pc WHERE id = p_pc), (SELECT id FROM gebruiker WHERE id = p_gebruiker),
            (SELECT id FROM operator WHERE id = p_operator), left(coalesce(nullif(p_pad, ''), '?'), 200),
            least(greatest(p_status, 400), 599), left(p_fout, 500), left(nullif(btrim(p_stapcode), ''), 20),
            left(nullif(btrim(p_batchnummer), ''), 40));
$$;
