// 113.3: native MBR-identiteiten en conceptheaders. Geen impliciete
// kopie van receptinhoud, vrijgave of historische mutaties; kopiëren is een
// bewuste keuze per revisie (W46-02-I) en legt de herkomst vast.
import { h, toon, vastHouden, melding } from "../../../gedeeld/ui";
import { haal, stuur, sessie, magReceptconcept } from "../basis";
import { procedurePane } from "./procedure";
import { contentPane } from "./inhoud";
import { mocPane } from "./moc";
import { type ReviewInboxRow, type ReviewReasonEvidence, reviewTaskSummary, reviewRejectionReasons } from "./moc-presentatie";

interface Product {id:string;code:string;name:string;can_edit:boolean;can_review:boolean}
interface Version {id:string;revision:number;name:string;description:string;change_no:number;lifecycle_status:string;
  copied_from?:{code:string;revision:number;change_no:number}}
interface Recipe {id:string;code:string;versions:Version[]}
const status:Record<string,string>={draft:"Concept",in_review:"Ter beoordeling",approved:"Goedgekeurd",released:"Formeel vrijgegeven",superseded:"Vervangen",withdrawn:"Ingetrokken"};

export async function recepten() {
  const validRoute=vastHouden(),token=sessie.token,hash=location.hash;
  const current=()=>validRoute()&&sessie.token===token&&location.hash===hash;
  if(!magReceptconcept())return;
  toon(h("p",{class:"sub"},"Bevoegde producten ophalen…"));
  try {
    const products=(await haal<Product[]>("/recipes/products")).filter(p=>p.can_edit);
    if(!current())return;
    const picker=h("select",{required:true,"aria-label":"Product"},h("option",{value:""},"Kies een product"),products.map(p=>h("option",{value:p.id},p.code+" — "+p.name)));
    const content=h("div",{});
    const search=h("input",{type:"search","aria-label":"Zoek Master Recipes",placeholder:"Zoek op receptcode, naam of revisie",disabled:true});
    const searchInfo=h("p",{class:"sub","aria-live":"polite"});
    let generation=0,renderedProduct="";
    function filterRecipes(){
      const term=search.value.trim().toLocaleLowerCase("nl-NL");
      const cards=Array.from(content.querySelectorAll<HTMLElement>("[data-recipe-search]"));
      let count=0;
      for(const card of cards){
        card.hidden=!!term&&!card.dataset.recipeSearch!.includes(term);
        if(!card.hidden)count++;
      }
      searchInfo.textContent=picker.value?count+" van "+cards.length+(cards.length===1?" recept zichtbaar":" recepten zichtbaar"):"";
    }
    search.addEventListener("input",filterRecipes);
    const active=(id:string,g:number)=>current()&&picker.value===id&&generation===g;
    async function load() {
      const id=picker.value,g=++generation;
      if(!current())return;
      const remembered=new Map<string,{open:boolean;panes:Set<string>;records:Set<string>}>();
      if(id===renderedProduct){
        for(const rev of Array.from(content.querySelectorAll<HTMLDetailsElement>("[data-revision-id]"))){
          remembered.set(rev.dataset.revisionId!,{open:rev.open,
            panes:new Set(Array.from(rev.querySelectorAll<HTMLElement>("[data-loaded-pane]")).map(e=>e.dataset.loadedPane!)),
            records:new Set([...Array.from(rev.querySelectorAll<HTMLDetailsElement>("details[data-record-key][open]")).map(e=>e.dataset.recordKey!),...(rev.querySelector("[data-loaded-pane=procedure]")?["procedure:loaded"]:[])])});
        }
      } else search.value="";
      renderedProduct=id;
      search.disabled=!id;
      searchInfo.textContent="";
      content.replaceChildren();
      if(!id)return;
      content.append(h("p",{class:"sub"},"Master Recipes ophalen…"));
      try {
        const recipes=await haal<Recipe[]>("/recipes/?product_id="+encodeURIComponent(id));
        if(!active(id,g))return;
        // Existing personal read boundary also permits recipe.draft.manage; never use review data from another product.
        const reviewRows=await haal<ReviewInboxRow[]>("/recipes/reviews?product_id="+encodeURIComponent(id)).catch(()=>null);
        if(!active(id,g))return;
        const reviewLoaders=new Map<string,()=>void>();
        function reviewSummary(v:Version){
          const box=h("div",{class:"recipe-review-summary"});
          if(reviewRows===null){box.append(h("p",{class:"sub"},"Beoordelingsinformatie niet beschikbaar. Vernieuw het overzicht."));return box;}
          const row=reviewRows.filter(x=>x.recipe_version_id===v.id).sort((a,b)=>b.round_no-a.round_no)[0];
          if(!row)return box;
          if(row.lifecycle_status!==v.lifecycle_status||(v.lifecycle_status==="in_review"&&row.change_no!==v.change_no)){box.append(h("p",{class:"sub"},"Beoordelingsstand gewijzigd. Vernieuw het overzicht."));return box;}
          box.append(h("p",{class:"sub"}, "Laatste beoordelingsronde "+row.round_no+" · "+reviewTaskSummary(row)));
          if(!(row.rejected_domains??[]).length)return box;
          const reasons=h("div",{role:"status"});
          box.append(reasons);
          let requested=false;
          reviewLoaders.set(v.id,()=>{
            if(requested||!active(id,g))return;
            requested=true;
            reasons.replaceChildren(h("p",{class:"sub"},"Afwijzingsonderbouwing ophalen…"));
            void haal<ReviewReasonEvidence>("/recipes/reviews/"+encodeURIComponent(row.round_id)).then(dossier=>{
              if(!active(id,g))return;
              const evidence=reviewRejectionReasons(row,dossier);
              reasons.replaceChildren(h("p",{class:"engineering-afgewezen"},h("strong",{},"Afwijzing in ronde "+row.round_no)),
                h("ul",{},evidence.map(reason=>h("li",{},reason))));
            }).catch(()=>{if(active(id,g))reasons.replaceChildren(h("p",{class:"sub"},"Onderbouwing niet beschikbaar of gewijzigd. Vernieuw het overzicht."));});
          });
          return box;
        }
        function editForm(title:string,path:string,method:string,build:(name:string,description:string,code:string)=>object,initial?:Version,withCode=false,done="Receptgegevens opgeslagen",submit="Opslaan") {
          const code=h("input",{type:"text",required:withCode,maxlength:100});
          const name=h("input",{type:"text",required:true,maxlength:250,value:initial?.name??""});
          const description=h("textarea",{maxlength:10000,rows:3},initial?.description??"");
          const error=h("p",{class:"foutmelding",role:"alert"});
          return h("details",{class:"engineering-details"},h("summary",{},title),h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
            e.preventDefault();
            if(!active(id,g)||!magReceptconcept())return;
            error.textContent="";
            try {
              await stuur(method,path,build(name.value.trim(),description.value,code.value.trim()));
            }catch(e){if(active(id,g))error.textContent=(e as Error).message;return;}
            if(!active(id,g))return;
            melding(done,"ok");
            await load();
          }},
            withCode?h("label",{},"Receptcode",code):null,
            h("label",{},"Naam",name),h("label",{},"Beschrijving",description),error,
            h("button",{class:"knop knop-hoofd",type:"submit"},submit)));
        }
        const productVersions=recipes.flatMap(r=>r.versions.map(v=>({id:v.id,label:r.code+" · revisie "+v.revision+" — "+v.name+" · "+(status[v.lifecycle_status]??v.lifecycle_status)})));
        content.replaceChildren(
          h("section",{class:"blok mes-kaart-structuur engineering-kaart"},h("h2",{},"Nieuwe Master Recipe"),
            editForm("Recept aanmaken","/recipes/","POST",(name,description,code)=>({product_id:id,code,name,description}),undefined,true)),
          ...recipes.map(r=>{
            const versions=[...r.versions].sort((a,b)=>b.revision-a.revision);
            const latest=versions[0];
            return h("section",{class:"blok mes-kaart-structuur engineering-kaart","data-recipe-search":[r.code,...versions.flatMap(v=>[v.name,"revisie "+v.revision,status[v.lifecycle_status]??v.lifecycle_status])].join(" ").toLocaleLowerCase("nl-NL")},h("h2",{},r.code),
              latest?editForm("Nieuwe lege conceptrevisie","/recipes/"+r.id+"/versions","POST",(name,description)=>({expected_revision:latest.revision,name,description}),latest):null,
              latest?h("p",{class:"sub"},"Een lege revisie begint zonder inhoud. Verder bouwen op een bestaande revisie? Kies bij die revisie Kopiëren: je krijgt dan een concept met dezelfde inhoud. De bron verandert niet en goedkeuringen gaan niet mee."):null,
              ...versions.map(v=>h("details",{class:"engineering-details engineering-revisie","data-revision-id":v.id,open:remembered.get(v.id)?.open??false,ontoggle:(e:Event)=>{if((e.currentTarget as HTMLDetailsElement).open)reviewLoaders.get(v.id)?.();}},h("summary",{},"Revisie "+v.revision+" — "+v.name+" · "+(status[v.lifecycle_status]??v.lifecycle_status)),
                reviewSummary(v),
                h("p",{},v.description||"Geen beschrijving"),
                h("p",{class:"sub"},"Wijzigingsteller: "+v.change_no),
                v.copied_from?h("p",{class:"sub copy-origin"},"Kopie van "+v.copied_from.code+" revisie "+v.copied_from.revision+" (wijzigingsteller "+v.copied_from.change_no+")"):null,
                latest?editForm("Kopiëren als nieuwe revisie van "+r.code,"/recipes/versions/"+v.id+"/copy","POST",
                  (name,description)=>({expected_change_no:v.change_no,expected_revision:latest.revision,name,description}),v,false,"Kopie gemaakt als nieuwe conceptrevisie","Kopie maken"):null,
                editForm("Kopiëren als nieuw recept","/recipes/versions/"+v.id+"/copy","POST",
                  (name,description,code)=>({expected_change_no:v.change_no,new_code:code,name,description}),v,true,"Kopie gemaakt als nieuw recept","Kopie maken"),
                v.lifecycle_status==="draft"?editForm("Conceptheader wijzigen","/recipes/versions/"+v.id,"PATCH",(name,description)=>({expected_change_no:v.change_no,name,description}),v)
                  :h("p",{class:"sub"},"Deze revisie is niet wijzigbaar."),
                procedurePane(v,()=>active(id,g),load,remembered.get(v.id)?.panes.has("procedure"),remembered.get(v.id)?.records),
                contentPane(v,id,()=>active(id,g),load,productVersions,remembered.get(v.id)?.panes.has("content"),remembered.get(v.id)?.records),
                mocPane(v,versions,()=>active(id,g),load,remembered.get(v.id)?.panes.has("moc")),
              )));
          }),
          ...(recipes.length?[]:[h("p",{class:"leeg"},"Voor dit product zijn nog geen Master Recipes.")])
        );
        filterRecipes();
        for(const rev of Array.from(content.querySelectorAll<HTMLDetailsElement>("details[data-revision-id][open]")))reviewLoaders.get(rev.dataset.revisionId!)?.();
      }catch(e){if(active(id,g))content.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
    }
    picker.addEventListener("change",()=>void load());
    toon(h("div",{class:"kop"},h("div",{},h("h1",{},"Master Recipes"),h("p",{class:"sub"},"De recepten per product, met al hun revisies. Kies eerst een product.")),
      h("button",{class:"knop",type:"button",onclick:load},"Vernieuwen")),
      products.length?h("div",{class:"filters recipe-filters"},h("label",{class:"filter"},"Product",picker),h("label",{class:"filter breed"},"Zoek Master Recipes",search)):h("p",{class:"leeg"},"Er zijn geen producten waarvan jij de recepten mag beheren."),searchInfo,content);
  }catch(e){if(current())toon(h("p",{class:"foutmelding",role:"alert"},(e as Error).message),h("button",{class:"knop",onclick:recepten},"Opnieuw proberen"));}
}
