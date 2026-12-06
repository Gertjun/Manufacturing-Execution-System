import { h } from "../../../gedeeld/ui";

export interface RecipeValidation {recipe_version_id:string;change_no:number;lifecycle_status:string;content_valid:boolean;blockers:{code:string;record_id:string;detail:string}[]}
export const reviewDomains:Record<string,string>={engineering:"Engineering",production:"Productie",quality:"Kwaliteit"};
const responsibilities:Record<string,string>={
  engineering:"Beoordeel technische uitvoerbaarheid, procesparameters, receptstructuur, schaling en middelenvereisten.",
  production:"Beoordeel praktische uitvoerbaarheid, werkinstructies, inzet van personeel en middelen en gevolgen voor de productie.",
  quality:"Beoordeel productspecificaties, kwaliteitscontroles, acceptatiecriteria en gevolgen voor productkwaliteit."
};
export function reviewResponsibilities(domains:string[]){
  return h("ul",{},...domains.map(d=>h("li",{},h("strong",{},reviewDomains[d]??d)," — "+(responsibilities[d]??"Raadpleeg de geldende beoordelingsprocedure."))));
}
// W46-02-H: welke vrijgaveblokkade bij welk onderdeel van de receptinhoud hoort (secties in inhoud.ts).
const BLOCKER_SECTION:Record<string,string>={
  missing_formula:"formule",unmapped_formula_unit:"formule",unmapped_material_unit:"formule",unverified_linear_material:"formule",unverified_reference_scaling:"formule",material_not_registrable:"formule",
  unbound_required_parameter:"parameters",unmapped_parameter_unit:"parameters",unverified_linear_parameter:"parameters",binding_field_changed:"parameters",binding_parameter_inconsistent:"parameters",
  execution_option_invalid:"keuzes",equipment_class_unverified:"middelen",equipment_capacity_unverified:"middelen",qualification_changed:"middelen",
  missing_lot_rule:"lot",lot_formation_invalid:"lot",lot_parameter_scale_invalid:"lot",lot_parameter_scale_missing:"lot",lot_parameter_scale_unsupported:"lot",lot_material_scaling_unsupported:"lot",lot_material_scale_missing:"lot",lot_material_scale_invalid:"lot",complex_scaling_unproven:"schaling",
};
const PROCEDURE_BLOCKERS=new Set(["missing_root","lot_dependency_order","empty_procedure_branch","unbound_required_phase","binding_step_changed","binding_step_not_in_route",
  "binding_step_repeated_unsupported","binding_level_unknown","no_batch_phase"]);

const LOAD_CONTENT="Receptinhoud laden / vernieuwen";
/** De kleinste omgeving rond de knop met de receptinhoud van dezelfde revisie (een kaart kan meer revisies tonen). */
function revisionScope(from:HTMLElement){
  let el:HTMLElement|null=from.parentElement;
  while(el&&![...el.querySelectorAll("button")].some(b=>b.textContent===LOAD_CONTENT))el=el.parentElement;
  return el;
}
/** Opent het juiste onderdeel in dezelfde revisie; laadt de receptinhoud zo nodig eerst. */
async function goToSection(from:HTMLElement,key:string){
  const card=revisionScope(from);
  if(!card)return;
  const find=()=>card.querySelector<HTMLDetailsElement>(`details[data-record-key='section:${key}']`);
  if(!find()){
    const load=[...card.querySelectorAll<HTMLButtonElement>("button")].find(b=>b.textContent===LOAD_CONTENT);
    load?.click();
    for(let i=0;i<50&&!find();i++)await new Promise(r=>setTimeout(r,100));
  }
  const target=find();
  if(!target)return;
  target.open=true;target.scrollIntoView({block:"start"});target.querySelector("summary")?.focus();
}
function goToProcedure(from:HTMLElement){
  const card=revisionScope(from);
  const pane=[...(card?.querySelectorAll<HTMLElement>("section.engineering-paneel")??[])].find(p=>p.querySelector("h3")?.textContent==="Procedure en afhankelijkheden");
  pane?.scrollIntoView({block:"start"});pane?.querySelector<HTMLButtonElement>("button")?.focus();
}

export function validationResult(v:RecipeValidation){
  const valid=v.content_valid&&v.blockers.length===0;
  return h("div",{role:"status"},h("p",{class:valid?"sub":"foutmelding"},valid?"Geen inhoudelijke blokkades volgens de server. Dit is geen vrijgave.":"Inhoudelijke vrijgave geblokkeerd."),
    ...v.blockers.map(b=>{
      const section=BLOCKER_SECTION[b.code];
      const go=section?h("button",{type:"button",class:"knop knop-klein",onclick:(e:Event)=>void goToSection(e.currentTarget as HTMLElement,section)},"Naar het onderdeel")
        :PROCEDURE_BLOCKERS.has(b.code)?h("button",{type:"button",class:"knop knop-klein",onclick:(e:Event)=>goToProcedure(e.currentTarget as HTMLElement)},"Naar de procedure"):null;
      return h("div",{},h("p",{},h("strong",{},b.detail)),h("p",{class:"sub"},b.code+" · record "+b.record_id),go);
    }));
}
