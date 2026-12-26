// 113.4a: versiegebonden ISA-88-procedureboom en expliciete afhankelijkheden.
import { h, melding, disclosure } from "../../../gedeeld/ui";
import { haal, stuur, magReceptconcept } from "../basis";

type Kind = "procedure"|"unit_procedure"|"operation"|"phase";
interface Element {id:string;parent_id:string|null;kind:Kind;code:string;name:string;position:number;required:boolean}
interface Dependency {id:string;predecessor_id:string;successor_id:string}
interface Procedure {change_no:number;elements:Element[];dependencies:Dependency[]}
interface StepBindings {change_no:number;step_bindings:{id:string;procedural_element_id:string;element_code:string;processtap_id:string;processtap_code:string;processtap_naam:string;execution_level?:"batch"|"lot"|null}[];direct_lot?:boolean;route_steps:{id:string;code:string;default_level?:string;forms_lot?:boolean;naam:string}[]}
const labels:Record<Kind,string>={procedure:"Procedure",unit_procedure:"Unit procedure",operation:"Operation",phase:"Phase"};
const child:Partial<Record<Kind,Kind>>={procedure:"unit_procedure",unit_procedure:"operation",operation:"phase"};

export function procedurePane(version:{id:string;lifecycle_status:string},current:()=>boolean,refresh:()=>Promise<void>,restore=false,records=new Set<string>()) {
  const base="/recipes/versions/"+encodeURIComponent(version.id)+"/procedure";
  const bindingsRoot="/recipes/versions/"+encodeURIComponent(version.id)+"/execution-bindings";
  const pane=h("section",{class:"engineering-paneel"},h("h3",{},"Procedure en afhankelijkheden"));
  const area=h("div",{});
  let generation=0;
  let busy=false;
  async function load() {
    const g=++generation;
    const active=()=>current()&&g===generation;
    if(!active())return;
    area.replaceChildren(h("p",{class:"sub"},"Procedure ophalen…"));
    try {
      const [data,bindings]=await Promise.all([haal<Procedure>(base),haal<StepBindings>(bindingsRoot)]);
      if(!active())return;
      if(data.change_no!==bindings.change_no)throw Error("Recept is ondertussen gewijzigd. Vernieuw het onderdeel.");
      area.dataset.loadedPane="procedure";
      const editable=version.lifecycle_status==="draft"&&magReceptconcept();
      const error=h("p",{class:"foutmelding",role:"alert"});
      async function mutate(method:string,path:string,body?:object) {
        if(!active()||busy||!editable)return;
        busy=true;
        error.textContent="";
        try {
          await stuur(method,path,body);
        } catch(e) {
          if(active())error.textContent=(e as Error).message;
          return;
        } finally {busy=false;}
        if(!active())return;
        melding("Procedure bijgewerkt","ok");
        // De gedeelde wijzigingsteller geldt ook voor alle andere receptonderdelen.
        await refresh();
      }
      function form(title:string,fields:Node[],run:()=>Promise<void>) {
        return h("details",{class:"engineering-details"},h("summary",{},title),h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{e.preventDefault();await run();}},fields,h("button",{type:"submit",class:"knop knop-hoofd"},"Opslaan")));
      }
      function elementForm(parent:Element|null,existing?:Element) {
        const kind=existing?.kind??(parent?child[parent.kind]:"procedure");
        if(!kind)return null;
        const siblings=data.elements.filter(x=>x.parent_id===(parent?.id??null));
        const c=h("input",{type:"text",required:true,maxlength:100,value:existing?.code??""});
        const n=h("input",{type:"text",required:true,maxlength:250,value:existing?.name??""});
        const pos=h("input",{type:"number",required:true,min:1,max:2147483647,step:1,value:existing?.position??Math.max(0,...siblings.map(s=>s.position))+1});
        const required=h("input",{type:"checkbox",checked:existing?.required??true});
        return form(existing?"Element wijzigen":"Nieuwe "+labels[kind],[
          h("label",{},"Code",c),h("label",{},"Naam",n),h("label",{},"Positie",pos),h("label",{},"Verplicht",required)
        ],()=>mutate(existing?"PATCH":"POST",base+"/elements"+(existing?"/"+existing.id:""),{
          expected_change_no:data.change_no,parent_id:parent?.id??null,kind,code:c.value.trim(),name:n.value.trim(),position:Number(pos.value),required:required.checked
        }));
      }
      // D200: per receptfase kiest de engineer of de stap per batch of per lot loopt; Beheer geeft alleen het voorstel bij het koppelen.
      function stepLevel(b:StepBindings["step_bindings"][number]) {
        const step=bindings.route_steps.find(s=>s.id===b.processtap_id),level=b.execution_level;
        if(!level)return null;
        const fixed=bindings.direct_lot?"Dit recept maakt rechtstreeks een lot: elke stap loopt per lot.":step?.forms_lot?"In deze stap worden batches één lot. Hij loopt altijd per lot.":null;
        const next=level==="lot"?"batch":"lot";
        const change=async()=>{
          const text=next==="batch"?"Processtap "+b.processtap_code+" per batch laten lopen? De lotgrondslagen van deze receptfase vervallen."
            :"Processtap "+b.processtap_code+" per lot laten lopen? Kies daarna bij onderdeel 7 per grens en materiaal een lotgrondslag.";
          if(active()&&window.confirm(text))await mutate("PUT",bindingsRoot+"/steps/"+b.id+"/level",{expected_change_no:data.change_no,execution_level:next});
        };
        return h("div",{class:"step-level","data-level":level},
          h("p",{},"Loopt per "+level+(!fixed&&step?.default_level&&step.default_level!==level?" (voorstel uit Beheer: per "+step.default_level+")":"")),
          fixed?h("p",{class:"sub"},fixed):editable?h("button",{type:"button",class:"knop knop-klein",onclick:()=>void change()},"Per "+next+" laten lopen"):null);
      }
      function stepBinding(e:Element) {
        if(e.kind!=="phase")return null;
        const existing=bindings.step_bindings.find(b=>b.procedural_element_id===e.id);
        if(existing)return h("div",{class:"koppeling"},h("p",{},existing.element_code+" → "+existing.processtap_code+" "+existing.processtap_naam),stepLevel(existing),
          editable?h("button",{type:"button",class:"knop knop-klein",onclick:async()=>{
            if(active()&&window.confirm("Koppeling van receptfase "+e.code+" verwijderen?"))await mutate("DELETE",bindingsRoot+"/steps/"+existing.id+"?expected_change_no="+data.change_no);
          }},"Koppeling verwijderen"):null);
        const step=h("select",{required:true},h("option",{value:""},"Kies processtap"),bindings.route_steps.map(r=>h("option",{value:r.id},r.code+" — "+r.naam)));
        return h("div",{},h("p",{class:"sub"},"Nog geen processtap gekoppeld."),
          editable&&bindings.route_steps.length?form("Receptfase koppelen aan processtap",[h("label",{},"Processtap",step)],()=>mutate("POST",bindingsRoot+"/steps",{expected_change_no:data.change_no,procedural_element_id:e.id,processtap_id:step.value})):null);
      }
      const sorted=(parent:string|null)=>data.elements.filter(e=>e.parent_id===parent).sort((a,b)=>a.position-b.position);
      function tree(parent:Element|null):HTMLElement {
        const nodes=sorted(parent?.id??null);
        return h("ul",{class:"engineering-boom"},nodes.map(e=>{
          const binding=bindings.step_bindings.find(b=>b.procedural_element_id===e.id);
          const title=labels[e.kind]+" · "+e.code+" — "+e.name+
            (e.kind==="phase"?" · "+(binding?binding.processtap_code+(binding.execution_level?" per "+binding.execution_level:""):"Geen processtap gekoppeld"):"");
          const branch=disclosure(title,
            h("p",{class:"sub"},"Positie "+e.position+" · "+(e.required?"Verplicht":"Optioneel")),
            stepBinding(e),
            editable?elementForm(parent,e):null,
            editable&&child[e.kind]?elementForm(e):null,
            editable&&!data.elements.some(x=>x.parent_id===e.id)?h("button",{class:"knop knop-klein",type:"button",onclick:async()=>{
              if(!active()||!window.confirm("Element "+e.code+" verwijderen uit dit concept?"))return;
              await mutate("DELETE",base+"/elements/"+e.id+"?expected_change_no="+data.change_no);
            }},"Element verwijderen"):null,
            sorted(e.id).length?tree(e):null);
          branch.dataset.recordKey="procedure:"+e.id;
          branch.classList.add("procedure-branch");
          // Keep the hierarchy navigable without expanding every phase or its repeated edit controls.
          branch.open=records.has("procedure:"+e.id)||(!records.has("procedure:loaded")&&e.kind!=="phase");
          return h("li",{},branch);
        }));
      }
      const name=(id:string)=>data.elements.find(x=>x.id===id)?.code??id;
      const predecessors=data.elements.filter(a=>data.elements.some(b=>b.parent_id===a.parent_id&&b.position>a.position&&!data.dependencies.some(d=>d.predecessor_id===a.id&&d.successor_id===b.id)));
      const pred=h("select",{required:true},h("option",{value:""},"Kies voorganger"),predecessors.map(e=>h("option",{value:e.id},e.code+" — "+e.name)));
      const succ=h("select",{required:true},h("option",{value:""},"Kies opvolger"));
      pred.addEventListener("change",()=>{
        const a=data.elements.find(e=>e.id===pred.value);
        const candidates=a?data.elements.filter(b=>b.parent_id===a.parent_id&&b.position>a.position&&!data.dependencies.some(d=>d.predecessor_id===a.id&&d.successor_id===b.id)):[];
        succ.replaceChildren(h("option",{value:""},"Kies opvolger"),...candidates.map(e=>h("option",{value:e.id},e.code+" — "+e.name)));
      });
      area.replaceChildren(
        h("p",{class:"sub"},"Wijzigingsteller: "+data.change_no+(editable?" · Concept":" · Alleen lezen")),
        h("h4",{},"Procedurehiërarchie"),
        h("p",{class:"sub"},"Klap een fase open om de koppeling en acties te bekijken. Andere fasen blijven compact."),
        h("p",{class:"sub"},"Koppel iedere receptfase aan de uitvoerende processtap. De stapdefinitie wordt bij het koppelen vastgelegd; latere wijzigingen veranderen deze revisie niet. Per receptfase kies je of de stap per batch of per lot loopt; stappen per batch staan vóór de stap waarin het lot ontstaat."),
        data.elements.length?tree(null):h("p",{class:"leeg"},"Nog geen procedure."),
        ...(editable&&!data.elements.length?[elementForm(null)!]:[]),
        h("h4",{},"Afhankelijkheden"),
        h("p",{class:"sub"},"Expliciete voorganger en opvolger binnen dezelfde groep; volgorde alleen is geen afhankelijkheid."),
        data.dependencies.length?h("ul",{},data.dependencies.map(d=>h("li",{},name(d.predecessor_id)+" → "+name(d.successor_id),
          editable?h("button",{type:"button",class:"knop knop-klein",onclick:async()=>{
            if(active()&&window.confirm("Deze afhankelijkheid verwijderen?"))await mutate("DELETE",base+"/dependencies/"+d.id+"?expected_change_no="+data.change_no);
          }},"Verwijderen"):null))):h("p",{class:"leeg"},"Nog geen afhankelijkheden."),
        ...(editable&&predecessors.length?[form("Afhankelijkheid toevoegen",[h("label",{},"Voorganger",pred),h("label",{},"Opvolger",succ)],()=>mutate("POST",base+"/dependencies",{expected_change_no:data.change_no,predecessor_id:pred.value,successor_id:succ.value}))]:[]),
        error);
    }catch(e){if(active())area.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
  }
  const open=h("button",{class:"knop",type:"button",onclick:load},"Procedure laden / vernieuwen");
  pane.append(open,area);
  if(restore)void load();
  return pane;
}
