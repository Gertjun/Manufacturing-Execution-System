import { h } from "../../../gedeeld/ui";

export interface RecipeValidation {recipe_version_id:string;change_no:number;lifecycle_status:string;content_valid:boolean;blockers:{code:string;record_id:string;detail:string;subject?:string|null}[]}
export const reviewDomains:Record<string,string>={engineering:"Engineering",production:"Productie",quality:"Kwaliteit"};
const responsibilities:Record<string,string>={
  engineering:"Beoordeel technische uitvoerbaarheid, procesparameters, receptstructuur, schaling en middelenvereisten.",
  production:"Beoordeel praktische uitvoerbaarheid, werkinstructies, inzet van personeel en middelen en gevolgen voor de productie.",
  quality:"Beoordeel productspecificaties, kwaliteitscontroles, acceptatiecriteria en gevolgen voor productkwaliteit."
};
/** Read-only projection of an existing review round. Personal tasks come only from the server inbox. */
export interface ReviewInboxRow {
  recipe_version_id:string; round_id:string; round_no:number; change_no:number; lifecycle_status:string;
  required_reviews:string[]; approved_domains:string[]; my_pending_domains:string[];
  rejected_domains?:string[]; newer_round_no?:number|null;
}
export interface ReviewReasonEvidence {
  round:{id:string;recipe_version_id:string;round_no:number;change_no:number};
  lifecycle_status:string; is_current:boolean;
  decisions:{domain:string;decision:"approve"|"reject";reason:string}[];
}
export function reviewTaskSummary(row:ReviewInboxRow):string {
  const domain=(d:string)=>reviewDomains[d]??"Onbekend domein";
  if(row.newer_round_no)return "Historische ronde – vervangen door ronde "+row.newer_round_no+". Geen nieuwe beoordeling in deze ronde.";
  if((row.rejected_domains??[]).length)return "Afgewezen – de receptbeheerder verwerkt de onderbouwing in het concept.";
  if(row.lifecycle_status==="in_review"){
    const pending=row.required_reviews.filter(d=>!row.approved_domains.includes(d));
    const mine=row.my_pending_domains.filter(d=>pending.includes(d));
    return "Aan de beurt: "+(pending.map(domain).join(", ")||"geen open domein volgens het overzicht")+". "
      +(mine.length?"Jouw beoordelingsactie: "+mine.map(domain).join(", ")+".":"Geen persoonlijke beoordelingsactie beschikbaar. Onafhankelijkheid, eerdere besluiten en actuele bevoegdheid bepalen wie mag beoordelen.");
  }
  if(row.lifecycle_status==="approved")return "Alle vereiste beoordelingen afgerond. Formele vrijgave is een afzonderlijke actie na servervalidatie.";
  if(row.lifecycle_status==="draft")return "Concept – geen lopende beoordelingsactie.";
  return "Geen nieuwe beoordelingsactie voor deze ronde.";
}
export function reviewRejectionReasons(row:ReviewInboxRow,dossier:ReviewReasonEvidence):string[] {
  if(dossier.round.id!==row.round_id||dossier.round.recipe_version_id!==row.recipe_version_id||
     dossier.round.round_no!==row.round_no||dossier.round.change_no!==row.change_no||
     dossier.lifecycle_status!==row.lifecycle_status)throw Error("Beoordelingsronde gewijzigd. Vernieuw het productoverzicht.");
  const rejected=dossier.decisions.filter(d=>d.decision==="reject");
  const expected=row.rejected_domains??[];
  if(rejected.length!==expected.length||!expected.every(d=>rejected.some(x=>x.domain===d)))
    throw Error("Besluitstand gewijzigd. Vernieuw het productoverzicht.");
  return rejected.map(d=>(reviewDomains[d.domain]??"Onbekend domein")+": "+d.reason);
}
export function reviewResponsibilities(domains:string[]){
  return h("ul",{},...domains.map(d=>h("li",{},h("strong",{},reviewDomains[d]??d)," — "+(responsibilities[d]??"Raadpleeg de geldende beoordelingsprocedure."))));
}
// W46-02-H: welke vrijgaveblokkade bij welk onderdeel van de receptinhoud hoort (secties in inhoud.ts).
const BLOCKER_SECTION:Record<string,string>={
  missing_formula:"formule",unmapped_formula_unit:"formule",unmapped_material_unit:"formule",unverified_linear_material:"formule",unverified_reference_scaling:"formule",material_not_registrable:"formule",material_without_phase:"formule",material_repeated_in_phase:"formule",material_unit_mismatch:"formule",
  unbound_required_parameter:"parameters",field_limit_missing:"parameters",unmapped_parameter_unit:"parameters",unverified_linear_parameter:"parameters",binding_field_changed:"parameters",binding_parameter_inconsistent:"parameters",
  execution_option_invalid:"keuzes",equipment_class_unverified:"middelen",equipment_capacity_unverified:"middelen",qualification_changed:"middelen",
  direct_lot_formation:"lot",direct_lot_batch_basis:"lot",direct_lot_quantity_basis:"lot",direct_lot_quantity_unit:"formule",direct_lot_quantity_value:"lot",
  missing_lot_rule:"lot",lot_formation_invalid:"lot",lot_parameter_scale_invalid:"lot",lot_parameter_scale_missing:"lot",lot_parameter_scale_unsupported:"lot",lot_material_scaling_unsupported:"lot",lot_material_scale_missing:"lot",lot_material_scale_invalid:"lot",complex_scaling_unproven:"schaling",
};
const PROCEDURE_BLOCKERS=new Set(["missing_root","lot_dependency_order","empty_procedure_branch","unbound_required_phase","binding_step_changed","binding_step_not_in_route",
  "binding_step_repeated_unsupported","binding_level_unknown","no_batch_phase","batch_phase_after_lot","direct_lot_forming_step","direct_lot_no_required_phase"]);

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
      // W07-UX09: het onderdeel bij naam; de technische code en record-ID staan ingeklapt onderaan.
      return h("div",{class:"release-blocker","data-blocker-code":b.code},h("p",{},h("strong",{},b.detail)),
        b.subject?h("p",{class:"sub"},"Onderdeel: "+b.subject):null,go);
    }),
    v.blockers.length?h("details",{class:"technical-details"},h("summary",{},"Technische gegevens"),
      h("ul",{},...v.blockers.map(b=>h("li",{},b.code+" · "+b.record_id)))):null);
}

// W07-UX10: leesbaar overzicht van de vastgezette receptinhoud. Alleen tekst uit de servertekst;
// getallen blijven exact zoals de server ze schreef (JSON.parse met bron, waar de browser dat kan).
const SNAPSHOT_SECTIONS:Record<string,string>={header:"Kop",recipe_change_request:"MOC-dossier",recipe_change_impact:"Impactgebieden",recipe_procedural_element:"Procedure",recipe_dependency:"Afhankelijkheden",
  recipe_parameter:"Parameters",recipe_parameter_limit:"Grenzen",recipe_formula:"Formule",recipe_material_requirement:"Materialen",
  recipe_equipment_requirement:"Middelen",recipe_personnel_requirement:"Personeel",recipe_instruction:"Werkinstructies",
  recipe_instruction_adjustment:"Instructieaanpassingen",recipe_specification_link:"Specificatiekoppelingen",recipe_lot_rule:"Lotnorm",
  recipe_compatibility_rule:"Compatibiliteit",recipe_scaling_rule:"Schaalregels",recipe_scaling_input:"Schaalinvoer",
  recipe_scaling_binding:"Schaaluitvoer",recipe_scaling_expression:"Schaalformules",recipe_step_binding:"Stapkoppelingen",
  recipe_parameter_binding:"Veldkoppelingen",recipe_execution_option:"Uitvoeringskeuzes",recipe_lot_formation:"Lotvorming",
  recipe_direct_lot:"Rechtstreeks een lot, zonder batches",recipe_lot_parameter_scale:"Lotgrenzen",recipe_lot_material_scale:"Lotmaterialen"};
const SNAPSHOT_FIELDS:Record<string,string>={name:"Naam",description:"Beschrijving",revision:"Revisie",kind:"Soort",production_mode:"Hoe ontstaat het lot",position:"Volgorde",
  unit:"Eenheid",data_type:"Gegevenstype",frequency:"Frequentie",required:"Verplicht",critical:"Kritisch",responsible_activity:"Wie meet",no_limit_reason:"Waarom geen grens",
  category:"Soort grens",target_value:"Doelwaarde",lower_value:"Ondergrens",upper_value:"Bovengrens",scaling:"Schaling",
  reference_quantity:"Referentiehoeveelheid",reference_unit:"Referentie-eenheid",direction:"Richting",quantity:"Hoeveelheid",
  equipment_class_code:"Middelklasse",required_count:"Aantal",minimum_capacity:"Minimale capaciteit",qualification_code:"Kwalificatie",
  qualification_description:"Kwalificatie",instruction_text:"Tekst",confirmation_required:"Bevestigen verplicht",
  nominal_batch_count:"Batches per lot",deviation_approval_required:"Afwijking vraagt goedkeuring",deviation_reason_required:"Afwijking vraagt reden",
  processtap_code:"Processtap",processtap_naam:"Processtapnaam",execution_level:"Niveau",veld_code:"Invoerveld",veld_naam:"Veldnaam",
  veld_eenheid:"Veldeenheid",rule_kind:"Soort regel",basis:"Grondslag",reference_mass:"Referentiemassa",aggregation:"Optelling",
  tolerance_lower:"Tolerantie onder",tolerance_upper:"Tolerantie boven",process_lower:"Procesgrens onder",process_upper:"Procesgrens boven",
  source_kind:"Bron",constant_value:"Vaste waarde",reason:"Reden",parent_kind:"Onderdeel van",element_kind:"Soort onderdeel",
  change_kind:"Soort wijziging",impact_description:"Algemene impact",area:"Gebied",explanation:"Toelichting",
  material_property_kind:"Materiaaleigenschap",equipment_property:"Middeleigenschap",applicability:"Toepasbaarheid",
  source_reference:"Bronvermelding",veld_soort:"Veldsoort",veld_decimalen:"Decimalen"};
const HIDDEN_FIELD=/(^id$|_id$|^recipe_version_id$|^created_|^change_no$|^tokens$|^code$)/;
function parseExact(text:string):unknown{
  // Chrome/Edge geven de brontekst van een getal mee; dan blijft "1.10" ook "1.10".
  return JSON.parse(text,function(this:unknown,_key:string,value:unknown,context?:{source?:string}){
    return typeof value==="number"&&context?.source?context.source:value;
  } as (this:unknown,key:string,value:unknown)=>unknown);
}
const SNAPSHOT_VALUES:Record<string,string>={procedure:"procedure",unit_procedure:"deelprocedure",operation:"bewerking",phase:"receptfase",
  target:"doelwaarde",operating_tolerance:"tolerantie",process_limit:"procesgrens",specification_limit:"specificatiegrens",
  statistical_control_limit:"regelkaartgrens",decimal:"getal",integer:"geheel getal",text:"tekst",boolean:"ja/nee",
  input:"invoer",output:"uitvoer",fixed:"vast",linear:"lineair",batch:"batch",lot:"lot",batch_count:"per aantal batches",direct_lot:"rechtstreeks een lot",lot_quantity:"met de lothoeveelheid mee",
  measured_mass:"naar gemeten massa",initial:"initiële definitie",revision:"nieuwe revisie",sum_participating_batches:"som van de batches",single_lot_attempt:"weging tijdens het lot"};
function fieldValue(v:unknown):string{
  if(typeof v==="string"&&SNAPSHOT_VALUES[v])return SNAPSHOT_VALUES[v];
  if(v===true)return "ja";
  if(v===false)return "nee";
  if(v===null||v===undefined||v==="")return "—";
  return typeof v==="object"?JSON.stringify(v):String(v);
}
function itemTitle(x:Record<string,unknown>,i:number):string{
  const code=x.code??x.processtap_code??x.veld_code;
  const name=x.name??x.processtap_naam??x.veld_naam;
  return code&&name&&code!==name?code+" — "+name:String(code??name??"Regel "+(i+1));
}
export function snapshotView(text:string){
  let data:{current?:Record<string,unknown>}|null=null;
  try{data=parseExact(text) as {current?:Record<string,unknown>};}catch{data=null;}
  const current=data?.current;
  if(!current||typeof current!=="object")return h("p",{class:"sub"},"Geen leesbaar overzicht beschikbaar; zie de server-JSON.");
  const rows=(x:Record<string,unknown>)=>Object.entries(x).filter(([k])=>!HIDDEN_FIELD.test(k))
    .map(([k,v])=>h("div",{},h("dt",{},SNAPSHOT_FIELDS[k]??k),h("dd",{},fieldValue(v))));
  return h("div",{class:"snapshot-overview"},
    // Vaste volgorde: zoals in SNAPSHOT_SECTIONS, onbekende onderdelen achteraan.
    ...Object.entries(current).sort(([a],[b])=>{
      const order=Object.keys(SNAPSHOT_SECTIONS),ia=order.indexOf(a),ib=order.indexOf(b);
      return (ia<0?order.length:ia)-(ib<0?order.length:ib)||a.localeCompare(b);
    }).map(([key,value])=>{
      const label=SNAPSHOT_SECTIONS[key]??key;
      if(Array.isArray(value)){
        return h("details",{},h("summary",{},label+" ("+value.length+")"),
          value.length?h("ul",{},...value.map((x,i)=>h("li",{},h("strong",{},itemTitle(x as Record<string,unknown>,i)),
            h("dl",{class:"snapshot-fields"},...rows(x as Record<string,unknown>))))):h("p",{class:"leeg"},"Geen."));
      }
      return value&&typeof value==="object"?h("details",{},h("summary",{},label),h("dl",{class:"snapshot-fields"},...rows(value as Record<string,unknown>))):null;
    }));
}
