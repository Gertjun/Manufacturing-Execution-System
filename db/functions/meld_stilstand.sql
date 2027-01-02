-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION meld_stilstand() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_equipment text;
BEGIN
    SELECT s.code AS stap, s.naam AS stapnaam, o.code AS oorzaakcode, o.naam AS oorzaak, o.categorie, pc.locatie AS hal
      INTO v
      FROM processtap s, stilstand_oorzaak o LEFT JOIN pc ON pc.id = NEW.pc_id
     WHERE s.id = NEW.processtap_id AND o.id = NEW.oorzaak_id;
    SELECT code INTO v_equipment FROM equipment WHERE id=NEW.equipment_id;
    IF v.categorie = 'storing' THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('storing', 'kritiek', format('Stilstand %s %s: %s%s%s', v.stap, v.stapnaam, v.oorzaak,
                coalesce(' (' || NEW.toelichting || ')', ''),coalesce(' [middel ' || v_equipment || ']', '')),
                v.hal, ARRAY['ploegleider'], NEW.id);
    ELSIF v.oorzaakcode = 'WACHT-KW' AND NEW.eind_op IS NULL THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('wacht_kwaliteit', 'kritiek', format('%s %s staat stil en wacht op Kwaliteit%s%s', v.stap, v.stapnaam,
                coalesce(' (' || NEW.toelichting || ')', ''),coalesce(' [middel ' || v_equipment || ']', '')),
                v.hal, ARRAY['kwaliteit','kwaliteit_meten'], NEW.id);
    END IF;
    RETURN NULL;
END $$;

ALTER FUNCTION meld_stilstand() SECURITY DEFINER;
ALTER FUNCTION meld_stilstand() SET search_path=pg_catalog,fabriek,pg_temp;
REVOKE ALL ON FUNCTION meld_stilstand(),resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text),
    resource_downtime_close(uuid,text) FROM PUBLIC;
