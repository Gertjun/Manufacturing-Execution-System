-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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
