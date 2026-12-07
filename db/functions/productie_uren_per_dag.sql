-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Productie-uren per dag: de actieve diensten samen (standaard 24).
CREATE FUNCTION productie_uren_per_dag() RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT coalesce((SELECT sum(extract(epoch FROM CASE WHEN eindigt > begint THEN eindigt - begint
                                                        ELSE eindigt - begint + interval '24 hours' END)) / 3600
                       FROM ploeg WHERE actief), 24)::numeric
$$;
