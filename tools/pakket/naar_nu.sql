-- Schuift de fictieve testdata op zodat hij tot nu loopt (#151). Alleen voor de fictieve database van het
-- laptoppakket en de schermtests; de aanroeper zet session_replication_role = replica (regels en logboek uit).
-- Het laatste moment is het nieuwste tijdstip; geplande toekomst (gepland begin en eind, gereed op, geldig tot)
-- telt daarvoor niet mee. Tijdstippen schuiven per tabel in één keer (regels als "einde na begin" blijven kloppen);
-- datums schuiven evenveel kalenderdagen (behalve het begin van de roostercyclus, een instelling).
DO $$
DECLARE r record; t timestamptz; m timestamptz; v interval; d integer;
BEGIN
  FOR r IN SELECT c.table_name, c.column_name FROM information_schema.columns c
             JOIN information_schema.tables x USING (table_schema, table_name)
            WHERE c.table_schema = 'fabriek' AND x.table_type = 'BASE TABLE' AND c.data_type = 'timestamp with time zone'
              AND c.table_name NOT IN ('schema_versie', 'onderhoud_log')
              AND c.column_name !~ '^(planned_|due_|valid_until|expires)' LOOP
    EXECUTE format('SELECT max(%I) FROM fabriek.%I', r.column_name, r.table_name) INTO t;
    IF t IS NOT NULL AND (m IS NULL OR t > m) THEN m := t; END IF;
  END LOOP;
  IF m IS NULL THEN RETURN; END IF;
  v := now() - m - interval '10 minutes';
  d := (m + v)::date - m::date;
  FOR r IN SELECT c.table_name, string_agg(format('%I = %I + $1', c.column_name, c.column_name), ', ') AS zet
             FROM information_schema.columns c JOIN information_schema.tables x USING (table_schema, table_name)
            WHERE c.table_schema = 'fabriek' AND x.table_type = 'BASE TABLE' AND c.data_type = 'timestamp with time zone'
              AND c.table_name NOT IN ('schema_versie', 'onderhoud_log')
            GROUP BY c.table_name LOOP
    EXECUTE format('UPDATE fabriek.%I SET %s', r.table_name, r.zet) USING v;
  END LOOP;
  FOR r IN SELECT c.table_name, string_agg(format('%I = %I + $1', c.column_name, c.column_name), ', ') AS zet
             FROM information_schema.columns c JOIN information_schema.tables x USING (table_schema, table_name)
            WHERE c.table_schema = 'fabriek' AND x.table_type = 'BASE TABLE' AND c.data_type = 'date'
              AND (c.table_name, c.column_name) <> ('rooster_ploeg', 'cyclus_start') -- instelling van het rooster, geen planning
            GROUP BY c.table_name LOOP
    EXECUTE format('UPDATE fabriek.%I SET %s', r.table_name, r.zet) USING d;
  END LOOP;
  -- Alleen niet-ondertekende configuratiemomentopnamen; bewijsinhoud blijft ongemoeid.
  UPDATE fabriek.config_log l SET
    oud = CASE WHEN jsonb_typeof(l.oud)='object' THEN l.oud || coalesce((
      SELECT jsonb_object_agg(j.key,to_jsonb((j.value #>> '{}')::timestamptz + v))
      FROM jsonb_each(l.oud) j JOIN information_schema.columns x
        ON x.table_schema='fabriek' AND x.table_name=l.tabel AND x.column_name=j.key
      WHERE x.data_type='timestamp with time zone' AND jsonb_typeof(j.value)='string'
    ),'{}'::jsonb) ELSE l.oud END,
    nieuw = CASE WHEN jsonb_typeof(l.nieuw)='object' THEN l.nieuw || coalesce((
      SELECT jsonb_object_agg(j.key,to_jsonb((j.value #>> '{}')::timestamptz + v))
      FROM jsonb_each(l.nieuw) j JOIN information_schema.columns x
        ON x.table_schema='fabriek' AND x.table_name=l.tabel AND x.column_name=j.key
      WHERE x.data_type='timestamp with time zone' AND jsonb_typeof(j.value)='string'
    ),'{}'::jsonb) ELSE l.nieuw END
  WHERE l.tabel IN ('gebruiker','operator','pc','processtap','veld');
  -- De ploeg en kalenderdag volgen het verschoven schrijfmoment, ook rond zomer-/wintertijd.
  UPDATE fabriek.overdracht o SET dag = p.dag, ploeg_id = p.ploeg_id
    FROM (SELECT n.id, x.dag, x.ploeg_id FROM fabriek.overdracht n
          CROSS JOIN LATERAL fabriek.ploeg_van(n.geschreven_op) x) p WHERE o.id = p.id;
END $$;
