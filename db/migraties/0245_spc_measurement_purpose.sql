-- 0245 (W46-12-A): regelkaarten gesplitst naar het doel van de meting.
-- Een procesmeting (proces sturen) hoort bij Process Engineering, een productmeting (product beoordelen)
-- bij Kwaliteit. Het doel staat per veld en wordt in Beheer ingesteld (Geert, 5 december).
-- Leesrecht per doel en per domein, omdat een permissie bij één domein hoort (authorization_permits).
-- Rollen (D147): engineering, kwaliteit, manufacturing manager, ploegleider en analist zien beide;
-- onderhoud alleen procesregelkaarten, zonder equipmentbeperking (besluit Geert); operator,
-- planner, systeem, beveiliging en wandscherm niets.
SET search_path = fabriek, public;

ALTER TABLE veld ADD COLUMN measurement_purpose text NOT NULL DEFAULT 'process'
    CHECK (measurement_purpose IN ('process','product'));
COMMENT ON COLUMN veld.measurement_purpose IS
'W46-12-A: purpose of the measurement. process = steer the process (Process Engineering control charts); product = judge the product (Quality control charts).';

-- Eenmalige, expliciete indeling van bestaande velden: een keuringsstap of meting door Kwaliteit is een productmeting.
UPDATE veld v SET measurement_purpose = 'product'
  FROM processtap s
 WHERE s.id = v.processtap_id AND (s.soort = 'keuring' OR v.gemeten_door = 'kwaliteit');

-- Een nieuw veld volgt dezelfde regel (in de database, D9). Een ander doel kies je daarna in Beheer;
-- de API zet een bij het aanmaken gekozen doel direct na het invoegen. Wijzigen (UPDATE) raakt deze regel niet.
CREATE OR REPLACE FUNCTION veld_measurement_purpose_default() RETURNS trigger -- naam-ok: trigger op de bestaande tabel veld
LANGUAGE plpgsql SET search_path = pg_catalog, fabriek, pg_temp AS $$
BEGIN
    IF NEW.measurement_purpose = 'process' AND (NEW.gemeten_door = 'kwaliteit'
       OR (SELECT soort FROM processtap WHERE id = NEW.processtap_id) = 'keuring') THEN
        NEW.measurement_purpose := 'product';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION veld_measurement_purpose_default() FROM PUBLIC; -- naam-ok: bestaande tabel veld
CREATE TRIGGER veld_measurement_purpose_default BEFORE INSERT ON veld -- naam-ok: bestaande tabel veld
    FOR EACH ROW EXECUTE FUNCTION veld_measurement_purpose_default(); -- naam-ok: bestaande tabel veld

INSERT INTO authorization_permission(code,domain) VALUES
 ('spc.process.read.engineering','engineering'),
 ('spc.product.read.engineering','engineering'),
 ('spc.process.read.quality','quality'),
 ('spc.product.read.quality','quality'),
 ('spc.process.read.operations','operations'),
 ('spc.product.read.operations','operations'),
 ('spc.process.read.analysis','analysis'),
 ('spc.product.read.analysis','analysis'),
 ('spc.process.read.maintenance','maintenance');
INSERT INTO authorization_role_permission(role_code,permission_code) VALUES
 ('process_engineer','spc.process.read.engineering'),
 ('process_engineer','spc.product.read.engineering'),
 ('engineering_approver','spc.process.read.engineering'),
 ('engineering_approver','spc.product.read.engineering'),
 ('quality_technician','spc.process.read.quality'),
 ('quality_technician','spc.product.read.quality'),
 ('quality_approver','spc.process.read.quality'),
 ('quality_approver','spc.product.read.quality'),
 ('manufacturing_manager','spc.process.read.operations'),
 ('manufacturing_manager','spc.product.read.operations'),
 ('shift_supervisor','spc.process.read.operations'),
 ('shift_supervisor','spc.product.read.operations'),
 ('analyst_management','spc.process.read.analysis'),
 ('analyst_management','spc.product.read.analysis'),
 ('maintenance_technician','spc.process.read.maintenance');

-- Mag deze gebruiker regelkaarten van dit doel lezen, voor dit product (NULL = alle producten)?
-- Eén concrete doelcontext, zonder scopes van verschillende grants te combineren (zoals authorization_read_execution).
CREATE OR REPLACE FUNCTION spc_read_allowed(p_user uuid, p_purpose text, p_product uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, fabriek, pg_temp AS $$
 SELECT p_purpose IN ('process','product') AND EXISTS (
   SELECT 1 FROM authorization_permission p
    WHERE p.code LIKE 'spc.' || p_purpose || '.read.%'
      AND authorization_permits(p_user, p.code, NULL, p_product, NULL))
$$;
COMMENT ON FUNCTION spc_read_allowed(uuid,text,uuid) IS
'W46-12-A: read access to control charts of one measurement purpose (process or product) for one product or, with NULL, all products.';
REVOKE ALL ON FUNCTION spc_read_allowed(uuid,text,uuid) FROM PUBLIC;
