// 113.5a–c: MOC, comparison and confirmed review submission. No release action.
import { h, melding, formatDateTime } from "../../../gedeeld/ui";
import { haal, stuur, magReceptconcept } from "../basis";
import { type RecipeValidation, reviewDomains, validationResult } from "./moc-presentatie";
import type { RecipeParts } from "./recipe-parts";
import { disclosure } from "../../../gedeeld/ui";

interface Version {id:string;revision:number;name:string;lifecycle_status:string}
interface Request {id:string;baseline_version_id:string|null;change_kind:"initial"|"revision";reason:string;impact_description:string;created_by:string;created_at:string}
type Area="header"|"procedure"|"parameters"|"formula"|"materials"|"equipment"|"personnel"|"instructions"|"quality"|"lot"|"scaling"|"other";
interface Impact {id:string;request_id:string;area:Area;explanation:string}
interface ReviewRequirements {matrix_version:number;recipe_version_id:string;change_no:number;baseline_version_id:string|null;baseline_change_no:number|null;impact_areas:string[];required_reviews:string[]}
interface ComparisonIndex {recipe_version_id:string;change_no:number;baseline_version_id:string|null;baseline_change_no:number|null;differences:{area:string;entity:string;item_key:string;change:"added"|"removed"|"changed"}[]}

const changeLabels:Record<string,string>={added:"Toegevoegd",removed:"Verwijderd",changed:"Gewijzigd"};
interface Moc {change_no:number;lifecycle_status:string;request:Request|null;impacts:Impact[];labels?:Record<string,string>}
const areas:Record<Area,string>={header:"Naam en beschrijving",procedure:"Stappen",parameters:"Metingen en grenzen",formula:"Hoeveelheden",materials:"Materialen",equipment:"Middelen",personnel:"Mensen",instructions:"Instructies",quality:"Kwaliteit",lot:"Lot",scaling:"Rekenregels",other:"Overig"};
/** Onderdelen die alleen de server noemt. */
const DERIVED_AREAS:Record<string,string>={execution:"Koppeling met processtappen en invoervelden"};
const field=(name:string,control:Node)=>h("label",{},name,control);
const textarea=(value="")=>h("textarea",{required:true,maxlength:10000,rows:4},value);

export function mocPane(version:Version,versions:Version[],current:()=>boolean,refresh:()=>Promise<void>,parts:RecipeParts) {
  const base="/recipes/versions/"+encodeURIComponent(version.id)+"/moc";
  const pane=h("div",{});
  let generation=0,busy=false;
  async function load(){
    const g=++generation,active=()=>current()&&g===generation;
    if(!active())return;
    pane.replaceChildren(h("p",{class:"sub"},"Wijziging ophalen…"));
    try{
      const data=await haal<Moc>(base);
      if(!active())return;
      const editable=data.lifecycle_status==="draft"&&magReceptconcept();
      const error=h("p",{class:"foutmelding",role:"alert"});
      const earlier=versions.filter(v=>v.revision<version.revision&&v.id!==version.id);
      const label=(id:string)=>{const v=versions.find(v=>v.id===id);return v?"revisie "+v.revision:id;};
      async function mutate(method:string,path:string,body?:object){
        if(!active()||busy||!editable||!magReceptconcept())return;
        busy=true;error.textContent="";
        try{await stuur(method,path,body);}
        catch(e){if(active())error.textContent=(e as Error).message;return;}
        finally{busy=false;}
        if(!active())return;
        melding("Wijziging opgeslagen","ok");
        await refresh();
      }
      function form(title:string,fields:Node[],submit:()=>Promise<void>){
        return h("details",{class:"engineering-details"},h("summary",{},title),h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
          e.preventDefault();if(!active()||busy||!editable)return;
          try{await submit();}catch(e){if(active())error.textContent=(e as Error).message;}
        }},fields,h("button",{class:"knop knop-hoofd",type:"submit"},"Opslaan")));
      }
      function requestForm(r?:Request){
        const reason=textarea(r?.reason),impact=textarea(r?.impact_description);
        const baseline=h("select",{required:true},h("option",{value:""},"Kies een eerdere revisie"),earlier.map(v=>h("option",{value:v.id},label(v.id))));
        const fields:Node[]=[field("Waarom deze revisie?",reason),field("Wat zijn de gevolgen?",impact)];
        if(!r&&version.revision>1)fields.unshift(field("Vergelijken met (ligt daarna vast)",baseline));
        return form(r?"Reden en gevolgen wijzigen":"Reden en gevolgen vastleggen",fields,async()=>{
          if(!reason.value.trim()||!impact.value.trim())throw Error("Vul de reden en de gevolgen in.");
          const common={expected_change_no:data.change_no,reason:reason.value.trim(),impact_description:impact.value.trim()};
          if(r){await mutate("PATCH",base+"/"+encodeURIComponent(r.id),common);return;}
          if(version.revision!==1&&!earlier.some(v=>v.id===baseline.value))throw Error("Kies een eerdere revisie van dit recept.");
          if(!window.confirm("Vastleggen? De revisie waarmee je vergelijkt, kun je daarna niet meer wijzigen."))return;
          await mutate("POST",base,{...common,baseline_version_id:version.revision===1?null:baseline.value});
        });
      }
      function impactForm(r:Request,i?:Impact){
        const available=(Object.keys(areas) as Area[]).filter(a=>!data.impacts.some(x=>x.id!==i?.id&&x.area===a));
        const area=h("select",{required:true},h("option",{value:""},"Kies een onderdeel"),available.map(a=>h("option",{value:a,selected:a===i?.area},areas[a])));
        const explanation=textarea(i?.explanation);
        return form(i?"Toelichting wijzigen":"Toelichting toevoegen",[field("Onderdeel",area),field("Toelichting",explanation)],async()=>{
          if(!available.some(a=>a===area.value)||!explanation.value.trim())throw Error("Kies een onderdeel en vul een toelichting in.");
          await mutate(i?"PATCH":"POST",base+"/impacts"+(i?"/"+encodeURIComponent(i.id):""),{expected_change_no:data.change_no,request_id:r.id,area:area.value,explanation:explanation.value.trim()});
        });
      }
      function submissionForm(matrix:ReviewRequirements){
        const password=h("input",{type:"password",required:true,maxlength:1024,autocomplete:"current-password"});
        const confirmation=h("input",{type:"checkbox",required:true});
        const button=h("button",{class:"knop knop-hoofd",type:"submit"},"Indienen");
        const localError=h("p",{class:"foutmelding",role:"alert"});
        return h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
          e.preventDefault();
          if(!active()||busy||!editable||!magReceptconcept()||!confirmation.checked)return;
          const secret=password.value;password.value="";
          if(!secret)return;
          busy=true;button.disabled=true;localError.textContent="";
          try{
            await stuur("POST",base.replace(/\/moc$/,"")+"/reviews",{expected_change_no:matrix.change_no,expected_baseline_change_no:matrix.baseline_change_no,password:secret});
          }catch(e){if(active())localError.textContent=(e as Error).message;return;}
          finally{busy=false;button.disabled=false;password.value="";}
          if(active()){melding("Recept ingediend ter beoordeling","ok");await refresh();}
        }},h("h3",{},"Indienen ter beoordeling"),
          h("p",{class:"sub"},"De inhoud ligt dan vast voor de beoordelaars. Wijst iemand het recept af, dan wordt het weer een concept."),
          field("Ik heb de verschillen gecontroleerd",confirmation),
          field("Je wachtwoord (bevestiging)",password),localError,button);
      }
      async function preflight(){
        const v=await haal<RecipeValidation>(base.replace(/\/moc$/,"")+"/release-validation");
        if(v.recipe_version_id!==version.id||v.change_no!==data.change_no||v.lifecycle_status!=="draft")throw Error("Het concept is intussen gewijzigd. Laad de pagina opnieuw.");
        return v;
      }
      /** Verschillen met de vorige revisie en wie moet beoordelen. */
      async function comparison(r:Request){
        const [raw,matrix]=await Promise.all([haal<{comparison_text:string}>(base+"/comparison"),haal<ReviewRequirements>(base.replace(/\/moc$/,"")+"/review-requirements")]);
        // Parse only the index and bounded integer counters for navigation.
        // Never render parsed numeric recipe content: the original JSON text is authoritative.
        const index=JSON.parse(raw.comparison_text) as ComparisonIndex;
        if(index.recipe_version_id!==version.id||matrix.recipe_version_id!==version.id||
          index.change_no!==data.change_no||matrix.change_no!==data.change_no||
          index.baseline_version_id!==r.baseline_version_id||matrix.baseline_version_id!==r.baseline_version_id||
          index.baseline_change_no!==matrix.baseline_change_no)throw Error("Het recept is intussen gewijzigd. Laad de pagina opnieuw.");
        return {raw:raw.comparison_text,index,matrix};
      }
      const areaName=(code:string)=>areas[code as Area]??DERIVED_AREAS[code]??code;
      function comparisonView(r:Request,{raw,index}:Awaited<ReturnType<typeof comparison>>){
        const grouped=[...new Set([...data.impacts.map(x=>x.area as string),...index.differences.map(x=>x.area)])];
        const count=(a:string,k:string)=>index.differences.filter(x=>x.area===a&&x.change===k).length;
        return h("div",{},h("h3",{},r.baseline_version_id?"Verschillen met "+label(r.baseline_version_id):"Eerste revisie van dit recept"),
          grouped.length?h("table",{class:"tabel compact comparison-table"},h("thead",{},h("tr",{},["Onderdeel",...Object.values(changeLabels),"Toelichting"].map((x,i)=>h("th",{scope:"col",class:i>0&&i<4?"rechts":undefined},x)))),
            h("tbody",{},grouped.map(a=>h("tr",{},h("td",{},h("strong",{},areaName(a))),Object.keys(changeLabels).map(k=>h("td",{class:"rechts"},count(a,k)||"")),
              h("td",{},data.impacts.find(x=>x.area===a)?.explanation??(editable?h("span",{class:"attention-text"},"Nog geen toelichting"):"")))))):h("p",{class:"leeg"},"Geen verschillen."),
          disclosure("Technische gegevens",h("ul",{},index.differences.map(x=>h("li",{},areaName(x.area)+": "+(changeLabels[x.change]??x.change).toLocaleLowerCase("nl")+" "+x.entity+" "+x.item_key))),
            h("pre",{style:"white-space:pre-wrap;overflow-wrap:anywhere"},raw)));
      }
      const r=data.request;
      const [checked,compared]=await Promise.all([editable?preflight():null,r?comparison(r):null]);
      if(!active())return;
      const blocked=checked&&(!checked.content_valid||checked.blockers.length>0);
      const required=compared?.matrix.required_reviews.map(d=>reviewDomains[d]??d)??[];
      parts.report([{key:"moc",title:editable?"Controleren en indienen":"Reden en verschillen",text:compared?compared.index.differences.length+" "+(compared.index.differences.length===1?"verschil":"verschillen"):"reden nog niet ingevuld",
        warnings:[...(editable&&!r?["Reden ontbreekt"]:[]),...(blocked?[checked.blockers.length+" "+(checked.blockers.length===1?"punt houdt":"punten houden")+" de vrijgave tegen"]:[])]}]);
      pane.replaceChildren(
        ...(checked?[h("h3",{},"Wat houdt de vrijgave nog tegen?"),validationResult(checked,parts)]:[]),
        ...(r?[h("h3",{},"Reden en gevolgen"),h("p",{},r.reason),h("p",{},r.impact_description),
          h("p",{class:"sub"},"Vastgelegd door "+(data.labels?.[r.created_by]??"onbekende gebruiker")+" op "+formatDateTime(r.created_at)),
          editable?requestForm(r):h("span",{}),comparisonView(r,compared!),
          ...(editable?data.impacts.map(i=>h("details",{},h("summary",{},"Toelichting bij "+areas[i.area].toLocaleLowerCase("nl")),h("p",{},i.explanation),impactForm(r,i),
            h("button",{type:"button",class:"knop knop-klein",onclick:async()=>{
              if(active()&&window.confirm("Deze toelichting verwijderen?"))await mutate("DELETE",base+"/impacts/"+encodeURIComponent(i.id)+"?expected_change_no="+data.change_no);
            }},"Verwijderen"))):[]),
          ...(editable&&data.impacts.length<Object.keys(areas).length?[impactForm(r)]:[]),
          h("p",{},"Beoordeling nodig van: ",h("strong",{},required.join(", ")||"niemand"),"."),
          ...(editable&&compared?[submissionForm(compared.matrix)]:[])]
          :[h("h3",{},"Reden en gevolgen"),h("p",{class:"leeg"},editable?"Leg eerst vast waarom deze revisie er komt. Daarna kun je het recept indienen.":"Niet vastgelegd."),
            ...(editable&&(version.revision===1||earlier.length)?[requestForm()]:[])]),error);
    }catch(e){if(active())pane.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
  }
  void load();
  return parts.view("moc",version.lifecycle_status==="draft"?"Controleren en indienen":"Reden en verschillen",pane);
}
