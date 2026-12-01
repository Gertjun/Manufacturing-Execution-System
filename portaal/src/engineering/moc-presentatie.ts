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
export function validationResult(v:RecipeValidation){
  const valid=v.content_valid&&v.blockers.length===0;
  return h("div",{role:"status"},h("p",{class:valid?"sub":"foutmelding"},valid?"Geen inhoudelijke blokkades volgens de server. Dit is geen vrijgave.":"Inhoudelijke vrijgave geblokkeerd."),
    ...v.blockers.map(b=>h("div",{},h("p",{},h("strong",{},b.detail)),h("p",{class:"sub"},b.code+" · record "+b.record_id))));
}
