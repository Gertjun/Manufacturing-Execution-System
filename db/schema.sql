-- =====================================================================
-- Batch input GUI — volledig schema (PostgreSQL 16 of nieuwer)
-- Dit is altijd het schema na de laatste migratie in db/migraties/. Wijzig je het schema,
-- voeg dan ook een migratie toe; de test controleert dat beide hetzelfde opleveren.
-- Alle namen en waarden zijn fictief.
-- Uitgangspunt: niets wordt overschreven of verwijderd; correcties,
-- herbewerkingen en besluiten zijn nieuwe regels.
-- =====================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;  -- wachtwoord-hashes

DROP SCHEMA IF EXISTS fabriek CASCADE;
CREATE SCHEMA fabriek;
SET search_path = fabriek;

-- ---------------------------------------------------------------------
-- Gebruikers, operators, pc's
-- ---------------------------------------------------------------------

-- Persoonlijke accounts (ploegleider, beheerder, analist, planner) en
-- het ene gedeelde operator-account.
CREATE TABLE gebruiker (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    gebruikersnaam  text NOT NULL UNIQUE,
    rol             text NOT NULL CHECK (rol IN ('operator','ploegleider','kwaliteit','beheerder','analist','planner','scherm','productiemanager')),
    wachtwoord_hash text,                      -- bcrypt via pgcrypto
    actief          boolean NOT NULL DEFAULT true,
    gedeeld         boolean NOT NULL DEFAULT false,  -- het oude gedeelde operatoraccount: kiest een naam (D6, vervalt met D53)
    -- Het wachtwoord is tijdelijk (gekozen door de beheerder): bij de volgende inlog eerst een eigen
    -- wachtwoord kiezen (sinds migratie 0025, #76, D61).
    wachtwoord_wijzigen boolean NOT NULL DEFAULT false
);

-- Controleert een login; geeft id en rol terug, of niets.
CREATE FUNCTION controleer_login(p_naam text, p_wachtwoord text)
RETURNS TABLE (id uuid, rol text) LANGUAGE sql STABLE AS $$
    SELECT g.id, g.rol FROM fabriek.gebruiker g
     WHERE g.gebruikersnaam = p_naam AND g.actief
       AND g.wachtwoord_hash = public.crypt(p_wachtwoord, g.wachtwoord_hash)
$$;

-- Namenlijst waaruit operators na het inloggen kiezen.
CREATE TABLE operator (
    id      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    naam    text NOT NULL UNIQUE,
    actief  boolean NOT NULL DEFAULT true,
    gebruiker_id uuid UNIQUE REFERENCES gebruiker(id)  -- eigen account van deze persoon (D53); leeg = alleen een naam
);

CREATE TABLE pc (
    id        uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    naam      text NOT NULL UNIQUE,          -- bv. PC-07
    locatie   text,
    actief    boolean NOT NULL DEFAULT true
);

-- ---------------------------------------------------------------------
-- Configuratie: processtappen en velden
-- ---------------------------------------------------------------------

CREATE TABLE processtap (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code         text NOT NULL UNIQUE,         -- PS1 .. PS18
    naam         text NOT NULL,                -- Process Step 1 ..
    volgorde     int  NOT NULL UNIQUE CHECK (volgorde > 0),
    niveau       text NOT NULL CHECK (niveau IN ('batch','lot')),
    is_lot_stap  boolean NOT NULL DEFAULT false,
    actief       boolean NOT NULL DEFAULT true,
    -- Keuringsstap (sinds 0.51.0, #80): tussenkeuring (TK) of eindkeuring (EK), alleen Kwaliteit meet en beslist.
    soort        text NOT NULL DEFAULT 'proces' CHECK (soort IN ('proces','keuring')),
    CHECK (NOT is_lot_stap OR niveau = 'lot'),
    CONSTRAINT processtap_keuring_geen_lotstap CHECK (NOT (soort = 'keuring' AND is_lot_stap))
);
-- Precies één (actieve) lot-stap.
CREATE UNIQUE INDEX processtap_een_lot_stap ON processtap (is_lot_stap) WHERE is_lot_stap AND actief;

-- Optioneel: welke stappen in de keuzelijst van een pc staan.
CREATE TABLE pc_stap (
    pc_id          uuid NOT NULL REFERENCES pc(id),
    processtap_id  uuid NOT NULL REFERENCES processtap(id),
    PRIMARY KEY (pc_id, processtap_id)
);

CREATE TABLE veld (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    processtap_id     uuid NOT NULL REFERENCES processtap(id),
    code              text NOT NULL UNIQUE,     -- S3.2; nooit hergebruikt
    naam              text NOT NULL,
    soort             text NOT NULL CHECK (soort IN ('procesparameter','gewicht','overig')),
    eenheid           text,
    grens_min         numeric,
    grens_max         numeric,
    tolerantie        numeric CHECK (tolerantie IS NULL OR tolerantie >= 0),
    tolerantie_soort  text NOT NULL DEFAULT 'absoluut' CHECK (tolerantie_soort IN ('absoluut','procent')),
    volgnummer        int  NOT NULL,
    verplicht         boolean NOT NULL DEFAULT true,
    actief            boolean NOT NULL DEFAULT true,
    op_certificaat    boolean NOT NULL DEFAULT false,   -- sinds migratie 0010
    decimalen         smallint CHECK (decimalen BETWEEN 0 AND 6),   -- sinds migratie 0015; leeg = automatisch
    -- Wie meet (sinds migratie 0022, #64): de operator, of Kwaliteit na het afronden van de stap.
    gemeten_door      text NOT NULL DEFAULT 'productie' CHECK (gemeten_door IN ('productie','kwaliteit')),
    UNIQUE (processtap_id, volgnummer),
    CHECK (grens_min IS NULL OR grens_max IS NULL OR grens_min <= grens_max),
    CHECK (tolerantie IS NULL OR soort = 'procesparameter')
);

-- Wijzigingslogboek voor configuratie.
CREATE TABLE config_log (
    id          bigserial PRIMARY KEY,
    tabel       text NOT NULL,
    record_id   uuid NOT NULL,
    actie       text NOT NULL,
    oud         jsonb,
    nieuw       jsonb,
    gewijzigd_door text NOT NULL DEFAULT coalesce(current_setting('fabriek.gebruiker', true), 'onbekend'),
    gewijzigd_op   timestamptz NOT NULL DEFAULT now()
);

-- Logt elke wijziging in de configuratie: stappen, velden, accounts, operators,
-- pc's en welke stappen een pc bedient. Wachtwoord-hashes komen nooit in het logboek.
CREATE FUNCTION log_config() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_oud   jsonb;
    v_nieuw jsonb;
BEGIN
    IF TG_OP = 'DELETE' AND TG_TABLE_NAME NOT IN ('pc_stap', 'product_stap', 'veld_product', 'capaciteit_stap', 'specificatie', 'specificatie_regel') THEN
        RAISE EXCEPTION 'Configuratie wordt niet verwijderd; zet % op inactief', TG_TABLE_NAME;
    END IF;
    IF TG_OP <> 'INSERT' THEN v_oud := to_jsonb(OLD) - 'wachtwoord_hash'; END IF;
    IF TG_OP <> 'DELETE' THEN v_nieuw := to_jsonb(NEW) - 'wachtwoord_hash'; END IF;
    IF TG_TABLE_NAME = 'gebruiker' AND TG_OP = 'UPDATE' THEN
        IF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash THEN
            v_nieuw := v_nieuw || '{"wachtwoord": "gewijzigd"}';
        END IF;
    END IF;
    INSERT INTO config_log (tabel, record_id, actie, oud, nieuw, gewijzigd_door)
    VALUES (TG_TABLE_NAME,
            coalesce((coalesce(v_nieuw, v_oud) ->> 'id')::uuid, (coalesce(v_nieuw, v_oud) ->> 'pc_id')::uuid,
                     (coalesce(v_nieuw, v_oud) ->> 'product_id')::uuid),
            TG_OP, v_oud, v_nieuw,
            coalesce(current_setting('fabriek.gebruiker', true), 'onbekend'));
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER processtap_log BEFORE INSERT OR UPDATE OR DELETE ON processtap
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER veld_log BEFORE INSERT OR UPDATE OR DELETE ON veld
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER gebruiker_log BEFORE INSERT OR UPDATE OR DELETE ON gebruiker
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER operator_log BEFORE INSERT OR UPDATE OR DELETE ON operator
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER pc_log BEFORE INSERT OR UPDATE OR DELETE ON pc
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER pc_stap_log BEFORE INSERT OR DELETE ON pc_stap
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Er blijft altijd minstens één actieve beheerder over.
CREATE FUNCTION bewaak_beheerder() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.rol = 'beheerder' AND OLD.actief AND (NEW.rol <> 'beheerder' OR NOT NEW.actief)
       AND NOT EXISTS (SELECT 1 FROM gebruiker WHERE rol = 'beheerder' AND actief AND id <> OLD.id) THEN
        RAISE EXCEPTION 'Er moet minstens één actieve beheerder overblijven';
    END IF;
    IF NEW.gebruikersnaam <> OLD.gebruikersnaam THEN
        RAISE EXCEPTION 'Een gebruikersnaam verandert niet; maak een nieuw account';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER gebruiker_beheerder BEFORE UPDATE ON gebruiker
    FOR EACH ROW EXECUTE FUNCTION bewaak_beheerder();

-- Codes zijn vast: een veld of stap krijgt nooit een andere code.
CREATE FUNCTION code_vast() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.code <> OLD.code THEN
        RAISE EXCEPTION 'Code % mag niet veranderen', OLD.code;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER processtap_code_vast BEFORE UPDATE ON processtap FOR EACH ROW EXECUTE FUNCTION code_vast();
CREATE TRIGGER veld_code_vast       BEFORE UPDATE ON veld       FOR EACH ROW EXECUTE FUNCTION code_vast();

-- ---------------------------------------------------------------------
-- Productie: batches en lots
-- ---------------------------------------------------------------------

CREATE TABLE lot (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    lotnummer      text NOT NULL UNIQUE CHECK (lotnummer ~ '^L-[0-9]{4}-[0-9]{4}$'),
    status         text NOT NULL DEFAULT 'in_productie' CHECK (status IN ('in_productie','gereed','geblokkeerd')),
    aangemaakt_op  timestamptz NOT NULL DEFAULT now()
);

-- Producten (configuratie, door de planner beheerd; sinds migratie 0003)
CREATE TABLE product (
    id      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code    text NOT NULL UNIQUE CHECK (code ~ '^[A-Za-z0-9._-]{1,20}$'),
    naam    text NOT NULL,
    actief  boolean NOT NULL DEFAULT true
);
CREATE TRIGGER product_log BEFORE INSERT OR UPDATE OR DELETE ON product
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Route per product (sinds migratie 0018, D55): welke stappen een product doorloopt, in welke volgorde.
-- Een product zonder regels hier volgt de standaardroute: alle actieve stappen.
CREATE TABLE product_stap (
    product_id     uuid NOT NULL REFERENCES product(id),
    processtap_id  uuid NOT NULL REFERENCES processtap(id),
    plek           int  NOT NULL CHECK (plek > 0),
    PRIMARY KEY (product_id, processtap_id),
    UNIQUE (product_id, plek)
);
CREATE TRIGGER product_stap_log BEFORE INSERT OR UPDATE OR DELETE ON product_stap
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE TABLE batch (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batchnummer      text NOT NULL UNIQUE CHECK (batchnummer ~ '^B-[0-9]{4}-[0-9]{4}$'),
    bron             text NOT NULL DEFAULT 'operator' CHECK (bron IN ('operator','planner')),
    status           text NOT NULL DEFAULT 'in_productie'
                     CHECK (status IN ('gepland','in_productie','in_beoordeling','in_lot','afgekeurd','vervallen')),
    lot_id           uuid REFERENCES lot(id),
    aangemaakt_op    timestamptz NOT NULL DEFAULT now(),
    aangemaakt_door  uuid REFERENCES operator(id),
    geplande_dag     date,
    volgorde         int CHECK (volgorde > 0),
    product_id       uuid REFERENCES product(id),
    opmerking        text,
    gepland_door     uuid REFERENCES gebruiker(id),
    gestart_op       timestamptz,
    vervallen_reden  text,
    CHECK ((status = 'in_lot') = (lot_id IS NOT NULL)),
    CONSTRAINT batch_gepland_door_planner CHECK (status NOT IN ('gepland','vervallen') OR bron = 'planner'),
    CONSTRAINT batch_planner_heeft_dag CHECK (bron <> 'planner' OR geplande_dag IS NOT NULL),
    CONSTRAINT batch_vervallen_reden CHECK ((status = 'vervallen') = (vervallen_reden IS NOT NULL))
);
CREATE INDEX batch_lot ON batch (lot_id);
CREATE INDEX batch_status ON batch (status);
CREATE INDEX batch_geplande_dag ON batch (geplande_dag);

-- Besluiten over een batch:
--   in_beoordeling – ploegleider of kwaliteit; de batch kan dan niet verder
--   vrijgegeven    – keurresultaat OK, alleen kwaliteit; door naar de volgende stap
--   afgekeurd      – keurresultaat NOK, alleen kwaliteit; batch wordt afgevoerd
--   herbewerken    – keurresultaat herbewerken, alleen kwaliteit; terug naar een eerdere stap (sinds 0021)
CREATE TABLE batch_besluit (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id       uuid NOT NULL REFERENCES batch(id),
    besluit        text NOT NULL CHECK (besluit IN ('in_beoordeling','vrijgegeven','afgekeurd','herbewerken')),
    reden          text NOT NULL CHECK (length(trim(reden)) > 0),
    besloten_door  uuid NOT NULL REFERENCES gebruiker(id),
    besloten_op    timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION verwerk_batch_besluit() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_rol    text;
    v_status text;
BEGIN
    SELECT rol INTO v_rol FROM gebruiker WHERE id = NEW.besloten_door AND actief;
    IF NEW.besluit = 'in_beoordeling' AND (v_rol IS NULL OR v_rol NOT IN ('ploegleider','kwaliteit','productiemanager')) THEN
        RAISE EXCEPTION 'Alleen een ploegleider, de productiemanager of Kwaliteit mag een batch in beoordeling zetten';
    END IF;
    -- herbewerken (sinds 0021): het derde keurresultaat; maak_herbewerking() legt het vast.
    IF NEW.besluit IN ('vrijgegeven','afgekeurd','herbewerken') AND (v_rol IS NULL OR v_rol <> 'kwaliteit') THEN
        RAISE EXCEPTION 'Alleen Kwaliteit mag het keurresultaat (OK/NOK) invoeren';
    END IF;

    SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id FOR UPDATE;
    IF v_status IN ('in_lot','afgekeurd') THEN
        RAISE EXCEPTION 'Batch heeft status %; geen besluit meer mogelijk', v_status;
    END IF;
    IF NEW.besluit = 'in_beoordeling' AND v_status <> 'in_productie' THEN
        RAISE EXCEPTION 'Alleen een batch in productie kan in beoordeling (nu: %)', v_status;
    END IF;
    IF NEW.besluit IN ('vrijgegeven','afgekeurd','herbewerken') AND v_status <> 'in_beoordeling' THEN
        RAISE EXCEPTION 'Een keurresultaat kan alleen na "in beoordeling" (nu: %)', v_status;
    END IF;

    UPDATE batch SET status = CASE NEW.besluit
        WHEN 'in_beoordeling' THEN 'in_beoordeling'
        WHEN 'vrijgegeven'    THEN 'in_productie'
        WHEN 'herbewerken'    THEN 'in_productie'
        WHEN 'afgekeurd'      THEN 'afgekeurd' END
    WHERE id = NEW.batch_id;

    -- NOK: een stap die nog open stond wordt afgebroken, met de reden erbij.
    IF NEW.besluit = 'afgekeurd' THEN
        UPDATE stapregistratie
           SET status = 'afgebroken', afgerond_op = clock_timestamp(),
               reden = 'Batch afgekeurd: ' || NEW.reden
         WHERE batch_id = NEW.batch_id AND status = 'open';
        -- Wat nog op Kwaliteit wachtte, is ook afgekeurd (sinds 0022).
        UPDATE keuring k SET status = 'afgekeurd', besloten_door = NEW.besloten_door, besloten_op = now(), reden = NEW.reden
          FROM stapregistratie r WHERE r.id = k.stapregistratie_id AND r.batch_id = NEW.batch_id AND k.status = 'open';
        -- Een herbewerking die nog niet gestart is, vervalt (sinds 0021).
        UPDATE herbewerking
           SET status = 'ingetrokken', ingetrokken_door = NEW.besloten_door, ingetrokken_op = now(),
               ingetrokken_reden = 'Batch afgekeurd: ' || NEW.reden
         WHERE batch_id = NEW.batch_id AND status = 'open';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER batch_besluit_verwerk BEFORE INSERT ON batch_besluit
    FOR EACH ROW EXECUTE FUNCTION verwerk_batch_besluit();

-- Grenzen en tolerantie per product (sinds migratie 0019, D55). Een regel hier vervangt voor dat product
-- alle vier de waarden van het veld (leeg = geen grens). Zonder regel gelden de grenzen van het veld.
CREATE TABLE veld_product (
    veld_id           uuid NOT NULL REFERENCES veld(id),
    product_id        uuid NOT NULL REFERENCES product(id),
    grens_min         numeric,
    grens_max         numeric,
    tolerantie        numeric CHECK (tolerantie IS NULL OR tolerantie >= 0),
    tolerantie_soort  text NOT NULL DEFAULT 'absoluut' CHECK (tolerantie_soort IN ('absoluut','procent')),
    PRIMARY KEY (veld_id, product_id),
    CHECK (grens_min IS NULL OR grens_max IS NULL OR grens_min <= grens_max)
);
CREATE INDEX veld_product_product ON veld_product (product_id);
CREATE TRIGGER veld_product_log BEFORE INSERT OR UPDATE OR DELETE ON veld_product
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE FUNCTION controleer_veld_product() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.tolerantie IS NOT NULL AND (SELECT soort FROM veld WHERE id = NEW.veld_id) <> 'procesparameter' THEN
        RAISE EXCEPTION 'Alleen een procesparameter heeft een tolerantie';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER veld_product_controle BEFORE INSERT OR UPDATE ON veld_product
    FOR EACH ROW EXECUTE FUNCTION controleer_veld_product();

-- Specificatie per product en keuringsstap (sinds 0.51.0, #80, D73): waar het product in een tussenkeuring (TK) of
-- de eindkeuring (EK) aan moet voldoen, met een versie. Een nieuwe versie begint als concept en geldt pas na
-- vaststellen; de vorige vervalt dan. Per product en stap hoogstens één concept en één geldige versie.
CREATE TABLE specificatie (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id        uuid NOT NULL REFERENCES product(id),
    processtap_id     uuid NOT NULL REFERENCES processtap(id),
    versie            int  NOT NULL CHECK (versie > 0),
    status            text NOT NULL DEFAULT 'concept' CHECK (status IN ('concept','vastgesteld','vervallen')),
    opmerking         text CHECK (opmerking IS NULL OR length(opmerking) <= 500),
    aangemaakt_door   uuid REFERENCES gebruiker(id),
    aangemaakt_op     timestamptz NOT NULL DEFAULT now(),
    vastgesteld_door  uuid REFERENCES gebruiker(id),
    vastgesteld_op    timestamptz,
    UNIQUE (product_id, processtap_id, versie),
    CHECK ((status = 'concept') = (vastgesteld_op IS NULL))
);
CREATE UNIQUE INDEX specificatie_een_geldig ON specificatie (product_id, processtap_id) WHERE status = 'vastgesteld';
CREATE UNIQUE INDEX specificatie_een_concept ON specificatie (product_id, processtap_id) WHERE status = 'concept';
CREATE TRIGGER specificatie_log BEFORE INSERT OR UPDATE OR DELETE ON specificatie
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Per veld van de keuringsstap het minimum en/of maximum.
CREATE TABLE specificatie_regel (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    specificatie_id  uuid NOT NULL REFERENCES specificatie(id) ON DELETE CASCADE,
    veld_id          uuid NOT NULL REFERENCES veld(id),
    grens_min        numeric,
    grens_max        numeric,
    UNIQUE (specificatie_id, veld_id),
    CHECK (grens_min IS NOT NULL OR grens_max IS NOT NULL),
    CHECK (grens_min IS NULL OR grens_max IS NULL OR grens_min <= grens_max)
);
CREATE TRIGGER specificatie_regel_log BEFORE INSERT OR UPDATE OR DELETE ON specificatie_regel
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Alleen voor een keuringsstap; product, stap en versie liggen vast; alleen concept → vastgesteld → vervallen;
-- alleen een concept mag weg.
CREATE FUNCTION bewaak_specificatie() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NOT EXISTS (SELECT 1 FROM processtap WHERE id = NEW.processtap_id AND soort = 'keuring') THEN
            RAISE EXCEPTION 'Een specificatie hoort bij een keuringsstap';
        END IF;
        IF NEW.status <> 'concept' AND NEW.vastgesteld_op IS NULL THEN
            RAISE EXCEPTION 'Een nieuwe specificatie begint als concept';
        END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'concept' THEN
            RAISE EXCEPTION 'Alleen een concept kan weg; een vastgestelde specificatie blijft bewaard';
        END IF;
        RETURN OLD;
    END IF;
    IF (NEW.product_id, NEW.processtap_id, NEW.versie) IS DISTINCT FROM (OLD.product_id, OLD.processtap_id, OLD.versie) THEN
        RAISE EXCEPTION 'Product, stap en versie van een specificatie liggen vast';
    END IF;
    IF NEW.status <> OLD.status AND NOT ((OLD.status = 'concept' AND NEW.status = 'vastgesteld')
                                         OR (OLD.status = 'vastgesteld' AND NEW.status = 'vervallen')) THEN
        RAISE EXCEPTION 'Een specificatie gaat van concept naar vastgesteld naar vervallen';
    END IF;
    IF OLD.status <> 'concept' AND (NEW.opmerking IS DISTINCT FROM OLD.opmerking OR NEW.vastgesteld_op IS DISTINCT FROM OLD.vastgesteld_op
                                    OR NEW.vastgesteld_door IS DISTINCT FROM OLD.vastgesteld_door) THEN
        RAISE EXCEPTION 'Een vastgestelde specificatie verandert niet; maak een nieuwe versie';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER specificatie_bewaak BEFORE INSERT OR UPDATE OR DELETE ON specificatie
    FOR EACH ROW EXECUTE FUNCTION bewaak_specificatie();

-- Regels alleen in een concept, en alleen voor velden van die keuringsstap.
CREATE FUNCTION bewaak_specificatie_regel() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_spec specificatie%ROWTYPE;
BEGIN
    SELECT * INTO v_spec FROM specificatie WHERE id = CASE WHEN TG_OP = 'DELETE' THEN OLD.specificatie_id ELSE NEW.specificatie_id END;
    IF NOT FOUND THEN  -- het concept zelf gaat weg (ON DELETE CASCADE)
        RETURN OLD;
    END IF;
    IF v_spec.status <> 'concept' THEN
        RAISE EXCEPTION 'Een vastgestelde specificatie verandert niet; maak een nieuwe versie';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF NOT EXISTS (SELECT 1 FROM veld WHERE id = NEW.veld_id AND processtap_id = v_spec.processtap_id) THEN
        RAISE EXCEPTION 'Dit veld hoort niet bij de keuringsstap van de specificatie';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER specificatie_regel_bewaak BEFORE INSERT OR UPDATE OR DELETE ON specificatie_regel
    FOR EACH ROW EXECUTE FUNCTION bewaak_specificatie_regel();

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

-- Een concept vaststellen: geldt vanaf nu, de vorige versie vervalt.
CREATE FUNCTION stel_specificatie_vast(p_spec uuid, p_door uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_spec specificatie%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_door AND actief AND rol IN ('kwaliteit', 'beheerder')) THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de beheerder beheert specificaties';
    END IF;
    SELECT * INTO v_spec FROM specificatie WHERE id = p_spec FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende specificatie'; END IF;
    IF v_spec.status <> 'concept' THEN RAISE EXCEPTION 'Alleen een concept kan worden vastgesteld'; END IF;
    IF NOT EXISTS (SELECT 1 FROM specificatie_regel WHERE specificatie_id = p_spec) THEN
        RAISE EXCEPTION 'Een specificatie heeft minstens één eigenschap met een minimum of maximum';
    END IF;
    UPDATE specificatie SET status = 'vervallen'
     WHERE product_id = v_spec.product_id AND processtap_id = v_spec.processtap_id AND status = 'vastgesteld';
    UPDATE specificatie SET status = 'vastgesteld', vastgesteld_door = p_door, vastgesteld_op = clock_timestamp() WHERE id = p_spec;
END $$;

-- De grenzen die voor een veld gelden bij een product (NULL = geen product: de grenzen van het veld).
-- Staat het veld in de geldige specificatie van het product (sinds 0.51.0, #80), dan gelden die grenzen, zonder tolerantie.
CREATE FUNCTION grenzen_van(p_veld uuid, p_product uuid)
RETURNS TABLE (grens_min numeric, grens_max numeric, tolerantie numeric, tolerantie_soort text) LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN sp.veld_id IS NOT NULL THEN sp.grens_min WHEN vp.veld_id IS NULL THEN v.grens_min ELSE vp.grens_min END,
           CASE WHEN sp.veld_id IS NOT NULL THEN sp.grens_max WHEN vp.veld_id IS NULL THEN v.grens_max ELSE vp.grens_max END,
           CASE WHEN sp.veld_id IS NOT NULL THEN NULL WHEN vp.veld_id IS NULL THEN v.tolerantie ELSE vp.tolerantie END,
           CASE WHEN sp.veld_id IS NOT NULL THEN 'absoluut' WHEN vp.veld_id IS NULL THEN v.tolerantie_soort ELSE vp.tolerantie_soort END
      FROM veld v LEFT JOIN veld_product vp ON vp.veld_id = v.id AND vp.product_id = p_product
      LEFT JOIN LATERAL (SELECT r.veld_id, r.grens_min, r.grens_max FROM specificatie_regel r JOIN specificatie x ON x.id = r.specificatie_id
                          WHERE r.veld_id = v.id AND x.product_id = p_product AND x.status = 'vastgesteld') sp ON true
     WHERE v.id = p_veld
$$;

-- In een keuringsstap meet alleen Kwaliteit (#80).
CREATE FUNCTION controleer_keuringsveld() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.gemeten_door <> 'kwaliteit' AND EXISTS (SELECT 1 FROM processtap WHERE id = NEW.processtap_id AND soort = 'keuring') THEN
        RAISE EXCEPTION 'Veld % hoort bij een keuringsstap; dat meet Kwaliteit', NEW.code;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER veld_keuring BEFORE INSERT OR UPDATE ON veld
    FOR EACH ROW EXECUTE FUNCTION controleer_keuringsveld();
CREATE FUNCTION controleer_stapsoort() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.soort = 'keuring' AND EXISTS (SELECT 1 FROM veld WHERE processtap_id = NEW.id AND gemeten_door <> 'kwaliteit') THEN
        RAISE EXCEPTION 'Stap % heeft velden van Productie; een keuringsstap meet alleen Kwaliteit', NEW.code;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER processtap_soort BEFORE INSERT OR UPDATE ON processtap
    FOR EACH ROW EXECUTE FUNCTION controleer_stapsoort();

-- ---------------------------------------------------------------------
-- Stapregistraties
-- ---------------------------------------------------------------------

CREATE TABLE stapregistratie (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    processtap_id       uuid NOT NULL REFERENCES processtap(id),
    batch_id            uuid REFERENCES batch(id),
    lot_id              uuid REFERENCES lot(id),
    poging              int  NOT NULL CHECK (poging >= 1),
    herbewerking_start  boolean NOT NULL DEFAULT false,
    reden               text,
    pc_id               uuid NOT NULL REFERENCES pc(id),
    operator_id         uuid NOT NULL REFERENCES operator(id),
    gestart_op          timestamptz NOT NULL DEFAULT clock_timestamp(),
    afgerond_op         timestamptz,
    -- afgebroken: de batch werd afgekeurd terwijl deze stap open stond
    status              text NOT NULL DEFAULT 'open' CHECK (status IN ('open','afgerond','afgebroken')),
    -- Aankomst op de server (sinds migratie 0011; leeg bij oudere regels). gestart_op en afgerond_op
    -- zijn het moment op het apparaat.
    gestart_ontvangen_op  timestamptz DEFAULT clock_timestamp(),
    afgerond_ontvangen_op timestamptz,
    -- Product van de batch of het lot bij de start (sinds migratie 0019, D55): voor grenzen en analyses per product.
    product_id          uuid REFERENCES product(id),
    -- Wie de stap afrondde en op welke pc (sinds migratie 0023, #55): kan een ander zijn dan wie startte
    -- (ploegwissel). Leeg bij stappen van vóór 0023 en bij open stappen.
    afgerond_door       uuid REFERENCES operator(id),
    afgerond_pc_id      uuid REFERENCES pc(id),
    -- Nageleverd van papier (sinds migratie 0024, #75, D60): wie het nainvoerde, waarom en wanneer.
    -- gestart_op en afgerond_op zijn dan de tijden van het papier.
    nageleverd_door     uuid REFERENCES gebruiker(id),
    nageleverd_reden    text,
    nageleverd_op       timestamptz,
    CHECK ((batch_id IS NULL) <> (lot_id IS NULL)),
    CHECK (NOT herbewerking_start OR length(trim(coalesce(reden,''))) > 0),
    CHECK ((status <> 'open') = (afgerond_op IS NOT NULL)),
    CHECK ((nageleverd_door IS NULL) = (nageleverd_reden IS NULL))
);
CREATE UNIQUE INDEX stapreg_uniek_batch ON stapregistratie (processtap_id, batch_id, poging) WHERE batch_id IS NOT NULL;
CREATE UNIQUE INDEX stapreg_uniek_lot   ON stapregistratie (processtap_id, lot_id, poging)   WHERE lot_id IS NOT NULL;
-- Voor de geschiedenis van een batch of lot, de werkvoorraad en de doorlooptijden.
CREATE INDEX stapreg_batch ON stapregistratie (batch_id, afgerond_op) WHERE batch_id IS NOT NULL;
CREATE INDEX stapreg_lot   ON stapregistratie (lot_id, afgerond_op)   WHERE lot_id IS NOT NULL;

-- Herbewerkingen (sinds migratie 0021, #61): Kwaliteit of de productiemanager besluit dat een batch of lot
-- terug moet naar een eerdere stap. De operator start de opdracht in die stap; daarna doorloopt de batch
-- of het lot alle volgende stappen opnieuw. aangemaakt_door leeg = zonder opdracht gestart (een ouder
-- invoerscherm, of van vóór 0021).
CREATE TABLE herbewerking (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id            uuid REFERENCES batch(id),
    lot_id              uuid REFERENCES lot(id),
    processtap_id       uuid NOT NULL REFERENCES processtap(id),
    reden               text NOT NULL CHECK (length(trim(reden)) > 0),
    status              text NOT NULL DEFAULT 'open' CHECK (status IN ('open','gestart','ingetrokken')),
    aangemaakt_door     uuid REFERENCES gebruiker(id),
    aangemaakt_op       timestamptz NOT NULL DEFAULT now(),
    stapregistratie_id  uuid UNIQUE REFERENCES stapregistratie(id),
    ingetrokken_door    uuid REFERENCES gebruiker(id),
    ingetrokken_op      timestamptz,
    ingetrokken_reden   text,
    CHECK ((batch_id IS NULL) <> (lot_id IS NULL)),
    CHECK ((status = 'gestart') = (stapregistratie_id IS NOT NULL)),
    CHECK ((status = 'ingetrokken') = (ingetrokken_reden IS NOT NULL))
);
-- Per batch of lot hoogstens één opdracht die nog niet gestart is.
CREATE UNIQUE INDEX herbewerking_open_batch ON herbewerking (batch_id) WHERE status = 'open' AND batch_id IS NOT NULL;
CREATE UNIQUE INDEX herbewerking_open_lot   ON herbewerking (lot_id)   WHERE status = 'open' AND lot_id IS NOT NULL;
CREATE INDEX herbewerking_tijd ON herbewerking (aangemaakt_op);

-- Keuring door Kwaliteit (sinds migratie 0022, #64): een stap met velden die Kwaliteit meet. Na het afronden
-- door de operator wacht de batch of het lot op Kwaliteit: meten en dan vrijgeven, herbewerken of afkeuren.
-- Pas na de vrijgave telt de stap als gedaan en kan de volgende stap starten.
CREATE TABLE keuring (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id  uuid NOT NULL UNIQUE REFERENCES stapregistratie(id),
    status              text NOT NULL DEFAULT 'open' CHECK (status IN ('open','vrijgegeven','herbewerken','afgekeurd')),
    aangemaakt_op       timestamptz NOT NULL DEFAULT now(),
    besloten_door       uuid REFERENCES gebruiker(id),
    besloten_op         timestamptz,
    reden               text,
    herbewerking_id     uuid REFERENCES herbewerking(id),
    CHECK ((status = 'open') = (besloten_op IS NULL)),
    CHECK (status NOT IN ('herbewerken','afgekeurd') OR length(trim(coalesce(reden, ''))) > 0)
);
CREATE INDEX keuring_open ON keuring (aangemaakt_op) WHERE status = 'open';

-- Meet Kwaliteit iets in deze stap (sinds 0022)?
CREATE FUNCTION stap_meet_kwaliteit(p_stap uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM veld WHERE processtap_id = p_stap AND actief AND gemeten_door = 'kwaliteit')
        OR EXISTS (SELECT 1 FROM processtap WHERE id = p_stap AND soort = 'keuring')
$$;
CREATE INDEX stapreg_open  ON stapregistratie (processtap_id)         WHERE status = 'open';
CREATE INDEX stapreg_afgerond ON stapregistratie (afgerond_op);
CREATE INDEX stapreg_product ON stapregistratie (product_id);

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

-- Hoort de stap bij de route van het product?
CREATE FUNCTION in_route(p_product uuid, p_stap uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM route(p_product) r WHERE r.processtap_id = p_stap)
$$;

-- De vorige stap van hetzelfde niveau in de route (NULL bij de eerste).
CREATE FUNCTION route_vorige(p_product uuid, p_stap uuid) RETURNS uuid LANGUAGE sql STABLE AS $$
    WITH r AS (SELECT r.processtap_id, r.plek, s.niveau FROM route(p_product) r JOIN processtap s ON s.id = r.processtap_id)
    SELECT v.processtap_id FROM r v JOIN r deze ON deze.processtap_id = p_stap
     WHERE v.niveau = deze.niveau AND v.plek < deze.plek
     ORDER BY v.plek DESC LIMIT 1
$$;

-- De eerste of laatste stap van een niveau ('batch' of 'lot') in de route.
CREATE FUNCTION route_eerste(p_product uuid, p_niveau text) RETURNS uuid LANGUAGE sql STABLE AS $$
    SELECT r.processtap_id FROM route(p_product) r JOIN processtap s ON s.id = r.processtap_id
     WHERE s.niveau = p_niveau ORDER BY r.plek LIMIT 1
$$;
CREATE FUNCTION route_laatste(p_product uuid, p_niveau text) RETURNS uuid LANGUAGE sql STABLE AS $$
    SELECT r.processtap_id FROM route(p_product) r JOIN processtap s ON s.id = r.processtap_id
     WHERE s.niveau = p_niveau ORDER BY r.plek DESC LIMIT 1
$$;

-- Het product van een lot: dat van zijn batches (een lot bestaat uit batches van één product).
CREATE FUNCTION lot_product(p_lot uuid) RETURNS uuid LANGUAGE sql STABLE AS $$
    SELECT product_id FROM batch WHERE lot_id = p_lot ORDER BY batchnummer LIMIT 1
$$;

-- Is deze batchstap gedaan (sinds migratie 0021)? Er is een afgeronde registratie, en geen herbewerking
-- die daarna begon bij deze stap of eerder in de route. Volgorde op de aankomst op de server, zodat
-- verschillende klokken op de pc's niet meetellen (ouder dan 0011: het moment op het apparaat).
CREATE FUNCTION batch_stap_gedaan(p_batch uuid, p_stap uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
    WITH rt AS (SELECT r.processtap_id, r.plek FROM batch b CROSS JOIN LATERAL route(b.product_id) r WHERE b.id = p_batch)
    SELECT EXISTS (
        SELECT 1 FROM stapregistratie x
         WHERE x.batch_id = p_batch AND x.processtap_id = p_stap AND x.status = 'afgerond'
           AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = x.id AND k.status <> 'vrijgegeven')   -- sinds 0022
           AND NOT EXISTS (
               SELECT 1 FROM stapregistratie h JOIN rt ON rt.processtap_id = h.processtap_id
                WHERE h.batch_id = p_batch AND h.herbewerking_start AND h.id <> x.id
                  AND rt.plek <= (SELECT plek FROM rt WHERE processtap_id = p_stap)
                  AND coalesce(h.gestart_ontvangen_op, h.gestart_op) > coalesce(x.gestart_ontvangen_op, x.gestart_op)))
$$;

-- Heeft de batch alle batchstappen van zijn route gedaan, zonder herbewerking die nog moet starten? (De status controleert de aanroeper.)
CREATE FUNCTION batch_klaar_voor_lot(p_batch uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT NOT EXISTS (
        SELECT 1 FROM batch b
          CROSS JOIN LATERAL route(b.product_id) r
          JOIN processtap s ON s.id = r.processtap_id AND s.niveau = 'batch'
         WHERE b.id = p_batch
           AND NOT batch_stap_gedaan(b.id, s.id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = p_batch AND h.status = 'open')
$$;

-- Eerste en laatste stappen per product, voor de analyses (NULL = batches zonder product).
CREATE VIEW route_grenzen AS
SELECT p.id AS product_id,
       route_eerste(p.id, 'batch')  AS eerste_batchstap,
       route_laatste(p.id, 'batch') AS laatste_batchstap,
       route_laatste(p.id, 'lot')   AS laatste_lotstap
  FROM product p
UNION ALL
SELECT NULL, route_eerste(NULL, 'batch'), route_laatste(NULL, 'batch'), route_laatste(NULL, 'lot');

-- Een eigen route moet kloppen: minstens één batchstap, de lotstap erin, en eerst de batchstappen,
-- dan de lotstap, dan de lotstappen.
CREATE FUNCTION controleer_route(p_product uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_code     text := (SELECT code FROM product WHERE id = p_product);
    v_lotstap  processtap%ROWTYPE;
    v_plek     int;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM product_stap WHERE product_id = p_product) THEN RETURN; END IF;
    SELECT * INTO v_lotstap FROM processtap WHERE is_lot_stap AND actief;
    SELECT plek INTO v_plek FROM product_stap WHERE product_id = p_product AND processtap_id = v_lotstap.id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'De route van % moet de lotstap % bevatten', v_code, v_lotstap.code;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM product_stap ps JOIN processtap s ON s.id = ps.processtap_id
                    WHERE ps.product_id = p_product AND s.niveau = 'batch' AND s.actief) THEN
        RAISE EXCEPTION 'De route van % heeft minstens één batchstap nodig', v_code;
    END IF;
    IF EXISTS (SELECT 1 FROM product_stap ps JOIN processtap s ON s.id = ps.processtap_id
                WHERE ps.product_id = p_product
                  AND ((s.niveau = 'batch' AND ps.plek > v_plek) OR (s.niveau = 'lot' AND NOT s.is_lot_stap AND ps.plek < v_plek))) THEN
        RAISE EXCEPTION 'In de route van % komen eerst de batchstappen, dan de lotstap %, dan de lotstappen', v_code, v_lotstap.code;
    END IF;
END $$;

CREATE FUNCTION controleer_product_stap() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM controleer_route(CASE WHEN TG_OP = 'DELETE' THEN OLD.product_id ELSE NEW.product_id END);
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER product_stap_controle AFTER INSERT OR UPDATE OR DELETE ON product_stap
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION controleer_product_stap();

-- Route van een product vastleggen: de stapcodes in volgorde. Leeg of NULL = de standaardroute (alle stappen).
CREATE FUNCTION zet_route(p_product uuid, p_stappen text[]) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_onbekend text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM product WHERE id = p_product) THEN
        RAISE EXCEPTION 'Onbekend product';
    END IF;
    IF (SELECT count(DISTINCT x) FROM unnest(coalesce(p_stappen, '{}')) x) <> cardinality(coalesce(p_stappen, '{}')) THEN
        RAISE EXCEPTION 'Een stap staat twee keer in de route';
    END IF;
    SELECT string_agg(x, ', ') INTO v_onbekend FROM unnest(coalesce(p_stappen, '{}')) x
     WHERE NOT EXISTS (SELECT 1 FROM processtap WHERE code = x AND actief);
    IF v_onbekend IS NOT NULL THEN
        RAISE EXCEPTION 'Onbekende of uitgezette stap: %', v_onbekend;
    END IF;
    DELETE FROM product_stap WHERE product_id = p_product;
    INSERT INTO product_stap (product_id, processtap_id, plek)
    SELECT p_product, s.id, x.n FROM unnest(coalesce(p_stappen, '{}')) WITH ORDINALITY x(code, n) JOIN processtap s ON s.code = x.code;
END $$;

-- Controleert niveau, status van batch/lot, de route en de volgorde van stappen.
CREATE FUNCTION controleer_stapregistratie() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_stap        processtap%ROWTYPE;
    v_vorige      processtap%ROWTYPE;
    v_status      text;
    v_vorige_reg  stapregistratie%ROWTYPE;
    v_deze_laatst stapregistratie%ROWTYPE;
    v_max_poging  int;
    v_product     uuid;
    v_vorige_id   uuid;
    v_opdracht    herbewerking%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF NOT v_stap.actief THEN
        RAISE EXCEPTION 'Stap % is inactief', v_stap.code;
    END IF;
    -- Een keuringsstap (sinds 0.51.0, #80) start alleen iemand van Kwaliteit.
    IF v_stap.soort = 'keuring' AND NOT EXISTS (SELECT 1 FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id
                                                 WHERE o.id = NEW.operator_id AND g.rol = 'kwaliteit') THEN
        RAISE EXCEPTION 'Stap % is een keuring; die doet Kwaliteit', v_stap.code;
    END IF;

    -- Niveau moet kloppen.
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per batch geregistreerd', v_stap.code;
    END IF;
    IF v_stap.niveau = 'lot' AND NEW.lot_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per lot geregistreerd', v_stap.code;
    END IF;

    -- Route: de stap moet bij het product van de batch of het lot horen (D55).
    v_product := CASE WHEN NEW.batch_id IS NOT NULL THEN (SELECT product_id FROM batch WHERE id = NEW.batch_id)
                      ELSE lot_product(NEW.lot_id) END;
    IF NOT in_route(v_product, v_stap.id) THEN
        RAISE EXCEPTION 'Stap % hoort niet bij de route van product %', v_stap.code, (SELECT code FROM product WHERE id = v_product);
    END IF;
    NEW.product_id := v_product;   -- vastgelegd voor grenzen en analyses per product (sinds 0019)

    -- Batchstatus.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id;
        IF v_status <> 'in_productie' THEN
            RAISE EXCEPTION 'Batch heeft status % en kan niet verder', v_status;
        END IF;
    END IF;

    -- De lot-stap wordt alleen via maak_lot() aangemaakt (poging 1).
    IF v_stap.is_lot_stap AND NEW.poging = 1 AND current_setting('fabriek.maak_lot', true) IS DISTINCT FROM 'aan' THEN
        RAISE EXCEPTION 'Gebruik maak_lot() om een lot samen te stellen';
    END IF;

    -- Volgnummer van de poging.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND batch_id = NEW.batch_id;
    ELSE
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND lot_id = NEW.lot_id;
    END IF;
    IF NEW.poging <> coalesce(v_max_poging, 0) + 1 THEN
        RAISE EXCEPTION 'Poging moet % zijn', coalesce(v_max_poging, 0) + 1;
    END IF;

    -- Een herbewerking die nog niet gestart is (sinds 0021): de batch of het lot kan alleen die stap
    -- starten, en die start is dan de herbewerking (ook vanaf een ouder invoerscherm).
    SELECT * INTO v_opdracht FROM herbewerking
     WHERE status = 'open' AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id);
    IF FOUND THEN
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN
            RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                (SELECT code FROM processtap WHERE id = v_opdracht.processtap_id);
        END IF;
        IF NOT NEW.herbewerking_start THEN
            NEW.herbewerking_start := true;
            NEW.reden := v_opdracht.reden;
        END IF;
    END IF;

    -- Wacht de batch of het lot op Kwaliteit, dan kan er niets starten (sinds 0022, #64).
    IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id)) THEN
        RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
            (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id JOIN processtap s ON s.id = x.processtap_id
              WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id) LIMIT 1);
    END IF;

    -- Herbewerking: een stap die al eens doorlopen is, zonder open stap (batch sinds 0021, D4).
    IF NEW.herbewerking_start THEN
        IF v_max_poging IS NULL THEN
            RAISE EXCEPTION 'Stap % is voor % nog niet doorlopen; geen herbewerking mogelijk', v_stap.code,
                CASE WHEN NEW.lot_id IS NULL THEN 'deze batch' ELSE 'dit lot' END;
        END IF;
        IF EXISTS (SELECT 1 FROM stapregistratie WHERE (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
            RAISE EXCEPTION '% heeft nog een open stap; rond die eerst af', CASE WHEN NEW.lot_id IS NULL THEN 'Batch' ELSE 'Lot' END;
        END IF;
        RETURN NEW;
    END IF;

    -- Niets openzetten als dezelfde stap nog open staat.
    IF EXISTS (SELECT 1 FROM stapregistratie
                WHERE processtap_id = NEW.processtap_id
                  AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
        -- Met wie startte, waar en wanneer (sinds 0023, #55): meestal startte een andere pc hem, of een pc die
        -- offline was en zijn wachtrij later stuurde. Wie hem afmaakt, opent hem bij Bezig.
        RAISE EXCEPTION 'Stap % staat nog open: gestart door %. Open hem bij Bezig om hem af te maken.', v_stap.code,
            (SELECT format('%s op %s om %s', o.naam, p.naam, to_char(r.gestart_op, 'DD-MM-YYYY HH24:MI'))
               FROM stapregistratie r JOIN operator o ON o.id = r.operator_id JOIN pc p ON p.id = r.pc_id
              WHERE r.processtap_id = NEW.processtap_id AND (r.batch_id = NEW.batch_id OR r.lot_id = NEW.lot_id)
                AND r.status = 'open'
              LIMIT 1);
    END IF;

    -- Volgorde: de vorige stap van hetzelfde niveau in de route moet afgerond
    -- zijn, en nieuwer zijn dan de laatste registratie van deze stap
    -- (zo moet een lot na herbewerking alle volgende stappen opnieuw doen).
    v_vorige_id := route_vorige(v_product, v_stap.id);

    -- Batch (sinds 0021): de vorige stap gedaan en deze nog niet, met herbewerkingen meegerekend.
    IF NEW.batch_id IS NOT NULL THEN
        IF v_vorige_id IS NOT NULL AND NOT batch_stap_gedaan(NEW.batch_id, v_vorige_id) THEN
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                        WHERE x.batch_id = NEW.batch_id AND x.processtap_id = v_vorige_id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id = v_vorige_id);
            END IF;
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id = v_vorige_id);
        END IF;
        IF batch_stap_gedaan(NEW.batch_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
        RETURN NEW;
    END IF;

    IF v_vorige_id IS NOT NULL THEN
        SELECT * INTO v_vorige FROM processtap WHERE id = v_vorige_id;
        SELECT * INTO v_vorige_reg FROM stapregistratie
         WHERE processtap_id = v_vorige.id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF NOT FOUND OR v_vorige_reg.status <> 'afgerond' THEN
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', v_vorige.code;
        END IF;
        -- Meet Kwaliteit in de vorige stap, dan eerst de vrijgave (sinds 0022).
        IF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_vorige_reg.id AND k.status <> 'vrijgegeven') THEN
            RAISE EXCEPTION 'Stap % wacht op Kwaliteit', v_vorige.code;
        END IF;

        SELECT * INTO v_deze_laatst FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF FOUND AND v_vorige_reg.afgerond_op <= v_deze_laatst.gestart_op THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
    ELSIF v_max_poging IS NOT NULL THEN
        -- Eerste stap van dit niveau: herhalen kan alleen via herbewerking.
        RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
    END IF;

    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_controle BEFORE INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION controleer_stapregistratie();

-- Registraties worden niet verwijderd en alleen afgerond.
CREATE FUNCTION bewaak_stapregistratie() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Stapregistraties worden niet verwijderd';
    END IF;
    IF OLD.status <> 'open' THEN
        RAISE EXCEPTION 'Een afgeronde of afgebroken stap kan niet meer veranderen';
    END IF;
    IF (NEW.processtap_id, NEW.batch_id, NEW.lot_id, NEW.poging) IS DISTINCT FROM
       (OLD.processtap_id, OLD.batch_id, OLD.lot_id, OLD.poging) THEN
        RAISE EXCEPTION 'Alleen afronden is toegestaan';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_bewaak BEFORE UPDATE OR DELETE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION bewaak_stapregistratie();

-- Lotstatus volgt de registraties: gereed zodra de laatste lotstap is
-- afgerond, terug in productie zodra een herbewerking start.
CREATE FUNCTION werk_lotstatus_bij() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_laatste uuid;
BEGIN
    IF NEW.lot_id IS NULL THEN RETURN NEW; END IF;
    IF TG_OP = 'INSERT' AND NEW.herbewerking_start THEN
        UPDATE lot SET status = 'in_productie' WHERE id = NEW.lot_id AND status = 'gereed';
    ELSIF TG_OP = 'UPDATE' AND NEW.status = 'afgerond' AND OLD.status = 'open' THEN
        v_laatste := route_laatste(lot_product(NEW.lot_id), 'lot');
        -- Meet Kwaliteit in die stap, dan pas gereed na de vrijgave (beslis_keuring, sinds 0022).
        IF NEW.processtap_id = v_laatste AND NOT stap_meet_kwaliteit(NEW.processtap_id) THEN
            UPDATE lot SET status = 'gereed' WHERE id = NEW.lot_id;
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_lotstatus AFTER INSERT OR UPDATE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION werk_lotstatus_bij();

-- ---------------------------------------------------------------------
-- Waarden
-- ---------------------------------------------------------------------

CREATE TABLE waarde (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id  uuid NOT NULL REFERENCES stapregistratie(id),
    veld_id             uuid NOT NULL REFERENCES veld(id),
    setting             numeric,
    gemeten             numeric NOT NULL,
    -- Kopie van de grenzen op het moment van invoer:
    grens_min           numeric,
    grens_max           numeric,
    tolerantie          numeric,
    tolerantie_soort    text,
    markering           text NOT NULL CHECK (markering IN ('ok','buiten_tolerantie','buiten_grens')),
    vervangt_waarde_id  uuid UNIQUE REFERENCES waarde(id),
    correctie_reden     text,
    ingevoerd_door      uuid REFERENCES operator(id),
    gecorrigeerd_door   uuid REFERENCES gebruiker(id),
    ingevoerd_op        timestamptz NOT NULL DEFAULT now(),
    ontvangen_op        timestamptz DEFAULT clock_timestamp(),   -- sinds migratie 0011
    specificatie_id     uuid REFERENCES specificatie(id),        -- sinds 0.51.0 (#80): getoetst aan deze specificatie
    CHECK ((vervangt_waarde_id IS NULL) = (gecorrigeerd_door IS NULL)),
    CHECK (vervangt_waarde_id IS NULL OR length(trim(coalesce(correctie_reden,''))) > 0),
    CHECK (vervangt_waarde_id IS NOT NULL OR ingevoerd_door IS NOT NULL)
);
-- Per registratie en veld maar één oorspronkelijke waarde.
CREATE UNIQUE INDEX waarde_een_origineel ON waarde (stapregistratie_id, veld_id) WHERE vervangt_waarde_id IS NULL;
CREATE INDEX waarde_tijd ON waarde (ingevoerd_op);
CREATE INDEX waarde_veld ON waarde (veld_id, ingevoerd_op);

CREATE FUNCTION bereken_markering(p_setting numeric, p_gemeten numeric, p_min numeric, p_max numeric,
                                  p_tol numeric, p_tol_soort text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
        WHEN (p_min IS NOT NULL AND p_gemeten < p_min) OR (p_max IS NOT NULL AND p_gemeten > p_max)
            THEN 'buiten_grens'
        WHEN p_tol IS NOT NULL AND p_setting IS NOT NULL AND
             abs(p_gemeten - p_setting) > CASE WHEN p_tol_soort = 'procent'
                                               THEN abs(p_setting) * p_tol / 100 ELSE p_tol END
            THEN 'buiten_tolerantie'
        ELSE 'ok' END
$$;

CREATE FUNCTION verwerk_waarde() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_rol   text;
    v_grens record;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (SELECT 1 FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id
                            WHERE o.id = NEW.ingevoerd_door AND g.rol = 'kwaliteit') THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit', v_veld.code;
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- Grenzen kopiëren zoals ze nu gelden, voor het product van de batch of het lot (sinds 0019).
        SELECT * INTO v_grens FROM grenzen_van(NEW.veld_id, v_reg.product_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        SELECT rol INTO v_rol FROM gebruiker WHERE id = NEW.gecorrigeerd_door AND actief;
        IF v_rol IS NULL OR NOT (v_rol IN ('ploegleider','beheerder')
                                 OR (v_rol = 'kwaliteit' AND v_veld.gemeten_door = 'kwaliteit'
                                     AND current_setting('fabriek.conflict', true) = 'aan')) THEN
            RAISE EXCEPTION 'Alleen een ploegleider of hogere functie mag corrigeren';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
    END IF;

    NEW.markering := bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max,
                                       NEW.tolerantie, NEW.tolerantie_soort);
    RETURN NEW;
END $$;
CREATE TRIGGER waarde_verwerk BEFORE INSERT ON waarde
    FOR EACH ROW EXECUTE FUNCTION verwerk_waarde();

CREATE FUNCTION waarde_onveranderlijk() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Waarden worden niet gewijzigd of verwijderd; leg een correctie vast';
END $$;
CREATE TRIGGER waarde_vast BEFORE UPDATE OR DELETE ON waarde
    FOR EACH ROW EXECUTE FUNCTION waarde_onveranderlijk();

-- Actuele waarde = de waarde die door niets vervangen is.
CREATE VIEW waarde_actueel AS
SELECT w.* FROM waarde w
WHERE NOT EXISTS (SELECT 1 FROM waarde c WHERE c.vervangt_waarde_id = w.id);

-- ---------------------------------------------------------------------
-- Acties
-- ---------------------------------------------------------------------

-- Een stap afronden: alle verplichte actieve velden moeten ingevuld zijn. Met wie afrondt en op welke pc (sinds 0023).
CREATE FUNCTION rond_stap_af(p_registratie uuid, p_operator uuid DEFAULT NULL, p_pc uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_ontbreekt text;
    v_status    text;
BEGIN
    SELECT status INTO v_status FROM stapregistratie WHERE id = p_registratie FOR UPDATE;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Registratie bestaat niet';
    ELSIF v_status <> 'open' THEN
        RAISE EXCEPTION 'Deze stap is al afgerond of afgebroken';
    END IF;
    SELECT string_agg(x, ', ' ORDER BY n, v, x) INTO v_ontbreekt FROM (
        SELECT v.code AS x, 1 AS n, v.volgnummer AS v
          FROM stapregistratie r
          JOIN veld v ON v.processtap_id = r.processtap_id AND v.actief AND v.verplicht
                      AND v.gemeten_door = 'productie'   -- wat Kwaliteit meet, komt na het afronden (sinds 0022)
         WHERE r.id = p_registratie
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = r.id AND w.veld_id = v.id)
        UNION ALL
        SELECT 'grondstof ' || g.code, 2, 0
          FROM stapregistratie r
          JOIN stap_grondstof sg ON sg.processtap_id = r.processtap_id AND sg.actief AND sg.verplicht
          JOIN grondstof g ON g.id = sg.grondstof_id AND g.actief
         WHERE r.id = p_registratie
           AND NOT EXISTS (SELECT 1 FROM grondstof_gebruik u WHERE u.stapregistratie_id = r.id AND u.grondstof_id = g.id)
    ) o;
    IF v_ontbreekt IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet ingevuld: %', v_ontbreekt;
    END IF;
    -- Wie afrondt kan een ander zijn dan wie startte (ploegwissel, #55). Zonder naam: wie startte.
    UPDATE stapregistratie SET status = 'afgerond', afgerond_op = apparaat_moment(gestart_op),
           afgerond_door = coalesce(p_operator, operator_id), afgerond_pc_id = coalesce(p_pc, pc_id)
     WHERE id = p_registratie AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registratie bestaat niet of is al afgerond';
    END IF;
END $$;

-- Stel een lot samen uit precies 4 batches en open de lot-stap.
CREATE FUNCTION maak_lot(p_lotnummer text, p_batches uuid[], p_pc uuid, p_operator uuid,
                         p_lot_id uuid DEFAULT NULL, p_registratie_id uuid DEFAULT NULL,
                         p_afwijking_reden text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_lot       uuid;
    v_lotstap   processtap%ROWTYPE;
    v_probleem  text;
    v_voorstel  record;
    v_reden     text := nullif(btrim(p_afwijking_reden), '');
BEGIN
    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN
        RAISE EXCEPTION 'Een lot bestaat uit precies 4 verschillende batches';
    END IF;

    SELECT * INTO v_lotstap FROM processtap WHERE is_lot_stap AND actief;

    -- Lock de batches zodat ze niet tegelijk in twee lots komen.
    PERFORM 1 FROM batch WHERE id = ANY(p_batches) FOR UPDATE;

    -- Eén product per lot (D55).
    IF (SELECT count(DISTINCT product_id) + max(CASE WHEN product_id IS NULL THEN 1 ELSE 0 END)
          FROM batch WHERE id = ANY(p_batches)) > 1 THEN
        RAISE EXCEPTION 'Een lot bestaat uit batches van hetzelfde product (nu: %)',
            (SELECT string_agg(DISTINCT coalesce(p.code, 'geen product'), ', ')
               FROM batch b LEFT JOIN product p ON p.id = b.product_id WHERE b.id = ANY(p_batches));
    END IF;

    -- Elke batch: in productie, en alle batchstappen van zijn route afgerond.
    SELECT string_agg(probleem, '; ') INTO v_probleem FROM (
        SELECT b.batchnummer || ' heeft status ' || b.status AS probleem
          FROM batch b WHERE b.id = ANY(p_batches) AND b.status <> 'in_productie'
        UNION ALL
        SELECT b.batchnummer || ': ' || s.code || ' niet afgerond'
          FROM batch b
          CROSS JOIN LATERAL route(b.product_id) rt
          JOIN processtap s ON s.id = rt.processtap_id
         WHERE b.id = ANY(p_batches) AND s.niveau = 'batch'
           AND NOT batch_stap_gedaan(b.id, s.id)
        UNION ALL
        SELECT b.batchnummer || ': herbewerking naar ' || s.code || ' nog niet gestart'
          FROM herbewerking h JOIN batch b ON b.id = h.batch_id JOIN processtap s ON s.id = h.processtap_id
         WHERE h.batch_id = ANY(p_batches) AND h.status = 'open'
        UNION ALL
        SELECT 'onbekende batch ' || x::text FROM unnest(p_batches) x
         WHERE NOT EXISTS (SELECT 1 FROM batch WHERE id = x)
    ) p;
    IF v_probleem IS NOT NULL THEN
        RAISE EXCEPTION 'Lot kan niet worden aangemaakt: %', v_probleem;
    END IF;

    -- Open voorstellen waar een van deze batches in staat.
    FOR v_voorstel IN
        SELECT v.id, v.nummer,
               (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id) AS batches
          FROM lot_voorstel v
         WHERE v.status = 'open'
           AND EXISTS (SELECT 1 FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id AND x.batch_id = ANY(p_batches))
         FOR UPDATE OF v
    LOOP
        IF v_voorstel.batches <> (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b) AND v_reden IS NULL THEN
            RAISE EXCEPTION 'Deze samenstelling wijkt af van lotvoorstel %; geef een reden', v_voorstel.nummer;
        END IF;
    END LOOP;

    INSERT INTO lot (id, lotnummer) VALUES (coalesce(p_lot_id, gen_random_uuid()), p_lotnummer) RETURNING id INTO v_lot;
    UPDATE batch SET status = 'in_lot', lot_id = v_lot WHERE id = ANY(p_batches);

    -- Voorstellen afsluiten: precies gevolgd = gebruikt, anders afgeweken (met reden).
    UPDATE lot_voorstel v
       SET status = CASE WHEN (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id)
                              = (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b)
                         THEN 'gebruikt' ELSE 'afgeweken' END,
           afwijking_reden = CASE WHEN (SELECT array_agg(x.batch_id ORDER BY x.batch_id) FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id)
                                       = (SELECT array_agg(b ORDER BY b) FROM unnest(p_batches) b)
                                  THEN NULL ELSE v_reden END,
           lot_id = v_lot,
           afgesloten_op = now()
     WHERE v.status = 'open'
       AND EXISTS (SELECT 1 FROM lot_voorstel_batch x WHERE x.voorstel_id = v.id AND x.batch_id = ANY(p_batches));

    PERFORM set_config('fabriek.maak_lot', 'aan', true);
    INSERT INTO stapregistratie (id, processtap_id, lot_id, poging, pc_id, operator_id)
    VALUES (coalesce(p_registratie_id, gen_random_uuid()), v_lotstap.id, v_lot, 1, p_pc, p_operator);
    PERFORM set_config('fabriek.maak_lot', 'uit', true);

    RETURN v_lot;
END $$;

-- Een lot terug laten gaan naar een eerdere lot-stap.
CREATE FUNCTION start_herbewerking(p_lot uuid, p_stapcode text, p_reden text, p_pc uuid, p_operator uuid,
                                   p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_stap  processtap%ROWTYPE;
    v_reg   uuid;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND OR v_stap.niveau <> 'lot' THEN
        RAISE EXCEPTION 'Herbewerking kan alleen naar een actieve lot-stap';
    END IF;
    INSERT INTO stapregistratie (id, processtap_id, lot_id, poging, herbewerking_start, reden, pc_id, operator_id)
    VALUES (coalesce(p_id, gen_random_uuid()), v_stap.id, p_lot,
            (SELECT coalesce(max(poging),0) + 1 FROM stapregistratie WHERE processtap_id = v_stap.id AND lot_id = p_lot),
            true, p_reden, p_pc, p_operator)
    RETURNING id INTO v_reg;
    RETURN v_reg;
END $$;

-- Een stap starten voor een batch of lot; poging wordt bepaald.
CREATE FUNCTION start_stap(p_stapcode text, p_batch uuid, p_lot uuid, p_pc uuid, p_operator uuid,
                           p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_stap  uuid;
    v_reg   uuid;
BEGIN
    SELECT id INTO v_stap FROM processtap WHERE code = p_stapcode;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;
    INSERT INTO stapregistratie (id, processtap_id, batch_id, lot_id, poging, pc_id, operator_id)
    VALUES (coalesce(p_id, gen_random_uuid()), v_stap, p_batch, p_lot,
            (SELECT coalesce(max(poging),0) + 1 FROM stapregistratie
              WHERE processtap_id = v_stap AND (batch_id = p_batch OR lot_id = p_lot)),
            p_pc, p_operator)
    RETURNING id INTO v_reg;
    -- Een keuringsstap (#80) heeft geen werk voor de vloer: meteen afgerond, dan staat de keuring open voor Kwaliteit.
    IF (SELECT soort FROM processtap WHERE id = v_stap) = 'keuring' THEN
        PERFORM rond_stap_af(v_reg, p_operator, p_pc);
    END IF;
    RETURN v_reg;
END $$;

-- Nainvoeren na papier (sinds migratie 0024, #75, D60). Lag de invoer stil (server en pc tegelijk), dan
-- registreerde de ploeg op papier. Een ploegleider of beheerder voert de stap daarna in met de tijden van
-- het papier, tot 7 dagen terug, met wie het deed, op welke pc, de waarden, de grondstoffen en een reden.
-- Alle gewone regels gelden (volgorde, route, grenzen, meldingen). In de lot-stap stelt dit ook het lot
-- samen (p_nummer is dan het lotnummer, p_batches de 4 batchnummers).
CREATE FUNCTION lever_stap_na(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid,
                              p_begin timestamptz, p_eind timestamptz, p_reden text, p_gebruiker uuid,
                              p_waarden jsonb, p_grondstoffen jsonb)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_reden  text := nullif(btrim(p_reden), '');
    v_stap   processtap%ROWTYPE;
    v_batch  uuid;
    v_lot    uuid;
    v_ids    uuid[];
    v_vorige timestamptz;
    v_reg    uuid;
    v_oud    text := current_setting('fabriek.moment', true);
    v_w      jsonb;
    v_veld   uuid;
    v_gs     uuid;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_gebruiker AND actief AND rol IN ('ploegleider', 'beheerder')) THEN
        RAISE EXCEPTION 'Alleen een ploegleider of beheerder kan nainvoeren';
    END IF;
    IF v_reden IS NULL THEN
        RAISE EXCEPTION 'Geef een reden voor het nainvoeren';
    END IF;
    IF p_begin IS NULL OR p_eind IS NULL OR p_eind <= p_begin THEN
        RAISE EXCEPTION 'Het einde moet na het begin liggen';
    END IF;
    IF p_eind > clock_timestamp() THEN
        RAISE EXCEPTION 'Het einde ligt in de toekomst';
    END IF;
    IF p_begin < clock_timestamp() - interval '7 days' THEN
        RAISE EXCEPTION 'Nainvoeren kan tot 7 dagen terug';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;
    IF v_stap.soort = 'keuring' THEN
        RAISE EXCEPTION 'Stap % is een keuring; die doet Kwaliteit in het invoerscherm', p_stapcode;
    END IF;

    IF v_stap.is_lot_stap THEN
        SELECT array_agg(b.id), max((SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id))
          INTO v_ids, v_vorige
          FROM batch b WHERE b.batchnummer = ANY(p_batches);
        IF coalesce(cardinality(v_ids), 0) <> coalesce(cardinality(p_batches), 0) THEN
            RAISE EXCEPTION 'Onbekend batchnummer: %',
                (SELECT string_agg(x, ', ') FROM unnest(p_batches) x WHERE NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer = x));
        END IF;
    ELSIF v_stap.niveau = 'batch' THEN
        SELECT id INTO v_batch FROM batch WHERE batchnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_nummer; END IF;
        SELECT max(afgerond_op) INTO v_vorige FROM stapregistratie WHERE batch_id = v_batch;
    ELSE
        SELECT id INTO v_lot FROM lot WHERE lotnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lotnummer %', p_nummer; END IF;
        SELECT max(r.afgerond_op) INTO v_vorige FROM stapregistratie r
         WHERE r.lot_id = v_lot OR r.batch_id IN (SELECT b.id FROM batch b WHERE b.lot_id = v_lot);
    END IF;
    IF v_vorige IS NOT NULL AND p_begin < v_vorige THEN
        RAISE EXCEPTION 'Het begin ligt vóór het einde van de vorige stap (%)', to_char(v_vorige, 'DD-MM-YYYY HH24:MI');
    END IF;

    -- Starten met de tijd van het papier (zie apparaat_moment).
    PERFORM set_config('fabriek.moment', p_begin::text, true);
    IF v_stap.is_lot_stap THEN
        v_lot := maak_lot(p_nummer, v_ids, p_pc, p_operator, NULL, NULL, 'Nageleverd van papier: ' || v_reden);
        UPDATE lot SET aangemaakt_op = p_begin WHERE id = v_lot;
        SELECT id INTO v_reg FROM stapregistratie WHERE lot_id = v_lot AND processtap_id = v_stap.id;
    ELSE
        v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
    END IF;
    UPDATE stapregistratie SET nageleverd_door = p_gebruiker, nageleverd_reden = v_reden, nageleverd_op = clock_timestamp()
     WHERE id = v_reg;

    -- Waarden, grondstoffen en afronden met het einde van het papier.
    PERFORM set_config('fabriek.moment', p_eind::text, true);
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_waarden, '[]'::jsonb)) LOOP
        SELECT id INTO v_veld FROM veld WHERE processtap_id = v_stap.id AND code = v_w ->> 'veldcode' AND actief;
        IF NOT FOUND THEN RAISE EXCEPTION 'Veld % hoort niet bij stap %', v_w ->> 'veldcode', p_stapcode; END IF;
        INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door)
        VALUES (v_reg, v_veld, (v_w ->> 'setting')::numeric, (v_w ->> 'gemeten')::numeric, p_operator);
    END LOOP;
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_grondstoffen, '[]'::jsonb)) LOOP
        SELECT id INTO v_gs FROM grondstof WHERE code = v_w ->> 'code';
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende grondstof %', v_w ->> 'code'; END IF;
        INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, ingevoerd_door)
        VALUES (v_reg, v_gs, v_w ->> 'partij', (v_w ->> 'hoeveelheid')::numeric, p_operator);
    END LOOP;
    PERFORM rond_stap_af(v_reg, p_operator, p_pc);

    INSERT INTO config_log (tabel, record_id, actie, nieuw)
    VALUES ('nalevering', v_reg, 'INSERT', jsonb_build_object(
        'stap', p_stapcode, 'nummer', p_nummer, 'batches', p_batches, 'begin', p_begin, 'eind', p_eind, 'reden', v_reden,
        'operator', (SELECT naam FROM operator WHERE id = p_operator), 'pc', (SELECT naam FROM pc WHERE id = p_pc)));
    PERFORM set_config('fabriek.moment', coalesce(v_oud, ''), true);
    RETURN v_reg;
END $$;

-- ---------------------------------------------------------------------
-- Werkvoorraad: welke batches of lots klaar staan voor een stap
-- ---------------------------------------------------------------------

CREATE FUNCTION werkvoorraad(p_stapcode text)
RETURNS TABLE (soort text, nummer text, sinds timestamptz) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_stap    processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RETURN; END IF;

    -- De vorige stap hangt af van de route van het product (D55).
    IF v_stap.is_lot_stap THEN
        -- Batches die alle batchstappen van hun route afrondden en in productie zijn.
        RETURN QUERY
        SELECT 'batch', b.batchnummer,
               (SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id)
          FROM batch b
         WHERE b.status = 'in_productie' AND batch_klaar_voor_lot(b.id)
         ORDER BY 3;
    ELSIF v_stap.niveau = 'batch' THEN
        -- Volgende stap volgens de route (met herbewerkingen meegerekend, sinds 0021), plus de batches
        -- met een herbewerking naar deze stap die nog niet gestart is.
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'batch'::text AS soort, b.batchnummer AS nummer,
                   coalesce((SELECT max(r.afgerond_op) FROM stapregistratie r
                              WHERE r.batch_id = b.id AND r.processtap_id = v.vorige),
                            CASE WHEN b.status = 'gepland' THEN greatest(b.aangemaakt_op, b.geplande_dag::timestamptz) ELSE b.aangemaakt_op END) AS sinds
              FROM batch b
              CROSS JOIN LATERAL (SELECT route_vorige(b.product_id, v_stap.id) AS vorige) v
             WHERE b.status IN ('in_productie', 'gepland')
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND b.geplande_dag <= current_date))
               AND in_route(b.product_id, v_stap.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = b.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id
                                WHERE r.batch_id = b.id AND k.status = 'open')   -- wacht op Kwaliteit (sinds 0022)
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.processtap_id = v_stap.id AND r.status = 'open')
               AND NOT batch_stap_gedaan(b.id, v_stap.id)
               AND (v.vorige IS NULL OR batch_stap_gedaan(b.id, v.vorige))
            UNION ALL
            SELECT 'batch', b.batchnummer, h.aangemaakt_op
              FROM herbewerking h JOIN batch b ON b.id = h.batch_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND b.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    ELSE
        -- Lotstap na de lot-stap: vorige stap (laatste poging) afgerond en
        -- deze stap sindsdien nog niet gestart.
        -- Plus lots met een herbewerking naar deze stap die nog niet gestart is (sinds 0021).
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'lot'::text AS soort, l.lotnummer AS nummer, vr.afgerond_op AS sinds
              FROM lot l
              CROSS JOIN LATERAL (SELECT route_vorige(lot_product(l.id), v_stap.id) AS vorige) v
              JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v.vorige
                             ORDER BY r.poging DESC LIMIT 1) vr ON vr.status = 'afgerond'
                     AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = vr.id AND k.status <> 'vrijgegeven')
              LEFT JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v_stap.id
                                  ORDER BY r.poging DESC LIMIT 1) dr ON true
             WHERE l.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND (dr.id IS NULL OR dr.gestart_op < vr.afgerond_op)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- Lotpaspoort: alle actuele waarden van een lot en zijn 4 batches
-- ---------------------------------------------------------------------

CREATE VIEW lotpaspoort AS
SELECT l.lotnummer,
       coalesce(b.batchnummer, l.lotnummer)  AS batch_of_lot,
       s.code      AS stap,
       s.volgorde,
       r.poging,
       r.herbewerking_start,
       r.reden     AS herbewerking_reden,
       v.code      AS veld,
       v.naam      AS veldnaam,
       v.eenheid,
       w.setting,
       w.gemeten,
       w.grens_min, w.grens_max, w.tolerantie, w.tolerantie_soort,
       w.markering,
       (w.vervangt_waarde_id IS NOT NULL) AS gecorrigeerd,
       o.naam      AS operator,
       p.naam      AS pc,
       r.afgerond_op,
       v.decimalen,   -- sinds migratie 0015
       (r.nageleverd_door IS NOT NULL) AS nageleverd   -- van papier, sinds migratie 0024
FROM lot l
JOIN stapregistratie r
  ON r.lot_id = l.id
  OR r.batch_id IN (SELECT id FROM batch WHERE lot_id = l.id)
LEFT JOIN batch b ON b.id = r.batch_id
JOIN processtap s ON s.id = r.processtap_id
JOIN waarde_actueel w ON w.stapregistratie_id = r.id
JOIN veld v ON v.id = w.veld_id
JOIN operator o ON o.id = r.operator_id
JOIN pc p ON p.id = r.pc_id;

-- ---------------------------------------------------------------------
-- Planning (sinds migratie 0003, versie 0.9.0)
-- ---------------------------------------------------------------------

CREATE FUNCTION plan_batches(p_aantal int, p_dag date, p_product uuid, p_opmerking text, p_door uuid)
RETURNS SETOF text LANGUAGE plpgsql AS $$
DECLARE
    v_jaar     text := to_char(current_date, 'YYYY');
    v_volgend  int;
    v_volgorde int;
    v_nummer   text;
BEGIN
    IF p_aantal IS NULL OR p_aantal < 1 OR p_aantal > 50 THEN
        RAISE EXCEPTION 'Plan 1 tot 50 batches tegelijk';
    END IF;
    IF p_dag IS NULL THEN RAISE EXCEPTION 'Kies een dag'; END IF;
    IF p_product IS NOT NULL AND NOT EXISTS (SELECT 1 FROM product WHERE id = p_product AND actief) THEN
        RAISE EXCEPTION 'Onbekend of uitgezet product';
    END IF;
    -- Eén planner tegelijk aan de nummers.
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(batchnummer, 8)::int), 0) + 1 INTO v_volgend
      FROM batch WHERE batchnummer LIKE 'B-' || v_jaar || '-%';
    SELECT coalesce(max(volgorde), 0) INTO v_volgorde FROM batch WHERE geplande_dag = p_dag;
    FOR i IN 1..p_aantal LOOP
        IF v_volgend > 9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', v_jaar; END IF;
        v_nummer := 'B-' || v_jaar || '-' || lpad(v_volgend::text, 4, '0');
        INSERT INTO batch (batchnummer, bron, status, geplande_dag, volgorde, product_id, opmerking, gepland_door)
        VALUES (v_nummer, 'planner', 'gepland', p_dag, v_volgorde + i, p_product, nullif(btrim(p_opmerking), ''), p_door);
        v_volgend := v_volgend + 1;
        RETURN NEXT v_nummer;
    END LOOP;
END $$;

-- Een geplande batch begint bij de eerste batchstap; daarmee gaat hij in productie.
-- (Loopt vóór stapregistratie_controle: triggers gaan op alfabetische naam.)
CREATE FUNCTION start_geplande_batch() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_status  text;
    v_eerste  uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NEW; END IF;
    SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id FOR UPDATE;
    IF v_status = 'gepland' THEN
        v_eerste := route_eerste((SELECT product_id FROM batch WHERE id = NEW.batch_id), 'batch');
        IF NEW.processtap_id IS DISTINCT FROM v_eerste THEN
            RAISE EXCEPTION 'Deze batch is gepland en nog niet gestart; begin met %',
                (SELECT code FROM processtap WHERE id = v_eerste);
        END IF;
        UPDATE batch SET status = 'in_productie' WHERE id = NEW.batch_id;
    ELSIF v_status = 'vervallen' THEN
        RAISE EXCEPTION 'Deze batch is vervallen en kan niet starten';
    END IF;
    UPDATE batch SET gestart_op = coalesce(gestart_op, NEW.gestart_op) WHERE id = NEW.batch_id AND gestart_op IS NULL;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_a_start BEFORE INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION start_geplande_batch();

-- Planningsgegevens alleen wijzigen zolang de batch gepland is (opmerking mag altijd).
CREATE FUNCTION bewaak_batchplanning() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status <> 'gepland' AND (NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
        OR NEW.volgorde IS DISTINCT FROM OLD.volgorde OR NEW.product_id IS DISTINCT FROM OLD.product_id) THEN
        RAISE EXCEPTION 'Batch % is al gestart; dag, volgorde en product liggen vast', OLD.batchnummer;
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'gepland' THEN
        RAISE EXCEPTION 'Alleen een geplande batch die nog niet gestart is kan vervallen';
    END IF;
    -- Een lotvoorstel heeft batches van één product (D55).
    IF NEW.product_id IS DISTINCT FROM OLD.product_id AND EXISTS (
        SELECT 1 FROM lot_voorstel_batch x JOIN lot_voorstel v ON v.id = x.voorstel_id
         WHERE x.batch_id = NEW.id AND v.status = 'open') THEN
        RAISE EXCEPTION 'Batch % staat in een open lotvoorstel; haal hem daar eerst uit voor je het product wijzigt', OLD.batchnummer;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER batch_planning_bewaak BEFORE UPDATE ON batch
    FOR EACH ROW EXECUTE FUNCTION bewaak_batchplanning();

CREATE TABLE lot_voorstel (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    nummer           int GENERATED ALWAYS AS IDENTITY UNIQUE,
    status           text NOT NULL DEFAULT 'open' CHECK (status IN ('open','gebruikt','afgeweken','vervallen')),
    opmerking        text,
    aangemaakt_door  uuid NOT NULL REFERENCES gebruiker(id),
    aangemaakt_op    timestamptz NOT NULL DEFAULT now(),
    lot_id           uuid REFERENCES lot(id),
    afwijking_reden  text,
    afgesloten_op    timestamptz,
    CHECK ((status IN ('gebruikt','afgeweken')) = (lot_id IS NOT NULL)),
    CHECK ((status = 'afgeweken') = (afwijking_reden IS NOT NULL))
);
CREATE TABLE lot_voorstel_batch (
    voorstel_id  uuid NOT NULL REFERENCES lot_voorstel(id),
    batch_id     uuid NOT NULL REFERENCES batch(id),
    PRIMARY KEY (voorstel_id, batch_id)
);
CREATE INDEX lot_voorstel_batch_batch ON lot_voorstel_batch (batch_id);

-- Een batch staat in hoogstens één open voorstel; een voorstel heeft 4 batches.
CREATE FUNCTION controleer_lot_voorstel(p_voorstel uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_dubbel text;
BEGIN
    IF (SELECT status FROM lot_voorstel WHERE id = p_voorstel) <> 'open' THEN RETURN; END IF;
    IF (SELECT count(*) FROM lot_voorstel_batch WHERE voorstel_id = p_voorstel) <> 4 THEN
        RAISE EXCEPTION 'Een lotvoorstel bestaat uit precies 4 batches';
    END IF;
    SELECT string_agg(b.batchnummer || ' (voorstel ' || v2.nummer || ')', ', ') INTO v_dubbel
      FROM lot_voorstel_batch x
      JOIN lot_voorstel_batch y ON y.batch_id = x.batch_id AND y.voorstel_id <> x.voorstel_id
      JOIN lot_voorstel v2 ON v2.id = y.voorstel_id AND v2.status = 'open'
      JOIN batch b ON b.id = x.batch_id
     WHERE x.voorstel_id = p_voorstel;
    IF v_dubbel IS NOT NULL THEN
        RAISE EXCEPTION 'Deze batches staan al in een ander open voorstel: %', v_dubbel;
    END IF;
    IF (SELECT count(DISTINCT b.product_id) + max(CASE WHEN b.product_id IS NULL THEN 1 ELSE 0 END)
          FROM lot_voorstel_batch x JOIN batch b ON b.id = x.batch_id WHERE x.voorstel_id = p_voorstel) > 1 THEN
        RAISE EXCEPTION 'Een lotvoorstel bestaat uit batches van hetzelfde product';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_voorstel_batch x JOIN batch b ON b.id = x.batch_id
                WHERE x.voorstel_id = p_voorstel AND b.status NOT IN ('gepland','in_productie','in_beoordeling')) THEN
        RAISE EXCEPTION 'Een lotvoorstel kan alleen batches bevatten die nog niet in een lot zitten, niet afgekeurd en niet vervallen';
    END IF;
END $$;

-- Lotvoorstel opslaan (nieuw of batches vervangen); controleert alles in één keer.
CREATE FUNCTION bewaar_lot_voorstel(p_id uuid, p_batches uuid[], p_opmerking text, p_door uuid)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_id uuid := p_id;
BEGIN
    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN
        RAISE EXCEPTION 'Een lotvoorstel bestaat uit precies 4 verschillende batches';
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO lot_voorstel (opmerking, aangemaakt_door) VALUES (nullif(btrim(p_opmerking), ''), p_door) RETURNING id INTO v_id;
    ELSE
        IF (SELECT status FROM lot_voorstel WHERE id = v_id) IS DISTINCT FROM 'open' THEN
            RAISE EXCEPTION 'Alleen een open voorstel kan worden gewijzigd';
        END IF;
        UPDATE lot_voorstel SET opmerking = nullif(btrim(p_opmerking), '') WHERE id = v_id;
        DELETE FROM lot_voorstel_batch WHERE voorstel_id = v_id;
    END IF;
    INSERT INTO lot_voorstel_batch (voorstel_id, batch_id) SELECT v_id, unnest(p_batches);
    PERFORM controleer_lot_voorstel(v_id);
    RETURN v_id;
END $$;

CREATE TABLE stapplanning (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dag              date NOT NULL,
    processtap_id    uuid NOT NULL REFERENCES processtap(id),
    batch_id         uuid REFERENCES batch(id),
    lot_id           uuid REFERENCES lot(id),
    voorstel_id      uuid REFERENCES lot_voorstel(id),
    volgorde         int NOT NULL CHECK (volgorde > 0),
    opmerking        text,
    aangemaakt_door  uuid NOT NULL REFERENCES gebruiker(id),
    aangemaakt_op    timestamptz NOT NULL DEFAULT now(),
    CHECK (num_nonnulls(batch_id, lot_id, voorstel_id) = 1)
);
CREATE UNIQUE INDEX stapplanning_uniek ON stapplanning (dag, processtap_id, coalesce(batch_id, lot_id, voorstel_id));
CREATE INDEX stapplanning_dag ON stapplanning (dag);

-- Het soort item moet bij de stap passen.
CREATE FUNCTION controleer_stapplanning() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_stap processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF v_stap.is_lot_stap AND NEW.voorstel_id IS NULL THEN
        RAISE EXCEPTION 'Voor % plan je een lotvoorstel', v_stap.code;
    ELSIF NOT v_stap.is_lot_stap AND v_stap.niveau = 'batch' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Voor % plan je een batch', v_stap.code;
    ELSIF NOT v_stap.is_lot_stap AND v_stap.niveau = 'lot' AND NEW.lot_id IS NULL THEN
        RAISE EXCEPTION 'Voor % plan je een lot', v_stap.code;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapplanning_controle BEFORE INSERT OR UPDATE ON stapplanning
    FOR EACH ROW EXECUTE FUNCTION controleer_stapplanning();

-- Hoe staat de vorige stap ervoor als je een batch of lot op een dag in een stap plant? (sinds migratie 0016)
-- De planning blijft een richtlijn (D29): de schermen waarschuwen hiermee, er wordt niets geweigerd (D52).
-- stand: 'eerste'       geen vorige stap
--        'klaar'        vorige stap afgerond (de laatste poging)
--        'bezig'        vorige stap staat open
--        'vandaag'      vorige stap gepland op dezelfde dag (nr = plek in de volgorde van die dag)
--        'eerder'       vorige stap gepland op een eerdere dag die nog moet komen (of vandaag is): in orde
--        'achter'       vorige stap gepland op een dag die al voorbij is, en nog niet klaar
--        'later'        vorige stap pas op een latere dag gepland
--        'niet_gepland' vorige stap niet gepland en niet gedaan
--        'niet_in_route' de stap hoort niet bij de route van het product (sinds migratie 0018, D55)
-- De startdag van een geplande batch (Planning → Per week) telt als planning van de eerste batchstap.
CREATE FUNCTION planning_vorige_stap(p_stap_id uuid, p_batch_id uuid, p_lot_id uuid, p_dag date)
RETURNS TABLE (stand text, vorige text, dag date, nr int) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_stap    processtap%ROWTYPE;
    v_vorige  processtap%ROWTYPE;
    v_status  text;
    v_vandaag date := (now() AT TIME ZONE fabriekstijdzone())::date;
    v_product uuid;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = p_stap_id;
    v_product := coalesce((SELECT product_id FROM batch WHERE id = p_batch_id), lot_product(p_lot_id));
    IF NOT in_route(v_product, p_stap_id) THEN
        RETURN QUERY SELECT 'niet_in_route'::text, (SELECT code FROM product WHERE id = v_product), NULL::date, NULL::int; RETURN;
    END IF;
    SELECT * INTO v_vorige FROM processtap WHERE id = route_vorige(v_product, p_stap_id);
    IF NOT FOUND THEN
        RETURN QUERY SELECT 'eerste'::text, NULL::text, NULL::date, NULL::int; RETURN;
    END IF;
    -- Een lot bestaat pas na de lotstap: die is dan altijd gedaan.
    IF v_vorige.is_lot_stap THEN
        RETURN QUERY SELECT 'klaar'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    END IF;
    SELECT r.status INTO v_status FROM stapregistratie r
     WHERE r.processtap_id = v_vorige.id
       AND (r.batch_id = p_batch_id OR r.lot_id = p_lot_id)
       AND r.status <> 'afgebroken'
     ORDER BY r.poging DESC LIMIT 1;
    IF v_status = 'afgerond' THEN
        RETURN QUERY SELECT 'klaar'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    ELSIF v_status = 'open' THEN
        RETURN QUERY SELECT 'bezig'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    END IF;
    RETURN QUERY
    WITH plan AS (
        SELECT sp.dag, sp.volgorde FROM stapplanning sp
         WHERE sp.processtap_id = v_vorige.id
           AND (sp.batch_id = p_batch_id OR sp.lot_id = p_lot_id)
        UNION ALL
        SELECT b.geplande_dag, b.volgorde FROM batch b
         WHERE b.id = p_batch_id AND b.geplande_dag IS NOT NULL
           AND v_vorige.id = route_eerste(v_product, 'batch')
    )
    SELECT CASE
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag = p_dag) THEN 'vandaag'
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag < p_dag AND plan.dag >= v_vandaag) THEN 'eerder'
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag < p_dag) THEN 'achter'
             WHEN EXISTS (SELECT 1 FROM plan) THEN 'later'
             ELSE 'niet_gepland'
           END,
           v_vorige.code,
           coalesce((SELECT max(plan.dag) FROM plan WHERE plan.dag <= p_dag), (SELECT min(plan.dag) FROM plan)),
           (SELECT min(plan.volgorde) FROM plan WHERE plan.dag = p_dag);
END $$;

-- ---------------------------------------------------------------------
-- Grondstoffen per batch (sinds migratie 0005, versie 0.11.0)
-- ---------------------------------------------------------------------
-- Grondstoffen (configuratie, door de beheerder beheerd).
CREATE TABLE grondstof (
    id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code     text NOT NULL UNIQUE CHECK (code ~ '^[A-Za-z0-9._-]{1,20}$'),
    naam     text NOT NULL,
    eenheid  text,
    actief   boolean NOT NULL DEFAULT true
);
CREATE TRIGGER grondstof_log BEFORE INSERT OR UPDATE OR DELETE ON grondstof
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- In welke stap welke grondstof wordt ingevoerd, en of dat verplicht is.
CREATE TABLE stap_grondstof (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    processtap_id  uuid NOT NULL REFERENCES processtap(id),
    grondstof_id   uuid NOT NULL REFERENCES grondstof(id),
    verplicht      boolean NOT NULL DEFAULT true,
    actief         boolean NOT NULL DEFAULT true,
    UNIQUE (processtap_id, grondstof_id)
);
CREATE TRIGGER stap_grondstof_log BEFORE INSERT OR UPDATE OR DELETE ON stap_grondstof
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Gebruik: per registratie en grondstof één oorspronkelijke regel; correcties vervangen hem (zoals bij waarden).
CREATE TABLE grondstof_gebruik (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id  uuid NOT NULL REFERENCES stapregistratie(id),
    grondstof_id        uuid NOT NULL REFERENCES grondstof(id),
    partij              text NOT NULL CHECK (length(btrim(partij)) BETWEEN 1 AND 60),
    hoeveelheid         numeric CHECK (hoeveelheid > 0),
    vervangt_id         uuid UNIQUE REFERENCES grondstof_gebruik(id),
    correctie_reden     text,
    ingevoerd_door      uuid REFERENCES operator(id),
    gecorrigeerd_door   uuid REFERENCES gebruiker(id),
    ingevoerd_op        timestamptz NOT NULL DEFAULT now(),
    ontvangen_op        timestamptz DEFAULT clock_timestamp(),   -- sinds migratie 0011
    CHECK ((vervangt_id IS NULL) = (gecorrigeerd_door IS NULL)),
    CHECK (vervangt_id IS NULL OR length(trim(coalesce(correctie_reden,''))) > 0),
    CHECK (vervangt_id IS NOT NULL OR ingevoerd_door IS NOT NULL)
);
CREATE UNIQUE INDEX grondstof_gebruik_een_origineel ON grondstof_gebruik (stapregistratie_id, grondstof_id) WHERE vervangt_id IS NULL;
CREATE INDEX grondstof_gebruik_partij ON grondstof_gebruik (lower(partij));

CREATE FUNCTION verwerk_grondstof_gebruik() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_reg  stapregistratie%ROWTYPE;
    v_oud  grondstof_gebruik%ROWTYPE;
    v_rol  text;
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    NEW.partij := btrim(NEW.partij);
    IF NEW.vervangt_id IS NULL THEN
        IF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stap_grondstof x JOIN grondstof g ON g.id = x.grondstof_id
                        WHERE x.processtap_id = v_reg.processtap_id AND x.grondstof_id = NEW.grondstof_id AND x.actief AND g.actief) THEN
            RAISE EXCEPTION 'Deze grondstof hoort niet bij deze stap';
        END IF;
    ELSE
        SELECT * INTO v_oud FROM grondstof_gebruik WHERE id = NEW.vervangt_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.grondstof_id <> NEW.grondstof_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en grondstof';
        END IF;
        IF EXISTS (SELECT 1 FROM grondstof_gebruik WHERE vervangt_id = v_oud.id) THEN
            RAISE EXCEPTION 'Deze regel is al gecorrigeerd';
        END IF;
        SELECT rol INTO v_rol FROM gebruiker WHERE id = NEW.gecorrigeerd_door AND actief;
        IF v_rol IS NULL OR v_rol NOT IN ('ploegleider','beheerder') THEN
            RAISE EXCEPTION 'Alleen een ploegleider of beheerder kan corrigeren';
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER grondstof_gebruik_controle BEFORE INSERT ON grondstof_gebruik
    FOR EACH ROW EXECUTE FUNCTION verwerk_grondstof_gebruik();

CREATE FUNCTION grondstof_gebruik_onveranderlijk() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Grondstofregels worden niet gewijzigd of verwijderd; leg een correctie vast';
END $$;
CREATE TRIGGER grondstof_gebruik_vast BEFORE UPDATE OR DELETE ON grondstof_gebruik
    FOR EACH ROW EXECUTE FUNCTION grondstof_gebruik_onveranderlijk();

CREATE VIEW grondstof_gebruik_actueel AS
SELECT g.* FROM grondstof_gebruik g
WHERE NOT EXISTS (SELECT 1 FROM grondstof_gebruik c WHERE c.vervangt_id = g.id);

-- ---------------------------------------------------------------------
-- Vaste tijdzone (sinds migratie 0012, versie 0.20.1)
-- ---------------------------------------------------------------------
-- De tijdzone van de fabriek. Op één plek, zodat hij later instelbaar kan worden.
CREATE FUNCTION fabriekstijdzone() RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'Europe/Amsterdam'::text $$;
ALTER FUNCTION fabriekstijdzone() SET search_path = fabriek, public;

-- Nieuwe verbindingen met deze database krijgen die tijdzone (de API zet hem ook per transactie).
DO $$ BEGIN
    EXECUTE format('ALTER DATABASE %I SET timezone = %L', current_database(), fabriek.fabriekstijdzone());
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'Tijdzone niet op de database gezet (geen eigenaar); de applicatie zet hem per transactie.';
END $$;

-- ---------------------------------------------------------------------
-- Ploegoverdracht (sinds migratie 0006, versie 0.12.0)
-- ---------------------------------------------------------------------
CREATE TABLE ploeg (
    id        uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code      text NOT NULL UNIQUE CHECK (code ~ '^[A-Za-z0-9._-]{1,20}$'),
    naam      text NOT NULL,
    begint    time NOT NULL,
    eindigt   time NOT NULL,
    actief    boolean NOT NULL DEFAULT true,
    CHECK (begint <> eindigt)
);
CREATE TRIGGER ploeg_log BEFORE INSERT OR UPDATE OR DELETE ON ploeg
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Welke ploeg werkt op moment p_t, en op welke dag die ploeg begon (een nachtploeg hoort bij de dag waarop hij begint).
-- Begin en eind zijn kloktijden in de fabriek (sinds migratie 0012): een nachtploeg
-- van 22:00 tot 06:00 duurt in de nacht van de wintertijd 9 uur en in de nacht van de zomertijd 7 uur.
CREATE FUNCTION ploeg_van(p_t timestamptz)
RETURNS TABLE (ploeg_id uuid, code text, naam text, dag date, begin_op timestamptz, eind_op timestamptz)
LANGUAGE sql STABLE AS $$
    SELECT p.id, p.code, p.naam, d.dag, x.begin_op, x.eind_op
      FROM ploeg p
      CROSS JOIN LATERAL (VALUES ((p_t AT TIME ZONE fabriekstijdzone())::date),
                                 ((p_t AT TIME ZONE fabriekstijdzone())::date - 1)) d(dag)
      CROSS JOIN LATERAL (SELECT (d.dag + p.begint) AT TIME ZONE fabriekstijdzone() AS begin_op,
                                 ((d.dag + CASE WHEN p.eindigt > p.begint THEN 0 ELSE 1 END) + p.eindigt)
                                     AT TIME ZONE fabriekstijdzone() AS eind_op) x
     WHERE p.actief
       AND p_t >= x.begin_op
       AND p_t < x.eind_op
     ORDER BY x.begin_op DESC
     LIMIT 1
$$;

-- Ploegen en rooster (sinds 0033, #86, D76). De tabel ploeg bevat de diensten (ochtend, middag, nacht: begin- en
-- eindtijd); de naam is gebleven omdat de API en oudere invoerschermen hem zo kennen. De ploegen zelf (A tot en
-- met E, per divisie) staan in rooster_ploeg. Elke ploeg volgt hetzelfde roosterpatroon (een rij dienstcodes,
-- '-' = vrij), vanaf de eigen startdag van zijn cyclus. Zo zie je per dag en dienst welke ploegen werken.
CREATE TABLE rooster (
    id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    enkel    boolean NOT NULL DEFAULT true UNIQUE CHECK (enkel),   -- er is maar één rooster
    patroon  text[] NOT NULL CHECK (cardinality(patroon) BETWEEN 1 AND 56)
);
CREATE TRIGGER rooster_log BEFORE INSERT OR UPDATE OR DELETE ON rooster
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION controleer_rooster() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_fout text;
BEGIN
    SELECT string_agg(DISTINCT x, ', ') INTO v_fout
      FROM unnest(NEW.patroon) x
     WHERE x <> '-' AND NOT EXISTS (SELECT 1 FROM ploeg p WHERE p.code = x);
    IF v_fout IS NOT NULL THEN
        RAISE EXCEPTION 'Onbekende dienst in het rooster: % (gebruik de codes van de diensten, of - voor vrij)', v_fout;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(NEW.patroon) x WHERE x <> '-') THEN
        RAISE EXCEPTION 'Een rooster heeft minstens één dienst';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER rooster_controle BEFORE INSERT OR UPDATE ON rooster
    FOR EACH ROW EXECUTE FUNCTION controleer_rooster();

CREATE TABLE rooster_ploeg (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    letter        text NOT NULL CHECK (letter ~ '^[A-Z]$'),
    divisie       int  NOT NULL CHECK (divisie BETWEEN 1 AND 9),
    code          text GENERATED ALWAYS AS (letter || divisie::text) STORED UNIQUE,
    cyclus_start  date NOT NULL,       -- dag waarop deze ploeg de eerste dag van het patroon draait
    actief        boolean NOT NULL DEFAULT true
);
CREATE TRIGGER rooster_ploeg_log BEFORE INSERT OR UPDATE OR DELETE ON rooster_ploeg
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Elke medewerker in een ploeg (sinds 0034, #87, D77); leeg voor wie niet in het rooster werkt.
ALTER TABLE operator ADD COLUMN ploeg_id uuid REFERENCES rooster_ploeg(id);
CREATE INDEX operator_ploeg ON operator (ploeg_id) WHERE ploeg_id IS NOT NULL;

-- Welke ploegen op een dag welke dienst hebben (alleen actieve ploegen; vrije dagen niet).
CREATE FUNCTION rooster_op(p_dag date)
RETURNS TABLE (code text, letter text, divisie int, dienst text)
LANGUAGE sql STABLE AS $$
    SELECT rp.code, rp.letter, rp.divisie, r.patroon[1 + (((p_dag - rp.cyclus_start) % n.n) + n.n) % n.n]
      FROM rooster r
      CROSS JOIN LATERAL (SELECT cardinality(r.patroon) AS n) n
      JOIN rooster_ploeg rp ON rp.actief
     WHERE r.patroon[1 + (((p_dag - rp.cyclus_start) % n.n) + n.n) % n.n] <> '-'
     ORDER BY rp.divisie, rp.letter
$$;

-- De ploegen (codes, zoals A1 en A2) die een dienst draaien op een dag.
CREATE FUNCTION ploegen_in_dienst(p_dag date, p_dienst text) RETURNS text[]
LANGUAGE sql STABLE AS $$
    SELECT coalesce(array_agg(code ORDER BY divisie, letter), '{}') FROM rooster_op(p_dag) WHERE dienst = p_dienst
$$;

CREATE TABLE overdracht (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dag              date NOT NULL,
    ploeg_id         uuid NOT NULL REFERENCES ploeg(id),
    hal              text,
    bijzonderheden   text,
    aandachtspunten  text,
    gebruiker_id     uuid NOT NULL REFERENCES gebruiker(id),
    operator_id      uuid REFERENCES operator(id),
    pc_id            uuid REFERENCES pc(id),
    geschreven_op    timestamptz NOT NULL DEFAULT now(),
    CHECK (length(btrim(coalesce(bijzonderheden, '') || coalesce(aandachtspunten, ''))) > 0)
);
CREATE INDEX overdracht_dag ON overdracht (dag, ploeg_id);

CREATE FUNCTION overdracht_onveranderlijk() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Een overdracht wordt niet gewijzigd of verwijderd; schrijf een nieuwe aanvulling';
END $$;
CREATE TRIGGER overdracht_vast BEFORE UPDATE OR DELETE ON overdracht
    FOR EACH ROW EXECUTE FUNCTION overdracht_onveranderlijk();

-- ---------------------------------------------------------------------
-- Meldingen (sinds migratie 0007, versie 0.13.0)
-- ---------------------------------------------------------------------
CREATE TABLE melding (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    soort          text NOT NULL CHECK (soort IN ('buiten_grens','beoordeling','vrijgegeven','afgekeurd','lot_afgeweken','storing','herbewerking','keuring','conflict')),
    ernst          text NOT NULL DEFAULT 'let_op' CHECK (ernst IN ('info','let_op','kritiek')),
    tekst          text NOT NULL,
    batchnummer    text,
    lotnummer      text,
    hal            text,
    voor_rollen    text[] NOT NULL,
    bron_id        uuid,
    aangemaakt_op  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX melding_tijd ON melding (aangemaakt_op DESC);

CREATE TABLE melding_gelezen (
    melding_id    uuid NOT NULL REFERENCES melding(id),
    gebruiker_id  uuid NOT NULL REFERENCES gebruiker(id),
    gelezen_op    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (melding_id, gebruiker_id)
);

-- Waarde buiten de grens (ook na een correctie).
CREATE FUNCTION meld_waarde() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v record;
BEGIN
    IF NEW.markering <> 'buiten_grens' THEN RETURN NULL; END IF;
    SELECT s.code AS stap, vd.code AS veld, vd.naam AS veldnaam, vd.eenheid, b.batchnummer, l.lotnummer, pc.locatie AS hal
      INTO v
      FROM stapregistratie r JOIN processtap s ON s.id = r.processtap_id JOIN veld vd ON vd.id = NEW.veld_id
      JOIN pc ON pc.id = r.pc_id
      LEFT JOIN batch b ON b.id = r.batch_id LEFT JOIN lot l ON l.id = r.lot_id
     WHERE r.id = NEW.stapregistratie_id;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, hal, voor_rollen, bron_id)
    VALUES ('buiten_grens', 'kritiek',
            format('%s %s: %s %s buiten de grens (%s%s)%s', coalesce(v.batchnummer, v.lotnummer), v.stap, v.veld, v.veldnaam,
                   trim(to_char(NEW.gemeten, 'FM999999990.######')), coalesce(' ' || v.eenheid, ''),
                   CASE WHEN NEW.vervangt_waarde_id IS NOT NULL THEN ', na correctie' ELSE '' END),
            v.batchnummer, v.lotnummer, v.hal, ARRAY['ploegleider','kwaliteit'], NEW.id);
    RETURN NULL;
END $$;
CREATE TRIGGER waarde_melding AFTER INSERT ON waarde FOR EACH ROW EXECUTE FUNCTION meld_waarde();

-- Besluiten over een batch.
CREATE FUNCTION meld_besluit() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_nr   text;
    v_door text;
BEGIN
    -- Herbewerken: de melding komt van de herbewerking zelf (meld_herbewerking).
    IF NEW.besluit = 'herbewerken' THEN RETURN NULL; END IF;
    SELECT batchnummer INTO v_nr FROM batch WHERE id = NEW.batch_id;
    SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = NEW.besloten_door;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, voor_rollen, bron_id)
    VALUES (CASE NEW.besluit WHEN 'in_beoordeling' THEN 'beoordeling' ELSE NEW.besluit END,
            CASE NEW.besluit WHEN 'afgekeurd' THEN 'kritiek' WHEN 'in_beoordeling' THEN 'let_op' ELSE 'info' END,
            format('%s %s door %s: %s', v_nr,
                   CASE NEW.besluit WHEN 'in_beoordeling' THEN 'in beoordeling gezet' WHEN 'vrijgegeven' THEN 'vrijgegeven (keurresultaat OK)'
                        ELSE 'afgekeurd (keurresultaat NOK)' END, v_door, NEW.reden),
            v_nr,
            CASE NEW.besluit WHEN 'in_beoordeling' THEN ARRAY['ploegleider','kwaliteit','productiemanager']
                             WHEN 'vrijgegeven' THEN ARRAY['ploegleider','productiemanager']
                             ELSE ARRAY['ploegleider','planner','productiemanager'] END,
            NEW.id);
    RETURN NULL;
END $$;
CREATE TRIGGER batch_besluit_melding AFTER INSERT ON batch_besluit FOR EACH ROW EXECUTE FUNCTION meld_besluit();

-- Lot samengesteld met een andere samenstelling dan het voorstel.
CREATE FUNCTION meld_lotvoorstel() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_lot text;
BEGIN
    IF NEW.status = 'afgeweken' AND OLD.status = 'open' THEN
        SELECT lotnummer INTO v_lot FROM lot WHERE id = NEW.lot_id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('lot_afgeweken', 'info', format('Lot %s wijkt af van lotvoorstel %s: %s', v_lot, NEW.nummer, NEW.afwijking_reden),
                v_lot, ARRAY['planner'], NEW.id);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER lot_voorstel_melding AFTER UPDATE ON lot_voorstel FOR EACH ROW EXECUTE FUNCTION meld_lotvoorstel();

CREATE FUNCTION melding_onveranderlijk() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Meldingen worden niet gewijzigd of verwijderd';
END $$;
CREATE TRIGGER melding_vast BEFORE UPDATE OR DELETE ON melding FOR EACH ROW EXECUTE FUNCTION melding_onveranderlijk();

-- ---------------------------------------------------------------------
-- Storingen en stilstand (sinds migratie 0008, versie 0.14.0)
-- ---------------------------------------------------------------------
CREATE TABLE stilstand_oorzaak (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code       text NOT NULL UNIQUE CHECK (code ~ '^[A-Za-z0-9._-]{1,20}$'),
    naam       text NOT NULL,
    categorie  text NOT NULL CHECK (categorie IN ('storing','gepland','wachten','overig')),
    actief     boolean NOT NULL DEFAULT true
);
CREATE TRIGGER stilstand_oorzaak_log BEFORE INSERT OR UPDATE OR DELETE ON stilstand_oorzaak
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE TABLE stilstand (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    processtap_id  uuid NOT NULL REFERENCES processtap(id),
    oorzaak_id     uuid NOT NULL REFERENCES stilstand_oorzaak(id),
    toelichting    text,
    begin_op       timestamptz NOT NULL DEFAULT now(),
    eind_op        timestamptz,
    pc_id          uuid REFERENCES pc(id),
    operator_id    uuid REFERENCES operator(id),
    gemeld_door    uuid NOT NULL REFERENCES gebruiker(id),
    beeindigd_door uuid REFERENCES operator(id),
    -- Wat het was en wat er is gedaan, bij het einde (#31, D65).
    eind_notitie   text CHECK (eind_notitie IS NULL OR (eind_notitie = btrim(eind_notitie) AND char_length(eind_notitie) BETWEEN 1 AND 500)),
    CHECK (eind_op IS NULL OR eind_op >= begin_op)
);
-- Per stap kan er maar één stilstand tegelijk lopen.
CREATE UNIQUE INDEX stilstand_een_lopend ON stilstand (processtap_id) WHERE eind_op IS NULL;
CREATE INDEX stilstand_begin ON stilstand (begin_op);

-- Een stilstand ligt vast; alleen het einde mag één keer worden ingevuld.
CREATE FUNCTION bewaak_stilstand() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Een stilstand wordt niet verwijderd';
    END IF;
    IF OLD.eind_op IS NOT NULL THEN
        RAISE EXCEPTION 'Deze stilstand is al beëindigd';
    END IF;
    IF (NEW.processtap_id, NEW.oorzaak_id, NEW.begin_op, NEW.pc_id, NEW.operator_id, NEW.gemeld_door, NEW.toelichting)
       IS DISTINCT FROM (OLD.processtap_id, OLD.oorzaak_id, OLD.begin_op, OLD.pc_id, OLD.operator_id, OLD.gemeld_door, OLD.toelichting) THEN
        RAISE EXCEPTION 'Van een stilstand kan alleen het einde worden ingevuld';
    END IF;
    IF NEW.eind_notitie IS NOT NULL AND NEW.eind_op IS NULL THEN
        RAISE EXCEPTION 'Een notitie bij een stilstand hoort bij het einde';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stilstand_bewaak BEFORE UPDATE OR DELETE ON stilstand FOR EACH ROW EXECUTE FUNCTION bewaak_stilstand();

-- Een storing is een melding waard voor de ploegleider.
CREATE FUNCTION meld_stilstand() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v record;
BEGIN
    SELECT s.code AS stap, s.naam AS stapnaam, o.naam AS oorzaak, o.categorie, pc.locatie AS hal
      INTO v
      FROM processtap s, stilstand_oorzaak o LEFT JOIN pc ON pc.id = NEW.pc_id
     WHERE s.id = NEW.processtap_id AND o.id = NEW.oorzaak_id;
    IF v.categorie = 'storing' THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('storing', 'kritiek', format('Stilstand %s %s: %s%s', v.stap, v.stapnaam, v.oorzaak, coalesce(' (' || NEW.toelichting || ')', '')),
                v.hal, ARRAY['ploegleider'], NEW.id);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER stilstand_melding AFTER INSERT ON stilstand FOR EACH ROW EXECUTE FUNCTION meld_stilstand();

-- ---------------------------------------------------------------------
-- Capaciteit in de planning: per stap en product (sinds migratie 0020, D55), met afwijkende dagen
-- (sinds migratie 0029, D69). De capaciteit per weekdag uit 0.16.0 (D36) is vervallen.
-- ---------------------------------------------------------------------

-- Capaciteit per stap en product (sinds migratie 0020, D55): hoeveel items een stap per dag aankan.
-- Een regel zonder product geldt voor elk product zonder eigen regel. Bij gemengde producten telt elk item
-- voor zijn deel: 6 van A (max 8) en 1 van B (max 3) = 6/8 + 1/3 = 108 %.
CREATE TABLE capaciteit_stap (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    processtap_id  uuid NOT NULL REFERENCES processtap(id),
    product_id     uuid NOT NULL REFERENCES product(id),
    max_per_dag    int  NOT NULL CHECK (max_per_dag BETWEEN 1 AND 500),
    UNIQUE NULLS NOT DISTINCT (processtap_id, product_id)
);
CREATE TRIGGER capaciteit_stap_log BEFORE INSERT OR UPDATE OR DELETE ON capaciteit_stap
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- De capaciteit van een stap voor een product (NULL = nog niet ingevuld). Sinds 0.49.0 (D71) alleen per product.
-- Capaciteit in kilogram (sinds 0035, #90, D80). Een product heeft een vast gewicht per batch (voor de pilot;
-- later mogelijk per batch); een lot weegt 4 batches. De capaciteit per stap staat in kg per dag; per uur en per
-- maand worden ervan afgeleid met de uren van de diensten en het gemiddelde aantal dagen in een maand.
ALTER TABLE product ADD COLUMN batchgewicht_kg numeric CHECK (batchgewicht_kg > 0 AND batchgewicht_kg <= 100000);
ALTER TABLE capaciteit_stap ADD COLUMN kg_per_dag numeric CHECK (kg_per_dag > 0 AND kg_per_dag <= 100000000);
ALTER TABLE capaciteit_stap ALTER COLUMN max_per_dag DROP NOT NULL;
ALTER TABLE capaciteit_stap ADD CONSTRAINT capaciteit_stap_ingevuld CHECK (kg_per_dag IS NOT NULL OR max_per_dag IS NOT NULL);

-- Gewicht van één item in een stap: een batch, of een lot (4 batches). NULL = gewicht nog niet ingevuld.
CREATE FUNCTION gewicht_per_item(p_product uuid, p_stap uuid) RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT p.batchgewicht_kg * CASE WHEN s.niveau = 'lot' THEN 4 ELSE 1 END
      FROM product p, processtap s WHERE p.id = p_product AND s.id = p_stap
$$;

-- Productie-uren per dag: de actieve diensten samen (standaard 24).
CREATE FUNCTION productie_uren_per_dag() RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT coalesce((SELECT sum(extract(epoch FROM CASE WHEN eindigt > begint THEN eindigt - begint
                                                        ELSE eindigt - begint + interval '24 hours' END)) / 3600
                       FROM ploeg WHERE actief), 24)::numeric
$$;

CREATE FUNCTION capaciteit_stap_voor(p_stap uuid, p_product uuid) RETURNS int LANGUAGE sql STABLE AS $$
    -- Sinds 0035 (#90, D80) in kilogram: hoeveel batches of lots per dag passen, met het gewicht per batch van
    -- het product (een lot = 4 batches). Minstens 1; NULL als het gewicht nog niet is ingevuld. Een oude
    -- regel zonder kilogram (van vóór 0035) telt nog in stuks.
    SELECT CASE WHEN c.kg_per_dag IS NULL THEN c.max_per_dag
                WHEN gewicht_per_item(p_product, p_stap) IS NULL THEN NULL
                ELSE greatest(1, floor(c.kg_per_dag / gewicht_per_item(p_product, p_stap)))::int END
      FROM capaciteit_stap c WHERE c.processtap_id = p_stap AND c.product_id = p_product
$$;

-- Per actief product elke stap van zijn route met de capaciteit; max_per_dag NULL = nog invullen (#81, sinds 0.49.0).
CREATE VIEW capaciteit_route AS
SELECT p.id AS product_id, r.processtap_id, r.plek, capaciteit_stap_voor(r.processtap_id, p.id) AS max_per_dag,
       c.kg_per_dag, c.max_per_dag AS stuks_per_dag
  FROM product p
 CROSS JOIN LATERAL route(p.id) r
  LEFT JOIN capaciteit_stap c ON c.processtap_id = r.processtap_id AND c.product_id = p.id
 WHERE p.actief;

-- Afwijkende capaciteit (sinds 0.48.0, D69): in een periode kan een stap en/of product minder aan.
-- Stap leeg = alle stappen, product leeg = alle producten. 0 % = geen productie.
-- Gelden er meer regels tegelijk, dan telt het laagste percentage.
CREATE TABLE capaciteit_afwijking (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    van            date NOT NULL,
    tot            date NOT NULL,
    processtap_id  uuid REFERENCES processtap(id),
    product_id     uuid REFERENCES product(id),
    procent        int  NOT NULL CHECK (procent BETWEEN 0 AND 100),
    reden          text NOT NULL CHECK (length(btrim(reden)) BETWEEN 2 AND 200),
    actief         boolean NOT NULL DEFAULT true,
    CONSTRAINT capaciteit_afwijking_periode CHECK (tot >= van AND tot - van <= 366)
);
CREATE INDEX capaciteit_afwijking_tot ON capaciteit_afwijking (tot) WHERE actief;
CREATE TRIGGER capaciteit_afwijking_log BEFORE INSERT OR UPDATE OR DELETE ON capaciteit_afwijking
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- De afwijking die op een dag voor een stap en product geldt: het laagste percentage (NULL = geen).
CREATE FUNCTION capaciteit_afwijking_voor(p_stap uuid, p_product uuid, p_dag date)
RETURNS TABLE (procent int, reden text) LANGUAGE sql STABLE AS $$
    SELECT a.procent, a.reden FROM capaciteit_afwijking a
     WHERE a.actief AND p_dag BETWEEN a.van AND a.tot
       AND (a.processtap_id IS NULL OR a.processtap_id = p_stap)
       AND (a.product_id IS NULL OR a.product_id = p_product)
     ORDER BY a.procent, a.van, a.reden LIMIT 1
$$;

-- De capaciteit van een stap voor een product op een dag: de gewone capaciteit (capaciteit_stap_voor)
-- maal het percentage van een afwijking, naar beneden afgerond maar minstens 1. 0 % = 0, ook als er geen
-- gewone capaciteit is ingesteld (dan is de stap die dag dicht). NULL = niet ingesteld.
CREATE FUNCTION capaciteit_stap_op(p_stap uuid, p_product uuid, p_dag date) RETURNS int LANGUAGE sql STABLE AS $$
    SELECT CASE
             WHEN a.procent = 0 THEN 0
             WHEN g.max IS NULL THEN NULL
             WHEN a.procent IS NULL THEN g.max
             ELSE greatest(1, floor(g.max * a.procent / 100.0))::int
           END
      FROM (SELECT capaciteit_stap_voor(p_stap, p_product) AS max) g
      LEFT JOIN capaciteit_afwijking_voor(p_stap, p_product, p_dag) a ON true
$$;

-- Wat er op een dag in een stap gepland is, per product, met de capaciteit van die dag (nu met afwijkingen)
-- en de reden van een afwijking. Telt de Planning per stap, plus de batches die die dag starten volgens
-- Batches plannen als dit hun eerste stap is (en ze niet al in deze stap gepland staan).
-- 'van_week' = hoeveel daarvan uit Batches plannen komen.
CREATE FUNCTION stap_belasting(p_stap uuid, p_dag date)
RETURNS TABLE (product_id uuid, aantal int, van_week int, max_per_dag int, reden text) LANGUAGE sql STABLE AS $$
    WITH items AS (
        SELECT coalesce(b.product_id, lot_product(sp.lot_id),
                        (SELECT vb.product_id FROM lot_voorstel_batch x JOIN batch vb ON vb.id = x.batch_id
                          WHERE x.voorstel_id = sp.voorstel_id ORDER BY vb.batchnummer LIMIT 1)) AS product_id,
               false AS van_week
          FROM stapplanning sp LEFT JOIN batch b ON b.id = sp.batch_id
         WHERE sp.processtap_id = p_stap AND sp.dag = p_dag
        UNION ALL
        SELECT b.product_id, true FROM batch b
         WHERE b.geplande_dag = p_dag AND b.status <> 'vervallen'
           AND route_eerste(b.product_id, 'batch') = p_stap
           AND NOT EXISTS (SELECT 1 FROM stapplanning sp WHERE sp.batch_id = b.id AND sp.processtap_id = p_stap))
    SELECT i.product_id, count(*)::int, count(*) FILTER (WHERE i.van_week)::int,
           capaciteit_stap_op(p_stap, i.product_id, p_dag),
           (SELECT a.reden FROM capaciteit_afwijking_voor(p_stap, i.product_id, p_dag) a)
      FROM items i GROUP BY i.product_id
$$;

-- ---------------------------------------------------------------------
-- Certificaat per lot (sinds migratie 0010, versie 0.17.0)
-- ---------------------------------------------------------------------
CREATE TABLE instelling (
    id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sleutel  text NOT NULL UNIQUE CHECK (sleutel ~ '^[a-z_]{1,40}$'),
    waarde   text NOT NULL,
    -- Pilotoverzicht (sinds migratie 0028, #77): startdatum van de pilot en de grens voor "te laat".
    CONSTRAINT instelling_pilot CHECK (
        (sleutel <> 'pilot_start' OR waarde = '' OR waarde ~ '^\d{4}-\d{2}-\d{2}$')
        AND (sleutel <> 'te_laat_minuten' OR (waarde ~ '^\d{1,3}$' AND waarde::int BETWEEN 1 AND 720)))
);
CREATE TRIGGER instelling_log BEFORE INSERT OR UPDATE OR DELETE ON instelling
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE TABLE certificaat (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    nummer           int GENERATED ALWAYS AS IDENTITY UNIQUE,
    lot_id           uuid NOT NULL REFERENCES lot(id),
    inhoud           jsonb NOT NULL,
    uitgegeven_door  uuid NOT NULL REFERENCES gebruiker(id),
    uitgegeven_op    timestamptz NOT NULL DEFAULT now()
);

-- Alleen Kwaliteit (of de beheerder) geeft een certificaat uit, en alleen voor een lot dat gereed is.
CREATE FUNCTION controleer_certificaat() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_status text;
    v_rol    text;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Een uitgegeven certificaat wordt niet gewijzigd of verwijderd';
    END IF;
    SELECT status INTO v_status FROM lot WHERE id = NEW.lot_id;
    IF v_status <> 'gereed' THEN
        RAISE EXCEPTION 'Een certificaat kan pas als het lot gereed is (nu: %)', v_status;
    END IF;
    SELECT rol INTO v_rol FROM gebruiker WHERE id = NEW.uitgegeven_door AND actief;
    IF v_rol IS NULL OR v_rol NOT IN ('kwaliteit','beheerder') THEN
        RAISE EXCEPTION 'Alleen Kwaliteit geeft een certificaat uit';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER certificaat_controle BEFORE INSERT OR UPDATE OR DELETE ON certificaat
    FOR EACH ROW EXECUTE FUNCTION controleer_certificaat();

-- ---------------------------------------------------------------------
-- Tijdstip van het apparaat (sinds migratie 0011, versie 0.20.0)
-- ---------------------------------------------------------------------
-- De API zet het moment van invoer op de pc in `fabriek.moment` (alleen binnen de transactie).
-- Zonder dat moment (oudere invoerschermen, tools) geldt de servertijd.
-- Het moment van het apparaat, begrensd. Zonder moment: de servertijd.
CREATE FUNCTION apparaat_moment(p_ondergrens timestamptz DEFAULT NULL) RETURNS timestamptz LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_nu    timestamptz := clock_timestamp();
    v_tekst text := nullif(current_setting('fabriek.moment', true), '');
    v_t     timestamptz;
BEGIN
    IF v_tekst IS NULL THEN
        RETURN v_nu;
    END IF;
    BEGIN
        v_t := v_tekst::timestamptz;
    EXCEPTION WHEN others THEN
        RETURN v_nu;
    END;
    -- Klok vooruit, of zo lang offline dat het moment niet meer te vertrouwen is: servertijd.
    IF v_t > v_nu OR v_t < v_nu - interval '7 days' THEN
        RETURN v_nu;
    END IF;
    IF p_ondergrens IS NOT NULL AND v_t < p_ondergrens THEN
        v_t := least(p_ondergrens, v_nu);
    END IF;
    RETURN v_t;
END $$;

CREATE FUNCTION heeft_apparaat_moment() RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT nullif(current_setting('fabriek.moment', true), '') IS NOT NULL
$$;

-- Starten: niet eerder dan de laatst afgeronde stap van dezelfde batch of hetzelfde lot
-- (bij een lot ook de stappen van zijn batches).
CREATE FUNCTION zet_moment_start() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_vorige timestamptz;
BEGIN
    IF heeft_apparaat_moment() THEN
        SELECT max(r.afgerond_op) INTO v_vorige FROM stapregistratie r
         WHERE (NEW.batch_id IS NOT NULL AND r.batch_id = NEW.batch_id)
            OR (NEW.lot_id IS NOT NULL AND (r.lot_id = NEW.lot_id
                                            OR r.batch_id IN (SELECT b.id FROM batch b WHERE b.lot_id = NEW.lot_id)));
        NEW.gestart_op := apparaat_moment(v_vorige);
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_0_moment BEFORE INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION zet_moment_start();

-- Afronden of afbreken: aankomst op de server vastleggen.
CREATE FUNCTION zet_ontvangen_afronden() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.afgerond_op IS NOT NULL AND OLD.afgerond_op IS NULL THEN
        NEW.afgerond_ontvangen_op := clock_timestamp();
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_ontvangen BEFORE UPDATE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION zet_ontvangen_afronden();

-- Meetwaarde of grondstof: niet eerder dan het starten van de stap.
CREATE FUNCTION zet_moment_invoer() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF heeft_apparaat_moment() THEN
        NEW.ingevoerd_op := apparaat_moment((SELECT r.gestart_op FROM stapregistratie r WHERE r.id = NEW.stapregistratie_id));
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER waarde_0_moment BEFORE INSERT ON waarde
    FOR EACH ROW EXECUTE FUNCTION zet_moment_invoer();
CREATE TRIGGER grondstof_gebruik_0_moment BEFORE INSERT ON grondstof_gebruik
    FOR EACH ROW EXECUTE FUNCTION zet_moment_invoer();

ALTER FUNCTION apparaat_moment(timestamptz) SET search_path = fabriek, public;
ALTER FUNCTION heeft_apparaat_moment() SET search_path = fabriek, public;
ALTER FUNCTION zet_moment_start() SET search_path = fabriek, public;
ALTER FUNCTION zet_ontvangen_afronden() SET search_path = fabriek, public;
ALTER FUNCTION zet_moment_invoer() SET search_path = fabriek, public;

-- ---------------------------------------------------------------------
-- Inloggen beveiligen (sinds migratie 0013, versie 0.21.0)
-- ---------------------------------------------------------------------
-- Gebruikersnamen zijn hoofdletterongevoelig; elke inlogpoging wordt vastgelegd (zonder wachtwoord);
-- na 5 mislukte pogingen binnen 15 minuten 1 minuut wachten; nieuwe wachtwoorden met bcrypt sterkte 11.
CREATE UNIQUE INDEX gebruiker_naam_klein ON gebruiker (lower(gebruikersnaam));

CREATE TABLE inlogpoging (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    gebruikersnaam  text NOT NULL,
    pc              text,
    uitkomst        text NOT NULL CHECK (uitkomst IN ('gelukt','mislukt','geblokkeerd')),
    op              timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX inlogpoging_naam ON inlogpoging (lower(gebruikersnaam), op);
CREATE INDEX inlogpoging_op ON inlogpoging (op);

-- Pogingen worden niet gewijzigd of verwijderd (opruimen doet het onderhoud, niet de applicatie).
CREATE FUNCTION inlogpoging_vast() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Inlogpogingen worden niet gewijzigd';
END $$;
CREATE TRIGGER inlogpoging_vast BEFORE UPDATE ON inlogpoging
    FOR EACH ROW EXECUTE FUNCTION inlogpoging_vast();

-- Hash voor een nieuw wachtwoord.
CREATE FUNCTION wachtwoord_hash(p_wachtwoord text) RETURNS text LANGUAGE sql VOLATILE AS $$
    SELECT public.crypt(p_wachtwoord, public.gen_salt('bf', 11))
$$;

-- Eigen wachtwoord wijzigen (sinds migratie 0025, #76, D61): met het huidige wachtwoord, minstens 8 tekens,
-- en niet gelijk aan het huidige. Daarna is het wachtwoord niet meer tijdelijk.
CREATE FUNCTION wijzig_eigen_wachtwoord(p_gebruiker uuid, p_huidig text, p_nieuw text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_gebruiker AND actief
                      AND wachtwoord_hash = public.crypt(p_huidig, wachtwoord_hash)) THEN
        RAISE EXCEPTION 'Het huidige wachtwoord klopt niet';
    END IF;
    IF length(coalesce(p_nieuw, '')) < 8 THEN
        RAISE EXCEPTION 'Het nieuwe wachtwoord moet minstens 8 tekens hebben';
    END IF;
    IF p_nieuw = p_huidig THEN
        RAISE EXCEPTION 'Kies een ander wachtwoord dan het tijdelijke';
    END IF;
    UPDATE gebruiker SET wachtwoord_hash = wachtwoord_hash(p_nieuw), wachtwoord_wijzigen = false WHERE id = p_gebruiker;
END $$;

-- Inloggen: controleert de wachttijd, het wachtwoord en legt de poging vast.
-- Geeft één regel: bij succes id, rol en de gebruikersnaam zoals opgeslagen; bij te veel
-- pogingen alleen wacht_seconden; bij een fout wachtwoord niets.
CREATE FUNCTION inloggen(p_naam text, p_wachtwoord text, p_pc text DEFAULT NULL)
RETURNS TABLE (id uuid, rol text, gebruikersnaam text, wacht_seconden int) LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_mislukt   int;
    v_laatste   timestamptz;
    v_gebruiker gebruiker%ROWTYPE;
BEGIN
    SELECT count(*), max(p.op) INTO v_mislukt, v_laatste
      FROM inlogpoging p
     WHERE lower(p.gebruikersnaam) = lower(p_naam) AND p.uitkomst = 'mislukt'
       AND p.op > clock_timestamp() - interval '15 minutes'
       AND p.op > coalesce((SELECT max(x.op) FROM inlogpoging x
                             WHERE lower(x.gebruikersnaam) = lower(p_naam) AND x.uitkomst = 'gelukt'), '-infinity');
    IF v_mislukt >= 5 AND v_laatste > clock_timestamp() - interval '1 minute' THEN
        INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (left(p_naam, 100), left(p_pc, 100), 'geblokkeerd');
        RETURN QUERY SELECT NULL::uuid, NULL::text, NULL::text,
            greatest(1, ceil(extract(epoch FROM v_laatste + interval '1 minute' - clock_timestamp()))::int);
        RETURN;
    END IF;
    SELECT g.* INTO v_gebruiker FROM gebruiker g
     WHERE lower(g.gebruikersnaam) = lower(p_naam) AND g.actief
       AND g.wachtwoord_hash = public.crypt(p_wachtwoord, g.wachtwoord_hash);
    IF NOT FOUND THEN
        INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (left(p_naam, 100), left(p_pc, 100), 'mislukt');
        RETURN;
    END IF;
    INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (v_gebruiker.gebruikersnaam, left(p_pc, 100), 'gelukt');
    RETURN QUERY SELECT v_gebruiker.id, v_gebruiker.rol, v_gebruiker.gebruikersnaam, NULL::int;
END $$;

ALTER FUNCTION inlogpoging_vast() SET search_path = fabriek, public;
ALTER FUNCTION wachtwoord_hash(text) SET search_path = fabriek, public;
ALTER FUNCTION inloggen(text, text, text) SET search_path = fabriek, public;

-- Eigen inlog per persoon (sinds migratie 0017, D53). Een invoeraccount (operator of ploegleider) is
-- gekoppeld aan één naam uit de namenlijst; die naam komt bij alles wat het account invoert.
-- Een gedeeld account (het oude operatoraccount, D6) kiest nog een naam tot de beheerder het uitzet.
CREATE FUNCTION operator_van_account(p_gebruiker uuid) RETURNS uuid LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_g     gebruiker%ROWTYPE;
    v_id    uuid;
    v_naam  text;
    v_n     int := 1;
BEGIN
    SELECT * INTO v_g FROM gebruiker WHERE id = p_gebruiker AND actief;
    IF NOT FOUND OR v_g.gedeeld OR v_g.rol NOT IN ('operator', 'ploegleider', 'kwaliteit') THEN RETURN NULL; END IF;
    SELECT id INTO v_id FROM operator WHERE gebruiker_id = p_gebruiker;
    IF FOUND THEN RETURN v_id; END IF;
    -- Nog geen naam: maak er een met de gebruikersnaam (de beheerder kan hem later wijzigen).
    v_naam := v_g.gebruikersnaam;
    WHILE EXISTS (SELECT 1 FROM operator WHERE lower(naam) = lower(v_naam)) LOOP
        v_n := v_n + 1;
        v_naam := v_g.gebruikersnaam || ' (' || v_n || ')';
    END LOOP;
    INSERT INTO operator (naam, gebruiker_id) VALUES (v_naam, p_gebruiker) RETURNING id INTO v_id;
    RETURN v_id;
END $$;

-- Mag dit account invoer versturen op naam van deze operator? (D53)
-- Ja als het de eigen naam is; als het account gedeeld is (naam kiezen, zoals voorheen); of als het
-- invoer uit de wachtrij van deze pc is: de persoon van die naam logde de laatste 7 dagen op deze pc in,
-- of het is een naam zonder account en er was de laatste 7 dagen een gedeeld account op deze pc.
CREATE FUNCTION mag_invoeren_namens(p_gebruiker uuid, p_operator uuid, p_pc uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM gebruiker g WHERE g.id = p_gebruiker AND g.gedeeld)
        OR EXISTS (SELECT 1 FROM operator o WHERE o.id = p_operator AND o.gebruiker_id = p_gebruiker)
        OR EXISTS (SELECT 1 FROM operator o
                     JOIN gebruiker g ON g.id = o.gebruiker_id
                     JOIN inlogpoging p ON lower(p.gebruikersnaam) = lower(g.gebruikersnaam)
                     JOIN pc ON pc.naam = p.pc
                    WHERE o.id = p_operator AND pc.id = p_pc AND p.uitkomst = 'gelukt'
                      AND p.op > clock_timestamp() - interval '7 days')
        OR EXISTS (SELECT 1 FROM operator o
                    WHERE o.id = p_operator AND o.gebruiker_id IS NULL
                      AND EXISTS (SELECT 1 FROM inlogpoging p
                                    JOIN gebruiker g ON lower(g.gebruikersnaam) = lower(p.gebruikersnaam) AND g.gedeeld
                                    JOIN pc ON pc.naam = p.pc
                                   WHERE pc.id = p_pc AND p.uitkomst = 'gelukt'
                                     AND p.op > clock_timestamp() - interval '7 days'))
$$;
ALTER FUNCTION operator_van_account(uuid) SET search_path = fabriek, public;
ALTER FUNCTION mag_invoeren_namens(uuid, uuid, uuid) SET search_path = fabriek, public;

-- Oude inlogpogingen opruimen (sinds migratie 0014, versie 0.22.2): 90 dagen bewaren; het onderhoud
-- (back-up op de server, opstarten van de laptop) roept dit aan, de applicatie zelf niet.
CREATE FUNCTION ruim_inlogpogingen_op(p_dagen int DEFAULT 90) RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    v_aantal int;
BEGIN
    IF p_dagen < 30 THEN
        RAISE EXCEPTION 'Inlogpogingen worden minstens 30 dagen bewaard';
    END IF;
    DELETE FROM inlogpoging WHERE op < clock_timestamp() - make_interval(days => p_dagen);
    GET DIAGNOSTICS v_aantal = ROW_COUNT;
    RETURN v_aantal;
END $$;
ALTER FUNCTION ruim_inlogpogingen_op(int) SET search_path = fabriek, public;
REVOKE EXECUTE ON FUNCTION ruim_inlogpogingen_op(int) FROM PUBLIC;

-- ---------------------------------------------------------------------
-- Herbewerkingen met opdracht (sinds migratie 0021, #61)
-- ---------------------------------------------------------------------
-- Een herbewerking koppelen aan de registratie die hem start (sinds 0021). Zonder opdracht (een ouder
-- invoerscherm, of de functie start_herbewerking) wordt hij hier alsnog vastgelegd, zonder aanmaker.
CREATE FUNCTION koppel_herbewerking() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT NEW.herbewerking_start THEN RETURN NULL; END IF;
    UPDATE herbewerking SET status = 'gestart', stapregistratie_id = NEW.id
     WHERE status = 'open' AND processtap_id = NEW.processtap_id
       AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id);
    IF NOT FOUND THEN
        INSERT INTO herbewerking (batch_id, lot_id, processtap_id, reden, status, aangemaakt_op, stapregistratie_id)
        VALUES (NEW.batch_id, NEW.lot_id, NEW.processtap_id, NEW.reden, 'gestart', NEW.gestart_op, NEW.id);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER stapregistratie_herbewerking AFTER INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION koppel_herbewerking();

-- Een herbewerking aanmaken (sinds 0021, #61): Kwaliteit of de productiemanager. Een batch die nog niet in
-- een lot zit, of een lot; terug naar een stap van hetzelfde niveau die al doorlopen is. Een batch in
-- beoordeling: alleen Kwaliteit, en dat is dan het keurresultaat "herbewerken" (D7).
CREATE FUNCTION maak_herbewerking(p_nummer text, p_stapcode text, p_reden text, p_door uuid, p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
    v_rol    text;
    v_batch  batch%ROWTYPE;
    v_lot    lot%ROWTYPE;
    v_stap   processtap%ROWTYPE;
    v_id     uuid;
BEGIN
    SELECT rol INTO v_rol FROM gebruiker WHERE id = p_door AND actief;
    IF v_rol IS NULL OR v_rol NOT IN ('kwaliteit', 'productiemanager') THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de productiemanager maakt een herbewerking aan';
    END IF;
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;

    SELECT * INTO v_batch FROM batch WHERE batchnummer = p_nummer FOR UPDATE;
    IF FOUND THEN
        IF v_batch.status = 'in_lot' THEN
            RAISE EXCEPTION 'Batch % zit al in een lot; maak de herbewerking voor het lot', p_nummer;
        END IF;
        IF v_batch.status NOT IN ('in_productie', 'in_beoordeling') THEN
            RAISE EXCEPTION 'Batch % heeft status %; geen herbewerking mogelijk', p_nummer, v_batch.status;
        END IF;
        IF v_stap.niveau <> 'batch' OR NOT in_route(v_batch.product_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is geen batchstap in de route van deze batch', p_stapcode;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id = v_batch.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
            RAISE EXCEPTION 'Stap % is voor deze batch nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
        END IF;
        IF EXISTS (SELECT 1 FROM herbewerking WHERE batch_id = v_batch.id AND status = 'open') THEN
            RAISE EXCEPTION 'Voor batch % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
        END IF;
        IF v_batch.status = 'in_beoordeling' THEN
            IF v_rol <> 'kwaliteit' THEN
                RAISE EXCEPTION 'Batch % is in beoordeling; alleen Kwaliteit beslist dan over herbewerken', p_nummer;
            END IF;
            INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door)
            VALUES (v_batch.id, 'herbewerken', 'Terug naar ' || p_stapcode || ': ' || p_reden, p_door);
        END IF;
        INSERT INTO herbewerking (id, batch_id, processtap_id, reden, aangemaakt_door)
        VALUES (coalesce(p_id, gen_random_uuid()), v_batch.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
        RETURN v_id;
    END IF;

    SELECT * INTO v_lot FROM lot WHERE lotnummer = p_nummer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch of lot %', p_nummer; END IF;
    IF v_lot.status NOT IN ('in_productie', 'gereed') THEN
        RAISE EXCEPTION 'Lot % heeft status %; geen herbewerking mogelijk', p_nummer, v_lot.status;
    END IF;
    IF v_stap.niveau <> 'lot' OR NOT in_route(lot_product(v_lot.id), v_stap.id) THEN
        RAISE EXCEPTION 'Stap % is geen lotstap in de route van dit lot', p_stapcode;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id = v_lot.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
        RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
    END IF;
    IF EXISTS (SELECT 1 FROM herbewerking WHERE lot_id = v_lot.id AND status = 'open') THEN
        RAISE EXCEPTION 'Voor lot % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
    END IF;
    INSERT INTO herbewerking (id, lot_id, processtap_id, reden, aangemaakt_door)
    VALUES (coalesce(p_id, gen_random_uuid()), v_lot.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
    RETURN v_id;
END $$;

-- Een herbewerking die nog niet gestart is, intrekken (sinds 0021).
CREATE FUNCTION trek_herbewerking_in(p_id uuid, p_reden text, p_door uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_rol text;
BEGIN
    SELECT rol INTO v_rol FROM gebruiker WHERE id = p_door AND actief;
    IF v_rol IS NULL OR v_rol NOT IN ('kwaliteit', 'productiemanager') THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de productiemanager trekt een herbewerking in';
    END IF;
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van het intrekken';
    END IF;
    UPDATE herbewerking SET status = 'ingetrokken', ingetrokken_door = p_door, ingetrokken_op = now(), ingetrokken_reden = trim(p_reden)
     WHERE id = p_id AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze herbewerking is al gestart of ingetrokken';
    END IF;
END $$;

-- Een nieuwe herbewerking is een melding waard: de vloer moet hem doen, de planner hem plannen.
CREATE FUNCTION meld_herbewerking() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_nr   text;
    v_door text;
BEGIN
    IF NEW.aangemaakt_door IS NULL THEN RETURN NULL; END IF;
    SELECT coalesce(b.batchnummer, l.lotnummer) INTO v_nr
      FROM (SELECT NEW.batch_id AS b, NEW.lot_id AS l) x LEFT JOIN batch b ON b.id = x.b LEFT JOIN lot l ON l.id = x.l;
    SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = NEW.aangemaakt_door;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id)
    VALUES ('herbewerking', 'let_op',
            format('%s terug naar %s (herbewerking) door %s: %s', v_nr, (SELECT code FROM processtap WHERE id = NEW.processtap_id), v_door, NEW.reden),
            CASE WHEN NEW.batch_id IS NOT NULL THEN v_nr END, CASE WHEN NEW.lot_id IS NOT NULL THEN v_nr END,
            ARRAY['ploegleider','planner','kwaliteit','productiemanager'], NEW.id);
    RETURN NULL;
END $$;
CREATE TRIGGER herbewerking_melding AFTER INSERT ON herbewerking FOR EACH ROW EXECUTE FUNCTION meld_herbewerking();

-- De stand van een geplande stap (Planning per stap en de ploegoverdracht, sinds 0021): gepland, bezig of
-- gedaan. Een herbewerking die nog niet gestart is, staat op gepland; een batchstap telt met herbewerkingen mee.
CREATE FUNCTION plan_stand(p_plan uuid) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE
             WHEN sp.voorstel_id IS NOT NULL THEN
               CASE WHEN (SELECT v.status FROM lot_voorstel v WHERE v.id = sp.voorstel_id) IN ('gebruikt','afgeweken') THEN 'gedaan' ELSE 'gepland' END
             WHEN EXISTS (SELECT 1 FROM herbewerking h WHERE h.status = 'open' AND h.processtap_id = sp.processtap_id
                           AND (h.batch_id = sp.batch_id OR h.lot_id = sp.lot_id)) THEN 'gepland'
             WHEN EXISTS (SELECT 1 FROM stapregistratie r WHERE r.processtap_id = sp.processtap_id
                           AND (r.batch_id = sp.batch_id OR r.lot_id = sp.lot_id) AND r.status = 'open') THEN 'bezig'
             WHEN sp.batch_id IS NOT NULL THEN CASE WHEN batch_stap_gedaan(sp.batch_id, sp.processtap_id) THEN 'gedaan' ELSE 'gepland' END
             ELSE coalesce((SELECT CASE WHEN r.status = 'afgerond'
                                         AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = r.id AND k.status <> 'vrijgegeven')
                                        THEN 'gedaan' WHEN r.status = 'afgerond' THEN 'bezig' ELSE 'gepland' END
                              FROM stapregistratie r
                             WHERE r.processtap_id = sp.processtap_id AND r.lot_id = sp.lot_id AND r.status <> 'afgebroken'
                             ORDER BY r.poging DESC LIMIT 1), 'gepland')
           END
      FROM stapplanning sp WHERE sp.id = p_plan
$$;

-- Herbewerkingen met hun stand (sinds 0021, #61): te plannen, gepland, bezig, klaar, gestopt (batch
-- afgekeurd) of ingetrokken.
CREATE VIEW herbewerking_stand AS
SELECT h.id, h.batch_id, h.lot_id,
       CASE WHEN h.batch_id IS NOT NULL THEN 'batch' ELSE 'lot' END AS soort,
       coalesce(b.batchnummer, l.lotnummer) AS nummer,
       coalesce(b.product_id, lot_product(h.lot_id)) AS product_id,
       s.code AS stap, s.naam AS stapnaam, h.reden,
       g.gebruikersnaam AS door, h.aangemaakt_op,
       p.dag AS gepland_op, r.gestart_op,
       CASE
         WHEN h.status = 'ingetrokken' THEN 'ingetrokken'
         WHEN h.status = 'open' THEN CASE WHEN p.dag IS NULL THEN 'te_plannen' ELSE 'gepland' END
         WHEN h.batch_id IS NOT NULL AND b.status = 'afgekeurd' THEN 'gestopt'
         WHEN h.batch_id IS NOT NULL AND (b.status = 'in_lot' OR batch_klaar_voor_lot(b.id)) THEN 'klaar'
         WHEN h.lot_id IS NOT NULL AND l.status = 'gereed' THEN 'klaar'
         ELSE 'bezig'
       END AS stand,
       h.ingetrokken_reden, gi.gebruikersnaam AS ingetrokken_door, h.ingetrokken_op
  FROM herbewerking h
  JOIN processtap s ON s.id = h.processtap_id
  LEFT JOIN batch b ON b.id = h.batch_id
  LEFT JOIN lot l ON l.id = h.lot_id
  LEFT JOIN gebruiker g ON g.id = h.aangemaakt_door
  LEFT JOIN gebruiker gi ON gi.id = h.ingetrokken_door
  LEFT JOIN stapregistratie r ON r.id = h.stapregistratie_id
  LEFT JOIN LATERAL (SELECT min(sp.dag) AS dag FROM stapplanning sp
                      WHERE h.status = 'open' AND sp.processtap_id = h.processtap_id
                        AND (sp.batch_id = h.batch_id OR sp.lot_id = h.lot_id)
                        AND sp.dag >= (h.aangemaakt_op AT TIME ZONE fabriekstijdzone())::date) p ON true;

-- ---------------------------------------------------------------------
-- Keuring door Kwaliteit (sinds migratie 0022, #64)
-- ---------------------------------------------------------------------
-- Een afgeronde stap waarin Kwaliteit meet, wacht op Kwaliteit (sinds 0022, #64).
CREATE FUNCTION maak_keuring() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = 'afgerond' AND OLD.status = 'open' AND stap_meet_kwaliteit(NEW.processtap_id) THEN
        INSERT INTO keuring (stapregistratie_id) VALUES (NEW.id) ON CONFLICT (stapregistratie_id) DO NOTHING;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER stapregistratie_keuring AFTER UPDATE ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION maak_keuring();

-- Kwaliteit beslist (sinds 0022, #64): vrijgeven (alle verplichte metingen van Kwaliteit ingevuld), herbewerken
-- (terug naar deze of een eerdere stap, D57) of afkeuren (batch: keurresultaat NOK, D7; lot: geblokkeerd).
-- Nog een keer hetzelfde besluit versturen (offline wachtrij) doet niets.
CREATE FUNCTION beslis_keuring(p_keuring uuid, p_besluit text, p_reden text, p_door uuid, p_stapcode text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_k        keuring%ROWTYPE;
    v_reg      stapregistratie%ROWTYPE;
    v_stap     processtap%ROWTYPE;
    v_rol      text;
    v_nummer   text;
    v_status   text;
    v_mist     text;
    v_h        uuid;
BEGIN
    SELECT rol INTO v_rol FROM gebruiker WHERE id = p_door AND actief;
    IF v_rol IS DISTINCT FROM 'kwaliteit' THEN
        RAISE EXCEPTION 'Alleen Kwaliteit beslist over een keuring';
    END IF;
    IF p_besluit NOT IN ('vrijgegeven', 'herbewerken', 'afgekeurd') THEN
        RAISE EXCEPTION 'Onbekend besluit %', p_besluit;
    END IF;
    SELECT * INTO v_k FROM keuring WHERE id = p_keuring FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
    IF v_k.status = p_besluit THEN RETURN; END IF;
    IF v_k.status <> 'open' THEN
        RAISE EXCEPTION 'Over deze stap is al beslist';
    END IF;
    SELECT * INTO v_reg FROM stapregistratie WHERE id = v_k.stapregistratie_id;
    SELECT * INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    v_nummer := coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id), (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id));
    IF p_besluit <> 'vrijgegeven' AND length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden';
    END IF;

    IF p_besluit = 'vrijgegeven' THEN
        SELECT string_agg(v.code, ', ' ORDER BY v.volgnummer) INTO v_mist
          FROM veld v WHERE v.processtap_id = v_reg.processtap_id AND v.actief AND v.verplicht AND v.gemeten_door = 'kwaliteit'
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = v_reg.id AND w.veld_id = v.id);
        IF v_mist IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet gemeten: %', v_mist;
        END IF;
        UPDATE keuring SET status = 'vrijgegeven', besloten_door = p_door, besloten_op = now(), reden = nullif(trim(coalesce(p_reden, '')), '')
         WHERE id = v_k.id;
        -- De laatste lotstap: nu is het lot gereed.
        IF v_reg.lot_id IS NOT NULL AND v_reg.processtap_id = route_laatste(lot_product(v_reg.lot_id), 'lot') THEN
            UPDATE lot SET status = 'gereed' WHERE id = v_reg.lot_id AND status = 'in_productie';
        END IF;
    ELSIF p_besluit = 'herbewerken' THEN
        v_h := maak_herbewerking(v_nummer, coalesce(p_stapcode, v_stap.code), p_reden, p_door);
        UPDATE keuring SET status = 'herbewerken', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden), herbewerking_id = v_h
         WHERE id = v_k.id;
    ELSIF v_reg.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = v_reg.batch_id;
        IF v_status = 'in_productie' THEN
            INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door)
            VALUES (v_reg.batch_id, 'in_beoordeling', 'Keuring ' || v_stap.code || ': ' || trim(p_reden), p_door);
        END IF;
        -- Het keurresultaat NOK zet ook deze keuring op afgekeurd (verwerk_batch_besluit).
        INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (v_reg.batch_id, 'afgekeurd', trim(p_reden), p_door);
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden)
         WHERE id = v_k.id AND status = 'open';
    ELSE
        UPDATE lot SET status = 'geblokkeerd' WHERE id = v_reg.lot_id;
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden) WHERE id = v_k.id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('afgekeurd', 'kritiek',
                format('Lot %s afgekeurd bij %s door %s: %s', v_nummer, v_stap.code, (SELECT gebruikersnaam FROM gebruiker WHERE id = p_door), trim(p_reden)),
                v_nummer, ARRAY['ploegleider','planner','productiemanager','kwaliteit'], v_k.id);
    END IF;
END $$;

-- Kwaliteit krijgt een melding als er iets op een meting wacht.
CREATE FUNCTION meld_keuring() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v record;
BEGIN
    SELECT s.code AS stap, b.batchnummer, l.lotnummer, pc.locatie AS hal INTO v
      FROM stapregistratie r JOIN processtap s ON s.id = r.processtap_id JOIN pc ON pc.id = r.pc_id
      LEFT JOIN batch b ON b.id = r.batch_id LEFT JOIN lot l ON l.id = r.lot_id
     WHERE r.id = NEW.stapregistratie_id;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, hal, voor_rollen, bron_id)
    VALUES ('keuring', 'let_op', format('%s %s wacht op meting van Kwaliteit', coalesce(v.batchnummer, v.lotnummer), v.stap),
            v.batchnummer, v.lotnummer, v.hal, ARRAY['kwaliteit'], NEW.id);
    RETURN NULL;
END $$;
CREATE TRIGGER keuring_melding AFTER INSERT ON keuring FOR EACH ROW EXECUTE FUNCTION meld_keuring();

-- ---------------------------------------------------------------------
-- Onderhoud (sinds migratie 0002, versie 0.6.0)
-- ---------------------------------------------------------------------
-- Welke migraties zijn uitgevoerd. Wordt bijgewerkt door tools/migreer.mjs.
CREATE TABLE IF NOT EXISTS schema_versie (
  nummer        integer PRIMARY KEY,
  naam          text NOT NULL,
  uitgevoerd_op timestamptz NOT NULL DEFAULT now()
);

-- Back-ups, hersteltests en migraties, geschreven door de beheertools in tools/.
CREATE TABLE IF NOT EXISTS onderhoud_log (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  soort         text NOT NULL CHECK (soort IN ('backup', 'hersteltest', 'herstel', 'migratie')),
  gestart_op    timestamptz NOT NULL,
  klaar_op      timestamptz NOT NULL DEFAULT now(),
  gelukt        boolean NOT NULL,
  bestand       text,
  grootte_bytes bigint,
  versie        text,
  melding       text
);
CREATE INDEX IF NOT EXISTS onderhoud_log_soort ON onderhoud_log (soort, klaar_op DESC);

-- ---------------------------------------------------------------------
-- "Iets melden" (sinds migratie 0026, #78, D62): gebruikers typen kort wat misgaat of beter kan.
-- Het id komt van het apparaat (de wachtrij van het invoerscherm): opnieuw versturen maakt nooit een dubbele.
-- De beheerder handelt ze af, met een notitie (bijvoorbeeld het roadmapnummer).
-- ---------------------------------------------------------------------
CREATE TABLE terugmelding (
    id               uuid PRIMARY KEY,
    gemeld_op        timestamptz NOT NULL DEFAULT clock_timestamp(),
    gebruiker_id     uuid NOT NULL REFERENCES gebruiker(id),
    operator_id      uuid REFERENCES operator(id),
    pc_id            uuid REFERENCES pc(id),
    stapcode         text,
    scherm           text,
    tekst            text NOT NULL CHECK (length(btrim(tekst)) BETWEEN 3 AND 1000),
    status           text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'afgehandeld')),
    afgehandeld_door uuid REFERENCES gebruiker(id),
    afgehandeld_op   timestamptz,
    notitie          text,
    CHECK ((status = 'afgehandeld') = (afgehandeld_op IS NOT NULL))
);
CREATE INDEX terugmelding_open ON terugmelding (status, gemeld_op DESC);

CREATE FUNCTION meld_iets(p_id uuid, p_gebruiker uuid, p_operator uuid, p_pc uuid, p_stapcode text, p_scherm text, p_tekst text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF length(btrim(coalesce(p_tekst, ''))) < 3 THEN
        RAISE EXCEPTION 'Schrijf kort wat er is (minstens 3 tekens)';
    END IF;
    INSERT INTO terugmelding (id, gemeld_op, gebruiker_id, operator_id, pc_id, stapcode, scherm, tekst)
    VALUES (p_id, apparaat_moment(), p_gebruiker, p_operator, p_pc, nullif(btrim(p_stapcode), ''), nullif(btrim(p_scherm), ''), btrim(p_tekst))
    ON CONFLICT (id) DO NOTHING;
END $$;

CREATE FUNCTION handel_terugmelding_af(p_id uuid, p_gebruiker uuid, p_notitie text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE terugmelding SET status = 'afgehandeld', afgehandeld_door = p_gebruiker, afgehandeld_op = clock_timestamp(),
                            notitie = nullif(btrim(p_notitie), '')
     WHERE id = p_id AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze melding bestaat niet of is al afgehandeld';
    END IF;
END $$;

-- Geweigerde invoer van een pc (#77, D66): de server legt vast wat hij weigerde, zodat het pilotoverzicht
-- kan laten zien wat er misging. Vastgelegd door de API buiten de transactie van de invoer zelf.
CREATE TABLE geweigerde_invoer (
    id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    op            timestamptz NOT NULL DEFAULT clock_timestamp(),
    pc_id         uuid REFERENCES pc(id),
    gebruiker_id  uuid REFERENCES gebruiker(id),
    operator_id   uuid REFERENCES operator(id),
    pad           text NOT NULL CHECK (char_length(pad) BETWEEN 1 AND 200),
    status        int  NOT NULL CHECK (status BETWEEN 400 AND 599),
    fout          text CHECK (char_length(fout) <= 500),
    stapcode      text CHECK (char_length(stapcode) <= 20),
    batchnummer   text CHECK (char_length(batchnummer) <= 40)
);
CREATE INDEX geweigerde_invoer_op ON geweigerde_invoer (op);

CREATE FUNCTION geweigerde_invoer_vast() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Geweigerde invoer wordt niet gewijzigd';
END $$;
CREATE TRIGGER geweigerde_invoer_vast BEFORE UPDATE ON geweigerde_invoer
    FOR EACH ROW EXECUTE FUNCTION geweigerde_invoer_vast();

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

-- 90 dagen bewaren, zoals de inlogpogingen; het onderhoud roept dit aan (back-up, opstarten van de laptop).
CREATE FUNCTION ruim_weigeringen_op(p_dagen int DEFAULT 90) RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    v_aantal int;
BEGIN
    IF p_dagen < 30 THEN
        RAISE EXCEPTION 'Geweigerde invoer wordt minstens 30 dagen bewaard';
    END IF;
    DELETE FROM geweigerde_invoer WHERE op < clock_timestamp() - make_interval(days => p_dagen);
    GET DIAGNOSTICS v_aantal = ROW_COUNT;
    RETURN v_aantal;
END $$;
REVOKE EXECUTE ON FUNCTION ruim_weigeringen_op(int) FROM PUBLIC;

-- Conflicten bij gelijktijdige invoer (sinds 0032, #85, D75): vullen twee mensen hetzelfde veld of dezelfde
-- grondstof van een stap in, dan blijft de eerste staan en wordt de tweede hier bewaard in plaats van geweigerd.
-- Een ploegleider (of Kwaliteit, bij een veld dat Kwaliteit meet) kiest welke blijft; kiest hij de tweede, dan
-- wordt dat een gewone correctie met de reden erbij. Dezelfde waarde nog eens invoeren is geen conflict.
CREATE TABLE invoerconflict (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    invoer_id            uuid UNIQUE,                                   -- id van het apparaat: opnieuw versturen maakt geen tweede conflict
    stapregistratie_id   uuid NOT NULL REFERENCES stapregistratie(id),
    veld_id              uuid REFERENCES veld(id),
    grondstof_id         uuid REFERENCES grondstof(id),
    bestaand_waarde_id   uuid REFERENCES waarde(id),                    -- wat er stond toen de tweede invoer binnenkwam
    bestaand_gebruik_id  uuid REFERENCES grondstof_gebruik(id),
    setting              numeric,
    gemeten              numeric,
    partij               text CHECK (partij IS NULL OR length(btrim(partij)) BETWEEN 1 AND 60),
    hoeveelheid          numeric CHECK (hoeveelheid > 0),
    ingevoerd_door       uuid NOT NULL REFERENCES operator(id),
    pc_id                uuid REFERENCES pc(id),
    ingevoerd_op         timestamptz NOT NULL,
    ontvangen_op         timestamptz NOT NULL DEFAULT clock_timestamp(),
    status               text NOT NULL DEFAULT 'open' CHECK (status IN ('open','bestaand','nieuw')),
    opgelost_door        uuid REFERENCES gebruiker(id),
    opgelost_op          timestamptz,
    reden                text CHECK (char_length(reden) <= 500),
    CHECK ((veld_id IS NULL) <> (grondstof_id IS NULL)),
    CHECK (veld_id IS NULL OR (gemeten IS NOT NULL AND bestaand_waarde_id IS NOT NULL AND partij IS NULL)),
    CHECK (grondstof_id IS NULL OR (partij IS NOT NULL AND bestaand_gebruik_id IS NOT NULL AND gemeten IS NULL)),
    CHECK ((status = 'open') = (opgelost_op IS NULL)),
    CHECK ((status = 'open') = (opgelost_door IS NULL))
);
CREATE INDEX invoerconflict_open ON invoerconflict (stapregistratie_id) WHERE status = 'open';

-- Melding bij een nieuw conflict, voor wie het mag oplossen.
CREATE FUNCTION meld_invoerconflict() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_reg    stapregistratie%ROWTYPE;
    v_stap   text;
    v_wat    text;
    v_oud    text;
    v_nieuw  text;
    v_rollen text[] := ARRAY['ploegleider','beheerder'];
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    SELECT code INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    IF NEW.veld_id IS NOT NULL THEN
        SELECT 'veld ' || v.code, CASE WHEN v.gemeten_door = 'kwaliteit' THEN ARRAY['kwaliteit','beheerder'] ELSE v_rollen END
          INTO v_wat, v_rollen FROM veld v WHERE v.id = NEW.veld_id;
        SELECT w.gemeten::text INTO v_oud FROM waarde w WHERE w.id = NEW.bestaand_waarde_id;
        v_nieuw := NEW.gemeten::text;
    ELSE
        SELECT 'grondstof ' || g.code INTO v_wat FROM grondstof g WHERE g.id = NEW.grondstof_id;
        SELECT u.partij INTO v_oud FROM grondstof_gebruik u WHERE u.id = NEW.bestaand_gebruik_id;
        v_nieuw := NEW.partij;
    END IF;
    INSERT INTO melding (soort, ernst, tekst, batchnummer, lotnummer, voor_rollen, bron_id)
    VALUES ('conflict', 'let_op',
            format('%s %s, %s: twee keer ingevuld (%s en %s, door %s). Kies in het invoerscherm welke blijft.',
                   v_stap, coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id),
                                    (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id)),
                   v_wat, v_oud, v_nieuw, (SELECT naam FROM operator WHERE id = NEW.ingevoerd_door)),
            (SELECT batchnummer FROM batch WHERE id = v_reg.batch_id),
            (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id),
            v_rollen, NEW.id);
    RETURN NEW;
END $$;
CREATE TRIGGER invoerconflict_melding AFTER INSERT ON invoerconflict
    FOR EACH ROW EXECUTE FUNCTION meld_invoerconflict();

-- Tweede invoer van een veld dat al is ingevuld. Geeft 'zelfde' (dezelfde waarde: niets te doen) of 'conflict'.
CREATE FUNCTION leg_invoerconflict_vast(p_registratie uuid, p_veld uuid, p_setting numeric, p_gemeten numeric,
                                        p_operator uuid, p_pc uuid, p_invoer_id uuid DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v_w waarde%ROWTYPE;
BEGIN
    SELECT * INTO v_w FROM waarde_actueel WHERE stapregistratie_id = p_registratie AND veld_id = p_veld;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Dit veld is nog niet ingevuld';
    END IF;
    IF v_w.gemeten = p_gemeten AND v_w.setting IS NOT DISTINCT FROM p_setting THEN
        RETURN 'zelfde';
    END IF;
    INSERT INTO invoerconflict (invoer_id, stapregistratie_id, veld_id, bestaand_waarde_id, setting, gemeten,
                                ingevoerd_door, pc_id, ingevoerd_op)
    VALUES (p_invoer_id, p_registratie, p_veld, v_w.id, p_setting, p_gemeten, p_operator,
            (SELECT id FROM pc WHERE id = p_pc), apparaat_moment())
    ON CONFLICT (invoer_id) DO NOTHING;
    RETURN 'conflict';
END $$;

-- Hetzelfde voor een grondstof: een andere partij of hoeveelheid is een conflict.
CREATE FUNCTION leg_grondstofconflict_vast(p_registratie uuid, p_grondstof uuid, p_partij text, p_hoeveelheid numeric,
                                           p_operator uuid, p_pc uuid, p_invoer_id uuid DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    v_u grondstof_gebruik%ROWTYPE;
BEGIN
    SELECT * INTO v_u FROM grondstof_gebruik_actueel WHERE stapregistratie_id = p_registratie AND grondstof_id = p_grondstof;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze grondstof is nog niet ingevuld';
    END IF;
    IF lower(btrim(v_u.partij)) = lower(btrim(p_partij)) AND v_u.hoeveelheid IS NOT DISTINCT FROM p_hoeveelheid THEN
        RETURN 'zelfde';
    END IF;
    INSERT INTO invoerconflict (invoer_id, stapregistratie_id, grondstof_id, bestaand_gebruik_id, partij, hoeveelheid,
                                ingevoerd_door, pc_id, ingevoerd_op)
    VALUES (p_invoer_id, p_registratie, p_grondstof, v_u.id, btrim(p_partij), p_hoeveelheid, p_operator,
            (SELECT id FROM pc WHERE id = p_pc), apparaat_moment())
    ON CONFLICT (invoer_id) DO NOTHING;
    RETURN 'conflict';
END $$;

-- Oplossen: 'bestaand' laat staan wat er staat, 'nieuw' zet de tweede invoer als correctie (het origineel blijft
-- bewaard). Ploegleider of beheerder; bij een veld dat Kwaliteit meet Kwaliteit of de beheerder.
CREATE FUNCTION los_invoerconflict_op(p_conflict uuid, p_keuze text, p_door uuid, p_reden text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_c     invoerconflict%ROWTYPE;
    v_rol   text;
    v_kw    boolean := false;
    v_naam  text;
    v_door  text;
    v_reden text;
BEGIN
    IF p_keuze NOT IN ('bestaand', 'nieuw') THEN
        RAISE EXCEPTION 'Kies bestaand of nieuw';
    END IF;
    SELECT * INTO v_c FROM invoerconflict WHERE id = p_conflict FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dit conflict bestaat niet'; END IF;
    IF v_c.status = p_keuze THEN RETURN; END IF;   -- opnieuw verstuurd
    IF v_c.status <> 'open' THEN
        SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = v_c.opgelost_door;
        RAISE EXCEPTION 'Dit conflict is al opgelost door %', v_door;
    END IF;
    IF v_c.veld_id IS NOT NULL THEN
        v_kw := (SELECT gemeten_door = 'kwaliteit' FROM veld WHERE id = v_c.veld_id);
    END IF;
    SELECT rol INTO v_rol FROM gebruiker WHERE id = p_door AND actief;
    IF v_rol IS NULL OR NOT (v_rol = 'beheerder' OR v_rol = CASE WHEN v_kw THEN 'kwaliteit' ELSE 'ploegleider' END) THEN
        RAISE EXCEPTION '%', CASE WHEN v_kw THEN 'Alleen Kwaliteit of de beheerder lost dit conflict op'
                                ELSE 'Alleen een ploegleider of de beheerder lost dit conflict op' END;
    END IF;
    IF p_keuze = 'nieuw' THEN
        SELECT naam INTO v_naam FROM operator WHERE id = v_c.ingevoerd_door;
        v_reden := 'Twee keer ingevuld, gekozen voor de invoer van ' || v_naam
                   || coalesce(': ' || nullif(btrim(p_reden), ''), '');
        IF v_c.veld_id IS NOT NULL THEN
            PERFORM set_config('fabriek.conflict', 'aan', true);
            INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.veld_id, v_c.setting, v_c.gemeten, w.id, v_reden, p_door
              FROM waarde_actueel w WHERE w.stapregistratie_id = v_c.stapregistratie_id AND w.veld_id = v_c.veld_id;
            PERFORM set_config('fabriek.conflict', 'uit', true);
        ELSE
            INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, vervangt_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.grondstof_id, v_c.partij, v_c.hoeveelheid, u.id, v_reden, p_door
              FROM grondstof_gebruik_actueel u WHERE u.stapregistratie_id = v_c.stapregistratie_id AND u.grondstof_id = v_c.grondstof_id;
        END IF;
    END IF;
    UPDATE invoerconflict SET status = p_keuze, opgelost_door = p_door, opgelost_op = now(),
                              reden = left(nullif(btrim(p_reden), ''), 500)
     WHERE id = p_conflict;
END $$;

-- Een conflict wordt alleen opgelost, verder niet gewijzigd of verwijderd.
CREATE FUNCTION invoerconflict_vast() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR OLD.status <> 'open' OR NEW.id <> OLD.id OR NEW.stapregistratie_id <> OLD.stapregistratie_id
       OR NEW.gemeten IS DISTINCT FROM OLD.gemeten OR NEW.setting IS DISTINCT FROM OLD.setting
       OR NEW.partij IS DISTINCT FROM OLD.partij OR NEW.hoeveelheid IS DISTINCT FROM OLD.hoeveelheid
       OR NEW.ingevoerd_door <> OLD.ingevoerd_door THEN
        RAISE EXCEPTION 'Een conflict wordt alleen opgelost, niet gewijzigd';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER invoerconflict_vast BEFORE UPDATE OR DELETE ON invoerconflict
    FOR EACH ROW EXECUTE FUNCTION invoerconflict_vast();

-- Migratie 0036: uitbreidingsmodel autorisaties en kwalificaties (D89 P01–P05, M08).
-- Nog geen omschakeling van bestaande routes en geen automatische nieuwe rechten.
SET search_path = fabriek, public;

-- MES-rollen met gescheiden verantwoordelijkheidsdomeinen.
CREATE TABLE authorization_role (
    code text PRIMARY KEY CHECK (btrim(code) <> ''),
    domain text NOT NULL CHECK (domain IN ('technical','security','operations','quality','engineering','maintenance','analysis','display'))
);

-- Concrete bevoegdheden binnen een domein.
CREATE TABLE authorization_permission (
    code text PRIMARY KEY CHECK (btrim(code) <> ''),
    domain text NOT NULL CHECK (domain IN ('technical','security','operations','quality','engineering','maintenance','analysis','display'))
);

-- Koppeling tussen rollen en concrete bevoegdheden.
CREATE TABLE authorization_role_permission (
    role_code text REFERENCES authorization_role(code),
    permission_code text REFERENCES authorization_permission(code),
    PRIMARY KEY (role_code, permission_code)
);

-- Persoonlijke roltoekenning met geldigheid en begrensde scope.
CREATE TABLE authorization_grant (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES gebruiker(id),
    role_code text NOT NULL REFERENCES authorization_role(code),
    area_code text CHECK (btrim(area_code) <> ''),
    product_id uuid REFERENCES product(id),
    equipment_code text CHECK (btrim(equipment_code) <> ''),
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz CHECK (valid_until > valid_from),
    revoked_at timestamptz
);

-- Definitie van een personeelskwalificatie.
CREATE TABLE qualification (
    code text PRIMARY KEY CHECK (btrim(code) <> ''),
    description text NOT NULL CHECK (btrim(description) <> '')
);

-- Persoonlijke kwalificatie met geldigheid en intrekking.
CREATE TABLE personnel_qualification (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES gebruiker(id),
    qualification_code text NOT NULL REFERENCES qualification(code),
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz CHECK (valid_until > valid_from),
    revoked_at timestamptz
);

-- Verplichte kwalificatie voor een concrete activiteit.
CREATE TABLE activity_qualification (
    permission_code text REFERENCES authorization_permission(code),
    qualification_code text REFERENCES qualification(code),
    PRIMARY KEY (permission_code, qualification_code)
);

-- Momentopname van de oude rol bij migratie, zonder extra rechten.
CREATE TABLE authorization_legacy_snapshot (
    user_id uuid PRIMARY KEY REFERENCES gebruiker(id),
    legacy_role text NOT NULL,
    captured_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO authorization_legacy_snapshot (user_id, legacy_role)
SELECT id, rol FROM gebruiker;

CREATE INDEX authorization_grant_user ON authorization_grant(user_id);
CREATE INDEX personnel_qualification_user ON personnel_qualification(user_id);

-- Alleen vertrouwde servercontext; NULL is geen match voor een begrensde scope.
-- Dezelfde grant moet de permission en alle scopevoorwaarden bevatten.
CREATE FUNCTION authorization_permits(p_user uuid, p_permission text, p_area text, p_product uuid, p_equipment text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek, public AS $$
    WITH grants AS (
      SELECT g.*, r.domain FROM authorization_grant g JOIN authorization_role r ON r.code = g.role_code
       WHERE g.user_id = p_user AND g.valid_from <= now()
         AND (g.valid_until IS NULL OR now() < g.valid_until) AND g.revoked_at IS NULL
    )
    SELECT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen)
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain IN ('technical','security'))
                AND EXISTS (SELECT 1 FROM grants WHERE domain NOT IN ('technical','security')))
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain = 'display')
                AND EXISTS (SELECT 1 FROM grants WHERE domain <> 'display'))
       AND EXISTS (
         SELECT 1 FROM grants g JOIN authorization_role_permission rp ON rp.role_code = g.role_code
         JOIN authorization_permission p ON p.code = rp.permission_code AND p.domain = g.domain
         WHERE p.code = p_permission
           AND (g.area_code IS NULL OR g.area_code = p_area)
           AND (g.product_id IS NULL OR g.product_id = p_product)
           AND (g.equipment_code IS NULL OR g.equipment_code = p_equipment))
       AND NOT EXISTS (
         SELECT 1 FROM activity_qualification aq WHERE aq.permission_code = p_permission
           AND NOT EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id = p_user
             AND q.qualification_code = aq.qualification_code AND q.valid_from <= now()
             AND (q.valid_until IS NULL OR now() < q.valid_until) AND q.revoked_at IS NULL))
$$;

-- D93/D94: geen gedeelde login en geen overdracht van invoerrechten via eerdere login.
SET search_path = fabriek, public;
CREATE OR REPLACE FUNCTION mag_invoeren_namens(p_gebruiker uuid, p_operator uuid, p_pc uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = fabriek, public AS $$
    SELECT EXISTS (SELECT 1 FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id
      JOIN pc ON pc.id = p_pc AND pc.actief
      WHERE o.id = p_operator AND o.actief AND g.id = p_gebruiker
        AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen)
$$;

-- Migratie 0038: onafhankelijke beoordeling van roltoekenning (D89 P01-P05).
-- Uitbreidingsfase: uitsluitend database-eigenaar; geen toegang voor de applicatie.
SET search_path = fabriek, public;

-- Vastgelegde aanvraag met exacte inhoud en onafhankelijke beoordelaar.
CREATE TABLE authorization_request (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    user_id uuid NOT NULL REFERENCES gebruiker(id),
    role_code text NOT NULL REFERENCES authorization_role(code),
    area_code text CHECK (btrim(area_code) <> ''),
    product_id uuid REFERENCES product(id),
    equipment_code text CHECK (btrim(equipment_code) <> ''),
    valid_from timestamptz NOT NULL,
    valid_until timestamptz CHECK (valid_until > valid_from),
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (requested_by <> user_id)
);

-- Een besluit per aanvraag; inhoud blijft in de oorspronkelijke aanvraag.
CREATE TABLE authorization_decision (
    request_id uuid PRIMARY KEY REFERENCES authorization_request(id),
    decided_by uuid NOT NULL REFERENCES gebruiker(id),
    approved boolean NOT NULL,
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    grant_id uuid UNIQUE REFERENCES authorization_grant(id),
    CHECK (approved = (grant_id IS NOT NULL))
);

-- Deze technische permissies worden niet automatisch aan bestaande accounts toegekend.
INSERT INTO authorization_permission (code, domain)
VALUES ('authorization.request','security'), ('authorization.approve','security');

-- De eigenaar moet deze functies via een gecontroleerd kanaal aanroepen.
-- Geen SECURITY DEFINER en geen vertrouwen in een vrij opgegeven actor vanuit de app.
CREATE FUNCTION authorization_submit(p_actor uuid, p_user uuid, p_role text,
    p_area text, p_product uuid, p_equipment text, p_from timestamptz,
    p_until timestamptz, p_reason text) RETURNS uuid
LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v_id uuid;
BEGIN
    IF p_actor IS NULL OR p_user IS NULL OR p_actor = p_user OR
       NOT authorization_permits(p_actor,'authorization.request',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Geen bevoegdheid voor aanvraag';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=p_user AND actief AND NOT gedeeld) THEN
        RAISE EXCEPTION 'Ongeldig persoonlijk doelaccount';
    END IF;
    IF p_until IS NOT NULL AND p_until <= clock_timestamp() THEN
        RAISE EXCEPTION 'Geldigheid is verlopen';
    END IF;
    INSERT INTO authorization_request (requested_by,user_id,role_code,area_code,product_id,equipment_code,valid_from,valid_until,reason)
    VALUES (p_actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason)
    RETURNING id INTO v_id;
    RETURN v_id;
END $$;

CREATE FUNCTION authorization_decide(p_actor uuid, p_request uuid, p_approved boolean, p_reason text)
RETURNS uuid LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v authorization_request%ROWTYPE; v_grant uuid; v_domain text;
BEGIN
    -- Serialiseer besluiten voor hetzelfde doelaccount, ook uit verschillende aanvragen.
    SELECT * INTO v FROM authorization_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND OR p_actor IS NULL OR p_approved IS NULL OR
       p_actor = v.requested_by OR p_actor = v.user_id OR
       NOT authorization_permits(p_actor,'authorization.approve',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Onafhankelijke bevoegde beoordelaar vereist';
    END IF;
    IF EXISTS (SELECT 1 FROM authorization_decision WHERE request_id=p_request) THEN
        RAISE EXCEPTION 'Aanvraag is al beoordeeld';
    END IF;
    PERFORM 1 FROM gebruiker WHERE id=v.user_id FOR UPDATE;
    IF p_approved THEN
        IF NOT authorization_permits(v.requested_by,'authorization.request',NULL,NULL,NULL) THEN
            RAISE EXCEPTION 'Aanvrager is niet meer bevoegd';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=v.user_id AND actief AND NOT gedeeld) THEN
            RAISE EXCEPTION 'Ongeldig persoonlijk doelaccount';
        END IF;
        IF v.valid_until IS NOT NULL AND v.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Geldigheid is verlopen';
        END IF;
        SELECT domain INTO v_domain FROM authorization_role WHERE code=v.role_code;
        IF EXISTS (
            SELECT 1 FROM authorization_grant g JOIN authorization_role r ON r.code=g.role_code
            WHERE g.user_id=v.user_id AND g.revoked_at IS NULL
              AND tstzrange(g.valid_from,g.valid_until,'[)') && tstzrange(v.valid_from,v.valid_until,'[)')
              AND ((r.domain IN ('technical','security')) <> (v_domain IN ('technical','security'))
                OR (r.domain='display') <> (v_domain='display'))
        ) THEN RAISE EXCEPTION 'Functiescheiding verhindert toekenning'; END IF;
        INSERT INTO authorization_grant (user_id,role_code,area_code,product_id,equipment_code,valid_from,valid_until)
        VALUES (v.user_id,v.role_code,v.area_code,v.product_id,v.equipment_code,v.valid_from,v.valid_until)
        RETURNING id INTO v_grant;
    END IF;
    INSERT INTO authorization_decision (request_id,decided_by,approved,reason,grant_id)
    VALUES (v.id,p_actor,p_approved,p_reason,v_grant);
    RETURN v_grant;
END $$;

REVOKE ALL ON authorization_request, authorization_decision FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION authorization_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text),
    authorization_decide(uuid,uuid,boolean,text) FROM PUBLIC;

-- Migratie 0039: bescherming van security-identiteiten en besluitgebonden herbevestiging.
SET search_path = fabriek, public;

-- Ook toekomstige en verlopen, niet-ingetrokken security-grants beschermen:
-- herstel van een kritisch account vereist een afzonderlijk gecontroleerd kanaal.
CREATE FUNCTION authorization_protect_identity() RETURNS trigger
LANGUAGE plpgsql SET search_path = fabriek, public AS $$
BEGIN
    IF (EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
                    AND pg_has_role(current_user, oid, 'MEMBER')))
       AND EXISTS (
           SELECT 1 FROM authorization_grant g JOIN authorization_role r ON r.code=g.role_code
           WHERE g.user_id=OLD.id AND g.revoked_at IS NULL AND r.domain='security')
       AND (NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
         OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
         OR NEW.rol IS DISTINCT FROM OLD.rol
         OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam
         OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
         OR NEW.actief IS DISTINCT FROM OLD.actief) THEN
        RAISE EXCEPTION 'Kritisch account vereist gecontroleerd identiteitsbeheer';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER authorization_protect_identity BEFORE UPDATE ON gebruiker
    FOR EACH ROW EXECUTE FUNCTION authorization_protect_identity();

-- Een persoonlijke herbevestiging en het specifieke besluit in dezelfde aanroep.
-- Nog eigenaar-only. Een fout wachtwoord retourneert een status in plaats van
-- een exception, zodat de inlogpoging bij COMMIT behouden blijft.
CREATE FUNCTION authorization_decide_confirmed(p_actor uuid, p_request uuid,
    p_approved boolean, p_reason text, p_password text)
RETURNS TABLE (status text, grant_id uuid)
LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v_name text; v_login record; v_grant uuid;
BEGIN
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen
      FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text, NULL::uuid; RETURN; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN
        RETURN QUERY SELECT 'locked'::text, NULL::uuid; RETURN;
    END IF;
    IF v_login.id IS DISTINCT FROM p_actor THEN
        RETURN QUERY SELECT 'denied'::text, NULL::uuid; RETURN;
    END IF;
    v_grant := authorization_decide(p_actor,p_request,p_approved,p_reason);
    RETURN QUERY SELECT 'decided'::text, v_grant;
END $$;
REVOKE EXECUTE ON FUNCTION authorization_decide_confirmed(uuid,uuid,boolean,text,text) FROM PUBLIC;

-- Migratie 0040: afscherming wachtwoordhashes en gecontroleerde accountwijziging.
SET search_path = fabriek, public;

-- Alleen bestaande loginfuncties mogen hashes intern lezen.
ALTER FUNCTION inloggen(text,text,text) SECURITY DEFINER;
ALTER FUNCTION inloggen(text,text,text) SET search_path = pg_catalog,fabriek,public;
ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SECURITY DEFINER;
ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SET search_path = pg_catalog,fabriek,public;
-- Eigen wachtwoord wijzigen blijft mogelijk met het huidige wachtwoord; de
-- eigenaar-only triggerbescherming van 0039 blijft gelden voor directe resets.
REVOKE EXECUTE ON FUNCTION inloggen(text,text,text), wijzig_eigen_wachtwoord(uuid,text,text) FROM PUBLIC;

-- Alleen de demo-indicatie, nooit de hash. Beperkt tot expliciete demoaccounts.
CREATE FUNCTION demo_account_names(p_names text[]) RETURNS TABLE(gebruikersnaam text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,public AS $$
    SELECT g.gebruikersnaam FROM fabriek.gebruiker g
      WHERE g.actief AND NOT g.gedeeld AND lower(g.gebruikersnaam)=ANY(p_names)
        AND lower(g.gebruikersnaam) IN ('operator.a','operator.b','operator.c','operator.d','ploegleider1','kwaliteit1','planner1','beheerder1','analist1','scherm1')
        AND g.wachtwoord_hash=public.crypt('demo',g.wachtwoord_hash)
      ORDER BY g.gebruikersnaam
$$;
REVOKE EXECUTE ON FUNCTION demo_account_names(text[]) FROM PUBLIC;

-- Vervang de oude updatequery (die de hash moest lezen) door twee varianten
-- in de API: zonder wachtwoordwijziging en met een expliciete nieuwe hash.
-- Rechten worden bij iedere migratie opnieuw afgedwongen in rechten.sql.

-- Migratie 0041: gecontroleerde intrekking en auditspoor van bevoegdheden.
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES ('authorization.revoke','security');

-- Een intrekking bewaart de grant en de identiteit en motivatie van de beslisser.
CREATE TABLE authorization_revocation (
    grant_id uuid PRIMARY KEY REFERENCES authorization_grant(id),
    revoked_by uuid NOT NULL REFERENCES gebruiker(id),
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    revoked_at timestamptz NOT NULL
);

-- Intrekking is een beperkende maatregel, geen toekenning. Geen zelfintrekking
-- via dit kanaal; bevoegde collega bevestigt de exacte grant en reden.
-- Eigenaar-only tot het beveiligde beheerkanaal en de tests gereed zijn.
CREATE FUNCTION authorization_revoke_confirmed(p_actor uuid,p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_target uuid; v_revoked timestamptz; v_now timestamptz;
BEGIN
    IF p_actor IS NULL OR NOT authorization_permits(p_actor,'authorization.revoke',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Geen bevoegdheid voor intrekking';
    END IF;
    SELECT gebruikersnaam INTO v_name FROM gebruiker
        WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    SELECT user_id INTO v_target FROM authorization_grant WHERE id=p_grant;
    IF NOT FOUND OR v_target=p_actor THEN RAISE EXCEPTION 'Onafhankelijke intrekking vereist'; END IF;
    PERFORM 1 FROM gebruiker WHERE id=v_target FOR UPDATE;
    SELECT revoked_at INTO v_revoked FROM authorization_grant WHERE id=p_grant FOR UPDATE;
    IF v_revoked IS NOT NULL THEN RAISE EXCEPTION 'Bevoegdheid is al ingetrokken'; END IF;
    IF NOT authorization_permits(p_actor,'authorization.revoke',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Beoordelaar is niet meer bevoegd';
    END IF;
    v_now := clock_timestamp();
    UPDATE authorization_grant SET revoked_at=v_now WHERE id=p_grant;
    INSERT INTO authorization_revocation(grant_id,revoked_by,reason,revoked_at)
    VALUES(p_grant,p_actor,p_reason,v_now);
    RETURN 'revoked';
END $$;

-- Onveranderlijke besluitregistraties; ook onderhoud kan ze niet per ongeluk wijzigen.
CREATE FUNCTION authorization_audit_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Autorisatiebesluiten zijn onveranderlijk';
END $$;
CREATE TRIGGER authorization_request_immutable BEFORE UPDATE OR DELETE ON authorization_request
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER authorization_decision_immutable BEFORE UPDATE OR DELETE ON authorization_decision
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER authorization_revocation_immutable BEFORE UPDATE OR DELETE ON authorization_revocation
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
REVOKE ALL ON authorization_revocation FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION authorization_revoke_confirmed(uuid,uuid,text,text),authorization_audit_immutable() FROM PUBLIC;

-- Migratie 0042: operatoridentiteit zonder wachtwoordhash.
SET search_path = fabriek, public;
CREATE OR REPLACE FUNCTION operator_van_account(p_gebruiker uuid) RETURNS uuid LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_g     record;
    v_id    uuid;
    v_naam  text;
    v_n     int := 1;
BEGIN
    SELECT gebruikersnaam, gedeeld, rol INTO v_g FROM gebruiker WHERE id = p_gebruiker AND actief;
    IF NOT FOUND OR v_g.gedeeld OR v_g.rol NOT IN ('operator', 'ploegleider', 'kwaliteit') THEN RETURN NULL; END IF;
    SELECT id INTO v_id FROM operator WHERE gebruiker_id = p_gebruiker;
    IF FOUND THEN RETURN v_id; END IF;
    -- Nog geen naam: maak er een met de gebruikersnaam (de beheerder kan hem later wijzigen).
    v_naam := v_g.gebruikersnaam;
    WHILE EXISTS (SELECT 1 FROM operator WHERE lower(naam) = lower(v_naam)) LOOP
        v_n := v_n + 1;
        v_naam := v_g.gebruikersnaam || ' (' || v_n || ')';
    END LOOP;
    INSERT INTO operator (naam, gebruiker_id) VALUES (v_naam, p_gebruiker) RETURNING id INTO v_id;
    RETURN v_id;
END $$;
ALTER FUNCTION operator_van_account(uuid) SET search_path = fabriek, public;

-- Migratie 0043: MES-rollenregister (D89 P01–P05).
-- Alleen definities, geen automatische grants aan bestaande gebruikers.
SET search_path = fabriek, public;
INSERT INTO authorization_role(code,domain) VALUES
 ('operator','operations'),
 ('shift_supervisor','operations'),
 ('manufacturing_manager','operations'),
 ('production_planner','operations'),
 ('process_engineer','engineering'),
 ('engineering_approver','engineering'),
 ('quality_technician','quality'),
 ('quality_approver','quality'),
 ('maintenance_technician','maintenance'),
 ('system_administrator','technical'),
 ('security_administrator','security'),
 ('analyst_management','analysis'),
 ('display_integration','display');

-- Eerste concrete rechten voor het security-domein. De operationele matrix
-- wordt per activiteit geïmplementeerd; geen impliciete rechten uit rolnamen.
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('security_administrator','authorization.request'),
 ('security_administrator','authorization.approve'),
 ('security_administrator','authorization.revoke');

-- Migratie 0044: concrete beheertoegang; geen automatische grantmigratie.
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES
 ('account.read','technical'),
 ('account.manage','technical'),
 ('workstation.manage','technical'),
 ('system.read','technical'),
 ('process.parameter.manage','engineering'),
 ('material.definition.manage','engineering'),
 ('authorization.read','security');

INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('system_administrator','account.read'),
 ('system_administrator','account.manage'),
 ('system_administrator','workstation.manage'),
 ('system_administrator','system.read'),
 ('process_engineer','process.parameter.manage'),
 ('process_engineer','material.definition.manage'),
 ('security_administrator','authorization.read');

-- Migratie 0045: productgebonden uitvoering en correcties.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('execution.start','operations'), ('execution.record','operations'),
 ('execution.complete','operations'), ('execution.correct','operations'),
 ('inspection.start','quality'), ('inspection.record','quality');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('operator','execution.start'), ('operator','execution.record'), ('operator','execution.complete'),
 ('shift_supervisor','execution.start'), ('shift_supervisor','execution.record'),
 ('shift_supervisor','execution.complete'), ('shift_supervisor','execution.correct'),
 ('quality_technician','inspection.start'), ('quality_technician','inspection.record'),
 ('quality_approver','inspection.start'), ('quality_approver','inspection.record');

-- Migratie 0046: afzonderlijke leesrechten en kwaliteitsbesluit.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('execution.read','operations'), ('inspection.read','quality'),
 ('inspection.decide','quality'), ('engineering.execution.read','engineering'),
 ('analysis.execution.read','analysis');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('operator','execution.read'), ('shift_supervisor','execution.read'),
 ('manufacturing_manager','execution.read'), ('production_planner','execution.read'),
 ('quality_technician','inspection.read'), ('quality_approver','inspection.read'),
 ('quality_approver','inspection.decide'),
 ('process_engineer','engineering.execution.read'),
 ('engineering_approver','engineering.execution.read'),
 ('analyst_management','analysis.execution.read');

-- Eén concrete doelcontext, zonder de scopes van verschillende grants te combineren.
CREATE FUNCTION authorization_read_execution(p_user uuid,p_product uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek,public AS $$
 SELECT authorization_permits(p_user,'execution.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'inspection.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'engineering.execution.read',NULL,p_product,NULL)
     OR authorization_permits(p_user,'analysis.execution.read',NULL,p_product,NULL)
$$;

-- Migratie 0047: planning en productdefinities gescheiden.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('planning.manage','operations'),
 ('engineering.product.manage','engineering');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('production_planner','planning.manage'),
 ('process_engineer','engineering.product.manage');

-- Migratie 0048: operationele stilstand en overdracht.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('downtime.read','operations'),
 ('downtime.record','operations'),
 ('downtime.reason.manage','operations'),
 ('handover.read','operations'),
 ('handover.record','operations'),
 ('shift.manage','operations'),
 ('maintenance.downtime.read','maintenance'),
 ('display.downtime.read','display');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('operator','downtime.read'), ('operator','downtime.record'),
 ('operator','handover.read'), ('operator','handover.record'),
 ('shift_supervisor','downtime.read'), ('shift_supervisor','downtime.record'),
 ('shift_supervisor','handover.read'), ('shift_supervisor','handover.record'),
 ('manufacturing_manager','downtime.read'), ('manufacturing_manager','downtime.reason.manage'),
 ('manufacturing_manager','handover.read'), ('manufacturing_manager','shift.manage'),
 ('production_planner','handover.read'),
 ('maintenance_technician','maintenance.downtime.read'),
 ('display_integration','display.downtime.read');

-- Migratie 0049: batch-, lot- en herbewerkingsrechten.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('execution.batch.create','operations'), ('execution.lot.create','operations'),
 ('execution.hold','operations'), ('inspection.hold','quality'),
 ('inspection.batch.decide','quality'), ('execution.rework','operations'),
 ('inspection.rework.order','quality'), ('operations.rework.order','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('operator','execution.batch.create'), ('shift_supervisor','execution.batch.create'),
 ('operator','execution.lot.create'), ('shift_supervisor','execution.lot.create'),
 ('shift_supervisor','execution.hold'), ('manufacturing_manager','execution.hold'),
 ('quality_technician','inspection.hold'), ('quality_approver','inspection.hold'),
 ('quality_approver','inspection.batch.decide'),
 ('operator','execution.rework'), ('shift_supervisor','execution.rework'),
 ('quality_approver','inspection.rework.order'), ('manufacturing_manager','operations.rework.order');

-- Een volledig lot mag alleen zichtbaar zijn wanneer alle leden binnen de
-- leesbevoegdheid vallen. Lege lots vereisen onbegrensde leesbevoegdheid.
CREATE FUNCTION authorization_read_lot(p_user uuid,p_lot uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek,public AS $$
 SELECT EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
 AND CASE WHEN EXISTS (SELECT 1 FROM batch WHERE lot_id=p_lot)
 THEN NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=p_lot
                  AND NOT authorization_read_execution(p_user,b.product_id))
 ELSE authorization_read_execution(p_user,NULL) END
 AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id=p_lot
                  AND NOT authorization_read_execution(p_user,r.product_id))
$$;

-- Migratie 0050: één begrensde wachtwoordcontrole (D94/D99).
SET search_path = fabriek, public;
CREATE OR REPLACE FUNCTION inloggen(p_naam text, p_wachtwoord text, p_pc text DEFAULT NULL)
RETURNS TABLE (id uuid, rol text, gebruikersnaam text, wacht_seconden int) LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_mislukt   int;
    v_laatste   timestamptz;
    v_gebruiker gebruiker%ROWTYPE;
BEGIN
    PERFORM 1 FROM gebruiker g WHERE lower(g.gebruikersnaam)=lower(p_naam) FOR UPDATE;
    SELECT count(*), max(p.op) INTO v_mislukt, v_laatste
      FROM inlogpoging p
     WHERE lower(p.gebruikersnaam) = lower(p_naam) AND p.uitkomst = 'mislukt'
       AND p.op > clock_timestamp() - interval '15 minutes'
       AND p.op > coalesce((SELECT max(x.op) FROM inlogpoging x
                             WHERE lower(x.gebruikersnaam) = lower(p_naam) AND x.uitkomst = 'gelukt'), '-infinity');
    IF v_mislukt >= 5 AND v_laatste > clock_timestamp() - interval '1 minute' THEN
        INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (left(p_naam, 100), left(p_pc, 100), 'geblokkeerd');
        RETURN QUERY SELECT NULL::uuid, NULL::text, NULL::text,
            greatest(1, ceil(extract(epoch FROM v_laatste + interval '1 minute' - clock_timestamp()))::int);
        RETURN;
    END IF;
    SELECT g.* INTO v_gebruiker FROM gebruiker g
     WHERE lower(g.gebruikersnaam) = lower(p_naam) AND g.actief AND NOT g.gedeeld
       AND g.wachtwoord_hash = public.crypt(p_wachtwoord, g.wachtwoord_hash);
    IF NOT FOUND THEN
        INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (left(p_naam, 100), left(p_pc, 100), 'mislukt');
        RETURN;
    END IF;
    INSERT INTO inlogpoging (gebruikersnaam, pc, uitkomst) VALUES (v_gebruiker.gebruikersnaam, left(p_pc, 100), 'gelukt');
    RETURN QUERY SELECT v_gebruiker.id, v_gebruiker.rol, v_gebruiker.gebruikersnaam, NULL::int;
END $$;

-- Foutieve authenticatie retourneert status zodat de audit bij commit behouden blijft.
CREATE FUNCTION change_password_confirmed(p_user uuid,p_current text,p_new text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record;
BEGIN
    IF length(coalesce(p_new,'')) < 8 OR p_new = p_current THEN
      RAISE EXCEPTION 'Kies een ander wachtwoord van minstens 8 tekens';
    END IF;
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_user AND actief AND NOT gedeeld FOR UPDATE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_current,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_user THEN RETURN 'denied'; END IF;
    UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash(p_new),wachtwoord_wijzigen=false WHERE id=p_user;
    RETURN 'changed';
END $$;
REVOKE EXECUTE ON FUNCTION change_password_confirmed(uuid,text,text),inloggen(text,text,text),wijzig_eigen_wachtwoord(uuid,text,text),controleer_login(text,text) FROM PUBLIC;
-- De oude controle en wachtwoordfunctie blijven alleen voor eigenaar/migratietests.

-- Migratie 0051: afzonderlijke technische en security-identiteiten (D89/D99).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION authorization_permits(p_user uuid, p_permission text, p_area text, p_product uuid, p_equipment text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = fabriek, public AS $$
    WITH grants AS (
      SELECT g.*, r.domain FROM authorization_grant g JOIN authorization_role r ON r.code = g.role_code
       WHERE g.user_id = p_user AND g.valid_from <= now()
         AND (g.valid_until IS NULL OR now() < g.valid_until) AND g.revoked_at IS NULL
    )
    SELECT EXISTS (SELECT 1 FROM gebruiker WHERE id = p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen)
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain IN ('technical','security'))
                AND EXISTS (SELECT 1 FROM grants WHERE domain NOT IN ('technical','security')))
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain = 'technical')
                AND EXISTS (SELECT 1 FROM grants WHERE domain = 'security'))
       AND NOT (EXISTS (SELECT 1 FROM grants WHERE domain = 'display')
                AND EXISTS (SELECT 1 FROM grants WHERE domain <> 'display'))
       AND EXISTS (
         SELECT 1 FROM grants g JOIN authorization_role_permission rp ON rp.role_code = g.role_code
         JOIN authorization_permission p ON p.code = rp.permission_code AND p.domain = g.domain
         WHERE p.code = p_permission
           AND (g.area_code IS NULL OR g.area_code = p_area)
           AND (g.product_id IS NULL OR g.product_id = p_product)
           AND (g.equipment_code IS NULL OR g.equipment_code = p_equipment))
       AND NOT EXISTS (
         SELECT 1 FROM activity_qualification aq WHERE aq.permission_code = p_permission
           AND NOT EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id = p_user
             AND q.qualification_code = aq.qualification_code AND q.valid_from <= now()
             AND (q.valid_until IS NULL OR now() < q.valid_until) AND q.revoked_at IS NULL))
$$;

CREATE OR REPLACE FUNCTION authorization_decide(p_actor uuid, p_request uuid, p_approved boolean, p_reason text)
RETURNS uuid LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v authorization_request%ROWTYPE; v_grant uuid; v_domain text;
BEGIN
    -- Serialiseer besluiten voor hetzelfde doelaccount, ook uit verschillende aanvragen.
    SELECT * INTO v FROM authorization_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND OR p_actor IS NULL OR p_approved IS NULL OR
       p_actor = v.requested_by OR p_actor = v.user_id OR
       NOT authorization_permits(p_actor,'authorization.approve',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Onafhankelijke bevoegde beoordelaar vereist';
    END IF;
    IF EXISTS (SELECT 1 FROM authorization_decision WHERE request_id=p_request) THEN
        RAISE EXCEPTION 'Aanvraag is al beoordeeld';
    END IF;
    PERFORM 1 FROM gebruiker WHERE id=v.user_id FOR UPDATE;
    IF p_approved THEN
        IF NOT authorization_permits(v.requested_by,'authorization.request',NULL,NULL,NULL) THEN
            RAISE EXCEPTION 'Aanvrager is niet meer bevoegd';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=v.user_id AND actief AND NOT gedeeld) THEN
            RAISE EXCEPTION 'Ongeldig persoonlijk doelaccount';
        END IF;
        IF v.valid_until IS NOT NULL AND v.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Geldigheid is verlopen';
        END IF;
        SELECT domain INTO v_domain FROM authorization_role WHERE code=v.role_code;
        IF EXISTS (
            SELECT 1 FROM authorization_grant g JOIN authorization_role r ON r.code=g.role_code
            WHERE g.user_id=v.user_id AND g.revoked_at IS NULL
              AND tstzrange(g.valid_from,g.valid_until,'[)') && tstzrange(v.valid_from,v.valid_until,'[)')
              AND ((r.domain IN ('technical','security')) <> (v_domain IN ('technical','security'))
                OR (r.domain='display') <> (v_domain='display')
                OR (r.domain IN ('technical','security') AND v_domain IN ('technical','security') AND r.domain <> v_domain))
        ) THEN RAISE EXCEPTION 'Functiescheiding verhindert toekenning'; END IF;
        INSERT INTO authorization_grant (user_id,role_code,area_code,product_id,equipment_code,valid_from,valid_until)
        VALUES (v.user_id,v.role_code,v.area_code,v.product_id,v.equipment_code,v.valid_from,v.valid_until)
        RETURNING id INTO v_grant;
    END IF;
    INSERT INTO authorization_decision (request_id,decided_by,approved,reason,grant_id)
    VALUES (v.id,p_actor,p_approved,p_reason,v_grant);
    RETURN v_grant;
END $$;

-- Migratie 0052: geen oude roltoekenning via de gewone applicatie (D99).
SET search_path = fabriek, public;

ALTER TABLE gebruiker DROP CONSTRAINT gebruiker_rol_check;
ALTER TABLE gebruiker ADD CONSTRAINT gebruiker_rol_check
    CHECK (rol IN ('pending','operator','ploegleider','kwaliteit','beheerder','analist','planner','scherm','productiemanager'));

CREATE FUNCTION authorization_guard_legacy_role() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
               AND pg_has_role(current_user,oid,'MEMBER')) THEN
        IF TG_OP = 'INSERT' THEN
            IF NEW.rol <> 'pending' OR NEW.gedeeld OR NOT NEW.wachtwoord_wijzigen THEN
                RAISE EXCEPTION 'Nieuw account vereist gecontroleerde roltoekenning';
            END IF;
        ELSE
            IF NEW.rol IS DISTINCT FROM OLD.rol OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
               OR NEW.id IS DISTINCT FROM OLD.id THEN
                RAISE EXCEPTION 'Oude rol of identiteit mag niet rechtstreeks wijzigen';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER authorization_guard_legacy_role BEFORE INSERT OR UPDATE ON gebruiker
    FOR EACH ROW EXECUTE FUNCTION authorization_guard_legacy_role();
REVOKE EXECUTE ON FUNCTION authorization_guard_legacy_role() FROM PUBLIC;

-- Migratie 0053: bescherm alle bevoegde identiteiten tegen gewone accountresets.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION authorization_protect_identity() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Alleen de vertrouwde eigenaar (inclusief gecontroleerde SECURITY DEFINER
    -- wachtwoordwijziging) valt buiten de blokkade. Een gewone app-login niet.
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
       AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
                    AND pg_has_role(current_user, oid, 'MEMBER'))
       AND (
         OLD.rol <> 'pending'
         OR EXISTS (SELECT 1 FROM authorization_grant g
                    WHERE g.user_id=OLD.id AND g.revoked_at IS NULL)
       )
       AND (NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
         OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
         OR NEW.rol IS DISTINCT FROM OLD.rol
         OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam
         OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
         OR (NEW.actief IS DISTINCT FROM OLD.actief AND
             (NEW.actief OR EXISTS (SELECT 1 FROM authorization_grant g
                JOIN authorization_role r ON r.code=g.role_code
                WHERE g.user_id=OLD.id AND g.revoked_at IS NULL AND r.domain IN ('technical','security'))))) THEN
        RAISE EXCEPTION 'Kritisch account vereist gecontroleerd identiteitsbeheer';
    END IF;
    RETURN NEW;
END $$;

-- Een account met een door technisch beheer gekozen tijdelijk wachtwoord
-- mag geen nieuwe bevoegdheden krijgen voordat het persoonlijk is ingericht.
CREATE OR REPLACE FUNCTION authorization_decide(p_actor uuid, p_request uuid, p_approved boolean, p_reason text)
RETURNS uuid LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v authorization_request%ROWTYPE; v_grant uuid; v_domain text;
BEGIN
    -- Serialiseer besluiten voor hetzelfde doelaccount, ook uit verschillende aanvragen.
    SELECT * INTO v FROM authorization_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND OR p_actor IS NULL OR p_approved IS NULL OR
       p_actor = v.requested_by OR p_actor = v.user_id OR
       NOT authorization_permits(p_actor,'authorization.approve',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Onafhankelijke bevoegde beoordelaar vereist';
    END IF;
    IF EXISTS (SELECT 1 FROM authorization_decision WHERE request_id=p_request) THEN
        RAISE EXCEPTION 'Aanvraag is al beoordeeld';
    END IF;
    PERFORM 1 FROM gebruiker WHERE id=v.user_id FOR UPDATE;
    IF p_approved THEN
        IF NOT authorization_permits(v.requested_by,'authorization.request',NULL,NULL,NULL) THEN
            RAISE EXCEPTION 'Aanvrager is niet meer bevoegd';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=v.user_id AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen) THEN
            RAISE EXCEPTION 'Ongeldig persoonlijk doelaccount';
        END IF;
        IF v.valid_until IS NOT NULL AND v.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Geldigheid is verlopen';
        END IF;
        SELECT domain INTO v_domain FROM authorization_role WHERE code=v.role_code;
        IF EXISTS (
            SELECT 1 FROM authorization_grant g JOIN authorization_role r ON r.code=g.role_code
            WHERE g.user_id=v.user_id AND g.revoked_at IS NULL
              AND tstzrange(g.valid_from,g.valid_until,'[)') && tstzrange(v.valid_from,v.valid_until,'[)')
              AND ((r.domain IN ('technical','security')) <> (v_domain IN ('technical','security'))
                OR (r.domain='display') <> (v_domain='display')
                OR (r.domain IN ('technical','security') AND v_domain IN ('technical','security') AND r.domain <> v_domain))
        ) THEN RAISE EXCEPTION 'Functiescheiding verhindert toekenning'; END IF;
        INSERT INTO authorization_grant (user_id,role_code,area_code,product_id,equipment_code,valid_from,valid_until)
        VALUES (v.user_id,v.role_code,v.area_code,v.product_id,v.equipment_code,v.valid_from,v.valid_until)
        RETURNING id INTO v_grant;
    END IF;
    INSERT INTO authorization_decision (request_id,decided_by,approved,reason,grant_id)
    VALUES (v.id,p_actor,p_approved,p_reason,v_grant);
    RETURN v_grant;
END $$;

-- Migratie 0054: expliciete bootstrap uitsluitend op een lege identiteitsadministratie.
SET search_path = fabriek, public;

CREATE TABLE authorization_bootstrap (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    system_user_id uuid NOT NULL REFERENCES gebruiker(id),
    security_user_a uuid NOT NULL REFERENCES gebruiker(id),
    security_user_b uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    database_actor text NOT NULL,
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    CHECK (system_user_id <> security_user_a AND system_user_id <> security_user_b AND security_user_a <> security_user_b)
);

CREATE FUNCTION authorization_bootstrap_empty(p_system text,p_system_password text,
    p_a text,p_a_password text,p_b text,p_b_password text,p_reason text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_system uuid; v_a uuid; v_b uuid;
BEGIN
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.gebruiker'::regclass)) THEN
        RAISE EXCEPTION 'Bootstrap vereist database-eigenaar';
    END IF;
    LOCK TABLE gebruiker IN SHARE ROW EXCLUSIVE MODE;
    IF EXISTS (SELECT 1 FROM gebruiker) OR EXISTS (SELECT 1 FROM authorization_bootstrap) THEN
        RAISE EXCEPTION 'Bootstrap uitsluitend op lege identiteitsadministratie';
    END IF;
    IF p_system IS NULL OR p_a IS NULL OR p_b IS NULL
       OR p_system !~ '^[a-z0-9._-]{3,40}$' OR p_a !~ '^[a-z0-9._-]{3,40}$' OR p_b !~ '^[a-z0-9._-]{3,40}$'
       OR p_system=p_a OR p_system=p_b OR p_a=p_b
       OR length(coalesce(p_system_password,'')) < 8 OR length(coalesce(p_a_password,'')) < 8
       OR length(coalesce(p_b_password,'')) < 8
       OR p_system_password=p_a_password OR p_system_password=p_b_password OR p_a_password=p_b_password
       OR btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Drie afzonderlijke identiteiten, wachtwoorden en reden vereist';
    END IF;
    INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash)
      VALUES(p_system,'beheerder',wachtwoord_hash(p_system_password)) RETURNING id INTO v_system;
    INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash)
      VALUES(p_a,'pending',wachtwoord_hash(p_a_password)) RETURNING id INTO v_a;
    INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash)
      VALUES(p_b,'pending',wachtwoord_hash(p_b_password)) RETURNING id INTO v_b;
    INSERT INTO authorization_grant(user_id,role_code) VALUES
      (v_system,'system_administrator'),(v_a,'security_administrator'),(v_b,'security_administrator');
    INSERT INTO authorization_bootstrap(system_user_id,security_user_a,security_user_b,database_actor,reason)
      VALUES(v_system,v_a,v_b,current_user,p_reason);
END $$;
CREATE TRIGGER authorization_bootstrap_immutable BEFORE UPDATE OR DELETE ON authorization_bootstrap
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
REVOKE ALL ON authorization_bootstrap FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION authorization_bootstrap_empty(text,text,text,text,text,text,text) FROM PUBLIC;

-- Migratie 0055: eigenaar-only herstel met twee persoonlijk bevestigde security-identiteiten.
SET search_path = fabriek, public;

CREATE TABLE authorization_recovery (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES gebruiker(id),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    approved_by uuid NOT NULL REFERENCES gebruiker(id),
    reason text NOT NULL CHECK (btrim(reason) <> ''),
    recovered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (user_id <> requested_by AND user_id <> approved_by AND requested_by <> approved_by)
);
CREATE TRIGGER authorization_recovery_immutable BEFORE UPDATE OR DELETE ON authorization_recovery
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();

-- Beide bevestigingen gelden voor dezelfde concrete herstelhandeling.
-- Geen automatisch activeren, geen nieuwe grants, geen herstel van gedeelde accounts.
-- De eigenaar begeleidt de persoonlijke overdracht; het wachtwoord wordt niet gelogd.
CREATE FUNCTION authorization_recover_confirmed(p_target uuid,p_requester uuid,p_approver uuid,
    p_reason text,p_requester_password text,p_approver_password text,p_new_password text)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_a text; v_b text; v_login record;
BEGIN
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.gebruiker'::regclass)) THEN
        RAISE EXCEPTION 'Herstel vereist database-eigenaar';
    END IF;
    IF p_target IS NULL OR p_requester IS NULL OR p_approver IS NULL
       OR p_target=p_requester OR p_target=p_approver OR p_requester=p_approver
       OR btrim(coalesce(p_reason,''))='' OR length(coalesce(p_new_password,''))<8 THEN
        RAISE EXCEPTION 'Onafhankelijke herstelidentiteiten, reden en wachtwoord vereist';
    END IF;
    -- Vaste vergrendelvolgorde voorkomt onderlinge blokkades bij gelijktijdig herstel.
    PERFORM id FROM gebruiker WHERE id IN (p_target,p_requester,p_approver) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=p_target AND actief AND NOT gedeeld)
       OR NOT authorization_permits(p_requester,'authorization.request',NULL,NULL,NULL)
       OR NOT authorization_permits(p_approver,'authorization.approve',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Geen bevoegdheid voor gecontroleerd herstel';
    END IF;
    SELECT gebruikersnaam INTO v_a FROM gebruiker WHERE id=p_requester;
    SELECT gebruikersnaam INTO v_b FROM gebruiker WHERE id=p_approver;
    SELECT * INTO v_login FROM inloggen(v_a,p_requester_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_requester THEN RETURN 'denied'; END IF;
    SELECT * INTO v_login FROM inloggen(v_b,p_approver_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_approver THEN RETURN 'denied'; END IF;
    -- Herstel blokkeert normale toegang totdat de accounthouder het wachtwoord wijzigt.
    UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash(p_new_password),wachtwoord_wijzigen=true
      WHERE id=p_target;
    INSERT INTO authorization_recovery(user_id,requested_by,approved_by,reason)
      VALUES(p_target,p_requester,p_approver,p_reason);
    RETURN 'recovered';
END $$;
REVOKE ALL ON authorization_recovery FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION authorization_recover_confirmed(uuid,uuid,uuid,text,text,text,text) FROM PUBLIC;

-- Migratie 0056: sessiegeneratie bij identiteitswijzigingen.
SET search_path = fabriek, public;
ALTER TABLE gebruiker ADD COLUMN session_version bigint NOT NULL DEFAULT 1 CHECK (session_version > 0);
CREATE FUNCTION authorization_session_version() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='INSERT' THEN
        NEW.session_version := 1;
    ELSIF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
       OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
       OR NEW.actief IS DISTINCT FROM OLD.actief OR NEW.rol IS DISTINCT FROM OLD.rol
       OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
       OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam THEN
        NEW.session_version := OLD.session_version + 1;
    ELSE
        NEW.session_version := OLD.session_version;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER authorization_session_version BEFORE INSERT OR UPDATE ON gebruiker
    FOR EACH ROW EXECUTE FUNCTION authorization_session_version();
REVOKE EXECUTE ON FUNCTION authorization_session_version() FROM PUBLIC;

-- Neem de generatie onder dezelfde accountlock als de wachtwoordcontrole op.
CREATE FUNCTION login_with_session(p_name text,p_password text,p_pc text)
RETURNS TABLE(id uuid,rol text,gebruikersnaam text,wacht_seconden int,session_version bigint,ww boolean)
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v record;
BEGIN
    SELECT * INTO v FROM inloggen(p_name,p_password,p_pc);
    IF v.id IS NULL THEN
        RETURN QUERY SELECT NULL::uuid,NULL::text,NULL::text,v.wacht_seconden,NULL::bigint,NULL::boolean;
    ELSE
        RETURN QUERY SELECT v.id,v.rol,v.gebruikersnaam,v.wacht_seconden,g.session_version,g.wachtwoord_wijzigen
            FROM gebruiker g WHERE g.id=v.id;
    END IF;
END $$;

-- De oude token-generatie moet ook binnen de wijzigingstransactie kloppen.
CREATE FUNCTION change_password_session(p_user uuid,p_version bigint,p_current text,p_new text)
RETURNS TABLE(status text,session_version bigint)
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_status text;
BEGIN
    PERFORM 1 FROM gebruiker g WHERE g.id=p_user AND g.session_version=p_version FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'stale'::text,NULL::bigint; RETURN; END IF;
    v_status := change_password_confirmed(p_user,p_current,p_new);
    RETURN QUERY SELECT v_status,g.session_version FROM gebruiker g WHERE g.id=p_user;
END $$;
REVOKE EXECUTE ON FUNCTION login_with_session(text,text,text),change_password_session(uuid,bigint,text,text) FROM PUBLIC;

-- Migratie 0057: diagnose voor noodherstel, geen automatische bevoegdheidstoekenning.
SET search_path = fabriek, public;

-- Een bevoegd account is niet noodzakelijk beschikbaar: dit is uitsluitend
-- een technische bovengrens, geen bewijs van aanwezigheid of wachtwoordbezit.
CREATE FUNCTION authorization_recovery_readiness(p_target uuid)
RETURNS TABLE(eligible_requesters bigint,eligible_approvers bigint,independent_pairs bigint)
LANGUAGE sql STABLE SET search_path = pg_catalog,fabriek,pg_temp AS $$
    WITH candidates AS (
      SELECT id,
        authorization_permits(id,'authorization.request',NULL,NULL,NULL) AS can_request,
        authorization_permits(id,'authorization.approve',NULL,NULL,NULL) AS can_approve
      FROM gebruiker WHERE id <> p_target AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen
    )
    SELECT (SELECT count(*) FROM candidates WHERE can_request),
           (SELECT count(*) FROM candidates WHERE can_approve),
           (SELECT count(*) FROM candidates a CROSS JOIN candidates b
              WHERE a.id<>b.id AND a.can_request AND b.can_approve)
$$;
REVOKE EXECUTE ON FUNCTION authorization_recovery_readiness(uuid) FROM PUBLIC;

-- Migratie 0058: scheid operationeel personeelsbeheer en accountbeheer.
SET search_path = fabriek, public;
INSERT INTO authorization_permission(code,domain) VALUES
 ('personnel.read','operations'), ('personnel.manage','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('manufacturing_manager','personnel.read'), ('manufacturing_manager','personnel.manage');

-- Alleen een bestaande actieve persoonlijke koppeling teruggeven.
-- Inloggen creëert nooit meer een personeelsidentiteit.
CREATE OR REPLACE FUNCTION operator_van_account(p_gebruiker uuid)
RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog,fabriek,pg_temp AS $$
    SELECT o.id FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id
    WHERE g.id=p_gebruiker AND g.actief AND NOT g.gedeeld AND o.actief
$$;

-- Historische koppelingen blijven intact; koppelen is een aparte gecontroleerde
-- handeling, voorlopig alleen door de vertrouwde eigenaar. Geen vrije app-write.
CREATE FUNCTION authorization_personnel_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
               AND pg_has_role(current_user,oid,'MEMBER')) THEN
        IF TG_OP='INSERT' THEN
            IF NEW.gebruiker_id IS NOT NULL THEN
                RAISE EXCEPTION 'Personeelskoppeling vereist gecontroleerd identiteitsbeheer';
            END IF;
        ELSIF NEW.gebruiker_id IS DISTINCT FROM OLD.gebruiker_id OR NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION 'Personeelskoppeling vereist gecontroleerd identiteitsbeheer';
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER authorization_personnel_identity_guard BEFORE INSERT OR UPDATE ON operator
    FOR EACH ROW EXECUTE FUNCTION authorization_personnel_identity_guard();
REVOKE EXECUTE ON FUNCTION authorization_personnel_identity_guard() FROM PUBLIC;

-- Migratie 0059: persoonlijk bevestigd autorisatiekanaal, zonder eigenaarlogin.
SET search_path = fabriek, public;

-- Afzonderlijke NOLOGIN-groepsrol. IT maakt persoonlijke database-logins
-- uitsluitend na organisatorische goedkeuring; geen automatische leden.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='mes_security_channel') THEN
        CREATE ROLE mes_security_channel NOLOGIN;
    END IF;
END $$;

-- Elke handeling verifieert opnieuw de persoonlijke MES-identiteit.
-- Onjuiste wachtwoorden retourneren status zodat de poging gecommit kan worden.
CREATE FUNCTION authorization_channel_submit(p_actor uuid,p_user uuid,p_role text,
    p_area text,p_product uuid,p_equipment text,p_from timestamptz,p_until timestamptz,
    p_reason text,p_password text)
RETURNS TABLE(status text,request_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_id uuid;
BEGIN
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
    IF v_login.id IS DISTINCT FROM p_actor THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
    v_id := authorization_submit(p_actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason);
    RETURN QUERY SELECT 'submitted'::text,v_id;
END $$;

CREATE FUNCTION authorization_channel_decide(p_actor uuid,p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT * FROM authorization_decide_confirmed(p_actor,p_request,p_approved,p_reason,p_password)
$$;
CREATE FUNCTION authorization_channel_revoke(p_actor uuid,p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT authorization_revoke_confirmed(p_actor,p_grant,p_reason,p_password)
$$;

-- Alleen voor de aparte groepsrol; gewone applicatie en PUBLIC nooit.
REVOKE ALL ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text),
 authorization_channel_revoke(uuid,uuid,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA fabriek TO mes_security_channel;
GRANT EXECUTE ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text),
 authorization_channel_revoke(uuid,uuid,text,text) TO mes_security_channel;

-- Migratie 0060: bind de persoonlijke PostgreSQL-login aan precies één MES-identiteit.
SET search_path = fabriek, public;
CREATE TABLE authorization_channel_identity (
    database_role_oid oid PRIMARY KEY,
    database_role_name name NOT NULL UNIQUE,
    user_id uuid NOT NULL UNIQUE REFERENCES gebruiker(id),
    registered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    registered_by name NOT NULL DEFAULT session_user,
    reason text NOT NULL CHECK (btrim(reason)<>'')
);
REVOKE ALL ON authorization_channel_identity FROM PUBLIC;
CREATE TRIGGER authorization_channel_identity_immutable
    BEFORE UPDATE OR DELETE ON authorization_channel_identity
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();

-- SESSION_USER blijft de oorspronkelijke database-login, ook in SECURITY DEFINER
-- en na SET ROLE. Een heraangemaakte rol met dezelfde naam heeft een andere OID.
CREATE FUNCTION authorization_channel_actor(p_permission text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    SELECT i.user_id INTO v_actor
    FROM authorization_channel_identity i JOIN pg_roles r ON r.oid=i.database_role_oid
    WHERE r.rolname=session_user AND r.rolname=i.database_role_name
      AND r.rolcanlogin AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
      AND NOT r.rolreplication AND NOT r.rolbypassrls
      AND pg_has_role(r.oid,'mes_security_channel','MEMBER')
      AND NOT EXISTS (SELECT 1 FROM pg_roles a WHERE a.rolname IN ('mes_app','batchgui_app')
                     AND pg_has_role(r.oid,a.oid,'MEMBER'))
      AND authorization_permits(i.user_id,p_permission,NULL,NULL,NULL);
    IF v_actor IS NULL THEN RAISE EXCEPTION 'Geen gebonden bevoegde security-identiteit'; END IF;
    RETURN v_actor;
END $$;
REVOKE ALL ON FUNCTION authorization_channel_actor(text) FROM PUBLIC;

-- Geen vrije actoridentiteit meer in de publieke interface. Oude signatures
-- blijven eigenaar-only voor compatibiliteit van migratie/diagnose, niet voor kanaalleden.
REVOKE EXECUTE ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text), authorization_channel_revoke(uuid,uuid,text,text)
 FROM mes_security_channel;
CREATE FUNCTION authorization_channel_submit(p_user uuid,p_role text,p_area text,p_product uuid,p_equipment text,
 p_from timestamptz,p_until timestamptz,p_reason text,p_password text)
RETURNS TABLE(status text,request_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
 SELECT * FROM authorization_channel_submit(authorization_channel_actor('authorization.request'),
   p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason,p_password)
$$;
CREATE FUNCTION authorization_channel_decide(p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
 SELECT * FROM authorization_channel_decide(authorization_channel_actor('authorization.approve'),
   p_request,p_approved,p_reason,p_password)
$$;
CREATE FUNCTION authorization_channel_revoke(p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
 SELECT authorization_channel_revoke(authorization_channel_actor('authorization.revoke'),p_grant,p_reason,p_password)
$$;

CREATE FUNCTION authorization_channel_requests()
RETURNS TABLE(request_id uuid,requested_by uuid,requester_name text,user_id uuid,user_name text,role_code text,
 area_code text,product_id uuid,equipment_code text,valid_from timestamptz,valid_until timestamptz,
 reason text,requested_at timestamptz,decided_by uuid,approved boolean,decision_reason text,decided_at timestamptz,grant_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM authorization_channel_actor('authorization.read');
 RETURN QUERY SELECT q.id,q.requested_by,a.gebruikersnaam,q.user_id,u.gebruikersnaam,q.role_code,
 q.area_code,q.product_id,q.equipment_code,q.valid_from,q.valid_until,q.reason,q.requested_at,
 d.decided_by,d.approved,d.reason,d.decided_at,d.grant_id
 FROM authorization_request q JOIN gebruiker a ON a.id=q.requested_by JOIN gebruiker u ON u.id=q.user_id
 LEFT JOIN authorization_decision d ON d.request_id=q.id ORDER BY q.requested_at DESC,q.id;
END $$;
CREATE FUNCTION authorization_channel_grants()
RETURNS TABLE(grant_id uuid,user_id uuid,user_name text,role_code text,area_code text,product_id uuid,equipment_code text,
 valid_from timestamptz,valid_until timestamptz,revoked_at timestamptz,revoked_by uuid,revocation_reason text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM authorization_channel_actor('authorization.read');
 RETURN QUERY SELECT g.id,g.user_id,u.gebruikersnaam,g.role_code,g.area_code,g.product_id,g.equipment_code,
 g.valid_from,g.valid_until,g.revoked_at,r.revoked_by,r.reason
 FROM authorization_grant g JOIN gebruiker u ON u.id=g.user_id
 LEFT JOIN authorization_revocation r ON r.grant_id=g.id ORDER BY g.valid_from DESC,g.id;
END $$;
REVOKE ALL ON FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,boolean,text,text),authorization_channel_revoke(uuid,text,text),
 authorization_channel_requests(),authorization_channel_grants() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,boolean,text,text),authorization_channel_revoke(uuid,text,text),
 authorization_channel_requests(),authorization_channel_grants() TO mes_security_channel;

-- Migratie 0061: append-only levenscyclus van persoonlijke securitybindingen.
SET search_path = fabriek, public;

-- Een oude rol-OID en naam blijven gereserveerd; een vervangende login heeft
-- een nieuwe naam/OID. Een MES-account mag na intrekking opnieuw worden gebonden.
ALTER TABLE authorization_channel_identity DROP CONSTRAINT authorization_channel_identity_user_id_key;
CREATE TABLE authorization_channel_identity_revocation (
    database_role_oid oid PRIMARY KEY REFERENCES authorization_channel_identity(database_role_oid),
    revoked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revoked_by name NOT NULL DEFAULT session_user,
    reason text NOT NULL CHECK (btrim(reason)<>'')
);
CREATE TRIGGER authorization_channel_identity_revocation_immutable BEFORE UPDATE OR DELETE
    ON authorization_channel_identity_revocation FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
REVOKE ALL ON authorization_channel_identity_revocation FROM PUBLIC;

-- Geen andere directe of indirecte groepsrollen, ook geen beheeroptie
-- op de toegestane groep. Rechtstreeks toegekende objectprivileges en
-- andere databases vallen buiten deze toets en vereisen IT-controle.
CREATE FUNCTION authorization_channel_role_safe(p_role oid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid=p_role AND r.rolcanlogin
    AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
    AND NOT r.rolreplication AND NOT r.rolbypassrls)
 AND pg_has_role(p_role,'mes_security_channel','MEMBER')
 AND NOT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid<>p_role AND r.rolname<>'mes_security_channel'
                 AND pg_has_role(p_role,r.oid,'MEMBER'))
 AND NOT EXISTS (SELECT 1 FROM pg_auth_members a WHERE a.member=p_role AND a.admin_option)
$$;

-- Eigenaar-only registratie van een reeds apart door IT ingerichte login.
-- Geen CREATE ROLE, wachtwoordbeheer of automatische MES-grants.
CREATE FUNCTION authorization_channel_bind(p_role name,p_user uuid,p_reason text)
RETURNS oid LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_oid oid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.authorization_channel_identity'::regclass)) THEN
    RAISE EXCEPTION 'Binding vereist database-eigenaar';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Reden en goedkeuringsreferentie vereist'; END IF;
 SELECT oid INTO v_oid FROM pg_roles WHERE rolname=p_role;
 IF v_oid IS NULL OR NOT authorization_channel_role_safe(v_oid) THEN
    RAISE EXCEPTION 'Ongeschikte persoonlijke database-login';
 END IF;
 PERFORM 1 FROM gebruiker WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR NOT authorization_permits(p_user,'authorization.read',NULL,NULL,NULL) THEN
    RAISE EXCEPTION 'Geen bevoegde persoonlijke security-identiteit';
 END IF;
 IF EXISTS (SELECT 1 FROM authorization_channel_identity i WHERE i.user_id=p_user
     AND NOT EXISTS (SELECT 1 FROM authorization_channel_identity_revocation v WHERE v.database_role_oid=i.database_role_oid)) THEN
    RAISE EXCEPTION 'MES-identiteit heeft al een actieve binding';
 END IF;
 INSERT INTO authorization_channel_identity(database_role_oid,database_role_name,user_id,reason)
 VALUES(v_oid,p_role,p_user,p_reason);
 RETURN v_oid;
END $$;

CREATE FUNCTION authorization_channel_unbind(p_role name,p_reason text)
RETURNS oid LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_oid oid; v_user uuid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.authorization_channel_identity'::regclass)) THEN
    RAISE EXCEPTION 'Intrekking vereist database-eigenaar';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Reden vereist'; END IF;
 SELECT database_role_oid,user_id INTO v_oid,v_user FROM authorization_channel_identity WHERE database_role_name=p_role;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende binding'; END IF;
 PERFORM 1 FROM gebruiker WHERE id=v_user FOR UPDATE;
 INSERT INTO authorization_channel_identity_revocation(database_role_oid,reason) VALUES(v_oid,p_reason);
 RETURN v_oid;
END $$;

CREATE OR REPLACE FUNCTION authorization_channel_actor(p_permission text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    SELECT i.user_id INTO v_actor
    FROM authorization_channel_identity i JOIN pg_roles r ON r.oid=i.database_role_oid
    WHERE r.rolname=session_user AND r.rolname=i.database_role_name
      AND r.rolcanlogin AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
      AND NOT r.rolreplication AND NOT r.rolbypassrls
      AND pg_has_role(r.oid,'mes_security_channel','MEMBER')
      AND NOT EXISTS (SELECT 1 FROM pg_roles a WHERE a.rolname IN ('mes_app','batchgui_app')
                     AND pg_has_role(r.oid,a.oid,'MEMBER'))
      AND NOT EXISTS (SELECT 1 FROM authorization_channel_identity_revocation v WHERE v.database_role_oid=i.database_role_oid)
      AND authorization_channel_role_safe(r.oid)
      AND authorization_permits(i.user_id,p_permission,NULL,NULL,NULL);
    IF v_actor IS NULL THEN RAISE EXCEPTION 'Geen gebonden bevoegde security-identiteit'; END IF;
    RETURN v_actor;
END $$;

REVOKE ALL ON FUNCTION authorization_channel_role_safe(oid),authorization_channel_bind(name,uuid,text),
 authorization_channel_unbind(name,text) FROM PUBLIC;

-- Migratie 0062: persoonlijke bevestiging van tijdelijke legacy-kwaliteitsbesluiten.
SET search_path = fabriek, public;

-- De oude uitvoeringsfuncties blijven uitsluitend voor de eigenaar en de
-- bevestigde ingang beschikbaar. Een reguliere keuring is geen MES Quality Release.
CREATE FUNCTION quality_decision_confirmed(p_actor uuid,p_session bigint,p_kind text,
 p_target uuid,p_decision text,p_reason text,p_step text,p_password text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_product uuid; v_lot uuid;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker
 WHERE id=p_actor AND session_version=p_session AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 IF p_decision IS NULL OR p_decision NOT IN ('vrijgegeven','afgekeurd') THEN
   RAISE EXCEPTION 'Alleen vrijgave of afkeuring; herbewerking vereist een afzonderlijke opdracht';
 END IF;
 IF p_kind='inspection' THEN
   SELECT r.product_id,r.lot_id INTO v_product,v_lot FROM keuring k
   JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE k.id=p_target FOR UPDATE OF k,r;
   IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
   IF NOT authorization_permits(p_actor,'inspection.decide',NULL,v_product,NULL)
     OR (v_lot IS NOT NULL AND EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=v_lot
         AND NOT authorization_permits(p_actor,'inspection.decide',NULL,b.product_id,NULL))) THEN
     RETURN 'denied';
   END IF;
 ELSIF p_kind='batch' THEN
   SELECT product_id INTO v_product FROM batch WHERE id=p_target FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Batch bestaat niet'; END IF;
   IF NOT authorization_permits(p_actor,'inspection.batch.decide',NULL,v_product,NULL) THEN RETURN 'denied'; END IF;
 ELSE RAISE EXCEPTION 'Onbekend besluitobject';
 END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 IF p_kind='inspection' THEN
   IF EXISTS (SELECT 1 FROM keuring WHERE id=p_target AND status<>'open') THEN
     RAISE EXCEPTION 'Over deze stap is al beslist';
   END IF;
   PERFORM beslis_keuring(p_target,p_decision,p_reason,p_actor,NULL);
 ELSE
   INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door)
   VALUES(p_target,p_decision,p_reason,p_actor);
 END IF;
 RETURN 'decided';
END $$;
REVOKE ALL ON FUNCTION quality_decision_confirmed(uuid,bigint,text,uuid,text,text,text,text) FROM PUBLIC;

-- Bescherm besluiten ook wanneer een oude route rechtstreeks een tabel benadert.
CREATE FUNCTION quality_legacy_decision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
            AND pg_has_role(current_user,oid,'MEMBER')) THEN
   IF TG_TABLE_NAME='batch_besluit' THEN
     IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Besluitregistratie is onveranderlijk'; END IF;
     IF NEW.besluit <> 'in_beoordeling' THEN RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist'; END IF;
   ELSE
     IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist'; END IF;
     IF NEW.status <> 'open' OR NEW.besloten_door IS NOT NULL OR NEW.besloten_op IS NOT NULL THEN
       RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist';
     END IF;
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER quality_guard_batch BEFORE INSERT OR UPDATE ON batch_besluit
 FOR EACH ROW EXECUTE FUNCTION quality_legacy_decision_guard();
CREATE TRIGGER quality_guard_inspection BEFORE INSERT OR UPDATE ON keuring
 FOR EACH ROW EXECUTE FUNCTION quality_legacy_decision_guard();
REVOKE ALL ON FUNCTION quality_legacy_decision_guard(),beslis_keuring(uuid,text,text,uuid,text) FROM PUBLIC;

-- Migratie 0063: geen uitvoering van herbewerking zonder vooraf bestaande opdracht.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION koppel_herbewerking() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_id uuid;
BEGIN
    IF NOT NEW.herbewerking_start THEN RETURN NULL; END IF;
    -- Vergrendel en consumeer uitsluitend een passende, vooraf geregistreerde opdracht.
    SELECT h.id INTO v_id FROM herbewerking h
      WHERE h.status='open' AND h.processtap_id=NEW.processtap_id
        AND h.batch_id IS NOT DISTINCT FROM NEW.batch_id
        AND h.lot_id IS NOT DISTINCT FROM NEW.lot_id
        AND h.aangemaakt_door IS NOT NULL
        AND btrim(h.reden)=btrim(NEW.reden)
      FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vooraf geregistreerde herbewerkingsopdracht vereist';
    END IF;
    UPDATE herbewerking SET status='gestart',stapregistratie_id=NEW.id WHERE id=v_id;
    RETURN NULL;
END $$;

-- Een legacy-opdracht mag niet worden aangemaakt vanuit een batch in
-- beoordeling: dat zou de onafhankelijke kwaliteitsblokkade opheffen.
CREATE FUNCTION quality_rework_hold_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='INSERT' AND NEW.batch_id IS NOT NULL AND EXISTS
    (SELECT 1 FROM batch WHERE id=NEW.batch_id AND status='in_beoordeling') THEN
    RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER quality_rework_hold BEFORE INSERT ON herbewerking
 FOR EACH ROW EXECUTE FUNCTION quality_rework_hold_guard();
REVOKE ALL ON FUNCTION quality_rework_hold_guard() FROM PUBLIC;

CREATE OR REPLACE FUNCTION maak_herbewerking(p_nummer text, p_stapcode text, p_reden text, p_door uuid, p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v_rol    text;
    v_batch  batch%ROWTYPE;
    v_lot    lot%ROWTYPE;
    v_stap   processtap%ROWTYPE;
    v_id     uuid;
BEGIN
    SELECT rol INTO v_rol FROM gebruiker WHERE id = p_door AND actief;
    IF v_rol IS NULL OR v_rol NOT IN ('kwaliteit', 'productiemanager') THEN
        RAISE EXCEPTION 'Alleen Kwaliteit of de productiemanager maakt een herbewerking aan';
    END IF;
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;

    SELECT * INTO v_batch FROM batch WHERE batchnummer = p_nummer FOR UPDATE;
    IF FOUND THEN
        IF v_batch.status = 'in_lot' THEN
            RAISE EXCEPTION 'Batch % zit al in een lot; maak de herbewerking voor het lot', p_nummer;
        END IF;
        IF v_batch.status NOT IN ('in_productie', 'in_beoordeling') THEN
            RAISE EXCEPTION 'Batch % heeft status %; geen herbewerking mogelijk', p_nummer, v_batch.status;
        END IF;
        IF v_stap.niveau <> 'batch' OR NOT in_route(v_batch.product_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is geen batchstap in de route van deze batch', p_stapcode;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id = v_batch.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
            RAISE EXCEPTION 'Stap % is voor deze batch nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
        END IF;
        IF EXISTS (SELECT 1 FROM herbewerking WHERE batch_id = v_batch.id AND status = 'open') THEN
            RAISE EXCEPTION 'Voor batch % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
        END IF;
        IF v_batch.status = 'in_beoordeling' THEN
            RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
        END IF;
        INSERT INTO herbewerking (id, batch_id, processtap_id, reden, aangemaakt_door)
        VALUES (coalesce(p_id, gen_random_uuid()), v_batch.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
        RETURN v_id;
    END IF;

    SELECT * INTO v_lot FROM lot WHERE lotnummer = p_nummer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch of lot %', p_nummer; END IF;
    IF v_lot.status NOT IN ('in_productie', 'gereed') THEN
        RAISE EXCEPTION 'Lot % heeft status %; geen herbewerking mogelijk', p_nummer, v_lot.status;
    END IF;
    IF v_stap.niveau <> 'lot' OR NOT in_route(lot_product(v_lot.id), v_stap.id) THEN
        RAISE EXCEPTION 'Stap % is geen lotstap in de route van dit lot', p_stapcode;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id = v_lot.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
        RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
    END IF;
    IF EXISTS (SELECT 1 FROM herbewerking WHERE lot_id = v_lot.id AND status = 'open') THEN
        RAISE EXCEPTION 'Voor lot % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
    END IF;
    INSERT INTO herbewerking (id, lot_id, processtap_id, reden, aangemaakt_door)
    VALUES (coalesce(p_id, gen_random_uuid()), v_lot.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
    RETURN v_id;
END $$;

-- Migratie 0064: bevestigde tijdelijke herbewerkingsopdrachten.
SET search_path = fabriek, public;

CREATE FUNCTION rework_order_permission(p_actor uuid,p_batch uuid,p_lot uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog,fabriek,pg_temp AS $$
 SELECT CASE WHEN p_batch IS NOT NULL AND p_lot IS NULL THEN
   EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
     (authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)
      OR authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
 WHEN p_lot IS NOT NULL AND p_batch IS NULL THEN
   EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
   AND (
     (authorization_permits(p_actor,'inspection.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=p_lot AND NOT authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)))
     OR
     (authorization_permits(p_actor,'operations.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=p_lot AND NOT authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
   )
 ELSE false END
$$;

CREATE FUNCTION rework_order_confirmed(p_actor uuid,p_session bigint,p_number text,p_step text,p_reason text,p_id uuid,p_password text)
RETURNS TABLE(status text,order_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_batch uuid; v_lot uuid; v_id uuid;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor AND session_version=p_session
 AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT id INTO v_batch FROM batch WHERE batchnummer=p_number FOR UPDATE;
 IF NOT FOUND THEN SELECT id INTO v_lot FROM lot WHERE lotnummer=p_number FOR UPDATE; END IF;
 IF NOT rework_order_permission(p_actor,v_batch,v_lot) THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 v_id:=maak_herbewerking(p_number,p_step,p_reason,p_actor,p_id);
 RETURN QUERY SELECT 'created'::text,v_id;
END $$;

CREATE FUNCTION rework_cancel_confirmed(p_actor uuid,p_session bigint,p_id uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_order herbewerking%ROWTYPE;
BEGIN
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor AND session_version=p_session
 AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO v_order FROM herbewerking WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR NOT rework_order_permission(p_actor,v_order.batch_id,v_order.lot_id) THEN RETURN 'denied'; END IF;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 PERFORM trek_herbewerking_in(p_id,p_reason,p_actor);
 RETURN 'cancelled';
END $$;

-- De gecontroleerde koppeling vanuit een stapregistratie blijft functioneren
-- nadat directe schrijfrechten op opdrachten worden ingetrokken.
ALTER FUNCTION koppel_herbewerking() SECURITY DEFINER;
CREATE FUNCTION rework_history_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Herbewerkingshistorie blijft bewaard'; END IF;
 IF OLD.status<>'open' OR NEW.status NOT IN ('gestart','ingetrokken')
 OR (NEW.id,NEW.batch_id,NEW.lot_id,NEW.processtap_id,NEW.reden,NEW.aangemaakt_door,NEW.aangemaakt_op)
 IS DISTINCT FROM (OLD.id,OLD.batch_id,OLD.lot_id,OLD.processtap_id,OLD.reden,OLD.aangemaakt_door,OLD.aangemaakt_op) THEN
   RAISE EXCEPTION 'Herbewerkingsopdracht is onveranderlijk';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER rework_history_guard BEFORE UPDATE OR DELETE ON herbewerking
 FOR EACH ROW EXECUTE FUNCTION rework_history_guard();
REVOKE ALL ON FUNCTION maak_herbewerking(text,text,text,uuid,uuid),trek_herbewerking_in(uuid,text,uuid),
 koppel_herbewerking(),rework_history_guard(),rework_order_permission(uuid,uuid,uuid),
 rework_order_confirmed(uuid,bigint,text,text,text,uuid,text),rework_cancel_confirmed(uuid,bigint,uuid,text,text) FROM PUBLIC;

-- Migratie 0065: actuele uitvoeringsbevoegdheid bij consumptie van een legacy-herbewerkingsopdracht.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION koppel_herbewerking() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_id uuid; v_actor uuid; v_product uuid;
BEGIN
    IF NOT NEW.herbewerking_start THEN RETURN NULL; END IF;
    SELECT h.id INTO v_id FROM herbewerking h
      WHERE h.status='open' AND h.processtap_id=NEW.processtap_id
        AND h.batch_id IS NOT DISTINCT FROM NEW.batch_id
        AND h.lot_id IS NOT DISTINCT FROM NEW.lot_id
        AND h.aangemaakt_door IS NOT NULL
        AND btrim(h.reden)=btrim(NEW.reden)
      FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vooraf geregistreerde herbewerkingsopdracht vereist';
    END IF;

    -- De gekoppelde medewerker moet actief en persoonlijk zijn. Het
    -- autorisatiefundament controleert ook geldigheid en kwalificaties.
    SELECT g.id INTO v_actor FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id
      WHERE o.id=NEW.operator_id AND o.actief AND g.actief
        AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen
      FOR SHARE OF o,g;
    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist voor herbewerking';
    END IF;
    IF NEW.batch_id IS NOT NULL THEN
        SELECT product_id INTO v_product FROM batch WHERE id=NEW.batch_id;
    ELSE
        v_product:=lot_product(NEW.lot_id);
    END IF;
    IF NOT authorization_permits(v_actor,'execution.rework',NULL,v_product,NULL)
       OR (NEW.lot_id IS NOT NULL AND EXISTS (
           SELECT 1 FROM batch b WHERE b.lot_id=NEW.lot_id
             AND NOT authorization_permits(v_actor,'execution.rework',NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele uitvoeringsbevoegdheid voor herbewerking';
    END IF;
    UPDATE herbewerking SET status='gestart',stapregistratie_id=NEW.id WHERE id=v_id;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION koppel_herbewerking() FROM PUBLIC;

-- Migratie 0066: database-uitgegeven persoonlijk sessiebewijs.
SET search_path = fabriek, public;

CREATE TABLE execution_session (
    proof_hash bytea PRIMARY KEY CHECK (octet_length(proof_hash)=32),
    user_id uuid NOT NULL REFERENCES gebruiker(id),
    session_version bigint NOT NULL,
    issued_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    CHECK (expires_at > issued_at AND expires_at <= issued_at + interval '12 hours')
);
CREATE INDEX execution_session_expiry ON execution_session(expires_at);
REVOKE ALL ON execution_session FROM PUBLIC;

-- Alleen na succesvolle wachtwoordauthenticatie; geen functie die een
-- sessiebewijs uitgeeft op basis van een los opgegeven gebruikers-ID.
CREATE FUNCTION execution_session_login(p_name text,p_password text,p_pc text)
RETURNS TABLE(id uuid,rol text,gebruikersnaam text,wacht_seconden int,session_version bigint,ww boolean,session_proof text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_proof text; v_now timestamptz:=clock_timestamp();
BEGIN
    SELECT * INTO v FROM login_with_session(p_name,p_password,p_pc);
    IF v.id IS NOT NULL AND NOT coalesce(v.ww,true) THEN
        PERFORM 1 FROM gebruiker g WHERE g.id=v.id AND g.session_version=v.session_version
            AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' FOR SHARE;
        IF FOUND THEN
            v_proof:=encode(public.gen_random_bytes(32),'hex');
            INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at)
            VALUES(public.digest(v_proof,'sha256'),v.id,v.session_version,v_now,v_now+interval '12 hours');
        END IF;
    END IF;
    RETURN QUERY SELECT v.id,v.rol,v.gebruikersnaam,v.wacht_seconden,v.session_version,v.ww,v_proof;
END $$;

-- Een bewijs is een bearer credential. Geen gebruikers-ID vertrouwen uit
-- GUC, HTTP-header of functieargument zonder dit bewijs te valideren.
CREATE FUNCTION execution_session_actor(p_proof text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    IF p_proof IS NULL OR length(p_proof)<>64 OR p_proof !~ '^[0-9a-f]{64}$' THEN RETURN NULL; END IF;
    SELECT g.id INTO v_actor FROM execution_session s JOIN gebruiker g ON g.id=s.user_id
       WHERE s.proof_hash=public.digest(p_proof,'sha256')
         AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp()
         AND s.session_version=g.session_version AND g.actief AND NOT g.gedeeld
         AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm'
       FOR SHARE OF g;
    RETURN v_actor;
END $$;

-- Alleen de eigenaar ruimt verlopen bewijzen op. Geen productiehistorie.
CREATE FUNCTION execution_session_cleanup() RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_count bigint;
BEGIN
    DELETE FROM execution_session WHERE expires_at<=clock_timestamp();
    GET DIAGNOSTICS v_count=ROW_COUNT;
    RETURN v_count;
END $$;
REVOKE ALL ON FUNCTION execution_session_login(text,text,text),execution_session_actor(text),execution_session_cleanup() FROM PUBLIC;

-- Migratie 0067: nieuw uitvoeringsbewijs bij bevestigde wachtwoordwijziging.
SET search_path = fabriek, public;
CREATE FUNCTION execution_session_change_password(p_user uuid,p_version bigint,p_current text,p_new text)
RETURNS TABLE(status text,session_version bigint,session_proof text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_proof text; v_now timestamptz;
BEGIN
    SELECT * INTO v FROM change_password_session(p_user,p_version,p_current,p_new);
    IF v.status='changed' THEN
        PERFORM 1 FROM gebruiker g WHERE g.id=p_user AND g.session_version=v.session_version
            AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' FOR SHARE;
        IF FOUND THEN
            v_now:=clock_timestamp();
            v_proof:=encode(public.gen_random_bytes(32),'hex');
            INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at)
            VALUES(public.digest(v_proof,'sha256'),p_user,v.session_version,v_now,v_now+interval '12 hours');
        END IF;
    END IF;
    RETURN QUERY SELECT v.status,v.session_version,v_proof;
END $$;
REVOKE ALL ON FUNCTION execution_session_change_password(uuid,bigint,text,text) FROM PUBLIC;

-- Migratie 0068: transactionele identiteitsbinding voor productie-invoer.
SET search_path = fabriek, public;

-- Een GUC bevat alleen het bewijs, nooit een vertrouwde actor-ID. Iedere
-- beschermde operatie valideert opnieuw het bewijs en de actuele koppeling.
CREATE FUNCTION execution_transaction_actor()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    v_actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Geldig persoonlijk uitvoeringsbewijs vereist' USING ERRCODE='42501';
    END IF;
    RETURN v_actor;
END $$;

CREATE FUNCTION execution_bind_transaction(p_proof text,p_expected uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    v_actor:=execution_session_actor(p_proof);
    IF v_actor IS NULL OR v_actor IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Persoonlijke uitvoeringssessie ongeldig' USING ERRCODE='42501';
    END IF;
    PERFORM set_config('fabriek.execution_proof',p_proof,true);
    RETURN v_actor;
END $$;

-- Gebruik SESSION_USER niet als uitzondering: SET ROLE door een eigenaar
-- moet in regressietests dezelfde beperkingen ondervinden als de app.
-- De invoker-trigger ziet de effectieve rol vóór een SECURITY DEFINER call.
CREATE FUNCTION execution_registration_identity_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_operator uuid;
BEGIN
    IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
    v_actor:=execution_transaction_actor();
    IF TG_OP='INSERT' THEN
        v_operator:=NEW.operator_id;
    ELSE
        IF NEW.operator_id IS DISTINCT FROM OLD.operator_id THEN
            RAISE EXCEPTION 'Oorspronkelijke operator mag niet wijzigen' USING ERRCODE='42501';
        END IF;
        IF NEW.afgerond_door IS DISTINCT FROM OLD.afgerond_door THEN
            v_operator:=NEW.afgerond_door;
        END IF;
    END IF;
    IF (TG_OP='INSERT' OR v_operator IS NOT NULL) AND NOT EXISTS (
        SELECT 1 FROM operator o WHERE o.id=v_operator AND o.gebruiker_id=v_actor AND o.actief
    ) THEN
        RAISE EXCEPTION 'Operator komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_00_identity BEFORE INSERT OR UPDATE ON stapregistratie
 FOR EACH ROW EXECUTE FUNCTION execution_registration_identity_guard();

REVOKE ALL ON FUNCTION execution_transaction_actor(),execution_bind_transaction(text,uuid),execution_registration_identity_guard() FROM PUBLIC;

-- Migratie 0069: identiteitsbinding bij metingen en grondstofverbruik.
SET search_path = fabriek, public;

CREATE FUNCTION execution_measurement_identity_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE; v_permission text; v_quality boolean; v_correction boolean;
BEGIN
    IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
    v_actor:=execution_transaction_actor();
    SELECT * INTO v_reg FROM stapregistratie WHERE id=NEW.stapregistratie_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stapregistratie'; END IF;
    IF TG_TABLE_NAME='waarde' THEN
        SELECT gemeten_door='kwaliteit' INTO v_quality FROM veld WHERE id=NEW.veld_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend meetveld'; END IF;
        v_correction:=NEW.vervangt_waarde_id IS NOT NULL;
    ELSE
        v_quality:=false;
        v_correction:=NEW.vervangt_id IS NOT NULL;
    END IF;
    IF v_correction THEN
        IF NEW.gecorrigeerd_door IS DISTINCT FROM v_actor THEN
            RAISE EXCEPTION 'Correctie komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        -- Kwaliteitsconflicten krijgen een afzonderlijk gecontroleerd pad;
        -- geen impliciet correctierecht op kwaliteitsmetingen.
        IF v_quality THEN
            RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
        END IF;
        v_permission:='execution.correct';
    ELSE
        IF NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.gebruiker_id=v_actor AND o.actief) THEN
            RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        v_permission:=CASE WHEN v_quality THEN 'inspection.record' ELSE 'execution.record' END;
    END IF;
    IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
       OR (v_reg.lot_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
           AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele meet- of correctiebevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER waarde_00_identity BEFORE INSERT ON waarde
 FOR EACH ROW EXECUTE FUNCTION execution_measurement_identity_guard();
CREATE TRIGGER grondstof_gebruik_00_identity BEFORE INSERT ON grondstof_gebruik
 FOR EACH ROW EXECUTE FUNCTION execution_measurement_identity_guard();
REVOKE ALL ON FUNCTION execution_measurement_identity_guard() FROM PUBLIC;

-- Migratie 0070: persoonlijk gebonden conflictregistratie en gecontroleerd besluit.
SET search_path = fabriek, public;

CREATE FUNCTION execution_conflict_insert_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE; v_permission text;
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 v_actor:=execution_transaction_actor();
 IF NEW.status<>'open' OR NEW.opgelost_door IS NOT NULL OR NEW.opgelost_op IS NOT NULL OR NEW.reden IS NOT NULL
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.ingevoerd_door AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Ongeldige persoonlijke conflictinvoer' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=NEW.stapregistratie_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stapregistratie'; END IF;
 IF NEW.veld_id IS NOT NULL THEN
   SELECT CASE WHEN gemeten_door='kwaliteit' THEN 'inspection.record' ELSE 'execution.record' END INTO v_permission
     FROM veld WHERE id=NEW.veld_id AND processtap_id=v_reg.processtap_id;
   IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM waarde WHERE id=NEW.bestaand_waarde_id AND stapregistratie_id=v_reg.id AND veld_id=NEW.veld_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijke meetinvoer';
   END IF;
 ELSE
   v_permission:='execution.record';
   IF NOT EXISTS (SELECT 1 FROM grondstof_gebruik WHERE id=NEW.bestaand_gebruik_id AND stapregistratie_id=v_reg.id AND grondstof_id=NEW.grondstof_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijk grondstofverbruik';
   END IF;
 END IF;
 IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
 OR (v_reg.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
      AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
    RAISE EXCEPTION 'Geen actuele conflictinvoerbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER invoerconflict_00_identity BEFORE INSERT ON invoerconflict
 FOR EACH ROW EXECUTE FUNCTION execution_conflict_insert_guard();

-- Een gecontroleerd besluit is geen vrijgave. Bewaar de oorspronkelijke
-- conflictgegevens en pas nooit een inmiddels vervangen waarde stilzwijgend aan.
CREATE FUNCTION execution_resolve_conflict(p_conflict uuid,p_choice text,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_c invoerconflict%ROWTYPE; v_reg stapregistratie%ROWTYPE; v_permission text;
BEGIN
 v_actor:=execution_transaction_actor();
 IF p_choice IS NULL OR p_choice NOT IN ('bestaand','nieuw') OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Keuze en motivatie vereist';
 END IF;
 SELECT * INTO v_c FROM invoerconflict WHERE id=p_conflict FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend conflict'; END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=v_c.stapregistratie_id FOR UPDATE;
 v_permission:=CASE WHEN EXISTS (SELECT 1 FROM veld WHERE id=v_c.veld_id AND gemeten_door='kwaliteit')
                    THEN 'inspection.decide' ELSE 'execution.correct' END;
 IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
 OR (v_reg.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
      AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
    RAISE EXCEPTION 'Geen actuele conflictbeslisbevoegdheid' USING ERRCODE='42501';
 END IF;
 IF v_c.status<>'open' THEN
    IF v_c.status=p_choice AND v_c.opgelost_door=v_actor AND v_c.reden=btrim(p_reason) THEN RETURN; END IF;
    RAISE EXCEPTION 'Conflict is al opgelost';
 END IF;
 IF v_c.veld_id IS NOT NULL THEN
   PERFORM 1 FROM waarde WHERE id=v_c.bestaand_waarde_id FOR UPDATE;
   IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=v_c.bestaand_waarde_id) THEN
     RAISE EXCEPTION 'Oorspronkelijke waarde is intussen gewijzigd; herbeoordeling vereist';
   END IF;
 ELSE
   PERFORM 1 FROM grondstof_gebruik WHERE id=v_c.bestaand_gebruik_id FOR UPDATE;
   IF NOT EXISTS (SELECT 1 FROM grondstof_gebruik_actueel WHERE id=v_c.bestaand_gebruik_id) THEN
     RAISE EXCEPTION 'Oorspronkelijke grondstofregel is intussen gewijzigd; herbeoordeling vereist';
   END IF;
 END IF;
 PERFORM los_invoerconflict_op(p_conflict,p_choice,v_actor,btrim(p_reason));
END $$;
REVOKE ALL ON FUNCTION execution_conflict_insert_guard(),execution_resolve_conflict(uuid,text,text),los_invoerconflict_op(uuid,text,uuid,text) FROM PUBLIC;

-- Migratie 0071: gecontroleerde tijdelijke papieren nalevering.
SET search_path = fabriek, public;

CREATE FUNCTION execution_paper_entry(p_stapcode text,p_nummer text,p_batches text[],p_pc uuid,p_operator uuid,
 p_begin timestamptz,p_eind timestamptz,p_reden text,p_waarden jsonb,p_grondstoffen jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_stap processtap%ROWTYPE; v_batch batch%ROWTYPE; v_lot uuid;
 v_products uuid[]; v_product uuid; v_id uuid; v_old_actor text;
BEGIN
 v_actor:=execution_transaction_actor();
 IF length(btrim(coalesce(p_reden,''))) NOT BETWEEN 1 AND 500 THEN
   RAISE EXCEPTION 'Motivatie voor papieren nalevering vereist';
 END IF;
 SELECT * INTO v_stap FROM processtap WHERE code=p_stapcode AND actief;
 IF NOT FOUND OR v_stap.soort='keuring' THEN RAISE EXCEPTION 'Papieren nalevering alleen voor productiestappen'; END IF;
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator) OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Oorspronkelijke operator en actief werkstation vereist';
 END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
   JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode' WHERE f.gemeten_door='kwaliteit') THEN
   RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
 END IF;
 IF v_stap.is_lot_stap THEN
   PERFORM 1 FROM batch WHERE batchnummer=ANY(p_batches) ORDER BY id FOR UPDATE;
   SELECT array_agg(product_id) INTO v_products FROM batch WHERE batchnummer=ANY(p_batches);
   IF coalesce(cardinality(v_products),0)=0 OR cardinality(v_products)<>cardinality(p_batches) THEN
      RAISE EXCEPTION 'Alle oorspronkelijke batches moeten bestaan';
   END IF;
 ELSIF v_stap.niveau='batch' THEN
   SELECT * INTO v_batch FROM batch WHERE batchnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   v_products:=ARRAY[v_batch.product_id];
 ELSE
   SELECT id INTO v_lot FROM lot WHERE lotnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lot'; END IF;
   PERFORM 1 FROM batch WHERE lot_id=v_lot ORDER BY id FOR SHARE;
   SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
   IF coalesce(cardinality(v_products),0)=0 THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
 END IF;
 FOREACH v_product IN ARRAY v_products LOOP
   IF NOT authorization_permits(v_actor,'execution.correct',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.start',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.record',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.complete',NULL,v_product,NULL)
      OR (v_stap.is_lot_stap AND NOT authorization_permits(v_actor,'execution.lot.create',NULL,v_product,NULL)) THEN
     RAISE EXCEPTION 'Geen actuele bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
   END IF;
 END LOOP;
 -- Alleen de digitale transcribent is persoonlijk geauthenticeerd.
 -- De oorspronkelijke operator is een verklaring afkomstig van papier.
 v_old_actor:=current_setting('fabriek.gebruiker',true);
 PERFORM set_config('fabriek.gebruiker',(SELECT gebruikersnaam FROM gebruiker WHERE id=v_actor),true);
 v_id:=lever_stap_na(p_stapcode,p_nummer,p_batches,p_pc,p_operator,p_begin,p_eind,btrim(p_reden),v_actor,p_waarden,p_grondstoffen);
 IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=v_id AND herbewerking_start) THEN
   RAISE EXCEPTION 'Herbewerking niet via gewone papieren nalevering';
 END IF;
 PERFORM set_config('fabriek.gebruiker',coalesce(v_old_actor,''),true);
 RETURN v_id;
END $$;

-- De gewone applicatierol mag geen papieren herkomst achteraf fabriceren.
CREATE FUNCTION execution_paper_metadata_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND pg_has_role(current_user,'mes_app','MEMBER') THEN
   IF TG_OP='INSERT' THEN
     IF NEW.nageleverd_door IS NOT NULL OR NEW.nageleverd_reden IS NOT NULL OR NEW.nageleverd_op IS NOT NULL THEN
       RAISE EXCEPTION 'Papieren herkomst uitsluitend via gecontroleerde nalevering' USING ERRCODE='42501';
     END IF;
   ELSIF (NEW.nageleverd_door,NEW.nageleverd_reden,NEW.nageleverd_op)
        IS DISTINCT FROM (OLD.nageleverd_door,OLD.nageleverd_reden,OLD.nageleverd_op) THEN
     RAISE EXCEPTION 'Papieren herkomst mag niet achteraf wijzigen' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER stapregistratie_01_paper BEFORE INSERT OR UPDATE ON stapregistratie
 FOR EACH ROW EXECUTE FUNCTION execution_paper_metadata_guard();
REVOKE ALL ON FUNCTION execution_paper_entry(text,text,text[],uuid,uuid,timestamptz,timestamptz,text,jsonb,jsonb),
 execution_paper_metadata_guard(),lever_stap_na(text,text,text[],uuid,uuid,timestamptz,timestamptz,text,uuid,jsonb,jsonb) FROM PUBLIC;

-- Migratie 0072: begrens rechtstreekse statuswijzigingen.
SET search_path = fabriek, public;

-- Alleen gecontroleerde triggers/functies mogen de productie- of
-- kwaliteitsstatus veranderen. Planning krijgt een afzonderlijke overgang.
CREATE FUNCTION execution_object_status_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 IF TG_TABLE_NAME='batch' THEN
   IF (NEW.status,NEW.lot_id,NEW.gestart_op,NEW.vervallen_reden)
      IS DISTINCT FROM (OLD.status,OLD.lot_id,OLD.gestart_op,OLD.vervallen_reden) THEN
      RAISE EXCEPTION 'Batchstatus uitsluitend via gecontroleerde overgang' USING ERRCODE='42501';
   END IF;
 ELSE
   IF NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Lotstatus uitsluitend via gecontroleerde overgang' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER batch_00_status_guard BEFORE UPDATE ON batch
 FOR EACH ROW EXECUTE FUNCTION execution_object_status_guard();
CREATE TRIGGER lot_00_status_guard BEFORE UPDATE ON lot
 FOR EACH ROW EXECUTE FUNCTION execution_object_status_guard();

-- Deze triggers worden uitsluitend geactiveerd door registratie of besluit.
-- De bijbehorende registratieguard moet vóór de statusovergang uitvoeren.
ALTER FUNCTION start_geplande_batch() SECURITY DEFINER;
ALTER FUNCTION start_geplande_batch() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION werk_lotstatus_bij() SECURITY DEFINER;
ALTER FUNCTION werk_lotstatus_bij() SET search_path=pg_catalog,fabriek,pg_temp;

CREATE FUNCTION execution_batch_hold(p_batch uuid,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 SELECT * INTO v_batch FROM batch WHERE id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
 IF length(btrim(coalesce(p_reason,'')))=0 THEN RAISE EXCEPTION 'Motivatie vereist'; END IF;
 IF NOT (authorization_permits(v_actor,'execution.hold',NULL,v_batch.product_id,NULL)
         OR authorization_permits(v_actor,'inspection.hold',NULL,v_batch.product_id,NULL)) THEN
    RAISE EXCEPTION 'Geen actuele blokkadebevoegdheid' USING ERRCODE='42501';
 END IF;
 INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door)
 VALUES(p_batch,'in_beoordeling',btrim(p_reason),v_actor);
END $$;

CREATE FUNCTION execution_cancel_planned_batch(p_number text,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 SELECT * INTO v_batch FROM batch WHERE batchnummer=p_number FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF NOT authorization_permits(v_actor,'planning.manage',NULL,v_batch.product_id,NULL) THEN
   RAISE EXCEPTION 'Geen actuele planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 IF v_batch.status<>'gepland' OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
   RAISE EXCEPTION 'Alleen geplande batch met motivatie kan vervallen';
 END IF;
 UPDATE batch SET status='vervallen',vervallen_reden=btrim(p_reason) WHERE id=v_batch.id;
 RETURN v_batch.id;
END $$;

-- Lotsamenstelling via bestaande bedrijfsregels, maar alleen met een bewezen
-- persoonlijke actor en actuele bevoegdheid voor alle opgegeven batchleden.
CREATE FUNCTION execution_create_lot(p_number text,p_batches uuid[],p_pc uuid,p_operator uuid,
 p_lot_id uuid,p_registration_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE; v_count int:=0;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 FOR v_batch IN SELECT * FROM batch WHERE id=ANY(p_batches) ORDER BY id FOR UPDATE LOOP
   v_count:=v_count+1;
   IF NOT authorization_permits(v_actor,'execution.lot.create',NULL,v_batch.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele lotsamenstellingsbevoegdheid' USING ERRCODE='42501';
   END IF;
 END LOOP;
 IF v_count=0 OR v_count<>cardinality(p_batches) THEN RAISE EXCEPTION 'Ongeldige batchleden'; END IF;
 RETURN maak_lot(p_number,p_batches,p_pc,p_operator,p_lot_id,p_registration_id,p_reason);
END $$;
REVOKE ALL ON FUNCTION execution_object_status_guard(),start_geplande_batch(),werk_lotstatus_bij(),
 execution_batch_hold(uuid,text),execution_cancel_planned_batch(text,text),execution_create_lot(text,uuid[],uuid,uuid,uuid,uuid,text),
 maak_lot(text,uuid[],uuid,uuid,uuid,uuid,text) FROM PUBLIC;

-- Migratie 0073: gecontroleerde tijdelijke batchcreatie (D98).
SET search_path = fabriek, public;

-- Tijdelijke PoC-route zonder productieopdracht of productspecificatie.
-- Geen extra planningsfunctionaliteit; vervalt bij de Job Order-integratie.
CREATE FUNCTION execution_create_legacy_batch(p_id uuid,p_number text,p_operator uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_id uuid; v_existing batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'execution.batch.create',NULL,NULL,NULL)
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Geen bevoegdheid voor tijdelijke batchcreatie' USING ERRCODE='42501';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
 IF p_id IS NOT NULL THEN
   SELECT * INTO v_existing FROM batch WHERE id=p_id FOR UPDATE;
   IF FOUND THEN
     IF v_existing.batchnummer IS DISTINCT FROM p_number OR v_existing.bron<>'operator'
        OR v_existing.aangemaakt_door IS DISTINCT FROM p_operator THEN
        RAISE EXCEPTION 'Dit id hoort bij een andere batch';
     END IF;
     RETURN v_existing.id;
   END IF;
 END IF;
 INSERT INTO batch(id,batchnummer,bron,aangemaakt_door)
 VALUES(coalesce(p_id,gen_random_uuid()),p_number,'operator',p_operator) RETURNING id INTO v_id;
 RETURN v_id;
END $$;

CREATE FUNCTION execution_plan_legacy_batches(p_count int,p_day date,p_product uuid,p_note text)
RETURNS SETOF text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'planning.manage',NULL,p_product,NULL) THEN
   RAISE EXCEPTION 'Geen actuele planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN QUERY SELECT * FROM plan_batches(p_count,p_day,p_product,p_note,v_actor);
END $$;

-- Beperk directe wijziging van de herkomst en van planningscontext.
CREATE FUNCTION execution_batch_metadata_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 IF (NEW.id,NEW.batchnummer,NEW.bron,NEW.aangemaakt_op,NEW.aangemaakt_door,NEW.gepland_door)
 IS DISTINCT FROM (OLD.id,OLD.batchnummer,OLD.bron,OLD.aangemaakt_op,OLD.aangemaakt_door,OLD.gepland_door) THEN
   RAISE EXCEPTION 'Oorspronkelijke batchherkomst mag niet wijzigen' USING ERRCODE='42501';
 END IF;
 IF (NEW.geplande_dag,NEW.volgorde,NEW.product_id,NEW.opmerking)
 IS DISTINCT FROM (OLD.geplande_dag,OLD.volgorde,OLD.product_id,OLD.opmerking) THEN
   v_actor:=execution_transaction_actor();
   IF NOT authorization_permits(v_actor,'planning.manage',NULL,OLD.product_id,NULL)
      OR NOT authorization_permits(v_actor,'planning.manage',NULL,NEW.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele planningsbevoegdheid' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER batch_01_metadata BEFORE UPDATE ON batch
 FOR EACH ROW EXECUTE FUNCTION execution_batch_metadata_guard();

REVOKE ALL ON FUNCTION execution_create_legacy_batch(uuid,text,uuid),execution_plan_legacy_batches(int,date,uuid,text),
 execution_batch_metadata_guard(),plan_batches(int,date,uuid,text,uuid) FROM PUBLIC;

-- Migratie 0074: gecontroleerde processtart en afronding.
SET search_path = fabriek, public;

CREATE FUNCTION execution_step_permission(p_actor uuid,p_batch uuid,p_lot uuid,p_permission text,p_completion boolean)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_batch batch%ROWTYPE; v_status text; v_count int:=0;
BEGIN
 IF (p_batch IS NULL)=(p_lot IS NULL) THEN RAISE EXCEPTION 'Kies batch of lot'; END IF;
 IF p_batch IS NOT NULL THEN
   SELECT * INTO v_batch FROM batch WHERE id=p_batch FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   IF v_batch.status NOT IN ('gepland','in_productie') OR (p_completion AND v_batch.status<>'in_productie') THEN
     RAISE EXCEPTION 'Batchstatus blokkeert proceshandeling';
   END IF;
   IF NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
   END IF;
 ELSE
   SELECT status INTO v_status FROM lot WHERE id=p_lot FOR UPDATE;
   IF NOT FOUND OR v_status='geblokkeerd' OR (p_completion AND v_status<>'in_productie') THEN
     RAISE EXCEPTION 'Lotstatus blokkeert proceshandeling';
   END IF;
   FOR v_batch IN SELECT * FROM batch WHERE lot_id=p_lot ORDER BY id FOR SHARE LOOP
     v_count:=v_count+1;
     IF v_batch.status<>'in_lot' OR NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
       RAISE EXCEPTION 'Batchlid blokkeert proceshandeling of scope' USING ERRCODE='42501';
     END IF;
   END LOOP;
   IF v_count=0 THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
 END IF;
END $$;

CREATE FUNCTION execution_step_start(p_code text,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_stap processtap%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_stap FROM processtap WHERE code=p_code AND actief;
 IF NOT FOUND OR v_stap.is_lot_stap THEN RAISE EXCEPTION 'Onbekende stap of afzonderlijke lotsamenstelling vereist'; END IF;
 PERFORM execution_step_permission(v_actor,p_batch,p_lot,
    CASE WHEN v_stap.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
 RETURN start_stap(p_code,p_batch,p_lot,p_pc,p_operator,p_id);
END $$;

CREATE FUNCTION execution_step_complete(p_registration uuid,p_operator uuid,p_pc uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=p_registration FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende registratie'; END IF;
 PERFORM execution_step_permission(v_actor,v_reg.batch_id,v_reg.lot_id,'execution.complete',true);
 IF EXISTS (SELECT 1 FROM invoerconflict WHERE stapregistratie_id=p_registration AND status='open') THEN
   RAISE EXCEPTION 'Open invoerconflict blokkeert afronding';
 END IF;
 PERFORM rond_stap_af(p_registration,p_operator,p_pc);
END $$;

CREATE FUNCTION execution_step_rework(p_lot uuid,p_code text,p_reason text,p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 PERFORM execution_step_permission(v_actor,NULL,p_lot,'execution.rework',false);
 RETURN start_herbewerking(p_lot,p_code,p_reason,p_pc,p_operator,p_id);
END $$;

REVOKE ALL ON FUNCTION execution_step_permission(uuid,uuid,uuid,text,boolean),
 execution_step_start(text,uuid,uuid,uuid,uuid,uuid),execution_step_complete(uuid,uuid,uuid),
 execution_step_rework(uuid,text,text,uuid,uuid,uuid),start_stap(text,uuid,uuid,uuid,uuid,uuid),
 rond_stap_af(uuid,uuid,uuid),start_herbewerking(uuid,text,text,uuid,uuid,uuid) FROM PUBLIC;

-- Migratie 0075: behoud expliciete zoekpaden en beperk oude authenticatie-ingangen.
SET search_path = fabriek, public;

-- Ook functies die door een SECURITY DEFINER worden aangeroepen mogen
-- geen impliciet voorrang gevend pg_temp-zoekpad hebben.
DO $$
DECLARE f record;
BEGIN
 FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p
 JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='fabriek' AND p.prokind='f'
 AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,ARRAY[]::text[])) c
                 WHERE c LIKE 'search_path=%' AND c LIKE '%pg_temp')
 LOOP
   EXECUTE format('ALTER FUNCTION %s SET search_path=pg_catalog,fabriek,public,pg_temp',f.sig);
 END LOOP;
END $$;

REVOKE EXECUTE ON FUNCTION inloggen(text,text,text),change_password_confirmed(uuid,text,text) FROM PUBLIC;

-- Migratie 0076: expliciete functie-interface.
SET search_path = fabriek, public;

-- Geen impliciete PUBLIC-uitvoering voor de functies in deze installatie.
-- De rechteninstallatie kent de expliciete applicatie-interface daarna toe.
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA fabriek FROM PUBLIC;

-- Migratie 0078: expliciete leesinterface, ook oude kolomgrants intrekken.
SET search_path = fabriek, public;
REVOKE SELECT ON ALL TABLES IN SCHEMA fabriek FROM PUBLIC;

-- Migratie 0077: expliciete schrijfrechten voor de tijdelijke applicatie-interface.
SET search_path = fabriek, public;
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON ALL TABLES IN SCHEMA fabriek FROM PUBLIC;
-- Bestaande directe app-grants worden bij db/rechten.sql vervangen door
-- een expliciete lijst. Leesrechten worden in een afzonderlijke stap beperkt.

-- Migratie 0079: alleen de configuratietrigger en gecontroleerde eigenaarpaden schrijven het logboek.
SET search_path = fabriek, public;
ALTER FUNCTION log_config() SECURITY DEFINER;
ALTER FUNCTION log_config() SET search_path = pg_catalog,fabriek,pg_temp;
REVOKE ALL ON FUNCTION log_config() FROM PUBLIC;
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON fabriek.config_log FROM PUBLIC;

-- Migratie 0080: auditidentiteit uit gevalideerde persoonlijke sessie, nooit een vrije naam.
SET search_path = fabriek, public;
CREATE OR REPLACE FUNCTION log_config() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v_oud   jsonb;
    v_nieuw jsonb;
    v_actor uuid;
    v_label text;
BEGIN
    IF TG_OP = 'DELETE' AND TG_TABLE_NAME NOT IN ('pc_stap', 'product_stap', 'veld_product', 'capaciteit_stap', 'specificatie', 'specificatie_regel') THEN
        RAISE EXCEPTION 'Configuratie wordt niet verwijderd; zet % op inactief', TG_TABLE_NAME;
    END IF;
    IF TG_OP <> 'INSERT' THEN v_oud := to_jsonb(OLD) - 'wachtwoord_hash'; END IF;
    IF TG_OP <> 'DELETE' THEN v_nieuw := to_jsonb(NEW) - 'wachtwoord_hash'; END IF;
    IF TG_TABLE_NAME = 'gebruiker' AND TG_OP = 'UPDATE' THEN
        IF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash THEN
            v_nieuw := v_nieuw || '{"wachtwoord": "gewijzigd"}';
        END IF;
    END IF;
    v_actor := execution_session_actor(current_setting('fabriek.execution_proof', true));
    IF v_actor IS NOT NULL THEN
        SELECT gebruikersnaam INTO v_label FROM gebruiker WHERE id=v_actor;
    ELSE
        -- Een vrije GUC is geen bewijs. Ook eigenaar- en herstelpaden
        -- zonder persoonlijk bewijs krijgen geen verzonnen persoonsidentiteit.
        v_label := '[niet persoonlijk bewezen]';
    END IF;
    INSERT INTO config_log (tabel, record_id, actie, oud, nieuw, gewijzigd_door)
    VALUES (TG_TABLE_NAME,
            coalesce((coalesce(v_nieuw, v_oud) ->> 'id')::uuid, (coalesce(v_nieuw, v_oud) ->> 'pc_id')::uuid,
                     (coalesce(v_nieuw, v_oud) ->> 'product_id')::uuid),
            TG_OP, v_oud, v_nieuw,
            v_label);
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION log_config() FROM PUBLIC;

-- Migratie 0081: stabiele identiteit en expliciete bewijsstatus, geen historische reconstructie.
SET search_path = fabriek, public;
ALTER TABLE config_log ADD COLUMN actor_user_id uuid REFERENCES gebruiker(id);
ALTER TABLE config_log ADD COLUMN actor_origin text NOT NULL DEFAULT 'historical';
ALTER TABLE config_log ALTER COLUMN actor_origin SET DEFAULT 'unverified';
ALTER TABLE config_log ADD CONSTRAINT config_log_actor_origin_check CHECK (
 (actor_origin = 'personal' AND actor_user_id IS NOT NULL)
 OR (actor_origin IN ('historical','unverified') AND actor_user_id IS NULL)
);
CREATE OR REPLACE FUNCTION log_config() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    v_oud   jsonb;
    v_nieuw jsonb;
    v_actor uuid;
    v_label text;
BEGIN
    IF TG_OP = 'DELETE' AND TG_TABLE_NAME NOT IN ('pc_stap', 'product_stap', 'veld_product', 'capaciteit_stap', 'specificatie', 'specificatie_regel') THEN
        RAISE EXCEPTION 'Configuratie wordt niet verwijderd; zet % op inactief', TG_TABLE_NAME;
    END IF;
    IF TG_OP <> 'INSERT' THEN v_oud := to_jsonb(OLD) - 'wachtwoord_hash'; END IF;
    IF TG_OP <> 'DELETE' THEN v_nieuw := to_jsonb(NEW) - 'wachtwoord_hash'; END IF;
    IF TG_TABLE_NAME = 'gebruiker' AND TG_OP = 'UPDATE' THEN
        IF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash THEN
            v_nieuw := v_nieuw || '{"wachtwoord": "gewijzigd"}';
        END IF;
    END IF;
    v_actor := execution_session_actor(current_setting('fabriek.execution_proof', true));
    IF v_actor IS NOT NULL THEN
        SELECT gebruikersnaam INTO v_label FROM gebruiker WHERE id=v_actor;
    ELSE
        -- Een vrije GUC is geen bewijs. Ook eigenaar- en herstelpaden
        -- zonder persoonlijk bewijs krijgen geen verzonnen persoonsidentiteit.
        v_label := '[niet persoonlijk bewezen]';
    END IF;
    INSERT INTO config_log (tabel, record_id, actie, oud, nieuw, gewijzigd_door, actor_user_id, actor_origin)
    VALUES (TG_TABLE_NAME,
            coalesce((coalesce(v_nieuw, v_oud) ->> 'id')::uuid, (coalesce(v_nieuw, v_oud) ->> 'pc_id')::uuid,
                     (coalesce(v_nieuw, v_oud) ->> 'product_id')::uuid),
            TG_OP, v_oud, v_nieuw,
            v_label, v_actor, CASE WHEN v_actor IS NULL THEN 'unverified' ELSE 'personal' END);
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION log_config() FROM PUBLIC;

-- D101: meldingen uit bestaande bedrijfsgebeurtenissen, geen oude accountrol.
SET search_path = fabriek, public;

-- Tijdelijke globale routering: historische ontvangerscategorieën zijn
-- berichtmetadata, nooit de rol van het ingelogde account. Hal is geen area.
CREATE FUNCTION notification_recipient(p_user uuid,p_roles text[])
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT authorization_permits(p_user,'analysis.execution.read',NULL,NULL,NULL)
 OR ('ploegleider'=ANY(p_roles) AND authorization_permits(p_user,'execution.correct',NULL,NULL,NULL))
 OR ('kwaliteit'=ANY(p_roles) AND authorization_permits(p_user,'inspection.decide',NULL,NULL,NULL))
 OR ('planner'=ANY(p_roles) AND authorization_permits(p_user,'planning.manage',NULL,NULL,NULL))
 OR ('productiemanager'=ANY(p_roles) AND authorization_permits(p_user,'operations.rework.order',NULL,NULL,NULL))
$$;

CREATE FUNCTION notification_read_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN RETURN NEW; END IF;
 actor:=execution_transaction_actor();
 IF NEW.gebruiker_id IS DISTINCT FROM actor OR NOT EXISTS (
    SELECT 1 FROM melding m WHERE m.id=NEW.melding_id
      AND m.aangemaakt_op>now()-interval '30 days' AND notification_recipient(actor,m.voor_rollen)
 ) THEN RAISE EXCEPTION 'Geen persoonlijke MES-meldingsbevoegdheid' USING ERRCODE='42501'; END IF;
 NEW.gelezen_op:=clock_timestamp();
 RETURN NEW;
END $$;
CREATE TRIGGER melding_gelezen_identity BEFORE INSERT ON melding_gelezen
 FOR EACH ROW EXECUTE FUNCTION notification_read_guard();

-- Alleen de vaste bestaande event-triggers mogen systeemmeldingen schrijven.
ALTER FUNCTION meld_waarde() SECURITY DEFINER;
ALTER FUNCTION meld_besluit() SECURITY DEFINER;
ALTER FUNCTION meld_lotvoorstel() SECURITY DEFINER;
ALTER FUNCTION meld_stilstand() SECURITY DEFINER;
ALTER FUNCTION meld_herbewerking() SECURITY DEFINER;
ALTER FUNCTION meld_keuring() SECURITY DEFINER;
ALTER FUNCTION meld_invoerconflict() SECURITY DEFINER;
ALTER FUNCTION meld_waarde() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_besluit() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_lotvoorstel() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_stilstand() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_herbewerking() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_keuring() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION meld_invoerconflict() SET search_path=pg_catalog,fabriek,pg_temp;
REVOKE ALL ON FUNCTION notification_recipient(uuid,text[]),notification_read_guard(),
 meld_waarde(),meld_besluit(),meld_lotvoorstel(),meld_stilstand(),meld_herbewerking(),meld_keuring(),meld_invoerconflict() FROM PUBLIC;

-- Migratie 0083: configuratiewrites vereisen actuele persoonlijke MES-autorisatie (D100/D101).
SET search_path = fabriek, public;

-- Globale bevoegdheid conform de bestaande API-contracten. Geen scope
-- afleiden uit een clientwaarde. De eigenaar blijft voor gecontroleerd
-- onderhoud en bestaande SECURITY DEFINER-processen verantwoordelijk.
CREATE FUNCTION configuration_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
   v_actor:=execution_transaction_actor();
   IF NOT authorization_permits(v_actor,TG_ARGV[0],NULL,NULL,NULL) THEN
     RAISE EXCEPTION 'Geen actuele MES-configuratiebevoegdheid: %',TG_ARGV[0] USING ERRCODE='42501';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION configuration_write_guard() FROM PUBLIC;

-- Na bestaande identiteitstriggers; vóór log_config en overige wijzigingen.
CREATE TRIGGER processtap_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON processtap
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('process.parameter.manage');
CREATE TRIGGER veld_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON veld
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('process.parameter.manage');
CREATE TRIGGER veld_product_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON veld_product
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('process.parameter.manage');
CREATE TRIGGER product_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON product
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('engineering.product.manage');
CREATE TRIGGER product_stap_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON product_stap
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('engineering.product.manage');
CREATE TRIGGER grondstof_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON grondstof
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('material.definition.manage');
CREATE TRIGGER stap_grondstof_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON stap_grondstof
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('material.definition.manage');
CREATE TRIGGER pc_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON pc
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('workstation.manage');
CREATE TRIGGER pc_stap_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON pc_stap
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('workstation.manage');
CREATE TRIGGER gebruiker_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON gebruiker
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('account.manage');
CREATE TRIGGER operator_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON operator
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('personnel.manage');
CREATE TRIGGER ploeg_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON ploeg
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('shift.manage');
CREATE TRIGGER rooster_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON rooster
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('shift.manage');
CREATE TRIGGER rooster_ploeg_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON rooster_ploeg
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('shift.manage');
CREATE TRIGGER stilstand_oorzaak_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON stilstand_oorzaak
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('downtime.reason.manage');
CREATE TRIGGER capaciteit_stap_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON capaciteit_stap
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('planning.manage');
CREATE TRIGGER capaciteit_afwijking_0_mes_permission BEFORE INSERT OR UPDATE OR DELETE ON capaciteit_afwijking
 FOR EACH ROW EXECUTE FUNCTION configuration_write_guard('planning.manage');

-- Migratie 0084: persoonlijke operationele wijzigingen (D100/D101).
SET search_path = fabriek, public;

CREATE FUNCTION operations_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
   IF TG_OP='DELETE' THEN RETURN OLD; END IF;
   RETURN NEW;
 END IF;
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,TG_ARGV[0],NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-operationele bevoegdheid: %',TG_ARGV[0] USING ERRCODE='42501';
 END IF;
 IF TG_TABLE_NAME='stilstand' THEN
   IF TG_OP='INSERT' THEN
     IF NEW.gemeld_door IS DISTINCT FROM actor OR NEW.eind_op IS NOT NULL OR NEW.beeindigd_door IS NOT NULL OR NEW.eind_notitie IS NOT NULL
       OR (NEW.operator_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.operator_id AND gebruiker_id=actor AND actief)) THEN
       RAISE EXCEPTION 'Ongeldige persoonlijke stilstandmelding' USING ERRCODE='42501';
     END IF;
   ELSIF TG_OP='UPDATE' THEN
     IF NEW.id IS DISTINCT FROM OLD.id OR NEW.eind_op IS NULL
       OR (NEW.beeindigd_door IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.beeindigd_door AND gebruiker_id=actor AND actief)) THEN
       RAISE EXCEPTION 'Ongeldige persoonlijke stilstandbeëindiging' USING ERRCODE='42501';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='overdracht' AND TG_OP='INSERT' THEN
   IF NEW.gebruiker_id IS DISTINCT FROM actor
     OR (NEW.operator_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.operator_id AND gebruiker_id=actor AND actief)) THEN
     RAISE EXCEPTION 'Ongeldige persoonlijke overdracht' USING ERRCODE='42501';
   END IF;
 ELSIF TG_TABLE_NAME='stapplanning' AND TG_OP='INSERT' THEN
   IF NEW.aangemaakt_door IS DISTINCT FROM actor THEN
     RAISE EXCEPTION 'Ongeldige persoonlijke stapplanning' USING ERRCODE='42501';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION operations_write_guard() FROM PUBLIC;
CREATE TRIGGER stilstand_0_mes_permission BEFORE INSERT OR UPDATE ON stilstand
 FOR EACH ROW EXECUTE FUNCTION operations_write_guard('downtime.record');
CREATE TRIGGER overdracht_0_mes_permission BEFORE INSERT ON overdracht
 FOR EACH ROW EXECUTE FUNCTION operations_write_guard('handover.record');
CREATE TRIGGER stapplanning_0_mes_permission BEFORE INSERT OR DELETE ON stapplanning
 FOR EACH ROW EXECUTE FUNCTION operations_write_guard('planning.manage');

-- Alleen de bestaande gecontroleerde opslagfunctie mag voorstelleden wijzigen.
-- Geen nieuw lotmodel: de bestaande PoC-regels blijven voorlopig gelden.
CREATE FUNCTION planning_save_legacy_proposal(p_id uuid,p_batches uuid[],p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'planning.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 -- Serialiseer tijdelijke voorstelwijzigingen en vergrendel bestaande voorstellen.
 PERFORM pg_advisory_xact_lock(84001);
 IF p_id IS NOT NULL THEN
   PERFORM 1 FROM lot_voorstel WHERE id=p_id FOR UPDATE;
 END IF;
 PERFORM 1 FROM batch WHERE id=ANY(p_batches) ORDER BY id FOR UPDATE;
 RETURN bewaar_lot_voorstel(p_id,p_batches,p_note,actor);
END $$;

CREATE FUNCTION planning_cancel_legacy_proposal(p_number int)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'planning.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 PERFORM pg_advisory_xact_lock(84001);
 UPDATE lot_voorstel SET status='vervallen',afgesloten_op=now()
 WHERE nummer=p_number AND status='open' RETURNING id INTO target;
 IF target IS NOT NULL THEN DELETE FROM stapplanning WHERE voorstel_id=target; END IF;
 RETURN target;
END $$;
REVOKE ALL ON FUNCTION planning_save_legacy_proposal(uuid,uuid[],text),planning_cancel_legacy_proposal(int) FROM PUBLIC;

-- Lotvorming gebruikt dezelfde transactievergrendeling als voorstelbeheer.
CREATE OR REPLACE FUNCTION execution_create_lot(p_number text,p_batches uuid[],p_pc uuid,p_operator uuid,
 p_lot_id uuid,p_registration_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE; v_count int:=0;
BEGIN
 v_actor:=execution_transaction_actor();
 PERFORM pg_advisory_xact_lock(84001);
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 FOR v_batch IN SELECT * FROM batch WHERE id=ANY(p_batches) ORDER BY id FOR UPDATE LOOP
   v_count:=v_count+1;
   IF NOT authorization_permits(v_actor,'execution.lot.create',NULL,v_batch.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele lotsamenstellingsbevoegdheid' USING ERRCODE='42501';
   END IF;
 END LOOP;
 IF v_count=0 OR v_count<>cardinality(p_batches) THEN RAISE EXCEPTION 'Ongeldige batchleden'; END IF;
 RETURN maak_lot(p_number,p_batches,p_pc,p_operator,p_lot_id,p_registration_id,p_reason);
END $$;

-- Dit schema staat gelijk aan alle migraties hieronder (bij een nieuwe migratie een regel toevoegen).
-- Migratie 0085: uitsluitend eerste, onafhankelijk bevestigde personeelskoppeling.
SET search_path = fabriek, public;

CREATE TABLE authorization_personnel_link (
    personnel_id uuid PRIMARY KEY REFERENCES operator(id),
    user_id uuid NOT NULL UNIQUE REFERENCES gebruiker(id),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    approved_by uuid NOT NULL REFERENCES gebruiker(id),
    reason text NOT NULL CHECK (btrim(reason)<>''),
    linked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (user_id<>requested_by AND user_id<>approved_by AND requested_by<>approved_by)
);
CREATE TRIGGER authorization_personnel_link_immutable BEFORE UPDATE OR DELETE ON authorization_personnel_link
    FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
REVOKE ALL ON authorization_personnel_link FROM PUBLIC;

-- Eigenaar faciliteert de handeling; twee actuele MES-permissions en twee
-- persoonlijke wachtwoordbevestigingen zijn vereist. Geen grants of historische
-- registraties wijzigen. De organisatie verifieert dat beide IDs dezelfde persoon betreffen.
CREATE FUNCTION authorization_link_personnel_confirmed(p_personnel uuid,p_user uuid,p_requester uuid,p_approver uuid,
    p_reason text,p_requester_password text,p_approver_password text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_a text; v_b text; v_login record;
BEGIN
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.operator'::regclass)) THEN
        RAISE EXCEPTION 'Personeelskoppeling vereist database-eigenaar';
    END IF;
    IF p_personnel IS NULL OR p_user IS NULL OR p_requester IS NULL OR p_approver IS NULL
       OR p_user=p_requester OR p_user=p_approver OR p_requester=p_approver
       OR btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Onafhankelijke identiteiten en reden vereist';
    END IF;
    PERFORM id FROM gebruiker WHERE id IN (p_user,p_requester,p_approver) ORDER BY id FOR UPDATE;
    PERFORM id FROM operator WHERE id=p_personnel FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen)
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_personnel AND actief AND gebruiker_id IS NULL)
       OR EXISTS (SELECT 1 FROM operator WHERE gebruiker_id=p_user)
       OR EXISTS (SELECT 1 FROM authorization_personnel_link WHERE personnel_id=p_personnel OR user_id=p_user) THEN
        RAISE EXCEPTION 'Uitsluitend eerste koppeling van actieve persoonlijke identiteiten toegestaan';
    END IF;
    IF NOT authorization_permits(p_requester,'personnel.manage',NULL,NULL,NULL)
       OR NOT authorization_permits(p_approver,'authorization.approve',NULL,NULL,NULL) THEN
        RAISE EXCEPTION 'Onafhankelijke bevoegde personeelsbeheerder en securitybeoordelaar vereist';
    END IF;
    SELECT gebruikersnaam INTO v_a FROM gebruiker WHERE id=p_requester;
    SELECT gebruikersnaam INTO v_b FROM gebruiker WHERE id=p_approver;
    SELECT * INTO v_login FROM inloggen(v_a,p_requester_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_requester THEN RETURN 'denied'; END IF;
    SELECT * INTO v_login FROM inloggen(v_b,p_approver_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_approver THEN RETURN 'denied'; END IF;
    UPDATE operator SET gebruiker_id=p_user WHERE id=p_personnel;
    INSERT INTO authorization_personnel_link(personnel_id,user_id,requested_by,approved_by,reason)
      VALUES(p_personnel,p_user,p_requester,p_approver,p_reason);
    RETURN 'linked';
END $$;
REVOKE ALL ON FUNCTION authorization_link_personnel_confirmed(uuid,uuid,uuid,uuid,text,text,text) FROM PUBLIC;

-- Migratie 0086: begrensde operationele kwalificaties met onafhankelijk bewijs (D89 P02/P04/P05).
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES
 ('qualification.issue','operations'),('qualification.approve','operations'),('qualification.revoke','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('manufacturing_manager','qualification.issue'),('manufacturing_manager','qualification.approve'),
 ('manufacturing_manager','qualification.revoke');

CREATE TABLE qualification_issue (
    qualification_id uuid PRIMARY KEY REFERENCES personnel_qualification(id),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    approved_by uuid NOT NULL REFERENCES gebruiker(id),
    evidence text NOT NULL CHECK (btrim(evidence)<>''),
    issued_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (requested_by<>approved_by)
);
CREATE TABLE qualification_revocation (
    qualification_id uuid PRIMARY KEY REFERENCES personnel_qualification(id),
    revoked_by uuid NOT NULL REFERENCES gebruiker(id),
    reason text NOT NULL CHECK (btrim(reason)<>''),
    revoked_at timestamptz NOT NULL
);
CREATE TRIGGER qualification_issue_immutable BEFORE UPDATE OR DELETE ON qualification_issue
 FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
CREATE TRIGGER qualification_revocation_immutable BEFORE UPDATE OR DELETE ON qualification_revocation
 FOR EACH ROW EXECUTE FUNCTION authorization_audit_immutable();
REVOKE ALL ON qualification_issue,qualification_revocation FROM PUBLIC;

-- Alleen expliciet aan operationele activiteiten gekoppelde definities.
-- Andere domeinen en niet-geclassificeerde kwalificaties blijven gesloten.
CREATE FUNCTION qualification_is_operations(p_code text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM activity_qualification WHERE qualification_code=p_code)
 AND NOT EXISTS (SELECT 1 FROM activity_qualification a JOIN authorization_permission p ON p.code=a.permission_code
   WHERE a.qualification_code=p_code AND p.domain<>'operations')
$$;

CREATE FUNCTION qualification_issue_confirmed(p_user uuid,p_code text,p_from timestamptz,p_until timestamptz,
 p_requester uuid,p_approver uuid,p_evidence text,p_requester_password text,p_approver_password text)
RETURNS TABLE(status text,qualification_id uuid)
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_name text; v_login record; v_id uuid;
BEGIN
 IF current_user<>pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.personnel_qualification'::regclass)) THEN
   RAISE EXCEPTION 'Kwalificatietoekenning vereist database-eigenaar';
 END IF;
 IF p_user IS NULL OR p_requester IS NULL OR p_approver IS NULL
   OR p_user=p_requester OR p_user=p_approver OR p_requester=p_approver
   OR p_from IS NULL OR NOT isfinite(p_from) OR p_until IS NULL OR NOT isfinite(p_until)
   OR p_until<=p_from OR p_until<=clock_timestamp() OR btrim(coalesce(p_evidence,''))='' THEN
   RAISE EXCEPTION 'Onafhankelijke identiteiten, eindige geldigheid en bewijs vereist';
 END IF;
 PERFORM id FROM gebruiker WHERE id IN(p_user,p_requester,p_approver) ORDER BY id FOR UPDATE;
 LOCK TABLE activity_qualification IN SHARE MODE;
 PERFORM id FROM operator WHERE gebruiker_id=p_user AND actief FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM gebruiker WHERE id=p_user AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen) THEN
   RAISE EXCEPTION 'Actief persoonlijk gekoppeld doelaccount vereist';
 END IF;
 IF NOT qualification_is_operations(p_code) THEN RAISE EXCEPTION 'Geen geclassificeerde operationele kwalificatie'; END IF;
 IF NOT authorization_permits(p_requester,'qualification.issue',NULL,NULL,NULL)
   OR NOT authorization_permits(p_approver,'qualification.approve',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Onafhankelijke inhoudelijk bevoegde beoordelaars vereist';
 END IF;
 IF EXISTS(SELECT 1 FROM personnel_qualification WHERE user_id=p_user AND qualification_code=p_code
   AND revoked_at IS NULL AND tstzrange(valid_from,valid_until,'[)') && tstzrange(p_from,p_until,'[)')) THEN
   RAISE EXCEPTION 'Overlappende kwalificatie';
 END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_requester;
 SELECT * INTO v_login FROM inloggen(v_name,p_requester_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_requester THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_approver;
 SELECT * INTO v_login FROM inloggen(v_name,p_approver_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
 IF v_login.id IS DISTINCT FROM p_approver THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
 INSERT INTO personnel_qualification(user_id,qualification_code,valid_from,valid_until)
 VALUES(p_user,p_code,p_from,p_until) RETURNING id INTO v_id;
 INSERT INTO qualification_issue(qualification_id,requested_by,approved_by,evidence)
 VALUES(v_id,p_requester,p_approver,p_evidence);
 RETURN QUERY SELECT 'issued'::text,v_id;
END $$;

-- Beperkende maatregel: geen tweede bevestiging nodig om onveilige toegang te stoppen.
CREATE FUNCTION qualification_revoke_confirmed(p_id uuid,p_actor uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_target uuid; v_q personnel_qualification%ROWTYPE; v_name text; v_login record; v_now timestamptz;
BEGIN
 IF current_user<>pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.personnel_qualification'::regclass)) THEN
   RAISE EXCEPTION 'Kwalificatie-intrekking vereist database-eigenaar';
 END IF;
 SELECT user_id INTO v_target FROM personnel_qualification WHERE id=p_id;
 IF NOT FOUND OR p_actor IS NULL OR v_target=p_actor OR btrim(coalesce(p_reason,''))='' THEN
   RAISE EXCEPTION 'Onafhankelijke intrekking en reden vereist';
 END IF;
 PERFORM id FROM gebruiker WHERE id IN(v_target,p_actor) ORDER BY id FOR UPDATE;
 LOCK TABLE activity_qualification IN SHARE MODE;
 SELECT * INTO v_q FROM personnel_qualification WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR v_q.user_id IS DISTINCT FROM v_target OR v_q.revoked_at IS NOT NULL
   OR NOT qualification_is_operations(v_q.qualification_code) THEN
   RAISE EXCEPTION 'Geen intrekbare operationele kwalificatie';
 END IF;
 IF NOT authorization_permits(p_actor,'qualification.revoke',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen inhoudelijke intrekkingsbevoegdheid';
 END IF;
 SELECT gebruikersnaam INTO v_name FROM gebruiker WHERE id=p_actor;
 SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
 IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
 IF v_login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
 v_now:=clock_timestamp();
 UPDATE personnel_qualification SET revoked_at=v_now WHERE id=p_id;
 INSERT INTO qualification_revocation(qualification_id,revoked_by,reason,revoked_at)
 VALUES(p_id,p_actor,p_reason,v_now);
 RETURN 'revoked';
END $$;

REVOKE ALL ON FUNCTION qualification_is_operations(text),
 qualification_issue_confirmed(uuid,text,timestamptz,timestamptz,uuid,uuid,text,text,text),
 qualification_revoke_confirmed(uuid,uuid,text,text) FROM PUBLIC;

-- Migratie 0087: oude beheerdersrol is geen beschikbaarheidsvoorwaarde (D101).
SET search_path = fabriek, public;

-- Geen legacy-rol als voorwaarde voor accountdeactivering. De afzonderlijke
-- MES-guards voor kritieke identiteiten, grants en sessies blijven gelden.
CREATE OR REPLACE FUNCTION bewaak_beheerder() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.gebruikersnaam <> OLD.gebruikersnaam THEN
        RAISE EXCEPTION 'Een gebruikersnaam verandert niet; maak een nieuw account';
    END IF;
    RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION bewaak_beheerder() FROM PUBLIC;

-- Migratie 0088: kwaliteitsuitvoering op actuele MES-permissions (D101).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION controleer_stapregistratie() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_stap        processtap%ROWTYPE;
    v_vorige      processtap%ROWTYPE;
    v_status      text;
    v_vorige_reg  stapregistratie%ROWTYPE;
    v_deze_laatst stapregistratie%ROWTYPE;
    v_max_poging  int;
    v_product     uuid;
    v_vorige_id   uuid;
    v_opdracht    herbewerking%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF NOT v_stap.actief THEN
        RAISE EXCEPTION 'Stap % is inactief', v_stap.code;
    END IF;

    -- Niveau moet kloppen.
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per batch geregistreerd', v_stap.code;
    END IF;
    IF v_stap.niveau = 'lot' AND NEW.lot_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per lot geregistreerd', v_stap.code;
    END IF;

    -- Route: de stap moet bij het product van de batch of het lot horen (D55).
    v_product := CASE WHEN NEW.batch_id IS NOT NULL THEN (SELECT product_id FROM batch WHERE id = NEW.batch_id)
                      ELSE lot_product(NEW.lot_id) END;
    IF NOT in_route(v_product, v_stap.id) THEN
        RAISE EXCEPTION 'Stap % hoort niet bij de route van product %', v_stap.code, (SELECT code FROM product WHERE id = v_product);
    END IF;
    NEW.product_id := v_product;   -- vastgelegd voor grenzen en analyses per product (sinds 0019)
    -- D101: actuele MES-grant en volledige productscope, geen legacy-rol.
    IF v_stap.soort = 'keuring' AND NOT EXISTS (
        SELECT 1 FROM operator o WHERE o.id=NEW.operator_id AND o.actief
          AND authorization_permits(o.gebruiker_id,'inspection.start',NULL,v_product,NULL)
          AND (NEW.lot_id IS NULL OR NOT EXISTS (
              SELECT 1 FROM batch b WHERE b.lot_id=NEW.lot_id
                AND NOT authorization_permits(o.gebruiker_id,'inspection.start',NULL,b.product_id,NULL)))
    ) THEN
        RAISE EXCEPTION 'Stap % is een keuring; actuele MES-keuringsbevoegdheid vereist', v_stap.code USING ERRCODE='42501';
    END IF;

    -- Batchstatus.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id;
        IF v_status <> 'in_productie' THEN
            RAISE EXCEPTION 'Batch heeft status % en kan niet verder', v_status;
        END IF;
    END IF;

    -- De lot-stap wordt alleen via maak_lot() aangemaakt (poging 1).
    IF v_stap.is_lot_stap AND NEW.poging = 1 AND current_setting('fabriek.maak_lot', true) IS DISTINCT FROM 'aan' THEN
        RAISE EXCEPTION 'Gebruik maak_lot() om een lot samen te stellen';
    END IF;

    -- Volgnummer van de poging.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND batch_id = NEW.batch_id;
    ELSE
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND lot_id = NEW.lot_id;
    END IF;
    IF NEW.poging <> coalesce(v_max_poging, 0) + 1 THEN
        RAISE EXCEPTION 'Poging moet % zijn', coalesce(v_max_poging, 0) + 1;
    END IF;

    -- Een herbewerking die nog niet gestart is (sinds 0021): de batch of het lot kan alleen die stap
    -- starten, en die start is dan de herbewerking (ook vanaf een ouder invoerscherm).
    SELECT * INTO v_opdracht FROM herbewerking
     WHERE status = 'open' AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id);
    IF FOUND THEN
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN
            RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                (SELECT code FROM processtap WHERE id = v_opdracht.processtap_id);
        END IF;
        IF NOT NEW.herbewerking_start THEN
            NEW.herbewerking_start := true;
            NEW.reden := v_opdracht.reden;
        END IF;
    END IF;

    -- Wacht de batch of het lot op Kwaliteit, dan kan er niets starten (sinds 0022, #64).
    IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id)) THEN
        RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
            (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id JOIN processtap s ON s.id = x.processtap_id
              WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id) LIMIT 1);
    END IF;

    -- Herbewerking: een stap die al eens doorlopen is, zonder open stap (batch sinds 0021, D4).
    IF NEW.herbewerking_start THEN
        IF v_max_poging IS NULL THEN
            RAISE EXCEPTION 'Stap % is voor % nog niet doorlopen; geen herbewerking mogelijk', v_stap.code,
                CASE WHEN NEW.lot_id IS NULL THEN 'deze batch' ELSE 'dit lot' END;
        END IF;
        IF EXISTS (SELECT 1 FROM stapregistratie WHERE (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
            RAISE EXCEPTION '% heeft nog een open stap; rond die eerst af', CASE WHEN NEW.lot_id IS NULL THEN 'Batch' ELSE 'Lot' END;
        END IF;
        RETURN NEW;
    END IF;

    -- Niets openzetten als dezelfde stap nog open staat.
    IF EXISTS (SELECT 1 FROM stapregistratie
                WHERE processtap_id = NEW.processtap_id
                  AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
        -- Met wie startte, waar en wanneer (sinds 0023, #55): meestal startte een andere pc hem, of een pc die
        -- offline was en zijn wachtrij later stuurde. Wie hem afmaakt, opent hem bij Bezig.
        RAISE EXCEPTION 'Stap % staat nog open: gestart door %. Open hem bij Bezig om hem af te maken.', v_stap.code,
            (SELECT format('%s op %s om %s', o.naam, p.naam, to_char(r.gestart_op, 'DD-MM-YYYY HH24:MI'))
               FROM stapregistratie r JOIN operator o ON o.id = r.operator_id JOIN pc p ON p.id = r.pc_id
              WHERE r.processtap_id = NEW.processtap_id AND (r.batch_id = NEW.batch_id OR r.lot_id = NEW.lot_id)
                AND r.status = 'open'
              LIMIT 1);
    END IF;

    -- Volgorde: de vorige stap van hetzelfde niveau in de route moet afgerond
    -- zijn, en nieuwer zijn dan de laatste registratie van deze stap
    -- (zo moet een lot na herbewerking alle volgende stappen opnieuw doen).
    v_vorige_id := route_vorige(v_product, v_stap.id);

    -- Batch (sinds 0021): de vorige stap gedaan en deze nog niet, met herbewerkingen meegerekend.
    IF NEW.batch_id IS NOT NULL THEN
        IF v_vorige_id IS NOT NULL AND NOT batch_stap_gedaan(NEW.batch_id, v_vorige_id) THEN
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                        WHERE x.batch_id = NEW.batch_id AND x.processtap_id = v_vorige_id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id = v_vorige_id);
            END IF;
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id = v_vorige_id);
        END IF;
        IF batch_stap_gedaan(NEW.batch_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
        RETURN NEW;
    END IF;

    IF v_vorige_id IS NOT NULL THEN
        SELECT * INTO v_vorige FROM processtap WHERE id = v_vorige_id;
        SELECT * INTO v_vorige_reg FROM stapregistratie
         WHERE processtap_id = v_vorige.id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF NOT FOUND OR v_vorige_reg.status <> 'afgerond' THEN
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', v_vorige.code;
        END IF;
        -- Meet Kwaliteit in de vorige stap, dan eerst de vrijgave (sinds 0022).
        IF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_vorige_reg.id AND k.status <> 'vrijgegeven') THEN
            RAISE EXCEPTION 'Stap % wacht op Kwaliteit', v_vorige.code;
        END IF;

        SELECT * INTO v_deze_laatst FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF FOUND AND v_vorige_reg.afgerond_op <= v_deze_laatst.gestart_op THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
    ELSIF v_max_poging IS NOT NULL THEN
        -- Eerste stap van dit niveau: herhalen kan alleen via herbewerking.
        RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
    END IF;

    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION verwerk_waarde() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_rol   text;
    v_grens record;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (
                SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.actief
                  AND authorization_permits(o.gebruiker_id,'inspection.record',NULL,v_reg.product_id,NULL)
                  AND (v_reg.lot_id IS NULL OR NOT EXISTS (
                      SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                        AND NOT authorization_permits(o.gebruiker_id,'inspection.record',NULL,b.product_id,NULL)))
            ) THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit; actuele MES-meetbevoegdheid vereist', v_veld.code USING ERRCODE='42501';
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- Grenzen kopiëren zoals ze nu gelden, voor het product van de batch of het lot (sinds 0019).
        SELECT * INTO v_grens FROM grenzen_van(NEW.veld_id, v_reg.product_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        SELECT rol INTO v_rol FROM gebruiker WHERE id = NEW.gecorrigeerd_door AND actief;
        IF v_rol IS NULL OR NOT (v_rol IN ('ploegleider','beheerder')
                                 OR (v_rol = 'kwaliteit' AND v_veld.gemeten_door = 'kwaliteit'
                                     AND current_setting('fabriek.conflict', true) = 'aan')) THEN
            RAISE EXCEPTION 'Alleen een ploegleider of hogere functie mag corrigeren';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
    END IF;

    NEW.markering := bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max,
                                       NEW.tolerantie, NEW.tolerantie_soort);
    RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION controleer_stapregistratie(),verwerk_waarde() FROM PUBLIC;

-- Migratie 0089: correcties en conflictbesluiten onafhankelijk van legacy-rollen (D101).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION verwerk_waarde() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_permission text;
    v_grens record;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (
                SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.actief
                  AND authorization_permits(o.gebruiker_id,'inspection.record',NULL,v_reg.product_id,NULL)
                  AND (v_reg.lot_id IS NULL OR NOT EXISTS (
                      SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                        AND NOT authorization_permits(o.gebruiker_id,'inspection.record',NULL,b.product_id,NULL)))
            ) THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit; actuele MES-meetbevoegdheid vereist', v_veld.code USING ERRCODE='42501';
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- Grenzen kopiëren zoals ze nu gelden, voor het product van de batch of het lot (sinds 0019).
        SELECT * INTO v_grens FROM grenzen_van(NEW.veld_id, v_reg.product_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        IF v_veld.gemeten_door='kwaliteit' THEN
            IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
               OR current_setting('fabriek.conflict',true) IS DISTINCT FROM 'aan' THEN
                RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
            END IF;
            v_permission:='inspection.decide';
        ELSE
            v_permission:='execution.correct';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
    END IF;

    NEW.markering := bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max,
                                       NEW.tolerantie, NEW.tolerantie_soort);
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION verwerk_grondstof_gebruik() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_reg  stapregistratie%ROWTYPE;
    v_oud  grondstof_gebruik%ROWTYPE;
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    NEW.partij := btrim(NEW.partij);
    IF NEW.vervangt_id IS NULL THEN
        IF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stap_grondstof x JOIN grondstof g ON g.id = x.grondstof_id
                        WHERE x.processtap_id = v_reg.processtap_id AND x.grondstof_id = NEW.grondstof_id AND x.actief AND g.actief) THEN
            RAISE EXCEPTION 'Deze grondstof hoort niet bij deze stap';
        END IF;
    ELSE
        SELECT * INTO v_oud FROM grondstof_gebruik WHERE id = NEW.vervangt_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.grondstof_id <> NEW.grondstof_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en grondstof';
        END IF;
        IF EXISTS (SELECT 1 FROM grondstof_gebruik WHERE vervangt_id = v_oud.id) THEN
            RAISE EXCEPTION 'Deze regel is al gecorrigeerd';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION los_invoerconflict_op(p_conflict uuid, p_keuze text, p_door uuid, p_reden text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_c     invoerconflict%ROWTYPE;
    v_reg stapregistratie%ROWTYPE;
    v_permission text;
    v_kw    boolean := false;
    v_naam  text;
    v_door  text;
    v_reden text;
BEGIN
    IF p_keuze NOT IN ('bestaand', 'nieuw') THEN
        RAISE EXCEPTION 'Kies bestaand of nieuw';
    END IF;
    SELECT * INTO v_c FROM invoerconflict WHERE id = p_conflict FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dit conflict bestaat niet'; END IF;
    IF v_c.status = p_keuze THEN RETURN; END IF;   -- opnieuw verstuurd
    IF v_c.status <> 'open' THEN
        SELECT gebruikersnaam INTO v_door FROM gebruiker WHERE id = v_c.opgelost_door;
        RAISE EXCEPTION 'Dit conflict is al opgelost door %', v_door;
    END IF;
    IF v_c.veld_id IS NOT NULL THEN
        v_kw := (SELECT gemeten_door = 'kwaliteit' FROM veld WHERE id = v_c.veld_id);
    END IF;
    SELECT * INTO STRICT v_reg FROM stapregistratie WHERE id=v_c.stapregistratie_id;
    v_permission:=CASE WHEN v_kw THEN 'inspection.decide' ELSE 'execution.correct' END;
    IF NOT authorization_permits(p_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(p_door,v_permission,NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-conflictbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF p_keuze = 'nieuw' THEN
        SELECT naam INTO v_naam FROM operator WHERE id = v_c.ingevoerd_door;
        v_reden := 'Twee keer ingevuld, gekozen voor de invoer van ' || v_naam
                   || coalesce(': ' || nullif(btrim(p_reden), ''), '');
        IF v_c.veld_id IS NOT NULL THEN
            PERFORM set_config('fabriek.conflict', 'aan', true);
            INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.veld_id, v_c.setting, v_c.gemeten, w.id, v_reden, p_door
              FROM waarde_actueel w WHERE w.stapregistratie_id = v_c.stapregistratie_id AND w.veld_id = v_c.veld_id;
            PERFORM set_config('fabriek.conflict', 'uit', true);
        ELSE
            INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, vervangt_id, correctie_reden, gecorrigeerd_door)
            SELECT v_c.stapregistratie_id, v_c.grondstof_id, v_c.partij, v_c.hoeveelheid, u.id, v_reden, p_door
              FROM grondstof_gebruik_actueel u WHERE u.stapregistratie_id = v_c.stapregistratie_id AND u.grondstof_id = v_c.grondstof_id;
        END IF;
    END IF;
    UPDATE invoerconflict SET status = p_keuze, opgelost_door = p_door, opgelost_op = now(),
                              reden = left(nullif(btrim(p_reden), ''), 500)
     WHERE id = p_conflict;
END $$;

REVOKE EXECUTE ON FUNCTION verwerk_waarde(),verwerk_grondstof_gebruik(),los_invoerconflict_op(uuid,text,uuid,text) FROM PUBLIC;

-- Migratie 0090: papieren nalevering zonder legacy-rol (D101).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION lever_stap_na(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid,
                              p_begin timestamptz, p_eind timestamptz, p_reden text, p_gebruiker uuid,
                              p_waarden jsonb, p_grondstoffen jsonb)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_reden  text := nullif(btrim(p_reden), '');
    v_stap   processtap%ROWTYPE;
    v_batch  uuid;
    v_lot    uuid;
    v_ids    uuid[];
    v_vorige timestamptz;
    v_reg    uuid;
    v_oud    text := current_setting('fabriek.moment', true);
    v_w      jsonb;
    v_veld   uuid;
    v_gs     uuid;
    v_products uuid[];
    v_product uuid;
BEGIN
    IF v_reden IS NULL THEN
        RAISE EXCEPTION 'Geef een reden voor het nainvoeren';
    END IF;
    IF p_begin IS NULL OR p_eind IS NULL OR p_eind <= p_begin THEN
        RAISE EXCEPTION 'Het einde moet na het begin liggen';
    END IF;
    IF p_eind > clock_timestamp() THEN
        RAISE EXCEPTION 'Het einde ligt in de toekomst';
    END IF;
    IF p_begin < clock_timestamp() - interval '7 days' THEN
        RAISE EXCEPTION 'Nainvoeren kan tot 7 dagen terug';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;
    IF v_stap.soort = 'keuring' THEN
        RAISE EXCEPTION 'Stap % is een keuring; die doet Kwaliteit in het invoerscherm', p_stapcode;
    END IF;

    IF v_stap.is_lot_stap THEN
        SELECT array_agg(b.id), max((SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id))
          INTO v_ids, v_vorige
          FROM batch b WHERE b.batchnummer = ANY(p_batches);
        IF coalesce(cardinality(v_ids), 0) <> coalesce(cardinality(p_batches), 0) THEN
            RAISE EXCEPTION 'Onbekend batchnummer: %',
                (SELECT string_agg(x, ', ') FROM unnest(p_batches) x WHERE NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer = x));
        END IF;
    ELSIF v_stap.niveau = 'batch' THEN
        SELECT id INTO v_batch FROM batch WHERE batchnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_nummer; END IF;
        SELECT max(afgerond_op) INTO v_vorige FROM stapregistratie WHERE batch_id = v_batch;
    ELSE
        SELECT id INTO v_lot FROM lot WHERE lotnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lotnummer %', p_nummer; END IF;
        SELECT max(r.afgerond_op) INTO v_vorige FROM stapregistratie r
         WHERE r.lot_id = v_lot OR r.batch_id IN (SELECT b.id FROM batch b WHERE b.lot_id = v_lot);
    END IF;
    IF v_vorige IS NOT NULL AND p_begin < v_vorige THEN
        RAISE EXCEPTION 'Het begin ligt vóór het einde van de vorige stap (%)', to_char(v_vorige, 'DD-MM-YYYY HH24:MI');
    END IF;

    -- Ook het eigenaarspad controleert de inhoudelijke MES-bevoegdheden.
    -- De oorspronkelijke operator is een historische verklaring, niet de actor.
    IF v_stap.is_lot_stap THEN
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE id=ANY(v_ids);
    ELSIF v_batch IS NOT NULL THEN
        SELECT ARRAY[product_id] INTO v_products FROM batch WHERE id=v_batch;
    ELSE
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
    END IF;
    IF coalesce(cardinality(v_products),0)=0 THEN
        RAISE EXCEPTION 'Geen batches voor papieren nalevering';
    END IF;
    FOREACH v_product IN ARRAY v_products LOOP
        IF NOT authorization_permits(p_gebruiker,'execution.correct',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.start',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.record',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.complete',NULL,v_product,NULL)
           OR (v_stap.is_lot_stap AND NOT authorization_permits(p_gebruiker,'execution.lot.create',NULL,v_product,NULL)) THEN
            RAISE EXCEPTION 'Geen actuele MES-bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
        JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode'
        WHERE f.gemeten_door='kwaliteit') THEN
        RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
    END IF;

    -- Starten met de tijd van het papier (zie apparaat_moment).
    PERFORM set_config('fabriek.moment', p_begin::text, true);
    IF v_stap.is_lot_stap THEN
        v_lot := maak_lot(p_nummer, v_ids, p_pc, p_operator, NULL, NULL, 'Nageleverd van papier: ' || v_reden);
        UPDATE lot SET aangemaakt_op = p_begin WHERE id = v_lot;
        SELECT id INTO v_reg FROM stapregistratie WHERE lot_id = v_lot AND processtap_id = v_stap.id;
    ELSE
        v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
    END IF;
    UPDATE stapregistratie SET nageleverd_door = p_gebruiker, nageleverd_reden = v_reden, nageleverd_op = clock_timestamp()
     WHERE id = v_reg;

    -- Waarden, grondstoffen en afronden met het einde van het papier.
    PERFORM set_config('fabriek.moment', p_eind::text, true);
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_waarden, '[]'::jsonb)) LOOP
        SELECT id INTO v_veld FROM veld WHERE processtap_id = v_stap.id AND code = v_w ->> 'veldcode' AND actief;
        IF NOT FOUND THEN RAISE EXCEPTION 'Veld % hoort niet bij stap %', v_w ->> 'veldcode', p_stapcode; END IF;
        INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door)
        VALUES (v_reg, v_veld, (v_w ->> 'setting')::numeric, (v_w ->> 'gemeten')::numeric, p_operator);
    END LOOP;
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_grondstoffen, '[]'::jsonb)) LOOP
        SELECT id INTO v_gs FROM grondstof WHERE code = v_w ->> 'code';
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende grondstof %', v_w ->> 'code'; END IF;
        INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, ingevoerd_door)
        VALUES (v_reg, v_gs, v_w ->> 'partij', (v_w ->> 'hoeveelheid')::numeric, p_operator);
    END LOOP;
    PERFORM rond_stap_af(v_reg, p_operator, p_pc);

    INSERT INTO config_log (tabel, record_id, actie, nieuw)
    VALUES ('nalevering', v_reg, 'INSERT', jsonb_build_object(
        'stap', p_stapcode, 'nummer', p_nummer, 'batches', p_batches, 'begin', p_begin, 'eind', p_eind, 'reden', v_reden,
        'operator', (SELECT naam FROM operator WHERE id = p_operator), 'pc', (SELECT naam FROM pc WHERE id = p_pc)));
    PERFORM set_config('fabriek.moment', coalesce(v_oud, ''), true);
    RETURN v_reg;
END $$;
REVOKE EXECUTE ON FUNCTION lever_stap_na(text,text,text[],uuid,uuid,timestamptz,timestamptz,text,uuid,jsonb,jsonb) FROM PUBLIC;

-- Migratie 0091: kwaliteitsbesluiten en herbewerkingsopdrachten op MES-permissions (D101).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION verwerk_batch_besluit() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_product uuid;
    v_status text;
BEGIN
    SELECT status,product_id INTO v_status,v_product FROM batch WHERE id=NEW.batch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
    IF NEW.besluit='in_beoordeling' AND NOT (
        authorization_permits(NEW.besloten_door,'execution.hold',NULL,v_product,NULL)
        OR authorization_permits(NEW.besloten_door,'inspection.hold',NULL,v_product,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele MES-blokkeerbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF NEW.besluit IN ('vrijgegeven','afgekeurd','herbewerken') AND NOT
        authorization_permits(NEW.besloten_door,'inspection.batch.decide',NULL,v_product,NULL) THEN
        RAISE EXCEPTION 'Geen actuele MES-batchbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_status IN ('in_lot','afgekeurd') THEN
        RAISE EXCEPTION 'Batch heeft status %; geen besluit meer mogelijk', v_status;
    END IF;
    IF NEW.besluit = 'in_beoordeling' AND v_status <> 'in_productie' THEN
        RAISE EXCEPTION 'Alleen een batch in productie kan in beoordeling (nu: %)', v_status;
    END IF;
    IF NEW.besluit IN ('vrijgegeven','afgekeurd','herbewerken') AND v_status <> 'in_beoordeling' THEN
        RAISE EXCEPTION 'Een keurresultaat kan alleen na "in beoordeling" (nu: %)', v_status;
    END IF;

    UPDATE batch SET status = CASE NEW.besluit
        WHEN 'in_beoordeling' THEN 'in_beoordeling'
        WHEN 'vrijgegeven'    THEN 'in_productie'
        WHEN 'herbewerken'    THEN 'in_productie'
        WHEN 'afgekeurd'      THEN 'afgekeurd' END
    WHERE id = NEW.batch_id;

    -- NOK: een stap die nog open stond wordt afgebroken, met de reden erbij.
    IF NEW.besluit = 'afgekeurd' THEN
        UPDATE stapregistratie
           SET status = 'afgebroken', afgerond_op = clock_timestamp(),
               reden = 'Batch afgekeurd: ' || NEW.reden
         WHERE batch_id = NEW.batch_id AND status = 'open';
        -- Wat nog op Kwaliteit wachtte, is ook afgekeurd (sinds 0022).
        UPDATE keuring k SET status = 'afgekeurd', besloten_door = NEW.besloten_door, besloten_op = now(), reden = NEW.reden
          FROM stapregistratie r WHERE r.id = k.stapregistratie_id AND r.batch_id = NEW.batch_id AND k.status = 'open';
        -- Een herbewerking die nog niet gestart is, vervalt (sinds 0021).
        UPDATE herbewerking
           SET status = 'ingetrokken', ingetrokken_door = NEW.besloten_door, ingetrokken_op = now(),
               ingetrokken_reden = 'Batch afgekeurd: ' || NEW.reden
         WHERE batch_id = NEW.batch_id AND status = 'open';
    END IF;
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION beslis_keuring(p_keuring uuid, p_besluit text, p_reden text, p_door uuid, p_stapcode text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_k        keuring%ROWTYPE;
    v_reg      stapregistratie%ROWTYPE;
    v_stap     processtap%ROWTYPE;
    v_nummer   text;
    v_status   text;
    v_mist     text;
    v_h        uuid;
BEGIN
    IF p_besluit NOT IN ('vrijgegeven', 'herbewerken', 'afgekeurd') THEN
        RAISE EXCEPTION 'Onbekend besluit %', p_besluit;
    END IF;
    SELECT * INTO v_k FROM keuring WHERE id = p_keuring FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
    SELECT * INTO v_reg FROM stapregistratie WHERE id = v_k.stapregistratie_id;
    IF NOT authorization_permits(p_door,'inspection.decide',NULL,v_reg.product_id,NULL)
       OR (v_reg.lot_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
            AND NOT authorization_permits(p_door,'inspection.decide',NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-keuringsbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_k.status = p_besluit THEN RETURN; END IF;
    IF v_k.status <> 'open' THEN RAISE EXCEPTION 'Over deze stap is al beslist'; END IF;
    SELECT * INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    v_nummer := coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id), (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id));
    IF p_besluit <> 'vrijgegeven' AND length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden';
    END IF;

    IF p_besluit = 'vrijgegeven' THEN
        SELECT string_agg(v.code, ', ' ORDER BY v.volgnummer) INTO v_mist
          FROM veld v WHERE v.processtap_id = v_reg.processtap_id AND v.actief AND v.verplicht AND v.gemeten_door = 'kwaliteit'
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = v_reg.id AND w.veld_id = v.id);
        IF v_mist IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet gemeten: %', v_mist;
        END IF;
        UPDATE keuring SET status = 'vrijgegeven', besloten_door = p_door, besloten_op = now(), reden = nullif(trim(coalesce(p_reden, '')), '')
         WHERE id = v_k.id;
        -- De laatste lotstap: nu is het lot gereed.
        IF v_reg.lot_id IS NOT NULL AND v_reg.processtap_id = route_laatste(lot_product(v_reg.lot_id), 'lot') THEN
            UPDATE lot SET status = 'gereed' WHERE id = v_reg.lot_id AND status = 'in_productie';
        END IF;
    ELSIF p_besluit = 'herbewerken' THEN
        v_h := maak_herbewerking(v_nummer, coalesce(p_stapcode, v_stap.code), p_reden, p_door);
        UPDATE keuring SET status = 'herbewerken', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden), herbewerking_id = v_h
         WHERE id = v_k.id;
    ELSIF v_reg.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = v_reg.batch_id;
        IF v_status = 'in_productie' THEN
            INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door)
            VALUES (v_reg.batch_id, 'in_beoordeling', 'Keuring ' || v_stap.code || ': ' || trim(p_reden), p_door);
        END IF;
        -- Het keurresultaat NOK zet ook deze keuring op afgekeurd (verwerk_batch_besluit).
        INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (v_reg.batch_id, 'afgekeurd', trim(p_reden), p_door);
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden)
         WHERE id = v_k.id AND status = 'open';
    ELSE
        UPDATE lot SET status = 'geblokkeerd' WHERE id = v_reg.lot_id;
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden) WHERE id = v_k.id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('afgekeurd', 'kritiek',
                format('Lot %s afgekeurd bij %s door %s: %s', v_nummer, v_stap.code, (SELECT gebruikersnaam FROM gebruiker WHERE id = p_door), trim(p_reden)),
                v_nummer, ARRAY['ploegleider','planner','productiemanager','kwaliteit'], v_k.id);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION maak_herbewerking(p_nummer text, p_stapcode text, p_reden text, p_door uuid, p_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_batch  batch%ROWTYPE;
    v_lot    lot%ROWTYPE;
    v_stap   processtap%ROWTYPE;
    v_id     uuid;
BEGIN
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;

    SELECT * INTO v_batch FROM batch WHERE batchnummer = p_nummer FOR UPDATE;
    IF FOUND THEN
        IF NOT rework_order_permission(p_door,v_batch.id,NULL) THEN
            RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
        END IF;
        IF v_batch.status = 'in_lot' THEN
            RAISE EXCEPTION 'Batch % zit al in een lot; maak de herbewerking voor het lot', p_nummer;
        END IF;
        IF v_batch.status NOT IN ('in_productie', 'in_beoordeling') THEN
            RAISE EXCEPTION 'Batch % heeft status %; geen herbewerking mogelijk', p_nummer, v_batch.status;
        END IF;
        IF v_stap.niveau <> 'batch' OR NOT in_route(v_batch.product_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is geen batchstap in de route van deze batch', p_stapcode;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id = v_batch.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
            RAISE EXCEPTION 'Stap % is voor deze batch nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
        END IF;
        IF EXISTS (SELECT 1 FROM herbewerking WHERE batch_id = v_batch.id AND status = 'open') THEN
            RAISE EXCEPTION 'Voor batch % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
        END IF;
        IF v_batch.status = 'in_beoordeling' THEN
            RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
        END IF;
        INSERT INTO herbewerking (id, batch_id, processtap_id, reden, aangemaakt_door)
        VALUES (coalesce(p_id, gen_random_uuid()), v_batch.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
        RETURN v_id;
    END IF;

    SELECT * INTO v_lot FROM lot WHERE lotnummer = p_nummer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch of lot %', p_nummer; END IF;
    IF NOT rework_order_permission(p_door,NULL,v_lot.id) THEN
        RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_lot.status NOT IN ('in_productie', 'gereed') THEN
        RAISE EXCEPTION 'Lot % heeft status %; geen herbewerking mogelijk', p_nummer, v_lot.status;
    END IF;
    IF v_stap.niveau <> 'lot' OR NOT in_route(lot_product(v_lot.id), v_stap.id) THEN
        RAISE EXCEPTION 'Stap % is geen lotstap in de route van dit lot', p_stapcode;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id = v_lot.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
        RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
    END IF;
    IF EXISTS (SELECT 1 FROM herbewerking WHERE lot_id = v_lot.id AND status = 'open') THEN
        RAISE EXCEPTION 'Voor lot % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
    END IF;
    INSERT INTO herbewerking (id, lot_id, processtap_id, reden, aangemaakt_door)
    VALUES (coalesce(p_id, gen_random_uuid()), v_lot.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
    RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION trek_herbewerking_in(p_id uuid, p_reden text, p_door uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_order herbewerking%ROWTYPE;
BEGIN
    SELECT * INTO v_order FROM herbewerking WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR NOT rework_order_permission(p_door,v_order.batch_id,v_order.lot_id) THEN
        RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van het intrekken';
    END IF;
    UPDATE herbewerking SET status = 'ingetrokken', ingetrokken_door = p_door, ingetrokken_op = now(), ingetrokken_reden = trim(p_reden)
     WHERE id = p_id AND status = 'open';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deze herbewerking is al gestart of ingetrokken';
    END IF;
END $$;

REVOKE EXECUTE ON FUNCTION verwerk_batch_besluit(),beslis_keuring(uuid,text,text,uuid,text),maak_herbewerking(text,text,text,uuid,uuid),trek_herbewerking_in(uuid,text,uuid) FROM PUBLIC;

INSERT INTO schema_versie (nummer, naam) VALUES (1, 'basis'), (2, 'onderhoud'), (3, 'planning'), (4, 'wandscherm'), (5, 'grondstoffen'), (6, 'ploegoverdracht'), (7, 'meldingen'), (8, 'stilstand'), (9, 'capaciteit'), (10, 'certificaat'), (11, 'apparaattijd'), (12, 'tijdzone'), (13, 'inloggen'), (14, 'opruimen'), (15, 'decimalen'), (16, 'planningvolgorde'), (17, 'eigen_inlog'), (18, 'route_per_product'), (19, 'grenzen_per_product'), (20, 'capaciteit_per_stap'), (21, 'herbewerking'), (22, 'keuring'), (23, 'afgerond_door'), (24, 'nalevering'), (25, 'tijdelijk_wachtwoord'), (26, 'iets_melden'), (27, 'stilstand_notitie'), (28, 'pilotoverzicht'), (29, 'capaciteit_afwijking'), (30, 'capaciteit_route'), (31, 'keuringsstap'), (32, 'invoerconflict'), (33, 'ploegrooster'), (34, 'medewerker_ploeg'), (35, 'capaciteit_kg'), (36, 'authorization'), (37, 'personal_execution'), (38, 'authorization_approval'), (39, 'authorization_identity'), (40, 'credential_visibility'), (41, 'authorization_revocation'), (42, 'operator_identity_projection'), (43, 'mes_role_catalog'), (44, 'management_permissions'), (45, 'execution_permissions'), (46, 'execution_read_permissions'), (47, 'planning_permissions'), (48, 'operations_permissions'), (49, 'batch_lot_permissions'), (50, 'authentication_hardening'), (51, 'administrative_separation'), (52, 'legacy_role_guard'), (53, 'identity_reset_guard'), (54, 'controlled_bootstrap'), (55, 'controlled_recovery'), (56, 'session_version'), (57, 'recovery_readiness'), (58, 'personnel_separation'), (59, 'security_channel'), (60, 'security_identity_binding'), (61, 'security_binding_lifecycle'), (62, 'quality_confirmation'), (63, 'rework_order_required'), (64, 'rework_order_authorization'), (65, 'rework_execution_permission'), (66, 'execution_session_proof'), (67, 'execution_session_api'), (68, 'execution_transaction_identity'), (69, 'execution_measurement_identity'), (70, 'execution_conflict_identity'), (71, 'execution_paper_entry'), (72, 'execution_object_status'), (73, 'execution_legacy_batch_creation'), (74, 'execution_step_lifecycle'), (75, 'function_search_path_hardening'), (76, 'function_execute_allowlist'), (77, 'table_write_allowlist'), (78, 'table_read_allowlist'), (79, 'config_audit_write_guard'), (80, 'config_audit_actor'), (81, 'config_audit_identity'), (82, 'notification_authorization'), (83, 'configuration_authorization'), (84, 'operations_authorization'), (85, 'personnel_link'), (86, 'qualification_lifecycle'), (87, 'legacy_admin_retirement'), (88, 'inspection_permission_guards'), (89, 'correction_permission_guards'), (90, 'paper_entry_permissions'), (91, 'quality_rework_permissions'), (92, 'rework_search_path'), (93, 'security_channel_privileges'), (94, 'existing_identity_bootstrap'), (95, 'mes_demo_accounts'), (96, 'material_master'), (97, 'material_management'), (98, 'master_recipe'), (99, 'recipe_draft_edit'), (100, 'recipe_procedure'), (101, 'recipe_procedure_manage'), (102, 'recipe_parameters'), (103, 'recipe_formula'), (104, 'unit_catalog'), (105, 'recipe_scaling_rules'), (106, 'recipe_requirements'), (107, 'recipe_lot_rules'), (108, 'recipe_content_manage'), (109, 'recipe_requirements_manage'), (110, 'unit_catalog_manage'), (111, 'recipe_scaling_manage'), (112, 'recipe_scaling_expression'), (113, 'recipe_scaling_physical_validation'), (114, 'material_unit_mapping'), (115, 'recipe_lifecycle'), (116, 'recipe_change_request'), (117, 'recipe_comparison'), (118, 'recipe_review_matrix'), (119, 'recipe_review_round'), (120, 'recipe_review_workflow'), (121, 'recipe_release_validation'), (122, 'recipe_release_evidence'), (123, 'recipe_release_workflow'), (124, 'recipe_review_read'), (125, 'recipe_release_read'), (126, 'recipe_products'), (127, 'recipe_reference_catalog'), (128, 'recipe_review_history'), (129, 'personal_transaction_lock'), (130, 'equipment_hierarchy'), (131, 'equipment_catalog'), (132, 'physical_assets'), (133, 'resource_catalog_authorization'), (134, 'resource_catalog_objects'), (135, 'resource_catalog_assignments'), (136, 'resource_catalog_scopes'), (137, 'resource_scope_management'), (138, 'resource_catalog_read'), (139, 'equipment_capability'), (140, 'equipment_capability_manage'), (141, 'equipment_capacity'), (142, 'equipment_capacity_manage'), (143, 'equipment_suitability'), (144, 'equipment_status_history'), (145, 'equipment_status_manage'), (146, 'equipment_workstation'), (147, 'equipment_workstation_manage'), (148, 'downtime_equipment_context'), (149, 'resource_downtime'), (150, 'execution_session_workstation'), (151, 'resource_read_projections'), (152, 'resource_workstation_downtime_projections'), (153, 'resource_property_references'), (154, 'resource_downtime_replay_guard'), (155, 'resource_status_read'), (156, 'recipe_equipment_class_reference'), (157, 'recipe_equipment_property_reference'), (158, 'recipe_equipment_release_validation'), (159, 'recipe_equipment_linked_mutations'), (160, 'recipe_equipment_reference_catalog'), (161, 'recipe_equipment_unit_guard'), (162, 'planning_orders_schedules'), (163, 'planning_order_schedule_manage'), (164, 'planning_work_requests_job_orders'), (165, 'work_release'), (166, 'job_order_resources'), (167, 'planning_read'), (168, 'planning_access'), (169, 'work_release_worklist'), (170, 'work_release_scope_audit'), (171, 'work_release_batchnumber_independent'), (172, 'recipe_execution_binding'), (173, 'recipe_execution_binding_route'), (174, 'recipe_execution_binding_release'), (175, 'control_recipe'), (176, 'control_recipe_start'), (177, 'execution_input_case'), (178, 'legacy_batch_route_closed'), (179, 'control_recipe_change'), (180, 'control_recipe_measurement');

-- ---------------------------------------------------------------------
-- Elke functie werkt in schema fabriek, ongeacht de instelling van wie hem aanroept.
-- ---------------------------------------------------------------------
DO $$
DECLARE f record;
BEGIN
    FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'fabriek' AND p.prokind='f' AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,ARRAY[]::text[])) c WHERE c LIKE 'search_path=%') LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = pg_catalog,fabriek,public,pg_temp', f.sig);
    END LOOP;
END $$;

-- Afgeschermde functies houden pg_temp expliciet achter de vertrouwde schema's.
ALTER FUNCTION inloggen(text,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION wijzig_eigen_wachtwoord(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION demo_account_names(text[]) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_revoke_confirmed(uuid,uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_audit_immutable() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION change_password_confirmed(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_guard_legacy_role() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_protect_identity() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_bootstrap_empty(text,text,text,text,text,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_recover_confirmed(uuid,uuid,uuid,text,text,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

ALTER FUNCTION authorization_session_version() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION login_with_session(text,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION change_password_session(uuid,bigint,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_recovery_readiness(uuid) SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION operator_van_account(uuid) SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_personnel_identity_guard() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_decide(uuid,uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_revoke(uuid,uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

ALTER FUNCTION authorization_channel_actor(text) SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_decide(uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_revoke(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_requests() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_channel_grants() SET search_path = pg_catalog,fabriek,pg_temp;

ALTER FUNCTION authorization_channel_role_safe(oid) SET search_path = pg_catalog,pg_temp;
ALTER FUNCTION authorization_channel_bind(name,uuid,text) SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION authorization_channel_unbind(name,text) SET search_path = pg_catalog,fabriek,pg_temp;

ALTER FUNCTION quality_decision_confirmed(uuid,bigint,text,uuid,text,text,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION quality_legacy_decision_guard() SET search_path = pg_catalog,fabriek,pg_temp;

ALTER FUNCTION koppel_herbewerking() SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION quality_rework_hold_guard() SET search_path = pg_catalog,fabriek,pg_temp;

ALTER FUNCTION maak_herbewerking(text,text,text,uuid,uuid) SET search_path = pg_catalog,fabriek,pg_temp;
ALTER FUNCTION rework_order_permission(uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION rework_order_confirmed(uuid,bigint,text,text,text,uuid,text) SET search_path=pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION rework_cancel_confirmed(uuid,bigint,uuid,text,text) SET search_path=pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION rework_history_guard() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION start_geplande_batch() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION werk_lotstatus_bij() SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION execution_step_permission(uuid,uuid,uuid,text,boolean) SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION execution_step_start(text,uuid,uuid,uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION execution_step_complete(uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;
ALTER FUNCTION execution_step_rework(uuid,text,text,uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;
-- Migratie 0093: toets effectieve persoonlijke rechten in de MES-database (D100).
CREATE OR REPLACE FUNCTION fabriek.authorization_channel_role_safe(p_role oid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid=p_role AND r.rolcanlogin
    AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
    AND NOT r.rolreplication AND NOT r.rolbypassrls)
 AND pg_has_role(p_role,'mes_security_channel','MEMBER')
 AND NOT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid<>p_role AND r.rolname<>'mes_security_channel'
                 AND pg_has_role(p_role,r.oid,'MEMBER'))
 AND NOT EXISTS (SELECT 1 FROM pg_auth_members a WHERE a.member=p_role AND a.admin_option)
 AND NOT EXISTS (
   SELECT 1 FROM pg_database d WHERE d.datname=current_database()
     AND (d.datdba=p_role OR has_database_privilege(p_role,d.oid,'CREATE'))
 )
 AND NOT EXISTS (
   SELECT 1 FROM pg_namespace n WHERE n.nspname IN ('fabriek','public')
     AND (n.nspowner=p_role OR has_schema_privilege(p_role,n.oid,'CREATE'))
 )
 AND NOT EXISTS (
   SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname='fabriek' AND
     (c.relowner=p_role OR CASE
       WHEN c.relkind IN ('r','p','v','m','f') THEN
         has_any_column_privilege(p_role,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')
         OR has_table_privilege(p_role,c.oid,'DELETE,TRUNCATE,TRIGGER')
       WHEN c.relkind='S' THEN has_sequence_privilege(p_role,c.oid,'SELECT,USAGE,UPDATE')
       ELSE false END)
 )
 AND NOT EXISTS (
   SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='fabriek'
     AND (p.proowner=p_role
       OR has_function_privilege(p_role,p.oid,'EXECUTE WITH GRANT OPTION')
       OR (has_function_privilege(p_role,p.oid,'EXECUTE')
           AND NOT has_function_privilege('mes_security_channel',p.oid,'EXECUTE')))
 )
$$;

-- Migratie 0094: eenmalige gecontroleerde eerste MES-rechten op bestaande administratie.
SET search_path = fabriek, public;

-- Hergebruik het onveranderlijke singleton-bootstraprecord als permanente blokkade.
-- Geen automatische vertaling van legacy-rollen en geen wijziging van historische accounts.
CREATE FUNCTION authorization_bootstrap_existing(p_system uuid,p_system_password text,
    p_a uuid,p_a_password text,p_b uuid,p_b_password text,p_reason text)
RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_login record;
BEGIN
    IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.gebruiker'::regclass)) THEN
        RAISE EXCEPTION 'Overgang vereist database-eigenaar';
    END IF;
    LOCK TABLE gebruiker IN SHARE ROW EXCLUSIVE MODE;
    LOCK TABLE authorization_grant, authorization_bootstrap, authorization_request IN SHARE ROW EXCLUSIVE MODE;
    IF NOT EXISTS (SELECT 1 FROM gebruiker)
       OR EXISTS (SELECT 1 FROM authorization_bootstrap)
       OR EXISTS (SELECT 1 FROM authorization_grant)
       OR EXISTS (SELECT 1 FROM authorization_request) THEN
        RAISE EXCEPTION 'Overgang uitsluitend op bestaande administratie zonder MES-rechtenhistorie';
    END IF;
    IF p_system IS NULL OR p_a IS NULL OR p_b IS NULL
       OR p_system=p_a OR p_system=p_b OR p_a=p_b
       OR btrim(coalesce(p_reason,''))=''
       OR length(coalesce(p_system_password,''))=0 OR length(coalesce(p_a_password,''))=0
       OR length(coalesce(p_b_password,''))=0
       OR p_system_password=p_a_password OR p_system_password=p_b_password OR p_a_password=p_b_password THEN
        RAISE EXCEPTION 'Drie afzonderlijke persoonlijke identiteiten, bevestigingen en referentie vereist';
    END IF;
    IF (SELECT count(*) FROM gebruiker WHERE id IN (p_system,p_a,p_b)
        AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen AND rol<>'scherm'
        AND wachtwoord_hash IS NOT NULL) <> 3 THEN
        RAISE EXCEPTION 'Ongeschikte persoonlijke overgangsidentiteit';
    END IF;
    FOR v IN SELECT g.id,g.gebruikersnaam,CASE g.id WHEN p_system THEN p_system_password
        WHEN p_a THEN p_a_password ELSE p_b_password END AS wachtwoord
        FROM gebruiker g WHERE g.id IN (p_system,p_a,p_b) ORDER BY g.id
    LOOP
        SELECT * INTO v_login FROM inloggen(v.gebruikersnaam,v.wachtwoord,NULL);
        IF v_login.id IS DISTINCT FROM v.id THEN
            RETURN CASE WHEN coalesce(v_login.wacht_seconden,0)>0 THEN 'locked' ELSE 'denied' END;
        END IF;
    END LOOP;
    -- Bestaande sessies mogen de nieuwe bevoegdheden niet ongemerkt verkrijgen.
    UPDATE gebruiker SET session_version=session_version+1 WHERE id IN (p_system,p_a,p_b);
    INSERT INTO authorization_grant(user_id,role_code) VALUES
      (p_system,'system_administrator'),(p_a,'security_administrator'),(p_b,'security_administrator');
    INSERT INTO authorization_bootstrap(system_user_id,security_user_a,security_user_b,database_actor,reason)
      VALUES(p_system,p_a,p_b,current_user,'Gecontroleerde overgang bestaande administratie: '||p_reason);
    RETURN 'initialized';
END $$;
REVOKE ALL ON FUNCTION authorization_bootstrap_existing(uuid,text,uuid,text,uuid,text,text) FROM PUBLIC;

-- De vertrouwde eigenaar mag expliciet exact één sessiegeneratie verhogen.
-- Runtime kan deze kolom niet schrijven; gewone accountwijzigingen houden hun bestaande gedrag.
CREATE OR REPLACE FUNCTION authorization_session_version() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='INSERT' THEN
        NEW.session_version := 1;
    ELSIF NEW.wachtwoord_hash IS DISTINCT FROM OLD.wachtwoord_hash
       OR NEW.wachtwoord_wijzigen IS DISTINCT FROM OLD.wachtwoord_wijzigen
       OR NEW.actief IS DISTINCT FROM OLD.actief OR NEW.rol IS DISTINCT FROM OLD.rol
       OR NEW.gedeeld IS DISTINCT FROM OLD.gedeeld
       OR NEW.gebruikersnaam IS DISTINCT FROM OLD.gebruikersnaam
       OR (current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
           AND NEW.session_version=OLD.session_version+1) THEN
        NEW.session_version := OLD.session_version + 1;
    ELSE
        NEW.session_version := OLD.session_version;
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION authorization_session_version() FROM PUBLIC;

COMMIT;

-- Migratie 0095: actuele demo-accountindicatie (D103).
BEGIN;
-- D103: toon uitsluitend actuele MES-demo-identiteiten, zonder accounts of grants te wijzigen.
SET search_path = fabriek, public;
CREATE OR REPLACE FUNCTION demo_account_names(p_names text[]) RETURNS TABLE(gebruikersnaam text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT g.gebruikersnaam FROM fabriek.gebruiker g
      WHERE g.actief AND NOT g.gedeeld AND lower(g.gebruikersnaam)=ANY(p_names)
        AND lower(g.gebruikersnaam) IN ('mes.operator','mes.supervisor','mes.manager','mes.planner','mes.engineer','mes.eng.approver','mes.quality','mes.quality.approver','mes.maintenance','mes.system','mes.security.a','mes.security.b','mes.analyst','mes.display')
        AND g.wachtwoord_hash=public.crypt('demo',g.wachtwoord_hash)
      ORDER BY g.gebruikersnaam
$$;
REVOKE ALL ON FUNCTION demo_account_names(text[]) FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0096: relationeel materiaalstamdatafundament (D89 M01-M05).
SET search_path = fabriek, public;

-- Stabiele materiaalclassificatie; geen automatisch afgeleide classificaties.
CREATE TABLE material_class (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> '')
);

-- Materiaalidentiteit met expliciete koppelingen naar behouden PoC-identiteiten.
CREATE TABLE material_definition (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (btrim(code) <> ''),
    product_id uuid UNIQUE REFERENCES product(id),
    raw_material_id uuid UNIQUE REFERENCES grondstof(id)
);

-- Onveranderlijke materiaalversie; ontbrekende classificatie of eenheid blijft onbekend.
CREATE TABLE material_definition_version (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    material_definition_id uuid NOT NULL REFERENCES material_definition(id),
    revision integer NOT NULL CHECK (revision > 0),
    name text NOT NULL CHECK (btrim(name) <> ''),
    material_class_id uuid REFERENCES material_class(id),
    unit text CHECK (unit IS NULL OR btrim(unit) <> ''),
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    UNIQUE (material_definition_id, revision)
);

CREATE FUNCTION material_version_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Materiaalversie is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER material_version_immutable BEFORE UPDATE OR DELETE ON material_definition_version
 FOR EACH ROW EXECUTE FUNCTION material_version_immutable();
REVOKE ALL ON FUNCTION material_version_immutable() FROM PUBLIC;

-- Geen directe app-toegang. De bestaande ACL-allowlists verlenen geen
-- rechten aan deze tabellen. Gecontroleerde persoonlijke functies volgen
-- vóór de eerste API; migratie van brongegevens volgt onder #113.
REVOKE ALL ON material_class, material_definition, material_definition_version FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0097: persoonlijk geautoriseerde materiaalstamdata (#109).
SET search_path = fabriek, public;

-- Classificatie en bronkoppeling mogen een bestaande versie niet indirect wijzigen.
-- Correcties aan materiaalinhoud gebeuren met een nieuwe versie.
CREATE TRIGGER material_class_immutable BEFORE UPDATE OR DELETE ON material_class
 FOR EACH ROW EXECUTE FUNCTION material_version_immutable();
CREATE TRIGGER material_definition_immutable BEFORE UPDATE OR DELETE ON material_definition
 FOR EACH ROW EXECUTE FUNCTION material_version_immutable();

-- Een materiaal kan in meerdere producten gebruikt worden. Tot expliciete
-- materiaal-scope bestaat, vereist beheer een globale engineeringgrant.
CREATE FUNCTION material_manage_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'material.definition.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-materiaalbeheerbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

CREATE FUNCTION material_create_class(p_code text,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO material_class(code,name) VALUES(p_code,p_name) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION material_create_definition(p_code text,p_name text,p_class uuid,p_unit text,p_product uuid,p_raw_material uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
 actor:=material_manage_actor();
 INSERT INTO material_definition(code,product_id,raw_material_id)
 VALUES(p_code,p_product,p_raw_material) RETURNING id INTO target;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by)
 VALUES(target,1,p_name,p_class,p_unit,actor);
 RETURN target;
END $$;

-- Vergrendel de identiteit vóór de revisiebepaling; twee schrijvers kunnen
-- niet hetzelfde revisienummer krijgen. Verwachte revisie voorkomt verloren edits.
CREATE FUNCTION material_append_version(p_id uuid,p_expected_revision integer,p_name text,p_class uuid,p_unit text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; current_revision integer;
BEGIN
 actor:=material_manage_actor();
 PERFORM 1 FROM material_definition WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalidentiteit'; END IF;
 SELECT max(revision) INTO current_revision FROM material_definition_version WHERE material_definition_id=p_id;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected_revision THEN
   RAISE EXCEPTION 'Materiaalrevisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by)
 VALUES(p_id,current_revision+1,p_name,p_class,p_unit,actor) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION material_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM material_manage_actor();
 RETURN jsonb_build_object(
   'classes',COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.code) FROM material_class c),'[]'::jsonb),
   'definitions',COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.code) FROM material_definition d),'[]'::jsonb),
   'versions',COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.material_definition_id,v.revision) FROM material_definition_version v),'[]'::jsonb)
 );
END $$;

REVOKE ALL ON FUNCTION material_manage_actor(),material_create_class(text,text),
 material_create_definition(text,text,uuid,text,uuid,uuid),
 material_append_version(uuid,integer,text,uuid,text),material_list() FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0098: MBR-identiteit en conceptversies (D89 R01-R05, #109-110).
SET search_path = fabriek, public;

-- Eén product kan meerdere stabiele receptidentiteiten hebben.
CREATE TABLE master_recipe (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id uuid NOT NULL REFERENCES product(id),
    code text NOT NULL CHECK (btrim(code) <> ''),
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    UNIQUE (product_id, code)
);

-- Conceptversie; inhoud en gecontroleerde statusovergangen volgen in fase 2.
-- Geen vrijgavestatus zolang beoordeling en vrijgave nog niet bestaan.
CREATE TABLE master_recipe_version (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    master_recipe_id uuid NOT NULL REFERENCES master_recipe(id),
    revision integer NOT NULL CHECK (revision > 0),
    name text NOT NULL CHECK (btrim(name) <> ''),
    description text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    UNIQUE (master_recipe_id, revision)
);

-- De identiteit en het product van een recept mogen niet wijzigen.
CREATE FUNCTION master_recipe_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'MBR-identiteit is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER master_recipe_identity_guard BEFORE UPDATE OR DELETE ON master_recipe
 FOR EACH ROW EXECUTE FUNCTION master_recipe_identity_guard();

-- Revisie-identiteit en oorspronkelijke auteur blijven behouden.
-- Inhoudelijke conceptwijzigingen worden pas via een gecontroleerde functie geopend.
CREATE FUNCTION master_recipe_version_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MBR-versie mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF (NEW.id,NEW.master_recipe_id,NEW.revision,NEW.created_at,NEW.created_by)
    IS DISTINCT FROM (OLD.id,OLD.master_recipe_id,OLD.revision,OLD.created_at,OLD.created_by) THEN
   RAISE EXCEPTION 'MBR-versie-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER master_recipe_version_identity_guard BEFORE UPDATE OR DELETE ON master_recipe_version
 FOR EACH ROW EXECUTE FUNCTION master_recipe_version_identity_guard();

REVOKE ALL ON master_recipe,master_recipe_version FROM PUBLIC;
REVOKE ALL ON FUNCTION master_recipe_identity_guard(),master_recipe_version_identity_guard() FROM PUBLIC;

-- Eigen domeinpermission; geen nieuwe persoonlijke grants.
INSERT INTO authorization_permission(code,domain) VALUES ('recipe.draft.manage','engineering');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES ('process_engineer','recipe.draft.manage');

-- Productcontext komt uit de receptidentiteit of uit de gevalideerde product-FK.
CREATE FUNCTION recipe_draft_actor(p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF p_product IS NULL OR NOT authorization_permits(actor,'recipe.draft.manage',NULL,p_product,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-receptbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

CREATE FUNCTION recipe_create(p_product uuid,p_code text,p_name text,p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
 actor:=recipe_draft_actor(p_product);
 INSERT INTO master_recipe(product_id,code,created_by)
 VALUES(p_product,p_code,actor) RETURNING id INTO target;
 INSERT INTO master_recipe_version(master_recipe_id,revision,name,description,created_by)
 VALUES(target,1,p_name,p_description,actor);
 RETURN target;
END $$;

-- Voorlopig uitsluitend lege conceptheaders. Kopiëren van volledige
-- receptinhoud volgt zodra alle versiegebonden kinderen bestaan.
CREATE FUNCTION recipe_create_next_version(p_recipe uuid,p_expected integer,p_name text,p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; product uuid; latest integer;
BEGIN
 SELECT product_id INTO product FROM master_recipe WHERE id=p_recipe;
 actor:=recipe_draft_actor(product);
 PERFORM 1 FROM master_recipe WHERE id=p_recipe FOR UPDATE;
 SELECT max(revision) INTO latest FROM master_recipe_version WHERE master_recipe_id=p_recipe;
 IF latest IS NULL OR latest IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-revisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 INSERT INTO master_recipe_version(master_recipe_id,revision,name,description,created_by)
 VALUES(p_recipe,latest+1,p_name,p_description,actor) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION recipe_list(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN COALESCE((SELECT jsonb_agg(to_jsonb(r)||jsonb_build_object('versions',
   COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.revision) FROM master_recipe_version v WHERE v.master_recipe_id=r.id),'[]'::jsonb))
   ORDER BY r.code) FROM master_recipe r WHERE r.product_id=p_product),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION recipe_draft_actor(uuid),recipe_create(uuid,text,text,text),
 recipe_create_next_version(uuid,integer,text,text),recipe_list(uuid) FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0099: gecontroleerde conceptwijzigingen en persoonlijk auditspoor (#110).
SET search_path = fabriek, public;

ALTER TABLE master_recipe_version ADD COLUMN change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0);

-- Hergebruik het bestaande, afgeschermde configuratielogboek.
CREATE TRIGGER master_recipe_audit AFTER INSERT ON master_recipe
 FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER master_recipe_version_audit AFTER INSERT OR UPDATE ON master_recipe_version
 FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE OR REPLACE FUNCTION master_recipe_version_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MBR-versie mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF (NEW.id,NEW.master_recipe_id,NEW.revision,NEW.created_at,NEW.created_by)
    IS DISTINCT FROM (OLD.id,OLD.master_recipe_id,OLD.revision,OLD.created_at,OLD.created_by) THEN
   RAISE EXCEPTION 'MBR-versie-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 IF NEW.change_no IS DISTINCT FROM OLD.change_no+1 THEN
   RAISE EXCEPTION 'MBR-wijzigingsteller moet precies één toenemen' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

-- Alleen de conceptheader is nu bewerkbaar. De statusbeveiliging en
-- gezamenlijke inhoudsteller voor kinderen volgen vóór beoordeling/vrijgave.
CREATE FUNCTION recipe_update_draft(p_version uuid,p_expected integer,p_name text,p_description text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; current_no integer; result_no integer;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT change_no INTO current_no FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 IF current_no IS NULL OR current_no IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-concept is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 UPDATE master_recipe_version SET name=p_name,description=p_description,change_no=current_no+1
 WHERE id=p_version RETURNING change_no INTO result_no;
 RETURN result_no;
END $$;
REVOKE ALL ON FUNCTION recipe_update_draft(uuid,integer,text,text) FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0100: versiegebonden procedureboom en lineaire afhankelijkheden (#103/110).
SET search_path = fabriek, public;

-- Een concept mag nog onvolledig zijn; volledigheid is een latere vrijgave-eis.
-- Parenttype wordt relationeel afgedwongen, zonder recursieve parentmutaties.
CREATE TABLE recipe_procedural_element (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    parent_id uuid,
    parent_kind text,
    kind text NOT NULL CHECK (kind IN ('procedure','unit_procedure','operation','phase')),
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    position integer NOT NULL CHECK (position > 0),
    required boolean NOT NULL DEFAULT true,
    UNIQUE (recipe_version_id,id),
    UNIQUE (recipe_version_id,id,kind),
    UNIQUE (recipe_version_id,code),
    UNIQUE NULLS NOT DISTINCT (recipe_version_id,parent_id,position),
    FOREIGN KEY (recipe_version_id,parent_id,parent_kind)
      REFERENCES recipe_procedural_element(recipe_version_id,id,kind) MATCH SIMPLE,
    CHECK (
      (kind='procedure' AND parent_id IS NULL AND parent_kind IS NULL)
      OR (parent_id IS NOT NULL AND parent_kind IS NOT NULL AND (
        (kind='unit_procedure' AND parent_kind='procedure')
        OR (kind='operation' AND parent_kind='unit_procedure')
        OR (kind='phase' AND parent_kind='operation')
      ))
    )
);
CREATE UNIQUE INDEX recipe_one_procedure_root ON recipe_procedural_element(recipe_version_id)
 WHERE kind='procedure';

-- Expliciete voorganger/opvolger; voorlopig alleen binnen dezelfde siblinggroep.
-- Geen uitvoering van conditionele/parallelle logica in deze migratie.
CREATE TABLE recipe_dependency (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    predecessor_id uuid NOT NULL,
    successor_id uuid NOT NULL,
    UNIQUE (recipe_version_id,predecessor_id,successor_id),
    FOREIGN KEY (recipe_version_id,predecessor_id) REFERENCES recipe_procedural_element(recipe_version_id,id),
    FOREIGN KEY (recipe_version_id,successor_id) REFERENCES recipe_procedural_element(recipe_version_id,id),
    CHECK (predecessor_id <> successor_id)
);

-- Serialiseer alle procedurewijzigingen per receptversie. Een afhankelijkheid
-- moet voorwaarts lopen binnen één siblinggroep; zo zijn cycli uitgesloten.
-- Ook wijziging van een positie/parent mag bestaande edges niet ongeldig maken.
CREATE FUNCTION recipe_procedure_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; a recipe_procedural_element%ROWTYPE; b recipe_procedural_element%ROWTYPE;
BEGIN
 version_id:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=version_id FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Procedure-identiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_dependency' AND TG_OP<>'DELETE' THEN
   SELECT * INTO a FROM recipe_procedural_element WHERE recipe_version_id=version_id AND id=NEW.predecessor_id;
   SELECT * INTO b FROM recipe_procedural_element WHERE recipe_version_id=version_id AND id=NEW.successor_id;
   IF a.id IS NULL OR b.id IS NULL OR a.parent_id IS DISTINCT FROM b.parent_id OR a.position>=b.position THEN
     RAISE EXCEPTION 'Procedureafhankelijkheid moet voorwaarts binnen dezelfde groep lopen' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_procedural_element' AND TG_OP='UPDATE' THEN
   IF EXISTS (
     SELECT 1 FROM recipe_dependency d JOIN recipe_procedural_element other
       ON other.recipe_version_id=d.recipe_version_id AND other.id=d.successor_id
     WHERE d.recipe_version_id=version_id AND d.predecessor_id=NEW.id
       AND (other.parent_id IS DISTINCT FROM NEW.parent_id OR other.position<=NEW.position)
   ) OR EXISTS (
     SELECT 1 FROM recipe_dependency d JOIN recipe_procedural_element other
       ON other.recipe_version_id=d.recipe_version_id AND other.id=d.predecessor_id
     WHERE d.recipe_version_id=version_id AND d.successor_id=NEW.id
       AND (other.parent_id IS DISTINCT FROM NEW.parent_id OR other.position>=NEW.position)
   ) THEN
     RAISE EXCEPTION 'Procedurewijziging maakt afhankelijkheid ongeldig' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_element_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_procedural_element
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_guard();
CREATE TRIGGER recipe_dependency_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_dependency
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_guard();
REVOKE ALL ON FUNCTION recipe_procedure_guard() FROM PUBLIC;
REVOKE ALL ON recipe_procedural_element,recipe_dependency FROM PUBLIC;

-- Nog geen runtimewrites of API: gecontroleerde gezamenlijke change_no,
-- persoonlijke audit en statuspoort volgen vóór opening van de interface.

COMMIT;

BEGIN;
-- Migratie 0101: persoonlijk procedurebeheer met gezamenlijke MBR-wijzigingsteller.
SET search_path = fabriek, public;

-- Eén lock en één verwachte teller voor alle conceptonderdelen.
-- De statuspoort wordt hier later centraal toegevoegd, vóór vrijgave mogelijk is.
CREATE FUNCTION recipe_lock_draft(p_version uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; current_no integer;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT change_no INTO current_no FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 IF current_no IS NULL OR current_no IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-concept is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 RETURN current_no;
END $$;

CREATE OR REPLACE FUNCTION recipe_update_draft(p_version uuid,p_expected integer,p_name text,p_description text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 UPDATE master_recipe_version SET name=p_name,description=p_description,change_no=current_no+1
 WHERE id=p_version RETURNING change_no INTO result_no;
 RETURN result_no;
END $$;

-- Audit van conceptverwijderingen is toegestaan voor uitsluitend deze twee
-- tabellen. Het bestaande log_config blijft ongewijzigd voor andere domeinen.
CREATE FUNCTION recipe_procedure_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE old_data jsonb; new_data jsonb; actor uuid; label text;
BEGIN
 IF TG_OP<>'INSERT' THEN old_data:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN new_data:=to_jsonb(NEW); END IF;
 actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
 IF actor IS NOT NULL THEN
   SELECT gebruikersnaam INTO label FROM gebruiker WHERE id=actor;
 ELSE
   label:='[niet persoonlijk bewezen]';
 END IF;
 INSERT INTO config_log(tabel,record_id,actie,oud,nieuw,gewijzigd_door,actor_user_id,actor_origin)
 VALUES(TG_TABLE_NAME,(coalesce(new_data,old_data)->>'id')::uuid,TG_OP,old_data,new_data,label,
        actor,CASE WHEN actor IS NULL THEN 'unverified' ELSE 'personal' END);
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_element_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_procedural_element
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_dependency_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_dependency
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

CREATE FUNCTION recipe_procedure_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 -- Eén statement/snapshot voor teller en inhoud.
 SELECT jsonb_build_object('change_no',v.change_no,
   'elements',COALESCE((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.parent_id NULLS FIRST,e.position)
     FROM recipe_procedural_element e WHERE e.recipe_version_id=v.id),'[]'::jsonb),
   'dependencies',COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.predecessor_id,d.successor_id)
     FROM recipe_dependency d WHERE d.recipe_version_id=v.id),'[]'::jsonb))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

-- Eén expliciete bewerking per transactie; bij fout rollen teller, audit en
-- inhoud samen terug. Parentsoort komt uit een vertrouwd record.
CREATE FUNCTION recipe_save_element(p_version uuid,p_expected integer,p_id uuid,p_parent uuid,
 p_kind text,p_code text,p_name text,p_position integer,p_required boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; parent_type text;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_parent IS NOT NULL THEN
   SELECT kind INTO parent_type FROM recipe_procedural_element WHERE recipe_version_id=p_version AND id=p_parent;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend procedureparent binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required)
   VALUES(p_version,p_parent,parent_type,p_kind,p_code,p_name,p_position,p_required) RETURNING id INTO target;
 ELSE
   UPDATE recipe_procedural_element SET parent_id=p_parent,parent_kind=parent_type,
      code=p_code,name=p_name,position=p_position,required=p_required
   WHERE id=p_id AND recipe_version_id=p_version AND kind=p_kind RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend procedure-element of gewijzigd type' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_element(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_procedural_element WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend procedure-element binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_add_dependency(p_version uuid,p_expected integer,p_predecessor uuid,p_successor uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id)
 VALUES(p_version,p_predecessor,p_successor) RETURNING id INTO target;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_dependency(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_dependency WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende afhankelijkheid binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_lock_draft(uuid,integer),recipe_procedure_audit(),
 recipe_procedure_list(uuid),recipe_save_element(uuid,integer,uuid,uuid,text,text,text,integer,boolean),
 recipe_delete_element(uuid,integer,uuid),recipe_add_dependency(uuid,integer,uuid,uuid),
 recipe_delete_dependency(uuid,integer,uuid) FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0102: versiegebonden parameters en vijf afzonderlijke voorwaarden (#111, D89 T09).
SET search_path = fabriek, public;

CREATE TABLE recipe_parameter (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    procedural_element_id uuid NOT NULL,
    code text NOT NULL CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
    name text NOT NULL CHECK (name ~ '[^[:space:]]' AND length(name)<=250),
    data_type text NOT NULL CHECK (data_type IN ('decimal','integer','boolean','text')),
    unit text CHECK (unit IS NULL OR (unit ~ '[^[:space:]]' AND length(unit)<=40)),
    frequency text NOT NULL CHECK (frequency ~ '[^[:space:]]'),
    required boolean NOT NULL,
    responsible_activity text NOT NULL CHECK (responsible_activity ~ '[^[:space:]]'),
    critical boolean NOT NULL,
    UNIQUE (recipe_version_id,id),
    UNIQUE (recipe_version_id,id,data_type),
    UNIQUE (recipe_version_id,code),
    FOREIGN KEY (recipe_version_id,procedural_element_id)
      REFERENCES recipe_procedural_element(recipe_version_id,id),
    CHECK (data_type IN ('decimal','integer') OR unit IS NULL)
);

-- Doelwaarde is een afzonderlijk getal, niet een impliciete onder-/bovengrens.
-- De overige categorieën zijn onafhankelijk en mogen eenzijdig begrensd zijn.
-- Geen stilzwijgende omzetting naar procenten of afgeleide SPC-grenzen.
CREATE TABLE recipe_parameter_limit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL,
    parameter_id uuid NOT NULL,
    data_type text NOT NULL CHECK (data_type IN ('decimal','integer')),
    category text NOT NULL CHECK (category IN ('target','operating_tolerance','process_limit','specification_limit','statistical_control_limit')),
    target_value numeric,
    lower_value numeric,
    upper_value numeric,
    FOREIGN KEY (recipe_version_id,parameter_id,data_type)
      REFERENCES recipe_parameter(recipe_version_id,id,data_type),
    UNIQUE (recipe_version_id,parameter_id,category),
    CHECK (
      (category='target' AND target_value IS NOT NULL AND lower_value IS NULL AND upper_value IS NULL)
      OR
      (category<>'target' AND target_value IS NULL AND (lower_value IS NOT NULL OR upper_value IS NOT NULL))
    ),
    CHECK (lower_value IS NULL OR upper_value IS NULL OR lower_value<=upper_value),
    CHECK (target_value IS NULL OR target_value NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    CHECK (lower_value IS NULL OR lower_value NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    CHECK (upper_value IS NULL OR upper_value NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    CHECK (data_type<>'integer' OR
      ((target_value IS NULL OR target_value=trunc(target_value)) AND
       (lower_value IS NULL OR lower_value=trunc(lower_value)) AND
       (upper_value IS NULL OR upper_value=trunc(upper_value))))
);

-- Serialiseer conceptinhoud per versie; bestaande procedureguard heeft
-- specifieke edge-logica en wordt daarom niet hergebruikt voor parameters.
CREATE FUNCTION recipe_parameter_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Parameteridentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   -- Eenheidswijzigingen mogen bestaande numerieke voorwaarden niet
   -- stilzwijgend een andere betekenis geven.
   IF TG_TABLE_NAME='recipe_parameter' THEN
     IF NEW.unit IS DISTINCT FROM OLD.unit AND EXISTS (
       SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND parameter_id=OLD.id
     ) THEN
       RAISE EXCEPTION 'Verwijder of herdefinieer eerst de voorwaarden bij eenheidswijziging' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_parameter_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter
 FOR EACH ROW EXECUTE FUNCTION recipe_parameter_guard();
CREATE TRIGGER recipe_parameter_limit_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_parameter_guard();
CREATE TRIGGER recipe_parameter_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_parameter
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_parameter_limit_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

REVOKE ALL ON FUNCTION recipe_parameter_guard() FROM PUBLIC;
REVOKE ALL ON recipe_parameter,recipe_parameter_limit FROM PUBLIC;
-- Nog geen runtimefuncties of tabeltoegang. Frequentie en verantwoordelijke
-- zijn voorlopig expliciete conceptlabels, geen uitgevoerde regels of grants.
-- Niet-numerieke voorwaarden, schaalbeleid en vrijgavevalidatie volgen.

COMMIT;

BEGIN;
-- Migratie 0103: referentieformule, materiaalversies en expliciet schaalbeleid (#111).
SET search_path = fabriek, public;

CREATE TABLE recipe_formula (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id),
    reference_quantity numeric NOT NULL CHECK (reference_quantity>0 AND reference_quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    reference_unit text NOT NULL CHECK (reference_unit ~ '[^[:space:]]' AND length(reference_unit)<=40),
    UNIQUE (recipe_version_id,id)
);

CREATE TABLE recipe_material_requirement (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL,
    formula_id uuid NOT NULL,
    procedural_element_id uuid,
    material_version_id uuid NOT NULL REFERENCES material_definition_version(id),
    code text NOT NULL CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
    direction text NOT NULL CHECK (direction IN ('input','output')),
    quantity numeric NOT NULL CHECK (quantity>0 AND quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    unit text NOT NULL CHECK (unit ~ '[^[:space:]]' AND length(unit)<=40),
    scaling text NOT NULL CHECK (scaling IN ('fixed','linear')),
    UNIQUE (recipe_version_id,code),
    FOREIGN KEY (recipe_version_id,formula_id) REFERENCES recipe_formula(recipe_version_id,id),
    FOREIGN KEY (recipe_version_id,procedural_element_id) REFERENCES recipe_procedural_element(recipe_version_id,id)
);

-- Een parameter is standaard vast. Alleen een expliciete schaalkeuze
-- kan een numerieke voorwaarde later laten schalen in de Control Recipe.
ALTER TABLE recipe_parameter_limit ADD COLUMN scaling text NOT NULL DEFAULT 'fixed'
 CHECK (scaling IN ('fixed','linear'));

CREATE FUNCTION recipe_formula_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; material_unit text;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Formule-identiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   IF TG_TABLE_NAME='recipe_formula' THEN
     IF (NEW.reference_quantity,NEW.reference_unit) IS DISTINCT FROM (OLD.reference_quantity,OLD.reference_unit)
        AND (EXISTS (SELECT 1 FROM recipe_material_requirement WHERE formula_id=OLD.id)
             OR EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND scaling='linear')) THEN
       RAISE EXCEPTION 'Herdefinieer eerst formulehoeveelheden en schaalbare voorwaarden bij wijziging referentiegrootte' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_material_requirement' AND TG_OP<>'DELETE' THEN
   SELECT unit INTO material_unit FROM material_definition_version WHERE id=NEW.material_version_id;
   IF NOT FOUND THEN
     RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503';
   END IF;
   IF material_unit IS NULL OR material_unit IS DISTINCT FROM NEW.unit THEN
     RAISE EXCEPTION 'Materiaaleenheid ontbreekt of wijkt af; geen impliciete conversie' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_formula' AND TG_OP='DELETE' THEN
   IF EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND scaling='linear') THEN
     RAISE EXCEPTION 'Schaalbare voorwaarden vereisen een referentieformule' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_formula_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_formula
 FOR EACH ROW EXECUTE FUNCTION recipe_formula_guard();
CREATE TRIGGER recipe_material_requirement_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_material_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_formula_guard();

CREATE FUNCTION recipe_limit_scaling_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM 1 FROM master_recipe_version WHERE id=NEW.recipe_version_id FOR UPDATE;
 IF NEW.scaling='linear' AND NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=NEW.recipe_version_id) THEN
   RAISE EXCEPTION 'Schaalbare voorwaarden vereisen een referentieformule' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_limit_scaling_guard BEFORE INSERT OR UPDATE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_limit_scaling_guard();

CREATE TRIGGER recipe_formula_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_formula
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_material_requirement_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_material_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

REVOKE ALL ON FUNCTION recipe_formula_guard(),recipe_limit_scaling_guard() FROM PUBLIC;
REVOKE ALL ON recipe_formula,recipe_material_requirement FROM PUBLIC;
-- Geen automatisch schalen tijdens uitvoering, geen eenhedenconverter,
-- geen veronderstelde massabalans of verplichte opbrengst. Conceptbeheer volgt.

COMMIT;

BEGIN;
-- Migratie 0104: fysische dimensies, grootheden, eenheden en conversieversies (D106/#141).
SET search_path = fabriek, public;

-- SI-basisdimensies: lengte, massa, tijd, stroom, temperatuur,
-- hoeveelheid stof en lichtsterkte. Dimensionele gelijkheid alleen is
-- onvoldoende voor conversie (bv. energie/koppel of absolute/delta-temperatuur).
CREATE TABLE quantity_dimension (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    length_exp smallint NOT NULL,
    mass_exp smallint NOT NULL,
    time_exp smallint NOT NULL,
    current_exp smallint NOT NULL,
    temperature_exp smallint NOT NULL,
    amount_exp smallint NOT NULL,
    luminous_exp smallint NOT NULL,
    UNIQUE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)
);
CREATE TABLE quantity_kind (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dimension_id uuid NOT NULL REFERENCES quantity_dimension(id),
    code text NOT NULL UNIQUE CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
    name text NOT NULL CHECK (name ~ '[^[:space:]]'),
    value_semantics text NOT NULL CHECK (value_semantics IN ('ratio','absolute','difference')),
    UNIQUE (id,value_semantics)
);
CREATE TABLE measurement_unit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quantity_kind_id uuid NOT NULL REFERENCES quantity_kind(id),
    code text NOT NULL UNIQUE CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
    symbol text NOT NULL CHECK (symbol ~ '[^[:space:]]' AND length(symbol)<=40),
    name text NOT NULL CHECK (name ~ '[^[:space:]]'),
    UNIQUE (quantity_kind_id,id)
);
CREATE TABLE unit_conversion (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quantity_kind_id uuid NOT NULL REFERENCES quantity_kind(id),
    from_unit_id uuid NOT NULL,
    to_unit_id uuid NOT NULL,
    UNIQUE (from_unit_id,to_unit_id),
    UNIQUE (id,quantity_kind_id),
    FOREIGN KEY (quantity_kind_id,from_unit_id) REFERENCES measurement_unit(quantity_kind_id,id),
    FOREIGN KEY (quantity_kind_id,to_unit_id) REFERENCES measurement_unit(quantity_kind_id,id),
    CHECK (from_unit_id<>to_unit_id)
);
CREATE TABLE unit_conversion_version (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    conversion_id uuid NOT NULL,
    quantity_kind_id uuid NOT NULL,
    value_semantics text NOT NULL,
    revision integer NOT NULL CHECK (revision>0),
    factor_numerator numeric NOT NULL CHECK (factor_numerator>0 AND factor_numerator NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    factor_denominator numeric NOT NULL CHECK (factor_denominator>0 AND factor_denominator NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    additive_offset numeric NOT NULL CHECK (additive_offset NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    source_reference text NOT NULL CHECK (source_reference ~ '[^[:space:]]'),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (conversion_id,quantity_kind_id) REFERENCES unit_conversion(id,quantity_kind_id),
    FOREIGN KEY (quantity_kind_id,value_semantics) REFERENCES quantity_kind(id,value_semantics),
    UNIQUE (conversion_id,revision),
    CHECK (value_semantics='absolute' OR additive_offset=0)
);

-- Catalogusidentiteiten zijn onveranderlijk; correctie vereist nieuwe
-- definitie of conversierevisie, nooit wijziging van een historisch record.
CREATE FUNCTION unit_catalog_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Eenhedencatalogus en conversieversies zijn onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER quantity_dimension_immutable BEFORE UPDATE OR DELETE ON quantity_dimension
 FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER quantity_kind_immutable BEFORE UPDATE OR DELETE ON quantity_kind
 FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER measurement_unit_immutable BEFORE UPDATE OR DELETE ON measurement_unit
 FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER unit_conversion_immutable BEFORE UPDATE OR DELETE ON unit_conversion
 FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();
CREATE TRIGGER unit_conversion_version_immutable BEFORE UPDATE OR DELETE ON unit_conversion_version
 FOR EACH ROW EXECUTE FUNCTION unit_catalog_immutable();

CREATE TRIGGER quantity_dimension_audit AFTER INSERT ON quantity_dimension FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER quantity_kind_audit AFTER INSERT ON quantity_kind FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER measurement_unit_audit AFTER INSERT ON measurement_unit FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER unit_conversion_audit AFTER INSERT ON unit_conversion FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER unit_conversion_version_audit AFTER INSERT ON unit_conversion_version FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Verbind de nieuwe catalogus expliciet met de bestaande conceptdefinities.
-- Onbekende legacy-eenheden worden niet automatisch op basis van tekst gekoppeld.
-- Tekst blijft tijdelijk behouden voor migratie en bestaande interfaces.
ALTER TABLE material_definition_version ADD COLUMN measurement_unit_id uuid REFERENCES measurement_unit(id);
ALTER TABLE recipe_parameter ADD COLUMN measurement_unit_id uuid REFERENCES measurement_unit(id);
ALTER TABLE recipe_parameter ADD CONSTRAINT recipe_parameter_numeric_unit
 CHECK (measurement_unit_id IS NULL OR data_type IN ('decimal','integer'));
ALTER TABLE recipe_formula ADD COLUMN reference_unit_id uuid REFERENCES measurement_unit(id);
ALTER TABLE recipe_material_requirement ADD COLUMN measurement_unit_id uuid REFERENCES measurement_unit(id);

-- Voorkom tegenstrijdige tekst en cataloguskoppeling. Bij materialen blijft
-- de exacte materiaalversie leidend; andere eenheid vereist later een
-- expliciete conversiedefinitie, niet een stilzwijgende aanpassing.
CREATE FUNCTION measurement_unit_link_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE uid uuid; label text; canonical text; material_uid uuid;
BEGIN
 IF TG_TABLE_NAME='recipe_formula' THEN
   uid:=NEW.reference_unit_id;
   label:=NEW.reference_unit;
   IF TG_OP='UPDATE' THEN
     IF NEW.reference_unit_id IS DISTINCT FROM OLD.reference_unit_id AND
        (EXISTS (SELECT 1 FROM recipe_material_requirement WHERE formula_id=OLD.id)
         OR EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=OLD.recipe_version_id AND scaling='linear')) THEN
       RAISE EXCEPTION 'Herdefinieer eerst afhankelijke formulewaarden bij eenheidskoppeling' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSE
   uid:=NEW.measurement_unit_id;
   label:=NEW.unit;
   IF TG_TABLE_NAME='recipe_parameter' AND TG_OP='UPDATE' THEN
     IF NEW.measurement_unit_id IS DISTINCT FROM OLD.measurement_unit_id AND
        EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=OLD.recipe_version_id AND parameter_id=OLD.id) THEN
       RAISE EXCEPTION 'Herdefinieer eerst voorwaarden bij eenheidskoppeling' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF uid IS NOT NULL THEN
   SELECT symbol INTO canonical FROM measurement_unit WHERE id=uid;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende eenheid' USING ERRCODE='23503'; END IF;
   IF canonical IS DISTINCT FROM label THEN
     RAISE EXCEPTION 'Eenheidstekst wijkt af van catalogusdefinitie' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_material_requirement' THEN
   SELECT measurement_unit_id INTO material_uid FROM material_definition_version WHERE id=NEW.material_version_id;
   IF material_uid IS DISTINCT FROM uid THEN
     RAISE EXCEPTION 'Materiaaleenheid vereist dezelfde cataloguskoppeling' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER measurement_unit_link_guard BEFORE INSERT ON material_definition_version
 FOR EACH ROW EXECUTE FUNCTION measurement_unit_link_guard();
CREATE TRIGGER measurement_unit_link_guard BEFORE INSERT OR UPDATE ON recipe_parameter
 FOR EACH ROW EXECUTE FUNCTION measurement_unit_link_guard();
CREATE TRIGGER measurement_unit_link_guard BEFORE INSERT OR UPDATE ON recipe_formula
 FOR EACH ROW EXECUTE FUNCTION measurement_unit_link_guard();
CREATE TRIGGER measurement_unit_link_guard BEFORE INSERT OR UPDATE ON recipe_material_requirement
 FOR EACH ROW EXECUTE FUNCTION measurement_unit_link_guard();

REVOKE ALL ON FUNCTION unit_catalog_immutable(),measurement_unit_link_guard() FROM PUBLIC;
REVOKE ALL ON quantity_dimension,quantity_kind,measurement_unit,unit_conversion,unit_conversion_version FROM PUBLIC;

-- Geen standaardcatalogus, conversie-uitvoering of directe runtimewrites.
-- Persoonlijk beheer, versiecreatie, selectie van exacte conversieversies,
-- vrijgavecontrole en gecontroleerde bronmapping volgen binnen fase 2.
-- Contextafhankelijke conversies en de uitvoeringsengine volgen fase 6.

COMMIT;

BEGIN;
-- Migratie 0105: getypeerde, versiegebonden schaalregeldefinities (D106/#141).
SET search_path = fabriek, public;

-- Een regel is een conceptdefinitie binnen één MBR-revisie. Een gewijzigde
-- regel valt onder dezelfde MBR-wijzigingsteller en toekomstige vrijgavepoort.
-- Geen uitvoerbare tekst, SQL, scripts of impliciete formulekeuze.
CREATE TABLE recipe_scaling_rule (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 code text NOT NULL CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
 description text NOT NULL CHECK (description ~ '[^[:space:]]'),
 rule_kind text NOT NULL CHECK (rule_kind IN ('nonlinear','parameter_dependent','equipment_dependent')),
 output_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
 source_reference text NOT NULL CHECK (source_reference ~ '[^[:space:]]'),
 applicability text NOT NULL CHECK (applicability ~ '[^[:space:]]'),
 UNIQUE (recipe_version_id,id),
 UNIQUE (recipe_version_id,code)
);

ALTER TABLE recipe_parameter_limit ADD UNIQUE (recipe_version_id,id);
ALTER TABLE recipe_material_requirement ADD UNIQUE (recipe_version_id,id);

-- Getypeerde invoerbronnen. Een equipment-eigenschap is voorlopig een
-- expliciete vereiste, niet een verwijzing naar een nog niet bestaand asset.
CREATE TABLE recipe_scaling_input (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL,
 rule_id uuid NOT NULL,
 code text NOT NULL CHECK (code ~ '[^[:space:]]' AND length(code)<=100),
 source_kind text NOT NULL CHECK (source_kind IN ('batch_quantity','parameter','equipment_property','constant')),
 parameter_id uuid,
 equipment_property text,
 constant_value numeric,
 unit_id uuid NOT NULL REFERENCES measurement_unit(id),
 conversion_version_id uuid REFERENCES unit_conversion_version(id),
 FOREIGN KEY (recipe_version_id,rule_id) REFERENCES recipe_scaling_rule(recipe_version_id,id),
 FOREIGN KEY (recipe_version_id,parameter_id) REFERENCES recipe_parameter(recipe_version_id,id),
 UNIQUE (recipe_version_id,rule_id,code),
 CHECK (
   (source_kind='batch_quantity' AND parameter_id IS NULL AND equipment_property IS NULL AND constant_value IS NULL)
   OR (source_kind='parameter' AND parameter_id IS NOT NULL AND equipment_property IS NULL AND constant_value IS NULL)
   OR (source_kind='equipment_property' AND parameter_id IS NULL AND equipment_property IS NOT NULL AND equipment_property ~ '[^[:space:]]' AND constant_value IS NULL)
   OR (source_kind='constant' AND parameter_id IS NULL AND equipment_property IS NULL AND constant_value IS NOT NULL)
 ),
 CHECK (constant_value IS NULL OR constant_value NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
 CHECK (source_kind NOT IN ('constant','equipment_property') OR conversion_version_id IS NULL)
);

-- Voorbereide uitgaande koppeling. Fixed/linear blijven de enige
-- uitvoerbare basiskeuzes; een complexe definitie mag niet stilzwijgend
-- als fixed/linear worden geïnterpreteerd. Vrijgavepoort volgt in 2.5.
CREATE TABLE recipe_scaling_binding (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL,
 rule_id uuid NOT NULL,
 parameter_limit_id uuid,
 material_requirement_id uuid,
 FOREIGN KEY (recipe_version_id,rule_id) REFERENCES recipe_scaling_rule(recipe_version_id,id),
 FOREIGN KEY (recipe_version_id,parameter_limit_id) REFERENCES recipe_parameter_limit(recipe_version_id,id),
 FOREIGN KEY (recipe_version_id,material_requirement_id) REFERENCES recipe_material_requirement(recipe_version_id,id),
 UNIQUE (recipe_version_id,parameter_limit_id),
 UNIQUE (recipe_version_id,material_requirement_id),
 CHECK ((parameter_limit_id IS NOT NULL)::integer+(material_requirement_id IS NOT NULL)::integer=1)
);

-- Alle schrijvers in deze conceptgrafiek worden per receptversie geserialiseerd.
-- De bestaande parameter/formuleguards blijven van kracht.
CREATE FUNCTION recipe_scaling_graph_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; source_unit uuid; output_unit uuid; conv_from uuid; conv_to uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Schaalregelidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   IF TG_TABLE_NAME='recipe_scaling_rule' THEN
     IF NEW.output_unit_id IS DISTINCT FROM OLD.output_unit_id AND EXISTS (
       SELECT 1 FROM recipe_scaling_binding WHERE rule_id=OLD.id
     ) THEN
       RAISE EXCEPTION 'Verwijder eerst de uitvoerkoppelingen bij eenheidswijziging' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='recipe_scaling_input' THEN
   IF NEW.source_kind='batch_quantity' THEN
     SELECT reference_unit_id INTO source_unit FROM recipe_formula WHERE recipe_version_id=v;
   ELSIF NEW.source_kind='parameter' THEN
     SELECT measurement_unit_id INTO source_unit FROM recipe_parameter
       WHERE recipe_version_id=v AND id=NEW.parameter_id AND data_type IN ('decimal','integer');
   ELSE
     source_unit:=NEW.unit_id;
   END IF;
   IF source_unit IS NULL THEN
     RAISE EXCEPTION 'Schaalinvoer vereist een bekende numerieke bron en cataloguseenheid' USING ERRCODE='23514';
   END IF;
   IF NEW.conversion_version_id IS NULL THEN
     IF source_unit IS DISTINCT FROM NEW.unit_id THEN
       RAISE EXCEPTION 'Expliciete conversieversie vereist voor schaalinvoer' USING ERRCODE='23514';
     END IF;
   ELSE
     SELECT c.from_unit_id,c.to_unit_id INTO conv_from,conv_to
       FROM unit_conversion_version cv JOIN unit_conversion c ON c.id=cv.conversion_id
       WHERE cv.id=NEW.conversion_version_id;
     IF conv_from IS DISTINCT FROM source_unit OR conv_to IS DISTINCT FROM NEW.unit_id THEN
       RAISE EXCEPTION 'Conversieversie past niet bij schaalinvoer' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='recipe_scaling_binding' THEN
   SELECT output_unit_id INTO output_unit FROM recipe_scaling_rule WHERE recipe_version_id=v AND id=NEW.rule_id;
   IF NEW.parameter_limit_id IS NOT NULL THEN
     SELECT p.measurement_unit_id INTO source_unit FROM recipe_parameter_limit l JOIN recipe_parameter p
       ON p.recipe_version_id=l.recipe_version_id AND p.id=l.parameter_id
       WHERE l.recipe_version_id=v AND l.id=NEW.parameter_limit_id;
   ELSE
     SELECT measurement_unit_id INTO source_unit FROM recipe_material_requirement
       WHERE recipe_version_id=v AND id=NEW.material_requirement_id;
   END IF;
   IF source_unit IS NULL OR source_unit IS DISTINCT FROM output_unit THEN
     RAISE EXCEPTION 'Schaaluitvoer vereist dezelfde bekende cataloguseenheid als doel' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

CREATE TRIGGER recipe_scaling_rule_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_graph_guard();
CREATE TRIGGER recipe_scaling_input_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_input
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_graph_guard();
CREATE TRIGGER recipe_scaling_binding_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_binding
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_graph_guard();

-- Conservatief conceptmodel: voorkom zelfafhankelijkheid en cycli tussen
-- regeluitvoer (parameter) en andere parameterinvoer. Alleen structurele
-- validatie, geen berekening of evaluatie van gebruikersformules.
CREATE FUNCTION recipe_scaling_check_cycles() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 IF EXISTS (
   WITH RECURSIVE edges(a,b) AS (
     SELECT b.rule_id,i.rule_id
       FROM recipe_scaling_binding b
       JOIN recipe_parameter_limit l ON l.recipe_version_id=b.recipe_version_id AND l.id=b.parameter_limit_id
       JOIN recipe_scaling_input i ON i.recipe_version_id=b.recipe_version_id AND i.parameter_id=l.parameter_id
       WHERE b.recipe_version_id=v AND i.source_kind='parameter'
   ), reach(a,b) AS (
     SELECT a,b FROM edges UNION SELECT r.a,e.b FROM reach r JOIN edges e ON e.a=r.b
   ) SELECT 1 FROM reach WHERE a=b
 ) THEN
   RAISE EXCEPTION 'Circulaire afhankelijkheid in schaalregels' USING ERRCODE='23514';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_scaling_input_cycles AFTER INSERT OR UPDATE ON recipe_scaling_input
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_check_cycles();
CREATE TRIGGER recipe_scaling_binding_cycles AFTER INSERT OR UPDATE ON recipe_scaling_binding
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_check_cycles();

-- Voorkom dat bestaande bronnen/targets hun fysische betekenis verliezen.
CREATE FUNCTION recipe_scaling_source_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=OLD.recipe_version_id;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_TABLE_NAME='recipe_formula' THEN
   IF EXISTS (SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=v AND source_kind='batch_quantity') THEN
     IF TG_OP='DELETE' THEN
       RAISE EXCEPTION 'Referentieformule is schaalinvoer' USING ERRCODE='23514';
     ELSIF (NEW.reference_quantity,NEW.reference_unit,NEW.reference_unit_id) IS DISTINCT FROM
       (OLD.reference_quantity,OLD.reference_unit,OLD.reference_unit_id) THEN
       RAISE EXCEPTION 'Herdefinieer eerst schaalinvoer bij wijziging referentieformule' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='recipe_parameter' THEN
   IF (NEW.data_type,NEW.unit,NEW.measurement_unit_id) IS DISTINCT FROM
      (OLD.data_type,OLD.unit,OLD.measurement_unit_id) AND (
      EXISTS (SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=v AND parameter_id=OLD.id)
      OR EXISTS (SELECT 1 FROM recipe_scaling_binding b JOIN recipe_parameter_limit l
        ON l.recipe_version_id=b.recipe_version_id AND l.id=b.parameter_limit_id
        WHERE l.recipe_version_id=v AND l.parameter_id=OLD.id)
   ) THEN
     RAISE EXCEPTION 'Herdefinieer eerst gekoppelde schaalregels bij parameterwijziging' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_parameter_limit' THEN
   IF NEW.parameter_id IS DISTINCT FROM OLD.parameter_id AND EXISTS (
     SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=v AND parameter_limit_id=OLD.id
   ) THEN
     RAISE EXCEPTION 'Gekoppelde schaaluitvoer kan niet naar andere parameter' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_material_requirement' THEN
   IF (NEW.unit,NEW.measurement_unit_id) IS DISTINCT FROM (OLD.unit,OLD.measurement_unit_id) AND EXISTS (
     SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=v AND material_requirement_id=OLD.id
   ) THEN
     RAISE EXCEPTION 'Herdefinieer eerst gekoppelde schaaluitvoer bij materiaaleenheidswijziging' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_formula_scaling_source_guard BEFORE UPDATE OR DELETE ON recipe_formula
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_source_guard();
CREATE TRIGGER recipe_parameter_scaling_source_guard BEFORE UPDATE ON recipe_parameter
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_source_guard();
CREATE TRIGGER recipe_limit_scaling_source_guard BEFORE UPDATE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_source_guard();
CREATE TRIGGER recipe_material_scaling_source_guard BEFORE UPDATE ON recipe_material_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_source_guard();

CREATE TRIGGER recipe_scaling_rule_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_scaling_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_scaling_input_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_scaling_input
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_scaling_binding_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_scaling_binding
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

REVOKE ALL ON FUNCTION recipe_scaling_graph_guard(),recipe_scaling_check_cycles(),recipe_scaling_source_guard() FROM PUBLIC;
REVOKE ALL ON recipe_scaling_rule,recipe_scaling_input,recipe_scaling_binding FROM PUBLIC;
-- Complexe regels zijn hier uitsluitend conceptmetadata. De ontbrekende
-- getypeerde formuledefinitie, validatie en vrijgaveblokkade moeten vóór
-- formele fase-2-acceptatie worden ingevuld. Evaluatie pas in fase 6.

COMMIT;

BEGIN;
-- Migratie 0106: receptgebonden middelen-, personeels- en registratievereisten (#111).
SET search_path = fabriek, public;

-- Voorlopig expliciete equipmentklasse-eis; definitieve resourcecatalogus
-- en fysieke toewijzing volgen fase 4. Geen verwijzing naar een legacy-pc.
CREATE TABLE recipe_equipment_requirement (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 procedural_element_id uuid NOT NULL,
 code text NOT NULL CHECK (code ~ '[^[:space:]]'),
 equipment_class_code text NOT NULL CHECK (equipment_class_code ~ '[^[:space:]]'),
 description text NOT NULL CHECK (description ~ '[^[:space:]]'),
 required_count integer NOT NULL CHECK (required_count>0),
 minimum_capacity numeric,
 capacity_unit_id uuid REFERENCES measurement_unit(id),
 FOREIGN KEY (recipe_version_id,procedural_element_id) REFERENCES recipe_procedural_element(recipe_version_id,id),
 UNIQUE (recipe_version_id,code),
 CHECK ((minimum_capacity IS NULL)=(capacity_unit_id IS NULL)),
 CHECK (minimum_capacity IS NULL OR (minimum_capacity>0 AND minimum_capacity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)))
);

-- Een kwalificatie-eis is geen toekenning van een kwalificatie of permission.
-- Bewaar de omschrijving bij de receptversie; definitieve kwalificatiecontrole
-- vindt plaats bij toewijzing en uitvoering.
CREATE TABLE recipe_personnel_requirement (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 procedural_element_id uuid NOT NULL,
 code text NOT NULL CHECK (code ~ '[^[:space:]]'),
 qualification_code text NOT NULL REFERENCES qualification(code),
 qualification_description text NOT NULL CHECK (qualification_description ~ '[^[:space:]]'),
 required_count integer NOT NULL CHECK (required_count>0),
 FOREIGN KEY (recipe_version_id,procedural_element_id) REFERENCES recipe_procedural_element(recipe_version_id,id),
 UNIQUE (recipe_version_id,code),
 UNIQUE (recipe_version_id,procedural_element_id,qualification_code)
);

CREATE TABLE recipe_instruction (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 procedural_element_id uuid NOT NULL,
 code text NOT NULL CHECK (code ~ '[^[:space:]]'),
 position integer NOT NULL CHECK (position>0),
 instruction_text text NOT NULL CHECK (instruction_text ~ '[^[:space:]]'),
 confirmation_required boolean NOT NULL,
 FOREIGN KEY (recipe_version_id,procedural_element_id) REFERENCES recipe_procedural_element(recipe_version_id,id),
 UNIQUE (recipe_version_id,code),
 UNIQUE (recipe_version_id,procedural_element_id,position)
);

-- Kwaliteitseis verwijst naar de exacte versiegebonden specificatiegrens
-- binnen het MBR, niet naar een dynamische 'laatste' PoC-specificatie.
-- Een afzonderlijke definitieve kwaliteitscatalogus volgt waar nodig;
-- bronmapping van oude specificaties onder #113, geen verzonnen historie.
CREATE TABLE recipe_specification_link (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 parameter_limit_id uuid NOT NULL,
 code text NOT NULL CHECK (code ~ '[^[:space:]]'),
 description text NOT NULL CHECK (description ~ '[^[:space:]]'),
 FOREIGN KEY (recipe_version_id,parameter_limit_id) REFERENCES recipe_parameter_limit(recipe_version_id,id),
 UNIQUE (recipe_version_id,code),
 UNIQUE (recipe_version_id,parameter_limit_id)
);

CREATE FUNCTION recipe_requirement_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; expected_description text;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Receptvereiste-identiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='recipe_personnel_requirement' THEN
   SELECT description INTO expected_description FROM qualification WHERE code=NEW.qualification_code FOR SHARE;
   IF NOT FOUND OR expected_description IS DISTINCT FROM NEW.qualification_description THEN
     RAISE EXCEPTION 'Kwalificatie-eis vereist exacte bekende kwalificatieomschrijving' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_specification_link' THEN
   IF NOT EXISTS (
     SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND id=NEW.parameter_limit_id AND category='specification_limit'
   ) THEN
     RAISE EXCEPTION 'Kwaliteitseis vereist een specificatiegrens in dezelfde receptversie' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

-- Een grens mag niet van categorie veranderen zolang een kwaliteitseis
-- naar die grens verwijst. Receptversie en scope worden elders beschermd.
CREATE FUNCTION recipe_specification_category_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
 IF NEW.category IS DISTINCT FROM OLD.category AND EXISTS (
   SELECT 1 FROM recipe_specification_link WHERE recipe_version_id=OLD.recipe_version_id AND parameter_limit_id=OLD.id
 ) THEN
   RAISE EXCEPTION 'Gekoppelde kwaliteitseis vereist specificatiegrens' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_specification_category_guard BEFORE UPDATE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_specification_category_guard();

CREATE TRIGGER recipe_equipment_requirement_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_equipment_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_requirement_guard();
CREATE TRIGGER recipe_equipment_requirement_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_equipment_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_personnel_requirement_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_personnel_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_requirement_guard();
CREATE TRIGGER recipe_personnel_requirement_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_personnel_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_instruction_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_instruction
 FOR EACH ROW EXECUTE FUNCTION recipe_requirement_guard();
CREATE TRIGGER recipe_instruction_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_instruction
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_specification_link_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_specification_link
 FOR EACH ROW EXECUTE FUNCTION recipe_requirement_guard();
CREATE TRIGGER recipe_specification_link_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_specification_link
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

REVOKE ALL ON FUNCTION recipe_requirement_guard(),recipe_specification_category_guard() FROM PUBLIC;
REVOKE ALL ON recipe_equipment_requirement,recipe_personnel_requirement,recipe_instruction,recipe_specification_link FROM PUBLIC;
-- Geen runtimewrites, fysieke toewijzingen, kwalificatietoekenning,
-- kwaliteitsvrijgave of uitvoeringsregistraties. Equipmentklasse en
-- kwalificatiebetekenis vereisen latere gecontroleerde resourcevalidatie.

COMMIT;

BEGIN;
-- Migratie 0107: versiegebonden lotnorm en expliciete incompatibiliteit (D89 R07/R08).
SET search_path = fabriek, public;

-- Geen standaard vier batches. De norm is expliciete receptinhoud.
-- Afwijkingsreden altijd verplicht bij uitvoering; deze vlag bepaalt
-- uitsluitend of daarnaast onafhankelijke goedkeuring vereist is.
CREATE TABLE recipe_lot_rule (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id),
 nominal_batch_count integer NOT NULL CHECK (nominal_batch_count BETWEEN 1 AND 50),
 deviation_approval_required boolean NOT NULL,
 deviation_reason_required boolean NOT NULL DEFAULT true CHECK (deviation_reason_required)
);

-- Incompatibiliteit is een verbod vanuit één exacte MBR-revisie naar
-- een andere. Bij lotvorming geldt een verbod in ELKE richting.
-- De eigenaar van de regel is de eerste revisie; een nieuw concept kan
-- een oudere versie uitsluiten zonder die oudere versie te muteren.
CREATE TABLE recipe_compatibility_rule (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 other_recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 reason text NOT NULL CHECK (reason ~ '[^[:space:]]'),
 UNIQUE (recipe_version_id,other_recipe_version_id),
 CHECK (recipe_version_id<>other_recipe_version_id)
);

CREATE FUNCTION recipe_lot_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; p uuid; other_p uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Lotregelidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='recipe_compatibility_rule' THEN
   SELECT r.product_id INTO p FROM master_recipe_version x JOIN master_recipe r ON r.id=x.master_recipe_id WHERE x.id=v;
   SELECT r.product_id INTO other_p FROM master_recipe_version x JOIN master_recipe r ON r.id=x.master_recipe_id WHERE x.id=NEW.other_recipe_version_id;
   IF p IS NULL OR other_p IS NULL OR p IS DISTINCT FROM other_p THEN
     RAISE EXCEPTION 'Incompatibiliteitsregel vereist twee receptversies van hetzelfde product' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

CREATE TRIGGER recipe_lot_rule_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_lot_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_lot_guard();
CREATE TRIGGER recipe_compatibility_rule_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_compatibility_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_lot_guard();
CREATE TRIGGER recipe_lot_rule_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_lot_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_compatibility_rule_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_compatibility_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

REVOKE ALL ON FUNCTION recipe_lot_guard() FROM PUBLIC;
REVOKE ALL ON recipe_lot_rule,recipe_compatibility_rule FROM PUBLIC;

-- Geen lotcreatie, dispatch, goedkeuringshandeling of wijziging van
-- historische loten. Vrijgavepoort en persoonlijke conceptmutaties volgen.
-- Verschillende nominale normen bij gemengde revisies vereisen later
-- expliciete keuze en vastlegging in het lot-Control Recipe; geen
-- impliciete keuze voor de eerste, laatste of grootste norm.

COMMIT;

BEGIN;
-- Migratie 0108: persoonlijk, productgebonden parameter- en formulebeheer (#111/#141).
SET search_path = fabriek, public;

-- Alle conceptmutaties gebruiken dezelfde lock, actuele bevoegdheid en
-- verwachte change_no als procedure en header. Geen dynamische SQL.
CREATE OR REPLACE FUNCTION recipe_draft_actor(p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF p_product IS NULL OR authorization_permits(actor,'recipe.draft.manage',NULL,p_product,NULL) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-receptbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

CREATE FUNCTION recipe_content_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'parameters',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'parameter_limits',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'formulas',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'material_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

CREATE FUNCTION recipe_save_parameter(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_name text,p_data_type text,p_unit text,p_frequency text,p_required boolean,p_responsible_activity text,p_critical boolean,p_measurement_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id)
   VALUES(p_version,p_procedural_element_id,p_code,p_name,p_data_type,p_unit,p_frequency,p_required,p_responsible_activity,p_critical,p_measurement_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_parameter SET procedural_element_id=p_procedural_element_id,code=p_code,name=p_name,data_type=p_data_type,unit=p_unit,frequency=p_frequency,required=p_required,responsible_activity=p_responsible_activity,critical=p_critical,measurement_unit_id=p_measurement_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_parameter(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_parameter WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_parameter_limit(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_data_type text,p_category text,p_target_value numeric,p_lower_value numeric,p_upper_value numeric,p_scaling text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value,scaling)
   VALUES(p_version,p_parameter_id,p_data_type,p_category,p_target_value,p_lower_value,p_upper_value,p_scaling) RETURNING id INTO target;
 ELSE
   UPDATE recipe_parameter_limit SET parameter_id=p_parameter_id,data_type=p_data_type,category=p_category,target_value=p_target_value,lower_value=p_lower_value,upper_value=p_upper_value,scaling=p_scaling
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_parameter_limit(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_parameter_limit WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_formula(p_version uuid,p_expected integer,p_id uuid,p_reference_quantity numeric,p_reference_unit text,p_reference_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id)
   VALUES(p_version,p_reference_quantity,p_reference_unit,p_reference_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_formula SET reference_quantity=p_reference_quantity,reference_unit=p_reference_unit,reference_unit_id=p_reference_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_formula(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_formula WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_material_requirement(p_version uuid,p_expected integer,p_id uuid,p_formula_id uuid,p_procedural_element_id uuid,p_material_version_id uuid,p_code text,p_direction text,p_quantity numeric,p_unit text,p_scaling text,p_measurement_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id)
   VALUES(p_version,p_formula_id,p_procedural_element_id,p_material_version_id,p_code,p_direction,p_quantity,p_unit,p_scaling,p_measurement_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_material_requirement SET formula_id=p_formula_id,procedural_element_id=p_procedural_element_id,material_version_id=p_material_version_id,code=p_code,direction=p_direction,quantity=p_quantity,unit=p_unit,scaling=p_scaling,measurement_unit_id=p_measurement_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_material_requirement(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_material_requirement WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_content_list(uuid),
 recipe_save_parameter(uuid,integer,uuid,uuid,text,text,text,text,text,boolean,text,boolean,uuid),
 recipe_delete_parameter(uuid,integer,uuid),
 recipe_save_parameter_limit(uuid,integer,uuid,uuid,text,text,numeric,numeric,numeric,text),
 recipe_delete_parameter_limit(uuid,integer,uuid),
 recipe_save_formula(uuid,integer,uuid,numeric,text,uuid),
 recipe_delete_formula(uuid,integer,uuid),
 recipe_save_material_requirement(uuid,integer,uuid,uuid,uuid,uuid,text,text,numeric,text,text,uuid),
 recipe_delete_material_requirement(uuid,integer,uuid) FROM PUBLIC;

COMMIT;

BEGIN;
-- Migratie 0109: persoonlijk conceptbeheer van receptvereisten en lotregels (#111).
SET search_path = fabriek, public;

CREATE FUNCTION recipe_requirements_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'equipment_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'personnel_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'instructions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'specification_links',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'compatibility_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

CREATE FUNCTION recipe_save_equipment_requirement(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_equipment_class_code text,p_description text,p_required_count integer,p_minimum_capacity numeric,p_capacity_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count,minimum_capacity,capacity_unit_id)
   VALUES(p_version,p_procedural_element_id,p_code,p_equipment_class_code,p_description,p_required_count,p_minimum_capacity,p_capacity_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_equipment_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,equipment_class_code=p_equipment_class_code,description=p_description,required_count=p_required_count,minimum_capacity=p_minimum_capacity,capacity_unit_id=p_capacity_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_equipment_requirement(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_equipment_requirement WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_personnel_requirement(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_qualification_code text,p_required_count integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; q_description text;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT description INTO q_description FROM qualification WHERE code=p_qualification_code FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende kwalificatie' USING ERRCODE='23503'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,required_count,qualification_description)
   VALUES(p_version,p_procedural_element_id,p_code,p_qualification_code,p_required_count,q_description) RETURNING id INTO target;
 ELSE
   UPDATE recipe_personnel_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,qualification_code=p_qualification_code,required_count=p_required_count,qualification_description=q_description
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_personnel_requirement(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_personnel_requirement WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_instruction(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_position integer,p_instruction_text text,p_confirmation_required boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required)
   VALUES(p_version,p_procedural_element_id,p_code,p_position,p_instruction_text,p_confirmation_required) RETURNING id INTO target;
 ELSE
   UPDATE recipe_instruction SET procedural_element_id=p_procedural_element_id,code=p_code,position=p_position,instruction_text=p_instruction_text,confirmation_required=p_confirmation_required
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_instruction(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_instruction WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_specification_link(p_version uuid,p_expected integer,p_id uuid,p_parameter_limit_id uuid,p_code text,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_specification_link(recipe_version_id,parameter_limit_id,code,description)
   VALUES(p_version,p_parameter_limit_id,p_code,p_description) RETURNING id INTO target;
 ELSE
   UPDATE recipe_specification_link SET parameter_limit_id=p_parameter_limit_id,code=p_code,description=p_description
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_specification_link(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_specification_link WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_lot_rule(p_version uuid,p_expected integer,p_id uuid,p_nominal_batch_count integer,p_deviation_approval_required boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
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
END $$;

CREATE FUNCTION recipe_delete_lot_rule(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_lot_rule WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_compatibility_rule(p_version uuid,p_expected integer,p_id uuid,p_other_recipe_version_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_compatibility_rule(recipe_version_id,other_recipe_version_id,reason)
   VALUES(p_version,p_other_recipe_version_id,p_reason) RETURNING id INTO target;
 ELSE
   UPDATE recipe_compatibility_rule SET other_recipe_version_id=p_other_recipe_version_id,reason=p_reason
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_compatibility_rule(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_compatibility_rule WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_requirements_list(uuid),
 recipe_save_equipment_requirement(uuid,integer,uuid,uuid,text,text,text,integer,numeric,uuid),
 recipe_delete_equipment_requirement(uuid,integer,uuid),
 recipe_save_personnel_requirement(uuid,integer,uuid,uuid,text,text,integer),
 recipe_delete_personnel_requirement(uuid,integer,uuid),
 recipe_save_instruction(uuid,integer,uuid,uuid,text,integer,text,boolean),
 recipe_delete_instruction(uuid,integer,uuid),
 recipe_save_specification_link(uuid,integer,uuid,uuid,text,text),
 recipe_delete_specification_link(uuid,integer,uuid),
 recipe_save_lot_rule(uuid,integer,uuid,integer,boolean),
 recipe_delete_lot_rule(uuid,integer,uuid),
 recipe_save_compatibility_rule(uuid,integer,uuid,uuid,text),
 recipe_delete_compatibility_rule(uuid,integer,uuid) FROM PUBLIC;

-- Migratie 0110: persoonlijk beheer van de gedeelde eenhedencatalogus (D106/#141).
SET search_path = fabriek, public;

-- Gedeelde catalogus: hergebruik de bestaande globale materiaalbeheerbevoegdheid.
-- Productspecifieke grants geven geen schrijfrecht op gedeelde definities.
-- Geen impliciete conversie, vrijgave of rekenengine; bestaande records blijven onveranderlijk.

CREATE FUNCTION unit_catalog_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM material_manage_actor();
 RETURN jsonb_build_object(
 'dimensions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM quantity_dimension x),'[]'::jsonb),
 'quantity_kinds',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM quantity_kind x),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM measurement_unit x),'[]'::jsonb),
 'conversions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM unit_conversion x),'[]'::jsonb),
 'versions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.conversion_id,x.revision) FROM unit_conversion_version x),'[]'::jsonb));
END $$;

CREATE FUNCTION unit_catalog_create_dimension(p_length smallint,p_mass smallint,p_time smallint,p_current smallint,p_temperature smallint,p_amount smallint,p_luminous smallint) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)
 VALUES(p_length,p_mass,p_time,p_current,p_temperature,p_amount,p_luminous) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION unit_catalog_create_kind(p_dimension uuid,p_code text,p_name text,p_semantics text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES(p_dimension,p_code,p_name,p_semantics) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION unit_catalog_create_unit(p_kind uuid,p_code text,p_symbol text,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
 PERFORM material_manage_actor();
 INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES(p_kind,p_code,p_symbol,p_name) RETURNING id INTO target;
 RETURN target;
END $$;

CREATE FUNCTION unit_catalog_create_conversion(p_from uuid,p_to uuid,p_numerator numeric,p_denominator numeric,p_offset numeric,p_source text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; kind uuid; semantics text;
BEGIN
 actor:=material_manage_actor();
 SELECT u.quantity_kind_id,k.value_semantics INTO kind,semantics FROM measurement_unit u JOIN quantity_kind k ON k.id=u.quantity_kind_id WHERE u.id=p_from;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende broneenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO unit_conversion(quantity_kind_id,from_unit_id,to_unit_id) VALUES(kind,p_from,p_to) RETURNING id INTO target;
 INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by)
 VALUES(target,kind,semantics,1,p_numerator,p_denominator,p_offset,p_source,actor);
 RETURN target;
END $$;

CREATE FUNCTION unit_catalog_append_conversion(p_conversion uuid,p_expected integer,p_numerator numeric,p_denominator numeric,p_offset numeric,p_source text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; kind uuid; semantics text; current_revision integer;
BEGIN
 actor:=material_manage_actor();
 SELECT c.quantity_kind_id,k.value_semantics INTO kind,semantics FROM unit_conversion c JOIN quantity_kind k ON k.id=c.quantity_kind_id WHERE c.id=p_conversion FOR UPDATE OF c;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende conversie' USING ERRCODE='23503'; END IF;
 SELECT max(revision) INTO current_revision FROM unit_conversion_version WHERE conversion_id=p_conversion;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'Conversierevisie is gewijzigd' USING ERRCODE='40001'; END IF;
 INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by)
 VALUES(p_conversion,kind,semantics,current_revision+1,p_numerator,p_denominator,p_offset,p_source,actor) RETURNING id INTO target;
 RETURN target;
END $$;

REVOKE ALL ON FUNCTION unit_catalog_list(),
 unit_catalog_create_dimension(smallint,smallint,smallint,smallint,smallint,smallint,smallint),
 unit_catalog_create_kind(uuid,text,text,text),
 unit_catalog_create_unit(uuid,text,text,text),
 unit_catalog_create_conversion(uuid,uuid,numeric,numeric,numeric,text),
 unit_catalog_append_conversion(uuid,integer,numeric,numeric,numeric,text) FROM PUBLIC;

-- Migratie 0111: persoonlijk conceptbeheer van schaalregels (D106/#141).
SET search_path = fabriek, public;

-- Geen evaluatie of formule-engine. Alle wijzigingen vallen onder dezelfde
-- productscope, conceptlock en teller als de andere MBR-onderdelen.
CREATE FUNCTION recipe_scaling_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'inputs',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'bindings',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

CREATE FUNCTION recipe_save_scaling_rule(p_version uuid,p_expected integer,p_id uuid,p_code text,p_description text,p_rule_kind text,p_output_unit_id uuid,p_source_reference text,p_applicability text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability)
   VALUES(p_version,p_code,p_description,p_rule_kind,p_output_unit_id,p_source_reference,p_applicability) RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_rule SET code=p_code,description=p_description,rule_kind=p_rule_kind,output_unit_id=p_output_unit_id,source_reference=p_source_reference,applicability=p_applicability
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_scaling_rule(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_scaling_rule WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_scaling_input(p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,p_source_kind text,p_parameter_id uuid,p_equipment_property text,p_constant_value numeric,p_unit_id uuid,p_conversion_version_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,parameter_id,equipment_property,constant_value,unit_id,conversion_version_id)
   VALUES(p_version,p_rule_id,p_code,p_source_kind,p_parameter_id,p_equipment_property,p_constant_value,p_unit_id,p_conversion_version_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind=p_source_kind,parameter_id=p_parameter_id,equipment_property=p_equipment_property,constant_value=p_constant_value,unit_id=p_unit_id,conversion_version_id=p_conversion_version_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_scaling_input(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_scaling_input WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_scaling_binding(p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_parameter_limit_id uuid,p_material_requirement_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,parameter_limit_id,material_requirement_id)
   VALUES(p_version,p_rule_id,p_parameter_limit_id,p_material_requirement_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_binding SET rule_id=p_rule_id,parameter_limit_id=p_parameter_limit_id,material_requirement_id=p_material_requirement_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_scaling_binding(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_scaling_binding WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_scaling_list(uuid),
 recipe_save_scaling_rule(uuid,integer,uuid,text,text,text,uuid,text,text),
 recipe_delete_scaling_rule(uuid,integer,uuid),
 recipe_save_scaling_input(uuid,integer,uuid,uuid,text,text,uuid,text,numeric,uuid,uuid),
 recipe_delete_scaling_input(uuid,integer,uuid),
 recipe_save_scaling_binding(uuid,integer,uuid,uuid,uuid,uuid),
 recipe_delete_scaling_binding(uuid,integer,uuid) FROM PUBLIC;

-- Migratie 0112: begrensde getypeerde schaalformuledefinities (D106/#141).
SET search_path = fabriek, public;

-- Postfix-notatie (RPN), grammatica v1. Alleen invoer-ID's en vaste
-- operatorcodes, nooit uitvoerbare tekst. Geen evaluatie in fase 2.
CREATE TABLE recipe_scaling_expression (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL,
 rule_id uuid NOT NULL,
 grammar_version integer NOT NULL DEFAULT 1 CHECK (grammar_version=1),
 tokens jsonb NOT NULL,
 UNIQUE(recipe_version_id,rule_id),
 FOREIGN KEY(recipe_version_id,rule_id) REFERENCES recipe_scaling_rule(recipe_version_id,id)
);

CREATE FUNCTION recipe_scaling_expression_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE token jsonb; op text; input_id uuid; depth integer:=0; v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_OP='UPDATE' AND (NEW.id,NEW.recipe_version_id,NEW.rule_id) IS DISTINCT FROM (OLD.id,OLD.recipe_version_id,OLD.rule_id) THEN
   RAISE EXCEPTION 'Formule-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 IF jsonb_typeof(NEW.tokens) IS DISTINCT FROM 'array' THEN
   RAISE EXCEPTION 'Schaalformule vereist een tokenlijst' USING ERRCODE='23514';
 END IF;
 IF jsonb_array_length(NEW.tokens) NOT BETWEEN 1 AND 128 THEN
   RAISE EXCEPTION 'Schaalformule vereist 1 tot 128 tokens' USING ERRCODE='23514';
 END IF;
 FOR token IN SELECT value FROM jsonb_array_elements(NEW.tokens) LOOP
   IF jsonb_typeof(token) IS DISTINCT FROM 'object' THEN
     RAISE EXCEPTION 'Ongeldig schaalformuletoken' USING ERRCODE='23514';
   END IF;
   op:=token->>'op';
   IF op='input' AND jsonb_typeof(token->'id')='string' AND token= jsonb_build_object('op','input','id',token->>'id') THEN
     BEGIN
       input_id:=(token->>'id')::uuid;
     EXCEPTION WHEN invalid_text_representation THEN
       RAISE EXCEPTION 'Ongeldige schaalinvoer-ID' USING ERRCODE='23514';
     END;
     IF NOT EXISTS (SELECT 1 FROM recipe_scaling_input i WHERE i.id=input_id AND i.recipe_version_id=v AND i.rule_id=NEW.rule_id) THEN
       RAISE EXCEPTION 'Schaalformule vereist invoer uit dezelfde regel' USING ERRCODE='23514';
     END IF;
     depth:=depth+1;
   ELSIF op IN ('add','subtract','multiply','divide','power') AND token=jsonb_build_object('op',op) THEN
     IF depth<2 THEN RAISE EXCEPTION 'Onvoldoende operanden in schaalformule' USING ERRCODE='23514'; END IF;
     depth:=depth-1;
   ELSE
     RAISE EXCEPTION 'Onbekend of ongeldig schaalformuletoken' USING ERRCODE='23514';
   END IF;
 END LOOP;
 IF depth<>1 THEN RAISE EXCEPTION 'Schaalformule vereist precies één resultaat' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_scaling_expression_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_expression
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_expression_guard();
CREATE TRIGGER recipe_scaling_expression_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_scaling_expression
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Voorkom stille herinterpretatie van bestaande formules. Verwijder
-- eerst de formule voordat invoer of uitvoereenheid wordt gewijzigd.
CREATE FUNCTION recipe_scaling_expression_dependency_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_TABLE_NAME='recipe_scaling_input' THEN
   PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
   IF EXISTS (SELECT 1 FROM recipe_scaling_expression e WHERE e.recipe_version_id=OLD.recipe_version_id AND e.rule_id=OLD.rule_id) THEN
     RAISE EXCEPTION 'Verwijder eerst de schaalformule bij wijziging van invoer' USING ERRCODE='23514';
   END IF;
 ELSE
   IF NEW.output_unit_id IS DISTINCT FROM OLD.output_unit_id AND EXISTS
     (SELECT 1 FROM recipe_scaling_expression e WHERE e.recipe_version_id=OLD.recipe_version_id AND e.rule_id=OLD.id) THEN
     RAISE EXCEPTION 'Verwijder eerst de schaalformule bij wijziging van uitvoereenheid' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_scaling_expression_input_guard BEFORE UPDATE OR DELETE ON recipe_scaling_input
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_expression_dependency_guard();
CREATE TRIGGER recipe_scaling_expression_output_guard BEFORE UPDATE ON recipe_scaling_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_expression_dependency_guard();

CREATE FUNCTION recipe_save_scaling_expression(p_version uuid,p_expected integer,p_rule uuid,p_tokens jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 INSERT INTO recipe_scaling_expression(recipe_version_id,rule_id,tokens)
 VALUES(p_version,p_rule,p_tokens)
 ON CONFLICT(recipe_version_id,rule_id) DO UPDATE SET tokens=EXCLUDED.tokens RETURNING id INTO target;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;
CREATE FUNCTION recipe_delete_scaling_expression(p_version uuid,p_expected integer,p_rule uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_scaling_expression WHERE recipe_version_id=p_version AND rule_id=p_rule;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalformule binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN current_no+1;
END $$;
CREATE OR REPLACE FUNCTION recipe_scaling_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'inputs',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'bindings',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'expressions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;
REVOKE ALL ON recipe_scaling_expression FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_scaling_expression_guard(),recipe_scaling_expression_dependency_guard(),
 recipe_save_scaling_expression(uuid,integer,uuid,jsonb),recipe_delete_scaling_expression(uuid,integer,uuid),
 recipe_scaling_list(uuid) FROM PUBLIC;
-- Alleen structurele validatie. Dimensionele/semantische formulevalidatie
-- en expliciete vrijgaveblokkade voor complexe regels blijven verplicht.

-- Migratie 0113: statische fysische validatie van schaalformules (D106/#141).
SET search_path = fabriek, public;

-- Dimensies worden afgeleid, niet door de client aangeleverd. Exacte
-- eenheidsidentiteit blijft behouden voor add/subtract. Afgeleide
-- producten/quotiënten/machten zijn uitsluitend dimensioneel bewezen;
-- eenhedenfactoren en afgeleide grootheidsemantiek vergen een aparte
-- vrijgavepoort. Geen numerieke evaluatie of impliciete conversie.
CREATE FUNCTION recipe_scaling_expression_physical_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
 token jsonb; op text; inp record; outp record;
 stack jsonb[]:=ARRAY[]::jsonb[]; n integer:=0;
 a jsonb; b jsonb; result jsonb; dims integer[]; exponent numeric;
 j integer; da integer; db integer;
BEGIN
 -- De eerdere structuurtrigger draait alfabetisch vóór deze trigger.
 FOR token IN SELECT value FROM jsonb_array_elements(NEW.tokens) LOOP
   op:=token->>'op';
   IF op='input' THEN
     SELECT u.id AS unit_id,u.symbol,k.value_semantics,
       ARRAY[d.length_exp,d.mass_exp,d.time_exp,d.current_exp,d.temperature_exp,d.amount_exp,d.luminous_exp]::integer[] AS dims,
       i.source_kind,i.constant_value
     INTO STRICT inp FROM recipe_scaling_input i
     JOIN measurement_unit u ON u.id=i.unit_id
     JOIN quantity_kind k ON k.id=u.quantity_kind_id
     JOIN quantity_dimension d ON d.id=k.dimension_id
     WHERE i.id=(token->>'id')::uuid AND i.recipe_version_id=NEW.recipe_version_id AND i.rule_id=NEW.rule_id;
     n:=n+1;
     stack[n]:=jsonb_build_object('dims',inp.dims,'unit',inp.unit_id,'semantics',inp.value_semantics,
       'exponent',CASE WHEN inp.source_kind='constant' AND inp.value_semantics='ratio'
         AND inp.dims=ARRAY[0,0,0,0,0,0,0] AND inp.symbol='1' THEN inp.constant_value END);
   ELSE
     a:=stack[n-1]; b:=stack[n]; dims:=ARRAY[]::integer[];
     IF a->>'semantics'='absolute' OR b->>'semantics'='absolute' THEN
       RAISE EXCEPTION 'Absolute grootheden vereisen expliciete rekenregels' USING ERRCODE='23514';
     END IF;
     IF op IN ('add','subtract') THEN
       IF a->'dims' IS DISTINCT FROM b->'dims' OR a->>'unit' IS NULL
          OR a->>'unit' IS DISTINCT FROM b->>'unit' OR a->>'semantics' IS DISTINCT FROM b->>'semantics' THEN
         RAISE EXCEPTION 'Optellen/aftrekken vereist dezelfde bewezen eenheid en grootheid' USING ERRCODE='23514';
       END IF;
       result:=a-'exponent';
     ELSE
       IF a->>'semantics' <> 'ratio' OR b->>'semantics' <> 'ratio' THEN
         RAISE EXCEPTION 'Product, quotient of macht vereist ratio-grootheden' USING ERRCODE='23514';
       END IF;
       IF op='power' THEN
         exponent:=(b->>'exponent')::numeric;
         IF exponent IS NULL OR exponent<>trunc(exponent) OR exponent NOT BETWEEN -16 AND 16 THEN
           RAISE EXCEPTION 'Macht vereist een expliciete dimensieloze gehele constante in eenheid 1 (-16..16)' USING ERRCODE='23514';
         END IF;
       END IF;
       FOR j IN 0..6 LOOP
         da:=(a->'dims'->>j)::integer; db:=(b->'dims'->>j)::integer;
         IF op='multiply' THEN dims:=array_append(dims,da+db);
         ELSIF op='divide' THEN dims:=array_append(dims,da-db);
         ELSIF op='power' THEN dims:=array_append(dims,da*exponent::integer);
         ELSE RAISE EXCEPTION 'Onbekende fysische operator' USING ERRCODE='23514';
         END IF;
         IF dims[j+1] NOT BETWEEN -32768 AND 32767 THEN
           RAISE EXCEPTION 'Afgeleide dimensie buiten catalogusbereik' USING ERRCODE='23514';
         END IF;
       END LOOP;
       result:=jsonb_build_object('dims',dims,'unit',NULL::uuid,'semantics','ratio');
     END IF;
     n:=n-1;
     stack[n]:=result;
   END IF;
 END LOOP;
 SELECT u.id AS unit_id,k.value_semantics,
   ARRAY[d.length_exp,d.mass_exp,d.time_exp,d.current_exp,d.temperature_exp,d.amount_exp,d.luminous_exp]::integer[] AS dims
 INTO STRICT outp FROM recipe_scaling_rule r
 JOIN measurement_unit u ON u.id=r.output_unit_id
 JOIN quantity_kind k ON k.id=u.quantity_kind_id
 JOIN quantity_dimension d ON d.id=k.dimension_id
 WHERE r.recipe_version_id=NEW.recipe_version_id AND r.id=NEW.rule_id;
 result:=stack[1];
 IF result->'dims' IS DISTINCT FROM to_jsonb(outp.dims)
   OR result->>'semantics' IS DISTINCT FROM outp.value_semantics
   OR (result->>'unit' IS NOT NULL AND (result->>'unit')::uuid IS DISTINCT FROM outp.unit_id) THEN
   RAISE EXCEPTION 'Schaalformule past niet bij dimensie, semantiek of exacte uitvoereenheid' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_scaling_expression_physical_guard BEFORE INSERT OR UPDATE ON recipe_scaling_expression
 FOR EACH ROW EXECUTE FUNCTION recipe_scaling_expression_physical_guard();

-- Bestaande concepten worden niet stilzwijgend als fysisch gevalideerd beschouwd.
-- Vóór pilot is geen migratie van formuleconcepten voorzien; blokkeer
-- een niet-lege installatie voor gecontroleerde herbeoordeling.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM recipe_scaling_expression) THEN
   RAISE EXCEPTION 'Bestaande schaalformules vereisen gecontroleerde herbeoordeling vóór 0113' USING ERRCODE='55000';
 END IF;
END $$;
REVOKE ALL ON FUNCTION recipe_scaling_expression_physical_guard() FROM PUBLIC;

-- Migratie 0114: expliciete eenheidsselectie voor materiaalversies en receptconcepten.
SET search_path = fabriek, public;

-- Geselecteerde catalogus-ID is leidend; symbool wordt serverzijde afgeleid.
-- Geen automatische tekstmapping of retroactieve wijziging van materiaalversies.
CREATE FUNCTION material_create_definition_with_unit(p_code text,p_name text,p_class uuid,p_unit_id uuid,p_product uuid,p_raw_material uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; symbol_value text;
BEGIN
 actor:=material_manage_actor();
 SELECT symbol INTO symbol_value FROM measurement_unit WHERE id=p_unit_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende cataloguseenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO material_definition(code,product_id,raw_material_id)
 VALUES(p_code,p_product,p_raw_material) RETURNING id INTO target;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,measurement_unit_id,created_by)
 VALUES(target,1,p_name,p_class,symbol_value,p_unit_id,actor);
 RETURN target;
END $$;

CREATE FUNCTION material_append_version_with_unit(p_id uuid,p_expected_revision integer,p_name text,p_class uuid,p_unit_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; current_revision integer; symbol_value text;
BEGIN
 actor:=material_manage_actor();
 PERFORM 1 FROM material_definition WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalidentiteit' USING ERRCODE='23503'; END IF;
 SELECT max(revision) INTO current_revision FROM material_definition_version WHERE material_definition_id=p_id;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected_revision THEN
   RAISE EXCEPTION 'Materiaalrevisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 SELECT symbol INTO symbol_value FROM measurement_unit WHERE id=p_unit_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende cataloguseenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,measurement_unit_id,created_by)
 VALUES(p_id,current_revision+1,p_name,p_class,symbol_value,p_unit_id,actor) RETURNING id INTO target;
 RETURN target;
END $$;

-- Catalogusdefinities zijn gedeeld. Productgebonden conceptbeheer mag
-- deze gegevens uitsluitend lezen; de bestaande globale schrijfrechten blijven.
CREATE FUNCTION recipe_unit_catalog_list(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN jsonb_build_object(
 'dimensions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM quantity_dimension x),'[]'::jsonb),
 'quantity_kinds',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM quantity_kind x),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM measurement_unit x),'[]'::jsonb),
 'conversions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM unit_conversion x),'[]'::jsonb),
 'versions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.conversion_id,x.revision) FROM unit_conversion_version x),'[]'::jsonb));
END $$;

-- Een eenmaal expliciet gekoppelde materiaalidentiteit mag via de oude
-- tekstinterface geen volgende ongekoppelde revisie krijgen.
CREATE OR REPLACE FUNCTION material_append_version(p_id uuid,p_expected_revision integer,p_name text,p_class uuid,p_unit text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; current_revision integer;
BEGIN
 actor:=material_manage_actor();
 PERFORM 1 FROM material_definition WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalidentiteit'; END IF;
 SELECT max(revision) INTO current_revision FROM material_definition_version WHERE material_definition_id=p_id;
 IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected_revision THEN
   RAISE EXCEPTION 'Materiaalrevisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 IF EXISTS (SELECT 1 FROM material_definition_version WHERE material_definition_id=p_id AND measurement_unit_id IS NOT NULL) THEN
   RAISE EXCEPTION 'Expliciete cataloguseenheid vereist voor nieuwe materiaalrevisie' USING ERRCODE='23514';
 END IF;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by)
 VALUES(p_id,current_revision+1,p_name,p_class,p_unit,actor) RETURNING id INTO target;
 RETURN target;
END $$;

REVOKE ALL ON FUNCTION material_create_definition_with_unit(text,text,uuid,uuid,uuid,uuid),
 material_append_version_with_unit(uuid,integer,text,uuid,uuid),recipe_unit_catalog_list(uuid),
 material_append_version(uuid,integer,text,uuid,text) FROM PUBLIC;

-- Migratie 0115: MBR-levenscyclus en inhoudsbeveiliging (#112, D89).
SET search_path = fabriek, public;

-- Bestaande versies zijn uitsluitend concepten. Geen impliciete vrijgave.
-- Status staat apart van inhoud; wijzigingsteller blijft inhoudsteller.
ALTER TABLE master_recipe_version ADD COLUMN lifecycle_status text NOT NULL DEFAULT 'draft'
 CHECK (lifecycle_status IN ('draft','in_review','approved','released','superseded','withdrawn'));

CREATE FUNCTION recipe_lifecycle_header_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='INSERT' THEN
   IF NEW.lifecycle_status IS DISTINCT FROM 'draft' THEN
     RAISE EXCEPTION 'Nieuwe MBR-versie moet een concept zijn' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 -- 0115 opent bewust nog geen enkele statusovergang.
 -- De latere gecontroleerde MOC-migratie vervangt deze statuspoort.
 IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status THEN
   RAISE EXCEPTION 'MBR-statusovergang nog niet beschikbaar' USING ERRCODE='55000';
 END IF;
 IF OLD.lifecycle_status IS DISTINCT FROM 'draft' THEN
   RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER master_recipe_version_lifecycle_guard BEFORE INSERT OR UPDATE ON master_recipe_version
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_header_guard();

CREATE OR REPLACE FUNCTION recipe_lock_draft(p_version uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; current_no integer; state text;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT change_no,lifecycle_status INTO current_no,state FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 IF current_no IS NULL OR current_no IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-concept is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 IF state IS DISTINCT FROM 'draft' THEN
   RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
 END IF;
 RETURN current_no;
END $$;

-- Onafhankelijke databaseguard voor alle huidige versiegebonden inhoud.
-- De lock is dezelfde als voor de header en de toekomstige MOC-overgang.
CREATE FUNCTION recipe_lifecycle_content_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; state text;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 IF TG_OP='UPDATE' AND NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
   RAISE EXCEPTION 'MBR-inhoud kan niet naar een andere versie worden verplaatst' USING ERRCODE='55000';
 END IF;
 SELECT lifecycle_status INTO state FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF state IS DISTINCT FROM 'draft' THEN
   RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_procedural_element_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_procedural_element
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_dependency_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_dependency
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_parameter_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_parameter_limit_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_limit
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_formula_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_formula
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_material_requirement_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_material_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_equipment_requirement_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_equipment_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_personnel_requirement_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_personnel_requirement
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_instruction_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_instruction
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_specification_link_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_specification_link
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_lot_rule_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_lot_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_compatibility_rule_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_compatibility_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_scaling_rule_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_rule
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_scaling_input_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_input
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_scaling_binding_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_binding
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_scaling_expression_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_scaling_expression
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
REVOKE ALL ON FUNCTION recipe_lifecycle_header_guard(),recipe_lifecycle_content_guard(),recipe_lock_draft(uuid,integer) FROM PUBLIC;
-- Geen statusovergang, goedkeuringsrecht, vrijgave of uitvoeringsrecht in 0115.

-- Migratie 0116: versiegebonden Management of Change-concept (#112, D89).
SET search_path = fabriek, public;

-- Eén wijzigingsdossier per versie. De referentieversie is expliciet,
-- behoort tot dezelfde receptidentiteit en heeft een lager revisienummer.
-- De voorlopige classificatie is beschrijvend, geen beoordelingsmatrix.
CREATE TABLE recipe_change_request (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id),
 baseline_version_id uuid REFERENCES master_recipe_version(id),
 change_kind text NOT NULL CHECK (change_kind IN ('initial','revision')),
 reason text NOT NULL CHECK (reason ~ '[^[:space:]]'),
 impact_description text NOT NULL CHECK (impact_description ~ '[^[:space:]]'),
 created_by uuid NOT NULL REFERENCES gebruiker(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(recipe_version_id,id),
 CHECK ((change_kind='initial')=(baseline_version_id IS NULL))
);
CREATE TABLE recipe_change_impact (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL,
 request_id uuid NOT NULL,
 area text NOT NULL CHECK (area IN ('header','procedure','parameters','formula','materials','equipment','personnel','instructions','quality','lot','scaling','other')),
 explanation text NOT NULL CHECK (explanation ~ '[^[:space:]]'),
 FOREIGN KEY(recipe_version_id,request_id) REFERENCES recipe_change_request(recipe_version_id,id),
 UNIQUE(request_id,area)
);

CREATE FUNCTION recipe_change_request_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE recipe uuid; rev integer; baseline_recipe uuid; baseline_rev integer;
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MOC-dossier mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF TG_OP='UPDATE' AND (NEW.id,NEW.recipe_version_id,NEW.baseline_version_id,NEW.change_kind,NEW.created_by,NEW.created_at)
   IS DISTINCT FROM (OLD.id,OLD.recipe_version_id,OLD.baseline_version_id,OLD.change_kind,OLD.created_by,OLD.created_at) THEN
   RAISE EXCEPTION 'MOC-identiteit en referentie zijn onveranderlijk' USING ERRCODE='55000';
 END IF;
 SELECT master_recipe_id,revision INTO recipe,rev FROM master_recipe_version WHERE id=NEW.recipe_version_id;
 IF NEW.change_kind='initial' THEN
   IF rev IS DISTINCT FROM 1 THEN
     RAISE EXCEPTION 'Initiële MOC vereist eerste receptrevisie' USING ERRCODE='23514';
   END IF;
 ELSE
   SELECT master_recipe_id,revision INTO baseline_recipe,baseline_rev FROM master_recipe_version WHERE id=NEW.baseline_version_id;
   IF baseline_recipe IS NULL OR baseline_recipe IS DISTINCT FROM recipe OR baseline_rev>=rev THEN
     RAISE EXCEPTION 'MOC vereist eerdere revisie van dezelfde receptidentiteit' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER recipe_change_request_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_change_request
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_change_request_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_change_request
 FOR EACH ROW EXECUTE FUNCTION recipe_change_request_guard();
CREATE TRIGGER recipe_change_request_audit AFTER INSERT OR UPDATE ON recipe_change_request
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_change_impact_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_change_impact
 FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_change_impact_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_change_impact
 FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

CREATE FUNCTION recipe_change_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,'lifecycle_status',v.lifecycle_status,
   'request',(SELECT to_jsonb(c) FROM recipe_change_request c WHERE c.recipe_version_id=v.id),
   'impacts',COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.area) FROM recipe_change_impact i WHERE i.recipe_version_id=v.id),'[]'::jsonb))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

CREATE FUNCTION recipe_create_change_request(p_version uuid,p_expected integer,p_baseline uuid,p_reason text,p_impact text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; actor uuid; target uuid;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 actor:=execution_transaction_actor();
 INSERT INTO recipe_change_request(recipe_version_id,baseline_version_id,change_kind,reason,impact_description,created_by)
 VALUES(p_version,p_baseline,CASE WHEN p_baseline IS NULL THEN 'initial' ELSE 'revision' END,p_reason,p_impact,actor)
 RETURNING id INTO target;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',n+1);
END $$;

CREATE FUNCTION recipe_update_change_request(p_version uuid,p_expected integer,p_id uuid,p_reason text,p_impact text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 UPDATE recipe_change_request SET reason=p_reason,impact_description=p_impact
 WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend MOC-dossier binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',n+1);
END $$;

CREATE FUNCTION recipe_save_change_impact(p_version uuid,p_expected integer,p_id uuid,p_request uuid,p_area text,p_explanation text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_change_impact(recipe_version_id,request_id,area,explanation)
   VALUES(p_version,p_request,p_area,p_explanation) RETURNING id INTO target;
 ELSE
   UPDATE recipe_change_impact SET area=p_area,explanation=p_explanation
   WHERE recipe_version_id=p_version AND id=p_id AND request_id=p_request RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend MOC-impactrecord binnen dit dossier' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',n+1);
END $$;

CREATE FUNCTION recipe_delete_change_impact(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 DELETE FROM recipe_change_impact WHERE recipe_version_id=p_version AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend MOC-impactrecord binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN n+1;
END $$;

REVOKE ALL ON recipe_change_request,recipe_change_impact FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_change_request_guard(),recipe_change_list(uuid),
 recipe_create_change_request(uuid,integer,uuid,text,text),
 recipe_update_change_request(uuid,integer,uuid,text,text),
 recipe_save_change_impact(uuid,integer,uuid,uuid,text,text),
 recipe_delete_change_impact(uuid,integer,uuid) FROM PUBLIC;
-- Impactlabels vormen geen autorisatie of bewijs van volledigheid.
-- De beoordelingsmatrix en automatische vergelijking volgen; statuspoort blijft gesloten.

-- Migratie 0117: inhoudelijke MBR-versievergelijking (#112).
SET search_path = fabriek, public;

-- Interne projectie: stabiele codes voor lokale verwijzingen, exacte
-- externe revisie/catalogus-ID's behouden. Geen impliciete conversie.
-- MOC-metadata, status, auteurs en tellers zijn geen receptinhoud.
CREATE FUNCTION recipe_comparison_rows(p_version uuid)
RETURNS TABLE(area text, entity text, item_key text, content jsonb)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT 'header'::text,'master_recipe_version'::text,'header'::text,jsonb_build_object('name',v.name,'description',v.description)
 FROM master_recipe_version v WHERE v.id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_procedural_element'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parent_id']) || jsonb_build_object('parent_code',(SELECT code FROM recipe_procedural_element WHERE id=x.parent_id)) FROM recipe_procedural_element x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_dependency'::text,(jsonb_build_array((SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id))::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','predecessor_id','successor_id']) || jsonb_build_object('predecessor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),'successor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id)) FROM recipe_dependency x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_parameter x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter_limit'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.category)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_parameter_limit x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'formula'::text,'recipe_formula'::text,('reference')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_formula x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'materials'::text,'recipe_material_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','formula_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_material_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment'::text,'recipe_equipment_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'personnel'::text,'recipe_personnel_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_instruction x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'quality'::text,'recipe_specification_link'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_limit_id']) || jsonb_build_object('parameter_limit',(SELECT jsonb_build_array(p.code,l.category) FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id)) FROM recipe_specification_link x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_lot_rule'::text,('norm')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_lot_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_compatibility_rule'::text,(x.other_recipe_version_id::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_rule'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_scaling_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_binding'::text,(CASE WHEN x.parameter_limit_id IS NOT NULL THEN jsonb_build_array('parameter',(SELECT p.code FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id),(SELECT category FROM recipe_parameter_limit WHERE id=x.parameter_limit_id))::text ELSE jsonb_build_array('material',(SELECT code FROM recipe_material_requirement WHERE id=x.material_requirement_id))::text END)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_limit_id','material_requirement_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id)) FROM recipe_scaling_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_expression'::text,((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','tokens']) || jsonb_build_object('tokens',(SELECT jsonb_agg(CASE WHEN t.value->>'op'='input' THEN jsonb_build_object('op','input','code',(SELECT i.code FROM recipe_scaling_input i WHERE i.id=(t.value->>'id')::uuid AND i.rule_id=x.rule_id)) ELSE t.value END ORDER BY t.ordinality) FROM jsonb_array_elements(x.tokens) WITH ORDINALITY t(value,ordinality))) FROM recipe_scaling_expression x WHERE x.recipe_version_id=p_version
$$;

CREATE FUNCTION recipe_compare_change(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; baseline uuid; baseline_no integer; current_no integer; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 -- Eén lockvolgorde voor beide versies, inclusief eerste lezing van
 -- onveranderlijke baselineverwijzing. Geen statusmutatie.
 SELECT baseline_version_id INTO baseline FROM recipe_change_request WHERE recipe_version_id=p_version;
 IF NOT FOUND THEN RAISE EXCEPTION 'MOC-dossier ontbreekt' USING ERRCODE='23514'; END IF;
 PERFORM 1 FROM master_recipe_version WHERE id=p_version OR id=baseline ORDER BY id FOR SHARE;
 SELECT change_no INTO current_no FROM master_recipe_version WHERE id=p_version;
 SELECT change_no INTO baseline_no FROM master_recipe_version WHERE id=baseline;
 WITH old_rows AS (SELECT * FROM recipe_comparison_rows(baseline)),
 new_rows AS (SELECT * FROM recipe_comparison_rows(p_version)),
 differences AS (
 SELECT COALESCE(n.area,o.area) AS area,COALESCE(n.entity,o.entity) AS entity,COALESCE(n.item_key,o.item_key) AS item_key,
 CASE WHEN o.item_key IS NULL THEN 'added' WHEN n.item_key IS NULL THEN 'removed' ELSE 'changed' END AS change,
 o.content AS before,n.content AS after
 FROM old_rows o FULL JOIN new_rows n USING(area,entity,item_key)
 WHERE o.content IS DISTINCT FROM n.content
 )
 SELECT jsonb_build_object('recipe_version_id',p_version,'change_no',current_no,'baseline_version_id',baseline,
 'baseline_change_no',baseline_no,'differences',COALESCE(jsonb_agg(to_jsonb(d) ORDER BY d.area,d.entity,d.item_key),'[]'::jsonb))
 INTO result FROM differences d;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION recipe_comparison_rows(uuid),recipe_compare_change(uuid) FROM PUBLIC;
-- Alleen vergelijking, geen goedkeuring, geen vrijgave of bewijs dat
-- handmatig opgegeven impact volledig is. Exacte snapshot volgt bij review.

-- Migratie 0118: D108 beoordelingsmatrix en onafhankelijke rollen (#112).
SET search_path = fabriek, public;

-- Nieuwe domeinpermissions; geen nieuwe persoonlijke grants.
INSERT INTO authorization_permission(code,domain) VALUES
 ('recipe.review.engineering','engineering'),
 ('recipe.review.production','operations'),
 ('recipe.review.quality','quality');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('engineering_approver','recipe.review.engineering'),
 ('manufacturing_manager','recipe.review.production'),
 ('quality_approver','recipe.review.quality');

-- Matrixversie 1 is een vaste, reproduceerbare projectregel. De unie
-- van opgegeven en afgeleide impactgebieden bepaalt alle vereisten.
-- Onbekende gebieden en initiële recepten vereisen alle drie domeinen.
CREATE FUNCTION recipe_review_matrix_v1(p_initial boolean,p_areas text[]) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT ARRAY['engineering']::text[]
 || CASE WHEN p_initial IS DISTINCT FROM false OR p_areas IS NULL OR EXISTS (
   SELECT 1 FROM unnest(p_areas) a WHERE a IS NULL OR a NOT IN ('header','quality')
 ) THEN ARRAY['production']::text[] ELSE ARRAY[]::text[] END
 || CASE WHEN p_initial IS DISTINCT FROM false OR p_areas IS NULL OR EXISTS (
   SELECT 1 FROM unnest(p_areas) a WHERE a IS NULL OR a NOT IN ('header','personnel')
 ) THEN ARRAY['quality']::text[] ELSE ARRAY[]::text[] END
$$;

CREATE FUNCTION recipe_review_requirements(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE diff jsonb; req recipe_change_request%ROWTYPE; areas text[]; reviewers text[];
BEGIN
 -- Vergelijkingsfunctie controleert persoonlijke productscope en neemt
 -- de gedeelde locks op huidige en referentierevisie.
 diff:=recipe_compare_change(p_version);
 SELECT * INTO STRICT req FROM recipe_change_request WHERE recipe_version_id=p_version;
 SELECT COALESCE(array_agg(a ORDER BY a),ARRAY[]::text[]) INTO areas FROM (
   SELECT area AS a FROM recipe_change_impact WHERE recipe_version_id=p_version
   UNION
   SELECT value->>'area' FROM jsonb_array_elements(diff->'differences')
 ) s;
 reviewers:=recipe_review_matrix_v1(req.change_kind='initial',areas);
 RETURN jsonb_build_object('matrix_version',1,'recipe_version_id',p_version,
   'change_no',diff->'change_no','baseline_version_id',diff->'baseline_version_id',
   'baseline_change_no',diff->'baseline_change_no','impact_areas',to_jsonb(areas),
   'required_reviews',to_jsonb(reviewers));
END $$;

-- Intern hulpmiddel voor latere persoonlijke reviewtransacties. Niet
-- uitvoerbaar voor mes_app. Werkelijke review vereist bovendien een
-- vastgezette beoordelingsronde, auteurscontrole en identiteitbevestiging.
CREATE FUNCTION recipe_review_actor(p_version uuid,p_domain text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; product uuid; permission_code text;
BEGIN
 actor:=execution_transaction_actor();
 permission_code:=CASE p_domain WHEN 'engineering' THEN 'recipe.review.engineering'
   WHEN 'production' THEN 'recipe.review.production' WHEN 'quality' THEN 'recipe.review.quality' ELSE NULL END;
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 IF permission_code IS NULL OR product IS NULL OR authorization_permits(actor,permission_code,NULL,product,NULL) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-receptbeoordelingsbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;
REVOKE ALL ON FUNCTION recipe_review_matrix_v1(boolean,text[]),recipe_review_requirements(uuid),recipe_review_actor(uuid,text) FROM PUBLIC;
-- Geen statusovergang of registratie van een goedkeuringsbesluit.

-- Migratie 0119: onveranderlijke beoordelingsronde en bijdragers (#112/D108).
SET search_path = fabriek, public;

-- Ronde is historisch bewijs; nog geen statusovergang of beslisfunctie.
CREATE TABLE recipe_review_round (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
 round_no integer NOT NULL CHECK(round_no>0),
 change_no integer NOT NULL CHECK(change_no>=0),
 baseline_version_id uuid REFERENCES master_recipe_version(id),
 baseline_change_no integer CHECK(baseline_change_no>=0),
 matrix_version integer NOT NULL CHECK(matrix_version=1),
 snapshot jsonb NOT NULL CHECK(jsonb_typeof(snapshot)='object'),
 required_reviews text[] NOT NULL CHECK(cardinality(required_reviews) BETWEEN 1 AND 3 AND required_reviews @> ARRAY['engineering']::text[] AND required_reviews <@ ARRAY['engineering','production','quality']::text[] AND array_position(required_reviews,NULL) IS NULL),
 contributors uuid[] NOT NULL CHECK(cardinality(contributors)>0 AND array_position(contributors,NULL) IS NULL),
 created_by uuid NOT NULL REFERENCES gebruiker(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(recipe_version_id,round_no),
 UNIQUE(id,recipe_version_id),
 CHECK((baseline_version_id IS NULL)=(baseline_change_no IS NULL))
);

-- Een besluit kan later uitsluitend aan een exacte ronde worden gekoppeld.
-- Eén persoon kan nooit twee verplichte domeinen voor dezelfde ronde aftekenen.
CREATE TABLE recipe_review_decision (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 round_id uuid NOT NULL REFERENCES recipe_review_round(id),
 domain text NOT NULL CHECK(domain IN ('engineering','production','quality')),
 decision text NOT NULL CHECK(decision IN ('approve','reject')),
 reason text NOT NULL CHECK(reason ~ '[^[:space:]]'),
 reviewer_id uuid NOT NULL REFERENCES gebruiker(id),
 decided_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(round_id,domain),
 UNIQUE(round_id,reviewer_id)
);

CREATE FUNCTION recipe_review_evidence_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Beoordelingsbewijs is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER recipe_review_round_immutable BEFORE UPDATE OR DELETE ON recipe_review_round
 FOR EACH ROW EXECUTE FUNCTION recipe_review_evidence_immutable();
CREATE TRIGGER recipe_review_decision_immutable BEFORE UPDATE OR DELETE ON recipe_review_decision
 FOR EACH ROW EXECUTE FUNCTION recipe_review_evidence_immutable();

-- Neem alle persoonlijke mutaties mee, ook verwijderde inhoud en MOC.
-- Niet bewezen herkomst blokkeert beoordeling; geen verzonnen auteurs.
CREATE FUNCTION recipe_review_contributors(p_version uuid) RETURNS uuid[]
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE people uuid[]; unknown_count bigint;
BEGIN
 WITH entries AS (
 SELECT actor_user_id,actor_origin FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 )
 SELECT count(*) FILTER (WHERE actor_origin IS DISTINCT FROM 'personal' OR actor_user_id IS NULL)
 INTO unknown_count FROM entries;
 IF unknown_count>0 THEN
   RAISE EXCEPTION 'MBR bevat niet persoonlijk bewezen wijzigingen' USING ERRCODE='23514';
 END IF;
 SELECT ARRAY(SELECT DISTINCT actor FROM (
 SELECT created_by AS actor FROM master_recipe_version WHERE id=p_version
 UNION ALL SELECT created_by FROM recipe_change_request WHERE recipe_version_id=p_version
 UNION ALL SELECT actor_user_id FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 ) s WHERE actor IS NOT NULL ORDER BY actor) INTO people;
 RETURN people;
END $$;

-- Volledige exacte snapshot met lokale ID's (naast genormaliseerde diff).
-- Expliciete externe referenties worden behouden, geen afgeronde JS-getallen.
CREATE FUNCTION recipe_review_snapshot(p_version uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) FROM master_recipe_version v WHERE v.id=p_version
$$;

-- Intern; nog geen app-grant. Eerst identiteitbevestiging en statusworkflow.
-- Lock beide versies in vaste volgorde voordat inhoud wordt gelezen.
CREATE FUNCTION recipe_prepare_review_round(p_version uuid,p_expected integer,p_baseline_expected integer) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE baseline uuid; state text; baseline_state text; n integer; b integer; actor uuid; plan jsonb; diff jsonb; people uuid[]; required text[]; target uuid; seq integer;
BEGIN
 SELECT baseline_version_id INTO baseline FROM recipe_change_request WHERE recipe_version_id=p_version;
 IF NOT FOUND THEN RAISE EXCEPTION 'MOC-dossier ontbreekt' USING ERRCODE='23514'; END IF;
 PERFORM 1 FROM master_recipe_version WHERE id=p_version OR id=baseline ORDER BY id FOR UPDATE;
 n:=recipe_lock_draft(p_version,p_expected);
 actor:=execution_transaction_actor();
 SELECT change_no,lifecycle_status INTO b,baseline_state FROM master_recipe_version WHERE id=baseline;
 IF b IS DISTINCT FROM p_baseline_expected THEN
   RAISE EXCEPTION 'MBR-referentie is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 -- Een revisie mag de beoordelingsmatrix niet omzeilen via een willekeurig
 -- concept als referentie. Alleen eerder vrijgegeven historie is geldig.
 IF baseline IS NOT NULL AND baseline_state NOT IN ('released','superseded') THEN
   RAISE EXCEPTION 'Beoordeling vereist eerder vrijgegeven referentierevisie' USING ERRCODE='23514';
 END IF;
 plan:=recipe_review_requirements(p_version);
 diff:=recipe_compare_change(p_version);
 people:=recipe_review_contributors(p_version);
 SELECT ARRAY(SELECT DISTINCT x FROM unnest(people||ARRAY[actor]) x ORDER BY x) INTO people;
 SELECT ARRAY(SELECT jsonb_array_elements_text(plan->'required_reviews')) INTO required;
 SELECT COALESCE(max(round_no),0)+1 INTO seq FROM recipe_review_round WHERE recipe_version_id=p_version;
 INSERT INTO recipe_review_round(recipe_version_id,round_no,change_no,baseline_version_id,baseline_change_no,matrix_version,snapshot,required_reviews,contributors,created_by)
 VALUES(p_version,seq,n,baseline,b,1,jsonb_build_object('current',recipe_review_snapshot(p_version),'baseline',recipe_review_snapshot(baseline),'comparison',diff,'requirements',plan),required,people,actor)
 RETURNING id INTO target;
 RETURN target;
END $$;

-- Onafhankelijke relationele beveiliging voor toekomstige besluiten.
-- Tot de identiteitbevestiging bestaat, is elke INSERT expliciet geblokkeerd.
CREATE FUNCTION recipe_review_decision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE;
BEGIN
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=NEW.round_id FOR SHARE;
 IF NEW.reviewer_id=ANY(r.contributors) THEN
   RAISE EXCEPTION 'Zelfgoedkeuring of beoordeling door bijdrager niet toegestaan' USING ERRCODE='42501';
 END IF;
 IF NOT (NEW.domain=ANY(r.required_reviews)) THEN
   RAISE EXCEPTION 'Beoordelingsdomein niet vereist voor deze ronde' USING ERRCODE='23514';
 END IF;
 RAISE EXCEPTION 'Beoordelingsbesluiten wachten op identiteitbevestiging' USING ERRCODE='55000';
END $$;
CREATE TRIGGER recipe_review_decision_guard BEFORE INSERT ON recipe_review_decision
 FOR EACH ROW EXECUTE FUNCTION recipe_review_decision_guard();
REVOKE ALL ON recipe_review_round,recipe_review_decision FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_review_evidence_immutable(),recipe_review_contributors(uuid),
 recipe_review_snapshot(uuid),recipe_prepare_review_round(uuid,integer,integer),recipe_review_decision_guard() FROM PUBLIC;

-- Migratie 0120: persoonlijke herbevestiging en gecontroleerde MBR-review (D108).
SET search_path = fabriek, public;

-- Statusovergangen veranderen de inhoudsteller niet. Identiteits- en
-- inhoudsmutaties blijven gescheiden. Vrijgave blijft gesloten.
CREATE OR REPLACE FUNCTION master_recipe_version_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MBR-versie mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF (NEW.id,NEW.master_recipe_id,NEW.revision,NEW.created_at,NEW.created_by)
    IS DISTINCT FROM (OLD.id,OLD.master_recipe_id,OLD.revision,OLD.created_at,OLD.created_by) THEN
   RAISE EXCEPTION 'MBR-versie-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status THEN
   IF (NEW.name,NEW.description,NEW.change_no) IS DISTINCT FROM (OLD.name,OLD.description,OLD.change_no) THEN
     RAISE EXCEPTION 'Statusovergang mag inhoud niet wijzigen' USING ERRCODE='55000';
   END IF;
 ELSIF NEW.change_no IS DISTINCT FROM OLD.change_no+1 THEN
   RAISE EXCEPTION 'MBR-wijzigingsteller moet precies één toenemen' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

-- Geen vrijgave in deze migratie. Een ronde is exact gekoppeld aan de
-- huidige inhoud en blijft historisch behouden na terugkeer naar draft.
CREATE OR REPLACE FUNCTION recipe_lifecycle_header_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE;
BEGIN
 IF TG_OP='INSERT' THEN
   IF NEW.lifecycle_status IS DISTINCT FROM 'draft' THEN
     RAISE EXCEPTION 'Nieuwe MBR-versie moet een concept zijn' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 IF NEW.lifecycle_status IS NOT DISTINCT FROM OLD.lifecycle_status THEN
   IF OLD.lifecycle_status<>'draft' THEN
     RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 SELECT * INTO r FROM recipe_review_round WHERE recipe_version_id=OLD.id ORDER BY round_no DESC LIMIT 1;
 IF NOT FOUND OR r.change_no IS DISTINCT FROM OLD.change_no OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(OLD.id) THEN
   RAISE EXCEPTION 'Actuele exacte beoordelingsronde vereist' USING ERRCODE='55000';
 END IF;
 IF OLD.lifecycle_status='draft' AND NEW.lifecycle_status='in_review' THEN
   IF EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id) THEN
     RAISE EXCEPTION 'Nieuwe beoordelingsronde vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='approved' THEN
   IF EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
     SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND x.domain=d AND x.decision='approve')) THEN
     RAISE EXCEPTION 'Niet alle verplichte beoordelingen zijn goedgekeurd' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='draft' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id AND decision='reject') THEN
     RAISE EXCEPTION 'Afwijzing vereist' USING ERRCODE='55000';
   END IF;
 ELSE
   RAISE EXCEPTION 'MBR-statusovergang nog niet beschikbaar' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

-- De indiener en beoordelaar komen uitsluitend uit de persoonlijke sessie.
-- Lock het account vóór de receptlock; hergebruik begrensde logincontrole.
-- Retourneer denied/locked zonder uitzondering zodat de caller de
-- geregistreerde inlogpoging kan COMMITten; geen wachtwoord in bewijs.
CREATE FUNCTION recipe_submit_review_confirmed(p_version uuid,p_expected integer,p_baseline_expected integer,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 target:=recipe_prepare_review_round(p_version,p_expected,p_baseline_expected);
 UPDATE master_recipe_version SET lifecycle_status='in_review' WHERE id=p_version;
 RETURN jsonb_build_object('status','submitted','round_id',target);
END $$;

-- Interne controle onder receptlock. Status, laatste ronde, exacte
-- snapshot, beide tellers, vereiste domeinen en bijdragers blijven leidend.
CREATE OR REPLACE FUNCTION recipe_review_decision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; actor uuid;
BEGIN
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=NEW.round_id;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR UPDATE;
 IF NEW.reviewer_id=ANY(r.contributors) THEN
   RAISE EXCEPTION 'Zelfgoedkeuring of beoordeling door bijdrager niet toegestaan' USING ERRCODE='42501';
 END IF;
 IF NOT (NEW.domain=ANY(r.required_reviews)) THEN
   RAISE EXCEPTION 'Beoordelingsdomein niet vereist voor deze ronde' USING ERRCODE='23514';
 END IF;
 IF v.lifecycle_status<>'in_review' OR r.change_no<>v.change_no
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no)
   OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id) THEN
   RAISE EXCEPTION 'Beoordelingsronde is niet actueel' USING ERRCODE='40001';
 END IF;
 actor:=recipe_review_actor(v.id,NEW.domain);
 IF actor IS DISTINCT FROM NEW.reviewer_id THEN
   RAISE EXCEPTION 'Persoonlijke beoordelaar vereist' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $$;

CREATE FUNCTION recipe_decide_review_confirmed(p_round uuid,p_expected integer,p_domain text,p_decision text,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; actor uuid; name text; login record; target uuid; state text;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO r FROM recipe_review_round WHERE id=p_round;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende beoordelingsronde' USING ERRCODE='23503'; END IF;
 PERFORM recipe_review_actor(r.recipe_version_id,p_domain);
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR UPDATE;
 IF v.lifecycle_status<>'in_review' OR p_expected IS DISTINCT FROM v.change_no OR r.change_no<>v.change_no
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no)
   OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id) THEN
   RAISE EXCEPTION 'Beoordelingsronde is niet actueel' USING ERRCODE='40001';
 END IF;
 IF actor=ANY(r.contributors) THEN RAISE EXCEPTION 'Zelfgoedkeuring of beoordeling door bijdrager niet toegestaan' USING ERRCODE='42501'; END IF;
 IF p_domain IS NULL OR NOT (p_domain=ANY(r.required_reviews)) OR p_decision IS NULL OR p_decision NOT IN ('approve','reject')
   OR btrim(coalesce(p_reason,''))='' THEN
   RAISE EXCEPTION 'Geldig vereist domein, besluit en reden vereist' USING ERRCODE='23514';
 END IF;
 IF EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=p_round AND (domain=p_domain OR reviewer_id=actor)) THEN
   RAISE EXCEPTION 'Domein of persoon heeft al beoordeeld' USING ERRCODE='23505';
 END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- Hercontrole in de trigger; geen directe app-insert, geen vrije actor.
 INSERT INTO recipe_review_decision(round_id,domain,decision,reason,reviewer_id)
 VALUES(p_round,p_domain,p_decision,p_reason,actor) RETURNING id INTO target;
 state:='in_review';
 IF p_decision='reject' THEN
   state:='draft';
 ELSIF NOT EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
   SELECT 1 FROM recipe_review_decision x WHERE x.round_id=p_round AND x.domain=d AND x.decision='approve')) THEN
   state:='approved';
 END IF;
 IF state<>'in_review' THEN UPDATE master_recipe_version SET lifecycle_status=state WHERE id=v.id; END IF;
 RETURN jsonb_build_object('status','decided','decision_id',target,'lifecycle_status',state);
END $$;

-- Geen vrijgave of mutatie van goedgekeurde recepten. Intrekken van
-- goedkeuring en expliciete vrijgave volgen in afzonderlijke migratie.
REVOKE ALL ON FUNCTION recipe_submit_review_confirmed(uuid,integer,integer,text),
 recipe_decide_review_confirmed(uuid,integer,text,text,text,text) FROM PUBLIC;

-- Migratie 0121: conservatieve inhoudelijke vrijgavepoort (#112/#141).
SET search_path = fabriek, public;

-- Alleen vaste controles, geen uitvoeringsengine of impliciete conversie.
-- De database rapporteert alle bekende blokkades; een lege lijst is
-- noodzakelijk, maar op zichzelf geen vrijgavebesluit.
CREATE FUNCTION recipe_release_blockers(p_version uuid)
RETURNS TABLE(code text, record_id uuid, detail text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Complexe schaalregel nog niet aantoonbaar uitvoerbaar; geen fixed/linear fallback'
 FROM recipe_scaling_rule r WHERE r.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Equipmentklasse en capaciteit vereisen gevalideerde resourcecatalogus'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
$$;

-- Preview voor de bestaande persoonlijke conceptscopecapability.
-- De toekomstige releasefunctie roept de interne poort opnieuw aan onder
-- dezelfde receptlock als de statusovergang, nooit op basis van clientdata.
CREATE FUNCTION recipe_release_validation(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; n integer; state text; blockers jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT change_no,lifecycle_status INTO n,state FROM master_recipe_version WHERE id=p_version FOR SHARE;
 SELECT COALESCE(jsonb_agg(to_jsonb(b) ORDER BY b.code,b.record_id),'[]'::jsonb) INTO blockers FROM recipe_release_blockers(p_version) b;
 RETURN jsonb_build_object('recipe_version_id',p_version,'change_no',n,'lifecycle_status',state,
 'content_valid',jsonb_array_length(blockers)=0,'blockers',blockers);
END $$;

CREATE FUNCTION recipe_assert_release_content(p_version uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE failure text;
BEGIN
 PERFORM 1 FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 SELECT string_agg(DISTINCT code,', ' ORDER BY code) INTO failure FROM recipe_release_blockers(p_version);
 IF failure IS NOT NULL THEN
   RAISE EXCEPTION 'MBR-vrijgave geblokkeerd: %',failure USING ERRCODE='23514';
 END IF;
END $$;

REVOKE ALL ON FUNCTION recipe_release_blockers(uuid),recipe_release_validation(uuid),recipe_assert_release_content(uuid) FROM PUBLIC;
-- Geen statusovergang, vrijgavepermission of uitvoeringsrecht in 0121.
-- De projectkeuzes voor minimale receptstructuur, dimensieloze eenheden,
-- integerafronding en resourcevalidatie worden bij de integrale review getoetst.

-- Migratie 0122: historisch vrijgavebewijs en effectieve geldigheid (#112).
SET search_path = fabriek, public;

-- Formele vrijgave en ingangsdatum zijn afzonderlijke feiten.
-- De eindgrens volgt uit een volgende ingangsdatum of intrekking.
-- Nog geen runtime-insert: de vrijgavebevoegdheid is een open ontwerpkeuze.
CREATE TABLE recipe_release (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 master_recipe_id uuid NOT NULL REFERENCES master_recipe(id),
 recipe_version_id uuid NOT NULL UNIQUE REFERENCES master_recipe_version(id),
 round_id uuid NOT NULL UNIQUE,
 effective_from timestamptz NOT NULL,
 released_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 released_by uuid NOT NULL REFERENCES gebruiker(id),
 reason text NOT NULL CHECK(reason ~ '[^[:space:]]'),
 FOREIGN KEY(round_id,recipe_version_id) REFERENCES recipe_review_round(id,recipe_version_id),
 UNIQUE(master_recipe_id,effective_from),
 CHECK(isfinite(effective_from) AND isfinite(released_at) AND effective_from>=released_at)
);

CREATE TABLE recipe_release_withdrawal (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 release_id uuid NOT NULL UNIQUE REFERENCES recipe_release(id),
 withdrawn_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK(isfinite(withdrawn_at)),
 withdrawn_by uuid NOT NULL REFERENCES gebruiker(id),
 reason text NOT NULL CHECK(reason ~ '[^[:space:]]')
);
CREATE TRIGGER recipe_release_immutable BEFORE UPDATE OR DELETE ON recipe_release
 FOR EACH ROW EXECUTE FUNCTION recipe_review_evidence_immutable();
CREATE TRIGGER recipe_release_withdrawal_immutable BEFORE UPDATE OR DELETE ON recipe_release_withdrawal
 FOR EACH ROW EXECUTE FUNCTION recipe_review_evidence_immutable();

-- Intern selectiemodel. Neem de meest recente geplande ingangsdatum die
-- bereikt is, met expliciete kennisgrens: toekomstige besluiten mogen
-- geen historische selectie achteraf veranderen. Een ingetrokken versie
-- valt niet automatisch terug op een oudere versie.
CREATE FUNCTION recipe_effective_release(p_recipe uuid,p_at timestamptz,p_known_at timestamptz)
RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH candidate AS (
   SELECT r.id,r.recipe_version_id FROM recipe_release r
   WHERE r.master_recipe_id=p_recipe AND r.effective_from<=p_at AND r.released_at<=p_known_at
   ORDER BY r.effective_from DESC LIMIT 1
 )
 SELECT c.recipe_version_id FROM candidate c WHERE NOT EXISTS (
   SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=c.id
   AND w.withdrawn_at<=p_at AND w.withdrawn_at<=p_known_at
 )
$$;

-- Historische intervallen worden afgeleid, nooit in oude bewijsrecords
-- overschreven. Intrekking voor geplande ingang geeft een leeg interval.
CREATE FUNCTION recipe_release_intervals(p_recipe uuid,p_known_at timestamptz)
RETURNS TABLE(release_id uuid,recipe_version_id uuid,valid_from timestamptz,valid_until timestamptz)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH schedule AS (
   SELECT r.id,r.recipe_version_id,r.effective_from,
          lead(r.effective_from) OVER (ORDER BY r.effective_from) AS next_from
   FROM recipe_release r WHERE r.master_recipe_id=p_recipe AND r.released_at<=p_known_at
 )
 SELECT s.id,s.recipe_version_id,s.effective_from,
   CASE WHEN s.next_from IS NULL AND w.withdrawn_at IS NULL THEN NULL::timestamptz
        ELSE greatest(s.effective_from,least(s.next_from,w.withdrawn_at)) END
 FROM schedule s LEFT JOIN recipe_release_withdrawal w ON w.release_id=s.id AND w.withdrawn_at<=p_known_at
$$;

-- Geen eigenaar- of approute openen voordat autorisatie en
-- besluitgebonden bevestiging zijn vastgesteld. Later vervangt de
-- gecontroleerde workflow deze guards; reguliere SQL kan niet vrijgeven.
CREATE FUNCTION recipe_release_closed_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 RAISE EXCEPTION 'Formele receptvrijgave en intrekking wachten op gecontroleerde besluitworkflow' USING ERRCODE='55000';
END $$;
CREATE TRIGGER recipe_release_closed BEFORE INSERT ON recipe_release
 FOR EACH ROW EXECUTE FUNCTION recipe_release_closed_guard();
CREATE TRIGGER recipe_release_withdrawal_closed BEFORE INSERT ON recipe_release_withdrawal
 FOR EACH ROW EXECUTE FUNCTION recipe_release_closed_guard();

REVOKE ALL ON recipe_release,recipe_release_withdrawal FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_effective_release(uuid,timestamptz,timestamptz),
 recipe_release_intervals(uuid,timestamptz),recipe_release_closed_guard() FROM PUBLIC;
-- Geen statusovergang, vrijgavepermission, automatische activering of
-- uitvoeringsrecht in 0122. Rollen en definitieve planning volgen.

-- Migratie 0123: D109 persoonlijke formele vrijgave en intrekking.
SET search_path = fabriek, public;

-- Afzonderlijke bevoegdheden in bestaande domeinen, geen persoonlijke grants.
INSERT INTO authorization_permission(code,domain) VALUES
 ('recipe.release','engineering'),
 ('recipe.withdraw.engineering','engineering'),
 ('recipe.withdraw.quality','quality');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('engineering_approver','recipe.release'),
 ('engineering_approver','recipe.withdraw.engineering'),
 ('quality_approver','recipe.withdraw.quality');

CREATE FUNCTION recipe_release_actor(p_product uuid,p_withdraw boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; allowed boolean;
BEGIN
 actor:=execution_transaction_actor();
 allowed:=CASE WHEN p_withdraw THEN
   authorization_permits(actor,'recipe.withdraw.engineering',NULL,p_product,NULL)
   OR authorization_permits(actor,'recipe.withdraw.quality',NULL,p_product,NULL)
 ELSE authorization_permits(actor,'recipe.release',NULL,p_product,NULL) END;
 IF p_product IS NULL OR allowed IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgave- of intrekkingsbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

-- Alle vrijgaven binnen dezelfde receptidentiteit worden geserialiseerd.
-- Conservatief: uitsluitend oplopende revisie/ingangsdatum, en referentie
-- moet de laatste vrijgegeven revisie zijn (ook bij intrekking).
CREATE FUNCTION recipe_release_insert_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v master_recipe_version%ROWTYPE; r recipe_review_round%ROWTYPE;
 product uuid; previous uuid; previous_revision integer; previous_from timestamptz; actor uuid;
BEGIN
 SELECT product_id INTO product FROM master_recipe WHERE id=NEW.master_recipe_id FOR UPDATE;
 actor:=recipe_release_actor(product,false);
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=NEW.recipe_version_id FOR UPDATE;
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=NEW.round_id;
 IF v.master_recipe_id<>NEW.master_recipe_id OR r.recipe_version_id<>v.id OR v.lifecycle_status<>'approved'
   OR r.change_no<>v.change_no OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id)
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no) THEN
   RAISE EXCEPTION 'Actuele goedgekeurde MBR-ronde vereist' USING ERRCODE='40001';
 END IF;
 IF actor IS DISTINCT FROM NEW.released_by OR actor=ANY(r.contributors) THEN
   RAISE EXCEPTION 'Onafhankelijke persoonlijke vrijgever vereist' USING ERRCODE='42501';
 END IF;
 IF EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
   SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND x.domain=d AND x.decision='approve'
 )) THEN RAISE EXCEPTION 'Niet alle verplichte beoordelingen zijn goedgekeurd' USING ERRCODE='23514'; END IF;
 SELECT z.recipe_version_id,p.revision,z.effective_from INTO previous,previous_revision,previous_from
 FROM recipe_release z JOIN master_recipe_version p ON p.id=z.recipe_version_id
 WHERE z.master_recipe_id=v.master_recipe_id ORDER BY z.effective_from DESC LIMIT 1;
 IF r.baseline_version_id IS DISTINCT FROM previous OR
    (previous IS NOT NULL AND (v.revision<=previous_revision OR NEW.effective_from<=previous_from)) THEN
   RAISE EXCEPTION 'Vrijgave vereist laatste vrijgegeven referentie en oplopende revisie en ingangsdatum' USING ERRCODE='23514';
 END IF;
 IF r.baseline_version_id IS NOT NULL AND
    r.snapshot->'baseline' IS DISTINCT FROM recipe_review_snapshot(r.baseline_version_id) THEN
   RAISE EXCEPTION 'Referentie-inhoud wijkt af' USING ERRCODE='40001';
 END IF;
 IF NEW.released_at IS NULL OR NEW.effective_from IS NULL OR NOT isfinite(NEW.effective_from)
   OR NEW.effective_from<NEW.released_at THEN
   RAISE EXCEPTION 'Geldige niet-teruggedateerde ingangsdatum vereist' USING ERRCODE='23514';
 END IF;
 PERFORM recipe_assert_release_content(v.id);
 RETURN NEW;
END $$;

CREATE FUNCTION recipe_withdrawal_insert_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rel recipe_release%ROWTYPE; product uuid; actor uuid;
BEGIN
 SELECT * INTO STRICT rel FROM recipe_release WHERE id=NEW.release_id;
 SELECT product_id INTO product FROM master_recipe WHERE id=rel.master_recipe_id FOR UPDATE;
 PERFORM 1 FROM master_recipe_version WHERE id=rel.recipe_version_id FOR UPDATE;
 actor:=recipe_release_actor(product,true);
 IF actor IS DISTINCT FROM NEW.withdrawn_by OR NEW.withdrawn_at<rel.released_at THEN
   RAISE EXCEPTION 'Persoonlijk geldig intrekkingsbesluit vereist' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER recipe_release_closed ON recipe_release;
DROP TRIGGER recipe_release_withdrawal_closed ON recipe_release_withdrawal;
CREATE TRIGGER recipe_release_guard BEFORE INSERT ON recipe_release
 FOR EACH ROW EXECUTE FUNCTION recipe_release_insert_guard();
CREATE TRIGGER recipe_withdrawal_guard BEFORE INSERT ON recipe_release_withdrawal
 FOR EACH ROW EXECUTE FUNCTION recipe_withdrawal_insert_guard();

-- Status released betekent formeel vrijgegeven (eventueel toekomstig).
-- Effectieve vervanging wordt afgeleid uit het geldigheidsinterval;
-- geen timer, geen overschrijving van historische releasegegevens.
CREATE OR REPLACE FUNCTION recipe_lifecycle_header_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE;
BEGIN
 IF TG_OP='INSERT' THEN
   IF NEW.lifecycle_status IS DISTINCT FROM 'draft' THEN
     RAISE EXCEPTION 'Nieuwe MBR-versie moet een concept zijn' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 IF NEW.lifecycle_status IS NOT DISTINCT FROM OLD.lifecycle_status THEN
   IF OLD.lifecycle_status<>'draft' THEN
     RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 SELECT * INTO r FROM recipe_review_round WHERE recipe_version_id=OLD.id ORDER BY round_no DESC LIMIT 1;
 IF NOT FOUND OR r.change_no IS DISTINCT FROM OLD.change_no OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(OLD.id) THEN
   RAISE EXCEPTION 'Actuele exacte beoordelingsronde vereist' USING ERRCODE='55000';
 END IF;
 IF OLD.lifecycle_status='draft' AND NEW.lifecycle_status='in_review' THEN
   IF EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id) THEN
     RAISE EXCEPTION 'Nieuwe beoordelingsronde vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='approved' THEN
   IF EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
     SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND x.domain=d AND x.decision='approve')) THEN
     RAISE EXCEPTION 'Niet alle verplichte beoordelingen zijn goedgekeurd' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='draft' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id AND decision='reject') THEN
     RAISE EXCEPTION 'Afwijzing vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='approved' AND NEW.lifecycle_status='released' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_release WHERE recipe_version_id=OLD.id AND round_id=r.id) THEN
     RAISE EXCEPTION 'Formeel vrijgavebewijs vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='released' AND NEW.lifecycle_status='withdrawn' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_release z JOIN recipe_release_withdrawal w ON w.release_id=z.id WHERE z.recipe_version_id=OLD.id) THEN
     RAISE EXCEPTION 'Formeel intrekkingsbewijs vereist' USING ERRCODE='55000';
   END IF;
 ELSE
   RAISE EXCEPTION 'MBR-statusovergang nog niet beschikbaar' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

CREATE FUNCTION recipe_release_confirmed(p_version uuid,p_round uuid,p_expected integer,p_effective timestamptz,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; recipe uuid; product uuid; v master_recipe_version%ROWTYPE; r recipe_review_round%ROWTYPE; target uuid; stamp timestamptz;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT m.id,m.product_id INTO recipe,product FROM master_recipe_version x JOIN master_recipe m ON m.id=x.master_recipe_id WHERE x.id=p_version;
 PERFORM recipe_release_actor(product,false);
 PERFORM 1 FROM master_recipe WHERE id=recipe FOR UPDATE;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 SELECT * INTO r FROM recipe_review_round WHERE id=p_round AND recipe_version_id=p_version;
 IF NOT FOUND OR v.lifecycle_status<>'approved' OR v.change_no IS DISTINCT FROM p_expected OR r.change_no<>v.change_no THEN
   RAISE EXCEPTION 'Actuele goedgekeurde MBR-ronde vereist' USING ERRCODE='40001';
 END IF;
 IF actor=ANY(r.contributors) THEN RAISE EXCEPTION 'Onafhankelijke persoonlijke vrijgever vereist' USING ERRCODE='42501'; END IF;
 IF btrim(coalesce(p_reason,''))='' OR (p_effective IS NOT NULL AND (NOT isfinite(p_effective) OR p_effective<clock_timestamp())) THEN
   RAISE EXCEPTION 'Reden en niet-teruggedateerde ingangsdatum vereist' USING ERRCODE='23514';
 END IF;
 PERFORM recipe_assert_release_content(p_version);
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 stamp:=clock_timestamp();
 INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason)
 VALUES(recipe,p_version,p_round,coalesce(p_effective,stamp),stamp,actor,p_reason) RETURNING id INTO target;
 UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=p_version;
 RETURN jsonb_build_object('status','released','release_id',target);
END $$;

CREATE FUNCTION recipe_withdraw_confirmed(p_release uuid,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; rel recipe_release%ROWTYPE; product uuid; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO rel FROM recipe_release WHERE id=p_release;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende vrijgave' USING ERRCODE='23503'; END IF;
 SELECT product_id INTO product FROM master_recipe WHERE id=rel.master_recipe_id;
 PERFORM recipe_release_actor(product,true);
 PERFORM 1 FROM master_recipe WHERE id=rel.master_recipe_id FOR UPDATE;
 PERFORM 1 FROM master_recipe_version WHERE id=rel.recipe_version_id FOR UPDATE;
 IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id=p_release) THEN
   RAISE EXCEPTION 'Vrijgave is al ingetrokken' USING ERRCODE='23505';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekkingsreden vereist' USING ERRCODE='23514'; END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 INSERT INTO recipe_release_withdrawal(release_id,withdrawn_by,reason)
 VALUES(p_release,actor,p_reason) RETURNING id INTO target;
 UPDATE master_recipe_version SET lifecycle_status='withdrawn' WHERE id=rel.recipe_version_id;
 RETURN jsonb_build_object('status','withdrawn','withdrawal_id',target);
END $$;
REVOKE ALL ON FUNCTION recipe_release_actor(uuid,boolean),recipe_release_insert_guard(),recipe_withdrawal_insert_guard(),
 recipe_release_confirmed(uuid,uuid,integer,timestamptz,text,text),recipe_withdraw_confirmed(uuid,text,text) FROM PUBLIC;
-- De selector is nog intern; CR-koppeling volgt fase 6.

-- Migratie 0124: persoonlijke read-only toegang tot MBR-beoordelingsbewijs.
SET search_path = fabriek, public;

CREATE FUNCTION recipe_review_read_permitted(p_actor uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT p_product IS NOT NULL AND EXISTS (
   SELECT 1 FROM unnest(ARRAY['recipe.draft.manage','recipe.review.engineering',
     'recipe.review.production','recipe.review.quality','recipe.release',
     'recipe.withdraw.engineering','recipe.withdraw.quality']) AS perm(code)
   WHERE authorization_permits(p_actor,perm.code,NULL,p_product,NULL) IS TRUE
 )
$$;

-- Geen algemene toegang tot concepten. Alleen versies waarvoor een
-- beoordelingsronde bestaat; actuele inhoud uitsluitend voor auteurs via
-- bestaande conceptinterface. Historische rondes blijven raadpleegbaar.
CREATE FUNCTION recipe_review_inbox(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
 actor:=execution_transaction_actor();
 IF recipe_review_read_permitted(actor,p_product) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-beoordelingsleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT COALESCE(jsonb_agg(to_jsonb(q) ORDER BY q.recipe_code,q.revision DESC),'[]'::jsonb) INTO result
 FROM (
 SELECT m.id AS master_recipe_id,m.code AS recipe_code,v.id AS recipe_version_id,v.revision,
 v.lifecycle_status,r.id AS round_id,r.round_no,r.change_no,
 r.snapshot->'current'->'header'->>'name' AS name,r.required_reviews,
 ARRAY(SELECT d.domain FROM recipe_review_decision d WHERE d.round_id=r.id AND d.decision='approve' ORDER BY d.domain) AS approved_domains,
 ARRAY(SELECT d FROM unnest(r.required_reviews) d
       WHERE v.lifecycle_status='in_review' AND actor<>ALL(r.contributors)
       AND authorization_permits(actor,'recipe.review.'||d,NULL,p_product,NULL) IS TRUE
       AND NOT EXISTS (SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND (x.domain=d OR x.reviewer_id=actor))
       ORDER BY d) AS my_pending_domains
 FROM master_recipe m JOIN master_recipe_version v ON v.master_recipe_id=m.id
 JOIN LATERAL (SELECT rr.* FROM recipe_review_round rr WHERE rr.recipe_version_id=v.id ORDER BY rr.round_no DESC LIMIT 1) r ON true
 WHERE m.product_id=p_product
 ) q;
 RETURN result;
END $$;

-- Exacte snapshot als TEXT: de JSONB-getallen mogen niet ongemerkt door
-- JavaScript Number worden afgerond. HTTP retourneert deze tekst expliciet.
CREATE FUNCTION recipe_review_dossier(p_round uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; product uuid; r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; result jsonb;
BEGIN
 actor:=execution_transaction_actor();
 SELECT m.product_id INTO product FROM recipe_review_round rr JOIN master_recipe_version x ON x.id=rr.recipe_version_id
 JOIN master_recipe m ON m.id=x.master_recipe_id WHERE rr.id=p_round;
 IF recipe_review_read_permitted(actor,product) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-beoordelingsleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=p_round;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR SHARE;
 SELECT jsonb_build_object(
 'round', (to_jsonb(r)-'snapshot') || jsonb_build_object('snapshot_text',r.snapshot::text),
 'lifecycle_status',v.lifecycle_status,
 'is_current',v.lifecycle_status IN ('in_review','approved','released','withdrawn')
     AND v.change_no=r.change_no
     AND NOT EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no),
 'decisions',COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.decided_at,d.id) FROM recipe_review_decision d WHERE d.round_id=r.id),'[]'::jsonb),
 'release',(SELECT to_jsonb(z) FROM recipe_release z WHERE z.round_id=r.id),
 'withdrawal',(SELECT to_jsonb(w) FROM recipe_release z JOIN recipe_release_withdrawal w ON w.release_id=z.id WHERE z.round_id=r.id)
 ) INTO result;
 RETURN result;
END $$;

REVOKE ALL ON FUNCTION recipe_review_read_permitted(uuid,uuid),recipe_review_inbox(uuid),recipe_review_dossier(uuid) FROM PUBLIC;
-- Uitsluitend leestoegang; conceptmutaties en besluiten blijven onder de
-- bestaande afzonderlijke capabilities en herbevestiging.

-- Migratie 0125: vrijgavevalidatie voor bevoegde beoordelaars.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION recipe_release_validation(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; actor uuid; n integer; state text; blockers jsonb;
BEGIN
 actor:=execution_transaction_actor();
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 IF product IS NULL THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgaveleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT change_no,lifecycle_status INTO n,state FROM master_recipe_version WHERE id=p_version FOR SHARE;
 -- Geen leestoegang tot niet-ingediende of opnieuw geopende concepten
 -- voor beoordelaars; auteurs behouden hun bestaande conceptrecht.
 IF authorization_permits(actor,'recipe.draft.manage',NULL,product,NULL) IS NOT TRUE AND
   (state='draft' OR recipe_review_read_permitted(actor,product) IS NOT TRUE OR
    NOT EXISTS (SELECT 1 FROM recipe_review_round WHERE recipe_version_id=p_version)) THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgaveleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT COALESCE(jsonb_agg(to_jsonb(b) ORDER BY b.code,b.record_id),'[]'::jsonb) INTO blockers FROM recipe_release_blockers(p_version) b;
 RETURN jsonb_build_object('recipe_version_id',p_version,'change_no',n,'lifecycle_status',state,
 'content_valid',jsonb_array_length(blockers)=0,'blockers',blockers);
END $$;
REVOKE ALL ON FUNCTION recipe_release_validation(uuid) FROM PUBLIC;
-- Bestaande mes_app-executerechten blijven behouden; geen nieuwe grants.

-- 0126: persoonlijke productkeuze voor MBR-concepten en beoordelingsdossiers.
SET search_path = fabriek, public;
CREATE FUNCTION recipe_products() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id',p.id,'code',p.code,'name',p.naam,
 'can_edit',authorization_permits(actor,'recipe.draft.manage',NULL,p.id,NULL) IS TRUE,
 'can_review',recipe_review_read_permitted(actor,p.id) IS TRUE) ORDER BY p.code)
 FROM product p WHERE p.actief AND recipe_review_read_permitted(actor,p.id) IS TRUE),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION recipe_products() FROM PUBLIC;

-- 0127: beperkte gedeelde referentiecatalogus voor productgebonden MBR-beheer.
SET search_path = fabriek, public;

CREATE FUNCTION recipe_reference_catalog(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN jsonb_build_object(
   'materials', COALESCE((SELECT jsonb_agg(jsonb_build_object(
     'id',v.id,'material_code',d.code,'revision',v.revision,'name',v.name,
     'unit',v.unit,'measurement_unit_id',v.measurement_unit_id)
     ORDER BY d.code,v.revision DESC)
     FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id),'[]'::jsonb),
   'qualifications', COALESCE((SELECT jsonb_agg(jsonb_build_object('code',q.code,'description',q.description)
     ORDER BY q.code) FROM qualification q),'[]'::jsonb)
 );
END $$;
REVOKE ALL ON FUNCTION recipe_reference_catalog(uuid) FROM PUBLIC;

-- 0128: historische beoordelingsrondes binnen bestaande persoonlijke productscope.
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION recipe_review_inbox(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
 actor:=execution_transaction_actor();
 IF recipe_review_read_permitted(actor,p_product) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-beoordelingsleestoegang' USING ERRCODE='42501';
 END IF;
 SELECT COALESCE(jsonb_agg(to_jsonb(q) ORDER BY q.recipe_code,q.revision DESC,q.round_no DESC),'[]'::jsonb) INTO result
 FROM (
 SELECT m.id AS master_recipe_id,m.code AS recipe_code,v.id AS recipe_version_id,v.revision,
 v.lifecycle_status,r.id AS round_id,r.round_no,r.change_no,
 r.snapshot->'current'->'header'->>'name' AS name,r.required_reviews,
 ARRAY(SELECT d.domain FROM recipe_review_decision d WHERE d.round_id=r.id AND d.decision='approve' ORDER BY d.domain) AS approved_domains,
 ARRAY(SELECT d FROM unnest(r.required_reviews) d
       WHERE v.lifecycle_status='in_review' AND r.change_no=v.change_no AND actor<>ALL(r.contributors)
       AND NOT EXISTS (SELECT 1 FROM recipe_review_round newer WHERE newer.recipe_version_id=v.id AND newer.round_no>r.round_no)
       AND authorization_permits(actor,'recipe.review.'||d,NULL,p_product,NULL) IS TRUE
       AND NOT EXISTS (SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND (x.domain=d OR x.reviewer_id=actor))
       ORDER BY d) AS my_pending_domains
 FROM master_recipe m JOIN master_recipe_version v ON v.master_recipe_id=m.id
 JOIN recipe_review_round r ON r.recipe_version_id=v.id
 WHERE m.product_id=p_product
 ) q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION recipe_review_inbox(uuid) FROM PUBLIC;

-- Migratie 0129: consistente accountlock bij persoonlijk gebonden transacties.
SET search_path = fabriek, public;

-- Sessiebewijs blijft ongewijzigd gevalideerd. Neem de exclusieve accountlock
-- meteen bij het binden, vóór een objectlock of gedeelde accountlock.
-- Anders kunnen twee bevestigde besluiten van dezelfde gebruiker beide
-- FOR SHARE vasthouden en vervolgens bij FOR UPDATE op elkaar wachten.
-- Alleen gebonden transacties per account worden geserialiseerd; de losse
-- sessiecontrole execution_session_actor blijft een gedeelde read-lock.
CREATE OR REPLACE FUNCTION execution_bind_transaction(p_proof text,p_expected uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    IF p_proof IS NULL OR length(p_proof)<>64 OR p_proof !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'Persoonlijke uitvoeringssessie ongeldig' USING ERRCODE='42501';
    END IF;
    SELECT g.id INTO v_actor FROM execution_session s JOIN gebruiker g ON g.id=s.user_id
       WHERE s.proof_hash=public.digest(p_proof,'sha256')
         AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp()
         AND s.session_version=g.session_version AND g.actief AND NOT g.gedeeld
         AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm'
         AND g.id=p_expected
       FOR UPDATE OF g;
    IF v_actor IS NULL OR v_actor IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Persoonlijke uitvoeringssessie ongeldig' USING ERRCODE='42501';
    END IF;
    PERFORM set_config('fabriek.execution_proof',p_proof,true);
    RETURN v_actor;
END $$;
REVOKE ALL ON FUNCTION execution_bind_transaction(text,uuid) FROM PUBLIC;

-- Migratie 0130: intern middelenhiërarchiefundament (#114.2).
SET search_path = fabriek, public;

-- Stabiele functionele hiërarchieknooppunten; geen fysieke assetidentiteit.
CREATE TABLE equipment_hierarchy (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code = btrim(code) AND code ~ '[^[:space:]]'),
    name text NOT NULL CHECK (name ~ '[^[:space:]]'),
    level text NOT NULL CHECK (level IN ('enterprise','site','area','cell','unit')),
    parent_id uuid,
    parent_level text GENERATED ALWAYS AS (
        CASE level WHEN 'site' THEN 'enterprise' WHEN 'area' THEN 'site'
                   WHEN 'cell' THEN 'area' WHEN 'unit' THEN 'cell' END
    ) STORED,
    UNIQUE (id, level),
    CHECK ((level = 'enterprise') = (parent_id IS NULL)),
    FOREIGN KEY (parent_id, parent_level) REFERENCES equipment_hierarchy(id, level)
);
CREATE INDEX equipment_hierarchy_parent ON equipment_hierarchy(parent_id);

-- Geen hernummering, verplaatsing of verwijdering buiten een toekomstig
-- gecontroleerd lifecyclecontract; de eigenaar kan de naam corrigeren.
CREATE FUNCTION equipment_hierarchy_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Middelenhiërarchie mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.code,NEW.level,NEW.parent_id) IS DISTINCT FROM
       (OLD.id,OLD.code,OLD.level,OLD.parent_id) THEN
        RAISE EXCEPTION 'Middelenhiërarchie-identiteit en ouder zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_hierarchy_identity_guard
    BEFORE UPDATE OR DELETE ON equipment_hierarchy
    FOR EACH ROW EXECUTE FUNCTION equipment_hierarchy_identity_guard();

-- Geen applicatie-interface of automatische historische mapping.
-- De bestaande 0077/0078 ACL-allowlists kennen deze tabel geen rechten toe.
REVOKE ALL ON equipment_hierarchy FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_hierarchy_identity_guard() FROM PUBLIC;

-- Migratie 0131: intern middelen- en classificatiefundament (#114.3).
SET search_path = fabriek, public;

-- Permanente classificatie-identiteit; nog geen receptvrijgavebewijs.
CREATE TABLE equipment_class (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code = btrim(code) AND code ~ '[^[:space:]]'),
    name text NOT NULL CHECK (name ~ '[^[:space:]]')
);

-- Functionele identiteit, los van de later toegewezen fysieke asset.
CREATE TABLE equipment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code = btrim(code) AND code ~ '[^[:space:]]'),
    name text NOT NULL CHECK (name ~ '[^[:space:]]'),
    hierarchy_id uuid NOT NULL REFERENCES equipment_hierarchy(id)
);
CREATE INDEX equipment_hierarchy_id_idx ON equipment(hierarchy_id);

-- N:M classificatie; wijziging en intrekking vereisen later een lifecyclecontract.
CREATE TABLE equipment_class_assignment (
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    equipment_class_id uuid NOT NULL REFERENCES equipment_class(id),
    PRIMARY KEY (equipment_id, equipment_class_id)
);
CREATE INDEX equipment_class_assignment_class_idx ON equipment_class_assignment(equipment_class_id);

CREATE FUNCTION equipment_catalog_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Middel of klasse mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.code) IS DISTINCT FROM (OLD.id,OLD.code) THEN
        RAISE EXCEPTION 'Middel- of klasse-identiteit is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_class_identity_guard
    BEFORE UPDATE OR DELETE ON equipment_class
    FOR EACH ROW EXECUTE FUNCTION equipment_catalog_identity_guard();
CREATE TRIGGER equipment_identity_guard
    BEFORE UPDATE OR DELETE ON equipment
    FOR EACH ROW EXECUTE FUNCTION equipment_catalog_identity_guard();

CREATE FUNCTION equipment_location_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.hierarchy_id IS DISTINCT FROM OLD.hierarchy_id THEN
        RAISE EXCEPTION 'Middelenlocatie vereist gecontroleerde verplaatsing' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_location_guard BEFORE UPDATE ON equipment
    FOR EACH ROW EXECUTE FUNCTION equipment_location_guard();

CREATE FUNCTION equipment_class_assignment_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Klassekoppeling vereist gecontroleerde lifecycle' USING ERRCODE='55000';
END $$;
CREATE TRIGGER equipment_class_assignment_guard
    BEFORE UPDATE OR DELETE ON equipment_class_assignment
    FOR EACH ROW EXECUTE FUNCTION equipment_class_assignment_guard();

-- Geen applicatie-interface of automatische historische mapping.
-- De bestaande 0077/0078 ACL-allowlists kennen deze tabellen geen rechten toe.
REVOKE ALL ON equipment_class, equipment, equipment_class_assignment FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_catalog_identity_guard(), equipment_location_guard(), equipment_class_assignment_guard() FROM PUBLIC;

-- Migratie 0132: fysieke assets en historische middeltoewijzing (#114.4).
SET search_path = fabriek, public;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;

CREATE TABLE physical_asset (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code = btrim(code) AND code ~ '[^[:space:]]'),
    name text NOT NULL CHECK (name ~ '[^[:space:]]')
);
CREATE TRIGGER physical_asset_identity_guard
    BEFORE UPDATE OR DELETE ON physical_asset
    FOR EACH ROW EXECUTE FUNCTION equipment_catalog_identity_guard();

-- Een asset kan op een gegeven moment maar aan één functioneel middel
-- gekoppeld zijn. Een middel kan meerdere afzonderlijke assets bevatten.
-- Halfopen intervallen: aansluitende toewijzingen zijn toegestaan.
CREATE TABLE equipment_asset_assignment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    physical_asset_id uuid NOT NULL REFERENCES physical_asset(id),
    valid_from timestamptz NOT NULL CHECK (isfinite(valid_from)),
    valid_until timestamptz,
    CHECK (valid_until IS NULL OR (isfinite(valid_until) AND valid_until > valid_from)),
    EXCLUDE USING gist (
        physical_asset_id WITH =,
        tstzrange(valid_from,valid_until,'[)') WITH &&
    )
);
CREATE INDEX equipment_asset_assignment_equipment_idx ON equipment_asset_assignment(equipment_id);

CREATE FUNCTION equipment_asset_assignment_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Assettoewijzing mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.equipment_id,NEW.physical_asset_id,NEW.valid_from)
        IS DISTINCT FROM (OLD.id,OLD.equipment_id,OLD.physical_asset_id,OLD.valid_from)
       OR OLD.valid_until IS NOT NULL OR NEW.valid_until IS NULL THEN
        RAISE EXCEPTION 'Assettoewijzing mag uitsluitend eenmaal worden afgesloten' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_asset_assignment_guard
    BEFORE UPDATE OR DELETE ON equipment_asset_assignment
    FOR EACH ROW EXECUTE FUNCTION equipment_asset_assignment_guard();

-- Alleen intern fundament; persoonlijke afsluitinterface en audit volgen.
REVOKE ALL ON physical_asset, equipment_asset_assignment FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_asset_assignment_guard() FROM PUBLIC;

-- Migratie 0133: expliciet persoonlijk catalogusbeheer (#114.5a).
SET search_path = fabriek, public;
INSERT INTO authorization_role(code,domain) VALUES ('resource_catalog_manager','maintenance');
INSERT INTO authorization_permission(code,domain) VALUES ('resource.catalog.manage','maintenance');
INSERT INTO authorization_role_permission(role_code,permission_code)
VALUES ('resource_catalog_manager','resource.catalog.manage');

-- Alleen expliciet globale grants; geen impliciete interpretatie van legacy-scopes.
CREATE FUNCTION resource_catalog_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'resource.catalog.manage',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale middelenbeheerbevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

ALTER TABLE equipment_class ADD COLUMN change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0);
CREATE TRIGGER equipment_class_audit AFTER INSERT OR UPDATE ON equipment_class
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION resource_class_create(p_code text,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_class(code,name) VALUES (p_code,p_name) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_class_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_catalog_actor();
    SELECT change_no INTO current_no FROM equipment_class WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Equipmentklasse ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment_class SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;
REVOKE ALL ON FUNCTION resource_catalog_actor(),resource_class_create(text,text),resource_class_rename(uuid,integer,text) FROM PUBLIC;

-- Migratie 0134: persoonlijk beheer van hiërarchie, middelen en fysieke assets (#114.5b).
SET search_path = fabriek, public;

-- Identiteiten, ouders en locaties blijven onveranderlijk. Alleen expliciet globaal beheer.
ALTER TABLE equipment_hierarchy ADD COLUMN change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0);
CREATE TRIGGER equipment_hierarchy_audit AFTER INSERT OR UPDATE ON equipment_hierarchy
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION resource_hierarchy_create(p_code text,p_name text,p_level text,p_parent uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES (p_code,p_name,p_level,p_parent) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_hierarchy_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_catalog_actor();
    SELECT change_no INTO current_no FROM equipment_hierarchy WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Catalogusobject ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment_hierarchy SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

ALTER TABLE equipment ADD COLUMN change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0);
CREATE TRIGGER equipment_audit AFTER INSERT OR UPDATE ON equipment
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION resource_equipment_create(p_code text,p_name text,p_hierarchy uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment(code,name,hierarchy_id) VALUES (p_code,p_name,p_hierarchy) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_equipment_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_catalog_actor();
    SELECT change_no INTO current_no FROM equipment WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Catalogusobject ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

ALTER TABLE physical_asset ADD COLUMN change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0);
CREATE TRIGGER physical_asset_audit AFTER INSERT OR UPDATE ON physical_asset
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION resource_asset_create(p_code text,p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO physical_asset(code,name) VALUES (p_code,p_name) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_asset_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_catalog_actor();
    SELECT change_no INTO current_no FROM physical_asset WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Catalogusobject ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE physical_asset SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION resource_hierarchy_create(text,text,text,uuid),
    resource_hierarchy_rename(uuid,integer,text),
    resource_equipment_create(text,text,uuid),
    resource_equipment_rename(uuid,integer,text),
    resource_asset_create(text,text),
    resource_asset_rename(uuid,integer,text) FROM PUBLIC;

-- Migratie 0135: persoonlijk beheer van klassekoppelingen en assettoewijzingen (#114.5c).
SET search_path = fabriek, public;

-- Permanente auditidentiteit naast de bestaande samengestelde primaire sleutel.
ALTER TABLE equipment_class_assignment ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE;
CREATE TRIGGER equipment_class_assignment_audit AFTER INSERT ON equipment_class_assignment
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER equipment_asset_assignment_audit AFTER INSERT OR UPDATE ON equipment_asset_assignment
    FOR EACH ROW EXECUTE FUNCTION log_config();

CREATE FUNCTION resource_class_assign(p_equipment uuid,p_class uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_class_assignment(equipment_id,equipment_class_id)
        VALUES (p_equipment,p_class) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_asset_assign(p_equipment uuid,p_asset uuid,p_from timestamptz) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_asset_assignment(equipment_id,physical_asset_id,valid_from)
        VALUES (p_equipment,p_asset,p_from) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_asset_close(p_assignment uuid,p_until timestamptz) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    IF p_until IS NULL THEN
        RAISE EXCEPTION 'Afsluitmoment is verplicht' USING ERRCODE='22004';
    END IF;
    UPDATE equipment_asset_assignment SET valid_until=p_until
        WHERE id=p_assignment AND valid_until IS NULL RETURNING id INTO target;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open assettoewijzing ontbreekt of is reeds afgesloten' USING ERRCODE='40001';
    END IF;
    RETURN target;
END $$;

REVOKE ALL ON FUNCTION resource_class_assign(uuid,uuid),
    resource_asset_assign(uuid,uuid,timestamptz),
    resource_asset_close(uuid,timestamptz) FROM PUBLIC;

-- Migratie 0136: expliciete scopes voor middelenbeheer (#114.5d).
SET search_path = fabriek, public;
CREATE TABLE resource_area_scope (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    area_code text NOT NULL UNIQUE CHECK (area_code=btrim(area_code) AND area_code ~ '[^[:space:]]'),
    hierarchy_id uuid NOT NULL UNIQUE,
    hierarchy_level text GENERATED ALWAYS AS ('area'::text) STORED,
    FOREIGN KEY (hierarchy_id,hierarchy_level) REFERENCES equipment_hierarchy(id,level)
);
CREATE TABLE resource_equipment_scope (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    equipment_code text NOT NULL UNIQUE CHECK (equipment_code=btrim(equipment_code) AND equipment_code ~ '[^[:space:]]'),
    equipment_id uuid NOT NULL UNIQUE REFERENCES equipment(id)
);
REVOKE ALL ON resource_area_scope,resource_equipment_scope FROM PUBLIC;
CREATE TRIGGER resource_area_scope_audit AFTER INSERT ON resource_area_scope
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER resource_equipment_scope_audit AFTER INSERT ON resource_equipment_scope
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE FUNCTION resource_scope_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Scopemapping is onveranderlijk; gecontroleerde lifecycle vereist' USING ERRCODE='55000';
END $$;
CREATE TRIGGER resource_area_scope_guard BEFORE UPDATE OR DELETE ON resource_area_scope
    FOR EACH ROW EXECUTE FUNCTION resource_scope_guard();
CREATE TRIGGER resource_equipment_scope_guard BEFORE UPDATE OR DELETE ON resource_equipment_scope
    FOR EACH ROW EXECUTE FUNCTION resource_scope_guard();

-- Context wordt uitsluitend uit de catalogus afgeleid. Geen productcontext.
CREATE FUNCTION resource_scoped_actor(p_hierarchy uuid,p_equipment uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_hierarchy uuid; v_area text; v_equipment text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_equipment IS NOT NULL THEN
        SELECT hierarchy_id INTO v_hierarchy FROM equipment WHERE id=p_equipment;
        SELECT equipment_code INTO v_equipment FROM resource_equipment_scope WHERE equipment_id=p_equipment;
    ELSE
        v_hierarchy:=p_hierarchy;
    END IF;
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=v_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code INTO v_area FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id
        WHERE a.level='area';
    IF authorization_permits(actor,'resource.catalog.manage',v_area,NULL,v_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele middelenbeheerbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;
REVOKE ALL ON FUNCTION resource_scope_guard(),resource_scoped_actor(uuid,uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION resource_hierarchy_create(p_code text,p_name text,p_level text,p_parent uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(p_parent,NULL);
    INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES (p_code,p_name,p_level,p_parent) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE OR REPLACE FUNCTION resource_hierarchy_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_scoped_actor(p_id,NULL);
    SELECT change_no INTO current_no FROM equipment_hierarchy WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Catalogusobject ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment_hierarchy SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE OR REPLACE FUNCTION resource_equipment_create(p_code text,p_name text,p_hierarchy uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(p_hierarchy,NULL);
    INSERT INTO equipment(code,name,hierarchy_id) VALUES (p_code,p_name,p_hierarchy) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE OR REPLACE FUNCTION resource_equipment_rename(p_id uuid,p_expected integer,p_name text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
    PERFORM resource_scoped_actor(NULL,p_id);
    SELECT change_no INTO current_no FROM equipment WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR current_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Catalogusobject ontbreekt of is gewijzigd' USING ERRCODE='40001';
    END IF;
    UPDATE equipment SET name=p_name,change_no=current_no+1
        WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE OR REPLACE FUNCTION resource_class_assign(p_equipment uuid,p_class uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(NULL,p_equipment);
    INSERT INTO equipment_class_assignment(equipment_id,equipment_class_id)
        VALUES (p_equipment,p_class) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE OR REPLACE FUNCTION resource_asset_close(p_assignment uuid,p_until timestamptz) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(NULL,(SELECT equipment_id FROM equipment_asset_assignment WHERE id=p_assignment));
    IF p_until IS NULL THEN
        RAISE EXCEPTION 'Afsluitmoment is verplicht' USING ERRCODE='22004';
    END IF;
    UPDATE equipment_asset_assignment SET valid_until=p_until
        WHERE id=p_assignment AND valid_until IS NULL RETURNING id INTO target;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open assettoewijzing ontbreekt of is reeds afgesloten' USING ERRCODE='40001';
    END IF;
    RETURN target;
END $$;

-- Migratie 0137: persoonlijk beheer van expliciete scopemappings (#114.5d).
SET search_path = fabriek, public;
-- Afzonderlijke security-permissie, geen automatische grants of uitbreiding bestaande rollen.
INSERT INTO authorization_role(code,domain) VALUES ('resource_scope_administrator','security');
INSERT INTO authorization_permission(code,domain) VALUES ('resource.scope.manage','security');
INSERT INTO authorization_role_permission(role_code,permission_code)
VALUES ('resource_scope_administrator','resource.scope.manage');

CREATE FUNCTION resource_scope_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'resource.scope.manage',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen globale persoonlijke scopemappingbevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

CREATE FUNCTION resource_area_scope_create(p_code text,p_hierarchy uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scope_actor();
    INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES (p_code,p_hierarchy) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_equipment_scope_create(p_code text,p_equipment uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scope_actor();
    INSERT INTO resource_equipment_scope(equipment_code,equipment_id) VALUES (p_code,p_equipment) RETURNING id INTO target;
    RETURN target;
END $$;
REVOKE ALL ON FUNCTION resource_scope_actor(),resource_area_scope_create(text,uuid),
    resource_equipment_scope_create(text,uuid) FROM PUBLIC;

-- Migratie 0138: persoonlijke beperkte leesinterface (#114.6a).
SET search_path = fabriek, public;

-- Dezelfde vertrouwde context als bij de mutaties. Interne helper, geen app-ACL.
CREATE FUNCTION resource_catalog_visible(p_actor uuid,p_hierarchy uuid,p_equipment uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE location AS (
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h
        WHERE h.id=CASE WHEN p_equipment IS NULL THEN p_hierarchy
                        ELSE (SELECT e.hierarchy_id FROM equipment e WHERE e.id=p_equipment) END
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN location l ON h.id=l.parent_id
    )
    SELECT authorization_permits(p_actor,'resource.catalog.manage',
        (SELECT s.area_code FROM location l JOIN resource_area_scope s ON s.hierarchy_id=l.id WHERE l.level='area'),
        NULL,
        (SELECT s.equipment_code FROM resource_equipment_scope s WHERE s.equipment_id=p_equipment))
$$;

-- Expliciete projectie; geen directe tabeltoegang of client-scope.
-- Voor begrensde beheerders alleen toegestane middelen en hun eigen historie.
-- Globale klassen mogen als referentie worden gelezen, maar alleen wanneer
-- ten minste één concrete cataloguscontext is toegestaan.
CREATE FUNCTION resource_catalog_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_global boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    v_global:=authorization_permits(actor,'resource.catalog.manage',NULL,NULL,NULL);
    WITH visible_equipment AS MATERIALIZED (
        SELECT e.id,e.code,e.name,e.hierarchy_id,e.change_no FROM equipment e
        WHERE resource_catalog_visible(actor,NULL,e.id)
    ), visible_hierarchy AS MATERIALIZED (
        SELECT h.id,h.code,h.name,h.level,h.parent_id,h.change_no FROM equipment_hierarchy h
        WHERE resource_catalog_visible(actor,h.id,NULL)
    ), visible_assignments AS MATERIALIZED (
        SELECT a.id,a.equipment_id,a.physical_asset_id,a.valid_from,a.valid_until
        FROM equipment_asset_assignment a JOIN visible_equipment e ON e.id=a.equipment_id
    )
    SELECT jsonb_build_object(
        'global',v_global,
        'hierarchy',coalesce((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.code) FROM visible_hierarchy h),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.code) FROM visible_equipment e),'[]'::jsonb),
        'classes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'code',c.code,'name',c.name,'change_no',c.change_no) ORDER BY c.code)
            FROM equipment_class c WHERE v_global OR EXISTS (SELECT 1 FROM visible_equipment) OR EXISTS (SELECT 1 FROM visible_hierarchy)),'[]'::jsonb),
        'class_assignments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'equipment_id',a.equipment_id,'equipment_class_id',a.equipment_class_id) ORDER BY a.id)
            FROM equipment_class_assignment a JOIN visible_equipment e ON e.id=a.equipment_id),'[]'::jsonb),
        'assets',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'code',a.code,'name',a.name,'change_no',a.change_no) ORDER BY a.code)
            FROM physical_asset a WHERE v_global OR EXISTS (SELECT 1 FROM visible_assignments x WHERE x.physical_asset_id=a.id)),'[]'::jsonb),
        'asset_assignments',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.valid_from,a.id) FROM visible_assignments a),'[]'::jsonb)
    ) INTO result;
    IF NOT v_global AND jsonb_array_length(result->'hierarchy')=0 AND jsonb_array_length(result->'equipment')=0 THEN
        RAISE EXCEPTION 'Geen actuele zichtbare middelenbeheercontext' USING ERRCODE='42501';
    END IF;
    RETURN result;
END $$;

-- Security mag alleen identifiers en namen lezen die voor mapping nodig zijn;
-- geen classificatie, assethistorie of inhoudelijke mutatie.
CREATE FUNCTION resource_scope_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_scope_actor();
    RETURN jsonb_build_object(
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level='area'),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,'hierarchy_id',e.hierarchy_id) ORDER BY e.code)
            FROM equipment e),'[]'::jsonb),
        'area_scopes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'area_code',s.area_code,'hierarchy_id',s.hierarchy_id) ORDER BY s.area_code)
            FROM resource_area_scope s),'[]'::jsonb),
        'equipment_scopes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'equipment_code',s.equipment_code,'equipment_id',s.equipment_id) ORDER BY s.equipment_code)
            FROM resource_equipment_scope s),'[]'::jsonb)
    );
END $$;
REVOKE ALL ON FUNCTION resource_catalog_visible(uuid,uuid,uuid),resource_catalog_list(),resource_scope_list() FROM PUBLIC;

-- Migratie 0139: intern fundament voor getypeerde numerieke middelenkenmerken (#115.1).
SET search_path = fabriek, public;

CREATE TABLE equipment_property_definition (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code = btrim(code) AND code ~ '[^[:space:]]' AND length(code)<=100),
    name text NOT NULL CHECK (name ~ '[^[:space:]]' AND length(name)<=250),
    quantity_kind_id uuid NOT NULL REFERENCES quantity_kind(id),
    measurement_unit_id uuid NOT NULL,
    FOREIGN KEY (quantity_kind_id,measurement_unit_id) REFERENCES measurement_unit(quantity_kind_id,id)
);

CREATE TABLE equipment_capability (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    property_definition_id uuid NOT NULL REFERENCES equipment_property_definition(id),
    UNIQUE (equipment_id,property_definition_id)
);
CREATE INDEX equipment_capability_property_idx ON equipment_capability(property_definition_id);

CREATE TABLE equipment_capability_revision (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    capability_id uuid NOT NULL REFERENCES equipment_capability(id),
    revision integer NOT NULL CHECK (revision>0),
    value numeric NOT NULL CHECK (value NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    reason text NOT NULL CHECK (reason ~ '[^[:space:]]' AND length(reason)<=2000),
    UNIQUE (capability_id,revision)
);

-- Eerste slice: identiteit en historie append-only, ook voor de eigenaar.
-- Naamcorrectie en persoonlijke actorbinding volgen in de beheerinterface.
CREATE FUNCTION equipment_capability_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Middeleneigenschap of revisie is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER equipment_property_definition_immutable
    BEFORE UPDATE OR DELETE ON equipment_property_definition
    FOR EACH ROW EXECUTE FUNCTION equipment_capability_immutable();
CREATE TRIGGER equipment_capability_immutable
    BEFORE UPDATE OR DELETE ON equipment_capability
    FOR EACH ROW EXECUTE FUNCTION equipment_capability_immutable();
CREATE TRIGGER equipment_capability_revision_immutable
    BEFORE UPDATE OR DELETE ON equipment_capability_revision
    FOR EACH ROW EXECUTE FUNCTION equipment_capability_immutable();

-- Volgorde en serialisatie per capability. De persoonlijke beheerfunctie
-- controleert later bovendien de door de gebruiker verwachte vorige revisie.
CREATE FUNCTION equipment_capability_revision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE previous_revision integer;
BEGIN
    PERFORM id FROM equipment_capability WHERE id=NEW.capability_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende capability' USING ERRCODE='23503';
    END IF;
    SELECT coalesce(max(revision),0) INTO previous_revision
        FROM equipment_capability_revision WHERE capability_id=NEW.capability_id;
    IF NEW.revision::bigint <> previous_revision::bigint+1 THEN
        RAISE EXCEPTION 'Ongeldige of verouderde capabilityrevisie' USING ERRCODE='40001';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_capability_revision_guard
    BEFORE INSERT ON equipment_capability_revision
    FOR EACH ROW EXECUTE FUNCTION equipment_capability_revision_guard();

REVOKE ALL ON equipment_property_definition,equipment_capability,equipment_capability_revision FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_capability_immutable(),equipment_capability_revision_guard() FROM PUBLIC;

-- Migratie 0140: persoonlijk beheer van getypeerde middelenkenmerken (#115.1c).
SET search_path = fabriek, public;

CREATE TRIGGER equipment_property_definition_audit AFTER INSERT ON equipment_property_definition
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER equipment_capability_audit AFTER INSERT ON equipment_capability
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER equipment_capability_revision_audit AFTER INSERT ON equipment_capability_revision
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Eigenschapsdefinities zijn globale referentiegegevens.
CREATE FUNCTION resource_property_create(p_code text,p_name text,p_kind uuid,p_unit uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id)
        VALUES (p_code,p_name,p_kind,p_unit) RETURNING id INTO target;
    RETURN target;
END $$;

-- Identiteit en eerste revisie in dezelfde transactie; geen lege capability
-- via de applicatie. Een fout in de revisie draait ook de identiteit terug.
CREATE FUNCTION resource_capability_create(p_equipment uuid,p_property uuid,p_value numeric,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
    actor:=resource_scoped_actor(NULL,p_equipment);
    INSERT INTO equipment_capability(equipment_id,property_definition_id)
        VALUES (p_equipment,p_property) RETURNING id INTO target;
    INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason)
        VALUES (target,1,p_value,actor,p_reason);
    RETURN target;
END $$;

-- Autoriseer op de onveranderlijke, serverzijdig afgeleide middelcontext.
-- Onbekende doelen worden niet als globale scope behandeld.
CREATE FUNCTION resource_capability_revise(p_capability uuid,p_expected integer,p_value numeric,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_equipment uuid; previous_revision integer; next_revision integer;
BEGIN
    SELECT equipment_id INTO v_equipment FROM equipment_capability WHERE id=p_capability;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actuele middelenbeheerbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    actor:=resource_scoped_actor(NULL,v_equipment);
    PERFORM id FROM equipment_capability WHERE id=p_capability FOR UPDATE;
    SELECT coalesce(max(revision),0) INTO previous_revision
        FROM equipment_capability_revision WHERE capability_id=p_capability;
    IF previous_revision=0 OR previous_revision IS DISTINCT FROM p_expected OR previous_revision=2147483647 THEN
        RAISE EXCEPTION 'Capability ontbreekt of revisie is verouderd' USING ERRCODE='40001';
    END IF;
    next_revision:=previous_revision+1;
    INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason)
        VALUES (p_capability,next_revision,p_value,actor,p_reason);
    RETURN next_revision;
END $$;

REVOKE ALL ON FUNCTION resource_property_create(text,text,uuid,uuid),
    resource_capability_create(uuid,uuid,numeric,text),
    resource_capability_revise(uuid,integer,numeric,text) FROM PUBLIC;

-- Migratie 0141: expliciete technische capaciteitsaanwijzing (#115.2b).
SET search_path = fabriek, public;

-- Geen tweede waarde of eenheid: beide volgen uit de capability.
CREATE TABLE equipment_capacity (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    capability_id uuid NOT NULL UNIQUE REFERENCES equipment_capability(id)
);

CREATE FUNCTION equipment_capacity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_value numeric;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Capaciteitsaanwijzing vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment_capability WHERE id=NEW.capability_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende capability' USING ERRCODE='23503';
    END IF;
    SELECT value INTO current_value FROM equipment_capability_revision
        WHERE capability_id=NEW.capability_id ORDER BY revision DESC LIMIT 1;
    IF NOT FOUND OR current_value<=0 OR current_value IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) THEN
        RAISE EXCEPTION 'Technische capaciteit vereist een positieve eindige actuele waarde' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_capacity_guard BEFORE INSERT ON equipment_capacity
    FOR EACH ROW EXECUTE FUNCTION equipment_capacity_guard();
CREATE TRIGGER equipment_capacity_immutable BEFORE UPDATE OR DELETE ON equipment_capacity
    FOR EACH ROW EXECUTE FUNCTION equipment_capability_immutable();

-- Gebruik dezelfde rijlock bij beide schrijfpaden. Read committed is nodig
-- voor een verse snapshot na de lock; hogere isolatieniveaus zijn hier niet
-- ondersteund omdat een aanwijzing anders buiten de snapshot kan vallen.
CREATE OR REPLACE FUNCTION equipment_capability_revision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE previous_revision integer;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Capabilityrevisie vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment_capability WHERE id=NEW.capability_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende capability' USING ERRCODE='23503';
    END IF;
    SELECT coalesce(max(revision),0) INTO previous_revision
        FROM equipment_capability_revision WHERE capability_id=NEW.capability_id;
    IF NEW.revision::bigint <> previous_revision::bigint+1 THEN
        RAISE EXCEPTION 'Ongeldige of verouderde capabilityrevisie' USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM equipment_capacity WHERE capability_id=NEW.capability_id)
       AND (NEW.value<=0 OR NEW.value IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)) THEN
        RAISE EXCEPTION 'Technische capaciteit vereist een positieve eindige waarde' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON equipment_capacity FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_capacity_guard(),equipment_capability_revision_guard() FROM PUBLIC;

-- Migratie 0142: persoonlijke technische capaciteitsaanwijzing (#115.2c).
SET search_path = fabriek, public;

CREATE TRIGGER equipment_capacity_audit AFTER INSERT ON equipment_capacity
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- Scope uit de onveranderlijke capability, geen door de client gekozen scope.
-- Verlang de expliciet beoordeelde revisie, ook als de nieuwe waarde positief is.
CREATE FUNCTION resource_capacity_designate(p_capability uuid,p_expected integer) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_equipment uuid; current_revision integer; target uuid;
BEGIN
    SELECT equipment_id INTO v_equipment FROM equipment_capability WHERE id=p_capability;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actuele middelenbeheerbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    PERFORM resource_scoped_actor(NULL,v_equipment);
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Capaciteitsaanwijzing vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment_capability WHERE id=p_capability FOR UPDATE;
    SELECT max(revision) INTO current_revision
        FROM equipment_capability_revision WHERE capability_id=p_capability;
    IF current_revision IS NULL OR current_revision IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Capability ontbreekt of revisie is verouderd' USING ERRCODE='40001';
    END IF;
    INSERT INTO equipment_capacity(capability_id)
        VALUES (p_capability) RETURNING id INTO target;
    RETURN target;
END $$;
REVOKE ALL ON FUNCTION resource_capacity_designate(uuid,integer) FROM PUBLIC;

-- Migratie 0143: interne technische geschiktheidsvergelijking (#115.2d).
SET search_path = fabriek, public;

-- Eén klasse en optioneel één expliciet numeriek criterium per vergelijking.
-- Geen beschikbaarheids-, allocatie-, veiligheids- of vrijgavebesluit.
CREATE FUNCTION equipment_suitability(
    p_equipment uuid,p_class uuid,p_property uuid DEFAULT NULL,
    p_unit uuid DEFAULT NULL,p_operator text DEFAULT NULL,
    p_limit numeric DEFAULT NULL,p_capacity boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    class_status text; property_status text; property_reason text;
    result_status text; v_revision uuid; v_value numeric;
    v_unit uuid; v_designated boolean; v_match boolean;
BEGIN
    IF p_equipment IS NULL OR p_class IS NULL OR p_capacity IS NULL
       OR (p_property IS NULL AND (p_unit IS NOT NULL OR p_operator IS NOT NULL OR p_limit IS NOT NULL OR p_capacity))
       OR (p_property IS NOT NULL AND (p_unit IS NULL OR p_operator IS NULL
           OR p_operator NOT IN ('minimum','maximum','equal') OR p_limit IS NULL
           OR p_limit IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
           OR (p_capacity AND (p_operator<>'minimum' OR p_limit<=0)))) THEN
        RAISE EXCEPTION 'Ongeldig technisch geschiktheidscriterium' USING ERRCODE='22023';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM equipment WHERE id=p_equipment)
       OR NOT EXISTS (SELECT 1 FROM equipment_class WHERE id=p_class) THEN
        class_status:='unknown';
    ELSIF EXISTS (SELECT 1 FROM equipment_class_assignment
                  WHERE equipment_id=p_equipment AND equipment_class_id=p_class) THEN
        class_status:='suitable';
    ELSE
        class_status:='unsuitable';
    END IF;

    IF p_property IS NOT NULL THEN
        property_status:='unknown';
        SELECT d.measurement_unit_id INTO v_unit FROM equipment_property_definition d WHERE d.id=p_property;
        IF NOT FOUND THEN
            property_reason:='unknown_property';
        ELSIF v_unit IS DISTINCT FROM p_unit THEN
            property_reason:='unit_mismatch';
        ELSE
            SELECT v.id,v.value,EXISTS(SELECT 1 FROM equipment_capacity x WHERE x.capability_id=c.id)
                INTO v_revision,v_value,v_designated
                FROM equipment_capability c
                JOIN LATERAL (SELECT id,value FROM equipment_capability_revision
                    WHERE capability_id=c.id ORDER BY revision DESC LIMIT 1) v ON true
                WHERE c.equipment_id=p_equipment AND c.property_definition_id=p_property;
            IF NOT FOUND THEN
                property_reason:='missing_capability';
            ELSIF p_capacity AND NOT v_designated THEN
                property_reason:='missing_capacity_designation';
            ELSE
                v_match:=CASE p_operator WHEN 'minimum' THEN v_value>=p_limit
                    WHEN 'maximum' THEN v_value<=p_limit ELSE v_value=p_limit END;
                property_status:=CASE WHEN v_match THEN 'suitable' ELSE 'unsuitable' END;
                property_reason:=CASE WHEN v_match THEN 'criterion_met' ELSE 'criterion_not_met' END;
            END IF;
        END IF;
    END IF;

    -- Een bewezen negatief criterium heeft voorrang op onbekende gegevens.
    result_status:=CASE WHEN class_status='unsuitable' OR property_status='unsuitable' THEN 'unsuitable'
        WHEN class_status='unknown' OR property_status='unknown' THEN 'unknown'
        ELSE 'suitable' END;
    RETURN jsonb_build_object('status',result_status,'equipment_id',p_equipment,
        'class',jsonb_build_object('id',p_class,'status',class_status),
        'property',CASE WHEN p_property IS NULL THEN NULL ELSE jsonb_build_object(
            'id',p_property,'status',property_status,'reason',property_reason,
            'required_unit_id',p_unit,'actual_unit_id',v_unit,'operator',p_operator,
            'limit',p_limit::text,'capacity_required',p_capacity,
            'revision_id',v_revision,'actual_value',v_value::text) END);
END $$;

REVOKE ALL ON FUNCTION equipment_suitability(uuid,uuid,uuid,uuid,text,numeric,boolean) FROM PUBLIC;

-- Migratie 0144: interne technische middelenstatus (#115.3b).
SET search_path = fabriek, public;

CREATE TABLE equipment_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    revision integer NOT NULL CHECK (revision>0),
    status text NOT NULL CHECK (status IN ('blocked','available')),
    reason text NOT NULL CHECK (reason ~ '[^[:space:]]' AND length(reason)<=2000),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    UNIQUE (equipment_id,revision)
);

-- Dezelfde middelrij serialiseert alle statusovergangen.
CREATE FUNCTION equipment_status_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE previous_revision integer; previous_status text;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelenstatus vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment WHERE id=NEW.equipment_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend middel' USING ERRCODE='23503';
    END IF;
    SELECT revision,status INTO previous_revision,previous_status
        FROM equipment_status_history WHERE equipment_id=NEW.equipment_id
        ORDER BY revision DESC LIMIT 1;
    IF NEW.revision::bigint IS DISTINCT FROM coalesce(previous_revision,0)::bigint+1 THEN
        RAISE EXCEPTION 'Ongeldige of verouderde statusrevisie' USING ERRCODE='40001';
    END IF;
    IF previous_status IS NOT NULL AND NEW.status=previous_status THEN
        RAISE EXCEPTION 'Middelenstatus is al geregistreerd' USING ERRCODE='23514';
    END IF;
    NEW.created_at:=clock_timestamp();
    RETURN NEW;
END $$;
CREATE FUNCTION equipment_status_history_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Middelenstatushistorie is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER equipment_status_history_guard BEFORE INSERT ON equipment_status_history
    FOR EACH ROW EXECUTE FUNCTION equipment_status_history_guard();
CREATE TRIGGER equipment_status_history_immutable BEFORE UPDATE OR DELETE ON equipment_status_history
    FOR EACH ROW EXECUTE FUNCTION equipment_status_history_immutable();

REVOKE ALL ON equipment_status_history FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_status_history_guard(),equipment_status_history_immutable() FROM PUBLIC;

-- Migratie 0145: persoonlijke technische statusmutatie (#115.3c).
SET search_path = fabriek, public;

INSERT INTO authorization_role(code,domain) VALUES ('resource_status_manager','maintenance');
INSERT INTO authorization_permission(code,domain) VALUES ('resource.status.manage','maintenance');
INSERT INTO authorization_role_permission(role_code,permission_code)
VALUES ('resource_status_manager','resource.status.manage');

CREATE FUNCTION resource_status_set(p_equipment uuid,p_expected integer,p_status text,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_hierarchy uuid; v_area text; v_equipment text;
    previous_revision integer; next_revision integer;
BEGIN
    actor:=execution_transaction_actor();
    SELECT hierarchy_id INTO v_hierarchy FROM equipment WHERE id=p_equipment;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actuele statusbevoegdheid voor dit middel' USING ERRCODE='42501';
    END IF;
    SELECT equipment_code INTO v_equipment FROM resource_equipment_scope WHERE equipment_id=p_equipment;
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=v_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code INTO v_area FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id
        WHERE a.level='area';
    IF authorization_permits(actor,'resource.status.manage',v_area,NULL,v_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele statusbevoegdheid voor dit middel' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelenstatus vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment WHERE id=p_equipment FOR UPDATE;
    -- Controleer het persoonlijke bewijs opnieuw na eventueel wachten op de lock.
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'resource.status.manage',v_area,NULL,v_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele statusbevoegdheid voor dit middel' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(max(revision),0) INTO previous_revision
        FROM equipment_status_history WHERE equipment_id=p_equipment;
    IF previous_revision IS DISTINCT FROM p_expected OR previous_revision=2147483647 THEN
        RAISE EXCEPTION 'Middelenstatus is gewijzigd; herlaad de actuele revisie' USING ERRCODE='40001';
    END IF;
    next_revision:=previous_revision+1;
    INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by)
        VALUES (p_equipment,next_revision,p_status,p_reason,actor);
    RETURN next_revision;
END $$;

CREATE TRIGGER equipment_status_history_audit AFTER INSERT ON equipment_status_history
    FOR EACH ROW EXECUTE FUNCTION log_config();
REVOKE ALL ON FUNCTION resource_status_set(uuid,integer,text,text) FROM PUBLIC;

-- Migratie 0146: interne werkstation-middelenkoppeling (#115.4b).
SET search_path = fabriek, public;

CREATE TABLE equipment_workstation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    pc_id uuid NOT NULL REFERENCES pc(id),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    opened_by uuid NOT NULL REFERENCES gebruiker(id),
    opened_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(opened_at)),
    open_reason text NOT NULL CHECK (open_reason ~ '[^[:space:]]' AND length(open_reason)<=2000),
    closed_by uuid REFERENCES gebruiker(id),
    closed_at timestamptz,
    close_reason text,
    CHECK (
        (closed_by IS NULL AND closed_at IS NULL AND close_reason IS NULL)
        OR (closed_by IS NOT NULL AND closed_at IS NOT NULL AND close_reason IS NOT NULL
            AND isfinite(closed_at) AND closed_at>=opened_at
            AND close_reason ~ '[^[:space:]]' AND length(close_reason)<=2000)
    )
);
CREATE UNIQUE INDEX equipment_workstation_active_pair
    ON equipment_workstation(pc_id,equipment_id) WHERE closed_at IS NULL;
CREATE INDEX equipment_workstation_pc_history_idx ON equipment_workstation(pc_id,equipment_id,opened_at);
CREATE INDEX equipment_workstation_equipment_idx ON equipment_workstation(equipment_id);

CREATE FUNCTION equipment_workstation_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_active boolean; v_latest_close timestamptz;
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Werkstationhistorie mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Werkstationkoppeling vereist read committed' USING ERRCODE='25001';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.pc_id,NEW.equipment_id,NEW.opened_by,NEW.opened_at,NEW.open_reason)
            IS DISTINCT FROM (OLD.id,OLD.pc_id,OLD.equipment_id,OLD.opened_by,OLD.opened_at,OLD.open_reason)
            OR OLD.closed_at IS NOT NULL OR NEW.closed_at IS NULL THEN
            RAISE EXCEPTION 'Werkstationkoppeling mag uitsluitend eenmaal worden afgesloten' USING ERRCODE='55000';
        END IF;
    END IF;
    SELECT actief INTO v_active FROM pc WHERE id=NEW.pc_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend werkstation' USING ERRCODE='23503';
    END IF;
    IF TG_OP='INSERT' THEN
        IF NOT v_active THEN
            RAISE EXCEPTION 'Inactief werkstation kan niet worden gekoppeld' USING ERRCODE='23514';
        END IF;
        IF NEW.closed_by IS NOT NULL OR NEW.closed_at IS NOT NULL OR NEW.close_reason IS NOT NULL THEN
            RAISE EXCEPTION 'Nieuwe werkstationkoppeling moet open zijn' USING ERRCODE='23514';
        END IF;
        NEW.opened_at:=clock_timestamp();
        SELECT max(closed_at) INTO v_latest_close FROM equipment_workstation
            WHERE pc_id=NEW.pc_id AND equipment_id=NEW.equipment_id;
        IF v_latest_close IS NOT NULL AND NEW.opened_at<v_latest_close THEN
            RAISE EXCEPTION 'Serverklok ligt voor laatste afsluiting' USING ERRCODE='23514';
        END IF;
    ELSE
        NEW.closed_at:=clock_timestamp();
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER equipment_workstation_guard
    BEFORE INSERT OR UPDATE OR DELETE ON equipment_workstation
    FOR EACH ROW EXECUTE FUNCTION equipment_workstation_guard();

REVOKE ALL ON equipment_workstation FROM PUBLIC;
REVOKE ALL ON FUNCTION equipment_workstation_guard() FROM PUBLIC;

-- Migratie 0147: persoonlijk beheer werkstationkoppelingen (#115.4c).
SET search_path = fabriek, public;

CREATE FUNCTION resource_workstation_open(p_pc uuid,p_equipment uuid,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
    actor:=resource_catalog_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Werkstationkoppeling vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM pc WHERE id=p_pc FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend werkstation' USING ERRCODE='23503';
    END IF;
    IF resource_catalog_actor() IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijke bevoegdheid gewijzigd' USING ERRCODE='42501';
    END IF;
    INSERT INTO equipment_workstation(pc_id,equipment_id,opened_by,open_reason)
        VALUES (p_pc,p_equipment,actor,p_reason) RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_workstation_close(p_assignment uuid,p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_pc uuid; target uuid;
BEGIN
    actor:=resource_catalog_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Werkstationkoppeling vereist read committed' USING ERRCODE='25001';
    END IF;
    SELECT pc_id INTO v_pc FROM equipment_workstation WHERE id=p_assignment AND closed_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open werkstationkoppeling ontbreekt of is afgesloten' USING ERRCODE='40001';
    END IF;
    -- Zelfde lockvolgorde als bij openen: eerst pc, daarna koppeling.
    PERFORM id FROM pc WHERE id=v_pc FOR UPDATE;
    IF resource_catalog_actor() IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijke bevoegdheid gewijzigd' USING ERRCODE='42501';
    END IF;
    UPDATE equipment_workstation SET closed_by=actor,closed_at=clock_timestamp(),close_reason=p_reason
        WHERE id=p_assignment AND closed_at IS NULL RETURNING id INTO target;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open werkstationkoppeling ontbreekt of is afgesloten' USING ERRCODE='40001';
    END IF;
    RETURN target;
END $$;

CREATE TRIGGER equipment_workstation_audit AFTER INSERT OR UPDATE ON equipment_workstation
    FOR EACH ROW EXECUTE FUNCTION log_config();
REVOKE ALL ON FUNCTION resource_workstation_open(uuid,uuid,text),
    resource_workstation_close(uuid,text) FROM PUBLIC;

-- Migratie 0148: optionele middelcontext voor bestaande stilstand (#115.5b).
SET search_path = fabriek, public;

-- Historische registraties behouden NULL; geen afgeleide of verzonnen mapping.
ALTER TABLE stilstand ADD COLUMN equipment_id uuid REFERENCES equipment(id);
CREATE INDEX stilstand_equipment_idx ON stilstand(equipment_id) WHERE equipment_id IS NOT NULL;

-- Gefaseerde opening: ook interne schrijvers mogen nog geen middelcontext
-- registreren totdat autorisatie, cardinaliteit en replay zijn uitgewerkt.
ALTER TABLE stilstand ADD CONSTRAINT stilstand_equipment_pending CHECK (equipment_id IS NULL);

CREATE FUNCTION stilstand_equipment_context_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.equipment_id IS DISTINCT FROM OLD.equipment_id THEN
        RAISE EXCEPTION 'Middelcontext van stilstand is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stilstand_equipment_context_guard BEFORE UPDATE ON stilstand
    FOR EACH ROW EXECUTE FUNCTION stilstand_equipment_context_guard();
REVOKE ALL ON FUNCTION stilstand_equipment_context_guard() FROM PUBLIC;

-- Bestaande unieke index, persoonscontrole, melding en afsluiting ongewijzigd.

-- Migratie 0149: interne persoonlijke middelstilstand (#115.5e).
SET search_path = fabriek, public;

-- Legacy schrijvers blijven beperkt tot stapniveau; de eigenaarinterface
-- hieronder valideert zelf de persoonlijke identiteit en bevoegdheid.
CREATE FUNCTION stilstand_equipment_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.equipment_id IS NOT NULL
       AND current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
        RAISE EXCEPTION 'Middelstilstand vereist de gecontroleerde interface' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stilstand_equipment_write_guard BEFORE INSERT OR UPDATE ON stilstand
    FOR EACH ROW EXECUTE FUNCTION stilstand_equipment_write_guard();
REVOKE ALL ON FUNCTION stilstand_equipment_write_guard() FROM PUBLIC;

DROP INDEX stilstand_een_lopend;
CREATE UNIQUE INDEX stilstand_een_lopend ON stilstand(processtap_id)
    WHERE eind_op IS NULL AND equipment_id IS NULL;
CREATE UNIQUE INDEX stilstand_equipment_een_lopend ON stilstand(equipment_id)
    WHERE eind_op IS NULL AND equipment_id IS NOT NULL;
ALTER TABLE stilstand DROP CONSTRAINT stilstand_equipment_pending;

CREATE FUNCTION resource_downtime_open(p_id uuid,p_pc uuid,p_step uuid,p_equipment uuid,p_reason uuid,p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE; target uuid;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF p_id IS NULL OR p_pc IS NULL OR p_step IS NULL OR p_equipment IS NULL OR p_reason IS NULL
       OR length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige middelstilstandcontext' USING ERRCODE='22023';
    END IF;
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    -- Serialiseer dezelfde clientidentiteit binnen deze interface.
    PERFORM pg_advisory_xact_lock(hashtextextended('resource-downtime:'||p_id::text,0));
    SELECT * INTO existing FROM stilstand WHERE id=p_id;
    IF FOUND THEN
        IF (existing.gemeld_door,existing.pc_id,existing.processtap_id,existing.equipment_id,existing.oorzaak_id,existing.toelichting)
           IS DISTINCT FROM (actor,p_pc,p_step,p_equipment,p_reason,v_note) THEN
            RAISE EXCEPTION 'Dit id hoort bij een andere stilstandmelding' USING ERRCODE='23505';
        END IF;
        RETURN p_id;
    END IF;
    -- p_pc is uitsluitend voor de toekomstige vertrouwde API-sessieadapter;
    -- deze functie krijgt in 0149 bewust nog geen applicatie-EXECUTE.
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM pc_stap WHERE pc_id=p_pc AND processtap_id=p_step FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen expliciete werkstation-stapkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM equipment_workstation
        WHERE pc_id=p_pc AND equipment_id=p_equipment AND closed_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actieve werkstation-middelenkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM processtap WHERE id=p_step AND actief AND soort='proces' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve processtap vereist' USING ERRCODE='23514';
    END IF;
    PERFORM id FROM stilstand_oorzaak WHERE id=p_reason AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve stilstandoorzaak vereist' USING ERRCODE='23514';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    INSERT INTO stilstand(id,processtap_id,oorzaak_id,toelichting,begin_op,pc_id,operator_id,gemeld_door,equipment_id)
        VALUES (p_id,p_step,p_reason,v_note,clock_timestamp(),p_pc,v_operator,actor,p_equipment)
        RETURNING id INTO target;
    RETURN target;
END $$;

CREATE FUNCTION resource_downtime_close(p_id uuid,p_note text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige eindnotitie' USING ERRCODE='22023';
    END IF;
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    SELECT * INTO existing FROM stilstand WHERE id=p_id AND equipment_id IS NOT NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Middelstilstand ontbreekt' USING ERRCODE='P0002';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF existing.eind_op IS NOT NULL THEN
        IF existing.beeindigd_door IS DISTINCT FROM v_operator OR existing.eind_notitie IS DISTINCT FROM v_note THEN
            RAISE EXCEPTION 'Middelstilstand is al anders afgesloten' USING ERRCODE='40001';
        END IF;
        RETURN p_id;
    END IF;
    UPDATE stilstand SET eind_op=greatest(clock_timestamp(),begin_op),beeindigd_door=v_operator,eind_notitie=v_note
        WHERE id=p_id;
    RETURN p_id;
END $$;

CREATE TRIGGER stilstand_equipment_audit AFTER INSERT OR UPDATE ON stilstand
    FOR EACH ROW WHEN (NEW.equipment_id IS NOT NULL) EXECUTE FUNCTION log_config();

CREATE OR REPLACE FUNCTION meld_stilstand() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_equipment text;
BEGIN
    SELECT s.code AS stap, s.naam AS stapnaam, o.naam AS oorzaak, o.categorie, pc.locatie AS hal
      INTO v
      FROM processtap s, stilstand_oorzaak o LEFT JOIN pc ON pc.id = NEW.pc_id
     WHERE s.id = NEW.processtap_id AND o.id = NEW.oorzaak_id;
    SELECT code INTO v_equipment FROM equipment WHERE id=NEW.equipment_id;
    IF v.categorie = 'storing' THEN
        INSERT INTO melding (soort, ernst, tekst, hal, voor_rollen, bron_id)
        VALUES ('storing', 'kritiek', format('Stilstand %s %s: %s%s%s', v.stap, v.stapnaam, v.oorzaak,
                coalesce(' (' || NEW.toelichting || ')', ''),coalesce(' [middel ' || v_equipment || ']', '')),
                v.hal, ARRAY['ploegleider'], NEW.id);
    END IF;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION meld_stilstand(),resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text),
    resource_downtime_close(uuid,text) FROM PUBLIC;
-- Geen EXECUTE voor mes_app totdat het vertrouwde API-contextcontract is afgerond.

-- Migratie 0150: geregistreerde werkstationcontext in sessiebewijs (#115.5g1).
SET search_path = fabriek, public;

-- NULL bij bestaande sessies, wachtwoordwisseling en login zonder pc.
-- Geen afleiding uit historische inlogpogingen of clientheaders.
ALTER TABLE execution_session ADD COLUMN pc_id uuid REFERENCES pc(id) ON DELETE CASCADE;

CREATE OR REPLACE FUNCTION execution_session_login(p_name text,p_password text,p_pc text)
RETURNS TABLE(id uuid,rol text,gebruikersnaam text,wacht_seconden int,session_version bigint,ww boolean,session_proof text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v record; v_proof text; v_now timestamptz:=clock_timestamp(); v_pc uuid;
BEGIN
    SELECT * INTO v FROM login_with_session(p_name,p_password,p_pc);
    IF v.id IS NOT NULL AND NOT coalesce(v.ww,true) THEN
        PERFORM 1 FROM gebruiker g WHERE g.id=v.id AND g.session_version=v.session_version
            AND g.actief AND NOT g.gedeeld AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' FOR SHARE;
        IF FOUND THEN
            v_proof:=encode(public.gen_random_bytes(32),'hex');
            SELECT p.id INTO v_pc FROM pc p WHERE p.naam=p_pc AND p.actief;
            INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at,pc_id)
            VALUES(public.digest(v_proof,'sha256'),v.id,v.session_version,v_now,v_now+interval '12 hours',v_pc);
        END IF;
    END IF;
    RETURN QUERY SELECT v.id,v.rol,v.gebruikersnaam,v.wacht_seconden,v.session_version,v.ww,v_proof;
END $$;

-- Nieuwe credential voor de gekozen actieve pc; originele credential en
-- oorspronkelijke maximale geldigheid blijven onveranderd.
-- De volgende slice koppelt dit aan /auth/pc; nog geen app-EXECUTE.
CREATE FUNCTION execution_session_workstation(p_proof text,p_pc uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_version bigint; v_expiry timestamptz; v_now timestamptz; v_new text;
BEGIN
    actor:=execution_session_actor(p_proof);
    IF actor IS NULL OR p_pc IS NULL THEN
        RAISE EXCEPTION 'Geldig persoonlijk werkstationbewijs vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief geregistreerd werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT session_version,expires_at INTO v_version,v_expiry FROM execution_session
        WHERE proof_hash=public.digest(p_proof,'sha256') AND user_id=actor;
    v_now:=clock_timestamp();
    IF NOT FOUND OR v_expiry<=v_now OR execution_session_actor(p_proof) IS DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Persoonlijk sessiebewijs verlopen' USING ERRCODE='42501';
    END IF;
    v_new:=encode(public.gen_random_bytes(32),'hex');
    INSERT INTO execution_session(proof_hash,user_id,session_version,issued_at,expires_at,pc_id)
        VALUES(public.digest(v_new,'sha256'),actor,v_version,v_now,v_expiry,p_pc);
    RETURN v_new;
END $$;

CREATE FUNCTION execution_transaction_workstation(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_pc uuid; v_proof text:=current_setting('fabriek.execution_proof',true);
BEGIN
    actor:=execution_transaction_actor();
    SELECT s.pc_id INTO v_pc FROM execution_session s JOIN pc p ON p.id=s.pc_id AND p.actief
        WHERE s.proof_hash=public.digest(v_proof,'sha256') AND s.user_id=actor;
    IF v_pc IS NULL OR v_pc IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Werkstation komt niet overeen met persoonlijk sessiebewijs' USING ERRCODE='42501';
    END IF;
    RETURN v_pc;
END $$;
REVOKE ALL ON FUNCTION execution_session_workstation(text,uuid),execution_transaction_workstation(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION resource_downtime_open(p_id uuid,p_pc uuid,p_step uuid,p_equipment uuid,p_reason uuid,p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE; target uuid;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF p_id IS NULL OR p_pc IS NULL OR p_step IS NULL OR p_equipment IS NULL OR p_reason IS NULL
       OR length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige middelstilstandcontext' USING ERRCODE='22023';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    -- Serialiseer dezelfde clientidentiteit binnen deze interface.
    PERFORM pg_advisory_xact_lock(hashtextextended('resource-downtime:'||p_id::text,0));
    SELECT * INTO existing FROM stilstand WHERE id=p_id;
    IF FOUND THEN
        IF (existing.gemeld_door,existing.pc_id,existing.processtap_id,existing.equipment_id,existing.oorzaak_id,existing.toelichting)
           IS DISTINCT FROM (actor,p_pc,p_step,p_equipment,p_reason,v_note) THEN
            RAISE EXCEPTION 'Dit id hoort bij een andere stilstandmelding' USING ERRCODE='23505';
        END IF;
        RETURN p_id;
    END IF;
    -- De pc komt overeen met het persoonlijk sessiebewijs.
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM pc_stap WHERE pc_id=p_pc AND processtap_id=p_step FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen expliciete werkstation-stapkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM equipment_workstation
        WHERE pc_id=p_pc AND equipment_id=p_equipment AND closed_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actieve werkstation-middelenkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM processtap WHERE id=p_step AND actief AND soort='proces' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve processtap vereist' USING ERRCODE='23514';
    END IF;
    PERFORM id FROM stilstand_oorzaak WHERE id=p_reason AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve stilstandoorzaak vereist' USING ERRCODE='23514';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    INSERT INTO stilstand(id,processtap_id,oorzaak_id,toelichting,begin_op,pc_id,operator_id,gemeld_door,equipment_id)
        VALUES (p_id,p_step,p_reason,v_note,clock_timestamp(),p_pc,v_operator,actor,p_equipment)
        RETURNING id INTO target;
    RETURN target;
END $$;
REVOKE ALL ON FUNCTION resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC;

-- Migratie 0151: gescheiden persoonlijke middelenleesprojecties (#115.6b).
SET search_path = fabriek, public;

CREATE FUNCTION resource_capability_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; catalog jsonb; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Hergebruik de bestaande catalogusautoriteit, inclusief lege globale context.
    catalog:=resource_catalog_list();
    WITH visible AS MATERIALIZED (
        SELECT e.id FROM equipment e WHERE resource_catalog_visible(actor,NULL,e.id) IS TRUE
    )
    SELECT jsonb_build_object(
        'global',catalog->'global',
        'equipment',catalog->'equipment',
        'properties',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',d.id,'code',d.code,'name',d.name,'quantity_kind_id',d.quantity_kind_id,
            'measurement_unit_id',d.measurement_unit_id,'unit',u.symbol) ORDER BY d.code)
            FROM equipment_property_definition d JOIN measurement_unit u ON u.id=d.measurement_unit_id),'[]'::jsonb),
        'capabilities',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',c.id,'equipment_id',c.equipment_id,'property_definition_id',c.property_definition_id,
            'revision',r.revision,'value',r.value::text,'reason',r.reason,'created_at',r.created_at,
            'capacity',EXISTS(SELECT 1 FROM equipment_capacity x WHERE x.capability_id=c.id))
            ORDER BY c.equipment_id,c.property_definition_id)
            FROM equipment_capability c JOIN visible e ON e.id=c.equipment_id
            LEFT JOIN LATERAL (SELECT revision,value,reason,created_at FROM equipment_capability_revision
                WHERE capability_id=c.id ORDER BY revision DESC LIMIT 1) r ON true),'[]'::jsonb)
    ) INTO result;
    RETURN result;
END $$;

-- Interne helper: dezelfde vertrouwde context als resource_status_set,
-- uitsluitend statusbeheerrecht; geen verbreding via catalogusrecht.
CREATE FUNCTION resource_status_visible(p_actor uuid,p_equipment uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE location AS (
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h
            JOIN equipment e ON e.hierarchy_id=h.id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN location l ON h.id=l.parent_id
    )
    SELECT EXISTS(SELECT 1 FROM location) AND authorization_permits(p_actor,'resource.status.manage',
        (SELECT s.area_code FROM location l JOIN resource_area_scope s ON s.hierarchy_id=l.id WHERE l.level='area'),
        NULL,
        (SELECT s.equipment_code FROM resource_equipment_scope s WHERE s.equipment_id=p_equipment))
$$;

CREATE FUNCTION resource_status_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_global boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    v_global:=authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',e.id,'code',e.code,'name',e.name,'status',coalesce(r.status,'unknown'),
        'revision',coalesce(r.revision,0),'reason',r.reason,'created_at',r.created_at,
        'created_by',r.created_by,'created_by_name',g.gebruikersnaam) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment e
    LEFT JOIN LATERAL (SELECT status,revision,reason,created_at,created_by FROM equipment_status_history
        WHERE equipment_id=e.id ORDER BY revision DESC LIMIT 1) r ON true
    LEFT JOIN gebruiker g ON g.id=r.created_by
    WHERE resource_status_visible(actor,e.id) IS TRUE;
    IF NOT coalesce(v_global,false) AND jsonb_array_length(result)=0 THEN
        RAISE EXCEPTION 'Geen actuele middelenstatuscontext' USING ERRCODE='42501';
    END IF;
    RETURN result;
END $$;

CREATE FUNCTION resource_status_history(p_equipment uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF resource_status_visible(actor,p_equipment) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele middelenstatuscontext' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('revision',r.revision,'status',r.status,'reason',r.reason,
        'created_at',r.created_at,'created_by',r.created_by,'created_by_name',g.gebruikersnaam)
        ORDER BY r.revision DESC),'[]'::jsonb)
    INTO result FROM equipment_status_history r JOIN gebruiker g ON g.id=r.created_by
        WHERE r.equipment_id=p_equipment;
    RETURN result;
END $$;
REVOKE ALL ON FUNCTION resource_capability_list(),resource_status_visible(uuid,uuid),
    resource_status_list(),resource_status_history(uuid) FROM PUBLIC;

-- Migratie 0152: persoonlijke werkstation- en stilstandprojecties (#115.6b2).
SET search_path = fabriek, public;

CREATE FUNCTION resource_workstation_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_catalog_actor();
    RETURN jsonb_build_object(
        'workstations',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',p.id,'name',p.naam,'location',p.locatie,'active',p.actief) ORDER BY p.naam)
            FROM pc p),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
            FROM equipment e),'[]'::jsonb),
        'assignments',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',w.id,'pc_id',w.pc_id,'equipment_id',w.equipment_id,
            'opened_at',w.opened_at,'opened_by',w.opened_by,'opened_by_name',g.gebruikersnaam,
            'open_reason',w.open_reason,'closed_at',w.closed_at,'closed_by',w.closed_by,
            'closed_by_name',c.gebruikersnaam,'close_reason',w.close_reason)
            ORDER BY w.opened_at DESC,w.id)
            FROM equipment_workstation w JOIN gebruiker g ON g.id=w.opened_by
            LEFT JOIN gebruiker c ON c.id=w.closed_by),'[]'::jsonb)
    );
END $$;

-- Alleen actuele middelen op het expliciete werkstation van deze sessie.
-- Geen catalogusbeheerrecht of technische vrijgave afleiden uit de koppeling.
CREATE FUNCTION resource_downtime_choices(p_pc uuid,p_step uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE
       OR NOT EXISTS(SELECT 1 FROM operator WHERE gebruiker_id=actor AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    IF NOT EXISTS(SELECT 1 FROM pc_stap x JOIN processtap s ON s.id=x.processtap_id
        WHERE x.pc_id=p_pc AND x.processtap_id=p_step AND s.actief AND s.soort='proces') THEN
        RAISE EXCEPTION 'Geen actuele werkstation-stapcontext' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,
        'open_downtime_id',d.id) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment_workstation w JOIN equipment e ON e.id=w.equipment_id
    LEFT JOIN stilstand d ON d.equipment_id=e.id AND d.eind_op IS NULL
    WHERE w.pc_id=p_pc AND w.closed_at IS NULL;
    RETURN result;
END $$;

-- Persoonlijke globale leesrechten, geen display-identiteit of catalogusrecht.
-- Actuele lijst, geen impliciete aggregatie van stap- en middelminuten.
CREATE FUNCTION resource_downtime_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.read',NULL,NULL,NULL) IS NOT TRUE
       AND authorization_permits(actor,'maintenance.downtime.read',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandleesbevoegdheid' USING ERRCODE='42501';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',d.id,'equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
        'step_code',s.code,'step_name',s.naam,'reason_code',o.code,'reason_name',o.naam,
        'category',o.categorie,'note',d.toelichting,'started_at',d.begin_op,
        'workstation',p.naam,'operator',op.naam) ORDER BY e.code,d.id),'[]'::jsonb)
    INTO result
    FROM stilstand d JOIN equipment e ON e.id=d.equipment_id
    JOIN processtap s ON s.id=d.processtap_id JOIN stilstand_oorzaak o ON o.id=d.oorzaak_id
    LEFT JOIN pc p ON p.id=d.pc_id LEFT JOIN operator op ON op.id=d.operator_id
    WHERE d.eind_op IS NULL;
    RETURN result;
END $$;

REVOKE ALL ON FUNCTION resource_workstation_list(),resource_downtime_choices(uuid,uuid),
    resource_downtime_list() FROM PUBLIC;

-- Migratie 0153: beperkte middelenreferenties (#115.6c2a).
SET search_path = fabriek, public;

CREATE FUNCTION resource_property_references() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_catalog_actor();
    RETURN jsonb_build_object(
        'quantity_kinds',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',k.id,'code',k.code,'name',k.name,'value_semantics',k.value_semantics)
            ORDER BY k.code) FROM quantity_kind k),'[]'::jsonb),
        'units',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',u.id,'quantity_kind_id',u.quantity_kind_id,'code',u.code,'symbol',u.symbol,'name',u.name)
            ORDER BY u.code) FROM measurement_unit u),'[]'::jsonb)
    );
END $$;

-- Alleen een menusignaal; elke lees- en schrijffunctie autoriseert opnieuw.
CREATE FUNCTION resource_status_access() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce(authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL),false)
        OR EXISTS(SELECT 1 FROM equipment e WHERE resource_status_visible(actor,e.id) IS TRUE);
END $$;

REVOKE ALL ON FUNCTION resource_property_references(),resource_status_access() FROM PUBLIC;

-- Migratie 0154: hercontrole na wachten op middelstilstand-ID (#115.7a).
SET search_path = fabriek, public;

CREATE OR REPLACE FUNCTION resource_downtime_open(p_id uuid,p_pc uuid,p_step uuid,p_equipment uuid,p_reason uuid,p_note text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_operator uuid; existing stilstand%ROWTYPE; target uuid;
    v_note text:=nullif(btrim(p_note),'');
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelstilstand vereist read committed' USING ERRCODE='25001';
    END IF;
    IF p_id IS NULL OR p_pc IS NULL OR p_step IS NULL OR p_equipment IS NULL OR p_reason IS NULL
       OR length(v_note)>500 THEN
        RAISE EXCEPTION 'Ongeldige middelstilstandcontext' USING ERRCODE='22023';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT id INTO v_operator FROM operator WHERE gebruiker_id=actor AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve persoonlijke operator vereist' USING ERRCODE='42501';
    END IF;
    -- Serialiseer dezelfde clientidentiteit binnen deze interface.
    PERFORM pg_advisory_xact_lock(hashtextextended('resource-downtime:'||p_id::text,0));
    -- Revalidate after the advisory lock, including the replay path.
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT * INTO existing FROM stilstand WHERE id=p_id;
    IF FOUND THEN
        IF (existing.gemeld_door,existing.pc_id,existing.processtap_id,existing.equipment_id,existing.oorzaak_id,existing.toelichting)
           IS DISTINCT FROM (actor,p_pc,p_step,p_equipment,p_reason,v_note) THEN
            RAISE EXCEPTION 'Dit id hoort bij een andere stilstandmelding' USING ERRCODE='23505';
        END IF;
        RETURN p_id;
    END IF;
    -- De pc komt overeen met het persoonlijk sessiebewijs.
    PERFORM id FROM pc WHERE id=p_pc AND actief FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM pc_stap WHERE pc_id=p_pc AND processtap_id=p_step FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen expliciete werkstation-stapkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM equipment_workstation
        WHERE pc_id=p_pc AND equipment_id=p_equipment AND closed_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen actieve werkstation-middelenkoppeling' USING ERRCODE='42501';
    END IF;
    PERFORM id FROM processtap WHERE id=p_step AND actief AND soort='proces' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve processtap vereist' USING ERRCODE='23514';
    END IF;
    PERFORM id FROM stilstand_oorzaak WHERE id=p_reason AND actief FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Actieve stilstandoorzaak vereist' USING ERRCODE='23514';
    END IF;
    IF execution_transaction_actor() IS DISTINCT FROM actor
       OR authorization_permits(actor,'downtime.record',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale stilstandbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    INSERT INTO stilstand(id,processtap_id,oorzaak_id,toelichting,begin_op,pc_id,operator_id,gemeld_door,equipment_id)
        VALUES (p_id,p_step,p_reason,v_note,clock_timestamp(),p_pc,v_operator,actor,p_equipment)
        RETURNING id INTO target;
    RETURN target;
END $$;
REVOKE ALL ON FUNCTION resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC;

-- Migratie 0155: afzonderlijke persoonlijke statusinzage (#116.1).
SET search_path = fabriek, public;

INSERT INTO authorization_role(code,domain) VALUES ('resource_status_reader','maintenance');
INSERT INTO authorization_permission(code,domain) VALUES ('resource.status.read','maintenance');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES ('resource_status_reader','resource.status.read');

CREATE FUNCTION resource_status_manage_visible(p_actor uuid,p_equipment uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE location AS (
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h
            JOIN equipment e ON e.hierarchy_id=h.id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN location l ON h.id=l.parent_id
    )
    SELECT EXISTS(SELECT 1 FROM location) AND authorization_permits(p_actor,'resource.status.manage',
        (SELECT s.area_code FROM location l JOIN resource_area_scope s ON s.hierarchy_id=l.id WHERE l.level='area'),
        NULL,
        (SELECT s.equipment_code FROM resource_equipment_scope s WHERE s.equipment_id=p_equipment))
$$;
REVOKE ALL ON FUNCTION resource_status_manage_visible(uuid,uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION resource_status_visible(p_actor uuid,p_equipment uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE location AS (
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h
            JOIN equipment e ON e.hierarchy_id=h.id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN location l ON h.id=l.parent_id
    )
    SELECT resource_status_manage_visible(p_actor,p_equipment) OR (EXISTS(SELECT 1 FROM location) AND authorization_permits(p_actor,'resource.status.read',
        (SELECT s.area_code FROM location l JOIN resource_area_scope s ON s.hierarchy_id=l.id WHERE l.level='area'),
        NULL,
        (SELECT s.equipment_code FROM resource_equipment_scope s WHERE s.equipment_id=p_equipment)))
$$;

CREATE OR REPLACE FUNCTION resource_status_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_global boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    v_global:=coalesce(authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL),false) OR coalesce(authorization_permits(actor,'resource.status.read',NULL,NULL,NULL),false);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',e.id,'code',e.code,'name',e.name,'status',coalesce(r.status,'unknown'),
        'can_manage',coalesce(resource_status_manage_visible(actor,e.id),false),'revision',coalesce(r.revision,0),'reason',r.reason,'created_at',r.created_at,
        'created_by',r.created_by,'created_by_name',g.gebruikersnaam) ORDER BY e.code),'[]'::jsonb)
    INTO result
    FROM equipment e
    LEFT JOIN LATERAL (SELECT status,revision,reason,created_at,created_by FROM equipment_status_history
        WHERE equipment_id=e.id ORDER BY revision DESC LIMIT 1) r ON true
    LEFT JOIN gebruiker g ON g.id=r.created_by
    WHERE resource_status_visible(actor,e.id) IS TRUE;
    IF NOT coalesce(v_global,false) AND jsonb_array_length(result)=0 THEN
        RAISE EXCEPTION 'Geen actuele middelenstatuscontext' USING ERRCODE='42501';
    END IF;
    RETURN result;
END $$;

CREATE OR REPLACE FUNCTION resource_status_access() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce(authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL),false)
        OR coalesce(authorization_permits(actor,'resource.status.read',NULL,NULL,NULL),false)
        OR EXISTS(SELECT 1 FROM equipment e WHERE resource_status_visible(actor,e.id) IS TRUE);
END $$;

-- Migratie 0156: expliciete middelklasse-identiteit in receptvereisten (#116.3a).
SET search_path = fabriek, public;

-- Geen backfill op basis van codes, geen wijziging van historische records.
-- NULL betekent niet gekoppeld; de bestaande vrijgaveblokkade blijft actief.
ALTER TABLE equipment_class ADD CONSTRAINT equipment_class_id_code_key UNIQUE (id,code);
ALTER TABLE recipe_equipment_requirement ADD COLUMN equipment_class_id uuid;
ALTER TABLE recipe_equipment_requirement ADD CONSTRAINT recipe_equipment_requirement_class_fk
    FOREIGN KEY (equipment_class_id,equipment_class_code) REFERENCES equipment_class(id,code);
CREATE INDEX recipe_equipment_requirement_class_idx ON recipe_equipment_requirement(equipment_class_id);

-- Bestaande lifecycle- en audittriggers blijven van toepassing.
-- Laat de nieuwe sleutel bij NULL weg uit historisch vergelijkings-/reviewbewijs,
-- zodat oude snapshots exact gelijk blijven; expliciete koppelingen tellen wel mee.
CREATE OR REPLACE FUNCTION recipe_comparison_rows(p_version uuid)
RETURNS TABLE(area text, entity text, item_key text, content jsonb)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT 'header'::text,'master_recipe_version'::text,'header'::text,jsonb_build_object('name',v.name,'description',v.description)
 FROM master_recipe_version v WHERE v.id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_procedural_element'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parent_id']) || jsonb_build_object('parent_code',(SELECT code FROM recipe_procedural_element WHERE id=x.parent_id)) FROM recipe_procedural_element x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_dependency'::text,(jsonb_build_array((SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id))::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','predecessor_id','successor_id']) || jsonb_build_object('predecessor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),'successor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id)) FROM recipe_dependency x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_parameter x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter_limit'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.category)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_parameter_limit x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'formula'::text,'recipe_formula'::text,('reference')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_formula x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'materials'::text,'recipe_material_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','formula_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_material_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment'::text,'recipe_equipment_requirement'::text,(x.code)::text,((CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'personnel'::text,'recipe_personnel_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_instruction x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'quality'::text,'recipe_specification_link'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_limit_id']) || jsonb_build_object('parameter_limit',(SELECT jsonb_build_array(p.code,l.category) FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id)) FROM recipe_specification_link x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_lot_rule'::text,('norm')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_lot_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_compatibility_rule'::text,(x.other_recipe_version_id::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_rule'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_scaling_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_binding'::text,(CASE WHEN x.parameter_limit_id IS NOT NULL THEN jsonb_build_array('parameter',(SELECT p.code FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id),(SELECT category FROM recipe_parameter_limit WHERE id=x.parameter_limit_id))::text ELSE jsonb_build_array('material',(SELECT code FROM recipe_material_requirement WHERE id=x.material_requirement_id))::text END)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_limit_id','material_requirement_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id)) FROM recipe_scaling_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_expression'::text,((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','tokens']) || jsonb_build_object('tokens',(SELECT jsonb_agg(CASE WHEN t.value->>'op'='input' THEN jsonb_build_object('op','input','code',(SELECT i.code FROM recipe_scaling_input i WHERE i.id=(t.value->>'id')::uuid AND i.rule_id=x.rule_id)) ELSE t.value END ORDER BY t.ordinality) FROM jsonb_array_elements(x.tokens) WITH ORDINALITY t(value,ordinality))) FROM recipe_scaling_expression x WHERE x.recipe_version_id=p_version
$$;

CREATE OR REPLACE FUNCTION recipe_review_snapshot(p_version uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg((CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) FROM master_recipe_version v WHERE v.id=p_version
$$;

-- Geen nieuwe app-mutatiefunctie, grants of vrijgave in deze slice.

-- Migratie 0157: expliciete getypeerde eigenschapsreferenties (#116.3b).
SET search_path = fabriek, public;

-- Een definitie is geen actuele capability, capaciteitsaanwijzing of toewijzing.
-- Geen automatische mapping; oude concepten en reviewbewijs blijven intact.
ALTER TABLE equipment_property_definition
    ADD CONSTRAINT equipment_property_definition_id_unit_key UNIQUE (id,measurement_unit_id),
    ADD CONSTRAINT equipment_property_definition_id_code_unit_key UNIQUE (id,code,measurement_unit_id);

ALTER TABLE recipe_equipment_requirement ADD COLUMN capacity_property_definition_id uuid;
ALTER TABLE recipe_equipment_requirement
    ADD CONSTRAINT recipe_equipment_requirement_capacity_ref_check CHECK (
        capacity_property_definition_id IS NULL OR
        (equipment_class_id IS NOT NULL AND minimum_capacity IS NOT NULL AND capacity_unit_id IS NOT NULL)),
    ADD CONSTRAINT recipe_equipment_requirement_capacity_ref_fk
        FOREIGN KEY (capacity_property_definition_id,capacity_unit_id)
        REFERENCES equipment_property_definition(id,measurement_unit_id);
CREATE INDEX recipe_equipment_requirement_capacity_ref_idx ON recipe_equipment_requirement(capacity_property_definition_id);

ALTER TABLE recipe_scaling_input ADD COLUMN equipment_property_definition_id uuid;
ALTER TABLE recipe_scaling_input
    ADD CONSTRAINT recipe_scaling_input_equipment_ref_check CHECK (
        equipment_property_definition_id IS NULL OR
        (source_kind='equipment_property' AND equipment_property IS NOT NULL AND conversion_version_id IS NULL)),
    ADD CONSTRAINT recipe_scaling_input_equipment_ref_fk
        FOREIGN KEY (equipment_property_definition_id,equipment_property,unit_id)
        REFERENCES equipment_property_definition(id,code,measurement_unit_id);
CREATE INDEX recipe_scaling_input_equipment_ref_idx ON recipe_scaling_input(equipment_property_definition_id);

-- Eenheden zijn exact; geen impliciete conversie of keuze van een fysiek middel.
-- De bestaande lifecycle-, audit- en schaalformuleguards blijven actief.
-- Nieuwe NULL-velden niet opnemen in bestaand review-/vergelijkingsbewijs.
CREATE OR REPLACE FUNCTION recipe_comparison_rows(p_version uuid)
RETURNS TABLE(area text, entity text, item_key text, content jsonb)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT 'header'::text,'master_recipe_version'::text,'header'::text,jsonb_build_object('name',v.name,'description',v.description)
 FROM master_recipe_version v WHERE v.id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_procedural_element'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parent_id']) || jsonb_build_object('parent_code',(SELECT code FROM recipe_procedural_element WHERE id=x.parent_id)) FROM recipe_procedural_element x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_dependency'::text,(jsonb_build_array((SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id))::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','predecessor_id','successor_id']) || jsonb_build_object('predecessor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),'successor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id)) FROM recipe_dependency x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_parameter x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter_limit'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.category)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_parameter_limit x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'formula'::text,'recipe_formula'::text,('reference')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_formula x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'materials'::text,'recipe_material_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','formula_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_material_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment'::text,'recipe_equipment_requirement'::text,(x.code)::text,((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'personnel'::text,'recipe_personnel_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_instruction x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'quality'::text,'recipe_specification_link'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_limit_id']) || jsonb_build_object('parameter_limit',(SELECT jsonb_build_array(p.code,l.category) FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id)) FROM recipe_specification_link x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_lot_rule'::text,('norm')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_lot_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_compatibility_rule'::text,(x.other_recipe_version_id::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_rule'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_scaling_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_binding'::text,(CASE WHEN x.parameter_limit_id IS NOT NULL THEN jsonb_build_array('parameter',(SELECT p.code FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id),(SELECT category FROM recipe_parameter_limit WHERE id=x.parameter_limit_id))::text ELSE jsonb_build_array('material',(SELECT code FROM recipe_material_requirement WHERE id=x.material_requirement_id))::text END)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_limit_id','material_requirement_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id)) FROM recipe_scaling_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_expression'::text,((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','tokens']) || jsonb_build_object('tokens',(SELECT jsonb_agg(CASE WHEN t.value->>'op'='input' THEN jsonb_build_object('op','input','code',(SELECT i.code FROM recipe_scaling_input i WHERE i.id=(t.value->>'id')::uuid AND i.rule_id=x.rule_id)) ELSE t.value END ORDER BY t.ordinality) FROM jsonb_array_elements(x.tokens) WITH ORDINALITY t(value,ordinality))) FROM recipe_scaling_expression x WHERE x.recipe_version_id=p_version
$$;

CREATE OR REPLACE FUNCTION recipe_review_snapshot(p_version uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) FROM master_recipe_version v WHERE v.id=p_version
$$;

-- Geen nieuwe app-grants; vrijgaveblokkades voor middelen en complexe schaling blijven actief.

-- Migratie 0158: expliciete definitiegeldigheid middelenvereisten (#116.3c).
SET search_path = fabriek, public;

-- Definitiegeldigheid is geen bewijs van fysieke geschiktheid of beschikbaarheid.
-- 0156/0157 dwingen de referentie, code en exacte eenheid af; de identiteit
-- blijft stabiel. Geen actuele capaciteit, klassebezetting, status of stilstand
-- opnemen in de formele receptvrijgave. Aantal blijft een definitiecriterium.
-- Complexe schaalregels blijven integraal geblokkeerd tot fase 6.
CREATE OR REPLACE FUNCTION recipe_release_blockers(p_version uuid)
RETURNS TABLE(code text, record_id uuid, detail text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Complexe schaalregel nog niet aantoonbaar uitvoerbaar; geen fixed/linear fallback'
 FROM recipe_scaling_rule r WHERE r.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Middelklasse vereist een expliciete cataloguskoppeling'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.equipment_class_id IS NULL
 UNION ALL
 SELECT 'equipment_capacity_unverified',e.id,'Capaciteit vereist een expliciete eigenschapsdefinitie met dezelfde cataloguseenheid'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.minimum_capacity IS NOT NULL AND e.capacity_property_definition_id IS NULL
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
$$;

-- Geen nieuwe statusovergang, mutatie-interface of app-grant.
-- Bestaande formele vrijgavecontrole, MOC-snapshot, teller en audit blijven leidend.

-- Migratie 0159: persoonlijke catalogusgebonden receptmutaties (#116.3d.1).
SET search_path = fabriek, public;

-- De oude interfaces blijven bruikbaar voor ongekoppelde concepten, maar
-- mogen expliciete koppelingen niet stilzwijgend wijzigen of verliezen.
CREATE OR REPLACE FUNCTION recipe_save_equipment_requirement(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_equipment_class_code text,p_description text,p_required_count integer,p_minimum_capacity numeric,p_capacity_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF EXISTS (SELECT 1 FROM recipe_equipment_requirement WHERE recipe_version_id=p_version AND id=p_id
   AND (equipment_class_id IS NOT NULL OR capacity_property_definition_id IS NOT NULL)) THEN
   RAISE EXCEPTION 'Gebruik de expliciete middelencataloguskoppeling' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count,minimum_capacity,capacity_unit_id)
   VALUES(p_version,p_procedural_element_id,p_code,p_equipment_class_code,p_description,p_required_count,p_minimum_capacity,p_capacity_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_equipment_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,equipment_class_code=p_equipment_class_code,description=p_description,required_count=p_required_count,minimum_capacity=p_minimum_capacity,capacity_unit_id=p_capacity_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE OR REPLACE FUNCTION recipe_save_scaling_input(p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,p_source_kind text,p_parameter_id uuid,p_equipment_property text,p_constant_value numeric,p_unit_id uuid,p_conversion_version_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF EXISTS (SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=p_version AND id=p_id
   AND equipment_property_definition_id IS NOT NULL) THEN
   RAISE EXCEPTION 'Gebruik de expliciete eigenschapskoppeling' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,parameter_id,equipment_property,constant_value,unit_id,conversion_version_id)
   VALUES(p_version,p_rule_id,p_code,p_source_kind,p_parameter_id,p_equipment_property,p_constant_value,p_unit_id,p_conversion_version_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind=p_source_kind,parameter_id=p_parameter_id,equipment_property=p_equipment_property,constant_value=p_constant_value,unit_id=p_unit_id,conversion_version_id=p_conversion_version_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_save_equipment_requirement_linked(
 p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,
 p_equipment_class_id uuid,p_description text,p_required_count integer,
 p_minimum_capacity numeric,p_capacity_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; class_code text; capacity_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code INTO class_code FROM equipment_class WHERE id=p_equipment_class_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middelklasse' USING ERRCODE='23503'; END IF;
 IF (p_minimum_capacity IS NULL) IS DISTINCT FROM (p_capacity_property_definition_id IS NULL) THEN
   RAISE EXCEPTION 'Minimumcapaciteit vereist een expliciete eigenschapsdefinitie' USING ERRCODE='23514';
 END IF;
 IF p_capacity_property_definition_id IS NOT NULL THEN
   SELECT measurement_unit_id INTO capacity_unit FROM equipment_property_definition WHERE id=p_capacity_property_definition_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende capaciteitseigenschap' USING ERRCODE='23503'; END IF;
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,
     description,required_count,minimum_capacity,capacity_unit_id,equipment_class_id,capacity_property_definition_id)
   VALUES(p_version,p_procedural_element_id,p_code,class_code,p_description,p_required_count,
     p_minimum_capacity,capacity_unit,p_equipment_class_id,p_capacity_property_definition_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_equipment_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,
     equipment_class_code=class_code,description=p_description,required_count=p_required_count,
     minimum_capacity=p_minimum_capacity,capacity_unit_id=capacity_unit,equipment_class_id=p_equipment_class_id,
     capacity_property_definition_id=p_capacity_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_save_scaling_input_linked(
 p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,
 p_equipment_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; property_code text; property_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code,measurement_unit_id INTO property_code,property_unit
   FROM equipment_property_definition WHERE id=p_equipment_property_definition_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middeleneigenschap' USING ERRCODE='23503'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,equipment_property,
     unit_id,equipment_property_definition_id)
   VALUES(p_version,p_rule_id,p_code,'equipment_property',property_code,property_unit,p_equipment_property_definition_id)
   RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind='equipment_property',
     parameter_id=NULL,equipment_property=property_code,constant_value=NULL,unit_id=property_unit,
     conversion_version_id=NULL,equipment_property_definition_id=p_equipment_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

REVOKE ALL ON FUNCTION recipe_save_equipment_requirement_linked(uuid,integer,uuid,uuid,text,uuid,text,integer,numeric,uuid),
 recipe_save_scaling_input_linked(uuid,integer,uuid,uuid,text,uuid) FROM PUBLIC;

-- Migratie 0160: beperkte middelencatalogusreferenties voor receptconcepten (#116.3d.2).
SET search_path = fabriek, public;

-- Bestaande persoonlijke productscope blijft vereist. Alleen definities,
-- geen fysieke middelen, actuele waarden, statussen of beheerbevoegdheden.
CREATE OR REPLACE FUNCTION recipe_reference_catalog(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN jsonb_build_object(
   'materials', COALESCE((SELECT jsonb_agg(jsonb_build_object(
     'id',v.id,'material_code',d.code,'revision',v.revision,'name',v.name,
     'unit',v.unit,'measurement_unit_id',v.measurement_unit_id)
     ORDER BY d.code,v.revision DESC)
     FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id),'[]'::jsonb),
   'qualifications', COALESCE((SELECT jsonb_agg(jsonb_build_object('code',q.code,'description',q.description)
     ORDER BY q.code) FROM qualification q),'[]'::jsonb),
   'equipment_classes', COALESCE((SELECT jsonb_agg(jsonb_build_object('id',c.id,'code',c.code,'name',c.name)
     ORDER BY c.code) FROM equipment_class c),'[]'::jsonb),
   'equipment_properties', COALESCE((SELECT jsonb_agg(jsonb_build_object('id',p.id,'code',p.code,'name',p.name,
     'quantity_kind_id',p.quantity_kind_id,'measurement_unit_id',p.measurement_unit_id)
     ORDER BY p.code) FROM equipment_property_definition p),'[]'::jsonb)
 );
END $$;
REVOKE ALL ON FUNCTION recipe_reference_catalog(uuid) FROM PUBLIC;

-- Migratie 0161: geen stilzwijgende eenheidswissel bij catalogusgebonden receptkoppeling (#116.3e).

-- Server leidt de eenheid af uit de gekozen eigenschap. Bij een bestaand record
-- met een andere eenheid weigert de database, zodat een vastgelegde waarde
-- (bijvoorbeeld 10 kg) nooit zonder omzetting een andere betekenis krijgt (D9).
-- Rechten blijven ongewijzigd (CREATE OR REPLACE behoudt de ACL).
CREATE OR REPLACE FUNCTION recipe_save_equipment_requirement_linked(
 p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,
 p_equipment_class_id uuid,p_description text,p_required_count integer,
 p_minimum_capacity numeric,p_capacity_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; class_code text; capacity_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code INTO class_code FROM equipment_class WHERE id=p_equipment_class_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middelklasse' USING ERRCODE='23503'; END IF;
 IF (p_minimum_capacity IS NULL) IS DISTINCT FROM (p_capacity_property_definition_id IS NULL) THEN
   RAISE EXCEPTION 'Minimumcapaciteit vereist een expliciete eigenschapsdefinitie' USING ERRCODE='23514';
 END IF;
 IF p_capacity_property_definition_id IS NOT NULL THEN
   SELECT measurement_unit_id INTO capacity_unit FROM equipment_property_definition WHERE id=p_capacity_property_definition_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende capaciteitseigenschap' USING ERRCODE='23503'; END IF;
 END IF;
 -- 0161: een bestaande capaciteit krijgt nooit stilzwijgend een andere eenheid (geen omzetting, niet gokken).
 IF p_id IS NOT NULL AND p_minimum_capacity IS NOT NULL AND EXISTS (
   SELECT 1 FROM recipe_equipment_requirement WHERE recipe_version_id=p_version AND id=p_id
     AND minimum_capacity IS NOT NULL AND capacity_unit_id IS DISTINCT FROM capacity_unit) THEN
   RAISE EXCEPTION 'Bestaande capaciteit heeft een andere eenheid; geen automatische omzetting' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,
     description,required_count,minimum_capacity,capacity_unit_id,equipment_class_id,capacity_property_definition_id)
   VALUES(p_version,p_procedural_element_id,p_code,class_code,p_description,p_required_count,
     p_minimum_capacity,capacity_unit,p_equipment_class_id,p_capacity_property_definition_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_equipment_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,
     equipment_class_code=class_code,description=p_description,required_count=p_required_count,
     minimum_capacity=p_minimum_capacity,capacity_unit_id=capacity_unit,equipment_class_id=p_equipment_class_id,
     capacity_property_definition_id=p_capacity_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE OR REPLACE FUNCTION recipe_save_scaling_input_linked(
 p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,
 p_equipment_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; property_code text; property_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code,measurement_unit_id INTO property_code,property_unit
   FROM equipment_property_definition WHERE id=p_equipment_property_definition_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middeleneigenschap' USING ERRCODE='23503'; END IF;
 -- 0161: een bestaande schaalbron behoudt zijn eenheid; geen automatische omzetting.
 IF p_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=p_version AND id=p_id
     AND unit_id IS DISTINCT FROM property_unit) THEN
   RAISE EXCEPTION 'Bestaande schaalbron heeft een andere eenheid; geen automatische omzetting' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,equipment_property,
     unit_id,equipment_property_definition_id)
   VALUES(p_version,p_rule_id,p_code,'equipment_property',property_code,property_unit,p_equipment_property_definition_id)
   RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind='equipment_property',
     parameter_id=NULL,equipment_property=property_code,constant_value=NULL,unit_id=property_unit,
     conversion_version_id=NULL,equipment_property_definition_id=p_equipment_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Migratie 0162: intern fundament productieorders en work schedules (#117.2, D120).
-- Alleen structuur en databaseregels; geen app-rechten, geen koppeling met legacy-planning.

-- Codes worden door de database uitgegeven: per soort en kalenderjaar (Europe/Amsterdam)
-- oplopend, onveranderlijk en nooit hergebruikt. Rijlock via INSERT ... ON CONFLICT.
CREATE TABLE planning_code_counter (
    prefix text NOT NULL CHECK (prefix IN ('PO','WS')),
    year integer NOT NULL CHECK (year BETWEEN 2000 AND 9999),
    last_no integer NOT NULL CHECK (last_no BETWEEN 1 AND 9999),
    PRIMARY KEY (prefix, year)
);

CREATE FUNCTION planning_issue_code(p_prefix text, p_at timestamptz) RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE y integer; n integer;
BEGIN
    IF p_at IS NULL OR NOT isfinite(p_at) THEN
        RAISE EXCEPTION 'Ongeldig tijdstip voor code' USING ERRCODE='22023';
    END IF;
    y := extract(year FROM (p_at AT TIME ZONE 'Europe/Amsterdam'))::integer;
    SELECT last_no INTO n FROM planning_code_counter WHERE prefix=p_prefix AND year=y FOR UPDATE;
    IF n >= 9999 THEN
        RAISE EXCEPTION 'Codes % voor % zijn op', p_prefix, y USING ERRCODE='54000';
    END IF;
    INSERT INTO planning_code_counter(prefix, year, last_no) VALUES (p_prefix, y, 1)
    ON CONFLICT (prefix, year) DO UPDATE SET last_no = planning_code_counter.last_no + 1
    RETURNING last_no INTO n;
    RETURN p_prefix || '-' || y || '-' || lpad(n::text, 4, '0');
END $$;

-- ---------------------------------------------------------------------
-- Productieorder: vraag (wat, hoeveel, wanneer gereed). Geen batch, geen recept.
-- ---------------------------------------------------------------------
CREATE TABLE production_order (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^PO-[0-9]{4}-[0-9]{4}$'),
    product_id uuid NOT NULL REFERENCES product(id),
    requested_quantity numeric NOT NULL
        CHECK (requested_quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) AND requested_quantity > 0),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    due_at timestamptz NOT NULL CHECK (isfinite(due_at)),
    priority integer NOT NULL CHECK (priority BETWEEN 1 AND 9),
    external_reference text CHECK (external_reference = btrim(external_reference) AND external_reference ~ '[^[:space:]]' AND length(external_reference) <= 100),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','released','closed','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id)
);
CREATE INDEX production_order_product_idx ON production_order(product_id);
CREATE INDEX production_order_open_due_idx ON production_order(due_at) WHERE status IN ('draft','released');

CREATE TABLE production_order_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    production_order_id uuid NOT NULL REFERENCES production_order(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('draft','released','closed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('draft','released','closed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (production_order_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'draft' AND change_no = 0)
        OR (from_status, to_status) IN (('draft','released'),('draft','cancelled'),('released','closed'),('released','cancelled'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

CREATE FUNCTION production_order_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Productieorder wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Ordercode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'draft' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe productieorder start als concept' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('PO', NEW.created_at);
        RETURN NEW;
    END IF;
    IF NEW.id <> OLD.id OR NEW.code <> OLD.code OR NEW.created_at <> OLD.created_at OR NEW.created_by <> OLD.created_by THEN
        RAISE EXCEPTION 'Identiteit van een productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status IN ('closed','cancelled') THEN
        RAISE EXCEPTION 'Afgesloten of geannuleerde productieorder is onveranderlijk' USING ERRCODE='55000';
    END IF;
    -- Wat er gevraagd wordt ligt vast zodra de order planbaar is.
    IF OLD.status <> 'draft' AND (NEW.product_id <> OLD.product_id OR NEW.requested_quantity <> OLD.requested_quantity
        OR NEW.measurement_unit_id <> OLD.measurement_unit_id) THEN
        RAISE EXCEPTION 'Product en hoeveelheid liggen vast na vrijgave voor planning' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
        (('draft','released'),('draft','cancelled'),('released','closed'),('released','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang productieorder' USING ERRCODE='22023';
    END IF;
    IF NEW.status IN ('closed','cancelled') AND (NEW.product_id, NEW.requested_quantity, NEW.measurement_unit_id, NEW.due_at,
        NEW.priority, NEW.external_reference, NEW.description) IS DISTINCT FROM (OLD.product_id, OLD.requested_quantity,
        OLD.measurement_unit_id, OLD.due_at, OLD.priority, OLD.external_reference, OLD.description) THEN
        RAISE EXCEPTION 'Afsluiten of annuleren wijzigt geen inhoud' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_guard
    BEFORE INSERT OR UPDATE OR DELETE ON production_order
    FOR EACH ROW EXECUTE FUNCTION production_order_guard();

-- Statushistorie is een keten: elke regel volgt de vorige op en beschrijft de actuele stand.
CREATE FUNCTION production_order_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; prev production_order_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503';
    END IF;
    SELECT * INTO prev FROM production_order_status_history
     WHERE production_order_id = NEW.production_order_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> o.status OR NEW.change_no <> o.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de productieorder' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_history_guard
    BEFORE INSERT OR UPDATE OR DELETE ON production_order_status_history
    FOR EACH ROW EXECUTE FUNCTION production_order_history_guard();

-- Bij commit moet iedere aanmaak en statuswijziging een passende historieregel hebben.
CREATE FUNCTION production_order_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur production_order%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM production_order WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM production_order_status_history
     WHERE production_order_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Productieorder % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM production_order_status_history
         WHERE production_order_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging productieorder % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER production_order_history_required
    AFTER INSERT OR UPDATE ON production_order DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION production_order_history_required();

-- ---------------------------------------------------------------------
-- Work schedule: gepubliceerde planning voor een gebied en periode.
-- Elke rij is een revisie; een nieuwe revisie vervangt de vorige expliciet.
-- ---------------------------------------------------------------------
CREATE TABLE work_schedule (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^WS-[0-9]{4}-[0-9]{4}$'),
    hierarchy_id uuid NOT NULL,
    hierarchy_level text NOT NULL CHECK (hierarchy_level IN ('area','cell')),
    period_from timestamptz NOT NULL CHECK (isfinite(period_from)),
    period_until timestamptz NOT NULL CHECK (isfinite(period_until)),
    revision integer NOT NULL CHECK (revision > 0),
    supersedes_id uuid REFERENCES work_schedule(id),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','superseded','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    FOREIGN KEY (hierarchy_id, hierarchy_level) REFERENCES equipment_hierarchy(id, level),
    CHECK (period_until > period_from),
    CHECK ((revision = 1) = (supersedes_id IS NULL)),
    CONSTRAINT work_schedule_published_no_overlap EXCLUDE USING gist
        (hierarchy_id WITH =, tstzrange(period_from, period_until, '[)') WITH &&) WHERE (status = 'published')
);
CREATE INDEX work_schedule_hierarchy_idx ON work_schedule(hierarchy_id, period_from);
-- Hoogstens één niet-geannuleerde opvolger per revisie; een geannuleerd concept blokkeert niets.
CREATE UNIQUE INDEX work_schedule_one_successor ON work_schedule(supersedes_id) WHERE supersedes_id IS NOT NULL AND status <> 'cancelled';

CREATE TABLE work_schedule_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    work_schedule_id uuid NOT NULL REFERENCES work_schedule(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('draft','published','superseded','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('draft','published','superseded','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (work_schedule_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'draft' AND change_no = 0)
        OR (from_status, to_status) IN (('draft','published'),('draft','cancelled'),('published','superseded'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

CREATE FUNCTION work_schedule_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE pred work_schedule%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Work schedule wordt niet verwijderd' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Schedulecode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'draft' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe schedule start als concept' USING ERRCODE='22023';
        END IF;
        IF NEW.supersedes_id IS NOT NULL THEN
            SELECT * INTO pred FROM work_schedule WHERE id = NEW.supersedes_id FOR UPDATE;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Onbekende vorige schedulerevisie' USING ERRCODE='23503';
            END IF;
            IF pred.status <> 'published' OR NEW.revision <> pred.revision + 1 OR NEW.hierarchy_id <> pred.hierarchy_id THEN
                RAISE EXCEPTION 'Nieuwe revisie volgt een gepubliceerde revisie van hetzelfde gebied op' USING ERRCODE='22023';
            END IF;
        END IF;
        NEW.code := planning_issue_code('WS', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.hierarchy_id, NEW.hierarchy_level, NEW.revision, NEW.supersedes_id, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.hierarchy_id, OLD.hierarchy_level, OLD.revision, OLD.supersedes_id, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit van een schedulerevisie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status <> 'draft' AND (NEW.period_from, NEW.period_until, NEW.description)
       IS DISTINCT FROM (OLD.period_from, OLD.period_until, OLD.description) THEN
        RAISE EXCEPTION 'Gepubliceerde schedule is bevroren; maak een nieuwe revisie' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
        (('draft','published'),('draft','cancelled'),('published','superseded')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work schedule' USING ERRCODE='22023';
    END IF;
    IF OLD.status IN ('superseded','cancelled') THEN
        RAISE EXCEPTION 'Vervangen of geannuleerde schedule is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_schedule_guard
    BEFORE INSERT OR UPDATE OR DELETE ON work_schedule
    FOR EACH ROW EXECUTE FUNCTION work_schedule_guard();

CREATE FUNCTION work_schedule_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; prev work_schedule_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000';
    END IF;
    SELECT * INTO s FROM work_schedule WHERE id = NEW.work_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende work schedule' USING ERRCODE='23503';
    END IF;
    SELECT * INTO prev FROM work_schedule_status_history
     WHERE work_schedule_id = NEW.work_schedule_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> s.status OR NEW.change_no <> s.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de schedule' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_schedule_history_guard
    BEFORE INSERT OR UPDATE OR DELETE ON work_schedule_status_history
    FOR EACH ROW EXECUTE FUNCTION work_schedule_history_guard();

-- Bij commit: historie aanwezig, en vervangen alleen als de opvolger gepubliceerd is.
CREATE FUNCTION work_schedule_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_schedule%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_schedule WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_schedule_status_history
     WHERE work_schedule_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Schedule % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_schedule_status_history
         WHERE work_schedule_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging schedule % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF cur.status = 'superseded' AND NOT EXISTS (
        SELECT 1 FROM work_schedule WHERE supersedes_id = cur.id AND status = 'published') THEN
        RAISE EXCEPTION 'Schedule % is vervangen zonder gepubliceerde opvolger', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER work_schedule_history_required
    AFTER INSERT OR UPDATE ON work_schedule DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION work_schedule_history_required();

REVOKE ALL ON planning_code_counter, production_order, production_order_status_history,
    work_schedule, work_schedule_status_history FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_issue_code(text,timestamptz), production_order_guard(), production_order_history_guard(),
    production_order_history_required(), work_schedule_guard(), work_schedule_history_guard(),
    work_schedule_history_required() FROM PUBLIC;

-- Migratie 0163: rechten fase 5 en persoonlijk beheer productieorders en work schedules (#117.3, D121).

-- D121: werkvrijgave is een eigen bevoegdheid, los van receptvrijgave (recipe.release)
-- en kwaliteitsvrijgave. Shift Supervisor geeft standaard vrij en trekt in; Manufacturing
-- Manager trekt in. Planner en manager geven alleen vrij met de afzonderlijke rol
-- work_release_delegate. Geen automatische grants.
INSERT INTO authorization_role(code,domain) VALUES ('work_release_delegate','operations');
INSERT INTO authorization_permission(code,domain) VALUES
 ('planning.read','operations'),
 ('planning.order.manage','operations'),
 ('planning.schedule.manage','operations'),
 ('dispatch.release','operations'),
 ('dispatch.revoke','operations');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('production_planner','planning.read'),('shift_supervisor','planning.read'),('manufacturing_manager','planning.read'),
 ('production_planner','planning.order.manage'),
 ('production_planner','planning.schedule.manage'),
 ('shift_supervisor','dispatch.release'),('work_release_delegate','dispatch.release'),
 ('shift_supervisor','dispatch.revoke'),('manufacturing_manager','dispatch.revoke');

-- Correctie op 0162: de uitgestelde historiecontrole draait bij commit, buiten de persoonlijke
-- functie en dus onder de beperkte applicatierol. Eigenaarrechten zijn nodig om de order te lezen;
-- de functie doet niets anders dan controleren.
ALTER FUNCTION production_order_history_required() SECURITY DEFINER;
ALTER FUNCTION work_schedule_history_required() SECURITY DEFINER;

-- Gebiedscode uitsluitend uit de expliciete scopemapping van het area boven het knooppunt (0136).
CREATE FUNCTION planning_area_code(p_hierarchy uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=p_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id WHERE a.level='area'
$$;

CREATE FUNCTION planning_actor(p_permission text,p_hierarchy uuid,p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,p_permission,
         CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele planningsbevoegdheid voor deze scope' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

CREATE TRIGGER production_order_audit AFTER INSERT OR UPDATE ON production_order
    FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER work_schedule_audit AFTER INSERT OR UPDATE ON work_schedule
    FOR EACH ROW EXECUTE FUNCTION log_config();

-- ---------------------------------------------------------------------
-- Productieorders: reguliere planningshandelingen, geen wachtwoord (D121).
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_order_create(p_product uuid,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target production_order%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM product WHERE id=p_product AND actief) THEN
        RAISE EXCEPTION 'Onbekend of uitgezet product' USING ERRCODE='23503';
    END IF;
    actor:=planning_actor('planning.order.manage',NULL,p_product);
    INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,external_reference,description,created_by)
    VALUES (p_product,p_quantity,p_unit,p_due,p_priority,nullif(btrim(p_external),''),coalesce(p_description,''),actor)
    RETURNING * INTO target;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

-- Gedeelde lock- en scopecontrole; actuele productscope van de order is leidend.
CREATE FUNCTION planning_order_lock(p_id uuid,p_expected integer) RETURNS production_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',NULL,o.product_id);
    IF o.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Productieorder is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN o;
END $$;

CREATE FUNCTION planning_order_update(p_id uuid,p_expected integer,p_quantity numeric,p_unit uuid,p_due timestamptz,
    p_priority integer,p_external text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; result_no integer;
BEGIN
    o:=planning_order_lock(p_id,p_expected);
    UPDATE production_order SET requested_quantity=p_quantity,measurement_unit_id=p_unit,due_at=p_due,priority=p_priority,
        external_reference=nullif(btrim(p_external),''),description=coalesce(p_description,''),change_no=o.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE FUNCTION planning_order_transition(p_id uuid,p_expected integer,p_to text,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    IF p_to NOT IN ('released','closed','cancelled') THEN
        RAISE EXCEPTION 'Onbekende orderovergang' USING ERRCODE='22023';
    END IF;
    o:=planning_order_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF p_to='cancelled' AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514';
    END IF;
    UPDATE production_order SET status=p_to,change_no=o.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,o.status,p_to,actor,nullif(btrim(p_reason),''));
    RETURN result_no;
END $$;

CREATE FUNCTION planning_order_release(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'released',NULL)
$$;
CREATE FUNCTION planning_order_close(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'closed',p_reason)
$$;
CREATE FUNCTION planning_order_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'cancelled',p_reason)
$$;

-- ---------------------------------------------------------------------
-- Work schedules: gebiedsscope uit de expliciete scopemapping.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_schedule_create(p_hierarchy uuid,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; lvl text; target work_schedule%ROWTYPE;
BEGIN
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.schedule.manage',p_hierarchy,NULL);
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,description,created_by)
    VALUES (p_hierarchy,lvl,p_from,p_until,1,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',1,'change_no',0);
END $$;

CREATE FUNCTION planning_schedule_lock(p_id uuid,p_expected integer) RETURNS work_schedule
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE;
BEGIN
    SELECT * INTO s FROM work_schedule WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende work schedule' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.schedule.manage',s.hierarchy_id,NULL);
    IF s.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work schedule is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN s;
END $$;

CREATE FUNCTION planning_schedule_update(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    UPDATE work_schedule SET period_from=p_from,period_until=p_until,description=coalesce(p_description,''),change_no=s.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

-- Nieuwe conceptrevisie van een gepubliceerde schedule (zelfde gebied, expliciete voorganger).
CREATE FUNCTION planning_schedule_revise(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; target work_schedule%ROWTYPE;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,description,created_by)
    VALUES (s.hierarchy_id,s.hierarchy_level,p_from,p_until,s.revision+1,s.id,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'draft',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'revision',target.revision,'change_no',0);
END $$;

-- Publiceren: een voorganger wordt in dezelfde transactie vervangen (lockvolgorde voorganger, opvolger).
CREATE FUNCTION planning_schedule_publish(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE pred_id uuid; pred work_schedule%ROWTYPE; s work_schedule%ROWTYPE; actor uuid; result_no integer; pred_no integer;
BEGIN
    SELECT supersedes_id INTO pred_id FROM work_schedule WHERE id=p_id;
    IF pred_id IS NOT NULL THEN
        SELECT * INTO pred FROM work_schedule WHERE id=pred_id FOR UPDATE;
    END IF;
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF s.status<>'draft' THEN RAISE EXCEPTION 'Alleen een concept wordt gepubliceerd' USING ERRCODE='22023'; END IF;
    IF pred_id IS NOT NULL THEN
        UPDATE work_schedule SET status='superseded',change_no=pred.change_no+1 WHERE id=pred_id RETURNING change_no INTO pred_no;
        INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (pred_id,pred_no,'published','superseded',actor,'Vervangen door '||s.code);
    END IF;
    UPDATE work_schedule SET status='published',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (p_id,result_no,'draft','published',actor);
    RETURN result_no;
END $$;

CREATE FUNCTION planning_schedule_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE work_schedule SET status='cancelled',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,s.status,'cancelled',actor,p_reason);
    RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION planning_area_code(uuid),planning_actor(text,uuid,uuid),
    planning_order_create(uuid,numeric,uuid,timestamptz,integer,text,text),planning_order_lock(uuid,integer),
    planning_order_update(uuid,integer,numeric,uuid,timestamptz,integer,text,text),
    planning_order_transition(uuid,integer,text,text),planning_order_release(uuid,integer),
    planning_order_close(uuid,integer,text),planning_order_cancel(uuid,integer,text),
    planning_schedule_create(uuid,timestamptz,timestamptz,text),planning_schedule_lock(uuid,integer),
    planning_schedule_update(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_revise(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_publish(uuid,integer),planning_schedule_cancel(uuid,integer,text) FROM PUBLIC;

-- Migratie 0164: work requests (toekomstig lot) en job orders (batch) (#118.1, D121).
-- Eén work request per toekomstig lot, één job order per batch. Processtappen blijven
-- onderdeel van recept en uitvoering (ISA-88); geen job order per stap. Geen werkvrijgave,
-- batchkoppeling of lotvorming in deze migratie.

ALTER TABLE planning_code_counter DROP CONSTRAINT planning_code_counter_prefix_check;
ALTER TABLE planning_code_counter ADD CONSTRAINT planning_code_counter_prefix_check CHECK (prefix IN ('PO','WS','WR','JO'));

-- ---------------------------------------------------------------------
-- Work request: wat samen één lot wordt. Gebied expliciet; schedulelidmaatschap volgt
-- uit gebied en periode van gepubliceerde schedules (geen kopie bij nieuwe revisie).
-- ---------------------------------------------------------------------
CREATE TABLE work_request (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^WR-[0-9]{4}-[0-9]{4}$'),
    production_order_id uuid NOT NULL REFERENCES production_order(id),
    hierarchy_id uuid NOT NULL,
    hierarchy_level text NOT NULL CHECK (hierarchy_level IN ('area','cell')),
    -- Toegepaste lotnorm expliciet: de lotregel van deze vrijgegeven revisie (0107), geen automatische keuze.
    norm_recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    nominal_batch_count integer NOT NULL CHECK (nominal_batch_count BETWEEN 1 AND 50),
    deviation_reason text CHECK (deviation_reason ~ '[^[:space:]]' AND length(deviation_reason) <= 2000),
    description text NOT NULL DEFAULT '' CHECK (length(description) <= 2000),
    status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','lot_formed','cancelled')),
    lot_id uuid UNIQUE REFERENCES lot(id),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    FOREIGN KEY (hierarchy_id, hierarchy_level) REFERENCES equipment_hierarchy(id, level),
    CHECK ((status = 'lot_formed') = (lot_id IS NOT NULL))
);
CREATE INDEX work_request_order_idx ON work_request(production_order_id);

CREATE TABLE work_request_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    work_request_id uuid NOT NULL REFERENCES work_request(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('planned','lot_formed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('planned','lot_formed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (work_request_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'planned' AND change_no = 0)
        OR (from_status, to_status) IN (('planned','lot_formed'),('planned','cancelled'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL)
);

-- ---------------------------------------------------------------------
-- Job order: één batch op één exacte receptvrijgave.
-- Statussen na 'planned' worden uitsluitend door werkvrijgave/uitvoering gezet (#119, fase 6).
-- ---------------------------------------------------------------------
CREATE TABLE job_order (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^JO-[0-9]{4}-[0-9]{4}$'),
    work_request_id uuid NOT NULL REFERENCES work_request(id),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    planned_quantity numeric NOT NULL
        CHECK (planned_quantity NOT IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) AND planned_quantity > 0),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    planned_start timestamptz NOT NULL CHECK (isfinite(planned_start)),
    planned_end timestamptz NOT NULL CHECK (isfinite(planned_end)),
    sequence integer NOT NULL CHECK (sequence > 0),
    status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','dispatched','in_execution','completed','cancelled')),
    change_no integer NOT NULL DEFAULT 0 CHECK (change_no >= 0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    CHECK (planned_end > planned_start)
);
CREATE INDEX job_order_request_idx ON job_order(work_request_id);
CREATE INDEX job_order_release_idx ON job_order(recipe_release_id);
CREATE UNIQUE INDEX job_order_sequence_open ON job_order(work_request_id, sequence) WHERE status <> 'cancelled';

CREATE TABLE job_order_status_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    change_no integer NOT NULL CHECK (change_no >= 0),
    from_status text CHECK (from_status IN ('planned','dispatched','in_execution','completed','cancelled')),
    to_status text NOT NULL CHECK (to_status IN ('planned','dispatched','in_execution','completed','cancelled')),
    changed_by uuid NOT NULL REFERENCES gebruiker(id),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(changed_at)),
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    UNIQUE (job_order_id, change_no),
    CHECK ((from_status IS NULL AND to_status = 'planned' AND change_no = 0)
        OR (from_status, to_status) IN (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),
                                        ('dispatched','in_execution'),('in_execution','completed'))),
    CHECK (to_status <> 'cancelled' OR reason IS NOT NULL),
    CHECK (NOT (from_status = 'dispatched' AND to_status = 'planned') OR reason IS NOT NULL)
);

-- Releasecontext van een job order: product, receptversie en eenheid van de referentieformule.
CREATE FUNCTION planning_release_context(p_release uuid, OUT product_id uuid, OUT master_recipe_id uuid,
    OUT recipe_version_id uuid, OUT unit_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT m.product_id, m.id, r.recipe_version_id, f.reference_unit_id
      FROM recipe_release r JOIN master_recipe m ON m.id = r.master_recipe_id
      LEFT JOIN recipe_formula f ON f.recipe_version_id = r.recipe_version_id
     WHERE r.id = p_release
$$;

CREATE FUNCTION work_request_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; ctx record; norm integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Work request wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Requestcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Nieuwe work request start als gepland zonder lot' USING ERRCODE='22023';
        END IF;
        SELECT * INTO o FROM production_order WHERE id = NEW.production_order_id FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
        IF o.status <> 'released' THEN
            RAISE EXCEPTION 'Work requests alleen bij een voor planning vrijgegeven order' USING ERRCODE='55000';
        END IF;
        ctx := planning_release_context(NEW.norm_recipe_release_id);
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id = NEW.norm_recipe_release_id) THEN
            RAISE EXCEPTION 'Lotnorm van een ingetrokken receptvrijgave' USING ERRCODE='23514';
        END IF;
        IF ctx.product_id IS DISTINCT FROM o.product_id THEN
            RAISE EXCEPTION 'Lotnorm hoort bij een recept van een ander product' USING ERRCODE='23514';
        END IF;
        SELECT nominal_batch_count INTO norm FROM recipe_lot_rule WHERE recipe_version_id = ctx.recipe_version_id;
        IF norm IS NULL OR norm <> NEW.nominal_batch_count THEN
            RAISE EXCEPTION 'Lotnorm moet exact de lotregel van de gekozen receptrevisie zijn' USING ERRCODE='23514';
        END IF;
        NEW.code := planning_issue_code('WR', NEW.created_at);
        RETURN NEW;
    END IF;
    IF (NEW.id, NEW.code, NEW.production_order_id, NEW.hierarchy_id, NEW.hierarchy_level, NEW.norm_recipe_release_id,
        NEW.nominal_batch_count, NEW.created_at, NEW.created_by)
       IS DISTINCT FROM (OLD.id, OLD.code, OLD.production_order_id, OLD.hierarchy_id, OLD.hierarchy_level,
        OLD.norm_recipe_release_id, OLD.nominal_batch_count, OLD.created_at, OLD.created_by) THEN
        RAISE EXCEPTION 'Identiteit, order, gebied en lotnorm van een work request liggen vast' USING ERRCODE='55000';
    END IF;
    IF NEW.change_no <> OLD.change_no + 1 THEN
        RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
    END IF;
    IF OLD.status <> 'planned' THEN
        RAISE EXCEPTION 'Gevormd of geannuleerd work request is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN (('planned','lot_formed'),('planned','cancelled')) THEN
        RAISE EXCEPTION 'Ongeldige statusovergang work request' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'cancelled' AND EXISTS (SELECT 1 FROM job_order WHERE work_request_id = NEW.id AND status <> 'cancelled') THEN
        RAISE EXCEPTION 'Annuleer eerst de job orders van dit work request' USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'lot_formed' THEN
        RAISE EXCEPTION 'Lotvorming volgt met de uitvoering (fase 6)' USING ERRCODE='0A000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_request_guard BEFORE INSERT OR UPDATE OR DELETE ON work_request
    FOR EACH ROW EXECUTE FUNCTION work_request_guard();

-- Een job order hoort bij het product van de order, gebruikt de op het geplande begin
-- effectieve vrijgave van zijn recept, de eenheid van de referentieformule (D117) en
-- botst niet met een incompatibiliteitsregel van een andere batch in hetzelfde toekomstige lot.
CREATE FUNCTION job_order_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE wr work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; effective uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Job order wordt niet verwijderd; annuleer met reden' USING ERRCODE='55000';
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.code IS NOT NULL THEN
            RAISE EXCEPTION 'Jobcode wordt door de database uitgegeven' USING ERRCODE='22023';
        END IF;
        IF NEW.status <> 'planned' OR NEW.change_no <> 0 THEN
            RAISE EXCEPTION 'Nieuwe job order start als gepland' USING ERRCODE='22023';
        END IF;
        NEW.code := planning_issue_code('JO', NEW.created_at);
    ELSE
        IF (NEW.id, NEW.code, NEW.work_request_id, NEW.created_at, NEW.created_by)
           IS DISTINCT FROM (OLD.id, OLD.code, OLD.work_request_id, OLD.created_at, OLD.created_by) THEN
            RAISE EXCEPTION 'Identiteit van een job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.change_no <> OLD.change_no + 1 THEN
            RAISE EXCEPTION 'Verouderde of ongeldige wijzigingsteller' USING ERRCODE='40001';
        END IF;
        IF OLD.status IN ('completed','cancelled') THEN
            RAISE EXCEPTION 'Afgeronde of geannuleerde job order is onveranderlijk' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> OLD.status AND NOT (OLD.status, NEW.status) IN
            (('planned','dispatched'),('dispatched','planned'),('planned','cancelled'),('dispatched','in_execution'),('in_execution','completed')) THEN
            RAISE EXCEPTION 'Ongeldige statusovergang job order' USING ERRCODE='22023';
        END IF;
        -- D121: materiële wijziging van vrijgegeven werk alleen na intrekking (terug naar planned).
        IF (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start, NEW.planned_end, NEW.sequence)
           IS DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start, OLD.planned_end, OLD.sequence)
           AND (OLD.status <> 'planned' OR NEW.status <> 'planned') THEN
            RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
        END IF;
        IF NEW.status <> 'planned' OR (NEW.recipe_release_id, NEW.planned_quantity, NEW.measurement_unit_id, NEW.planned_start)
           IS NOT DISTINCT FROM (OLD.recipe_release_id, OLD.planned_quantity, OLD.measurement_unit_id, OLD.planned_start) THEN
            RETURN NEW;
        END IF;
    END IF;
    -- Serialiseer per toekomstig lot voor de compatibiliteitscontrole.
    SELECT * INTO wr FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    IF wr.status <> 'planned' THEN
        RAISE EXCEPTION 'Work request is niet meer in planning' USING ERRCODE='55000';
    END IF;
    SELECT * INTO o FROM production_order WHERE id = wr.production_order_id;
    IF o.status <> 'released' THEN
        RAISE EXCEPTION 'Productieorder is niet vrijgegeven voor planning' USING ERRCODE='55000';
    END IF;
    ctx := planning_release_context(NEW.recipe_release_id);
    IF ctx.product_id IS NULL THEN RAISE EXCEPTION 'Onbekende receptvrijgave' USING ERRCODE='23503'; END IF;
    IF ctx.product_id <> o.product_id THEN
        RAISE EXCEPTION 'Recept hoort bij een ander product dan de order' USING ERRCODE='23514';
    END IF;
    effective := recipe_effective_release(ctx.master_recipe_id, NEW.planned_start, clock_timestamp());
    IF effective IS DISTINCT FROM ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Receptrevisie is op het geplande begin niet de effectieve vrijgave' USING ERRCODE='23514';
    END IF;
    IF ctx.unit_id IS NULL OR ctx.unit_id <> NEW.measurement_unit_id THEN
        RAISE EXCEPTION 'Eenheid moet de eenheid van de referentieformule zijn; geen omzetting' USING ERRCODE='23514';
    END IF;
    IF EXISTS (
        SELECT 1 FROM job_order j JOIN recipe_release r ON r.id = j.recipe_release_id
         JOIN recipe_compatibility_rule c ON (c.recipe_version_id = r.recipe_version_id AND c.other_recipe_version_id = ctx.recipe_version_id)
                                          OR (c.other_recipe_version_id = r.recipe_version_id AND c.recipe_version_id = ctx.recipe_version_id)
         WHERE j.work_request_id = NEW.work_request_id AND j.status <> 'cancelled' AND j.id <> NEW.id) THEN
        RAISE EXCEPTION 'Receptrevisies zijn expliciet incompatibel binnen één lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order
    FOR EACH ROW EXECUTE FUNCTION job_order_guard();

-- Statushistorie als keten, zoals 0162.
CREATE FUNCTION work_request_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; prev work_request_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000'; END IF;
    SELECT * INTO w FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO prev FROM work_request_status_history WHERE work_request_id = NEW.work_request_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> w.status OR NEW.change_no <> w.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op het work request' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_request_history_guard BEFORE INSERT OR UPDATE OR DELETE ON work_request_status_history
    FOR EACH ROW EXECUTE FUNCTION work_request_history_guard();

CREATE FUNCTION job_order_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; prev job_order_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id = NEW.job_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO prev FROM job_order_status_history WHERE job_order_id = NEW.job_order_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> j.status OR NEW.change_no <> j.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op de job order' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_history_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_status_history
    FOR EACH ROW EXECUTE FUNCTION job_order_history_guard();

CREATE FUNCTION work_request_history_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_request%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_request WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_request_status_history WHERE work_request_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status OR (TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_request_status_history WHERE work_request_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status)) THEN
        RAISE EXCEPTION 'Work request % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER work_request_history_required AFTER INSERT OR UPDATE ON work_request
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION work_request_history_required();

CREATE FUNCTION job_order_history_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur job_order%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM job_order WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM job_order_status_history WHERE job_order_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status OR (TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM job_order_status_history WHERE job_order_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status)) THEN
        RAISE EXCEPTION 'Job order % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER job_order_history_required AFTER INSERT OR UPDATE ON job_order
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION job_order_history_required();

-- Order afsluiten of annuleren alleen als al het werk is afgerond of geannuleerd.
CREATE FUNCTION production_order_open_work_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id = w.id
         WHERE w.production_order_id = NEW.id AND j.status NOT IN ('completed','cancelled')) THEN
        RAISE EXCEPTION 'Order heeft nog open job orders; annuleer of rond die eerst af' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER production_order_open_work_guard BEFORE UPDATE OF status ON production_order
    FOR EACH ROW EXECUTE FUNCTION production_order_open_work_guard();

CREATE TRIGGER work_request_audit AFTER INSERT OR UPDATE ON work_request FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_order_audit AFTER INSERT OR UPDATE ON job_order FOR EACH ROW EXECUTE FUNCTION log_config();

-- ---------------------------------------------------------------------
-- Persoonlijke planningsfuncties (reguliere planning, geen wachtwoord; D121).
-- Scope: product van de order en gebied van het work request in één grantcontrole.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_request_create(p_order uuid,p_hierarchy uuid,p_norm_release uuid,p_nominal integer,p_description text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; lvl text; actor uuid; target work_request%ROWTYPE;
BEGIN
    SELECT * INTO o FROM production_order WHERE id=p_order FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    SELECT level INTO lvl FROM equipment_hierarchy WHERE id=p_hierarchy;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503'; END IF;
    actor:=planning_actor('planning.order.manage',p_hierarchy,o.product_id);
    INSERT INTO work_request(production_order_id,hierarchy_id,hierarchy_level,norm_recipe_release_id,nominal_batch_count,description,created_by)
    VALUES (p_order,p_hierarchy,lvl,p_norm_release,p_nominal,coalesce(p_description,''),actor) RETURNING * INTO target;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

CREATE FUNCTION planning_request_lock(p_id uuid,p_expected integer) RETURNS work_request
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT o.product_id INTO product FROM work_request x JOIN production_order o ON o.id=x.production_order_id WHERE x.id=p_id;
    PERFORM 1 FROM production_order o JOIN work_request x ON x.production_order_id=o.id WHERE x.id=p_id FOR UPDATE OF o;
    SELECT * INTO w FROM work_request WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',w.hierarchy_id,product);
    IF p_expected IS NOT NULL AND w.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work request is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN w;
END $$;

CREATE FUNCTION planning_request_update(p_id uuid,p_expected integer,p_deviation_reason text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; result_no integer;
BEGIN
    w:=planning_request_lock(p_id,p_expected);
    UPDATE work_request SET deviation_reason=nullif(btrim(p_deviation_reason),''),description=coalesce(p_description,''),change_no=w.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

CREATE FUNCTION planning_request_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; actor uuid; result_no integer;
BEGIN
    w:=planning_request_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE work_request SET status='cancelled',change_no=w.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

CREATE FUNCTION planning_job_create(p_request uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target job_order%ROWTYPE;
BEGIN
    PERFORM planning_request_lock(p_request,NULL);
    actor:=execution_transaction_actor();
    INSERT INTO job_order(work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by)
    VALUES (p_request,p_release,p_quantity,p_unit,p_start,p_end,p_sequence,actor) RETURNING * INTO target;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

CREATE FUNCTION planning_job_lock(p_id uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; req uuid;
BEGIN
    SELECT work_request_id INTO req FROM job_order WHERE id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    PERFORM planning_request_lock(req,NULL);
    SELECT * INTO j FROM job_order WHERE id=p_id FOR UPDATE;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN j;
END $$;

CREATE FUNCTION planning_job_update(p_id uuid,p_expected integer,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

-- Annuleren van nog niet vrijgegeven werk; vrijgegeven werk eerst intrekken (#119, wachtwoord).
CREATE FUNCTION planning_job_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk eerst intrekken via de werkvrijgave' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

REVOKE ALL ON work_request, work_request_status_history, job_order, job_order_status_history FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_release_context(uuid), work_request_guard(), job_order_guard(),
    work_request_history_guard(), job_order_history_guard(), work_request_history_required(), job_order_history_required(),
    production_order_open_work_guard(),
    planning_request_create(uuid,uuid,uuid,integer,text), planning_request_lock(uuid,integer),
    planning_request_update(uuid,integer,text,text), planning_request_cancel(uuid,integer,text),
    planning_job_create(uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer), planning_job_lock(uuid,integer),
    planning_job_update(uuid,integer,uuid,numeric,uuid,timestamptz,timestamptz,integer),
    planning_job_cancel(uuid,integer,text) FROM PUBLIC;

-- Migratie 0165: werkvrijgave, batchnummer bij eerste vrijgave, intrekking, annulering,
-- collectieve vrijgave en omzeilingsbeveiliging (#119, D120, D121, D122).
-- Werkvrijgave is geen productiestart en geen kwaliteitsvrijgave.

-- Eén batch per job order; koppeling ontstaat bij de eerste vrijgave en wijzigt nooit meer.
ALTER TABLE job_order ADD COLUMN batch_id uuid UNIQUE REFERENCES batch(id);

-- ---------------------------------------------------------------------
-- Vrijgaveverzoek (ook collectief): één persoonlijke herauthenticatie, uitkomst per batch.
-- ---------------------------------------------------------------------
CREATE TABLE work_release_request (
    id uuid PRIMARY KEY,
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(requested_at)),
    rush boolean NOT NULL,
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    valid_until timestamptz CHECK (valid_until IS NULL OR isfinite(valid_until)),
    job_order_ids uuid[] NOT NULL CHECK (cardinality(job_order_ids) BETWEEN 1 AND 100),
    CHECK (NOT rush OR reason IS NOT NULL)
);

CREATE TABLE job_dispatch (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    dispatch_no integer NOT NULL CHECK (dispatch_no > 0),
    request_id uuid NOT NULL REFERENCES work_release_request(id),
    batch_id uuid NOT NULL REFERENCES batch(id),
    released_by uuid NOT NULL REFERENCES gebruiker(id),
    released_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(released_at)),
    valid_until timestamptz CHECK (valid_until IS NULL OR (isfinite(valid_until) AND valid_until > released_at)),
    rush boolean NOT NULL,
    reason text CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000),
    -- Exacte vrijgegeven inhoud van de job order.
    job_change_no integer NOT NULL CHECK (job_change_no >= 0),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    planned_quantity numeric NOT NULL,
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    planned_start timestamptz NOT NULL,
    planned_end timestamptz NOT NULL,
    UNIQUE (job_order_id, dispatch_no),
    UNIQUE (request_id, job_order_id),
    CHECK (NOT rush OR reason IS NOT NULL)
);
CREATE INDEX job_dispatch_batch_idx ON job_dispatch(batch_id);

CREATE TABLE job_dispatch_revocation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dispatch_id uuid NOT NULL UNIQUE REFERENCES job_dispatch(id),
    revoked_by uuid NOT NULL REFERENCES gebruiker(id),
    revoked_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(revoked_at)),
    reason text NOT NULL CHECK (reason ~ '[^[:space:]]' AND length(reason) <= 2000)
);

-- Uitkomst per batch van ieder verzoek, ook de niet vrijgegeven batches.
CREATE TABLE work_release_request_item (
    request_id uuid NOT NULL REFERENCES work_release_request(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    outcome text NOT NULL CHECK (outcome IN ('released','blocked')),
    blockers text[] NOT NULL DEFAULT '{}',
    dispatch_id uuid UNIQUE REFERENCES job_dispatch(id),
    PRIMARY KEY (request_id, job_order_id),
    CHECK ((outcome = 'released') = (dispatch_id IS NOT NULL AND cardinality(blockers) = 0))
);

CREATE FUNCTION work_release_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Vrijgavebewijs is onveranderlijk' USING ERRCODE='55000';
END $$;
CREATE TRIGGER work_release_request_immutable BEFORE UPDATE OR DELETE ON work_release_request
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER job_dispatch_immutable BEFORE UPDATE OR DELETE ON job_dispatch
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER job_dispatch_revocation_immutable BEFORE UPDATE OR DELETE ON job_dispatch_revocation
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();
CREATE TRIGGER work_release_request_item_immutable BEFORE UPDATE OR DELETE ON work_release_request_item
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();

-- De koppeling job order → batch wordt eenmalig gezet bij vrijgave en blijft daarna gelijk.
CREATE FUNCTION job_order_batch_link_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkvrijgave' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.batch_id IS NOT NULL AND NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
        RAISE EXCEPTION 'Batchkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.batch_id IS NULL AND NEW.batch_id IS NOT NULL AND NOT (OLD.status = 'planned' AND NEW.status = 'dispatched') THEN
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkvrijgave' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'dispatched' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Vrijgegeven job order zonder batch' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_batch_link_guard BEFORE INSERT OR UPDATE ON job_order
    FOR EACH ROW EXECUTE FUNCTION job_order_batch_link_guard();

-- Actieve vrijgave: de laatste, niet ingetrokken vrijgave van een job order.
CREATE FUNCTION job_order_active_dispatch(p_job uuid) RETURNS job_dispatch
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT d.* FROM job_dispatch d
     WHERE d.job_order_id = p_job AND NOT EXISTS (SELECT 1 FROM job_dispatch_revocation r WHERE r.dispatch_id = d.id)
     ORDER BY d.dispatch_no DESC LIMIT 1
$$;

-- ---------------------------------------------------------------------
-- D120: bestaande routes kunnen de werkvrijgave niet omzeilen.
-- Geldt voor iedere databasegebruiker; batches zonder job order blijven ongewijzigd.
-- ---------------------------------------------------------------------
CREATE FUNCTION batch_work_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij werkvrijgave en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe vrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkvrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) vrijgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Werkvrijgave van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor vrijgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER batch_02_work_release BEFORE UPDATE OR DELETE ON batch
    FOR EACH ROW EXECUTE FUNCTION batch_work_release_guard();

-- Planning annuleert geen werk dat al een batchnummer heeft; dat gaat via de werkvrijgave (wachtwoord).
CREATE OR REPLACE FUNCTION planning_job_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'planned' OR j.batch_id IS NOT NULL THEN
        RAISE EXCEPTION 'Vrijgegeven werk eerst intrekken of annuleren via de werkvrijgave' USING ERRCODE='55000';
    END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE job_order SET status='cancelled',change_no=j.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,'planned','cancelled',actor,p_reason);
    RETURN result_no;
END $$;

-- ---------------------------------------------------------------------
-- Validatie per job order (gestructureerde blokkades, geen wijziging).
-- ---------------------------------------------------------------------
CREATE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        b:=array_append(b,'no_permission');
    END IF;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    -- Effectief op het geplande begin, of nu als dat begin al voorbij is.
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    RETURN b;
END $$;

-- Vooraf zichtbaar welke batches wel en niet vrijgegeven kunnen worden (geen wachtwoord).
CREATE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[];
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN work_request w ON w.id=j.work_request_id
                     JOIN production_order o ON o.id=w.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        result:=result||jsonb_build_object('job_order_id',jid,'code',(SELECT code FROM job_order WHERE id=jid),
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b));
    END LOOP;
    RETURN jsonb_build_object('items',result);
END $$;

-- Volgend batchnummer: zelfde notatie, reeks en lock als de bestaande planning (plan_batches).
CREATE FUNCTION work_release_next_batchnumber() RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE jaar text:=to_char(current_date,'YYYY'); volgend integer;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(batchnummer,8)::int),0)+1 INTO volgend FROM batch WHERE batchnummer LIKE 'B-'||jaar||'-%';
    IF volgend>9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', jaar USING ERRCODE='54000'; END IF;
    RETURN 'B-'||jaar||'-'||lpad(volgend::text,4,'0');
END $$;

-- Persoonlijke herauthenticatie zoals 0123: denied/locked als retourwaarde, de API commit die.
CREATE FUNCTION work_release_authenticate(p_actor uuid,p_password text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE name text; login record;
BEGIN
    SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    SELECT * INTO login FROM inloggen(name,p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    RETURN 'ok';
END $$;

-- ---------------------------------------------------------------------
-- Werkvrijgave (één of meer batches). p_expected is de set die volgens de
-- voorafgaande controle vrijgegeven wordt; wijkt de uitkomst af, dan niets (40001).
-- Herhaling met hetzelfde verzoek-ID geeft de vastgelegde uitkomst, zonder nieuwe nummers.
-- ---------------------------------------------------------------------
CREATE FUNCTION work_release_confirmed(p_request uuid,p_jobs uuid[],p_expected uuid[],p_rush boolean,
    p_reason text,p_valid_until timestamptz,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev work_release_request%ROWTYPE; jid uuid; b text[]; ok uuid[]:='{}';
    j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; bid uuid; num text; n integer; did uuid; dno integer;
    items jsonb:='[]';
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL OR p_rush IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en spoedkeuze vereist' USING ERRCODE='22023'; END IF;
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x)
       OR p_expected IS NULL OR NOT (p_expected <@ p_jobs) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders en de verwachte vrij te geven set' USING ERRCODE='22023';
    END IF;
    -- Herhaald verzoek: dezelfde persoon en selectie, opnieuw bevestigd; geen nieuwe uitgifte.
    SELECT * INTO prev FROM work_release_request WHERE id=p_request;
    IF FOUND THEN
        IF prev.requested_by<>actor OR NOT (prev.job_order_ids @> p_jobs AND prev.job_order_ids <@ p_jobs) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander vrijgaveverzoek' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        SELECT jsonb_agg(jsonb_build_object('job_order_id',i.job_order_id,'outcome',i.outcome,'blockers',to_jsonb(i.blockers),
                 'batchnummer',(SELECT batchnummer FROM batch x JOIN job_dispatch d ON d.batch_id=x.id WHERE d.id=i.dispatch_id))
                 ORDER BY i.job_order_id) INTO items
          FROM work_release_request_item i WHERE i.request_id=p_request;
        RETURN jsonb_build_object('status','replayed','items',items);
    END IF;
    IF p_rush AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Spoedvrijgave vereist een reden' USING ERRCODE='23514';
    END IF;
    IF p_valid_until IS NOT NULL AND (NOT isfinite(p_valid_until) OR p_valid_until<=clock_timestamp()) THEN
        RAISE EXCEPTION 'Geldig tot moet in de toekomst liggen' USING ERRCODE='22023';
    END IF;
    -- Vaste lockvolgorde: orders, work requests, job orders (oplopend ID).
    PERFORM 1 FROM production_order WHERE id IN (SELECT w2.production_order_id FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (SELECT work_request_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j2 ON j2.id=x JOIN work_request w2 ON w2.id=j2.work_request_id
                     JOIN production_order o2 ON o2.id=w2.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w2.hierarchy_id),o2.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        IF cardinality(work_release_blockers(jid,actor))=0 THEN ok:=ok||jid; END IF;
    END LOOP;
    IF NOT (ok @> p_expected AND ok <@ p_expected) THEN
        RAISE EXCEPTION 'Uitkomst wijkt af van de controle; controleer de selectie opnieuw' USING ERRCODE='40001';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO work_release_request(id,requested_by,rush,reason,valid_until,job_order_ids)
    VALUES (p_request,actor,p_rush,nullif(btrim(p_reason),''),p_valid_until,p_jobs);
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        IF cardinality(b)>0 THEN
            INSERT INTO work_release_request_item(request_id,job_order_id,outcome,blockers) VALUES (p_request,jid,'blocked',b);
            items:=items||jsonb_build_object('job_order_id',jid,'outcome','blocked','blockers',to_jsonb(b));
            CONTINUE;
        END IF;
        SELECT * INTO j FROM job_order WHERE id=jid;
        SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
        SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
        IF j.batch_id IS NULL THEN
            num:=work_release_next_batchnumber();
            INSERT INTO batch(batchnummer,bron,status,geplande_dag,product_id,opmerking,gepland_door)
            VALUES (num,'planner','gepland',(j.planned_start AT TIME ZONE fabriekstijdzone())::date,o.product_id,'Werkvrijgave '||j.code,actor)
            RETURNING id INTO bid;
        ELSE
            bid:=j.batch_id;
            SELECT batchnummer INTO num FROM batch WHERE id=bid;
            UPDATE batch SET geplande_dag=(j.planned_start AT TIME ZONE fabriekstijdzone())::date
             WHERE id=bid AND geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date;
        END IF;
        UPDATE job_order SET status='dispatched',batch_id=bid,change_no=j.change_no+1 WHERE id=jid RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (jid,n,'planned','dispatched',actor,nullif(btrim(p_reason),''));
        SELECT coalesce(max(dispatch_no),0)+1 INTO dno FROM job_dispatch WHERE job_order_id=jid;
        INSERT INTO job_dispatch(job_order_id,dispatch_no,request_id,batch_id,released_by,valid_until,rush,reason,job_change_no,
            recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end)
        VALUES (jid,dno,p_request,bid,actor,p_valid_until,p_rush,nullif(btrim(p_reason),''),n,
            j.recipe_release_id,j.planned_quantity,j.measurement_unit_id,j.planned_start,j.planned_end) RETURNING id INTO did;
        INSERT INTO work_release_request_item(request_id,job_order_id,outcome,dispatch_id) VALUES (p_request,jid,'released',did);
        items:=items||jsonb_build_object('job_order_id',jid,'outcome','released','blockers','[]'::jsonb,'batchnummer',num);
    END LOOP;
    RETURN jsonb_build_object('status','completed','items',items);
END $$;

-- Gedeelde controle voor intrekken/annuleren van vrijgegeven werk.
CREATE FUNCTION work_release_revoke_lock(p_job uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT w2.* INTO w FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=w.id FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.revoke',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele intrekkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF j.status IN ('in_execution','completed') THEN
        RAISE EXCEPTION 'Gestart werk loopt via de gecontroleerde uitvoeringsprocessen, niet via intrekking' USING ERRCODE='55000';
    END IF;
    RETURN j;
END $$;

CREATE FUNCTION work_release_revoke_confirmed(p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'dispatched' THEN RAISE EXCEPTION 'Alleen vrijgegeven werk wordt ingetrokken' USING ERRCODE='55000'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekking vereist een reden' USING ERRCODE='23514'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    d:=job_order_active_dispatch(p_job);
    INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
    UPDATE job_order SET status='planned',change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    RETURN jsonb_build_object('status','revoked','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id));
END $$;

-- Annuleren van werk met batchnummer: intrekken (indien vrijgegeven), job annuleren, batch laten vervallen.
CREATE FUNCTION work_release_cancel_confirmed(p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.batch_id IS NULL OR j.status NOT IN ('planned','dispatched') THEN
        RAISE EXCEPTION 'Alleen vrijgegeven of eerder vrijgegeven werk wordt zo geannuleerd' USING ERRCODE='55000';
    END IF;
    IF length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Annulering vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    n:=j.change_no;
    IF j.status='dispatched' THEN
        d:=job_order_active_dispatch(p_job);
        INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
        UPDATE job_order SET status='planned',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    END IF;
    UPDATE job_order SET status='cancelled',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'planned','cancelled',actor,btrim(p_reason));
    UPDATE batch SET status='vervallen',vervallen_reden=btrim(p_reason) WHERE id=j.batch_id;
    RETURN jsonb_build_object('status','cancelled','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id));
END $$;

CREATE TRIGGER job_dispatch_audit AFTER INSERT ON job_dispatch FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_dispatch_revocation_audit AFTER INSERT ON job_dispatch_revocation FOR EACH ROW EXECUTE FUNCTION log_config();

REVOKE ALL ON work_release_request, job_dispatch, job_dispatch_revocation, work_release_request_item FROM PUBLIC;
REVOKE ALL ON FUNCTION work_release_immutable(), job_order_batch_link_guard(), job_order_active_dispatch(uuid),
    batch_work_release_guard(), work_release_blockers(uuid,uuid), work_release_preview(uuid[]),
    work_release_next_batchnumber(), work_release_authenticate(uuid,text),
    work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text),
    work_release_revoke_lock(uuid,integer), work_release_revoke_confirmed(uuid,integer,text,text),
    work_release_cancel_confirmed(uuid,integer,text,text) FROM PUBLIC;

-- Migratie 0166: middelen, personeel en capaciteit per job order (#118.2–118.4).
-- Planning mag waarschuwen; werkvrijgave toetst. Geen fysieke reservering, geen
-- personeelsrooster als bewijs van inzet (D32/D76), geen automatische toewijzing.

CREATE TABLE job_order_equipment_plan (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    recipe_equipment_requirement_id uuid NOT NULL REFERENCES recipe_equipment_requirement(id),
    equipment_id uuid NOT NULL REFERENCES equipment(id),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    removed_by uuid REFERENCES gebruiker(id),
    removed_at timestamptz CHECK (removed_at IS NULL OR isfinite(removed_at)),
    CHECK ((removed_by IS NULL) = (removed_at IS NULL))
);
CREATE UNIQUE INDEX job_order_equipment_plan_active ON job_order_equipment_plan(job_order_id, recipe_equipment_requirement_id, equipment_id)
    WHERE removed_at IS NULL;
CREATE INDEX job_order_equipment_plan_equipment ON job_order_equipment_plan(equipment_id) WHERE removed_at IS NULL;

CREATE TABLE job_order_personnel_plan (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    recipe_personnel_requirement_id uuid NOT NULL REFERENCES recipe_personnel_requirement(id),
    -- Optioneel benoemd persoon; leeg = geplande behoefte zonder naam.
    user_id uuid REFERENCES gebruiker(id),
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(created_at)),
    removed_by uuid REFERENCES gebruiker(id),
    removed_at timestamptz CHECK (removed_at IS NULL OR isfinite(removed_at)),
    CHECK ((removed_by IS NULL) = (removed_at IS NULL))
);
CREATE UNIQUE INDEX job_order_personnel_plan_person ON job_order_personnel_plan(job_order_id, recipe_personnel_requirement_id, user_id)
    WHERE removed_at IS NULL AND user_id IS NOT NULL;

-- Geldige kwalificatie op een moment (zelfde regels als autorisatie, D101).
CREATE FUNCTION planning_qualified(p_user uuid,p_qualification text,p_at timestamptz) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM gebruiker u WHERE u.id=p_user AND u.actief AND NOT u.gedeeld)
       AND EXISTS (SELECT 1 FROM personnel_qualification q WHERE q.user_id=p_user AND q.qualification_code=p_qualification
                    AND q.valid_from<=p_at AND (q.valid_until IS NULL OR p_at<q.valid_until) AND q.revoked_at IS NULL)
$$;

-- Ligt het middel in het gebied van het work request (zelfde knooppunt of daaronder)?
CREATE FUNCTION planning_equipment_in_area(p_equipment uuid,p_hierarchy uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT h.id,h.parent_id FROM equipment e JOIN equipment_hierarchy h ON h.id=e.hierarchy_id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id FROM equipment_hierarchy h JOIN up ON h.id=up.parent_id
    )
    SELECT EXISTS (SELECT 1 FROM up WHERE id=p_hierarchy)
$$;

CREATE FUNCTION job_order_equipment_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; ctx record; req recipe_equipment_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Middelplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Middelen van vrijgegeven werk wijzigen alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_equipment_requirement_id,NEW.equipment_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_equipment_requirement_id,OLD.equipment_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Middelplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe middelplanning is actief' USING ERRCODE='22023'; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_equipment_requirement WHERE id=NEW.recipe_equipment_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Middelenvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF req.equipment_class_id IS NULL OR NOT EXISTS (SELECT 1 FROM equipment_class_assignment
        WHERE equipment_id=NEW.equipment_id AND equipment_class_id=req.equipment_class_id) THEN
        RAISE EXCEPTION 'Middel hoort niet bij de vereiste middelklasse' USING ERRCODE='23514';
    END IF;
    IF NOT planning_equipment_in_area(NEW.equipment_id,w.hierarchy_id) THEN
        RAISE EXCEPTION 'Middel ligt buiten het gebied van het lot' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_equipment_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_equipment_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal middelen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_equipment_plan_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_equipment_plan
    FOR EACH ROW EXECUTE FUNCTION job_order_equipment_plan_guard();

CREATE FUNCTION job_order_personnel_plan_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; req recipe_personnel_requirement%ROWTYPE; active integer;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Personeelsplanning wordt niet verwijderd; markeer als verwijderd' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE id=coalesce(NEW.job_order_id,OLD.job_order_id) FOR UPDATE;
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Personeel van vrijgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.job_order_id,NEW.recipe_personnel_requirement_id,NEW.user_id,NEW.created_by,NEW.created_at)
           IS DISTINCT FROM (OLD.id,OLD.job_order_id,OLD.recipe_personnel_requirement_id,OLD.user_id,OLD.created_by,OLD.created_at)
           OR OLD.removed_at IS NOT NULL OR NEW.removed_at IS NULL THEN
            RAISE EXCEPTION 'Personeelsplanning alleen eenmalig als verwijderd markeren' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.removed_at IS NOT NULL THEN RAISE EXCEPTION 'Nieuwe personeelsplanning is actief' USING ERRCODE='22023'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    SELECT * INTO req FROM recipe_personnel_requirement WHERE id=NEW.recipe_personnel_requirement_id;
    IF NOT FOUND OR req.recipe_version_id<>ctx.recipe_version_id THEN
        RAISE EXCEPTION 'Personeelsvereiste hoort niet bij de receptversie van deze batch' USING ERRCODE='23514';
    END IF;
    IF NEW.user_id IS NOT NULL AND NOT planning_qualified(NEW.user_id,req.qualification_code,j.planned_start) THEN
        RAISE EXCEPTION 'Persoon heeft op het geplande begin geen geldige vereiste kwalificatie' USING ERRCODE='23514';
    END IF;
    SELECT count(*) INTO active FROM job_order_personnel_plan
     WHERE job_order_id=NEW.job_order_id AND recipe_personnel_requirement_id=req.id AND removed_at IS NULL;
    IF active>=req.required_count THEN
        RAISE EXCEPTION 'Vereist aantal personen is al gepland' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER job_order_personnel_plan_guard BEFORE INSERT OR UPDATE OR DELETE ON job_order_personnel_plan
    FOR EACH ROW EXECUTE FUNCTION job_order_personnel_plan_guard();

CREATE TRIGGER job_order_equipment_plan_audit AFTER INSERT OR UPDATE ON job_order_equipment_plan FOR EACH ROW EXECUTE FUNCTION log_config();
CREATE TRIGGER job_order_personnel_plan_audit AFTER INSERT OR UPDATE ON job_order_personnel_plan FOR EACH ROW EXECUTE FUNCTION log_config();

-- Een planwijziging is een wijziging van de job order (teller), zodat vrijgavebewijs
-- (job_change_no) de exacte bezetting aanwijst.
CREATE FUNCTION planning_job_touch(p_job uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    j:=planning_job_lock(p_job,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    RETURN n;
END $$;

CREATE FUNCTION planning_job_assign_equipment(p_job uuid,p_expected integer,p_requirement uuid,p_equipment uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
    n:=planning_job_touch(p_job,p_expected);
    INSERT INTO job_order_equipment_plan(job_order_id,recipe_equipment_requirement_id,equipment_id,created_by)
    VALUES (p_job,p_requirement,p_equipment,execution_transaction_actor()) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'change_no',n);
END $$;

CREATE FUNCTION planning_job_unassign_equipment(p_plan uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE job uuid; n integer;
BEGIN
    SELECT job_order_id INTO job FROM job_order_equipment_plan WHERE id=p_plan;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middelplanning' USING ERRCODE='23503'; END IF;
    n:=planning_job_touch(job,p_expected);
    UPDATE job_order_equipment_plan SET removed_at=clock_timestamp(),removed_by=execution_transaction_actor() WHERE id=p_plan;
    RETURN n;
END $$;

CREATE FUNCTION planning_job_assign_personnel(p_job uuid,p_expected integer,p_requirement uuid,p_user uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
    n:=planning_job_touch(p_job,p_expected);
    INSERT INTO job_order_personnel_plan(job_order_id,recipe_personnel_requirement_id,user_id,created_by)
    VALUES (p_job,p_requirement,p_user,execution_transaction_actor()) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'change_no',n);
END $$;

CREATE FUNCTION planning_job_unassign_personnel(p_plan uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE job uuid; n integer;
BEGIN
    SELECT job_order_id INTO job FROM job_order_personnel_plan WHERE id=p_plan;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende personeelsplanning' USING ERRCODE='23503'; END IF;
    n:=planning_job_touch(job,p_expected);
    UPDATE job_order_personnel_plan SET removed_at=clock_timestamp(),removed_by=execution_transaction_actor() WHERE id=p_plan;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------
-- Middelen- en personeelstoets per job order. p_dispatch=false geeft planningswaarschuwingen
-- (inclusief overlap met nog niet vrijgegeven werk); true geeft vrijgaveblokkades.
-- Onbekende capaciteit blijft onbekend en is nooit 'voldoende'.
-- ---------------------------------------------------------------------
CREATE FUNCTION planning_resource_findings(p_job uuid,p_dispatch boolean) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ctx record; f text[]:='{}'; r record; s jsonb; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN '{}'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    at:=greatest(j.planned_start,clock_timestamp());
    IF EXISTS (SELECT 1 FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'equipment_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'personnel_missing');
    END IF;
    FOR r IN SELECT p.equipment_id,q.equipment_class_id,q.minimum_capacity,q.capacity_unit_id,q.capacity_property_definition_id
               FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
              WHERE p.job_order_id=j.id AND p.removed_at IS NULL LOOP
        IF (SELECT status FROM equipment_status_history WHERE equipment_id=r.equipment_id ORDER BY revision DESC LIMIT 1)='blocked'
           AND NOT 'equipment_blocked'=ANY(f) THEN
            f:=array_append(f,'equipment_blocked');
        END IF;
        IF r.minimum_capacity IS NOT NULL THEN
            IF r.capacity_property_definition_id IS NULL THEN
                s:=jsonb_build_object('status','unknown');
            ELSE
                s:=equipment_suitability(r.equipment_id,r.equipment_class_id,r.capacity_property_definition_id,
                    r.capacity_unit_id,'minimum',r.minimum_capacity,true);
            END IF;
            IF s->>'status'='unsuitable' AND NOT 'capacity_insufficient'=ANY(f) THEN f:=array_append(f,'capacity_insufficient');
            ELSIF s->>'status'='unknown' AND NOT 'capacity_unknown'=ANY(f) THEN f:=array_append(f,'capacity_unknown');
            END IF;
        END IF;
        -- Overlap: bij planning met al het open werk; bij vrijgave alleen met vrijgegeven of lopend werk.
        IF EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status IN ('dispatched','in_execution')) AND NOT 'equipment_conflict'=ANY(f) THEN
            f:=array_append(f,'equipment_conflict');
        ELSIF NOT p_dispatch AND EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status='planned') AND NOT 'equipment_overlap'=ANY(f) THEN
            f:=array_append(f,'equipment_overlap');
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL
                  AND NOT planning_qualified(p.user_id,q.qualification_code,at)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    RETURN f;
END $$;

-- Planningswaarschuwingen voor bevoegde lezers; geen besluit, geen wijziging.
CREATE FUNCTION planning_job_warnings(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT x.* INTO w FROM job_order j JOIN work_request x ON x.id=j.work_request_id WHERE j.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    PERFORM planning_actor('planning.read',w.hierarchy_id,product);
    RETURN jsonb_build_object('job_order_id',p_job,'warnings',to_jsonb(planning_resource_findings(p_job,false)));
END $$;

-- Vrijgaveblokkades uitbreiden met middelen en personeel (0165 blijft verder ongewijzigd).
CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        b:=array_append(b,'no_permission');
    END IF;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    RETURN b||planning_resource_findings(p_job,true);
END $$;

REVOKE ALL ON job_order_equipment_plan, job_order_personnel_plan FROM PUBLIC;
REVOKE ALL ON FUNCTION planning_qualified(uuid,text,timestamptz), planning_equipment_in_area(uuid,uuid),
    job_order_equipment_plan_guard(), job_order_personnel_plan_guard(), planning_job_touch(uuid,integer),
    planning_job_assign_equipment(uuid,integer,uuid,uuid), planning_job_unassign_equipment(uuid,integer),
    planning_job_assign_personnel(uuid,integer,uuid,uuid), planning_job_unassign_personnel(uuid,integer),
    planning_resource_findings(uuid,boolean), planning_job_warnings(uuid) FROM PUBLIC;

-- Migratie 0167: beveiligde leesprojecties planning en werkvrijgave (#117.4, #119).
-- Alleen lezen, actuele scope per order/work request. Job responses zijn een projectie op
-- bestaande feiten (job-statushistorie en batch), geen tweede bron van uitvoeringsgegevens.

CREATE FUNCTION planning_can_read(p_actor uuid,p_hierarchy uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(authorization_permits(p_actor,'planning.read',
        CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL),false)
$$;

CREATE FUNCTION planning_job_json(p_job uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
     WHERE j.id=p_job
$$;

-- Overzicht: open orders (en desgewenst afgesloten), met work requests en job orders binnen scope.
-- Geplande job orders zijn zichtbaar zonder batchnummer.
CREATE FUNCTION planning_overview(p_include_closed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT coalesce(jsonb_agg(x.data ORDER BY x.due_at,x.code),'[]') INTO result FROM (
        SELECT o.due_at,o.code,jsonb_build_object('id',o.id,'code',o.code,'product_id',o.product_id,'product_code',p.code,
            'requested_quantity',o.requested_quantity::text,'measurement_unit_id',o.measurement_unit_id,'unit',u.symbol,
            'due_at',o.due_at,'priority',o.priority,'external_reference',o.external_reference,'description',o.description,
            'status',o.status,'change_no',o.change_no,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,o.product_id,NULL),false),
            'requests',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'hierarchy_id',w.hierarchy_id,
                    'hierarchy_code',h.code,'norm_recipe_release_id',w.norm_recipe_release_id,'nominal_batch_count',w.nominal_batch_count,
                    'deviation_reason',w.deviation_reason,'description',w.description,'status',w.status,'change_no',w.change_no,
                    'jobs',coalesce((SELECT jsonb_agg(planning_job_json(j.id) ORDER BY j.sequence,j.code) FROM job_order j WHERE j.work_request_id=w.id),'[]'))
                    ORDER BY w.code)
                FROM work_request w JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
               WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)),'[]')) AS data
          FROM production_order o JOIN product p ON p.id=o.product_id JOIN measurement_unit u ON u.id=o.measurement_unit_id
         WHERE (p_include_closed OR o.status IN ('draft','released'))
           AND (planning_can_read(actor,NULL,o.product_id) OR EXISTS (SELECT 1 FROM work_request w
                 WHERE w.production_order_id=o.id AND planning_can_read(actor,w.hierarchy_id,o.product_id)))
    ) x;
    RETURN jsonb_build_object('orders',result);
END $$;

CREATE FUNCTION planning_schedule_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'hierarchy_id',s.hierarchy_id,'hierarchy_code',h.code,
            'period_from',s.period_from,'period_until',s.period_until,'revision',s.revision,'supersedes_id',s.supersedes_id,
            'description',s.description,'status',s.status,'change_no',s.change_no) ORDER BY h.code,s.period_from,s.revision)
        FROM work_schedule s JOIN equipment_hierarchy h ON h.id=s.hierarchy_id
       WHERE planning_can_read(actor,s.hierarchy_id,NULL)),'[]');
END $$;

-- Keuzelijsten voor planning: vrijgegeven receptrevisies van een product en planbare gebieden.
CREATE FUNCTION planning_references(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF NOT planning_can_read(actor,NULL,p_product) AND NOT EXISTS (SELECT 1 FROM resource_area_scope sc
         WHERE planning_can_read(actor,sc.hierarchy_id,p_product)) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor dit product' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object(
        'releases',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'recipe_code',m.code,'revision',v.revision,
                'effective_from',r.effective_from,'withdrawn',EXISTS(SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=r.id),
                'nominal_batch_count',l.nominal_batch_count,'reference_quantity',f.reference_quantity::text,
                'measurement_unit_id',f.reference_unit_id,'unit',u.symbol) ORDER BY m.code,v.revision)
            FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
            LEFT JOIN recipe_lot_rule l ON l.recipe_version_id=v.id LEFT JOIN recipe_formula f ON f.recipe_version_id=v.id
            LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id
           WHERE m.product_id=p_product),'[]'),
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name,'level',h.level) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level IN ('area','cell') AND planning_can_read(actor,h.id,p_product)),'[]'));
END $$;

-- Detail van één batch: vereisten, bezetting, kandidaten, waarschuwingen, vrijgavehistorie
-- en responses (projectie op batch en statushistorie).
CREATE FUNCTION planning_job_detail(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; ctx record;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    RETURN jsonb_build_object('job',planning_job_json(p_job),
        'warnings',to_jsonb(planning_resource_findings(p_job,false)),
        'equipment_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'description',q.description,
                'equipment_class_id',q.equipment_class_id,'required_count',q.required_count,'minimum_capacity',q.minimum_capacity::text,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'equipment_id',p.equipment_id,'equipment_code',e.code))
                    FROM job_order_equipment_plan p JOIN equipment e ON e.id=p.equipment_id
                   WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                   WHERE planning_equipment_in_area(e.id,w.hierarchy_id)),'[]')) ORDER BY q.code)
            FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id),'[]'),
        'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'qualification_code',q.qualification_code,
                'qualification_description',q.qualification_description,'required_count',q.required_count,
                'planned',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'user_id',p.user_id,'user_name',g.gebruikersnaam))
                    FROM job_order_personnel_plan p LEFT JOIN gebruiker g ON g.id=p.user_id
                   WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL),'[]'),
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.gebruikersnaam) ORDER BY g.gebruikersnaam)
                    FROM gebruiker g WHERE planning_qualified(g.id,q.qualification_code,j.planned_start)),'[]')) ORDER BY q.code)
            FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id),'[]'),
        'history',coalesce((SELECT jsonb_agg(jsonb_build_object('change_no',h.change_no,'from_status',h.from_status,'to_status',h.to_status,
                'changed_at',h.changed_at,'changed_by',h.changed_by,'changed_by_name',g.gebruikersnaam,'reason',h.reason) ORDER BY h.change_no)
            FROM job_order_status_history h JOIN gebruiker g ON g.id=h.changed_by WHERE h.job_order_id=j.id),'[]'),
        'dispatches',coalesce((SELECT jsonb_agg(jsonb_build_object('dispatch_no',d.dispatch_no,'request_id',d.request_id,'released_at',d.released_at,
                'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until,
                'revoked_at',x.revoked_at,'revoked_by_name',gx.gebruikersnaam,'revoke_reason',x.reason) ORDER BY d.dispatch_no)
            FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
            LEFT JOIN job_dispatch_revocation x ON x.dispatch_id=d.id LEFT JOIN gebruiker gx ON gx.id=x.revoked_by
           WHERE d.job_order_id=j.id),'[]'),
        'responses',CASE WHEN j.batch_id IS NULL THEN '[]'::jsonb ELSE (SELECT jsonb_build_array(jsonb_build_object(
                'batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'started_at',b.gestart_op,'lot_id',b.lot_id))
            FROM batch b WHERE b.id=j.batch_id) END);
END $$;

-- Correctie op 0164: ook een wijziging zonder inhoudelijk verschil op vrijgegeven werk weigeren,
-- zodat de teller van vrijgegeven werk alleen door werkvrijgave en uitvoering verandert.
CREATE OR REPLACE FUNCTION planning_job_update(p_id uuid,p_expected integer,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; result_no integer;
BEGIN
    j:=planning_job_lock(p_id,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking van de vrijgave' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET recipe_release_id=p_release,planned_quantity=p_quantity,measurement_unit_id=p_unit,
        planned_start=p_start,planned_end=p_end,sequence=p_sequence,change_no=j.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION planning_can_read(uuid,uuid,uuid), planning_job_json(uuid), planning_overview(boolean),
    planning_schedule_list(), planning_references(uuid), planning_job_detail(uuid) FROM PUBLIC;

-- Migratie 0168: menusignaal en productkeuze werkplanning (#117.5).
-- Geen machtiging: iedere handeling toetst opnieuw de concrete scope.

-- Ook een gebiedsgebonden planner of supervisor ziet het onderdeel (de UI-projectie kent alleen
-- globale en productrechten). Zelfde opzet als resource_status_access (0153).
CREATE FUNCTION planning_access() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN EXISTS (SELECT 1 FROM product p WHERE p.actief AND planning_can_read(actor,NULL,p.id))
        OR EXISTS (SELECT 1 FROM resource_area_scope s CROSS JOIN product p WHERE p.actief AND planning_can_read(actor,s.hierarchy_id,p.id));
END $$;

CREATE FUNCTION planning_products() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'code',p.code,'name',p.naam,
            'can_manage',coalesce(authorization_permits(actor,'planning.order.manage',NULL,p.id,NULL),false)) ORDER BY p.code)
        FROM product p WHERE p.actief AND (planning_can_read(actor,NULL,p.id)
            OR EXISTS (SELECT 1 FROM resource_area_scope s WHERE planning_can_read(actor,s.hierarchy_id,p.id)))),'[]');
END $$;

REVOKE ALL ON FUNCTION planning_access(), planning_products() FROM PUBLIC;

-- Migratie 0169: invoerscherm toont alleen geldig vrijgegeven werk als startbaar (#119, D120, D122).

-- Alleen ja/nee per batch; geen inzage in vrijgavegegevens. Batches zonder job order blijven
-- zoals ze waren (bestaande dagplanning en tijdelijke operatorroute tot #120).
CREATE FUNCTION work_release_startable(p_batch uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id=p_batch;
    IF NOT FOUND THEN RETURN true; END IF;
    IF j.status<>'dispatched' THEN RETURN false; END IF;
    d:=job_order_active_dispatch(j.id);
    RETURN d.id IS NOT NULL AND (d.valid_until IS NULL OR d.valid_until>now())
       AND NOT EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id AND w.withdrawn_at<=now());
END $$;
REVOKE ALL ON FUNCTION work_release_startable(uuid) FROM PUBLIC;

-- Ongewijzigde werkvoorraad (0022 e.v.) met één extra voorwaarde voor geplande batches.
CREATE OR REPLACE FUNCTION werkvoorraad(p_stapcode text)
RETURNS TABLE (soort text, nummer text, sinds timestamptz) LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_stap    processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RETURN; END IF;

    -- De vorige stap hangt af van de route van het product (D55).
    IF v_stap.is_lot_stap THEN
        -- Batches die alle batchstappen van hun route afrondden en in productie zijn.
        RETURN QUERY
        SELECT 'batch', b.batchnummer,
               (SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id)
          FROM batch b
         WHERE b.status = 'in_productie' AND batch_klaar_voor_lot(b.id)
         ORDER BY 3;
    ELSIF v_stap.niveau = 'batch' THEN
        -- Volgende stap volgens de route (met herbewerkingen meegerekend, sinds 0021), plus de batches
        -- met een herbewerking naar deze stap die nog niet gestart is.
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'batch'::text AS soort, b.batchnummer AS nummer,
                   coalesce((SELECT max(r.afgerond_op) FROM stapregistratie r
                              WHERE r.batch_id = b.id AND r.processtap_id = v.vorige),
                            CASE WHEN b.status = 'gepland' THEN greatest(b.aangemaakt_op, b.geplande_dag::timestamptz) ELSE b.aangemaakt_op END) AS sinds
              FROM batch b
              CROSS JOIN LATERAL (SELECT route_vorige(b.product_id, v_stap.id) AS vorige) v
             WHERE b.status IN ('in_productie', 'gepland')
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND b.geplande_dag <= current_date))
               -- 0169 (D120/D122): een batch onder werkvrijgave staat pas klaar als hij geldig is vrijgegeven.
               AND (b.status <> 'gepland' OR work_release_startable(b.id))
               AND in_route(b.product_id, v_stap.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = b.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id
                                WHERE r.batch_id = b.id AND k.status = 'open')   -- wacht op Kwaliteit (sinds 0022)
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.processtap_id = v_stap.id AND r.status = 'open')
               AND NOT batch_stap_gedaan(b.id, v_stap.id)
               AND (v.vorige IS NULL OR batch_stap_gedaan(b.id, v.vorige))
            UNION ALL
            SELECT 'batch', b.batchnummer, h.aangemaakt_op
              FROM herbewerking h JOIN batch b ON b.id = h.batch_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND b.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    ELSE
        -- Lotstap na de lot-stap: vorige stap (laatste poging) afgerond en
        -- deze stap sindsdien nog niet gestart.
        -- Plus lots met een herbewerking naar deze stap die nog niet gestart is (sinds 0021).
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'lot'::text AS soort, l.lotnummer AS nummer, vr.afgerond_op AS sinds
              FROM lot l
              CROSS JOIN LATERAL (SELECT route_vorige(lot_product(l.id), v_stap.id) AS vorige) v
              JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v.vorige
                             ORDER BY r.poging DESC LIMIT 1) vr ON vr.status = 'afgerond'
                     AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = vr.id AND k.status <> 'vrijgegeven')
              LEFT JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v_stap.id
                                  ORDER BY r.poging DESC LIMIT 1) dr ON true
             WHERE l.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND (dr.id IS NULL OR dr.gestart_op < vr.afgerond_op)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    END IF;
END $$;

-- CREATE OR REPLACE wist de functie-instellingen: veilig zoekpad van 0075 opnieuw vastzetten.
ALTER FUNCTION werkvoorraad(text) SET search_path=pg_catalog,fabriek,public,pg_temp;

-- Migratie 0170: auditcorrectie werkvrijgave (#119, integrale audit fase 5).
-- Voor een batch buiten de eigen vrijgavebevoegdheid alleen 'no_permission', geen code of status.

CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid,p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    -- 0170: buiten de eigen bevoegdheid geen verdere planningsinformatie prijsgeven.
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    RETURN b||planning_resource_findings(p_job,true);
END $$;

CREATE OR REPLACE FUNCTION work_release_preview(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; result jsonb:='[]'; jid uuid; b text[];
BEGIN
    actor:=execution_transaction_actor();
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j ON j.id=x JOIN work_request w ON w.id=j.work_request_id
                     JOIN production_order o ON o.id=w.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        result:=result||jsonb_build_object('job_order_id',jid,
            'code',CASE WHEN b=ARRAY['no_permission'] THEN NULL ELSE (SELECT code FROM job_order WHERE id=jid) END,
            'releasable',cardinality(b)=0,'blockers',to_jsonb(b));
    END LOOP;
    RETURN jsonb_build_object('items',result);
END $$;

-- Migratie 0171: officiële batchnummeruitgifte onafhankelijk van vrij ingevoerde nummers (R-F5-01, D123).
-- Tot nu telde de werkvrijgave door vanaf het hoogste bestaande nummer van het jaar. Een via de tijdelijke
-- operatorroute ingetypt hoog nummer (bijvoorbeeld B-JJJJ-9999) blokkeerde daardoor alle werkvrijgaven.
-- Nu: volgende nummer na het hoogste officieel uitgegeven nummer (batches met een job order, ook geannuleerde),
-- en ieder nummer dat al bestaat wordt overgeslagen. Notatie, lock en transactie ongewijzigd; jaar in fabriekstijd.
CREATE OR REPLACE FUNCTION work_release_next_batchnumber() RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE jaar text; volgend integer; kandidaat text;
BEGIN
    jaar:=to_char(clock_timestamp() AT TIME ZONE fabriekstijdzone(),'YYYY');
    -- Zelfde lock als de bestaande batchcreatie: geen nummer kan tussen controle en aanmaak ontstaan.
    PERFORM pg_advisory_xact_lock(hashtext('fabriek.batchnummer'));
    SELECT coalesce(max(substr(b.batchnummer,8)::int),0)+1 INTO volgend
      FROM batch b JOIN job_order j ON j.batch_id=b.id
     WHERE b.batchnummer LIKE 'B-'||jaar||'-%';
    LOOP
        IF volgend>9999 THEN RAISE EXCEPTION 'Batchnummers voor % zijn op', jaar USING ERRCODE='54000'; END IF;
        kandidaat:='B-'||jaar||'-'||lpad(volgend::text,4,'0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer=kandidaat);
        volgend:=volgend+1;
    END LOOP;
    RETURN kandidaat;
END $$;

-- Migratie 0172: koppeling receptrevisie ↔ uitvoering (#120.2, D124/C2).
-- Per MBR-revisie: receptfase ↔ processtap en parameter ↔ invoerveld, op stabiele identiteit.
-- De database legt bij het koppelen een momentopname van de stap- en velddefinitie vast, zodat
-- latere wijzigingen in de oude stappen of velden een vrijgegeven revisie niet stil veranderen.
-- Koppelingen zijn receptinhoud: alleen in concept wijzigbaar, met wijzigingsteller, audit,
-- vergelijking en beoordelingsmomentopname (MOC). Vrijgaveblokkade volgt in een eigen migratie.
CREATE TABLE recipe_step_binding (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    procedural_element_id uuid NOT NULL,
    element_kind text NOT NULL DEFAULT 'phase' CHECK (element_kind = 'phase'),
    processtap_id uuid NOT NULL REFERENCES processtap(id),
    processtap_code text NOT NULL CHECK (btrim(processtap_code) <> ''),
    processtap_naam text NOT NULL,
    UNIQUE (recipe_version_id, procedural_element_id),
    UNIQUE (recipe_version_id, id),
    FOREIGN KEY (recipe_version_id, procedural_element_id, element_kind)
        REFERENCES recipe_procedural_element(recipe_version_id, id, kind)
);
COMMENT ON TABLE recipe_step_binding IS 'Receptfase (ISA-88 phase) uitgevoerd in een bestaande processtap; momentopname van code en naam bij koppeling (D124/C2).';

CREATE TABLE recipe_parameter_binding (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    parameter_id uuid NOT NULL,
    veld_id uuid NOT NULL REFERENCES veld(id),
    veld_processtap_id uuid NOT NULL REFERENCES processtap(id),
    veld_code text NOT NULL CHECK (btrim(veld_code) <> ''),
    veld_naam text NOT NULL,
    veld_soort text NOT NULL,
    veld_eenheid text,
    veld_decimalen smallint,
    UNIQUE (recipe_version_id, parameter_id),
    UNIQUE (recipe_version_id, veld_id),
    FOREIGN KEY (recipe_version_id, parameter_id) REFERENCES recipe_parameter(recipe_version_id, id)
);
COMMENT ON TABLE recipe_parameter_binding IS 'Receptparameter geregistreerd in een bestaand invoerveld; momentopname van de velddefinitie bij koppeling (D124/C2).';

-- Momentopname en consistentie door de database, niet door de aanroeper.
CREATE FUNCTION recipe_execution_binding_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s processtap%ROWTYPE; f veld%ROWTYPE; p recipe_parameter%ROWTYPE; product uuid; bound uuid;
BEGIN
    IF TG_OP='DELETE' THEN
        IF TG_TABLE_NAME='recipe_step_binding' AND EXISTS (
            SELECT 1 FROM recipe_parameter_binding pb JOIN recipe_parameter rp ON rp.id=pb.parameter_id
             WHERE pb.recipe_version_id=OLD.recipe_version_id AND rp.procedural_element_id=OLD.procedural_element_id) THEN
            RAISE EXCEPTION 'Verwijder eerst de parameterkoppelingen van deze receptfase' USING ERRCODE='23503';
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
        IF NOT EXISTS (SELECT 1 FROM product_stap WHERE product_id=product AND processtap_id=s.id) THEN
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

CREATE TRIGGER recipe_step_binding_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_step_binding_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_execution_binding_guard();
CREATE TRIGGER recipe_step_binding_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_step_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER recipe_parameter_binding_00_lifecycle BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_lifecycle_content_guard();
CREATE TRIGGER recipe_parameter_binding_guard BEFORE INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_execution_binding_guard();
CREATE TRIGGER recipe_parameter_binding_audit AFTER INSERT OR UPDATE OR DELETE ON recipe_parameter_binding
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Persoonlijk conceptbeheer (zelfde slot en wijzigingsteller als overige receptinhoud).
CREATE FUNCTION recipe_execution_bindings_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',ps.plek) ORDER BY ps.plek)
            FROM product_stap ps JOIN processtap s ON s.id=ps.processtap_id WHERE ps.product_id=product AND s.actief),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN product_stap ps ON ps.processtap_id=f.processtap_id AND ps.product_id=product WHERE f.actief),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $$;

CREATE FUNCTION recipe_save_step_binding(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_processtap_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam)
        VALUES(p_version,p_procedural_element_id,p_processtap_id,'-','-') RETURNING id INTO target;
    ELSE
        UPDATE recipe_step_binding SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_step_binding(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    DELETE FROM recipe_step_binding WHERE recipe_version_id=p_version AND id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

CREATE FUNCTION recipe_save_parameter_binding(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_veld_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort)
        SELECT p_version,p_parameter_id,p_veld_id,f.processtap_id,'-','-','-' FROM veld f WHERE f.id=p_veld_id
        RETURNING id INTO target;
        IF target IS NULL THEN RAISE EXCEPTION 'Invoerveld bestaat niet of is niet actief' USING ERRCODE='23514'; END IF;
    ELSE
        UPDATE recipe_parameter_binding SET parameter_id=p_parameter_id,veld_id=p_veld_id
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

CREATE FUNCTION recipe_delete_parameter_binding(p_version uuid,p_expected integer,p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    DELETE FROM recipe_parameter_binding WHERE recipe_version_id=p_version AND id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_execution_binding_guard(),recipe_execution_bindings_list(uuid),
    recipe_save_step_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_step_binding(uuid,integer,uuid),
    recipe_save_parameter_binding(uuid,integer,uuid,uuid,uuid),recipe_delete_parameter_binding(uuid,integer,uuid) FROM PUBLIC;

-- Koppelingen in de MOC-vergelijking en de beoordelingsmomentopname. Revisies zonder koppeling
-- houden exact dezelfde momentopname als vóór 0172 (geen stille wijziging van lopende beoordelingen).
CREATE OR REPLACE FUNCTION fabriek.recipe_comparison_rows(p_version uuid)
 RETURNS TABLE(area text, entity text, item_key text, content jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'header'::text,'master_recipe_version'::text,'header'::text,jsonb_build_object('name',v.name,'description',v.description)
 FROM master_recipe_version v WHERE v.id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_procedural_element'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parent_id']) || jsonb_build_object('parent_code',(SELECT code FROM recipe_procedural_element WHERE id=x.parent_id)) FROM recipe_procedural_element x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'procedure'::text,'recipe_dependency'::text,(jsonb_build_array((SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id))::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','predecessor_id','successor_id']) || jsonb_build_object('predecessor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.predecessor_id),'successor_code',(SELECT code FROM recipe_procedural_element WHERE id=x.successor_id)) FROM recipe_dependency x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_parameter x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'parameters'::text,'recipe_parameter_limit'::text,(jsonb_build_array((SELECT code FROM recipe_parameter WHERE id=x.parameter_id),x.category)::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_parameter_limit x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'formula'::text,'recipe_formula'::text,('reference')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_formula x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'materials'::text,'recipe_material_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','formula_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_material_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment'::text,'recipe_equipment_requirement'::text,(x.code)::text,((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'personnel'::text,'recipe_personnel_requirement'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'instructions'::text,'recipe_instruction'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_instruction x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'quality'::text,'recipe_specification_link'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_limit_id']) || jsonb_build_object('parameter_limit',(SELECT jsonb_build_array(p.code,l.category) FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id)) FROM recipe_specification_link x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_lot_rule'::text,('norm')::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_lot_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'lot'::text,'recipe_compatibility_rule'::text,(x.other_recipe_version_id::text)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_rule'::text,(x.code)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id']) FROM recipe_scaling_rule x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_input'::text,(jsonb_build_array((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),x.code)::text)::text,((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END)-ARRAY['id','recipe_version_id','rule_id','parameter_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id),'parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id)) FROM recipe_scaling_input x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_binding'::text,(CASE WHEN x.parameter_limit_id IS NOT NULL THEN jsonb_build_array('parameter',(SELECT p.code FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id WHERE l.id=x.parameter_limit_id),(SELECT category FROM recipe_parameter_limit WHERE id=x.parameter_limit_id))::text ELSE jsonb_build_array('material',(SELECT code FROM recipe_material_requirement WHERE id=x.material_requirement_id))::text END)::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','parameter_limit_id','material_requirement_id']) || jsonb_build_object('rule_code',(SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id)) FROM recipe_scaling_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'scaling'::text,'recipe_scaling_expression'::text,((SELECT code FROM recipe_scaling_rule WHERE id=x.rule_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','rule_id','tokens']) || jsonb_build_object('tokens',(SELECT jsonb_agg(CASE WHEN t.value->>'op'='input' THEN jsonb_build_object('op','input','code',(SELECT i.code FROM recipe_scaling_input i WHERE i.id=(t.value->>'id')::uuid AND i.rule_id=x.rule_id)) ELSE t.value END ORDER BY t.ordinality) FROM jsonb_array_elements(x.tokens) WITH ORDINALITY t(value,ordinality))) FROM recipe_scaling_expression x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'execution'::text,'recipe_step_binding'::text,((SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','procedural_element_id','processtap_id']) || jsonb_build_object('element_code',(SELECT code FROM recipe_procedural_element WHERE id=x.procedural_element_id)) FROM recipe_step_binding x WHERE x.recipe_version_id=p_version
 UNION ALL
 SELECT 'execution'::text,'recipe_parameter_binding'::text,((SELECT code FROM recipe_parameter WHERE id=x.parameter_id))::text,(to_jsonb(x)-ARRAY['id','recipe_version_id','parameter_id','veld_id','veld_processtap_id']) || jsonb_build_object('parameter_code',(SELECT code FROM recipe_parameter WHERE id=x.parameter_id),'processtap_code',(SELECT code FROM processtap WHERE id=x.veld_processtap_id)) FROM recipe_parameter_binding x WHERE x.recipe_version_id=p_version
$function$;

CREATE OR REPLACE FUNCTION fabriek.recipe_review_snapshot(p_version uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT jsonb_build_object('header',to_jsonb(v)-'lifecycle_status',
 'recipe_procedural_element',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_procedural_element x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_dependency',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_dependency x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_limit',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_limit x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_formula',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_formula x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_material_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_material_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_equipment_requirement',COALESCE((SELECT jsonb_agg((CASE WHEN x.capacity_property_definition_id IS NULL THEN (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END)-'capacity_property_definition_id' ELSE (CASE WHEN x.equipment_class_id IS NULL THEN to_jsonb(x)-'equipment_class_id' ELSE to_jsonb(x) END) END) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_personnel_requirement',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_instruction',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_specification_link',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_lot_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_compatibility_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_rule',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_input',COALESCE((SELECT jsonb_agg((CASE WHEN x.equipment_property_definition_id IS NULL THEN to_jsonb(x)-'equipment_property_definition_id' ELSE to_jsonb(x) END) ORDER BY x.id) FROM recipe_scaling_input x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_scaling_expression',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_scaling_expression x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_request',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_request x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_change_impact',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_change_impact x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) || (CASE WHEN EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=v.id) OR EXISTS (SELECT 1 FROM recipe_parameter_binding WHERE recipe_version_id=v.id)
   THEN jsonb_build_object(
 'recipe_step_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_step_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
 'recipe_parameter_binding',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_parameter_binding x WHERE x.recipe_version_id=v.id),'[]'::jsonb))
   ELSE '{}'::jsonb END) FROM master_recipe_version v WHERE v.id=p_version
$function$;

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

CREATE OR REPLACE FUNCTION recipe_execution_bindings_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',r.plek) ORDER BY r.plek)
            FROM route(product) r JOIN processtap s ON s.id=r.processtap_id),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN route(product) r ON r.processtap_id=f.processtap_id WHERE f.actief),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $$;

-- Migratie 0174: vrijgaveblokkade koppeling recept ↔ uitvoering (#120.2, D124/C2).
-- Receptvrijgave alleen als iedere verplichte receptfase aan een processtap en iedere verplichte
-- parameter aan een invoerveld is gekoppeld, en de vastgelegde stap- en velddefinities nog exact
-- kloppen met route en velden. Niet-numerieke verplichte parameters zijn (nog) niet registreerbaar
-- en blokkeren daardoor. Geen automatische of op naam gebaseerde koppeling.
CREATE OR REPLACE FUNCTION fabriek.recipe_release_blockers(p_version uuid)
 RETURNS TABLE(code text, record_id uuid, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Complexe schaalregel nog niet aantoonbaar uitvoerbaar; geen fixed/linear fallback'
 FROM recipe_scaling_rule r WHERE r.recipe_version_id=p_version
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Middelklasse vereist een expliciete cataloguskoppeling'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.equipment_class_id IS NULL
 UNION ALL
 SELECT 'equipment_capacity_unverified',e.id,'Capaciteit vereist een expliciete eigenschapsdefinitie met dezelfde cataloguseenheid'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.minimum_capacity IS NOT NULL AND e.capacity_property_definition_id IS NULL
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
 UNION ALL
 SELECT 'unbound_required_phase',e.id,'Verplichte receptfase '||e.code||' is niet gekoppeld aan een processtap'
 FROM recipe_procedural_element e WHERE e.recipe_version_id=p_version AND e.kind='phase' AND e.required
 AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=e.id)
 UNION ALL
 SELECT 'unbound_required_parameter',p.id,'Verplichte parameter '||p.code||' is niet gekoppeld aan een invoerveld'||CASE WHEN p.data_type NOT IN ('decimal','integer') THEN ' (datatype '||p.data_type||' niet ondersteund)' ELSE '' END
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.required
 AND NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b WHERE b.recipe_version_id=p_version AND b.parameter_id=p.id)
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND (s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam)
 UNION ALL
 SELECT 'binding_field_changed',b.id,'Invoerveld '||b.veld_code||' is gewijzigd of niet actief sinds het koppelen; koppel opnieuw'
 FROM recipe_parameter_binding b JOIN veld f ON f.id=b.veld_id
 WHERE b.recipe_version_id=p_version AND (NOT f.actief OR (f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen) IS DISTINCT FROM
   (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))
 UNION ALL
 SELECT 'binding_parameter_inconsistent',b.id,'Parameter '||p.code||' past niet meer bij invoerveld '||b.veld_code||' (datatype, eenheid of processtap)'
 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
 LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=b.recipe_version_id AND sb.procedural_element_id=p.procedural_element_id
 WHERE b.recipe_version_id=p_version AND (p.data_type NOT IN ('decimal','integer')
   OR nullif(btrim(coalesce(p.unit,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(b.veld_eenheid,'')),'')
   OR (p.procedural_element_id IS NOT NULL AND sb.processtap_id IS DISTINCT FROM b.veld_processtap_id)
   OR (p.procedural_element_id IS NULL AND NOT EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id AND x.processtap_id=b.veld_processtap_id)))
$function$;

-- Migratie 0175: Control Recipe bij werkvrijgave (#120.3, D124/C1 en C3).
-- Bij iedere succesvolle werkvrijgave van een job order ontstaat in dezelfde transactie een
-- onveranderlijke vrijgavebaseline van de batchspecifieke Control Recipe, afgeleid uit exact de
-- vrijgegeven MBR-revisie van de job order. Omrekening uitsluitend vast of lineair:
--   lineair = round(bronwaarde × geplande hoeveelheid / referentiehoeveelheid, 6), halverwege weg van nul
--   (PostgreSQL numeric round), in exact dezelfde eenheid als de referentieformule; bronwaarden,
--   geplande en referentiehoeveelheid worden vastgelegd zodat iedere uitkomst reproduceerbaar is.
-- Niet-ondersteunde rekenregels, ontbrekende referentie of inconsistente koppeling blokkeren de
-- werkvrijgave; geen terugval naar lineair. Nooit herberekenen: hervrijgave levert een nieuwe revisie.
-- Startbaseline (C1) en gecontroleerde wijzigingen (C7) volgen in #120.4/#120.6.
CREATE TABLE control_recipe (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (code ~ '^CR-B-[0-9]{4}-[0-9]{4}$'),
    job_order_id uuid NOT NULL UNIQUE REFERENCES job_order(id),
    batch_id uuid NOT NULL UNIQUE REFERENCES batch(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe IS 'Batchspecifieke Control Recipe (ISA-88), één per job order en batch (D124/C1).';

CREATE TABLE control_recipe_revision (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    control_recipe_id uuid NOT NULL REFERENCES control_recipe(id),
    revision integer NOT NULL CHECK (revision > 0),
    baseline text NOT NULL CHECK (baseline IN ('release','start','change')),
    job_dispatch_id uuid UNIQUE REFERENCES job_dispatch(id),
    recipe_release_id uuid NOT NULL REFERENCES recipe_release(id),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    planned_quantity numeric NOT NULL CHECK (planned_quantity > 0 AND planned_quantity < 'Infinity'),
    measurement_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    reference_quantity numeric NOT NULL CHECK (reference_quantity > 0 AND reference_quantity < 'Infinity'),
    reference_unit_id uuid NOT NULL REFERENCES measurement_unit(id),
    rounding text NOT NULL DEFAULT 'linear_round_half_away_from_zero_6' CHECK (rounding = 'linear_round_half_away_from_zero_6'),
    instructions jsonb NOT NULL DEFAULT '[]'::jsonb,
    equipment jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_by uuid NOT NULL REFERENCES gebruiker(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (control_recipe_id, revision),
    CHECK (baseline <> 'release' OR job_dispatch_id IS NOT NULL),
    CHECK (measurement_unit_id = reference_unit_id)
);
COMMENT ON TABLE control_recipe_revision IS 'Onveranderlijke stand van een Control Recipe: vrijgave-, start- of wijzigingsbaseline (D124/C1).';

CREATE TABLE control_recipe_step (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    procedural_element_id uuid NOT NULL REFERENCES recipe_procedural_element(id),
    element_code text NOT NULL,
    element_name text NOT NULL,
    required boolean NOT NULL,
    processtap_id uuid REFERENCES processtap(id),
    processtap_code text,
    processtap_naam text,
    UNIQUE (revision_id, procedural_element_id),
    CHECK ((processtap_id IS NULL) = (processtap_code IS NULL))
);

CREATE TABLE control_recipe_parameter (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_parameter_id uuid NOT NULL REFERENCES recipe_parameter(id),
    code text NOT NULL,
    name text NOT NULL,
    data_type text NOT NULL,
    unit text,
    measurement_unit_id uuid REFERENCES measurement_unit(id),
    required boolean NOT NULL,
    critical boolean NOT NULL,
    element_code text,
    veld_id uuid REFERENCES veld(id),
    veld_code text,
    veld_processtap_id uuid REFERENCES processtap(id),
    UNIQUE (revision_id, recipe_parameter_id)
);

CREATE TABLE control_recipe_parameter_limit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    parameter_id uuid NOT NULL REFERENCES control_recipe_parameter(id),
    recipe_parameter_limit_id uuid NOT NULL REFERENCES recipe_parameter_limit(id),
    category text NOT NULL CHECK (category IN ('target','operating_tolerance','process_limit','specification_limit','statistical_control_limit')),
    scaling text NOT NULL CHECK (scaling IN ('fixed','linear')),
    source_target numeric, source_lower numeric, source_upper numeric,
    target_value numeric, lower_value numeric, upper_value numeric,
    UNIQUE (parameter_id, category),
    CHECK ((target_value IS NULL) = (source_target IS NULL) AND (lower_value IS NULL) = (source_lower IS NULL) AND (upper_value IS NULL) = (source_upper IS NULL)),
    CHECK (lower_value IS NULL OR upper_value IS NULL OR lower_value <= upper_value)
);
COMMENT ON TABLE control_recipe_parameter_limit IS 'Toegepaste voorwaarde per categorie (doel, bedieningstolerantie, procesgrens, specificatie, statistische regelgrens); bron- en resultaatwaarde apart. Technische veiligheidsgrenzen vallen buiten het MES.';

CREATE TABLE control_recipe_material (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_material_requirement_id uuid NOT NULL REFERENCES recipe_material_requirement(id),
    code text NOT NULL,
    material_version_id uuid NOT NULL REFERENCES material_definition_version(id),
    direction text NOT NULL,
    scaling text NOT NULL CHECK (scaling IN ('fixed','linear')),
    source_quantity numeric NOT NULL,
    quantity numeric NOT NULL CHECK (quantity > 0),
    unit text NOT NULL,
    measurement_unit_id uuid REFERENCES measurement_unit(id),
    element_code text,
    UNIQUE (revision_id, recipe_material_requirement_id)
);
COMMENT ON TABLE control_recipe_material IS 'Geplande materiaalhoeveelheid zoals toegepast; werkelijk gebruik blijft een afzonderlijke registratie (D124/C7).';

CREATE TABLE control_recipe_personnel_requirement (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_personnel_requirement_id uuid NOT NULL REFERENCES recipe_personnel_requirement(id),
    element_code text,
    qualification_code text NOT NULL,
    qualification_description text NOT NULL,
    required_count integer NOT NULL CHECK (required_count > 0),
    planned_user_ids uuid[] NOT NULL DEFAULT '{}',
    UNIQUE (revision_id, recipe_personnel_requirement_id)
);
COMMENT ON TABLE control_recipe_personnel_requirement IS 'Kwalificatie-eis en geplande personen zoals bij vrijgave; toetsing bij start volgt in #120.4 (D124/C6).';

CREATE FUNCTION control_recipe_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Control Recipe-baselines zijn onveranderlijk; een wijziging levert een nieuwe revisie' USING ERRCODE='55000';
END $$;
DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['control_recipe','control_recipe_revision','control_recipe_step','control_recipe_parameter',
                             'control_recipe_parameter_limit','control_recipe_material','control_recipe_personnel_requirement'] LOOP
        EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable()', t||'_immutable', t);
    END LOOP;
END $$;

-- Omrekening: alleen vast of lineair; geen terugval.
CREATE FUNCTION control_recipe_scale(p_value numeric,p_scaling text,p_planned numeric,p_reference numeric) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_value IS NULL THEN RETURN NULL; END IF;
    IF p_scaling='fixed' THEN RETURN p_value; END IF;
    IF p_scaling='linear' THEN
        IF p_planned IS NULL OR p_reference IS NULL OR p_reference<=0 OR p_planned<=0 THEN
            RAISE EXCEPTION 'Lineaire omrekening vereist positieve geplande en referentiehoeveelheid' USING ERRCODE='22023';
        END IF;
        RETURN round(p_value*p_planned/p_reference,6);
    END IF;
    RAISE EXCEPTION 'Rekenregel % wordt in deze fase niet ondersteund', coalesce(p_scaling,'onbekend') USING ERRCODE='0A000';
END $$;

-- Blokkades vóór vrijgave: zelfde controles als de afleiding, zonder iets vast te leggen.
CREATE FUNCTION control_recipe_blockers(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; b text[]:='{}';
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    IF NOT FOUND OR f.reference_quantity IS NULL OR f.reference_quantity<=0 OR f.reference_unit_id IS NULL THEN
        b:=array_append(b,'control_recipe_no_reference');
    ELSIF f.reference_unit_id IS DISTINCT FROM j.measurement_unit_id THEN
        b:=array_append(b,'control_recipe_unit_mismatch');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_scaling_rule WHERE recipe_version_id=ver) THEN
        b:=array_append(b,'control_recipe_unsupported_scaling');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_blockers(ver) x WHERE x.code IN
        ('unbound_required_phase','unbound_required_parameter','binding_step_not_in_route','binding_step_changed','binding_field_changed','binding_parameter_inconsistent')) THEN
        b:=array_append(b,'control_recipe_binding_invalid');
    END IF;
    IF cardinality(b)=0 THEN
        BEGIN
            PERFORM control_recipe_scale(l.target_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.lower_value,l.scaling,j.planned_quantity,f.reference_quantity),
                    control_recipe_scale(l.upper_value,l.scaling,j.planned_quantity,f.reference_quantity)
              FROM recipe_parameter_limit l WHERE l.recipe_version_id=ver;
            IF EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=ver
                        AND control_recipe_scale(m.quantity,m.scaling,j.planned_quantity,f.reference_quantity)<=0) THEN
                b:=array_append(b,'control_recipe_calculation_failed');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            b:=array_append(b,'control_recipe_calculation_failed');
        END;
    END IF;
    RETURN b;
END $$;

-- Afleiding van de vrijgavebaseline (alleen aangeroepen vanuit de werkvrijgave).
CREATE FUNCTION control_recipe_derive(p_job uuid,p_dispatch uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ver uuid; f recipe_formula%ROWTYPE; cr uuid; rev uuid; n integer; b text[];
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO d FROM job_dispatch WHERE id=p_dispatch AND job_order_id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende werkvrijgave voor deze job order' USING ERRCODE='23503'; END IF;
    b:=control_recipe_blockers(p_job);
    IF cardinality(b)>0 THEN
        RAISE EXCEPTION 'Control Recipe kan niet worden afgeleid: %', array_to_string(b,', ') USING ERRCODE='23514';
    END IF;
    SELECT recipe_version_id INTO ver FROM recipe_release WHERE id=d.recipe_release_id;
    SELECT * INTO f FROM recipe_formula WHERE recipe_version_id=ver;
    SELECT id INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr IS NULL THEN
        INSERT INTO control_recipe(code,job_order_id,batch_id)
        SELECT 'CR-'||x.batchnummer,p_job,d.batch_id FROM batch x WHERE x.id=d.batch_id RETURNING id INTO cr;
    END IF;
    SELECT coalesce(max(revision),0)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=cr;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,
        planned_quantity,measurement_unit_id,reference_quantity,reference_unit_id,instructions,equipment,created_by)
    VALUES (cr,n,'release',p_dispatch,d.recipe_release_id,ver,d.planned_quantity,d.measurement_unit_id,f.reference_quantity,f.reference_unit_id,
        coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',e.code,'position',i.position,'text',i.instruction_text,
                  'confirmation_required',i.confirmation_required) ORDER BY e.code,i.position)
                  FROM recipe_instruction i JOIN recipe_procedural_element e ON e.id=i.procedural_element_id WHERE i.recipe_version_id=ver),'[]'::jsonb),
        coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',q.code,'equipment_class_code',q.equipment_class_code,'equipment_id',p.equipment_id,
                  'equipment_code',eq.code) ORDER BY q.code,eq.code)
                  FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
                  JOIN equipment eq ON eq.id=p.equipment_id WHERE p.job_order_id=p_job AND p.removed_at IS NULL),'[]'::jsonb),
        p_actor)
    RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,e.id,e.code,e.name,e.required,sb.processtap_id,sb.processtap_code,sb.processtap_naam
      FROM recipe_procedural_element e LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=ver AND sb.procedural_element_id=e.id
     WHERE e.recipe_version_id=ver AND e.kind='phase';
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,p.id,p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,e.code,pb.veld_id,pb.veld_code,pb.veld_processtap_id
      FROM recipe_parameter p LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
      LEFT JOIN recipe_parameter_binding pb ON pb.recipe_version_id=ver AND pb.parameter_id=p.id
     WHERE p.recipe_version_id=ver;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT cp.id,l.id,l.category,l.scaling,l.target_value,l.lower_value,l.upper_value,
           control_recipe_scale(l.target_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.lower_value,l.scaling,d.planned_quantity,f.reference_quantity),
           control_recipe_scale(l.upper_value,l.scaling,d.planned_quantity,f.reference_quantity)
      FROM recipe_parameter_limit l JOIN control_recipe_parameter cp ON cp.revision_id=rev AND cp.recipe_parameter_id=l.parameter_id
     WHERE l.recipe_version_id=ver;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,m.id,m.code,m.material_version_id,m.direction,m.scaling,m.quantity,
           control_recipe_scale(m.quantity,m.scaling,d.planned_quantity,f.reference_quantity),m.unit,m.measurement_unit_id,e.code
      FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id
     WHERE m.recipe_version_id=ver;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,q.id,e.code,q.qualification_code,q.qualification_description,q.required_count,
           coalesce((SELECT array_agg(pp.user_id ORDER BY pp.user_id) FROM job_order_personnel_plan pp
                      WHERE pp.job_order_id=p_job AND pp.recipe_personnel_requirement_id=q.id AND pp.removed_at IS NULL),'{}')
      FROM recipe_personnel_requirement q LEFT JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE q.recipe_version_id=ver;
    RETURN rev;
END $$;

-- Leesprojectie voor planning (zelfde scope als het batchdetail).
CREATE FUNCTION control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr.id IS NULL THEN RETURN jsonb_build_object('control_recipe',NULL,'revisions','[]'::jsonb); END IF;
    RETURN jsonb_build_object('control_recipe',jsonb_build_object('id',cr.id,'code',cr.code,'batch_id',cr.batch_id),
      'revisions',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',r.id,'revision',r.revision,'baseline',r.baseline,'job_dispatch_id',r.job_dispatch_id,'recipe_version_id',r.recipe_version_id,
          'planned_quantity',r.planned_quantity::text,'reference_quantity',r.reference_quantity::text,'unit',u.symbol,'rounding',r.rounding,
          'created_at',r.created_at,'created_by_name',g.gebruikersnaam,'instructions',r.instructions,'equipment',r.equipment,
          'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam) ORDER BY s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
          'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'data_type',p.data_type,'unit',p.unit,'required',p.required,
                 'critical',p.critical,'element_code',p.element_code,'veld_code',p.veld_code,
                 'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                     'source_target',l.source_target::text,'source_lower',l.source_lower::text,'source_upper',l.source_upper::text,
                     'target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text) ORDER BY l.category)
                   FROM control_recipe_parameter_limit l WHERE l.parameter_id=p.id),'[]'::jsonb)) ORDER BY p.code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id),'[]'::jsonb),
          'materials',coalesce((SELECT jsonb_agg(jsonb_build_object('code',m.code,'direction',m.direction,'scaling',m.scaling,
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION control_recipe_immutable(),control_recipe_scale(numeric,text,numeric,numeric),control_recipe_blockers(uuid),
    control_recipe_derive(uuid,uuid,uuid),control_recipe_read(uuid) FROM PUBLIC;

-- Werkvrijgave: Control Recipe-blokkades vooraf en afleiding bij vrijgave.
CREATE OR REPLACE FUNCTION fabriek.work_release_blockers(p_job uuid, p_actor uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; ctx record; b text[]:='{}'; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    -- 0170: buiten de eigen bevoegdheid geen verdere planningsinformatie prijsgeven.
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    IF j.status<>'planned' THEN b:=array_append(b,'not_planned'); END IF;
    IF o.status<>'released' THEN b:=array_append(b,'order_not_released'); END IF;
    IF w.status<>'planned' THEN b:=array_append(b,'request_not_planned'); END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=j.recipe_release_id) THEN
        b:=array_append(b,'release_withdrawn');
    END IF;
    at:=greatest(j.planned_start,clock_timestamp());
    IF recipe_effective_release(ctx.master_recipe_id,at,clock_timestamp()) IS DISTINCT FROM ctx.recipe_version_id THEN
        b:=array_append(b,'recipe_not_effective');
    END IF;
    IF ctx.unit_id IS DISTINCT FROM j.measurement_unit_id THEN b:=array_append(b,'unit_mismatch'); END IF;
    -- 0175: de Control Recipe moet afleidbaar zijn (geen terugval, D124/C3).
    RETURN b||planning_resource_findings(p_job,true)||control_recipe_blockers(p_job);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_release_confirmed(p_request uuid, p_jobs uuid[], p_expected uuid[], p_rush boolean, p_reason text, p_valid_until timestamp with time zone, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; prev work_release_request%ROWTYPE; jid uuid; b text[]; ok uuid[]:='{}';
    j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; bid uuid; num text; n integer; did uuid; dno integer;
    items jsonb:='[]';
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL OR p_rush IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en spoedkeuze vereist' USING ERRCODE='22023'; END IF;
    IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 100 OR cardinality(p_jobs)<>(SELECT count(DISTINCT x) FROM unnest(p_jobs) x)
       OR p_expected IS NULL OR NOT (p_expected <@ p_jobs) THEN
        RAISE EXCEPTION 'Kies 1 tot 100 verschillende job orders en de verwachte vrij te geven set' USING ERRCODE='22023';
    END IF;
    -- Herhaald verzoek: dezelfde persoon en selectie, opnieuw bevestigd; geen nieuwe uitgifte.
    SELECT * INTO prev FROM work_release_request WHERE id=p_request;
    IF FOUND THEN
        IF prev.requested_by<>actor OR NOT (prev.job_order_ids @> p_jobs AND prev.job_order_ids <@ p_jobs) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander vrijgaveverzoek' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        SELECT jsonb_agg(jsonb_build_object('job_order_id',i.job_order_id,'outcome',i.outcome,'blockers',to_jsonb(i.blockers),
                 'batchnummer',(SELECT batchnummer FROM batch x JOIN job_dispatch d ON d.batch_id=x.id WHERE d.id=i.dispatch_id))
                 ORDER BY i.job_order_id) INTO items
          FROM work_release_request_item i WHERE i.request_id=p_request;
        RETURN jsonb_build_object('status','replayed','items',items);
    END IF;
    IF p_rush AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Spoedvrijgave vereist een reden' USING ERRCODE='23514';
    END IF;
    IF p_valid_until IS NOT NULL AND (NOT isfinite(p_valid_until) OR p_valid_until<=clock_timestamp()) THEN
        RAISE EXCEPTION 'Geldig tot moet in de toekomst liggen' USING ERRCODE='22023';
    END IF;
    -- Vaste lockvolgorde: orders, work requests, job orders (oplopend ID).
    PERFORM 1 FROM production_order WHERE id IN (SELECT w2.production_order_id FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (SELECT work_request_id FROM job_order WHERE id=ANY(p_jobs)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE id=ANY(p_jobs) ORDER BY id FOR UPDATE;
    IF NOT EXISTS (SELECT 1 FROM unnest(p_jobs) x JOIN job_order j2 ON j2.id=x JOIN work_request w2 ON w2.id=j2.work_request_id
                     JOIN production_order o2 ON o2.id=w2.production_order_id
                    WHERE authorization_permits(actor,'dispatch.release',planning_area_code(w2.hierarchy_id),o2.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele werkvrijgavebevoegdheid' USING ERRCODE='42501';
    END IF;
    FOREACH jid IN ARRAY p_jobs LOOP
        IF cardinality(work_release_blockers(jid,actor))=0 THEN ok:=ok||jid; END IF;
    END LOOP;
    IF NOT (ok @> p_expected AND ok <@ p_expected) THEN
        RAISE EXCEPTION 'Uitkomst wijkt af van de controle; controleer de selectie opnieuw' USING ERRCODE='40001';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO work_release_request(id,requested_by,rush,reason,valid_until,job_order_ids)
    VALUES (p_request,actor,p_rush,nullif(btrim(p_reason),''),p_valid_until,p_jobs);
    FOREACH jid IN ARRAY p_jobs LOOP
        b:=work_release_blockers(jid,actor);
        IF cardinality(b)>0 THEN
            INSERT INTO work_release_request_item(request_id,job_order_id,outcome,blockers) VALUES (p_request,jid,'blocked',b);
            items:=items||jsonb_build_object('job_order_id',jid,'outcome','blocked','blockers',to_jsonb(b));
            CONTINUE;
        END IF;
        SELECT * INTO j FROM job_order WHERE id=jid;
        SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
        SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
        IF j.batch_id IS NULL THEN
            num:=work_release_next_batchnumber();
            INSERT INTO batch(batchnummer,bron,status,geplande_dag,product_id,opmerking,gepland_door)
            VALUES (num,'planner','gepland',(j.planned_start AT TIME ZONE fabriekstijdzone())::date,o.product_id,'Werkvrijgave '||j.code,actor)
            RETURNING id INTO bid;
        ELSE
            bid:=j.batch_id;
            SELECT batchnummer INTO num FROM batch WHERE id=bid;
            UPDATE batch SET geplande_dag=(j.planned_start AT TIME ZONE fabriekstijdzone())::date
             WHERE id=bid AND geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date;
        END IF;
        UPDATE job_order SET status='dispatched',batch_id=bid,change_no=j.change_no+1 WHERE id=jid RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (jid,n,'planned','dispatched',actor,nullif(btrim(p_reason),''));
        SELECT coalesce(max(dispatch_no),0)+1 INTO dno FROM job_dispatch WHERE job_order_id=jid;
        INSERT INTO job_dispatch(job_order_id,dispatch_no,request_id,batch_id,released_by,valid_until,rush,reason,job_change_no,
            recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end)
        VALUES (jid,dno,p_request,bid,actor,p_valid_until,p_rush,nullif(btrim(p_reason),''),n,
            j.recipe_release_id,j.planned_quantity,j.measurement_unit_id,j.planned_start,j.planned_end) RETURNING id INTO did;
        -- 0175: vrijgavebaseline van de Control Recipe in dezelfde transactie (D124/C1).
        PERFORM control_recipe_derive(jid,did,actor);
        INSERT INTO work_release_request_item(request_id,job_order_id,outcome,dispatch_id) VALUES (p_request,jid,'released',did);
        items:=items||jsonb_build_object('job_order_id',jid,'outcome','released','blockers','[]'::jsonb,'batchnummer',num);
    END LOOP;
    RETURN jsonb_build_object('status','completed','items',items);
END $function$;

-- Migratie 0176: startbaseline en kwalificatiecontrole bij uitvoering (#120.4, D124/C1 en C6).
-- Bij de daadwerkelijke batchstart worden de startvoorwaarden opnieuw getoetst (vrijgave, geldigheid,
-- recept, ongewijzigde veldkoppeling, geen geblokkeerd toegewezen middel) en ontstaat een onveranderlijke
-- startbaseline van de Control Recipe. Iedere stapregistratie van een batch met Control Recipe wordt aan
-- de geldende revisie gekoppeld. Kwalificaties uit de Control Recipe worden bij start en bij afronding
-- door een andere persoon getoetst op het moment van de handeling (geldig, niet verlopen, niet ingetrokken);
-- ontbreekt een vereiste kwalificatie of is de uitvoerder niet vast te stellen, dan wordt geweigerd.
-- Een andere gekwalificeerde persoon dan gepland mag, met vastgelegde afwijking. Geen override.
-- Batches zonder Control Recipe (oude routes, tijdelijke dagplanninguitzondering C5) blijven ongewijzigd.
CREATE TABLE control_recipe_execution_link (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id uuid NOT NULL UNIQUE REFERENCES stapregistratie(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe_execution_link IS 'Welke Control Recipe-revisie gold bij welke stapregistratie (EBR-basis, D124/C1, M06).';

CREATE TABLE control_recipe_qualification_check (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    stapregistratie_id uuid NOT NULL REFERENCES stapregistratie(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    personnel_requirement_id uuid NOT NULL REFERENCES control_recipe_personnel_requirement(id),
    performer_id uuid NOT NULL REFERENCES gebruiker(id),
    action text NOT NULL CHECK (action IN ('start','complete')),
    action_at timestamptz NOT NULL,
    result text NOT NULL CHECK (result IN ('qualified','qualified_not_planned')),
    personnel_qualification_id uuid NOT NULL REFERENCES personnel_qualification(id),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (stapregistratie_id, personnel_requirement_id, action)
);
COMMENT ON TABLE control_recipe_qualification_check IS 'Kwalificatietoets per uitvoeringshandeling met gebruikte kwalificatie en afwijking van de geplande persoon (D124/C6).';

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['control_recipe_execution_link','control_recipe_qualification_check'] LOOP
        EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable()', t||'_immutable', t);
    END LOOP;
END $$;

-- Actuele revisie van de Control Recipe van een batch (laatste revisie).
CREATE FUNCTION control_recipe_current_revision(p_batch uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.id FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.batch_id=p_batch ORDER BY r.revision DESC LIMIT 1
$$;

-- Startvoorwaarden bovenop de vrijgave: koppeling nog geldig en geen geblokkeerd toegewezen middel.
CREATE FUNCTION control_recipe_start_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; f text[]:='{}';
BEGIN
    SELECT r.id INTO rev FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF rev IS NULL THEN RETURN ARRAY['control_recipe_missing']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_parameter cp
                 JOIN control_recipe_revision r ON r.id=cp.revision_id
                 JOIN recipe_parameter_binding b ON b.recipe_version_id=r.recipe_version_id AND b.parameter_id=cp.recipe_parameter_id
                 LEFT JOIN veld v ON v.id=b.veld_id
                WHERE cp.revision_id=rev AND (v.id IS NULL OR NOT v.actief OR (v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen) IS DISTINCT FROM
                      (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))) THEN
        f:=array_append(f,'binding_field_changed');
    END IF;
    IF 'equipment_blocked' = ANY (planning_resource_findings(p_job,true)) THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $$;

-- Onveranderlijke startbaseline: exacte kopie van de geldende vrijgavebaseline, persoonlijk vastgelegd.
CREATE FUNCTION control_recipe_start_baseline(p_job uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT r.* INTO src FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF src.id IS NULL THEN RAISE EXCEPTION 'Geen Control Recipe voor de actieve werkvrijgave' USING ERRCODE='55000'; END IF;
    IF p_actor IS NULL THEN RAISE EXCEPTION 'Startbaseline vereist een persoonlijke uitvoerder' USING ERRCODE='42501'; END IF;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by)
    VALUES (src.control_recipe_id,n,'start',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,l.target_value,l.lower_value,l.upper_value
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $$;

-- Kwalificatietoets en revisiekoppeling per uitvoeringshandeling (na de bestaande stapcontroles).
CREATE FUNCTION control_recipe_execution_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rev uuid; performer uuid; act text; at timestamptz; q control_recipe_personnel_requirement%ROWTYPE; pq uuid;
BEGIN
    IF NEW.batch_id IS NULL THEN RETURN NULL; END IF;
    rev:=control_recipe_current_revision(NEW.batch_id);
    IF rev IS NULL THEN RETURN NULL; END IF;
    IF TG_OP='INSERT' THEN
        INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (NEW.id,rev);
        act:='start'; at:=coalesce(NEW.gestart_op,clock_timestamp());
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.operator_id;
    ELSIF OLD.afgerond_op IS NULL AND NEW.afgerond_op IS NOT NULL AND NEW.afgerond_door IS DISTINCT FROM NEW.operator_id THEN
        act:='complete'; at:=NEW.afgerond_op;
        SELECT revision_id INTO rev FROM control_recipe_execution_link WHERE stapregistratie_id=NEW.id;
        IF rev IS NULL THEN RETURN NULL; END IF;
        SELECT gebruiker_id INTO performer FROM operator WHERE id=NEW.afgerond_door;
    ELSE
        RETURN NULL;
    END IF;
    FOR q IN SELECT p.* FROM control_recipe_personnel_requirement p WHERE p.revision_id=rev AND (p.element_code IS NULL OR EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=rev AND s.element_code=p.element_code AND s.processtap_id=NEW.processtap_id)) LOOP
        IF performer IS NULL THEN
            RAISE EXCEPTION 'Kwalificatie % kan niet worden vastgesteld: uitvoerder onbekend', q.qualification_code USING ERRCODE='42501';
        END IF;
        SELECT id INTO pq FROM personnel_qualification
         WHERE user_id=performer AND qualification_code=q.qualification_code AND valid_from<=at
           AND (valid_until IS NULL OR valid_until>at) AND (revoked_at IS NULL OR revoked_at>at)
         ORDER BY valid_from DESC LIMIT 1;
        IF pq IS NULL THEN
            RAISE EXCEPTION 'Geen geldige kwalificatie % (%) voor deze handeling', q.qualification_description, q.qualification_code USING ERRCODE='42501';
        END IF;
        INSERT INTO control_recipe_qualification_check(stapregistratie_id,revision_id,personnel_requirement_id,performer_id,action,action_at,result,personnel_qualification_id)
        VALUES (NEW.id,rev,q.id,performer,act,at,
                CASE WHEN cardinality(q.planned_user_ids)>0 AND NOT performer=ANY(q.planned_user_ids) THEN 'qualified_not_planned' ELSE 'qualified' END,pq)
        ON CONFLICT (stapregistratie_id,personnel_requirement_id,action) DO NOTHING;
    END LOOP;
    RETURN NULL;
END $$;
CREATE TRIGGER stapregistratie_control_recipe AFTER INSERT OR UPDATE OF afgerond_op ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION control_recipe_execution_guard();


-- Batchstart: startvoorwaarden en startbaseline.
CREATE OR REPLACE FUNCTION fabriek.batch_work_release_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id = OLD.id FOR UPDATE;
    IF NOT FOUND THEN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Batch % hoort bij werkvrijgave en wordt niet verwijderd', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.product_id IS DISTINCT FROM OLD.product_id THEN
        RAISE EXCEPTION 'Product van batch % volgt uit de productieorder', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.geplande_dag IS DISTINCT FROM OLD.geplande_dag
       AND NEW.geplande_dag IS DISTINCT FROM (j.planned_start AT TIME ZONE fabriekstijdzone())::date THEN
        RAISE EXCEPTION 'Dag van batch % volgt uit de job order; herplan via intrekking en nieuwe vrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF NEW.status = 'vervallen' AND OLD.status <> 'vervallen' AND j.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Batch % vervalt alleen via gecontroleerde annulering van de werkvrijgave', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    IF OLD.status = 'gepland' AND NEW.status = 'in_productie' THEN
        -- Batchstart: actuele startvoorwaarden opnieuw toetsen.
        d := job_order_active_dispatch(j.id);
        IF j.status <> 'dispatched' OR d.id IS NULL THEN
            RAISE EXCEPTION 'Batch % is niet (meer) vrijgegeven en kan niet starten', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF d.valid_until IS NOT NULL AND d.valid_until <= clock_timestamp() THEN
            RAISE EXCEPTION 'Werkvrijgave van batch % is verlopen', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id = d.recipe_release_id AND w.withdrawn_at <= clock_timestamp()) THEN
            RAISE EXCEPTION 'Recept van batch % is ingetrokken; start geweigerd', OLD.batchnummer USING ERRCODE='55000';
        END IF;
        actor := execution_transaction_actor();
        -- 0176: startvoorwaarden en onveranderlijke startbaseline (D124/C1); batches zonder Control Recipe ongewijzigd.
        IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN
            IF cardinality(control_recipe_start_findings(j.id))>0 THEN
                RAISE EXCEPTION 'Startvoorwaarden voor batch % niet voldaan: %', OLD.batchnummer, array_to_string(control_recipe_start_findings(j.id),', ') USING ERRCODE='55000';
            END IF;
            PERFORM control_recipe_start_baseline(j.id,actor);
        END IF;
        UPDATE job_order SET status = 'in_execution', change_no = change_no + 1 WHERE id = j.id RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
        VALUES (j.id, n, 'dispatched', 'in_execution', actor);
    ELSIF OLD.status = 'gepland' AND NEW.status NOT IN ('gepland','vervallen') THEN
        RAISE EXCEPTION 'Ongeldige overgang voor vrijgegeven batch %', OLD.batchnummer USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $function$;

REVOKE ALL ON FUNCTION control_recipe_current_revision(uuid),control_recipe_start_findings(uuid),control_recipe_start_baseline(uuid,uuid),control_recipe_execution_guard() FROM PUBLIC;

-- Migratie 0177: gecontroleerd conflictproces voor geweigerde offline invoer (#120.5, D124/C4).
-- Een handeling uit de offline wachtrij van een pc die de server niet regulier kan verwerken, wordt
-- centraal bewaard met de oorspronkelijke inhoud, de geauthenticeerde gebruiker en operator, pc,
-- batchreferentie, registratietijd van het apparaat, ontvangsttijd en de reden. Hetzelfde verzoek levert
-- bij herhaalde synchronisatie geen tweede zaak op. Niets wordt automatisch verwerkt of verwijderd:
-- een bevoegde, andere persoon beoordeelt en sluit de zaak met reden en wachtwoord.
CREATE TABLE execution_input_case (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    request_key text NOT NULL CHECK (char_length(request_key) BETWEEN 1 AND 200),
    source_path text NOT NULL CHECK (char_length(source_path) BETWEEN 1 AND 200),
    payload jsonb NOT NULL CHECK (octet_length(payload::text) <= 1048576),
    pc_id uuid REFERENCES pc(id),
    user_id uuid REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    batchnummer text CHECK (char_length(batchnummer) <= 40),
    stapcode text CHECK (char_length(stapcode) <= 20),
    registered_at timestamptz,
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    http_status integer NOT NULL CHECK (http_status BETWEEN 400 AND 599),
    reason_code text NOT NULL CHECK (reason_code IN ('legacy_unplanned_batch_closed','rejected_input')),
    reason text CHECK (char_length(reason) <= 500),
    status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','rejected','handled')),
    resolved_by uuid REFERENCES gebruiker(id),
    resolved_at timestamptz,
    resolution_note text,
    UNIQUE (source_path, request_key),
    CHECK ((status = 'open') = (resolved_by IS NULL AND resolved_at IS NULL AND resolution_note IS NULL))
);
COMMENT ON TABLE execution_input_case IS 'Geweigerde offline invoer met volledige inhoud ter gecontroleerde beoordeling (D124/C4); geen automatische verwerking.';
CREATE INDEX execution_input_case_open ON execution_input_case (received_at) WHERE status = 'open';

-- Inhoud, herkomst en tijden onveranderlijk; alleen één keer open → afgehandeld; nooit verwijderen.
CREATE FUNCTION execution_input_case_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Offline invoerzaken worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.request_key,NEW.source_path,NEW.payload,NEW.pc_id,NEW.user_id,NEW.operator_id,NEW.batchnummer,NEW.stapcode,
        NEW.registered_at,NEW.received_at,NEW.http_status,NEW.reason_code,NEW.reason)
       IS DISTINCT FROM (OLD.id,OLD.request_key,OLD.source_path,OLD.payload,OLD.pc_id,OLD.user_id,OLD.operator_id,OLD.batchnummer,OLD.stapcode,
        OLD.registered_at,OLD.received_at,OLD.http_status,OLD.reason_code,OLD.reason) THEN
        RAISE EXCEPTION 'Inhoud en herkomst van een offline invoerzaak zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER execution_input_case_guard BEFORE UPDATE OR DELETE ON execution_input_case
    FOR EACH ROW EXECUTE FUNCTION execution_input_case_guard();
CREATE TRIGGER execution_input_case_audit AFTER INSERT OR UPDATE ON execution_input_case
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Vastleggen door de API na een geweigerd wachtrijverzoek (buiten de teruggedraaide transactie).
-- Onbekende pc, gebruiker of operator blijft leeg; vastleggen mag niet aan herkomstdetails mislukken.
CREATE FUNCTION execution_input_case_record(p_pc uuid,p_user uuid,p_operator uuid,p_path text,p_status integer,p_reason text,
    p_payload jsonb,p_registered_at text,p_request_key text,p_batchnummer text,p_stapcode text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE id_ uuid; moment timestamptz; path text:=left(coalesce(nullif(p_path,''),'?'),200);
BEGIN
    BEGIN moment:=p_registered_at::timestamptz; EXCEPTION WHEN OTHERS THEN moment:=NULL; END;
    INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,http_status,reason_code,reason)
    VALUES (left(p_request_key,200),path,coalesce(p_payload,'{}'::jsonb),(SELECT id FROM pc WHERE id=p_pc),(SELECT id FROM gebruiker WHERE id=p_user),
            (SELECT id FROM operator WHERE id=p_operator),left(nullif(btrim(p_batchnummer),''),40),left(nullif(btrim(p_stapcode),''),20),moment,
            least(greatest(p_status,400),599),
            CASE WHEN path='/batches' AND p_status=409 AND p_reason ILIKE '%gesloten%' THEN 'legacy_unplanned_batch_closed' ELSE 'rejected_input' END,
            left(p_reason,500))
    ON CONFLICT (source_path,request_key) DO NOTHING RETURNING id INTO id_;
    IF id_ IS NULL THEN SELECT id INTO id_ FROM execution_input_case WHERE source_path=path AND request_key=left(p_request_key,200); END IF;
    RETURN id_;
END $$;

-- Beoordelen: alleen met correctiebevoegdheid (ploegleider), persoonlijk.
CREATE FUNCTION execution_input_case_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'payload',c.payload,'pc',p.naam,'user',g.gebruikersnaam,
        'operator',o.naam,'batchnummer',c.batchnummer,'stapcode',c.stapcode,'registered_at',c.registered_at,'received_at',c.received_at,
        'http_status',c.http_status,'reason_code',c.reason_code,'reason',c.reason,'status',c.status,
        'resolved_by',r.gebruikersnaam,'resolved_at',c.resolved_at,'resolution_note',c.resolution_note) ORDER BY c.received_at,c.id)
      FROM execution_input_case c LEFT JOIN pc p ON p.id=c.pc_id LEFT JOIN gebruiker g ON g.id=c.user_id LEFT JOIN operator o ON o.id=c.operator_id
      LEFT JOIN gebruiker r ON r.id=c.resolved_by WHERE NOT p_open_only OR c.status='open'),'[]'::jsonb);
END $$;

-- Afhandelen: andere persoon dan de invoerder, reden en wachtwoord; nooit automatische verwerking.
CREATE FUNCTION execution_input_case_resolve_confirmed(p_case uuid,p_decision text,p_note text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c execution_input_case%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    IF p_decision NOT IN ('rejected','handled') THEN RAISE EXCEPTION 'Kies afgewezen of afgehandeld' USING ERRCODE='22023'; END IF;
    IF length(btrim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Afhandeling vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM execution_input_case WHERE id=p_case FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende offline invoerzaak' USING ERRCODE='23503'; END IF;
    IF c.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    IF c.user_id IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Eigen geweigerde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    UPDATE execution_input_case SET status=p_decision,resolved_by=actor,resolved_at=clock_timestamp(),resolution_note=btrim(p_note) WHERE id=p_case;
    RETURN jsonb_build_object('status',p_decision);
END $$;

REVOKE ALL ON FUNCTION execution_input_case_guard(),execution_input_case_record(uuid,uuid,uuid,text,integer,text,jsonb,text,text,text,text),
    execution_input_case_list(boolean),execution_input_case_resolve_confirmed(uuid,text,text,text) FROM PUBLIC;

-- Migratie 0178: oude operatorroute voor ongeplande batches gesloten (#120.5b, D98, D124/C4).
-- Nieuwe ongeplande batches worden server-side geweigerd, ook via oude API's, directe URL's,
-- verouderde clients en offline synchronisatie. Een batch die vóór de sluiting met hetzelfde
-- actie-ID is aangemaakt, wordt bij herhaalde synchronisatie herkend (geen dubbele verwerking).
-- Geweigerde wachtrij-invoer belandt via de API in het conflictproces (0177). Historische en
-- gestarte batches blijven ongewijzigd; plannerbatches uit de dagplanning tijdelijk (C5, #147).
CREATE OR REPLACE FUNCTION execution_create_legacy_batch(p_id uuid, p_number text, p_operator uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_existing batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 IF NOT authorization_permits(v_actor,'execution.batch.create',NULL,NULL,NULL)
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Geen bevoegdheid voor tijdelijke batchcreatie' USING ERRCODE='42501';
 END IF;
 IF p_id IS NOT NULL THEN
   SELECT * INTO v_existing FROM batch WHERE id=p_id;
   IF FOUND THEN
     IF v_existing.batchnummer IS DISTINCT FROM p_number OR v_existing.bron<>'operator'
        OR v_existing.aangemaakt_door IS DISTINCT FROM p_operator THEN
        RAISE EXCEPTION 'Dit id hoort bij een andere batch';
     END IF;
     RETURN v_existing.id;
   END IF;
 END IF;
 RAISE EXCEPTION 'Ongeplande batch aanmaken is gesloten (D98): start alleen vrijgegeven werk; vraag de ploegleider om werkvrijgave of spoedvrijgave'
   USING ERRCODE='55000';
END $function$;

-- Migratie 0179: gecontroleerde wijzigingen van een gestarte Control Recipe (#120.6, D124/C7).
-- Autorisatiematrix en regels: docs/mes/CONTROL-RECIPE-EXECUTION.md §15. Binnen bestaande rollen:
--   aanvraag Shift Supervisor; goedkeuring Engineering Approver (klasse 3) of Quality Approver
--   (klasse 4, plus Engineering bij procesinhoudelijke impact). Klasse 1 en 2 vereisen een
--   toestemming in het masterrecept die nog niet bestaat en worden daarom geweigerd; klasse 5 nooit.
-- De database bepaalt de klasse; een afwijkende opgave wordt geweigerd. Goedkeuring op exact de
-- vingerafdruk van de aanvraag, geen zelfgoedkeuring, iedere goedkeuring door een ander persoon,
-- wachtwoord bij aanvragen, goedkeuren en afwijzen. Eén open aanvraag per Control Recipe.
-- Activering na volledige goedkeuring, met hercontrole, levert een nieuwe revisie (baseline 'change');
-- vrijgave- en startbaseline blijven. Uitgevoerde onderdelen worden nooit gewijzigd. De Master Recipe
-- verandert nooit; afwijkende registraties blijven gewone registraties.
SET search_path = fabriek, public;

INSERT INTO authorization_permission(code,domain) VALUES
 ('control_recipe.change.request','operations'),
 ('control_recipe.change.approve.engineering','engineering'),
 ('control_recipe.change.approve.quality','quality');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('shift_supervisor','control_recipe.change.request'),
 ('engineering_approver','control_recipe.change.approve.engineering'),
 ('quality_approver','control_recipe.change.approve.quality');

CREATE TABLE control_recipe_change (
    id uuid PRIMARY KEY,
    control_recipe_id uuid NOT NULL REFERENCES control_recipe(id),
    batch_id uuid NOT NULL REFERENCES batch(id),
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    base_revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    recipe_version_id uuid NOT NULL REFERENCES master_recipe_version(id),
    change_class integer NOT NULL CHECK (change_class IN (3,4)),
    item_kind text NOT NULL CHECK (item_kind IN ('parameter_limit','material_quantity','material_substitution')),
    item_code text NOT NULL CHECK (char_length(item_code) BETWEEN 1 AND 100),
    limit_category text CHECK (limit_category IN ('target','operating_tolerance','process_limit','specification_limit','statistical_control_limit')),
    element_code text,
    processtap_id uuid REFERENCES processtap(id),
    processtap_code text,
    unit text,
    old_value jsonb NOT NULL,
    new_value jsonb NOT NULL,
    reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 2000),
    required_approvals text[] NOT NULL CHECK (cardinality(required_approvals) BETWEEN 1 AND 2 AND required_approvals <@ ARRAY['engineering','quality']),
    fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{64}$'),
    supersedes_id uuid UNIQUE REFERENCES control_recipe_change(id),
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    status text NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','activated','rejected','withdrawn','superseded','expired')),
    closed_by uuid REFERENCES gebruiker(id),
    closed_at timestamptz,
    closed_reason text CHECK (closed_reason IS NULL OR char_length(closed_reason) <= 2000),
    CHECK ((item_kind = 'parameter_limit') = (limit_category IS NOT NULL)),
    CHECK ((status = 'requested') = (closed_at IS NULL AND closed_by IS NULL)),
    CHECK (old_value <> new_value)
);
COMMENT ON TABLE control_recipe_change IS 'Aanvraag voor een gecontroleerde wijziging van een gestarte Control Recipe; inhoud onveranderlijk (D124/C7).';
CREATE UNIQUE INDEX control_recipe_change_one_open ON control_recipe_change (control_recipe_id) WHERE status = 'requested';

CREATE TABLE control_recipe_change_approval (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    change_id uuid NOT NULL REFERENCES control_recipe_change(id),
    approval_role text NOT NULL CHECK (approval_role IN ('engineering','quality')),
    decision text NOT NULL CHECK (decision IN ('approved','rejected')),
    fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{64}$'),
    decided_by uuid NOT NULL REFERENCES gebruiker(id),
    decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    reason text CHECK (reason IS NULL OR char_length(btrim(reason)) BETWEEN 3 AND 2000),
    UNIQUE (change_id, approval_role),
    UNIQUE (change_id, decided_by),
    CHECK (decision = 'approved' OR reason IS NOT NULL)
);
COMMENT ON TABLE control_recipe_change_approval IS 'Persoonlijke goedkeuring of afwijzing op exact de vingerafdruk van de aanvraag (D124/C7).';

ALTER TABLE control_recipe_revision ADD COLUMN change_id uuid UNIQUE REFERENCES control_recipe_change(id);
ALTER TABLE control_recipe_revision ADD CONSTRAINT control_recipe_revision_change_link CHECK ((baseline = 'change') = (change_id IS NOT NULL));

-- Inhoud van een aanvraag onveranderlijk; alleen één keer van open naar gesloten; nooit verwijderen.
CREATE FUNCTION control_recipe_change_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Wijzigingsaanvragen worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (to_jsonb(NEW) - ARRAY['status','closed_by','closed_at','closed_reason']) IS DISTINCT FROM
       (to_jsonb(OLD) - ARRAY['status','closed_by','closed_at','closed_reason']) THEN
        RAISE EXCEPTION 'Een wijzigingsaanvraag is onveranderlijk; dien een aangepaste aanvraag in' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER control_recipe_change_guard BEFORE UPDATE OR DELETE ON control_recipe_change
    FOR EACH ROW EXECUTE FUNCTION control_recipe_change_guard();
CREATE TRIGGER control_recipe_change_approval_immutable BEFORE UPDATE OR DELETE ON control_recipe_change_approval
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
CREATE TRIGGER control_recipe_change_audit AFTER INSERT OR UPDATE ON control_recipe_change
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();
CREATE TRIGGER control_recipe_change_approval_audit AFTER INSERT ON control_recipe_change_approval
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Bevoegdheid in de scope van de batch (gebied van het work request, product van de order).
CREATE FUNCTION control_recipe_change_permits(p_actor uuid,p_permission text,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,planning_area_code(w.hierarchy_id),o.product_id,NULL)
      FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=w.production_order_id
     WHERE j.id=p_job),false)
$$;

-- Doel van een wijziging in een revisie: klasse, vereiste goedkeuringen, oude waarde en uitvoeringscontext.
-- Klassen volgens §15; alles wat hier niet als klasse 3 of 4 herkend wordt, is niet via deze functie wijzigbaar.
CREATE FUNCTION control_recipe_change_target(p_rev uuid,p_kind text,p_code text,p_category text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE p control_recipe_parameter%ROWTYPE; l control_recipe_parameter_limit%ROWTYPE; m control_recipe_material%ROWTYPE;
    s control_recipe_step%ROWTYPE; cls integer; appr text[]; elem text; veld uuid; unit text; old jsonb;
BEGIN
    IF p_kind='parameter_limit' THEN
        SELECT * INTO p FROM control_recipe_parameter WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende parameter % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p.data_type NOT IN ('decimal','integer') THEN
            RAISE EXCEPTION 'Parameter % heeft geen numerieke grenzen; niet via deze functie wijzigbaar (klasse 5)', p_code USING ERRCODE='23514';
        END IF;
        SELECT * INTO l FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category=p_category;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Parameter % heeft geen grens van deze soort; een nieuwe grens toevoegen kan alleen via het masterrecept (MOC)', p_code USING ERRCODE='23514';
        END IF;
        IF p_category IN ('specification_limit','statistical_control_limit') THEN cls:=4; appr:=ARRAY['quality'];
        ELSIF p.critical THEN cls:=4; appr:=ARRAY['engineering','quality'];
        ELSE cls:=3; appr:=ARRAY['engineering'];
        END IF;
        elem:=p.element_code; veld:=p.veld_id; unit:=p.unit;
        old:=jsonb_build_object('target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text);
    ELSIF p_kind IN ('material_quantity','material_substitution') THEN
        IF p_category IS NOT NULL THEN RAISE EXCEPTION 'Een materiaalwijziging heeft geen grenssoort' USING ERRCODE='22023'; END IF;
        SELECT * INTO m FROM control_recipe_material WHERE revision_id=p_rev AND code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend materiaal % in deze Control Recipe', p_code USING ERRCODE='23503'; END IF;
        IF p_kind='material_quantity' THEN
            cls:=3; appr:=ARRAY['engineering'];
            old:=jsonb_build_object('quantity',m.quantity::text);
        ELSE
            cls:=4; appr:=ARRAY['engineering','quality'];
            old:=jsonb_build_object('material_version_id',m.material_version_id);
        END IF;
        elem:=m.element_code; unit:=m.unit;
    ELSE
        RAISE EXCEPTION 'Dit onderdeel is niet via deze functie wijzigbaar' USING ERRCODE='23514';
    END IF;
    IF elem IS NOT NULL THEN SELECT * INTO s FROM control_recipe_step WHERE revision_id=p_rev AND element_code=elem; END IF;
    RETURN jsonb_build_object('class',cls,'approvals',to_jsonb(appr),'element_code',elem,'processtap_id',s.processtap_id,
        'processtap_code',s.processtap_code,'veld_id',veld,'unit',unit,'data_type',p.data_type,'old',old,
        'material_unit_id',m.measurement_unit_id,'material_unit',m.unit,'direction',m.direction);
END $$;

-- Is het onderdeel al (deels) uitgevoerd? Dan nooit meer wijzigen (geen retrospectieve aanpassing).
CREATE FUNCTION control_recipe_change_executed(p_batch uuid,p_target jsonb) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_target->>'element_code' IS NULL THEN EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id=p_batch)
        ELSE (p_target->>'processtap_id' IS NOT NULL AND EXISTS (SELECT 1 FROM stapregistratie
                  WHERE batch_id=p_batch AND processtap_id=(p_target->>'processtap_id')::uuid))
          OR (p_target->>'veld_id' IS NOT NULL AND EXISTS (SELECT 1 FROM waarde w JOIN stapregistratie s ON s.id=w.stapregistratie_id
                  WHERE s.batch_id=p_batch AND w.veld_id=(p_target->>'veld_id')::uuid))
    END
$$;

-- Nieuwe waarde controleren en normaliseren; zelfde vorm als de oude waarde, exacte decimalen als tekst.
CREATE FUNCTION control_recipe_change_new_value(p_kind text,p_target jsonb,p_new jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE k text; v numeric; out jsonb:='{}'; lo numeric; hi numeric; mv material_definition_version%ROWTYPE;
BEGIN
    IF p_new IS NULL OR jsonb_typeof(p_new)<>'object' THEN RAISE EXCEPTION 'Nieuwe waarde ontbreekt' USING ERRCODE='22023'; END IF;
    IF p_kind='parameter_limit' THEN
        IF (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(p_new) x) IS DISTINCT FROM ARRAY['lower_value','target_value','upper_value'] THEN
            RAISE EXCEPTION 'Geef doelwaarde, ondergrens en bovengrens (leeg waar het recept er geen kent)' USING ERRCODE='22023';
        END IF;
        FOREACH k IN ARRAY ARRAY['target_value','lower_value','upper_value'] LOOP
            IF (p_target->'old'->>k IS NULL) <> (jsonb_typeof(p_new->k) IS DISTINCT FROM 'string') THEN
                RAISE EXCEPTION 'Welke grenzen er zijn, ligt vast in het recept; alleen de waarden kunnen wijzigen' USING ERRCODE='22023';
            END IF;
            IF jsonb_typeof(p_new->k)='string' THEN
                IF p_new->>k !~ '^[+-]?[0-9]{1,20}(\.[0-9]{1,6})?$' THEN
                    RAISE EXCEPTION 'Ongeldige waarde %: gebruik een getal met hoogstens 6 decimalen', p_new->>k USING ERRCODE='22023';
                END IF;
                v:=(p_new->>k)::numeric;
                IF p_target->>'data_type'='integer' AND v<>trunc(v) THEN
                    RAISE EXCEPTION 'Deze parameter is een geheel getal' USING ERRCODE='22023';
                END IF;
                out:=out||jsonb_build_object(k,v::text);
            ELSE
                out:=out||jsonb_build_object(k,NULL);
            END IF;
        END LOOP;
        lo:=(out->>'lower_value')::numeric; hi:=(out->>'upper_value')::numeric;
        IF lo IS NOT NULL AND hi IS NOT NULL AND lo>hi THEN
            RAISE EXCEPTION 'Ondergrens ligt boven de bovengrens' USING ERRCODE='22023';
        END IF;
    ELSIF p_kind='material_quantity' THEN
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['quantity'] OR jsonb_typeof(p_new->'quantity')<>'string'
           OR p_new->>'quantity' !~ '^[0-9]{1,20}(\.[0-9]{1,6})?$' OR (p_new->>'quantity')::numeric<=0 THEN
            RAISE EXCEPTION 'Geef een positieve hoeveelheid met hoogstens 6 decimalen, in de eenheid van het recept' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('quantity',((p_new->>'quantity')::numeric)::text);
    ELSE
        IF (SELECT array_agg(x) FROM jsonb_object_keys(p_new) x)<>ARRAY['material_version_id'] OR jsonb_typeof(p_new->'material_version_id')<>'string'
           OR p_new->>'material_version_id' !~ '^[0-9a-fA-F-]{36}$' THEN
            RAISE EXCEPTION 'Kies de vervangende materiaalversie' USING ERRCODE='22023';
        END IF;
        SELECT * INTO mv FROM material_definition_version WHERE id=(p_new->>'material_version_id')::uuid;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503'; END IF;
        IF mv.measurement_unit_id IS DISTINCT FROM (p_target->>'material_unit_id')::uuid OR mv.unit IS DISTINCT FROM p_target->>'material_unit' THEN
            RAISE EXCEPTION 'Vervangend materiaal moet dezelfde eenheid hebben (%)', p_target->>'material_unit' USING ERRCODE='22023';
        END IF;
        out:=jsonb_build_object('material_version_id',mv.id);
    END IF;
    IF (p_kind='parameter_limit' AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['target_value','lower_value','upper_value']) x
            WHERE (out->>x)::numeric IS DISTINCT FROM (p_target->'old'->>x)::numeric))
       OR (p_kind='material_quantity' AND (out->>'quantity')::numeric=(p_target->'old'->>'quantity')::numeric)
       OR (p_kind='material_substitution' AND out=p_target->'old') THEN
        RAISE EXCEPTION 'De nieuwe waarde is gelijk aan de huidige' USING ERRCODE='22023';
    END IF;
    RETURN out;
END $$;

-- Nieuwe revisie: volledige kopie van de basisrevisie met uitsluitend het goedgekeurde onderdeel gewijzigd.
CREATE FUNCTION control_recipe_change_apply(p_change uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE; src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    SELECT * INTO src FROM control_recipe_revision WHERE id=c.base_revision_id;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=c.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by,change_id)
    VALUES (src.control_recipe_id,n,'change',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor,c.id) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,
           CASE WHEN hit THEN (c.new_value->>'target_value')::numeric ELSE l.target_value END,
           CASE WHEN hit THEN (c.new_value->>'lower_value')::numeric ELSE l.lower_value END,
           CASE WHEN hit THEN (c.new_value->>'upper_value')::numeric ELSE l.upper_value END
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id
      CROSS JOIN LATERAL (SELECT c.item_kind='parameter_limit' AND op.code=c.item_code AND l.category=c.limit_category AS hit) x;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,
           CASE WHEN c.item_kind='material_substitution' AND code=c.item_code THEN (c.new_value->>'material_version_id')::uuid ELSE material_version_id END,
           direction,scaling,source_quantity,
           CASE WHEN c.item_kind='material_quantity' AND code=c.item_code THEN (c.new_value->>'quantity')::numeric ELSE quantity END,
           unit,measurement_unit_id,element_code
      FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $$;

-- Hercontrole vóór activering: batch in uitvoering, basisrevisie nog actueel, onderdeel niet uitgevoerd.
CREATE FUNCTION control_recipe_change_recheck(p_change uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF (SELECT status FROM job_order WHERE id=c.job_order_id)<>'in_execution' THEN RETURN 'Batch is niet meer in uitvoering'; END IF;
    IF control_recipe_current_revision(c.batch_id) IS DISTINCT FROM c.base_revision_id THEN RETURN 'Control Recipe is intussen gewijzigd'; END IF;
    IF control_recipe_change_executed(c.batch_id,control_recipe_change_target(c.base_revision_id,c.item_kind,c.item_code,c.limit_category)) THEN
        RETURN 'Onderdeel is intussen in uitvoering genomen';
    END IF;
    RETURN NULL;
END $$;

-- Aanvragen (Shift Supervisor, reden en wachtwoord). p_supersedes: aangepaste versie van een eigen open
-- aanvraag; de oude vervalt en eerdere goedkeuringen gaan niet mee. Herhaald verzoek-ID: geen tweede aanvraag.
CREATE FUNCTION control_recipe_change_request_confirmed(p_id uuid,p_batch uuid,p_kind text,p_code text,p_category text,p_class integer,
    p_new jsonb,p_reason text,p_supersedes uuid,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev control_recipe_change%ROWTYPE; old_c control_recipe_change%ROWTYPE; cr control_recipe%ROWTYPE;
    j job_order%ROWTYPE; rev uuid; t jsonb; nv jsonb; fp text; ver uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    SELECT * INTO prev FROM control_recipe_change WHERE id=p_id;
    IF FOUND THEN
        IF prev.requested_by<>actor OR prev.batch_id<>p_batch OR prev.item_kind IS DISTINCT FROM p_kind OR prev.item_code IS DISTINCT FROM p_code
           OR prev.limit_category IS DISTINCT FROM p_category OR prev.supersedes_id IS DISTINCT FROM p_supersedes THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere wijzigingsaanvraag' USING ERRCODE='23505';
        END IF;
        auth:=work_release_authenticate(actor,p_password);
        IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id,'fingerprint',prev.fingerprint,'change_status',prev.status);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe.
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'control_recipe.change.request',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om een wijziging van deze Control Recipe aan te vragen' USING ERRCODE='42501';
    END IF;
    IF p_class=1 THEN
        RAISE EXCEPTION 'Klasse 1: het recept bevat geen vooraf goedgekeurde uitvoeringskeuzes; leg wat er gebeurt vast bij de uitvoering' USING ERRCODE='23514';
    ELSIF p_class=2 OR p_kind='instruction' THEN
        RAISE EXCEPTION 'Klasse 2: het recept staat geen aanpassing van instructies toe; structurele verbetering via MOC' USING ERRCODE='23514';
    ELSIF p_class=5 THEN
        RAISE EXCEPTION 'Klasse 5: veiligheidsgrenzen en niet-wijzigbare voorwaarden wijzigen niet via deze functie' USING ERRCODE='23514';
    ELSIF p_class IS NULL OR p_class NOT IN (3,4) THEN
        RAISE EXCEPTION 'Geef de klasse van de wijziging op' USING ERRCODE='22023';
    END IF;
    IF j.status<>'in_execution' THEN
        RAISE EXCEPTION 'Alleen een gestarte batch; vóór de start de werkvrijgave intrekken en opnieuw vrijgeven' USING ERRCODE='55000';
    END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Een wijziging vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    rev:=control_recipe_current_revision(p_batch);
    t:=control_recipe_change_target(rev,p_kind,p_code,p_category);
    IF (t->>'class')::integer<>p_class THEN
        RAISE EXCEPTION 'Classificatie wijkt af: deze wijziging is klasse %; niets aangevraagd', t->>'class' USING ERRCODE='23514';
    END IF;
    nv:=control_recipe_change_new_value(p_kind,t,p_new);
    IF control_recipe_change_executed(p_batch,t) THEN
        RAISE EXCEPTION 'Dit onderdeel is al in uitvoering of uitgevoerd; afgeronde stappen en metingen wijzigen niet' USING ERRCODE='55000';
    END IF;
    IF p_supersedes IS NOT NULL THEN
        SELECT * INTO old_c FROM control_recipe_change WHERE id=p_supersedes FOR UPDATE;
        IF NOT FOUND OR old_c.control_recipe_id<>cr.id OR old_c.requested_by<>actor OR old_c.status<>'requested' THEN
            RAISE EXCEPTION 'Alleen een eigen open aanvraag van deze batch kan worden aangepast' USING ERRCODE='55000';
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested' AND id IS DISTINCT FROM p_supersedes) THEN
        RAISE EXCEPTION 'Er loopt al een wijzigingsaanvraag voor deze Control Recipe' USING ERRCODE='55000';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    IF p_supersedes IS NOT NULL THEN
        UPDATE control_recipe_change SET status='superseded',closed_by=actor,closed_at=clock_timestamp(),closed_reason='Vervangen door aangepaste aanvraag'
         WHERE id=p_supersedes;
    END IF;
    SELECT recipe_version_id INTO ver FROM control_recipe_revision WHERE id=rev;
    fp:=encode(sha256(convert_to(jsonb_build_object('id',p_id,'base_revision_id',rev,'item_kind',p_kind,'item_code',p_code,'limit_category',p_category,
        'change_class',p_class,'old_value',t->'old','new_value',nv,'unit',t->>'unit','reason',btrim(p_reason),'requested_by',actor,
        'supersedes_id',p_supersedes)::text,'UTF8')),'hex');
    INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,recipe_version_id,change_class,item_kind,item_code,
        limit_category,element_code,processtap_id,processtap_code,unit,old_value,new_value,reason,required_approvals,fingerprint,supersedes_id,requested_by)
    VALUES (p_id,cr.id,p_batch,j.id,rev,ver,p_class,p_kind,p_code,p_category,t->>'element_code',(t->>'processtap_id')::uuid,t->>'processtap_code',
        t->>'unit',t->'old',nv,btrim(p_reason),ARRAY(SELECT jsonb_array_elements_text(t->'approvals')),fp,p_supersedes,actor);
    RETURN jsonb_build_object('status','requested','id',p_id,'fingerprint',fp);
END $$;

-- Gedeelde controle voor goedkeuren en afwijzen: open, exacte vingerafdruk, eigen rol, geen zelfgoedkeuring.
CREATE FUNCTION control_recipe_change_decision_lock(p_change uuid,p_role text,p_fingerprint text,p_actor uuid) RETURNS control_recipe_change
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende wijzigingsaanvraag' USING ERRCODE='23503'; END IF;
    PERFORM 1 FROM job_order WHERE id=c.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=c.control_recipe_id FOR UPDATE;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF p_role IS NULL OR p_role NOT IN ('engineering','quality') THEN RAISE EXCEPTION 'Kies namens wie je beslist' USING ERRCODE='22023'; END IF;
    IF NOT control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||p_role,c.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele goedkeuringsbevoegdheid (%) voor deze aanvraag', p_role USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    IF NOT p_role=ANY(c.required_approvals) THEN
        RAISE EXCEPTION 'Voor deze aanvraag is geen goedkeuring namens % nodig', p_role USING ERRCODE='22023';
    END IF;
    IF p_fingerprint IS DISTINCT FROM c.fingerprint THEN
        RAISE EXCEPTION 'De aanvraag wijkt af van wat je hebt bekeken; bekijk haar opnieuw' USING ERRCODE='40001';
    END IF;
    IF c.requested_by=p_actor THEN RAISE EXCEPTION 'Een eigen aanvraag keur je niet zelf goed of af' USING ERRCODE='42501'; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND decided_by=p_actor) THEN
        RAISE EXCEPTION 'Iedere goedkeuring komt van een andere persoon' USING ERRCODE='42501';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_change_approval WHERE change_id=c.id AND approval_role=p_role) THEN
        RAISE EXCEPTION 'Namens % is al beslist', p_role USING ERRCODE='55000';
    END IF;
    RETURN c;
END $$;

-- Goedkeuren; na de laatste vereiste goedkeuring hercontrole en activering in dezelfde transactie.
CREATE FUNCTION control_recipe_change_approve_confirmed(p_change uuid,p_role text,p_fingerprint text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text; why text; rev uuid; missing text[];
BEGIN
    actor:=execution_transaction_actor();
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by) VALUES (c.id,p_role,'approved',c.fingerprint,actor);
    missing:=ARRAY(SELECT r FROM unnest(c.required_approvals) r WHERE NOT EXISTS
        (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND a.approval_role=r AND a.decision='approved') ORDER BY r);
    IF cardinality(missing)>0 THEN RETURN jsonb_build_object('status','approved','missing',to_jsonb(missing)); END IF;
    why:=control_recipe_change_recheck(c.id);
    IF why IS NOT NULL THEN
        UPDATE control_recipe_change SET status='expired',closed_by=actor,closed_at=clock_timestamp(),closed_reason=why WHERE id=c.id;
        RETURN jsonb_build_object('status','expired','reason',why);
    END IF;
    rev:=control_recipe_change_apply(c.id,actor);
    UPDATE control_recipe_change SET status='activated',closed_by=actor,closed_at=clock_timestamp() WHERE id=c.id;
    RETURN jsonb_build_object('status','activated','revision',(SELECT revision FROM control_recipe_revision WHERE id=rev));
END $$;

CREATE FUNCTION control_recipe_change_reject_confirmed(p_change uuid,p_role text,p_fingerprint text,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Afwijzen vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    c:=control_recipe_change_decision_lock(p_change,p_role,p_fingerprint,actor);
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    INSERT INTO control_recipe_change_approval(change_id,approval_role,decision,fingerprint,decided_by,reason) VALUES (c.id,p_role,'rejected',c.fingerprint,actor,btrim(p_reason));
    UPDATE control_recipe_change SET status='rejected',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','rejected');
END $$;

-- Intrekken door de aanvrager zelf, met reden.
CREATE FUNCTION control_recipe_change_withdraw(p_change uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c control_recipe_change%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Intrekken vereist een reden van 3 tot 2000 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change FOR UPDATE;
    IF NOT FOUND OR c.requested_by IS DISTINCT FROM actor OR NOT control_recipe_change_permits(actor,'control_recipe.change.request',c.job_order_id) THEN
        RAISE EXCEPTION 'Alleen de aanvrager trekt een aanvraag in' USING ERRCODE='42501';
    END IF;
    IF c.status<>'requested' THEN RAISE EXCEPTION 'Deze wijzigingsaanvraag is al gesloten' USING ERRCODE='55000'; END IF;
    UPDATE control_recipe_change SET status='withdrawn',closed_by=actor,closed_at=clock_timestamp(),closed_reason=btrim(p_reason) WHERE id=c.id;
    RETURN jsonb_build_object('status','withdrawn');
END $$;

-- Leesbare weergave van een aanvraag met goedkeuringen en wat de lezer zelf mag doen.
CREATE FUNCTION control_recipe_change_json(p_change uuid,p_actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',c.id,'batchnummer',b.batchnummer,'batch_id',c.batch_id,'job_order_code',j.code,
        'control_recipe_code',cr.code,'base_revision',r.revision,'recipe_version_id',c.recipe_version_id,'mbr_revision',v.revision,
        'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,'limit_category',c.limit_category,
        'element_code',c.element_code,'processtap_code',c.processtap_code,'unit',c.unit,'old_value',c.old_value,'new_value',c.new_value,
        'reason',c.reason,'required_approvals',to_jsonb(c.required_approvals),'fingerprint',c.fingerprint,'supersedes_id',c.supersedes_id,
        'requested_by',g.gebruikersnaam,'requested_at',c.requested_at,'status',c.status,'closed_by',z.gebruikersnaam,'closed_at',c.closed_at,
        'closed_reason',c.closed_reason,'own',c.requested_by=p_actor,
        'result_revision',(SELECT revision FROM control_recipe_revision WHERE change_id=c.id),
        'decisions',coalesce((SELECT jsonb_agg(jsonb_build_object('role',a.approval_role,'decision',a.decision,'by',u.gebruikersnaam,
              'at',a.decided_at,'reason',a.reason) ORDER BY a.decided_at) FROM control_recipe_change_approval a JOIN gebruiker u ON u.id=a.decided_by
              WHERE a.change_id=c.id),'[]'::jsonb),
        'can_decide',to_jsonb(ARRAY(SELECT x FROM unnest(c.required_approvals) x
              WHERE c.status='requested' AND c.requested_by<>p_actor
                AND control_recipe_change_permits(p_actor,'control_recipe.change.approve.'||x,c.job_order_id)
                AND NOT EXISTS (SELECT 1 FROM control_recipe_change_approval a WHERE a.change_id=c.id AND (a.approval_role=x OR a.decided_by=p_actor))
              ORDER BY x)))
      FROM control_recipe_change c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe cr ON cr.id=c.control_recipe_id JOIN control_recipe_revision r ON r.id=c.base_revision_id
      JOIN master_recipe_version v ON v.id=c.recipe_version_id JOIN gebruiker g ON g.id=c.requested_by
      LEFT JOIN gebruiker z ON z.id=c.closed_by WHERE c.id=p_change
$$;

CREATE FUNCTION control_recipe_change_reader(p_actor uuid,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT control_recipe_change_permits(p_actor,'control_recipe.change.request',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.engineering',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.quality',p_job)
$$;

-- Aanvragen binnen de eigen scope (aanvragers en beoordelaars).
CREATE FUNCTION control_recipe_change_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_change_json(c.id,actor) ORDER BY c.requested_at DESC,c.id)
      FROM control_recipe_change c WHERE (NOT coalesce(p_open_only,true) OR c.status='requested')
       AND control_recipe_change_reader(actor,c.job_order_id)),'[]'::jsonb);
END $$;

-- Gestarte batches met Control Recipe waarvoor de lezer een wijziging mag aanvragen.
CREATE FUNCTION control_recipe_change_batches() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'job_order_code',j.code,
        'product_code',p.code,'control_recipe_code',cr.code,'current_revision',(SELECT revision FROM control_recipe_revision WHERE id=control_recipe_current_revision(b.id)),
        'open_change_id',(SELECT id FROM control_recipe_change x WHERE x.control_recipe_id=cr.id AND x.status='requested')) ORDER BY b.batchnummer)
      FROM control_recipe cr JOIN job_order j ON j.id=cr.job_order_id JOIN batch b ON b.id=cr.batch_id JOIN product p ON p.id=b.product_id
     WHERE j.status='in_execution' AND control_recipe_change_permits(actor,'control_recipe.change.request',j.id)),'[]'::jsonb);
END $$;

-- Actuele revisie van een gestarte batch met per onderdeel klasse en of het nog wijzigbaar is.
CREATE FUNCTION control_recipe_change_context(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cr control_recipe%ROWTYPE; rev control_recipe_revision%ROWTYPE; items jsonb:='[]'; x record; t jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF cr.id IS NULL OR NOT control_recipe_change_reader(actor,cr.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor wijzigingen van deze Control Recipe' USING ERRCODE='42501';
    END IF;
    SELECT * INTO rev FROM control_recipe_revision WHERE id=control_recipe_current_revision(p_batch);
    FOR x IN SELECT 'parameter_limit' AS kind,p.code,l.category,p.name AS label FROM control_recipe_parameter p
               JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id WHERE p.revision_id=rev.id
             UNION ALL SELECT k,m.code,NULL,m.code FROM control_recipe_material m CROSS JOIN (VALUES ('material_quantity'),('material_substitution')) v(k)
               WHERE m.revision_id=rev.id ORDER BY 1,2,3 LOOP
        t:=control_recipe_change_target(rev.id,x.kind,x.code,x.category);
        items:=items||jsonb_build_object('item_kind',x.kind,'item_code',x.code,'limit_category',x.category,'label',x.label,'change_class',(t->>'class')::integer,
            'required_approvals',t->'approvals','unit',t->>'unit','old_value',t->'old','element_code',t->>'element_code','processtap_code',t->>'processtap_code',
            'executed',control_recipe_change_executed(p_batch,t),
            'candidates',CASE WHEN x.kind='material_substitution' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'code',d.code,
                'revision',v.revision,'name',v.name) ORDER BY d.code,v.revision) FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id
                WHERE v.measurement_unit_id IS NOT DISTINCT FROM (t->>'material_unit_id')::uuid AND v.unit IS NOT DISTINCT FROM t->>'material_unit'
                  AND v.id IS DISTINCT FROM (t->'old'->>'material_version_id')::uuid),'[]'::jsonb) END);
    END LOOP;
    RETURN jsonb_build_object('batch_id',p_batch,'control_recipe_code',cr.code,'revision',rev.revision,'baseline',rev.baseline,
        'in_execution',(SELECT status='in_execution' FROM job_order WHERE id=cr.job_order_id),
        'open_change_id',(SELECT id FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested'),'items',items);
END $$;

REVOKE ALL ON FUNCTION control_recipe_change_guard(),control_recipe_change_permits(uuid,text,uuid),control_recipe_change_target(uuid,text,text,text),
    control_recipe_change_executed(uuid,jsonb),control_recipe_change_new_value(text,jsonb,jsonb),control_recipe_change_apply(uuid,uuid),
    control_recipe_change_recheck(uuid),control_recipe_change_request_confirmed(uuid,uuid,text,text,text,integer,jsonb,text,uuid,text),
    control_recipe_change_decision_lock(uuid,text,text,uuid),control_recipe_change_approve_confirmed(uuid,text,text,text),
    control_recipe_change_reject_confirmed(uuid,text,text,text,text),control_recipe_change_withdraw(uuid,text),
    control_recipe_change_json(uuid,uuid),control_recipe_change_reader(uuid,uuid),control_recipe_change_list(boolean),
    control_recipe_change_batches(),control_recipe_change_context(uuid) FROM PUBLIC;

-- Leesprojectie planning: revisies tonen ook de wijzigingsaanvraag waaruit ze ontstonden.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr.id IS NULL THEN RETURN jsonb_build_object('control_recipe',NULL,'revisions','[]'::jsonb); END IF;
    RETURN jsonb_build_object('control_recipe',jsonb_build_object('id',cr.id,'code',cr.code,'batch_id',cr.batch_id),
      'revisions',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',r.id,'revision',r.revision,'baseline',r.baseline,'job_dispatch_id',r.job_dispatch_id,'recipe_version_id',r.recipe_version_id,
          'planned_quantity',r.planned_quantity::text,'reference_quantity',r.reference_quantity::text,'unit',u.symbol,'rounding',r.rounding,
          'created_at',r.created_at,'created_by_name',g.gebruikersnaam,'instructions',r.instructions,'equipment',r.equipment,
          'change',(SELECT jsonb_build_object('id',c.id,'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,
                 'limit_category',c.limit_category,'old_value',c.old_value,'new_value',c.new_value,'unit',c.unit,'reason',c.reason)
                 FROM control_recipe_change c WHERE c.id=r.change_id),
          'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam) ORDER BY s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
          'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'data_type',p.data_type,'unit',p.unit,'required',p.required,
                 'critical',p.critical,'element_code',p.element_code,'veld_code',p.veld_code,
                 'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                     'source_target',l.source_target::text,'source_lower',l.source_lower::text,'source_upper',l.source_upper::text,
                     'target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text) ORDER BY l.category)
                   FROM control_recipe_parameter_limit l WHERE l.parameter_id=p.id),'[]'::jsonb)) ORDER BY p.code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id),'[]'::jsonb),
          'materials',coalesce((SELECT jsonb_agg(jsonb_build_object('code',m.code,'direction',m.direction,'scaling',m.scaling,
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code,
                 'material_version_id',m.material_version_id) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION control_recipe_read(uuid) FROM PUBLIC;

-- Migratie 0180: invoer met Control Recipe-waarden (#120.7, D124/C2).
-- Voor een batch met Control Recipe zijn de doelwaarde en grenzen van een aan een receptparameter
-- gekoppeld invoerveld die van de Control Recipe-revisie die aan de stapregistratie gekoppeld is (0176),
-- niet meer die van het veld, het product of een productspecificatie. Receptwaarden worden per meting
-- onveranderlijk vastgelegd in control_recipe_measurement, apart van de geregistreerde instelling en
-- meetwaarde. Markering voor zulke velden:
--   buiten grens       = buiten de procesgrens of buiten de specificatiegrens van de Control Recipe;
--   buiten tolerantie  = buiten de bedieningstolerantie (bereik) van de Control Recipe;
--   statistische regelgrenzen worden vastgelegd maar niet gemarkeerd (regelkaarten, fase 11).
-- waarde.grens_min/max = procesgrens, anders specificatiegrens. Een correctie houdt de receptwaarden van
-- de oorspronkelijke meting. Velden zonder receptkoppeling en batches zonder Control Recipe ongewijzigd.
SET search_path = fabriek, public;

CREATE TABLE control_recipe_measurement (
    waarde_id uuid PRIMARY KEY REFERENCES waarde(id),
    revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    parameter_id uuid NOT NULL REFERENCES control_recipe_parameter(id),
    parameter_code text NOT NULL,
    unit text,
    target_value numeric,
    operating_lower numeric, operating_upper numeric,
    process_lower numeric, process_upper numeric,
    specification_lower numeric, specification_upper numeric,
    statistical_lower numeric, statistical_upper numeric,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE control_recipe_measurement IS 'Receptwaarden (Control Recipe) die golden bij een meting; apart van de geregistreerde waarde (D124/C2).';
CREATE TRIGGER control_recipe_measurement_immutable BEFORE UPDATE OR DELETE ON control_recipe_measurement
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

-- Receptwaarden voor één invoerveld van een stapregistratie; NULL als er geen receptkoppeling is.
CREATE FUNCTION control_recipe_field(p_reg uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('revision_id',p.revision_id,'parameter_id',p.id,'parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_execution_link l JOIN control_recipe_parameter p ON p.revision_id=l.revision_id AND p.veld_id=p_veld
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE l.stapregistratie_id=p_reg
$$;

-- Markering tegen receptwaarden (zie kop).
CREATE FUNCTION control_recipe_markering(p_gemeten numeric,p_cr jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_gemeten < (p_cr->>'process_lower')::numeric OR p_gemeten > (p_cr->>'process_upper')::numeric
          OR p_gemeten < (p_cr->>'specification_lower')::numeric OR p_gemeten > (p_cr->>'specification_upper')::numeric THEN 'buiten_grens'
        WHEN p_gemeten < (p_cr->>'operating_lower')::numeric OR p_gemeten > (p_cr->>'operating_upper')::numeric THEN 'buiten_tolerantie'
        ELSE 'ok' END
$$;

CREATE OR REPLACE FUNCTION fabriek.verwerk_waarde()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_veld  veld%ROWTYPE;
    v_reg   stapregistratie%ROWTYPE;
    v_oud   waarde%ROWTYPE;
    v_permission text;
    v_grens record;
    v_cr jsonb;
BEGIN
    SELECT * INTO v_veld FROM veld WHERE id = NEW.veld_id;
    SELECT * INTO v_reg  FROM stapregistratie WHERE id = NEW.stapregistratie_id;

    IF v_veld.processtap_id <> v_reg.processtap_id THEN
        RAISE EXCEPTION 'Veld % hoort niet bij deze stap', v_veld.code;
    END IF;
    IF v_veld.soort = 'procesparameter' AND NEW.setting IS NULL THEN
        RAISE EXCEPTION 'Veld % is een procesparameter: setting is verplicht', v_veld.code;
    END IF;
    IF v_veld.soort <> 'procesparameter' AND NEW.setting IS NOT NULL THEN
        RAISE EXCEPTION 'Veld % heeft geen setting', v_veld.code;
    END IF;

    IF NEW.vervangt_waarde_id IS NULL THEN
        -- Een veld dat Kwaliteit meet (sinds 0022, #64): alleen door iemand van Kwaliteit, in een open stap
        -- of zolang de stap op Kwaliteit wacht.
        IF v_veld.gemeten_door = 'kwaliteit' THEN
            IF NOT EXISTS (
                SELECT 1 FROM operator o WHERE o.id=NEW.ingevoerd_door AND o.actief
                  AND authorization_permits(o.gebruiker_id,'inspection.record',NULL,v_reg.product_id,NULL)
                  AND (v_reg.lot_id IS NULL OR NOT EXISTS (
                      SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                        AND NOT authorization_permits(o.gebruiker_id,'inspection.record',NULL,b.product_id,NULL)))
            ) THEN
                RAISE EXCEPTION 'Veld % meet Kwaliteit; actuele MES-meetbevoegdheid vereist', v_veld.code USING ERRCODE='42501';
            END IF;
            IF v_reg.status <> 'open' AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_reg.id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap wacht niet meer op Kwaliteit; wijzigen kan alleen als correctie';
            END IF;
        -- Gewone invoer: alleen in een open stap, met actief veld.
        ELSIF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        IF NOT v_veld.actief THEN
            RAISE EXCEPTION 'Veld % is inactief', v_veld.code;
        END IF;
        -- 0180: Control Recipe leidend voor gekoppelde velden van een batch met Control Recipe (D124/C2).
        v_cr := control_recipe_field(NEW.stapregistratie_id, NEW.veld_id);
        IF v_cr IS NOT NULL THEN
            NEW.grens_min := coalesce((v_cr->>'process_lower')::numeric, CASE WHEN v_cr->>'process_upper' IS NULL THEN (v_cr->>'specification_lower')::numeric END);
            NEW.grens_max := coalesce((v_cr->>'process_upper')::numeric, CASE WHEN v_cr->>'process_lower' IS NULL THEN (v_cr->>'specification_upper')::numeric END);
            NEW.tolerantie := NULL; NEW.tolerantie_soort := 'absoluut'; NEW.specificatie_id := NULL;
        ELSE
        -- Grenzen kopiëren zoals ze nu gelden, voor het product van de batch of het lot (sinds 0019).
        SELECT * INTO v_grens FROM grenzen_van(NEW.veld_id, v_reg.product_id);
        NEW.grens_min := v_grens.grens_min;  NEW.grens_max := v_grens.grens_max;
        NEW.tolerantie := v_grens.tolerantie; NEW.tolerantie_soort := v_grens.tolerantie_soort;
        NEW.specificatie_id := (SELECT x.id FROM specificatie x JOIN specificatie_regel r ON r.specificatie_id = x.id
                                 WHERE r.veld_id = NEW.veld_id AND x.product_id = v_reg.product_id AND x.status = 'vastgesteld');
        END IF;
    ELSE
        -- Correctie: ploegleider of hoger, zelfde registratie en veld,
        -- alleen de nieuwste waarde kan vervangen worden. Kwaliteit lost een conflict op in een veld dat
        -- Kwaliteit meet (sinds 0032, #85): alleen via los_invoerconflict_op.
        IF v_veld.gemeten_door='kwaliteit' THEN
            IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))
               OR current_setting('fabriek.conflict',true) IS DISTINCT FROM 'aan' THEN
                RAISE EXCEPTION 'Kwaliteitscorrectie vereist gecontroleerde conflictafhandeling' USING ERRCODE='42501';
            END IF;
            v_permission:='inspection.decide';
        ELSE
            v_permission:='execution.correct';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,v_permission,NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        SELECT * INTO v_oud FROM waarde WHERE id = NEW.vervangt_waarde_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.veld_id <> NEW.veld_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en hetzelfde veld';
        END IF;
        -- Grenzen van de oorspronkelijke meting blijven gelden.
        NEW.grens_min := v_oud.grens_min;  NEW.grens_max := v_oud.grens_max;
        NEW.tolerantie := v_oud.tolerantie; NEW.tolerantie_soort := v_oud.tolerantie_soort;
        NEW.specificatie_id := v_oud.specificatie_id;
        v_cr := control_recipe_measurement_json(NEW.vervangt_waarde_id);
    END IF;

    NEW.markering := CASE WHEN v_cr IS NOT NULL THEN control_recipe_markering(NEW.gemeten, v_cr)
                          ELSE bereken_markering(NEW.setting, NEW.gemeten, NEW.grens_min, NEW.grens_max, NEW.tolerantie, NEW.tolerantie_soort) END;
    RETURN NEW;
END $function$;

-- Receptwaarden van een eerdere meting (voor correcties) in dezelfde vorm als control_recipe_field.
CREATE FUNCTION control_recipe_measurement_json(p_waarde uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT to_jsonb(m) - ARRAY['waarde_id','recorded_at'] FROM control_recipe_measurement m WHERE m.waarde_id=p_waarde
$$;

-- Vastleggen van de receptwaarden bij iedere meting (ook correcties) van een gekoppeld veld.
CREATE FUNCTION control_recipe_measurement_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v jsonb;
BEGIN
    v:=CASE WHEN NEW.vervangt_waarde_id IS NULL THEN control_recipe_field(NEW.stapregistratie_id,NEW.veld_id)
            ELSE control_recipe_measurement_json(NEW.vervangt_waarde_id) END;
    IF v IS NOT NULL THEN
        INSERT INTO control_recipe_measurement SELECT * FROM jsonb_populate_record(NULL::control_recipe_measurement,
            v||jsonb_build_object('waarde_id',NEW.id,'recorded_at',clock_timestamp()));
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER waarde_control_recipe AFTER INSERT ON waarde FOR EACH ROW EXECUTE FUNCTION control_recipe_measurement_record();

-- Leesprojectie voor het invoerscherm: geldende revisie van de registratie en receptwaarden per veld.
CREATE FUNCTION control_recipe_registration(p_reg uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL
                  AND p.veld_processtap_id=(SELECT processtap_id FROM stapregistratie WHERE id=p_reg)),'[]'::jsonb))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
$$;

REVOKE ALL ON FUNCTION control_recipe_field(uuid,uuid),control_recipe_markering(numeric,jsonb),control_recipe_measurement_json(uuid),
    control_recipe_measurement_record(),control_recipe_registration(uuid) FROM PUBLIC;

COMMIT;
