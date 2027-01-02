import { h } from "../../../gedeeld/ui";
import type { RecipeParts } from "./recipe-parts";

export interface RecipeValidation {recipe_version_id:string;change_no:number;lifecycle_status:string;content_valid:boolean;blockers:{code:string;record_id:string;detail:string;subject?:string|null}[]}
export const reviewDomains:Record<string,string>={engineering:"Engineering",production:"Productie",quality:"Kwaliteit"};
const responsibilities:Record<string,string>={
  engineering:"kan het technisch, en kloppen de stappen, metingen, hoeveelheden en middelen?",
  production:"is het op de werkvloer uit te voeren, met duidelijke instructies en genoeg mensen en middelen?",
  quality:"kloppen de specificaties en controles, en blijft het product goed?"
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
  if(row.newer_round_no)return "Vervangen door ronde "+row.newer_round_no+".";
  if((row.rejected_domains??[]).length)return "Afgewezen. De engineer past het recept aan en dient het opnieuw in.";
  if(row.lifecycle_status==="in_review"){
    const pending=row.required_reviews.filter(d=>!row.approved_domains.includes(d));
    const mine=row.my_pending_domains.filter(d=>pending.includes(d));
    return (mine.length?"Jij beoordeelt namens "+mine.map(domain).join(", ")+".":"Wacht op "+(pending.map(domain).join(", ")||"een besluit")+". Jij kunt deze ronde niet beoordelen: je hebt eraan meegewerkt, je hebt al besloten of je gaat er niet over.");
  }
  if(row.lifecycle_status==="approved")return "Iedereen heeft goedgekeurd. Het recept moet nog worden vrijgegeven.";
  if(row.lifecycle_status==="draft")return "Weer een concept.";
  return "";
}
export function reviewRejectionReasons(row:ReviewInboxRow,dossier:ReviewReasonEvidence):string[] {
  if(dossier.round.id!==row.round_id||dossier.round.recipe_version_id!==row.recipe_version_id||
     dossier.round.round_no!==row.round_no||dossier.round.change_no!==row.change_no||
     dossier.lifecycle_status!==row.lifecycle_status)throw Error("Beoordelingsronde gewijzigd. Laad de pagina opnieuw.");
  const rejected=dossier.decisions.filter(d=>d.decision==="reject");
  const expected=row.rejected_domains??[];
  if(rejected.length!==expected.length||!expected.every(d=>rejected.some(x=>x.domain===d)))
    throw Error("Besluitstand gewijzigd. Laad de pagina opnieuw.");
  return rejected.map(d=>(reviewDomains[d.domain]??"Onbekend domein")+": "+d.reason);
}
/** Waar deze beoordelaar op let. */
export const responsibilityFor=(domain:string)=>(reviewDomains[domain]??domain)+": "+(responsibilities[domain]??"volg de afgesproken werkwijze.");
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

export function validationResult(v:RecipeValidation,parts?:RecipeParts){
  const valid=v.content_valid&&v.blockers.length===0;
  return h("div",{role:"status"},h("p",{class:valid?"sub":"foutmelding"},valid?"✓ Niets. De inhoud is compleet.":"Zo kan het recept nog niet worden vrijgegeven."),
    ...v.blockers.map(b=>{
      const section=BLOCKER_SECTION[b.code];
      const target=section??(PROCEDURE_BLOCKERS.has(b.code)?"procedure":null);
      const go=target&&parts?h("button",{type:"button",class:"knop knop-klein",onclick:()=>parts.select(target,true)},"Naar het onderdeel"):null;
      // W07-UX09: het onderdeel bij naam; de technische code en record-ID staan ingeklapt onderaan.
      return h("div",{class:"release-blocker","data-blocker-code":b.code},h("p",{},h("strong",{},b.detail)),
        b.subject?h("p",{class:"sub"},"Onderdeel: "+b.subject):null,go);
    }),
    v.blockers.length?h("details",{class:"technical-details"},h("summary",{},"Technische gegevens"),
      h("ul",{},...v.blockers.map(b=>h("li",{},b.code+" · "+b.record_id)))):null);
}

// W07-UX10: leesbaar overzicht van de vastgezette receptinhoud. Alleen tekst uit de servertekst;
// getallen blijven exact zoals de server ze schreef (JSON.parse met bron, waar de browser dat kan).
const SNAPSHOT_SECTIONS:Record<string,string>={header:"Naam en beschrijving",recipe_change_request:"Reden en gevolgen",recipe_change_impact:"Toelichting per onderdeel",recipe_procedural_element:"Stappen",recipe_dependency:"Pas na iets anders",
  recipe_parameter:"Metingen",recipe_parameter_limit:"Grenzen",recipe_formula:"Referentiehoeveelheid",recipe_material_requirement:"Materialen",
  recipe_equipment_requirement:"Middelen",recipe_personnel_requirement:"Mensen",recipe_instruction:"Werkinstructies",
  recipe_instruction_adjustment:"Aanpasbare instructies",recipe_specification_link:"Specificaties",recipe_lot_rule:"Aantal batches per lot",
  recipe_compatibility_rule:"Niet samen in één lot",recipe_scaling_rule:"Rekenregels",recipe_scaling_input:"Rekenregels: wat erin staat",
  recipe_scaling_binding:"Rekenregels: waarvoor",recipe_scaling_expression:"Rekenregels: formules",recipe_step_binding:"Processtap per receptfase",
  recipe_parameter_binding:"Invoerveld per meting",recipe_execution_option:"Keuzes tijdens het werk",recipe_lot_formation:"Samenvoegen tot lot",
  recipe_direct_lot:"Rechtstreeks een lot, zonder batches",recipe_lot_parameter_scale:"Hoe grenzen met het lot meeschalen",recipe_lot_material_scale:"Hoe materialen met het lot meeschalen"};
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
  if(!current||typeof current!=="object")return h("p",{class:"sub"},"Geen leesbaar overzicht beschikbaar; zie Technische gegevens.");
  const rows=(x:Record<string,unknown>)=>Object.entries(x).filter(([k])=>!HIDDEN_FIELD.test(k))
    .map(([k,v])=>h("div",{},h("dt",{},SNAPSHOT_FIELDS[k]??k),h("dd",{},fieldValue(v))));
  return h("div",{class:"snapshot-overview"},
    // Vaste volgorde: zoals in SNAPSHOT_SECTIONS, onbekende onderdelen achteraan.
    ...Object.entries(current).sort(([a],[b])=>{
      const order=Object.keys(SNAPSHOT_SECTIONS),ia=order.indexOf(a),ib=order.indexOf(b);
      return (ia<0?order.length:ia)-(ib<0?order.length:ib)||a.localeCompare(b);
    }).filter(([,value])=>!Array.isArray(value)||value.length>0).map(([key,value])=>{
      const label=SNAPSHOT_SECTIONS[key]??key;
      if(Array.isArray(value)){
        return h("details",{},h("summary",{},label+" ("+value.length+")"),
          value.length?h("ul",{},...value.map((x,i)=>h("li",{},h("strong",{},itemTitle(x as Record<string,unknown>,i)),
            h("dl",{class:"snapshot-fields"},...rows(x as Record<string,unknown>))))):h("p",{class:"leeg"},"Geen."));
      }
      return value&&typeof value==="object"?h("details",{},h("summary",{},label),h("dl",{class:"snapshot-fields"},...rows(value as Record<string,unknown>))):null;
    }));
}
