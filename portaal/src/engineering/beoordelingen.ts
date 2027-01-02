// 113.5c–d: personal review inbox, immutable evidence and confirmed decisions.
import { disclosure, h, laden, toon, vastHouden, melding, formatDateTime } from "../../../gedeeld/ui";
import { kop, tabel } from "../kwaliteit/schermen";
import { STATUS as statuses, domainList, loadCatalog, statusLabel, type Product, type Round } from "./catalog";
import { haal, stuur, sessie, magReceptbeoordeling, heeftRecht, rechten } from "../basis";
import { type RecipeValidation, reviewDomains, validationResult, responsibilityFor, snapshotView, reviewTaskSummary } from "./moc-presentatie";

interface ReleaseRecord {id:string;master_recipe_id:string;recipe_version_id:string;round_id:string;effective_from:string;released_at:string;released_by:string;reason:string}
interface WithdrawalRecord {id:string;release_id:string;withdrawn_at:string;withdrawn_by:string;reason:string}

interface Dossier {round:{id:string;recipe_version_id:string;round_no:number;change_no:number;baseline_version_id:string|null;baseline_change_no:number|null;matrix_version:number;required_reviews:string[];contributors:string[];created_by:string;created_at:string;snapshot_text:string};lifecycle_status:string;is_current:boolean;decisions:{id:string;domain:string;decision:"approve"|"reject";reason:string;reviewer_id:string;decided_at:string}[];release:ReleaseRecord|null;withdrawal:WithdrawalRecord|null;labels?:Record<string,string>}

const name=(s:string)=>reviewDomains[s]??s;
// Bevinding 12/14 (Windows-hertest 6.1): de uitkomst van déze ronde, niet de huidige status van de revisie.
function roundOutcome(row:Round):string{
  const rejected=row.rejected_domains??[];
  if(rejected.length)return "Afgewezen door "+domainList(rejected)+(row.newer_round_no?", opnieuw ingediend als ronde "+row.newer_round_no:"");
  if(row.newer_round_no)return "Vervangen door ronde "+row.newer_round_no;
  return statuses[row.lifecycle_status]??row.lifecycle_status;
}
const isClosed=(row:Round)=>!!row.newer_round_no||!!(row.rejected_domains??[]).length||!["in_review","approved"].includes(row.lifecycle_status);
const permitted=(product:string,...permissions:string[])=>!!rechten()?.personal&&(heeftRecht(...permissions)||
  !!rechten()?.products.some(p=>p.product===product&&permissions.includes(p.permission)));
/** Moet deze persoon nu zelf iets doen? */
export const needsMe=(product:string,row:Round)=>!isClosed(row)&&(row.lifecycle_status==="in_review"?row.my_pending_domains.some(d=>!row.approved_domains.includes(d)):permitted(product,"recipe.release"));
const field=(label:string,control:Node)=>h("label",{},label,control);

export async function beoordelingen(roundId?:string){
  const route=vastHouden(),token=sessie.token,hash=location.hash;
  const current=()=>route()&&sessie.token===token&&location.hash===hash&&magReceptbeoordeling();
  if(!current())return;
  toon(kop("Receptbeoordelingen"),laden());
  try{
    const catalog=await loadCatalog(p=>p.can_review);
    if(!current())return;
    const products=catalog.map(x=>x.product);
    const all=catalog.flatMap(g=>(g.rounds??[]).map(row=>({product:g.product,row})));
    const chosen=roundId?all.find(x=>x.row.round_id===roundId):undefined;
    if(!chosen){roundList(products,all,!!roundId);return;}
    const {product,row}=chosen,id=product.id;
    let busy=false;
    const active=current;
    const load=()=>beoordelingen(roundId);
    const detail=h("div",{class:"review-page"},h("p",{class:"sub"},"Beoordeling ophalen…"));
    let reading=false;
          async function open(){
            if(!active()||busy||reading)return;
            reading=true;
            try{
              const dossier=await haal<Dossier>("/recipes/reviews/"+encodeURIComponent(row.round_id));
              if(!active())return;
              const round=dossier.round;
              // W07-UX09: personen bij naam en revisies als "CODE revisie N"; onbekend blijft herkenbaar.
              const who=(id:string)=>dossier.labels?.[id]??"onbekende gebruiker";
              const version=(id:string)=>dossier.labels?.[id]??"een eerdere revisie";
              if(round.id!==row.round_id||round.recipe_version_id!==row.recipe_version_id||round.change_no!==row.change_no||dossier.lifecycle_status!==row.lifecycle_status)throw Error("De beoordeling is intussen gewijzigd. Laad de pagina opnieuw.");
              const pending=dossier.is_current&&dossier.lifecycle_status==="in_review"?row.my_pending_domains.filter(d=>round.required_reviews.includes(d)&&!dossier.decisions.some(x=>x.domain===d)):[];
              function decisionForm(){
                const domain=h("select",{required:true,"aria-label":"Namens"},pending.length>1?h("option",{value:""},"Maak een keuze"):null,pending.map(d=>h("option",{value:d},name(d))));
                const decision=h("select",{required:true,"aria-label":"Besluit"},h("option",{value:""},"Maak een keuze"),h("option",{value:"approve"},"Goedkeuren"),h("option",{value:"reject"},"Afwijzen"));
                const reason=h("textarea",{required:true,maxlength:10000,rows:4});
                const password=h("input",{type:"password",required:true,maxlength:1024,autocomplete:"current-password"});
                const checked=h("input",{type:"checkbox",required:true});
                const error=h("p",{class:"foutmelding",role:"alert"});
                const submit=h("button",{type:"submit",class:"knop knop-hoofd"},"Besluit vastleggen");
                return h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
                  e.preventDefault();if(!active()||busy||!checked.checked||!pending.includes(domain.value)||!["approve","reject"].includes(decision.value)||!reason.value.trim())return;
                  const secret=password.value;password.value="";
                  if(!secret)return;
                  busy=true;submit.disabled=true;error.textContent="";
                  try{await stuur("POST","/recipes/reviews/"+encodeURIComponent(round.id)+"/decisions",{expected_change_no:round.change_no,domain:domain.value,decision:decision.value,reason:reason.value.trim(),password:secret});}
                  catch(e){if(active())error.textContent=(e as Error).message;return;}
                  finally{busy=false;submit.disabled=false;password.value="";}
                  if(active()){melding("Besluit vastgelegd","ok");await load();}
                }},h("h2",{},"Jouw besluit"),...pending.map(d=>h("p",{class:"sub"},responsibilityFor(d))),field("Namens",domain),field("Besluit",decision),field("Reden",reason),
                  field("Ik heb de inhoud van het recept bekeken",checked),field("Je wachtwoord (bevestiging)",password),error,submit);
              }
              function releasePane(){
                const section=h("div",{});
                const rel=dossier.release, withdrawal=dossier.withdrawal;
                function action(withdraw:boolean){
                  const reason=h("textarea",{required:true,maxlength:10000,rows:4});
                  const password=h("input",{type:"password",required:true,maxlength:1024,autocomplete:"current-password"});
                  const checked=h("input",{type:"checkbox",required:true});
                  const mode=h("select",{required:true},h("option",{value:""},"Maak een keuze"),h("option",{value:"now"},"Meteen"),h("option",{value:"future"},"Op een later moment"));
                  const date=h("input",{type:"datetime-local",disabled:true});
                  mode.addEventListener("change",()=>{date.disabled=mode.value!=="future";date.required=!date.disabled;date.value="";});
                  const error=h("p",{class:"foutmelding",role:"alert"});
                  const submit=h("button",{type:"submit",class:withdraw?"knop knop-gevaar":"knop knop-hoofd"},withdraw?"Recept intrekken":"Recept vrijgeven");
                  return h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
                    e.preventDefault();
                    const secret=password.value;password.value="";
                    if(!active()||busy||!checked.checked||!reason.value.trim()||!secret)return;
                    if(!permitted(id,...(withdraw?["recipe.withdraw.engineering","recipe.withdraw.quality"]:["recipe.release"])))return;
                    let effective:string|null=null;
                    if(!withdraw){
                      if(mode.value==="future"){
                        const ms=new Date(date.value).getTime();
                        if(!Number.isFinite(ms)||ms<=Date.now()){error.textContent="Kies een moment in de toekomst.";return;}
                        effective=new Date(ms).toISOString();
                      }else if(mode.value!=="now")return;
                    }
                    busy=true;submit.disabled=true;error.textContent="";
                    try{
                      if(withdraw&&rel)await stuur("POST","/recipes/releases/"+encodeURIComponent(rel.id)+"/withdrawals",{reason:reason.value.trim(),password:secret});
                      else if(!withdraw)await stuur("POST","/recipes/versions/"+encodeURIComponent(row.recipe_version_id)+"/releases",{round_id:round.id,expected_change_no:round.change_no,effective_from:effective,reason:reason.value.trim(),password:secret});
                    }catch(e){if(active())error.textContent=(e as Error).message;return;}
                    finally{busy=false;submit.disabled=false;password.value="";}
                    if(active()){melding(withdraw?"Recept ingetrokken":"Recept vrijgegeven","ok");await load();}
                  }},h("h2",{},withdraw?"Recept intrekken":"Recept vrijgeven"),h("p",{class:"sub"},withdraw?"Dit kan niet worden teruggedraaid. Er komt niet vanzelf een oudere revisie voor in de plaats.":"Daarna kan Planning met dit recept werken."),
                    withdraw?null:field("Vanaf wanneer",mode),withdraw?null:field("Later moment",date),
                    field("Reden",reason),field("Ik weet het zeker",checked),field("Je wachtwoord (bevestiging)",password),error,submit);
                }
                if(dossier.is_current&&dossier.lifecycle_status==="released"&&rel&&!withdrawal&&rel.round_id===round.id&&rel.recipe_version_id===row.recipe_version_id&&permitted(id,"recipe.withdraw.engineering","recipe.withdraw.quality"))section.append(disclosure("Recept intrekken",action(true)));
                if(dossier.is_current&&dossier.lifecycle_status==="approved"&&!rel){
                  const result=h("div",{},h("p",{class:"sub"},"Controleren of het recept compleet is…"));
                  void haal<RecipeValidation>("/recipes/versions/"+encodeURIComponent(row.recipe_version_id)+"/release-validation").then(v=>{
                    if(!active())return;
                    if(v.recipe_version_id!==row.recipe_version_id||v.change_no!==round.change_no||v.lifecycle_status!=="approved")throw Error("Het recept is intussen gewijzigd. Laad de pagina opnieuw.");
                    const complete=v.content_valid&&!v.blockers.length;
                    result.replaceChildren(...(complete&&permitted(id,"recipe.release")?[action(false)]
                      :[h("h2",{},"Vrijgeven"),...(complete?[h("p",{class:"sub"},"Iedereen heeft goedgekeurd. Een collega met het recht om vrij te geven, geeft het recept vrij.")]:[validationResult(v)])]));
                  }).catch(e=>{if(active())result.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));});
                  section.append(result);
                }
                return section;
              }
              // Eén tabel per ronde: wie moet beoordelen, wat is besloten en waarom (punten 70 en 168).
              const matrix=h("table",{class:"tabel compact review-matrix"},
                h("thead",{},h("tr",{},["Namens","Besluit","Door","Op","Reden"].map(x=>h("th",{scope:"col"},x)))),
                h("tbody",{},...round.required_reviews.map(domain=>{
                  const d=[...dossier.decisions].reverse().find(x=>x.domain===domain);
                  return h("tr",{},h("td",{},h("strong",{},name(domain))),h("td",{},d?h("span",{class:"label recipe-status-"+(d.decision==="approve"?"released":"rejected")},d.decision==="approve"?"Goedgekeurd":"Afgewezen"):"Nog te beoordelen"),
                    h("td",{},d?who(d.reviewer_id):""),h("td",{},d?formatDateTime(d.decided_at):""),h("td",{},d?.reason??""));
                })));
              const rel=dossier.release,gone=dossier.withdrawal,summary=reviewTaskSummary(row);
              const formal=releasePane(),withdrawOnly=!!rel;
              const side=pending.length?decisionForm():withdrawOnly?h("div",{}):formal;
              detail.replaceChildren(
                kop(row.recipe_code+" · revisie "+row.revision,h("span",{class:"fact-line dossier-status",role:"status"},
                  row.newer_round_no||(row.rejected_domains??[]).length?h("span",{class:"label recipe-status-rejected"},roundOutcome(row)):statusLabel(dossier.lifecycle_status),
                  h("span",{},row.name),h("span",{},product.name),h("span",{},"Ronde "+round.round_no+", ingediend door "+who(round.created_by)+" op "+formatDateTime(round.created_at)))),
                h("div",{class:side.childElementCount?"split-main":""},
                  h("section",{class:"blok engineering-kaart"},h("h2",{},"Beoordelingen"),h("div",{class:"tabel-kader"},matrix),
                    !pending.length&&summary?h("p",{class:"sub"},summary):null,
                    rel?h("p",{},"Vrijgegeven door "+who(rel.released_by)+" op "+formatDateTime(rel.released_at)+", geldig vanaf "+formatDateTime(rel.effective_from)+". Reden: "+rel.reason):null,
                    gone?h("p",{class:"attention-text"},"Ingetrokken door "+who(gone.withdrawn_by)+" op "+formatDateTime(gone.withdrawn_at)+". Reden: "+gone.reason):null,
                    h("h2",{class:"recipe-snapshot-heading"},"Inhoud van het recept"),
                    h("p",{class:"sub"},"Zoals ingediend"+(round.baseline_version_id?", vergeleken met "+version(round.baseline_version_id):"")+". Meegewerkt: "+round.contributors.map(who).join(", ")+"."),
                    snapshotView(round.snapshot_text)),
                  side.childElementCount?h("section",{class:"blok engineering-kaart"},side):null),
                h("section",{class:"blok"},withdrawOnly?h("div",{class:"engineering-kaart"},formal):null,disclosure("Technische gegevens",h("ul",{},
                  h("li",{},"Ronde-ID: "+round.id),h("li",{},"Wijzigingsteller: "+round.change_no+" · matrixversie "+round.matrix_version),
                  rel?h("li",{},"Vrijgave-ID: "+rel.id):null,gone?h("li",{},"Intrekkings-ID: "+gone.id):null),
                  h("pre",{style:"white-space:pre-wrap;overflow-wrap:anywhere"},round.snapshot_text))));
            }catch(e){if(active())detail.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
            finally{reading=false;}
          }
    await open();
    if(current())toon(h("p",{class:"terug"},h("a",{href:"#/engineering/beoordelingen"},"Receptbeoordelingen")),detail);
  }catch(e){if(current())toon(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
}

const listFilter={product:"",closed:false};
function roundList(products:Product[],all:{product:Product;row:Round}[],missing:boolean){
  const picker=h("select",{id:"review-product","aria-label":"Product"},h("option",{value:""},"Alle producten"),products.map(p=>h("option",{value:p.id,selected:p.id===listFilter.product},p.code+" – "+p.name)));
  const closed=h("input",{type:"checkbox",id:"review-closed",checked:listFilter.closed});
  const list=h("div",{});
  function render(){
    listFilter.product=picker.value;listFilter.closed=closed.checked;
    const rows=all.filter(x=>(!picker.value||x.product.id===picker.value)&&(closed.checked||!isClosed(x.row)))
      .sort((a,b)=>Number(needsMe(b.product.id,b.row))-Number(needsMe(a.product.id,a.row))||Number(isClosed(a.row))-Number(isClosed(b.row))||a.row.recipe_code.localeCompare(b.row.recipe_code,"nl",{numeric:true})||b.row.revision-a.row.revision||b.row.round_no-a.row.round_no);
    list.replaceChildren(rows.length?tabel(["Recept","Revisie","Ronde","Naam","Product","Stand","Wat nu"],rows.map(({product,row})=>[
        h("a",{class:"sterk",href:"#/engineering/beoordelingen/"+row.round_id,"aria-label":row.recipe_code+" revisie "+row.revision+" ronde "+row.round_no},row.recipe_code),String(row.revision),String(row.round_no),row.name,product.name,
        row.newer_round_no||(row.rejected_domains??[]).length?roundOutcome(row):statusLabel(row.lifecycle_status),
        needsMe(product.id,row)?h("strong",{class:"attention-text"},row.lifecycle_status==="approved"?"Jij kunt vrijgeven":"Jij beoordeelt namens "+domainList(row.my_pending_domains))
          :isClosed(row)?"":row.lifecycle_status==="approved"?"Wacht op vrijgave":"Wacht op "+domainList(row.required_reviews.filter(d=>!row.approved_domains.includes(d)))]))
      :h("p",{class:"leeg"},products.length?"Er is niets te beoordelen of vrij te geven.":"Je gaat niet over de beoordeling van een product."));
  }
  picker.addEventListener("change",render);closed.addEventListener("change",render);
  toon(kop("Receptbeoordelingen",null,products.length?h("label",{class:"filter",for:"review-product"},"Product",picker):null,products.length?h("label",{class:"check-filter",for:"review-closed"},closed,"Ook afgeronde tonen"):null),
    missing?h("p",{class:"foutmelding"},"Deze beoordeling bestaat niet, of je mag haar niet zien."):null,list);
  render();
}
