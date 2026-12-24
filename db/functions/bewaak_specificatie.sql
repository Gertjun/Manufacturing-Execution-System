-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
