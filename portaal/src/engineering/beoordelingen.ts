// 113.5c–d: personal review inbox, immutable evidence and confirmed decisions.
import { h, toon, vastHouden, melding, formatDateTime } from "../../../gedeeld/ui";
import { haal, stuur, sessie, magReceptbeoordeling, heeftRecht, rechten } from "../basis";
import { type RecipeValidation, reviewDomains, reviewResponsibilities, validationResult, snapshotView, reviewTaskSummary } from "./moc-presentatie";

interface Product {id:string;code:string;name:string;can_review:boolean}
interface Inbox {master_recipe_id:string;recipe_code:string;recipe_version_id:string;revision:number;lifecycle_status:string;round_id:string;round_no:number;change_no:number;name:string;required_reviews:string[];approved_domains:string[];my_pending_domains:string[];rejected_domains?:string[];newer_round_no?:number|null}
interface ReleaseRecord {id:string;master_recipe_id:string;recipe_version_id:string;round_id:string;effective_from:string;released_at:string;released_by:string;reason:string}
interface WithdrawalRecord {id:string;release_id:string;withdrawn_at:string;withdrawn_by:string;reason:string}

interface Dossier {round:{id:string;recipe_version_id:string;round_no:number;change_no:number;baseline_version_id:string|null;baseline_change_no:number|null;matrix_version:number;required_reviews:string[];contributors:string[];created_by:string;created_at:string;snapshot_text:string};lifecycle_status:string;is_current:boolean;decisions:{id:string;domain:string;decision:"approve"|"reject";reason:string;reviewer_id:string;decided_at:string}[];release:ReleaseRecord|null;withdrawal:WithdrawalRecord|null;labels?:Record<string,string>}

const statuses:Record<string,string>={draft:"Concept",in_review:"Ter beoordeling",approved:"Goedgekeurd",released:"Vrijgegeven",superseded:"Vervangen",withdrawn:"Ingetrokken"};
const name=(s:string)=>reviewDomains[s]??s;
// Bevinding 12/14 (Windows-hertest 6.1): de uitkomst van déze ronde, niet de huidige status van de revisie.
function roundOutcome(row:Inbox):string{
  const rejected=row.rejected_domains??[];
  if(rejected.length)return "Afgewezen door "+rejected.map(name).join(", ")+(row.newer_round_no?" · opnieuw ingediend als ronde "+row.newer_round_no:" · revisie terug naar concept");
  if(row.newer_round_no)return "Vervangen door ronde "+row.newer_round_no;
  return statuses[row.lifecycle_status]??row.lifecycle_status;
}
const field=(label:string,control:Node)=>h("label",{},label,control);

export async function beoordelingen(){
  const route=vastHouden(),token=sessie.token,hash=location.hash;
  const current=()=>route()&&sessie.token===token&&location.hash===hash&&magReceptbeoordeling();
  if(!current())return;
  toon(h("p",{class:"sub"},"Bevoegde producten ophalen…"));
  try{
    const products=(await haal<Product[]>("/recipes/products")).filter(p=>p.can_review);
    if(!current())return;
    const picker=h("select",{"aria-label":"Product"},h("option",{value:""},"Kies een product"),products.map(p=>h("option",{value:p.id},p.code+" — "+p.name)));
    const area=h("div",{});
    let generation=0,busy=false;
    async function load(){
      const id=picker.value,g=++generation;
      const active=()=>current()&&generation===g&&picker.value===id;
      if(!active())return;
      area.replaceChildren();
      if(!id)return;
      area.replaceChildren(h("p",{class:"sub"},"Beoordelingsrondes ophalen…"));
      try{
        const rows=await haal<Inbox[]>("/recipes/reviews?product_id="+encodeURIComponent(id));
        if(!active())return;
        function roundPane(row:Inbox){
          const detail=h("div",{});
          let reading=false;
          async function open(){
            if(!active()||busy||reading)return;
            reading=true;detail.replaceChildren(h("p",{class:"sub"},"Vastgezet dossier ophalen…"));
            try{
              const dossier=await haal<Dossier>("/recipes/reviews/"+encodeURIComponent(row.round_id));
              if(!active())return;
              const round=dossier.round;
              // W07-UX09: personen bij naam en revisies als "CODE revisie N"; onbekend blijft herkenbaar.
              const who=(id:string)=>dossier.labels?.[id]??"onbekende gebruiker";
              const version=(id:string)=>dossier.labels?.[id]??"een eerdere revisie";
              if(round.id!==row.round_id||round.recipe_version_id!==row.recipe_version_id||round.change_no!==row.change_no||dossier.lifecycle_status!==row.lifecycle_status)throw Error("Beoordelingsronde gewijzigd. Vernieuw het productoverzicht.");
              const pending=dossier.is_current&&dossier.lifecycle_status==="in_review"?row.my_pending_domains.filter(d=>round.required_reviews.includes(d)&&!dossier.decisions.some(x=>x.domain===d)):[];
              function decisionForm(){
                const domain=h("select",{required:true,"aria-label":"Beoordelingsdomein"},h("option",{value:""},"Kies bevoegd domein"),pending.map(d=>h("option",{value:d},name(d))));
                const decision=h("select",{required:true,"aria-label":"Besluit"},h("option",{value:""},"Kies besluit"),h("option",{value:"approve"},"Goedkeuren"),h("option",{value:"reject"},"Afwijzen"));
                const reason=h("textarea",{required:true,maxlength:10000,rows:4});
                const password=h("input",{type:"password",required:true,maxlength:1024,autocomplete:"current-password"});
                const checked=h("input",{type:"checkbox",required:true});
                const error=h("p",{class:"foutmelding",role:"alert"});
                const submit=h("button",{type:"submit",class:"knop knop-hoofd"},"Beoordeling bevestigen");
                return h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
                  e.preventDefault();if(!active()||busy||!checked.checked||!pending.includes(domain.value)||!["approve","reject"].includes(decision.value)||!reason.value.trim())return;
                  const secret=password.value;password.value="";
                  if(!secret)return;
                  busy=true;submit.disabled=true;error.textContent="";
                  try{await stuur("POST","/recipes/reviews/"+encodeURIComponent(round.id)+"/decisions",{expected_change_no:round.change_no,domain:domain.value,decision:decision.value,reason:reason.value.trim(),password:secret});}
                  catch(e){if(active())error.textContent=(e as Error).message;return;}
                  finally{busy=false;submit.disabled=false;password.value="";}
                  if(active()){melding("Persoonlijke beoordeling geregistreerd","ok");await load();}
                }},h("h5",{},"Onafhankelijke beoordeling"),field("Beoordelingsdomein",domain),field("Besluit",decision),field("Onderbouwing",reason),
                  field("Ik heb het vastgezette dossier beoordeeld",checked),field("Persoonlijk wachtwoord",password),error,submit);
              }
              function releasePane(){
                const section=h("section",{class:"engineering-paneel engineering-besluit"},h("h5",{},"Formele vrijgave en intrekking"));
                const product=products.find(p=>p.id===id);
                const permitted=(...permissions:string[])=>!!rechten()?.personal&&(heeftRecht(...permissions)||
                  !!rechten()?.products.some(p=>p.product===id&&permissions.includes(p.permission)));
                const rel=dossier.release, withdrawal=dossier.withdrawal;
                if(rel) {
                  section.append(h("p",{},"Vrijgegeven door "+who(rel.released_by)+" op "+formatDateTime(rel.released_at)+" · ingangsdatum "+formatDateTime(rel.effective_from)),
                    h("p",{},"Onderbouwing: "+rel.reason),
                    h("p",{class:"sub"},"Formele vrijgave betekent niet automatisch dat deze revisie nu effectief is."));
                }
                if(withdrawal) section.append(h("p",{},"Ingetrokken door "+who(withdrawal.withdrawn_by)+" op "+formatDateTime(withdrawal.withdrawn_at)),h("p",{},"Onderbouwing: "+withdrawal.reason));
                function action(withdraw:boolean){
                  const reason=h("textarea",{required:true,maxlength:10000,rows:4});
                  const password=h("input",{type:"password",required:true,maxlength:1024,autocomplete:"current-password"});
                  const checked=h("input",{type:"checkbox",required:true});
                  const mode=h("select",{required:true},h("option",{value:""},"Kies expliciet"),h("option",{value:"now"},"Direct bij servervrijgave"),h("option",{value:"future"},"Toekomstige ingangsdatum (UTC)"));
                  const date=h("input",{type:"datetime-local",disabled:true});
                  mode.addEventListener("change",()=>{date.disabled=mode.value!=="future";date.required=!date.disabled;date.value="";});
                  const error=h("p",{class:"foutmelding",role:"alert"});
                  const submit=h("button",{type:"submit",class:withdraw?"knop knop-gevaar":"knop knop-hoofd"},withdraw?"Intrekking bevestigen":"Formele vrijgave bevestigen");
                  return h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
                    e.preventDefault();
                    const secret=password.value;password.value="";
                    if(!active()||busy||!checked.checked||!reason.value.trim()||!secret)return;
                    if(!permitted(...(withdraw?["recipe.withdraw.engineering","recipe.withdraw.quality"]:["recipe.release"])))return;
                    let effective:string|null=null;
                    if(!withdraw){
                      if(mode.value==="future"){
                        const ms=Date.parse(date.value+"Z");
                        if(!Number.isFinite(ms)||ms<=Date.now()){error.textContent="Kies een toekomstige UTC-datum.";return;}
                        effective=new Date(ms).toISOString();
                      }else if(mode.value!=="now")return;
                    }
                    busy=true;submit.disabled=true;error.textContent="";
                    try{
                      if(withdraw&&rel)await stuur("POST","/recipes/releases/"+encodeURIComponent(rel.id)+"/withdrawals",{reason:reason.value.trim(),password:secret});
                      else if(!withdraw)await stuur("POST","/recipes/versions/"+encodeURIComponent(row.recipe_version_id)+"/releases",{round_id:round.id,expected_change_no:round.change_no,effective_from:effective,reason:reason.value.trim(),password:secret});
                    }catch(e){if(active())error.textContent=(e as Error).message;return;}
                    finally{busy=false;submit.disabled=false;password.value="";}
                    if(active()){melding(withdraw?"Intrekking geregistreerd":"Formele vrijgave geregistreerd","ok");await load();}
                  }},h("p",{class:"sub"},withdraw?"Intrekking is definitief; geen automatische terugval naar een oudere revisie.":"Goedkeuring is geen vrijgave. De server controleert alle vrijgavevoorwaarden opnieuw."),
                    withdraw?null:field("Ingangsdatum",mode),withdraw?null:field("Toekomstig tijdstip (UTC)",date),
                    field("Onderbouwing",reason),field("Ik bevestig dit formele besluit",checked),field("Persoonlijk wachtwoord",password),error,submit);
                }
                if(dossier.is_current&&dossier.lifecycle_status==="released"&&rel&&!withdrawal&&rel.round_id===round.id&&rel.recipe_version_id===row.recipe_version_id&&permitted("recipe.withdraw.engineering","recipe.withdraw.quality"))section.append(action(true));
                if(dossier.is_current&&dossier.lifecycle_status==="approved"&&!rel){
                  const result=h("div",{});
                  let checking=false;
                  const button=h("button",{type:"button",class:"knop",onclick:async()=>{
                    if(!active()||busy||checking)return;
                    checking=true;button.disabled=true;result.replaceChildren(h("p",{class:"sub"},"Vrijgavevalidatie ophalen…"));
                    try{
                      const v=await haal<RecipeValidation>("/recipes/versions/"+encodeURIComponent(row.recipe_version_id)+"/release-validation");
                      if(!active())return;
                      if(v.recipe_version_id!==row.recipe_version_id||v.change_no!==round.change_no||v.lifecycle_status!=="approved")throw Error("Revisie gewijzigd. Vernieuw het productoverzicht.");
                      result.replaceChildren(validationResult(v),
                        v.content_valid&&!v.blockers.length&&product&&permitted("recipe.release")?action(false):h("p",{class:"sub"},"Geen formele vrijgaveactie beschikbaar."));
                    }catch(e){if(active())result.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
                    finally{checking=false;button.disabled=false;}
                  }},"Vrijgavevalidatie laden / vernieuwen");
                  section.append(button,result);
                }
                return section;
              }
              // W07-UX10/11: eerst de actuele stand, dan de besluitenhistorie, dan de vastgezette inhoud.
              const decisionText=(d:{decision:string})=>d.decision==="approve"?"Goedgekeurd":"Afgewezen";
              const matrix=h("table",{class:"tabel compact review-matrix"},
                h("thead",{},h("tr",{},h("th",{},"Domein"),h("th",{},"Stand"),h("th",{},"Door"),h("th",{},"Moment"))),
                h("tbody",{},...round.required_reviews.map(domain=>{
                  const d=[...dossier.decisions].reverse().find(x=>x.domain===domain);
                  return h("tr",{},h("td",{},name(domain)),h("td",{},d?decisionText(d):"Nog te beoordelen"),
                    h("td",{},d?who(d.reviewer_id):"—"),h("td",{},d?formatDateTime(d.decided_at):"—"));
                })));
              const history=dossier.decisions.length?h("table",{class:"tabel compact decision-history"},
                h("thead",{},h("tr",{},h("th",{},"Moment"),h("th",{},"Domein"),h("th",{},"Besluit"),h("th",{},"Door"),h("th",{},"Onderbouwing"))),
                h("tbody",{},...dossier.decisions.map(d=>h("tr",{},h("td",{class:"kort"},formatDateTime(d.decided_at)),h("td",{},name(d.domain)),
                  h("td",{},decisionText(d)),h("td",{},who(d.reviewer_id)),h("td",{},d.reason)))))
                :h("p",{class:"leeg"},"Nog geen besluiten.");
              const technical=h("details",{class:"technical-details"},h("summary",{},"Technische gegevens"),h("ul",{},
                h("li",{},"Ronde-ID: "+round.id),h("li",{},"Wijzigingsteller: "+round.change_no+" · matrixversie "+round.matrix_version),
                dossier.release?h("li",{},"Vrijgave-ID: "+dossier.release.id):null,
                dossier.withdrawal?h("li",{},"Intrekkings-ID: "+dossier.withdrawal.id):null));
              detail.replaceChildren(
                h("div",{class:"dossier-status"+(dossier.is_current?"":" dossier-historical"),role:"status"},
                  h("strong",{},(dossier.is_current&&!row.newer_round_no&&!(row.rejected_domains??[]).length?(statuses[dossier.lifecycle_status]??dossier.lifecycle_status)+" · actuele ronde":roundOutcome(row)+" · historische ronde, niet meer actueel")),
                  h("span",{},"Ronde "+round.round_no+" · ingediend door "+who(round.created_by)+" op "+formatDateTime(round.created_at)),
                  h("span",{},round.baseline_version_id?"Vergeleken met "+version(round.baseline_version_id)+" (wijzigingsteller "+(round.baseline_change_no??"—")+")":"Initiële receptdefinitie, zonder referentierevisie"),
                  dossier.release?h("span",{},"Vrijgegeven door "+who(dossier.release.released_by)+" op "+formatDateTime(dossier.release.released_at)):null,
                  dossier.withdrawal?h("span",{},"Ingetrokken door "+who(dossier.withdrawal.withdrawn_by)+" op "+formatDateTime(dossier.withdrawal.withdrawn_at)):null),
                h("h5",{},"Beoordelingsmatrix"),h("div",{class:"tabel-kader"},matrix),reviewResponsibilities(round.required_reviews),
                h("h5",{},"Besluitenhistorie"),dossier.decisions.length?h("div",{class:"tabel-kader"},history):history,
                h("details",{},h("summary",{},"Bijdragers aan deze revisie ("+round.contributors.length+")"),h("ul",{},...round.contributors.map(x=>h("li",{},who(x))))),
                h("details",{},h("summary",{},"Vastgezette receptinhoud"),
                  h("p",{class:"sub"},"Precies wat ter beoordeling is ingediend, niet de huidige stamgegevens."),snapshotView(round.snapshot_text),
                  h("details",{},h("summary",{},"Exact vastgezet dossier (server-JSON)"),h("pre",{style:"white-space:pre-wrap;overflow-wrap:anywhere"},round.snapshot_text))),
                pending.length?decisionForm():h("p",{class:"sub"},!dossier.is_current?"Deze ronde is historisch of afgesloten. Er is geen nieuwe beoordeling mogelijk.":dossier.lifecycle_status!=="in_review"?"De revisie wacht niet op een onafhankelijk besluit. Goedkeuring is geen formele vrijgave.":"Geen actuele persoonlijke beoordelingsactie beschikbaar. "+reviewTaskSummary(row)),releasePane(),technical);
            }catch(e){if(active())detail.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
            finally{reading=false;}
          }
          return h("section",{class:"blok mes-kaart-structuur engineering-kaart"},h("h2",{},row.recipe_code+" · revisie "+row.revision+" — "+row.name),
            h("p",{class:"sub engineering-revisiestatus"+((row.rejected_domains??[]).length?" engineering-afgewezen":"")},roundOutcome(row)+" · ronde "+row.round_no),
            h("p",{},"Goedgekeurd: "+(row.approved_domains.map(name).join(", ")||"Geen")+" · Mijn openstaande domeinen: "+(row.my_pending_domains.map(name).join(", ")||"Geen")),
            h("p",{class:"review-task-summary"},reviewTaskSummary(row)),
            h("button",{type:"button",class:"knop",onclick:open},"Vastgezet dossier laden / vernieuwen"),detail);
        }
        area.replaceChildren(...rows.map(roundPane),...(rows.length?[]:[h("p",{class:"leeg"},"Geen beoordelingsrondes voor dit product.")]));
      }catch(e){if(active())area.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
    }
    picker.addEventListener("change",()=>void load());
    toon(h("div",{class:"kop"},h("div",{},h("h1",{},"Receptbeoordelingen"),h("p",{class:"sub"},"Recepten die een beoordeling of vrijgave nodig hebben, voor de producten waar jij over gaat.")),h("button",{type:"button",class:"knop",onclick:load},"Vernieuwen")),
      products.length?h("div",{class:"filters recipe-filters"},h("label",{class:"filter"},"Product",picker)):h("p",{class:"leeg"},"Geen producten met actuele beoordelingsleestoegang."),area);
  }catch(e){if(current())toon(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
}
