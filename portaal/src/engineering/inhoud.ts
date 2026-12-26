// 113.4b: reference formula and independent numerical parameter conditions.
import { h, melding, vraag, decimalField } from "../../../gedeeld/ui";
import { haal, stuur, magReceptconcept } from "../basis";
import { formatFormula, parseFormula } from "./formula";
import { formatExactDecimal as dec, distinctCalculationInputs, readableUnit } from "../../../gedeeld/notatie";

type DataType="decimal"|"integer"|"boolean"|"text";
type Category="target"|"operating_tolerance"|"process_limit"|"specification_limit"|"statistical_control_limit";
interface Parameter {no_limit_reason?:string|null;id:string;procedural_element_id:string;code:string;name:string;data_type:DataType;unit:string|null;frequency:string;required:boolean;responsible_activity:string;critical:boolean;measurement_unit_id:string|null}
interface Limit {id:string;parameter_id:string;data_type:"decimal"|"integer";category:Category;target_value:string|null;lower_value:string|null;upper_value:string|null;scaling:"fixed"|"linear"}
interface Formula {id:string;reference_quantity:string;reference_unit:string;reference_unit_id:string|null}
interface MaterialRequirement {id:string;formula_id:string;procedural_element_id:string|null;material_version_id:string;code:string;direction:"input"|"output";quantity:string;unit:string;scaling:"fixed"|"linear";measurement_unit_id:string|null}
interface MaterialReference {id:string;material_code:string;revision:number;name:string;unit:string|null;measurement_unit_id:string|null}
interface EquipmentRequirement {id:string;procedural_element_id:string;code:string;equipment_class_code:string;description:string;required_count:number;minimum_capacity:string|null;capacity_unit_id:string|null;equipment_class_id:string|null;capacity_property_definition_id:string|null}
interface PersonnelRequirement {id:string;procedural_element_id:string;code:string;qualification_code:string;qualification_description:string;required_count:number}
interface Instruction {id:string;procedural_element_id:string;code:string;position:number;instruction_text:string;confirmation_required:boolean}
interface SpecificationLink {id:string;parameter_limit_id:string;code:string;description:string}
interface LotRule {id:string;nominal_batch_count:number;deviation_approval_required:boolean;deviation_reason_required:true}
interface CompatibilityRule {id:string;other_recipe_version_id:string;reason:string}
type RuleKind="nonlinear"|"parameter_dependent"|"equipment_dependent";
interface ScalingRule {id:string;code:string;description:string;rule_kind:RuleKind;output_unit_id:string;source_reference:string;applicability:string}
type SourceKind="batch_quantity"|"parameter"|"equipment_property"|"constant"|"material_property";
interface ScalingInput {id:string;rule_id:string;code:string;source_kind:SourceKind;parameter_id:string|null;equipment_property:string|null;constant_value:string|null;unit_id:string;conversion_version_id:string|null;equipment_property_definition_id:string|null;material_requirement_id?:string|null;material_property_kind?:"density"|"molar_mass"|null}
type Operator="add"|"subtract"|"multiply"|"divide"|"power";
type ScalingToken={op:"input";id:string}|{op:Operator};
type TrialResult={status:"ok"|"not_executable";message?:string;planned?:string;reference?:string;reference_unit?:string;
  results?:{target_code:string;value:string;output_unit:string;inputs:{code:string;unit:string|null;source_value:string|null;si_value:string}[]}[]};
interface ScalingExpression {id:string;rule_id:string;grammar_version:1;tokens:ScalingToken[]}
interface ScalingBinding {id:string;rule_id:string;parameter_limit_id:string|null;material_requirement_id:string|null}
interface Scaling {change_no:number;rules:ScalingRule[];inputs:ScalingInput[];expressions:ScalingExpression[];bindings:ScalingBinding[]}
const sourceKinds:Record<SourceKind,string>={batch_quantity:"Batchhoeveelheid",parameter:"Procesparameter",equipment_property:"Equipmenteigenschap",constant:"Constante",material_property:"Materiaaleigenschap"};
const ruleKinds:Record<RuleKind,string>={nonlinear:"Niet-lineair",parameter_dependent:"Parameterafhankelijk",equipment_dependent:"Equipmentafhankelijk"};
type LotBasis="fixed"|"batch_count"|"measured_mass"|"lot_quantity";
interface LotScale {id:string;parameter_id:string;category:Category;basis:LotBasis;mass_parameter_id:string|null;mass_unit_id:string|null;reference_mass:string|null;aggregation:string|null}
interface LotMaterialScale {id:string;material_requirement_id:string;basis:LotBasis;mass_parameter_id:string|null;mass_unit_id:string|null;reference_mass:string|null;aggregation:string|null}
interface Requirements {/** D199: rechtstreeks een lot, zonder batches. */ direct_lot?:boolean;lot_formation?:{id:string;step_binding_id:string}|null;lot_scales?:LotScale[];lot_material_scales?:LotMaterialScale[];lot_rules:LotRule[];compatibility_rules:CompatibilityRule[];change_no:number;equipment_requirements:EquipmentRequirement[];personnel_requirements:PersonnelRequirement[];instructions:Instruction[];specification_links:SpecificationLink[]}
interface EquipmentClassReference {id:string;code:string;name:string}
interface EquipmentPropertyReference {id:string;code:string;name:string;quantity_kind_id:string;measurement_unit_id:string}
interface References {materials:MaterialReference[];qualifications:{code:string;description:string}[];equipment_classes:EquipmentClassReference[];equipment_properties:EquipmentPropertyReference[]}
interface Content {change_no:number;parameters:Parameter[];parameter_limits:Limit[];formulas:Formula[];material_requirements:MaterialRequirement[]}
interface Bindings {change_no:number;step_bindings:{id:string;procedural_element_id:string;element_code:string;processtap_id:string;processtap_code:string;processtap_naam:string;execution_level?:"batch"|"lot"|null}[];
  parameter_bindings:{id:string;parameter_id:string;parameter_code:string;veld_id:string;veld_code:string;veld_naam:string;veld_soort:string;veld_eenheid:string|null;veld_decimalen:number|null;veld_processtap_id:string}[];
  route_steps:{id:string;code:string;naam:string;plek:number}[];fields:{id:string;processtap_id:string;code:string;naam:string;soort:string;eenheid:string|null;decimalen:number|null;measured_by?:string;step_lower?:string|null;step_upper?:string|null}[];
  field_limits?:{procedural_element_id:string;veld_id:string;state:"limit"|"stated_none"|"specification"|"missing"}[]}
interface ExecutionOption {id:string;parameter_id:string;parameter_code:string;code:string;name:string;target_value:string|null;tolerance_lower:string|null;tolerance_upper:string|null;process_lower:string|null;process_upper:string|null}
interface ExecutionOptions {change_no:number;adjustable_instruction_ids:string[];options:ExecutionOption[]}
interface Procedure {change_no:number;elements:{id:string;code:string;name:string;kind:string}[]}
interface Catalog {units:{id:string;code:string;symbol:string;name:string}[];conversions:{id:string;from_unit_id:string;to_unit_id:string}[];versions:{id:string;conversion_id:string;revision:number;factor_numerator:string;factor_denominator:string;additive_offset:string;source_reference:string}[]}
const categories:Record<Category,string>={target:"Doelwaarde",operating_tolerance:"Bedrijfstolerantie",process_limit:"Procesgrens",specification_limit:"Specificatiegrens",statistical_control_limit:"Statistische beheersgrens"};
const numeric=(type:string)=>type==="decimal"||type==="integer";
type Choice={id:string;label:string};
function choice(options:Choice[],selected="",required=true) {
  return h("select",{required},h("option",{value:"",selected:!selected},required?"Maak een keuze":"Geen"),options.map(o=>h("option",{value:o.id,selected:o.id===selected},o.label)));
}
const input=(v="",max=250)=>h("input",{type:"text",required:true,maxlength:max,value:v});
const exact=(v:string|null="",required=false)=>decimalField(h("input",{type:"text",maxlength:100,required,value:v??""}));
const field=(name:string,control:Node)=>h("label",{},name,control);
const DATA_TYPES:Record<string,string>={decimal:"getal",integer:"geheel getal",text:"tekst",boolean:"ja/nee"};
const decimalValue=(f:HTMLInputElement)=>f.value.trim()||null;

export function contentPane(version:{id:string;lifecycle_status:string},productId:string,current:()=>boolean,refresh:()=>Promise<void>,productVersions:Choice[],restore=false,records:ReadonlySet<string>=new Set()) {
  const prefix="/recipes/versions/"+encodeURIComponent(version.id);
  const base=prefix+"/content";
  const area=h("div",{});
  let generation=0,busy=false;
  async function load() {
    const g=++generation,active=()=>current()&&generation===g;
    if(!active())return;
    area.replaceChildren(h("p",{class:"sub"},"Formule en parameters ophalen…"));
    try {
      const [data,procedure,catalog,references,requirements,scaling,bindings]=await Promise.all([haal<Content>(base),haal<Procedure>(prefix+"/procedure"),haal<Catalog>("/units/for-product/"+encodeURIComponent(productId)),haal<References>("/recipes/references/"+encodeURIComponent(productId)),haal<Requirements>(prefix+"/requirements"),haal<Scaling>(prefix+"/scaling"),haal<Bindings>(prefix+"/execution-bindings")]);
      const options=await haal<ExecutionOptions>(prefix+"/execution-options");
      if(!active())return;
      if(data.change_no!==procedure.change_no||data.change_no!==requirements.change_no||data.change_no!==scaling.change_no||data.change_no!==bindings.change_no||data.change_no!==options.change_no)throw Error("Recept is ondertussen gewijzigd. Vernieuw het onderdeel.");
      area.dataset.loadedPane="content";
      const editable=version.lifecycle_status==="draft"&&magReceptconcept();
      const error=h("p",{class:"foutmelding",role:"alert"});
      const unitOptions=catalog.units.map(u=>({id:u.id,label:u.code+" — "+readableUnit(u.symbol)+" ("+u.name+")"}));
      const elementOptions=procedure.elements.map(e=>({id:e.id,label:e.code+" — "+e.name+" ("+e.kind+")"}));
      const unit=(id:string)=>catalog.units.find(u=>u.id===id);
      // Bevinding 131: de melding komt bij het formulier waar je opsloeg, niet onderaan de pagina.
      function refusalNear() {
        const source=document.activeElement?.closest<HTMLElement>("form,details");
        return (e:unknown)=>{error.textContent=(e as Error).message;if(source&&area.contains(source))source.append(error);error.scrollIntoView({block:"nearest"});};
      }
      async function mutate(method:string,path:string,body?:object) {
        if(!active()||busy||!editable)return;
        busy=true;error.textContent="";
        const showRefusal=refusalNear();
        try{await stuur(method,path,body);}
        catch(e){if(active())showRefusal(e);return;}
        finally{busy=false;}
        if(!active())return;
        melding("Receptinhoud opgeslagen","ok");
        await refresh();
      }
      function save(title:string,fields:Node[],path:string,body:()=>object,id?:string,root=base) {
        return h("details",{class:"engineering-details"},h("summary",{},title),h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
          e.preventDefault();
          if(!active())return;
          try{await mutate(id?"PATCH":"POST",root+"/"+path+(id?"/"+id:""),{expected_change_no:data.change_no,...body()});}
          catch(e){if(active())refusalNear()(e);}
        }},fields,h("button",{class:"knop knop-hoofd",type:"submit"},"Opslaan")));
      }
      function remove(path:string,id:string,label:string,root=base) {
        return h("button",{class:"knop knop-klein",type:"button",onclick:async()=>{
          if(active()&&window.confirm(label+" verwijderen uit dit concept?"))await mutate("DELETE",root+"/"+path+"/"+id+"?expected_change_no="+data.change_no);
        }},"Verwijderen");
      }
      function formulaForm(f?:Formula) {
        const quantity=exact(f?.reference_quantity??"",true);
        const u=choice(unitOptions,f?.reference_unit_id??"");
        return save(f?"Referentieformule wijzigen":"Referentieformule aanmaken",[field("Referentiehoeveelheid",quantity),field("Referentie-eenheid",u)],"formulas",()=>{
          const selected=unit(u.value);
          if(!selected)throw Error("Kies een cataloguseenheid.");
          return {reference_quantity:quantity.value.trim(),reference_unit:selected.symbol,reference_unit_id:selected.id};
        },f?.id);
      }
      function parameterForm(p?:Parameter) {
        const element=choice(elementOptions,p?.procedural_element_id??"");
        const code=input(p?.code??"",100),name=input(p?.name??"");
        const type=choice([{id:"decimal",label:"Decimaal"},{id:"integer",label:"Geheel getal"},{id:"boolean",label:"Ja/nee"},{id:"text",label:"Tekst"}],p?.data_type??"decimal");
        const u=choice(unitOptions,p?.measurement_unit_id??"");
        const frequency=input(p?.frequency??"",10000),activity=input(p?.responsible_activity??"",10000);
        const required=h("input",{type:"checkbox",checked:p?.required??true}),critical=h("input",{type:"checkbox",checked:p?.critical??false});
        function sync(){u.disabled=!numeric(type.value);u.required=numeric(type.value);}
        type.addEventListener("change",sync);sync();
        return save(p?"Parameter wijzigen":"Nieuwe parameter",[
          field("Procedure-element",element),field("Code",code),field("Naam",name),field("Datatype",type),field("Cataloguseenheid (numeriek)",u),
          field("Meetfrequentie",frequency),field("Verantwoordelijke activiteit",activity),field("Verplicht",required),field("Kritisch",critical)
        ],"parameters",()=>{
          const selected=numeric(type.value)?unit(u.value):undefined;
          if(numeric(type.value)&&!selected)throw Error("Numerieke parameter vereist een cataloguseenheid.");
          return {procedural_element_id:element.value,code:code.value.trim(),name:name.value.trim(),data_type:type.value,unit:selected?.symbol??null,
            frequency:frequency.value.trim(),responsible_activity:activity.value.trim(),required:required.checked,critical:critical.checked,measurement_unit_id:selected?.id??null};
        },p?.id);
      }
      function limitForm(p:Parameter,l?:Limit) {
        const available=(Object.keys(categories) as Category[]).filter(c=>c===l?.category||!data.parameter_limits.some(x=>x.parameter_id===p.id&&x.category===c));
        const category=choice(available.map(c=>({id:c,label:categories[c]})),l?.category??"");
        const target=exact(l?.target_value),lower=exact(l?.lower_value),upper=exact(l?.upper_value);
        const scaling=choice([{id:"fixed",label:"Vast"},{id:"linear",label:"Lineair"}],l?.scaling??"fixed");
        const uitleg=h("p",{class:"sub","aria-live":"polite"});
        const onderLabel=h("span",{},"Ondergrens"),bovenLabel=h("span",{},"Bovengrens");
        function sync(){
          const gekozen=available.includes(category.value as Category);
          const isTarget=category.value==="target";
          target.disabled=!gekozen||!isTarget;target.required=gekozen&&isTarget;
          lower.disabled=!gekozen||isTarget;upper.disabled=!gekozen||isTarget;
          lower.required=false;upper.required=false;
          const naam=gekozen?categories[category.value as Category]:"";
          onderLabel.textContent=gekozen&&!isTarget?naam+" — ondergrens":"Ondergrens";
          bovenLabel.textContent=gekozen&&!isTarget?naam+" — bovengrens":"Bovengrens";
          uitleg.textContent=!gekozen?"Kies eerst een categorie; daarna worden de toepasselijke invoervelden beschikbaar.":
            isTarget?"Gewenste waarde van de parameter. Dit is geen onder- of bovengrens.":
            category.value==="process_limit"?"Procesgrenzen: toegestane proceswaarden, niet de statistische regelgrenzen.":
            category.value==="specification_limit"?"Specificatiegrenzen: eisen aan het product of resultaat.":
            category.value==="operating_tolerance"?"Bedrijfstolerantie: toegestane waarden binnen deze bedrijfsvoorwaarde.":
            "Statistische beheersgrenzen: afzonderlijk vastgelegde statistische voorwaarden; geen productspecificatie.";
        }
        category.addEventListener("change",sync);sync();
        return save(l?"Voorwaarde wijzigen":"Voorwaarde toevoegen",[
          field("Categorie",category),uitleg,field("Doelwaarde",target),h("label",{},onderLabel,lower),h("label",{},bovenLabel,upper),field("Schaling",scaling)
        ],"parameter-limits",()=>{
          if(!available.includes(category.value as Category))throw Error("Kies eerst een categorie.");
          const isTarget=category.value==="target";
          const lo=isTarget?null:decimalValue(lower),hi=isTarget?null:decimalValue(upper);
          if(!isTarget&&lo===null&&hi===null)throw Error("Geef ten minste één grens op.");
          return {parameter_id:p.id,data_type:p.data_type,category:category.value,target_value:isTarget?decimalValue(target):null,lower_value:lo,upper_value:hi,scaling:scaling.value};
        },l?.id);
      }
      // D185: per meetveld van een gekoppelde stap een bewuste keuze: stapgrens overnemen, eigen grens, of geen grens met reden.
      const fieldLimits=bindings.field_limits??[];
      const missingLimits=()=>fieldLimits.filter(x=>x.state==="missing");
      const range=(lo:string|null|undefined,hi:string|null|undefined,u:string|null)=>(lo!=null&&hi!=null?dec(lo)+" tot "+dec(hi):hi!=null?"maximaal "+dec(hi):lo!=null?"minimaal "+dec(lo):"geen")+(u&&(lo!=null||hi!=null)?" "+readableUnit(u):"");
      function fieldLimitForm(phase:string,f:Bindings["fields"][number],lot:boolean) {
        const hasStep=f.step_lower!=null||f.step_upper!=null;
        const how=choice([...(hasStep?[{id:"step",label:"Stapgrens overnemen ("+range(f.step_lower,f.step_upper,f.eenheid)+")"}]:[]),{id:"own",label:"Eigen grens vastleggen"},{id:"none",label:"Bewust geen grens"}]);
        const lower=exact(),upper=exact(),reason=input("",500);
        const scale=choice([{id:"fixed",label:"Vast, bij elke batchgrootte gelijk"},...(lot?[]:[{id:"linear",label:"Schaalt mee met de batchgrootte"}])],"fixed");
        const own=h("div",{hidden:true},field("Ondergrens",lower),field("Bovengrens",upper),field("Schaling",scale),
          h("p",{class:"sub"},lot?"Leg bij onderdeel 7 vast of deze grens met het lot meeschaalt.":"Schaalt de grens mee, geef hem dan op voor de referentiehoeveelheid"+(data.formulas[0]?" ("+dec(data.formulas[0].reference_quantity)+" "+data.formulas[0].reference_unit+")":"")+"."));
        const none=h("div",{hidden:true},field("Waarom geen grens",reason));
        const sync=()=>{own.hidden=how.value!=="own";none.hidden=how.value!=="none";lower.disabled=upper.disabled=scale.disabled=own.hidden;reason.disabled=none.hidden;};
        how.addEventListener("change",sync);sync();
        return h("details",{class:"engineering-details"},h("summary",{},"Grens kiezen voor "+f.code),h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
          e.preventDefault();
          if(!active())return;
          const lo=decimalValue(lower),hi=decimalValue(upper);
          if(how.value==="own"&&lo===null&&hi===null){error.textContent="Geef een ondergrens, een bovengrens of allebei.";return;}
          await mutate("PUT",prefix+"/field-limits",{expected_change_no:data.change_no,procedural_element_id:phase,veld_id:f.id,choice:how.value,
            ...(how.value==="own"?{lower_value:lo,upper_value:hi,scaling:scale.value}:how.value==="none"?{reason:reason.value.trim()}:{})});
        }},field("Grens",how),own,none,h("button",{class:"knop knop-hoofd",type:"submit"},"Vastleggen")));
      }
      const routeOrder=(id:string)=>bindings.route_steps.find(x=>x.id===id)?.plek??Number.MAX_SAFE_INTEGER;
      const lotBasisText=(l:Limit)=>{
        const basis=requirements.lot_scales?.find(x=>x.parameter_id===l.parameter_id&&x.category===l.category)?.basis;
        return basis==="batch_count"?"per aantal batches":basis==="lot_quantity"?"schaalt mee met de lothoeveelheid":basis==="measured_mass"?"per gemeten massa":basis==="fixed"?"vast":"⚠ grondslag nog kiezen bij onderdeel 7";
      };
      function fieldLimitOverview() {
        return h("div",{class:"content-group","data-field-limits":""},h("h5",{},"Meetvelden en grenzen"),
          h("p",{class:"sub"},"Een grens geldt alleen als hij hier in het recept is vastgelegd. De stapgrens uit Beheer is een voorstel en geldt niet vanzelf."),
          ...(fieldLimits.length?[]:[h("p",{class:"leeg"},"Nog geen receptfase aan een processtap gekoppeld.")]),
          ...bindings.step_bindings.filter(b=>fieldLimits.some(x=>x.procedural_element_id===b.procedural_element_id)).sort((a,b)=>routeOrder(a.processtap_id)-routeOrder(b.processtap_id)).map(b=>h("div",{},
            h("p",{},h("strong",{},b.element_code+" · "+b.processtap_code+" "+b.processtap_naam)),
            ...fieldLimits.filter(x=>x.procedural_element_id===b.procedural_element_id).map(x=>{
              const f=bindings.fields.find(y=>y.id===x.veld_id);
              if(!f)return h("p",{class:"sub"},"Meetveld hoort niet meer bij de route.");
              const p=data.parameters.find(q=>q.procedural_element_id===b.procedural_element_id&&bindings.parameter_bindings.some(y=>y.parameter_id===q.id&&y.veld_id===f.id));
              const text=x.state==="limit"?data.parameter_limits.filter(l=>l.parameter_id===p?.id&&["process_limit","operating_tolerance","specification_limit"].includes(l.category))
                  .map(l=>categories[l.category].toLowerCase()+" "+range(l.lower_value,l.upper_value,p?.unit??null)+", "+(b.execution_level==="lot"?lotBasisText(l):l.scaling==="linear"?"schaalt mee":"vast")).join(" · ")
                :x.state==="stated_none"?"bewust geen grens: "+(p?.no_limit_reason??"")
                :x.state==="specification"?"productspecificatie van Kwaliteit geldt":"⚠ nog geen keuze gemaakt";
              return h("div",{class:"koppeling","data-field":f.code,"data-limit-state":x.state},h("p",{},f.code+" "+f.naam+" — "+text),
                editable&&(x.state==="missing"||x.state==="stated_none")?fieldLimitForm(b.procedural_element_id,f,b.execution_level==="lot"):null);
            }))));
      }
      const bindingsRoot=prefix+"/execution-bindings";
      function parameterBinding(p:Parameter) {
        const existing=bindings.parameter_bindings.find(b=>b.parameter_id===p.id);
        const step=bindings.step_bindings.find(b=>b.procedural_element_id===p.procedural_element_id);
        if(existing)return h("div",{class:"koppeling"},h("p",{},p.code+" → "+existing.veld_code+" "+existing.veld_naam+" ("+(existing.veld_eenheid??"geen eenheid")+(existing.veld_decimalen!==null?", "+existing.veld_decimalen+" decimalen":"")+")"),
          editable?remove("parameters",existing.id,"Koppeling van parameter "+p.code,bindingsRoot):null);
        if(!numeric(p.data_type))return h("p",{class:"sub"},"Geen numerieke invoerveldkoppeling voor dit datatype.");
        if(!step)return h("p",{class:"sub"},"Koppel eerst de receptfase aan een processtap onder Procedure en afhankelijkheden.");
        const fields=bindings.fields.filter(f=>f.processtap_id===step.processtap_id&&(f.eenheid??"").trim()===(p.unit??"").trim()&&!bindings.parameter_bindings.some(b=>b.veld_id===f.id));
        const veld=choice(fields.map(f=>({id:f.id,label:step.processtap_code+" · "+f.code+" — "+f.naam+" ("+(f.eenheid??"geen eenheid")+")"})));
        return h("div",{},h("p",{class:"sub"},"Nog geen invoerveld gekoppeld · "+step.processtap_code+" "+step.processtap_naam),
          editable&&fields.length?save("Parameter koppelen aan invoerveld",[field("Invoerveld",veld)],"parameters",()=>({parameter_id:p.id,veld_id:veld.value}),undefined,bindingsRoot):null,
          editable&&!fields.length?h("p",{class:"sub"},"Geen ongekoppelde invoervelden met dezelfde eenheid bij deze processtap."):null);
      }
      // #149: vooraf goedgekeurde uitvoeringskeuzes (klasse 1) en aanpasbare instructies (klasse 2); vorm en grenzen toetst de database.
      const optionsRoot=prefix+"/execution-options";
      const optionParameters=data.parameters.filter(p=>numeric(p.data_type)&&data.parameter_limits.some(l=>l.parameter_id===p.id&&["target","operating_tolerance","process_limit"].includes(l.category)));
      const phaseInstructions=requirements.instructions.filter(r=>procedure.elements.find(e=>e.id===r.procedural_element_id)?.kind==="phase");
      const optionText=(o:ExecutionOption)=>[o.target_value!==null?"doelwaarde "+o.target_value:null,
        o.tolerance_lower!==null||o.tolerance_upper!==null?"bedrijfstolerantie "+(o.tolerance_lower??"—")+" tot "+(o.tolerance_upper??"—"):null,
        o.process_lower!==null||o.process_upper!==null?"procesgrens "+(o.process_lower??"—")+" tot "+(o.process_upper??"—"):null].filter(Boolean).join(" · ");
      function optionForm() {
        const parameter=choice(optionParameters.map(p=>({id:p.id,label:p.code+" — "+p.name+" ("+(readableUnit(p.unit)||"geen eenheid")+")"})),"");
        const code=input("",40),name=input("",200);
        const target=exact(),tl=exact(),tu=exact(),pl=exact(),pu=exact();
        return save("Nieuwe uitvoeringskeuze",[field("Parameter",parameter),field("Code keuze",code),field("Naam keuze",name),field("Doelwaarde",target),
          field("Bedrijfstolerantie ondergrens",tl),field("Bedrijfstolerantie bovengrens",tu),field("Procesgrens ondergrens",pl),field("Procesgrens bovengrens",pu)],
          "execution-options",()=>({parameter_id:parameter.value,code:code.value.trim(),name:name.value.trim(),values:{target_value:decimalValue(target),
            tolerance_lower:decimalValue(tl),tolerance_upper:decimalValue(tu),process_lower:decimalValue(pl),process_upper:decimalValue(pu)}}),undefined,prefix);
      }
      function adjustableToggle(r:Instruction,on:boolean) {
        return h("button",{class:"knop knop-klein",type:"button",onclick:()=>mutate("PUT",optionsRoot+"/instructions/"+r.id,{expected_change_no:data.change_no,adjustable:!on})},
          on?"Niet meer aanpasbaar maken":"Aanpasbaar maken");
      }
      const materialLabel=(m:MaterialReference)=>m.material_code+" — "+m.name+" · revisie "+m.revision+" ("+(readableUnit(m.unit)||"geen eenheid")+")";
      // Only explicitly mapped, internally consistent material revisions are selectable.
      // Historical unmapped requirements remain visible, but can only be corrected
      // by an explicit selection of a mapped revision (never a guessed conversion).
      const usableMaterials=references.materials.filter(m=>m.measurement_unit_id!==null&&m.unit!==null&&unit(m.measurement_unit_id)?.symbol===m.unit);
      function materialForm(m?:MaterialRequirement) {
        const formula=choice(data.formulas.map(f=>({id:f.id,label:dec(f.reference_quantity)+" "+f.reference_unit})),m?.formula_id??data.formulas[0]?.id??"");
        const element=choice(elementOptions,m?.procedural_element_id??"",false);
        const material=choice(usableMaterials.map(r=>({id:r.id,label:materialLabel(r)})),m?.material_version_id??"");
        const code=input(m?.code??"",100);
        const direction=choice([{id:"input",label:"Input (benodigd materiaal)"},{id:"output",label:"Output (ontstaan materiaal)"}],m?.direction??"input");
        const quantity=exact(m?.quantity??"",true);
        const scaling=choice([{id:"fixed",label:"Vast"},{id:"linear",label:"Lineair"}],m?.scaling??"fixed");
        const unitText=h("p",{class:"sub","aria-live":"polite"});
        function sync(){
          const selected=usableMaterials.find(r=>r.id===material.value);
          unitText.textContent=selected?"Eenheid uit materiaalrevisie: "+selected.unit:"Kies een expliciet gekoppelde materiaalrevisie.";
        }
        material.addEventListener("change",sync);sync();
        return save(m?"Materiaalvereiste wijzigen":"Materiaalvereiste toevoegen",[
          field("Referentieformule",formula),field("Procedure-element (optioneel)",element),
          field("Materiaalrevisie",material),unitText,field("Code vereiste",code),field("Richting",direction),
          field("Hoeveelheid bij referentieformule",quantity),field("Schaling",scaling)
        ],"material-requirements",()=>{
          const selected=usableMaterials.find(r=>r.id===material.value);
          if(!selected||selected.unit===null||selected.measurement_unit_id===null)throw Error("Kies een materiaalrevisie met expliciete cataloguseenheid.");
          return {formula_id:formula.value,procedural_element_id:element.value||null,material_version_id:selected.id,
            code:code.value.trim(),direction:direction.value,quantity:quantity.value.trim(),unit:selected.unit,
            scaling:scaling.value,measurement_unit_id:selected.measurement_unit_id};
        },m?.id);
      }
      const requirementsRoot=prefix+"/requirements";
      const classReferences=references.equipment_classes??[];
      const propertyReferences=references.equipment_properties??[];
      const classOptions=classReferences.map(c=>({id:c.id,label:c.code+" — "+c.name}));
      const propertyOptions=propertyReferences.map(p=>({id:p.id,label:p.code+" — "+p.name+" ("+readableUnit(unit(p.measurement_unit_id)?.symbol??p.measurement_unit_id)+")"}));
      function equipmentForm(r?:EquipmentRequirement) {
        const element=choice(elementOptions,r?.procedural_element_id??"");
        const code=input(r?.code??"",100),equipmentClass=choice(classOptions,r?.equipment_class_id??"");
        const description=input(r?.description??"",10000);
        const count=h("input",{type:"number",min:1,max:2147483647,step:1,required:true,value:String(r?.required_count??1)});
        const capacity=exact(r?.minimum_capacity??"");
        const capacityProperty=choice(propertyOptions,r?.capacity_property_definition_id??"",false);
        const capacityInfo=h("p",{class:"sub","aria-live":"polite"});
        function sync(){
          const hasCapacity=capacity.value.trim()!=="";
          capacityProperty.disabled=!hasCapacity;
          capacityProperty.required=hasCapacity;
          const p=propertyReferences.find(p=>p.id===capacityProperty.value);
          capacityInfo.textContent=!hasCapacity?"Geen capaciteitseis.":p?"Cataloguseenheid: "+readableUnit(unit(p.measurement_unit_id)?.symbol??p.measurement_unit_id):"Kies expliciet een eigenschap.";
        }
        capacity.addEventListener("input",sync);capacityProperty.addEventListener("change",sync);sync();
        return save(r?"Equipmentvereiste wijzigen":"Equipmentvereiste toevoegen",[
          field("Procedure-element",element),field("Code vereiste",code),
          field("Equipmentklasse",equipmentClass),field("Omschrijving",description),
          field("Vereist aantal",count),field("Minimumcapaciteit (optioneel)",capacity),field("Capaciteitseigenschap",capacityProperty),capacityInfo
        ],"linked-equipment-requirements",()=>{
          const n=Number(count.value),value=decimalValue(capacity);
          if(!classReferences.some(c=>c.id===equipmentClass.value))throw Error("Kies een bekende middelklasse.");
          if(!Number.isInteger(n)||n<1||n>2147483647)throw Error("Geef een geldig positief geheel aantal op.");
          const p=propertyReferences.find(p=>p.id===capacityProperty.value);
          if(value!==null&&(!/^[0-9]+(?:\.[0-9]+)?$/.test(value)||!/[1-9]/.test(value)||!p||!unit(p.measurement_unit_id)))throw Error("Minimumcapaciteit vereist een positieve waarde en expliciete cataloguseigenschap.");
          if(value!==null&&r?.minimum_capacity!==null&&r?.capacity_unit_id&&p?.measurement_unit_id!==r.capacity_unit_id)throw Error("De bestaande capaciteit heeft een andere eenheid. Leg eerst een nieuwe capaciteitseis vast; geen automatische omzetting.");
          return {procedural_element_id:element.value,code:code.value.trim(),equipment_class_id:equipmentClass.value,
            description:description.value.trim(),required_count:n,minimum_capacity:value,capacity_property_definition_id:value===null?null:capacityProperty.value};
        },r?.id,requirementsRoot);
      }
      function personnelForm(r?:PersonnelRequirement) {
        const element=choice(elementOptions,r?.procedural_element_id??"");
        const code=input(r?.code??"",100);
        const qualification=choice(references.qualifications.map(q=>({id:q.code,label:q.code+" — "+q.description})),r?.qualification_code??"");
        const count=h("input",{type:"number",min:1,max:2147483647,step:1,required:true,value:String(r?.required_count??1)});
        return save(r?"Personeelsvereiste wijzigen":"Personeelsvereiste toevoegen",[
          field("Procedure-element",element),field("Code vereiste",code),
          field("Vereiste kwalificatie",qualification),field("Vereist aantal gekwalificeerde personen",count)
        ],"personnel-requirements",()=>{
          const n=Number(count.value);
          if(!Number.isInteger(n)||n<1||n>2147483647)throw Error("Geef een geldig positief geheel aantal op.");
          if(!references.qualifications.some(q=>q.code===qualification.value))throw Error("Kies een bekende kwalificatie.");
          if(!elementOptions.some(e=>e.id===element.value))throw Error("Kies een procedure-element uit deze receptversie.");
          if(requirements.personnel_requirements.some(x=>x.id!==r?.id&&x.procedural_element_id===element.value&&x.qualification_code===qualification.value))throw Error("Deze kwalificatie is al vereist voor dit procedure-element.");
          return {procedural_element_id:element.value,code:code.value.trim(),qualification_code:qualification.value,required_count:n};
        },r?.id,requirementsRoot);
      }
      function instructionForm(r?:Instruction) {
        const element=choice(elementOptions,r?.procedural_element_id??"");
        const code=input(r?.code??"",100);
        const position=h("input",{type:"number",min:1,max:2147483647,step:1,required:true,value:String(r?.position??1)});
        const instruction=h("textarea",{required:true,maxlength:10000,rows:4},r?.instruction_text??"");
        const confirmation=h("input",{type:"checkbox",checked:r?.confirmation_required??false});
        return save(r?"Instructie wijzigen":"Instructie toevoegen",[
          field("Procedure-element",element),field("Code instructie",code),field("Positie binnen element",position),
          field("Instructietekst",instruction),field("Bevestiging verplicht",confirmation)
        ],"instructions",()=>{
          const n=Number(position.value);
          if(!Number.isInteger(n)||n<1||n>2147483647)throw Error("Geef een geldige positieve positie op.");
          if(!elementOptions.some(e=>e.id===element.value))throw Error("Kies een procedure-element uit deze versie.");
          if(!instruction.value.trim())throw Error("Geef een instructietekst op.");
          if(requirements.instructions.some(x=>x.id!==r?.id&&x.procedural_element_id===element.value&&x.position===n))throw Error("Deze positie is al in gebruik binnen dit procedure-element.");
          return {procedural_element_id:element.value,code:code.value.trim(),position:n,instruction_text:instruction.value.trim(),confirmation_required:confirmation.checked};
        },r?.id,requirementsRoot);
      }
      const specificationLimits=data.parameter_limits.filter(l=>l.category==="specification_limit");
      function specificationLabel(l:Limit) {
        const p=data.parameters.find(p=>p.id===l.parameter_id);
        const e=procedure.elements.find(e=>e.id===p?.procedural_element_id);
        return (e?e.code+" · ":"")+(p?p.code+" — "+p.name:l.parameter_id)+" · "+(l.lower_value===null?"—":dec(l.lower_value))+" tot "+(l.upper_value===null?"—":dec(l.upper_value))+(p?.unit?" "+readableUnit(p.unit):"");
      }
      function specificationForm(r?:SpecificationLink) {
        const available=specificationLimits.filter(l=>!requirements.specification_links.some(x=>x.id!==r?.id&&x.parameter_limit_id===l.id));
        const limit=choice(available.map(l=>({id:l.id,label:specificationLabel(l)})),r?.parameter_limit_id??"");
        const code=input(r?.code??"",100),description=input(r?.description??"",10000);
        return save(r?"Specificatiekoppeling wijzigen":"Specificatiekoppeling toevoegen",[
          field("Exacte specificatiegrens binnen deze revisie",limit),field("Code koppeling",code),field("Omschrijving",description)
        ],"specification-links",()=>{
          if(!available.some(l=>l.id===limit.value))throw Error("Kies een nog niet gekoppelde specificatiegrens uit deze revisie.");
          return {parameter_limit_id:limit.value,code:code.value.trim(),description:description.value.trim()};
        },r?.id,requirementsRoot);
      }
      function lotForm(r?:LotRule) {
        const count=h("input",{type:"number",min:1,max:50,step:1,required:true,value:r?String(r.nominal_batch_count):""});
        const approval=h("input",{type:"checkbox",checked:r?.deviation_approval_required??false});
        return save(r?"Lotnorm wijzigen":"Lotnorm vastleggen",[
          field("Nominaal aantal batches per lot (1–50)",count),
          h("p",{class:"sub"},"Bij afwijking is een reden altijd verplicht."),
          field("Onafhankelijke goedkeuring bij afwijking vereist",approval)
        ],"lot-rules",()=>{
          const n=Number(count.value);
          if(!Number.isInteger(n)||n<1||n>50)throw Error("Kies een geheel aantal batches van 1 tot 50.");
          return {nominal_batch_count:n,deviation_approval_required:approval.checked};
        },r?.id,requirementsRoot);
      }
      // D148: lotfasen, de vormingsfase en per lotgrens de grondslag (D140).
      const lotPhases=bindings.step_bindings.filter(b=>b.execution_level==="lot");
      const lotParameters=data.parameters.filter(p=>lotPhases.some(b=>b.procedural_element_id===p.procedural_element_id));
      const codeOf=(l:Limit)=>lotParameters.find(p=>p.id===l.parameter_id)?.code??"";
      const lotCategoryOrder=Object.keys(categories);
      const lotLimits=data.parameter_limits.filter(l=>lotParameters.some(p=>p.id===l.parameter_id))
        .sort((a,b)=>codeOf(a).localeCompare(codeOf(b),"nl")||lotCategoryOrder.indexOf(a.category)-lotCategoryOrder.indexOf(b.category));
      const lotScales=requirements.lot_scales??[];
      const scaleOf=(l:Limit)=>lotScales.find(s=>s.parameter_id===l.parameter_id&&s.category===l.category);
      // D151: massa van de batches (opgeteld) of een weging in een eerdere lotfase (bij de start van de stap vastgezet).
      const massSources=()=>data.parameters.filter(p=>numeric(p.data_type)&&(requirements.direct_lot!==true||lotParameters.includes(p))).map(p=>({id:p.id,
        label:p.code+" — "+p.name+(lotParameters.includes(p)?" (lotweging)":" (batches)")}));
      const aggregationOf=(id:string)=>lotParameters.some(p=>p.id===id)?"lot_measurement":"sum_participating_batches";
      const basisLabel:Record<LotBasis,string>={fixed:"Vast",batch_count:"Per aantal batches",measured_mass:"Per gemeten massa",lot_quantity:"Met de lothoeveelheid mee"};
      // D199: een recept dat rechtstreeks een lot maakt, kent geen batches; de geplande lothoeveelheid is daar de grondslag.
      const direct=requirements.direct_lot===true;
      const basisOptions=(direct?["fixed","lot_quantity","measured_mass"]:["fixed","batch_count","measured_mass"]) as LotBasis[];
      const massLabel=direct?"Massa van (een weging in een eerdere stap van dit lot)":"Massa van (batchparameter: opgeteld over de batches; lotweging: bij de start van de stap)";
      const referenceLabel=direct?"Referentiemassa (bij de referentiehoeveelheid)":"Referentiemassa (bij de lotnorm)";
      const basisField=direct?"Grondslag voor dit lot":"Grondslag bij lotvorming";
      // D151: materialen in lotfasen met hun lotgrondslag.
      const lotMaterials=data.material_requirements.filter(m=>lotPhases.some(b=>b.procedural_element_id===m.procedural_element_id))
        .sort((a,b)=>a.code.localeCompare(b.code,"nl"));
      const materialScaleOf=(m:MaterialRequirement)=>(requirements.lot_material_scales??[]).find(s=>s.material_requirement_id===m.id);
      async function put(path:string,body:object) {
        if(!active()||busy||!editable)return;
        busy=true;error.textContent="";
        const showRefusal=refusalNear();
        try{await stuur("PUT",requirementsRoot+"/"+path,{expected_change_no:data.change_no,...body});}
        catch(e){if(active())showRefusal(e);return;}
        finally{busy=false;}
        if(!active())return;
        melding("Receptinhoud opgeslagen","ok");
        await refresh();
      }
      // D199: met batches of rechtstreeks een lot. Wisselen wist wat bij de andere manier hoort; daarom eerst een bevestiging.
      function productionMode() {
        const text=direct?"Dit recept maakt rechtstreeks een lot, zonder batches. Elke stap loopt per lot en het lotnummer staat vast zodra het lot is gepland."
          :"Dit recept maakt batches, die later samen een lot worden.";
        const change=async()=>{
          const r=await vraag(direct?"Terug naar een recept met batches?":"Rechtstreeks een lot maken?",[],direct?"Met batches":"Zonder batches",
            direct?"De stappen lopen weer zoals in Beheer is ingesteld. Grondslagen op de lothoeveelheid vervallen; lotnorm en vormingsfase leg je opnieuw vast."
              :"Lotnorm, vormingsfase en grondslagen op batches vervallen. Kies daarna per grens en per materiaal een nieuwe grondslag.");
          if(r)await put("production-mode",{direct_lot:!direct});
        };
        return h("div",{class:"production-mode"},h("p",{},text),
          editable?h("button",{type:"button",class:"knop",onclick:()=>void change()},direct?"Terug naar batches":"Zonder batches: rechtstreeks een lot"):null);
      }
      function formationForm() {
        const phase=choice(lotPhases.map(b=>({id:b.id,label:b.element_code+" — "+b.processtap_naam})),requirements.lot_formation?.step_binding_id??"",false);
        return h("form",{class:"formulier-blok lot-formation",onsubmit:async(e:Event)=>{e.preventDefault();await put("lot-formation",{step_binding_id:phase.value||null});}},
          field("Vormingsfase (de eerste verplichte lotfase)",phase),h("button",{class:"knop knop-hoofd",type:"submit"},"Vormingsfase opslaan"));
      }
      function scaleForm(l:Limit) {
        const current=scaleOf(l);
        const parameter=lotParameters.find(p=>p.id===l.parameter_id)!;
        const basis=choice(basisOptions.map(b=>({id:b,label:basisLabel[b]})),current?.basis??"",false);
        const massParameter=choice(massSources(),current?.mass_parameter_id??"",false);
        const massUnit=choice(unitOptions,current?.mass_unit_id??"",false);
        const reference=exact(current?.reference_mass??"");
        const mass=h("div",{class:"lot-mass"},field(massLabel,massParameter),field("Eenheid van de massa",massUnit),field(referenceLabel,reference));
        const sync=()=>{mass.hidden=basis.value!=="measured_mass";};
        basis.addEventListener("change",sync);sync();
        return h("form",{class:"formulier-blok lot-scale","data-limit":l.id,onsubmit:async(e:Event)=>{
          e.preventDefault();
          const b=basis.value as LotBasis|"";
          await put("lot-scales",{parameter_id:l.parameter_id,category:l.category,basis:b||null,
            ...(b==="measured_mass"?{mass_parameter_id:massParameter.value||null,mass_unit_id:massUnit.value||null,
              reference_mass:decimalValue(reference as HTMLInputElement),aggregation:aggregationOf(massParameter.value)}:{})});
        }},
          h("p",{},h("strong",{},parameter.code)," · "+categories[l.category]+" "+[l.target_value,l.lower_value,l.upper_value].filter(x=>x!==null).map(x=>dec(x)).join(" – ")+(parameter.unit?" "+readableUnit(parameter.unit):"")),
          field(basisField,basis),mass,
          editable?h("button",{class:"knop knop-klein",type:"submit"},"Grondslag opslaan"):null);
      }
      function materialScaleForm(m:MaterialRequirement) {
        const current=materialScaleOf(m);
        const basis=choice(basisOptions.map(b=>({id:b,label:basisLabel[b]})),current?.basis??"",false);
        const massParameter=choice(massSources(),current?.mass_parameter_id??"",false);
        const massUnit=choice(unitOptions,current?.mass_unit_id??"",false);
        const reference=exact(current?.reference_mass??"");
        const mass=h("div",{class:"lot-mass"},field(massLabel,massParameter),field("Eenheid van de massa",massUnit),field(referenceLabel,reference));
        const sync=()=>{mass.hidden=basis.value!=="measured_mass";};
        basis.addEventListener("change",sync);sync();
        return h("form",{class:"formulier-blok lot-material-scale","data-material":m.id,onsubmit:async(e:Event)=>{
          e.preventDefault();
          const b=basis.value as LotBasis|"";
          await put("lot-material-scales",{material_requirement_id:m.id,basis:b||null,
            ...(b==="measured_mass"?{mass_parameter_id:massParameter.value||null,mass_unit_id:massUnit.value||null,
              reference_mass:decimalValue(reference as HTMLInputElement),aggregation:aggregationOf(massParameter.value)}:{})});
        }},
          h("p",{},h("strong",{},m.code)," · "+dec(m.quantity)+" "+readableUnit(m.unit)+(m.scaling==="linear"?" · zet de receptschaling op vast":"")),
          field(basisField,basis),mass,
          editable?h("button",{class:"knop knop-klein",type:"submit"},"Grondslag opslaan"):null);
      }
      const otherVersions=productVersions.filter(v=>v.id!==version.id);
      const availableVersions=(r?:CompatibilityRule)=>otherVersions.filter(v=>!requirements.compatibility_rules.some(x=>x.id!==r?.id&&x.other_recipe_version_id===v.id));
      function compatibilityForm(r?:CompatibilityRule) {
        const available=availableVersions(r);
        const other=choice(available,r?.other_recipe_version_id??"");
        const reason=h("textarea",{required:true,maxlength:10000,rows:3},r?.reason??"");
        return save(r?"Incompatibiliteit wijzigen":"Incompatibiliteit vastleggen",[
          field("Andere receptrevisie van hetzelfde product",other),field("Reden incompatibiliteit",reason)
        ],"compatibility-rules",()=>{
          if(!available.some(v=>v.id===other.value))throw Error("Kies een andere, nog niet uitgesloten revisie van hetzelfde product.");
          if(!reason.value.trim())throw Error("Geef een reden voor incompatibiliteit op.");
          return {other_recipe_version_id:other.value,reason:reason.value.trim()};
        },r?.id,requirementsRoot);
      }
      const scalingRoot=prefix+"/scaling";
      function scalingRuleForm(r?:ScalingRule) {
        const code=input(r?.code??"",100);
        const description=h("textarea",{required:true,maxlength:10000,rows:3},r?.description??"");
        const kind=choice(Object.entries(ruleKinds).map(([id,label])=>({id,label})),r?.rule_kind??"");
        const output=choice(unitOptions,r?.output_unit_id??"");
        const source=h("textarea",{required:true,maxlength:10000,rows:3},r?.source_reference??"");
        const applicability=h("textarea",{required:true,maxlength:10000,rows:3},r?.applicability??"");
        return save(r?"Schaalregel wijzigen":"Schaalregel definiëren",[
          field("Code schaalregel",code),field("Omschrijving",description),field("Type schaalregel",kind),
          field("Uitvoereenheid",output),field("Bronreferentie / onderbouwing",source),field("Toepassingsgebied en voorwaarden",applicability)
        ],"rules",()=>{
          if(!Object.prototype.hasOwnProperty.call(ruleKinds,kind.value)||!unit(output.value))throw Error("Kies een geldig regeltype en cataloguseenheid.");
          if(!code.value.trim()||!description.value.trim()||!source.value.trim()||!applicability.value.trim())throw Error("Vul alle verplichte gegevens in.");
          return {code:code.value.trim(),description:description.value.trim(),rule_kind:kind.value,output_unit_id:output.value,source_reference:source.value.trim(),applicability:applicability.value.trim()};
        },r?.id,scalingRoot);
      }
      const numericParameters=data.parameters.filter(p=>numeric(p.data_type)&&p.measurement_unit_id&&unit(p.measurement_unit_id));
      const batchUnit=data.formulas.length===1?data.formulas[0].reference_unit_id:null;
      function conversionChoices(from:string,to:string) {
        return catalog.versions.filter(v=>catalog.conversions.some(c=>c.id===v.conversion_id&&c.from_unit_id===from&&c.to_unit_id===to));
      }
      function conversionLabel(v:Catalog["versions"][number]) {
        const c=catalog.conversions.find(c=>c.id===v.conversion_id);
        return (c?(unit(c.from_unit_id)?.code??c.from_unit_id)+" → "+(unit(c.to_unit_id)?.code??c.to_unit_id):v.conversion_id)+" · revisie "+v.revision+" · factor "+v.factor_numerator+"/"+v.factor_denominator+" · offset "+v.additive_offset+" · "+v.source_reference;
      }
      function scalingInputForm(rule:ScalingRule,r?:ScalingInput) {
        const code=input(r?.code??"",100);
        const source=choice(Object.entries(sourceKinds).filter(([id])=>id!=="equipment_property"&&id!=="material_property").map(([id,label])=>({id,label})),r?.source_kind??"");
        const parameter=choice(numericParameters.map(p=>({id:p.id,label:p.code+" — "+p.name+" ("+readableUnit(p.unit)+")"})),r?.parameter_id??"",false);
        const constant=exact(r?.constant_value??"");
        const target=choice(unitOptions,r?.unit_id??"");
        const conversion=choice([], "", false);
        const sourceInfo=h("p",{class:"sub","aria-live":"polite"});
        const fromUnit=()=>source.value==="batch_quantity"?batchUnit:source.value==="parameter"?numericParameters.find(p=>p.id===parameter.value)?.measurement_unit_id??null:null;
        function sync(initial=false) {
          const k=source.value, from=fromUnit(), to=target.value;
          parameter.disabled=k!=="parameter";parameter.required=k==="parameter";
          constant.disabled=k!=="constant";constant.required=k==="constant";
          const needs=!!from&&!!to&&from!==to;
          const old=initial?r?.conversion_version_id??"":conversion.value;
          const versions=needs?conversionChoices(from!,to):[];
          conversion.replaceChildren(h("option",{value:""},"Kies expliciet een conversierevisie"),...versions.map(v=>h("option",{value:v.id},conversionLabel(v))));
          conversion.value=versions.some(v=>v.id===old)?old:"";
          conversion.disabled=!needs;conversion.required=needs;
          sourceInfo.textContent=k==="batch_quantity"||k==="parameter"?(from?"Broneenheid: "+readableUnit(unit(from)?.symbol??from)+(needs&&!versions.length?" — geen passende conversierevisie beschikbaar.":""):"Kies een bron met expliciete cataloguseenheid."):"Eenheid wordt expliciet bij deze invoer vastgelegd; geen conversie.";
        }
        for(const control of [source,parameter,target])control.addEventListener("change",()=>sync());
        sync(true);
        return save(r?"Schaalinvoer wijzigen":"Schaalinvoer toevoegen",[
          field("Code invoer",code),field("Brontype",source),field("Numerieke procesparameter",parameter),
          field("Exacte constante",constant),
          sourceInfo,field("Invoereenheid",target),field("Exacte conversierevisie indien nodig",conversion)
        ],"inputs",()=>{
          const k=source.value,from=fromUnit(),to=target.value;
          if(k==="equipment_property"||!Object.prototype.hasOwnProperty.call(sourceKinds,k)||!unit(to)||!code.value.trim())throw Error("Kies een brontype, eenheid en code.");
          const sourced=k==="batch_quantity"||k==="parameter";
          if(sourced&&(!from||!unit(from)))throw Error("Bron vereist een expliciete cataloguseenheid.");
          const needs=sourced&&from!==to;
          if(needs&&!conversionChoices(from!,to).some(v=>v.id===conversion.value))throw Error("Kies een passende exacte conversierevisie.");
          if(k==="constant"&&!constant.value.trim())throw Error("Geef een exacte constante op.");
          return {rule_id:rule.id,code:code.value.trim(),source_kind:k,parameter_id:k==="parameter"?parameter.value:null,
            equipment_property:null,constant_value:k==="constant"?constant.value.trim():null,
            unit_id:to,conversion_version_id:needs?conversion.value:null};
        },r?.id,scalingRoot);
      }
      function linkedScalingInputForm(rule:ScalingRule,r?:ScalingInput) {
        const code=input(r?.code??"",100);
        const property=choice(propertyOptions,r?.equipment_property_definition_id??"");
        const info=h("p",{class:"sub","aria-live":"polite"});
        function sync(){
          const p=propertyReferences.find(p=>p.id===property.value);
          info.textContent=p?"Cataloguseenheid: "+readableUnit(unit(p.measurement_unit_id)?.symbol??p.measurement_unit_id)+" — geen conversie.":"Kies expliciet een middeleneigenschap.";
        }
        property.addEventListener("change",sync);sync();
        return save(r?"Equipmentschaalbron koppelen of wijzigen":"Equipmentschaalbron toevoegen",[
          field("Code invoer",code),field("Equipmenteigenschap",property),info
        ],"linked-equipment-inputs",()=>{
          const p=propertyReferences.find(p=>p.id===property.value);
          if(!p||!unit(p.measurement_unit_id)||!code.value.trim())throw Error("Kies een bekende eigenschap met cataloguseenheid en code.");
          if(r&&p.measurement_unit_id!==r.unit_id)throw Error("De bestaande schaalbron heeft een andere eenheid. Geen automatische omzetting; maak zo nodig een nieuwe invoer.");
          return {rule_id:rule.id,code:code.value.trim(),equipment_property_definition_id:p.id};
        },r?.id,scalingRoot);
      }
      // #142 (D127/R2): dichtheid of molmassa van het materiaal van een materiaalvereiste; omzetting zichtbaar in de formule.
      function materialScalingInputForm(rule:ScalingRule,r?:ScalingInput) {
        const code=input(r?.code??"",100);
        const req=choice(data.material_requirements.map(m=>({id:m.id,label:m.code})),r?.material_requirement_id??"");
        const kind=choice([{id:"density",label:"Dichtheid (massa per volume)"},{id:"molar_mass",label:"Molmassa (massa per stofhoeveelheid)"}],r?.material_property_kind??"");
        const eh=choice(unitOptions,r?.unit_id??"");
        return save(r?"Materiaaleigenschap wijzigen":"Materiaaleigenschap als invoer",[field("Code invoer",code),field("Materiaalvereiste",req),field("Eigenschap",kind),field("Eenheid",eh),
          h("p",{class:"sub"},"De waarde komt bij de werkuitgifte uit de laatste revisie van die eigenschap van de materiaalversie; de eenheid moet daaraan gelijk zijn.")],
          "material-inputs",()=>({rule_id:rule.id,code:code.value.trim(),material_requirement_id:req.value,property_kind:kind.value,unit_id:eh.value}),r?.id,scalingRoot);
      }
      function scalingInputView(rule:ScalingRule,r:ScalingInput) {
        const v=catalog.versions.find(v=>v.id===r.conversion_version_id);
        const p=data.parameters.find(p=>p.id===r.parameter_id);
        const value=r.source_kind==="parameter"?(p?p.code+" — "+p.name:r.parameter_id):r.source_kind==="equipment_property"?r.equipment_property:r.source_kind==="constant"?r.constant_value
          :r.source_kind==="material_property"?(data.material_requirements.find(m=>m.id===r.material_requirement_id)?.code??"")+" · "+(r.material_property_kind==="density"?"dichtheid":"molmassa"):"Referentieformule";
        return h("details",{},h("summary",{},r.code+" · "+sourceKinds[r.source_kind]),
          h("p",{},(value??"Onbekend")+" · "+readableUnit(unit(r.unit_id)?.symbol??r.unit_id)),
          h("p",{class:"sub"},r.conversion_version_id?(v?conversionLabel(v):"Conversierevisie: "+r.conversion_version_id):"Geen conversie"),
          r.source_kind==="equipment_property"?h("p",{class:"sub"},r.equipment_property_definition_id?"Catalogusgebonden schaalbron":"Historische, ongekoppelde schaalbron; expliciete koppeling vereist."):null,
          editable&&unitOptions.length?(r.source_kind==="equipment_property"?linkedScalingInputForm(rule,r):r.source_kind==="material_property"?materialScalingInputForm(rule,r):scalingInputForm(rule,r)):null,
          editable?remove("inputs",r.id,"Schaalinvoer "+r.code,scalingRoot):null);
      }
      function expressionPane(rule:ScalingRule) {
        // W46-02-H: formule in gewone notatie; opgeslagen wordt dezelfde postfixreeks als voorheen.
        const inputs=scaling.inputs.filter(i=>i.rule_id===rule.id);
        const formulaInputs=inputs.map(i=>({id:i.id,code:i.code}));
        const stored=scaling.expressions.find(e=>e.rule_id===rule.id);
        const storedText=stored?formatFormula(stored.tokens,formulaInputs):null;
        const path=scalingRoot+"/rules/"+encodeURIComponent(rule.id)+"/expression";
        const formulaField=h("input",{type:"text",id:"formula-"+rule.id,autocomplete:"off",spellcheck:false,class:"formula-field",
          value:stored?formatFormula(stored.tokens,formulaInputs,true)??"":"",placeholder:inputs.length>1?inputs[0].code+" * "+inputs[1].code:inputs[0]?.code??""}) as HTMLInputElement;
        const parsed=h("p",{class:"sub","aria-live":"polite"});
        let current:ReturnType<typeof parseFormula>={ok:false,error:"Nog geen formule."};
        const same=(a:ScalingToken[],b:ScalingToken[])=>JSON.stringify(a)===JSON.stringify(b);
        const submit=h("button",{type:"button",class:"knop knop-hoofd",onclick:async()=>{
          if(!active()||!editable||!current.ok)return;
          await mutate("PUT",path,{expected_change_no:data.change_no,tokens:current.tokens});
        }},"Formule opslaan") as HTMLButtonElement;
        let trialGeneration=0, trialRunning=false;
        const invalidateTrial=()=>{trialGeneration++;trialResult.replaceChildren();};
        function check(){
          current=parseFormula(formulaField.value,formulaInputs);
          if(current.ok){
            const unchanged=!!stored&&same(current.tokens,stored.tokens);
            parsed.textContent=(unchanged?"Opgeslagen: ":"Wordt opgeslagen als: ")+formatFormula(current.tokens,formulaInputs)+
              " · uitvoer in "+readableUnit(unit(rule.output_unit_id)?.symbol??"?")+". De server controleert eenheden en dimensies.";
            parsed.classList.remove("foutmelding");
            submit.disabled=unchanged;
          }else{
            parsed.textContent=current.error;parsed.classList.toggle("foutmelding",formulaField.value.trim()!=="");
            submit.disabled=true;
          }
          trialButton.disabled=trialRunning||!stored||!(current.ok&&same(current.tokens,stored.tokens));
          trialHint.textContent=!stored?"Sla eerst een formule op; de proefberekening rekent met de opgeslagen formule.":
            !(current.ok&&same(current.tokens,stored.tokens))?"Sla de gewijzigde formule eerst op; de proefberekening rekent met de opgeslagen formule.":"";
        }
        formulaField.addEventListener("input",()=>{invalidateTrial();check();});
        const insert=(text:string)=>{
          const a=formulaField.selectionStart??formulaField.value.length,b=formulaField.selectionEnd??a;
          const before=formulaField.value.slice(0,a),after=formulaField.value.slice(b);
          const piece=(before&&!/\s$/.test(before)?" ":"")+text+(after&&!/^\s/.test(after)?" ":"");
          formulaField.value=before+piece+after;formulaField.focus();
          formulaField.setSelectionRange(before.length+piece.length,before.length+piece.length);invalidateTrial();check();
        };
        const chips=h("div",{class:"knoppen formula-chips"},
          ...inputs.map(i=>h("button",{type:"button",class:"knop knop-klein",onclick:()=>insert(i.code)},i.code+" ("+readableUnit(unit(i.unit_id)?.symbol??"?")+")")),
          ...["+","-","*","/","^","(",")"].map(t=>h("button",{type:"button",class:"knop knop-klein","aria-label":"Teken "+t,onclick:()=>insert(t)},t)));
        // Proefberekening via de server (0244): zelfde rekenregels als de werkuitgifte, niets wordt opgeslagen.
        const reference=data.formulas[0];
        const plannedField=h("input",{type:"text",inputmode:"decimal",id:"trial-"+rule.id,autocomplete:"off",value:reference?String(reference.reference_quantity):""}) as HTMLInputElement;
        const trialResult=h("div",{"aria-live":"polite"});
        const trialHint=h("p",{class:"sub"});
        const trialButton=h("button",{type:"button",class:"knop",onclick:async()=>{
          if(!active()||busy||trialRunning||!stored||!current.ok||!same(current.tokens,stored.tokens))return;
          const planned=plannedField.value.trim().replace(",",".");
          if(!/^[0-9]{1,12}(\.[0-9]{1,6})?$/.test(planned)||Number(planned)<=0){trialResult.replaceChildren(h("p",{class:"foutmelding"},"Geef een geplande hoeveelheid groter dan nul (hoogstens 6 decimalen)."));return;}
          const trial=++trialGeneration;
          const trialActive=()=>active()&&trial===trialGeneration;
          trialRunning=true;trialButton.disabled=true;trialResult.replaceChildren(h("p",{class:"sub"},"Bezig met rekenen…"));
          try{
            const r=await stuur<TrialResult>("POST",scalingRoot+"/rules/"+encodeURIComponent(rule.id)+"/trial",{planned_quantity:planned});
            if(!trialActive())return;
            if(r.status!=="ok"){trialResult.replaceChildren(h("p",{class:"foutmelding"},"Niet uit te rekenen: "+(r.message??"onbekende reden")));return;}
            const results=r.results??[];
            const groups=new Map<string,typeof results>();
            for(const result of results){
              const evidence=distinctCalculationInputs(result.inputs);
              const key=JSON.stringify(evidence);
              groups.set(key,[...(groups.get(key)??[]),result]);
            }
            trialResult.replaceChildren(
              h("p",{class:"sub"},"Gepland: "+dec(r.planned)+" "+(r.reference_unit??"")+" · Referentie: "+dec(r.reference)+" "+(r.reference_unit??"")),
              ...[...groups.values()].map(group=>h("section",{class:"trial-evidence"},
                ...group.map(x=>h("p",{class:"trial-output"},h("strong",{},x.target_code+": "+dec(x.value)+" "+readableUnit(x.output_unit)))),
                h("div",{class:"tabel-kader"},h("table",{class:"tabel compact"},h("thead",{},h("tr",{},h("th",{scope:"col"},"Invoer"),h("th",{scope:"col"},"Waarde"),h("th",{scope:"col"},"In SI-eenheden"))),
                  h("tbody",{},distinctCalculationInputs(group[0].inputs).map(i=>h("tr",{},h("td",{},i.code),h("td",{},dec(i.source_value)+" "+(i.unit??"")),h("td",{},dec(i.si_value))))))))));
          }catch(e){if(trialActive())trialResult.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
          finally{trialRunning=false;if(active())check();}
        }},"Proefberekening") as HTMLButtonElement;
        plannedField.addEventListener("input",invalidateTrial);
        check();
        return h("div",{},h("h5",{},"Formule"),
          h("p",{class:"sub"},"Schrijf de formule met de codes van de invoer en de tekens + − × ÷ ^ en haakjes, bijvoorbeeld "+
            (inputs.length>1?inputs[0].code+" * "+inputs[1].code:"A * B / C")+". Een vast getal is een invoer van het soort Constante."),
          storedText?h("p",{},"Opgeslagen formule: "+storedText):h("p",{class:"leeg"},"Nog geen opgeslagen formule."),
          editable&&inputs.length?h("div",{class:"formula-editor"},
            h("label",{for:"formula-"+rule.id},"Formule voor "+rule.code),formulaField,chips,parsed,submit):null,
          editable&&!inputs.length?h("p",{class:"sub"},"Definieer eerst schaalinvoer."):null,
          editable&&stored?h("button",{type:"button",class:"knop knop-klein",onclick:async()=>{
            if(active()&&window.confirm("Opgeslagen schaalformule verwijderen uit dit concept?"))await mutate("DELETE",path+"?expected_change_no="+data.change_no);
          }},"Opgeslagen formule verwijderen"):null,
          stored?h("p",{class:"sub"},"Verwijder eerst de opgeslagen formule voordat invoer of uitvoereenheid wordt gewijzigd."):null,
          editable?h("div",{class:"formula-trial"},h("h5",{},"Proefberekening"),
            h("p",{class:"sub"},"Rekent met dezelfde regels als de werkuitgifte. Er wordt niets opgeslagen. Een middeleigenschap kan pas worden berekend bij een batch met toegewezen middel."),
            h("label",{for:"trial-"+rule.id},"Geplande hoeveelheid"+(reference?" ("+reference.reference_unit+")":"")),plannedField,trialButton,trialHint,trialResult):null);
      }
      function bindingLimitLabel(l:Limit) {
        const p=data.parameters.find(p=>p.id===l.parameter_id);
        const e=procedure.elements.find(e=>e.id===p?.procedural_element_id);
        return (e?e.code+" · ":"")+(p?p.code+" — "+p.name:l.parameter_id)+" · "+categories[l.category]+" ("+(readableUnit(p?.unit)||"geen eenheid")+")";
      }
      function bindingMaterialLabel(m:MaterialRequirement) {
        return m.code+" · "+(m.direction==="input"?"Gaat erin":"Komt eruit")+" · "+dec(m.quantity)+" "+readableUnit(m.unit);
      }
      function bindingTargets(rule:ScalingRule,b?:ScalingBinding) {
        const other=scaling.bindings.filter(x=>x.id!==b?.id);
        if(!unit(rule.output_unit_id))return [];
        return [
          ...data.parameter_limits.filter(l=>data.parameters.some(p=>p.id===l.parameter_id&&p.measurement_unit_id===rule.output_unit_id)&&!other.some(x=>x.parameter_limit_id===l.id))
            .map(l=>({id:"limit:"+l.id,label:"Parametergrens · "+bindingLimitLabel(l),parameter_limit_id:l.id,material_requirement_id:null})),
          ...data.material_requirements.filter(m=>m.measurement_unit_id===rule.output_unit_id&&!other.some(x=>x.material_requirement_id===m.id))
            .map(m=>({id:"material:"+m.id,label:"Materiaalvereiste · "+bindingMaterialLabel(m),parameter_limit_id:null,material_requirement_id:m.id}))
        ];
      }
      function bindingForm(rule:ScalingRule,b?:ScalingBinding) {
        const targets=bindingTargets(rule,b);
        const selected=b?.parameter_limit_id?"limit:"+b.parameter_limit_id:b?.material_requirement_id?"material:"+b.material_requirement_id:"";
        const target=choice(targets,selected);
        return save(b?"Uitvoerkoppeling wijzigen":"Uitvoerkoppeling toevoegen",[
          field("Exact doel met dezelfde cataloguseenheid",target),
          h("p",{class:"sub"},"Deze koppeling activeert geen berekening. Complexe schaalregels blijven onder verplichte vrijgaveblokkade.")
        ],"bindings",()=>{
          const t=targets.find(t=>t.id===target.value);
          if(!t)throw Error("Kies een beschikbaar doel met exact dezelfde cataloguseenheid.");
          return {rule_id:rule.id,parameter_limit_id:t.parameter_limit_id,material_requirement_id:t.material_requirement_id};
        },b?.id,scalingRoot);
      }
      function bindingPane(rule:ScalingRule) {
        const bindings=scaling.bindings.filter(b=>b.rule_id===rule.id);
        return h("div",{},h("h5",{},"Uitvoerkoppelingen"),
          h("p",{class:"sub"},"Elke koppeling verwijst naar één materiaalvereiste of parametergrens binnen deze revisie. Geen impliciete eenheidsconversie of dubbele koppeling."),
          ...bindings.map(b=>{
            const l=data.parameter_limits.find(l=>l.id===b.parameter_limit_id);
            const m=data.material_requirements.find(m=>m.id===b.material_requirement_id);
            return h("details",{},h("summary",{},l?bindingLimitLabel(l):m?bindingMaterialLabel(m):"Onbekend doel: "+(b.parameter_limit_id??b.material_requirement_id)),
              editable&&bindingTargets(rule,b).length?bindingForm(rule,b):null,
              editable?remove("bindings",b.id,"Uitvoerkoppeling",scalingRoot):null);
          }),
          bindings.length?null:h("p",{class:"leeg"},"Nog geen uitvoerkoppelingen."),
          editable&&bindingTargets(rule).length?bindingForm(rule):null,
          editable&&!bindingTargets(rule).length?h("p",{class:"sub"},"Geen vrije doelen met exact dezelfde cataloguseenheid beschikbaar."):null);
      }
      // W46-02-H: receptinhoud in genummerde secties met een overzicht; de engineer ziet per onderdeel wat er is en wat ontbreekt.
      const elementIndex=(id:string|null)=>{const i=procedure.elements.findIndex(e=>e.id===id);return i<0?Number.MAX_SAFE_INTEGER:i;};
      const phaseStep=(id:string)=>{const b=bindings.step_bindings.find(b=>b.procedural_element_id===id);return b?b.processtap_code+" "+b.processtap_naam:"nog geen processtap";};
      function parameterGroups():[Procedure["elements"][number]|undefined,Parameter[]][] {
        const groups=new Map<string,Parameter[]>();
        for(const p of [...data.parameters].sort((a,b)=>elementIndex(a.procedural_element_id)-elementIndex(b.procedural_element_id)||a.code.localeCompare(b.code)))
          groups.set(p.procedural_element_id,[...(groups.get(p.procedural_element_id)??[]),p]);
        return [...groups].map(([id,ps])=>[procedure.elements.find(e=>e.id===id),ps]);
      }
      const limitShort=(p:Parameter,l:Limit)=>l.category==="target"?"doel "+dec(l.target_value)+(p.unit?" "+readableUnit(p.unit):"")
        :categories[l.category].toLowerCase()+" "+(l.lower_value===null?"…":dec(l.lower_value))+" tot "+(l.upper_value===null?"…":dec(l.upper_value))+(p.unit?" "+readableUnit(p.unit):"");
      const categoryOrder:Category[]=["target","operating_tolerance","process_limit","specification_limit","statistical_control_limit"];
      function parameterShort(p:Parameter) {
        const ls=data.parameter_limits.filter(l=>l.parameter_id===p.id).sort((a,b)=>categoryOrder.indexOf(a.category)-categoryOrder.indexOf(b.category));
        const boundField=bindings.parameter_bindings.find(b=>b.parameter_id===p.id);
        return [" · "+(ls.length?ls.map(l=>limitShort(p,l)).join(" · "):numeric(p.data_type)?"nog geen voorwaarden":(DATA_TYPES[p.data_type]??p.data_type)),
          numeric(p.data_type)?(boundField?"veld "+boundField.veld_code:p.required?"⚠ geen invoerveld":"geen invoerveld"):null,p.required?null:"optioneel"].filter(Boolean).join(" · ");
      }
      type Status={text:string;warnings:string[]};
      const countLabel=(n:number,one:string,many:string)=>n+" "+(n===1?one:many);
      const formulaStatus=():Status=>({text:(data.formulas[0]?"referentie "+dec(data.formulas[0].reference_quantity)+" "+data.formulas[0].reference_unit:"geen referentieformule")+" · "+countLabel(data.material_requirements.length,"materiaal","materialen"),
        warnings:[...(data.formulas.length?[]:["Referentieformule ontbreekt"]),...(data.formulas.some(f=>!f.reference_unit_id)?["Formule zonder cataloguseenheid"]:[]),
          ...(data.material_requirements.some(m=>!m.measurement_unit_id)?[countLabel(data.material_requirements.filter(m=>!m.measurement_unit_id).length,"materiaal","materialen")+" zonder cataloguseenheid"]:[])]});
      const withoutField=()=>data.parameters.filter(p=>numeric(p.data_type)&&p.required&&!bindings.parameter_bindings.some(b=>b.parameter_id===p.id));
      const withoutLimit=()=>data.parameters.filter(p=>numeric(p.data_type)&&!p.no_limit_reason&&!data.parameter_limits.some(l=>l.parameter_id===p.id));
      const parameterStatus=():Status=>({text:countLabel(data.parameters.length,"parameter","parameters"),
        warnings:[...(missingLimits().length?[countLabel(missingLimits().length,"meetveld","meetvelden")+" zonder vastgelegde grens"]:[]),...(withoutField().length?[countLabel(withoutField().length,"verplichte parameter","verplichte parameters")+" zonder invoerveld: "+withoutField().map(p=>p.code).join(", ")]:[]),
          ...(withoutLimit().length?[countLabel(withoutLimit().length,"parameter","parameters")+" zonder doelwaarde of grens: "+withoutLimit().map(p=>p.code).join(", ")]:[])]});
      const optionStatus=():Status=>({text:countLabel(options.options.length,"keuze","keuzes")+" · "+countLabel(options.adjustable_instruction_ids.length,"aanpasbare instructie","aanpasbare instructies"),warnings:[]});
      const resourceStatus=():Status=>({text:countLabel(requirements.equipment_requirements.length,"middelvereiste","middelvereisten")+" · "+countLabel(requirements.personnel_requirements.length,"personeelsvereiste","personeelsvereisten"),
        warnings:requirements.equipment_requirements.some(r=>!r.equipment_class_id)?["Middelklasse niet gekoppeld aan de catalogus"]:[]});
      const instructionStatus=():Status=>({text:countLabel(requirements.instructions.length,"instructie","instructies"),warnings:[]});
      const specificationStatus=():Status=>({text:countLabel(requirements.specification_links.length,"koppeling","koppelingen"),warnings:[]});
      const lotStatus=():Status=>({text:(direct?"rechtstreeks een lot":requirements.lot_rules[0]?requirements.lot_rules[0].nominal_batch_count+" batches per lot":"geen lotnorm")
          +(lotPhases.length?" · "+countLabel(lotPhases.length,"lotfase","lotfasen"):""),
        warnings:[...(direct||requirements.lot_rules.length?[]:["Lotnorm ontbreekt"]),
          ...(!direct&&lotPhases.length&&!requirements.lot_formation?["Vormingsfase ontbreekt"]:[]),
          ...(lotLimits.some(l=>!scaleOf(l))?[countLabel(lotLimits.filter(l=>!scaleOf(l)).length,"lotgrens","lotgrenzen")+" zonder grondslag"]:[]),
          ...(lotMaterials.some(m=>!materialScaleOf(m))?[countLabel(lotMaterials.filter(m=>!materialScaleOf(m)).length,"lotmateriaal","lotmaterialen")+" zonder grondslag"]:[])]});
      const scalingStatus=():Status=>({text:countLabel(scaling.rules.length,"regel","regels"),warnings:[]});
      function section(key:string,title:string,st:Status,...children:(Node|null)[]) {
        return h("details",{class:"engineering-details content-section","data-record-key":"section:"+key,id:"content-"+version.id+"-"+key,open:records.has("section:"+key)},
          h("summary",{},title,h("span",{class:"sub content-short"}," · "+st.text+(st.warnings.length?" · ⚠ let op":""))),
          st.warnings.length?h("ul",{class:"content-warnings"},st.warnings.map(t=>h("li",{},"⚠ "+t))):null,...children);
      }
      const sections:[string,string,Status][]=[["formule","1. Formule en materialen",formulaStatus()],["parameters","2. Procesparameters",parameterStatus()],["keuzes","3. Uitvoeringskeuzes en aanpasbare instructies",optionStatus()],["middelen","4. Middelen en personeel",resourceStatus()],["instructies","5. Werkinstructies",instructionStatus()],["specificaties","6. Specificatiekoppelingen",specificationStatus()],["lot","7. Lotnorm en receptincompatibiliteit",lotStatus()],["schaling","8. Geavanceerde schaalregels",scalingStatus()]];
      area.replaceChildren(
        h("div",{class:"content-overview"},
          h("p",{class:"sub"},"Wijzigingsteller: "+data.change_no+(editable?" · Concept":" · Alleen lezen")),
          h("ol",{class:"content-steps"},sections.map(([key,title,st])=>h("li",{},
            h("button",{type:"button",class:"content-goto",onclick:()=>{const d=area.querySelector<HTMLDetailsElement>("[data-record-key='section:"+key+"']");if(d){d.open=true;d.scrollIntoView({block:"start"});d.querySelector("summary")?.focus();}}},title.replace(/^\d+\. /,"")),
            " · "+st.text,st.warnings.length?h("span",{class:"content-warning-short"}," · ⚠ "+st.warnings.join("; ")):null))),
          h("div",{class:"knoppen"},
            h("button",{type:"button",class:"knop knop-klein",onclick:()=>area.querySelectorAll<HTMLDetailsElement>(editable?"details.content-section":"details").forEach(d=>d.open=true)},editable?"Onderdelen openklappen":"Alles openklappen"),
            h("button",{type:"button",class:"knop knop-klein",onclick:()=>area.querySelectorAll<HTMLDetailsElement>("details.content-section").forEach(d=>d.open=false)},"Alles inklappen"))),
        section("formule","1. Formule en materialen",formulaStatus(),
        h("h5",{},"Referentieformule"),
        ...(data.formulas.length?data.formulas.map(f=>h("div",{},h("p",{},dec(f.reference_quantity)+" "+f.reference_unit+(f.reference_unit_id?"":" — niet gekoppeld")),
          editable&&unitOptions.length?formulaForm(f):null,editable?remove("formulas",f.id,"Referentieformule"):null)):[h("p",{class:"leeg"},"Nog geen referentieformule.")]),
        ...(editable&&!data.formulas.length&&unitOptions.length?[formulaForm()]:[]),
        ...(editable&&!unitOptions.length?[h("p",{class:"sub"},"Maak eerst een cataloguseenheid aan.")]:[]),
        h("h5",{},"Materiaalvereisten"),
        h("p",{class:"sub"},"Exacte materiaalrevisie en bijbehorende eenheid. Hoeveelheden horen bij de referentieformule; er wordt hier niet gerekend of geconverteerd."),
        ...data.material_requirements.map(m=>{
          const reference=references.materials.find(r=>r.id===m.material_version_id);
          const element=procedure.elements.find(e=>e.id===m.procedural_element_id);
          return h("details",{},h("summary",{},m.code+" · "+(m.direction==="input"?"Gaat erin":"Komt eruit")+" · "+dec(m.quantity)+" "+readableUnit(m.unit)),
            h("p",{},reference?materialLabel(reference):m.material_version_id),
            h("p",{class:"sub"},"Procedure-element: "+(element?element.code+" — "+element.name:m.procedural_element_id??"Gehele formule")+" · "+(m.scaling==="linear"?"Lineair":"Vast")),
            !m.measurement_unit_id?h("p",{class:"foutmelding"},"Nog geen expliciete cataloguseenheid gekoppeld; vrijgave geblokkeerd."):null,
            editable&&data.formulas.length&&usableMaterials.length?materialForm(m):null,
            editable?remove("material-requirements",m.id,"Materiaalvereiste "+m.code):null);
        }),
        ...(data.material_requirements.length?[]:[h("p",{class:"leeg"},"Nog geen materiaalvereisten.")]),
        ...(editable&&data.formulas.length&&usableMaterials.length?[materialForm()]:[]),
        ...(editable&&!data.formulas.length?[h("p",{class:"sub"},"Maak eerst de referentieformule aan.")]:[]),
        ...(editable&&!usableMaterials.length?[h("p",{class:"sub"},"Geen materiaalrevisies met expliciet gekoppelde cataloguseenheid beschikbaar.")]:[])),
        section("parameters","2. Procesparameters",parameterStatus(),
        h("p",{class:"sub"},"Per receptfase, in de volgorde van de procedure. Achter elke parameter staan doelwaarde, grenzen en het invoerveld; klap open "+(editable?"om te wijzigen.":"voor alle gegevens. Deze revisie kun je niet meer wijzigen.")),
        fieldLimitOverview(),
        ...parameterGroups().map(([e,ps])=>h("div",{class:"content-group"},
          h("h5",{},e?e.code+" — "+e.name+" · "+phaseStep(e.id):"Zonder procedure-element"),
          ...ps.map(p=>{
          const limits=data.parameter_limits.filter(l=>l.parameter_id===p.id);
          return h("details",{"data-record-key":"parameter:"+p.id,open:records.has("parameter:"+p.id)},h("summary",{},p.code+" — "+p.name,h("span",{class:"sub content-short"},parameterShort(p))),
            h("p",{class:"sub"},(procedure.elements.find(e=>e.id===p.procedural_element_id)?.code??p.procedural_element_id)+" · "+(DATA_TYPES[p.data_type]??p.data_type)+" · "+(readableUnit(p.unit)||"geen eenheid")),
            h("p",{},"Frequentie: "+p.frequency+" · Activiteit: "+p.responsible_activity+" · "+(p.required?"Verplicht":"Optioneel")+" · "+(p.critical?"Kritisch":"Niet kritisch")),
            editable?parameterForm(p):null,editable?remove("parameters",p.id,"Parameter "+p.code):null,
            h("h5",{},"Koppeling met invoerveld"),parameterBinding(p),
            h("h5",{},"Onafhankelijke voorwaarden"),
            ...limits.map(l=>h("div",{},h("p",{},categories[l.category]+": "+(l.category==="target"?"Doelwaarde "+dec(l.target_value):"Ondergrens "+(l.lower_value===null?"—":dec(l.lower_value))+" · Bovengrens "+(l.upper_value===null?"—":dec(l.upper_value)))+" · "+(readableUnit(p.unit)||"geen eenheid")+" · "+(l.scaling==="linear"?"Lineair":l.scaling==="fixed"?"Vast":"Berekend (regel)")),
              editable?limitForm(p,l):null,editable?remove("parameter-limits",l.id,categories[l.category]):null)),
            editable&&numeric(p.data_type)&&limits.length<5?limitForm(p):null);
          }))),
        ...(data.parameters.length?[]:[h("p",{class:"leeg"},"Nog geen procesparameters.")]),
        ...(editable&&elementOptions.length?[parameterForm()]:[]),
        ...(editable&&!elementOptions.length?[h("p",{class:"sub"},"Maak eerst procedure-elementen aan.")]:[])),
        section("keuzes","3. Uitvoeringskeuzes en aanpasbare instructies",optionStatus(),
        h("h5",{},"Uitvoeringskeuzes en aanpasbare instructies"),
        h("p",{class:"sub"},"Vooraf goedgekeurde keuzes per parameter: de uitvoerder kiest er vóór de start van de stap één, zonder aanvraag (klasse 1). Een keuze geeft volledige waarden in dezelfde vorm als de voorwaarden van de parameter; specificatiegrenzen blijven gelijk. Een instructie bij een receptfase kan aanpasbaar zijn: de Shift Supervisor mag de tekst dan na start aanpassen, met reden en wachtwoord (klasse 2)."),
        ...options.options.map(o=>h("div",{class:"koppeling"},h("p",{},o.parameter_code+" · "+o.code+" — "+o.name+": "+optionText(o)),
          editable?remove("execution-options",o.id,"Uitvoeringskeuze "+o.code,prefix):null)),
        ...(options.options.length?[]:[h("p",{class:"leeg"},"Nog geen uitvoeringskeuzes.")]),
        ...(editable&&optionParameters.length?[optionForm()]:[]),
        ...phaseInstructions.map(r=>{
          const on=options.adjustable_instruction_ids.includes(r.id);
          return h("div",{class:"koppeling"},h("p",{},r.code+": "+(on?"aanpasbaar na start door de Shift Supervisor":"niet aanpasbaar")),editable?adjustableToggle(r,on):null);
        }),
        ...(phaseInstructions.length?[]:[h("p",{class:"leeg"},"Geen werkinstructies bij een receptfase.")])),
        section("middelen","4. Middelen en personeel",resourceStatus(),
        h("h5",{},"Equipmentvereisten"),
        h("p",{class:"sub"},"Expliciete middelklasse en optionele capaciteitseigenschap per procedure-element. Geen fysieke toewijzing of bewijs van actuele inzetbaarheid."),
        ...requirements.equipment_requirements.map(r=>{
          const element=procedure.elements.find(e=>e.id===r.procedural_element_id);
          const u=r.capacity_unit_id?unit(r.capacity_unit_id):undefined;
          return h("details",{},h("summary",{},r.code+" — "+r.equipment_class_code),
            h("p",{},r.description),
            h("p",{class:"sub"},r.equipment_class_id?"Catalogusgebonden middelklasse":"Historische, ongekoppelde middelklasse; expliciete koppeling vereist."),
            h("p",{class:"sub"},"Procedure-element: "+(element?element.code+" — "+element.name:r.procedural_element_id)+" · Aantal: "+r.required_count),
            h("p",{},"Minimumcapaciteit: "+(r.minimum_capacity===null?"Niet opgegeven":dec(r.minimum_capacity)+" "+(readableUnit(u?.symbol)||(r.capacity_unit_id??"onbekende eenheid")))),
            r.minimum_capacity!==null?h("p",{class:"sub"},r.capacity_property_definition_id?"Capaciteitseigenschap: "+(propertyReferences.find(p=>p.id===r.capacity_property_definition_id)?.code??r.capacity_property_definition_id):"Capaciteitseigenschap nog niet gekoppeld."):null,
            editable&&elementOptions.length?equipmentForm(r):null,
            editable?remove("equipment-requirements",r.id,"Equipmentvereiste "+r.code,requirementsRoot):null);
        }),
        ...(requirements.equipment_requirements.length?[]:[h("p",{class:"leeg"},"Nog geen equipmentvereisten.")]),
        ...(editable&&elementOptions.length?[equipmentForm()]:[]),
        h("h5",{},"Personeelsvereisten"),
        h("p",{class:"sub"},"Kwalificatie-eisen per procedure-element. Dit kent geen kwalificaties, bevoegdheden of medewerkers toe."),
        ...requirements.personnel_requirements.map(r=>{
          const element=procedure.elements.find(e=>e.id===r.procedural_element_id);
          return h("details",{},h("summary",{},r.code+" — "+r.qualification_code),
            h("p",{},r.qualification_description),
            h("p",{class:"sub"},"Procedure-element: "+(element?element.code+" — "+element.name:r.procedural_element_id)+" · Aantal: "+r.required_count),
            editable&&elementOptions.length&&references.qualifications.length?personnelForm(r):null,
            editable?remove("personnel-requirements",r.id,"Personeelsvereiste "+r.code,requirementsRoot):null);
        }),
        ...(requirements.personnel_requirements.length?[]:[h("p",{class:"leeg"},"Nog geen personeelsvereisten.")]),
        ...(editable&&elementOptions.length&&references.qualifications.length?[personnelForm()]:[]),
        ...(editable&&!references.qualifications.length?[h("p",{class:"sub"},"Geen kwalificaties in de referentiecatalogus beschikbaar.")]:[])),
        section("instructies","5. Werkinstructies",instructionStatus(),
        h("h5",{},"Werkinstructies"),
        h("p",{class:"sub"},"Versiegebonden instructies per procedure-element, met expliciete volgorde en bevestigingsplicht. Geen uitvoeringsregistratie."),
        ...[...requirements.instructions].sort((a,b)=>a.procedural_element_id.localeCompare(b.procedural_element_id)||a.position-b.position).map(r=>{
          const e=procedure.elements.find(e=>e.id===r.procedural_element_id);
          return h("details",{},h("summary",{},(e?.code??r.procedural_element_id)+" · "+r.position+" · "+r.code),
            h("p",{},r.instruction_text),h("p",{class:"sub"},r.confirmation_required?"Bevestiging verplicht":"Geen bevestiging vereist"),
            editable&&elementOptions.length?instructionForm(r):null,
            editable?remove("instructions",r.id,"Instructie "+r.code,requirementsRoot):null);
        }),
        ...(requirements.instructions.length?[]:[h("p",{class:"leeg"},"Nog geen werkinstructies.")]),
        ...(editable&&elementOptions.length?[instructionForm()]:[])),
        section("specificaties","6. Specificatiekoppelingen",specificationStatus(),
        h("h5",{},"Specificatiekoppelingen"),
        h("p",{class:"sub"},"Verwijzingen naar exacte specificatiegrenzen in deze receptrevisie, niet naar dynamische legacy-specificaties. Geen kwaliteitsvrijgave."),
        ...requirements.specification_links.map(r=>{
          const l=specificationLimits.find(l=>l.id===r.parameter_limit_id);
          return h("details",{},h("summary",{},r.code+" — "+r.description),
            h("p",{},l?specificationLabel(l):"Onbekende specificatiegrens: "+r.parameter_limit_id),
            editable&&specificationLimits.length?specificationForm(r):null,
            editable?remove("specification-links",r.id,"Specificatiekoppeling "+r.code,requirementsRoot):null);
        }),
        ...(requirements.specification_links.length?[]:[h("p",{class:"leeg"},"Nog geen specificatiekoppelingen.")]),
        ...(editable&&specificationLimits.some(l=>!requirements.specification_links.some(r=>r.parameter_limit_id===l.id))?[specificationForm()]:[]),
        ...(editable&&!specificationLimits.length?[h("p",{class:"sub"},"Maak eerst een specificatiegrens aan bij een numerieke procesparameter.")]:[])),
        section("lot","7. Lotnorm, lotvorming en receptincompatibiliteit",lotStatus(),
        h("h5",{},"Hoe ontstaat het lot?"),
        productionMode(),
        ...(direct?[]:[h("h5",{},"Lotnorm"),
        h("p",{class:"sub"},"De norm hoort bij deze receptrevisie. Geen standaard vier batches en geen automatische lotvorming."),
        ...requirements.lot_rules.map(r=>h("div",{},h("p",{},r.nominal_batch_count+" batches per lot"),
          h("p",{class:"sub"},"Afwijkingsreden altijd verplicht · "+(r.deviation_approval_required?"Onafhankelijke goedkeuring verplicht":"Geen aanvullende goedkeuring vereist")),
          editable?lotForm(r):null,editable?remove("lot-rules",r.id,"Lotnorm",requirementsRoot):null)),
        ...(requirements.lot_rules.length?[]:[h("p",{class:"leeg"},"Nog geen lotnorm vastgelegd.")]),
        ...(editable&&!requirements.lot_rules.length?[lotForm()]:[]),
        h("h5",{},"Lotvorming"),
        h("p",{class:"sub"},"Het lot wordt gevormd in de eerste verplichte lotfase. Het lot volgt daarna de lotfasen van dit recept, met de grenzen die hier per lotgrens zijn geregeld.")]),
        ...(lotPhases.length?[
          direct?null:h("p",{},"Vormingsfase: "+(lotPhases.find(b=>b.id===requirements.lot_formation?.step_binding_id)?.element_code??"nog niet gekozen")),
          editable&&!direct?formationForm():null,
          h("h5",{},"Lotgrenzen"),
          h("p",{class:"sub"},direct?"Per grens: vast, met de geplande lothoeveelheid mee (de grens geldt voor de referentiehoeveelheid), of per gemeten massa: een weging in een eerdere stap van dit lot.":"Per grens: vast, per aantal batches (bijvoorbeeld 3 van 4 batches geeft drie kwart van de grens) of per gemeten massa: van de batches, of een weging in een eerdere lotfase die bij de start van de stap wordt vastgezet."),
          ...(lotLimits.length?lotLimits.map(l=>editable?scaleForm(l):h("p",{},(lotParameters.find(p=>p.id===l.parameter_id)?.code??"")+" · "+categories[l.category]+": "+(scaleOf(l)?basisLabel[scaleOf(l)!.basis]:"geen grondslag"))):[h("p",{class:"leeg"},"Geen grenzen in de lotfasen.")]),
          h("h5",{},"Lotmaterialen"),
          h("p",{class:"sub"},direct?"Per materiaal: vast, met de geplande lothoeveelheid mee (de hoeveelheid geldt voor de referentiehoeveelheid) of per gemeten massa uit een eerdere stap.":"Per materiaal in een lotfase: vast, per aantal batches (de hoeveelheid geldt voor de lotnorm) of per gemeten massa van de batches (de hoeveelheid geldt voor de referentiemassa)."),
          ...(lotMaterials.length?lotMaterials.map(m=>editable?materialScaleForm(m):h("p",{},m.code+": "+(materialScaleOf(m)?basisLabel[materialScaleOf(m)!.basis]:"geen grondslag"))):[h("p",{class:"leeg"},"Geen materialen in de lotfasen.")])
        ]:[h("p",{class:"leeg"},direct?"Nog geen processtappen gekoppeld. Koppel ze in de procedure; elke stap loopt hier per lot.":"Dit recept heeft geen lotfasen. Laat in de procedure een stap per lot lopen om het lot volgens dit recept te vormen.")]),
        ...(direct&&!requirements.compatibility_rules.length?[]:[
        h("h5",{},"Expliciete receptincompatibiliteit"),
        h("p",{class:"sub"},"Een verbod geldt bij latere lotvorming in beide richtingen. Geen verbod betekent niet dat een lot automatisch wordt vrijgegeven. Verschillende lotnormen vereisen later een expliciete keuze."),
        ...requirements.compatibility_rules.map(r=>h("details",{},h("summary",{},otherVersions.find(v=>v.id===r.other_recipe_version_id)?.label??r.other_recipe_version_id),
          h("p",{},r.reason),editable&&availableVersions(r).length?compatibilityForm(r):null,
          editable?remove("compatibility-rules",r.id,"Incompatibiliteitsregel",requirementsRoot):null)),
        ...(requirements.compatibility_rules.length?[]:[h("p",{class:"leeg"},"Geen uitgaande incompatibiliteitsregels vastgelegd voor deze revisie.")]),
        ...(editable&&availableVersions().length?[compatibilityForm()]:[]),
        ...(editable&&!otherVersions.length?[h("p",{class:"sub"},"Er zijn nog geen andere receptrevisies van dit product.")]:[])])),
        section("schaling","8. Geavanceerde schaalregels",scalingStatus(),
        h("h5",{},"Geavanceerde schaalregels"),
        h("p",{class:"sub"},"Per regel: getypeerde invoer, exacte conversierevisies, een formule en expliciete uitvoerkoppelingen. Met de proefberekening zie je de uitkomst volgens dezelfde rekenregels als de werkuitgifte; er wordt dan niets opgeslagen. Geen impliciete terugval op vast of lineair."),
        ...scaling.rules.map(r=>h("details",{"data-record-key":"scaling:"+r.id,open:records.has("scaling:"+r.id)},h("summary",{},r.code+" — "+ruleKinds[r.rule_kind]),
          h("p",{},r.description),
          h("p",{class:"sub"},"Uitvoereenheid: "+readableUnit(unit(r.output_unit_id)?.symbol??r.output_unit_id)),
          h("p",{},"Bronreferentie: "+r.source_reference),h("p",{},"Toepassingsgebied: "+r.applicability),
          editable&&unitOptions.length?scalingRuleForm(r):null,
          editable?remove("rules",r.id,"Schaalregel "+r.code,scalingRoot):null,
          h("h5",{},"Getypeerde invoer"),
          ...scaling.inputs.filter(i=>i.rule_id===r.id).map(i=>scalingInputView(r,i)),
          scaling.inputs.some(i=>i.rule_id===r.id)?null:h("p",{class:"leeg"},"Nog geen schaalinvoer."),
          editable&&unitOptions.length?scalingInputForm(r):null,editable&&unitOptions.length?linkedScalingInputForm(r):null,editable&&unitOptions.length&&data.material_requirements.length?materialScalingInputForm(r):null,expressionPane(r),bindingPane(r))),
        ...(scaling.rules.length?[]:[h("p",{class:"leeg"},"Nog geen geavanceerde schaalregels.")]),
        ...(editable&&unitOptions.length?[scalingRuleForm()]:[])),
        error
      );
    }catch(e){if(active())area.replaceChildren(h("p",{class:"foutmelding",role:"alert"},(e as Error).message));}
  }
  if(restore)void load();
  return h("section",{class:"engineering-paneel"},h("h3",{},"Receptinhoud: formule, parameters, vereisten en instructies"),h("button",{type:"button",class:"knop",onclick:load},"Receptinhoud laden / vernieuwen"),area);
}
