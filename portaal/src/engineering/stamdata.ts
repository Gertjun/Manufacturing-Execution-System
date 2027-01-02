// #113.2: native materiaal- en eenhedencatalogus. Geen vrije eenheidstekst
// bij nieuwe materiaalversies, geen bewerking van historische definities.
import { readableUnit, formatExactDecimal } from "../../../gedeeld/notatie";
import { h, toon, vastHouden, melding, formatDateTime, decimalField } from "../../../gedeeld/ui";
import { haal, stuur, sessie, magMateriaalstamdata } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";
import { disclosure } from "../../../gedeeld/ui";

type Id = string;
interface Class { id: Id; code: string; name: string }
interface Definition { id: Id; code: string; product_id: Id|null; raw_material_id: Id|null }
interface MaterialVersion { id: Id; material_definition_id: Id; revision: number; name: string; material_class_id: Id|null; unit: string|null; measurement_unit_id: Id|null; created_at: string; created_by: Id }
interface RawMaterial { id: Id; code: string; naam: string; eenheid: string|null }
interface Materials { classes: Class[]; definitions: Definition[]; versions: MaterialVersion[]; raw_materials?: RawMaterial[] }
const EXP = ["length_exp","mass_exp","time_exp","current_exp","temperature_exp","amount_exp","luminous_exp"] as const;
const EXP_LABEL = ["Lengte (m)","Massa (kg)","Tijd (s)","Stroom (A)","Temperatuur (K)","Hoeveelheid stof (mol)","Lichtsterkte (cd)"];
type Dimension = {id:Id} & Record<typeof EXP[number],number>;
interface QuantityKind extends Class { dimension_id:Id; value_semantics:"ratio"|"absolute"|"difference" }
interface Unit extends Class { quantity_kind_id:Id; symbol:string }
interface Conversion { id:Id; quantity_kind_id:Id; from_unit_id:Id; to_unit_id:Id }
interface ConversionVersion { id:Id; conversion_id:Id; revision:number; factor_numerator:string; factor_denominator:string; additive_offset:string; source_reference:string; created_at:string; created_by:Id }
// #142 (D127): SI-factor per eenheid en dichtheid/molmassa per materiaalversie voor receptberekeningen.
interface CoherentFactor { id:Id; unit_id:Id; revision:number; factor_numerator:string; factor_denominator:string; source_reference:string; created_by:string; created_at:string }
interface MaterialProperty { id:Id; material_version_id:Id; property_kind:"density"|"molar_mass"; revision:number; value:string; symbol:string; conditions:string; source_reference:string; created_at:string }
const SOORT_EIGENSCHAP = { density:"Dichtheid", molar_mass:"Molmassa" } as const;
interface Catalog { dimensions:Dimension[]; quantity_kinds:QuantityKind[]; units:Unit[]; conversions:Conversion[]; versions:ConversionVersion[] }
type Field = {label:string; input:HTMLInputElement|HTMLSelectElement};
type Cell = string|number|Node|null;
const text = (label:string,value="",max=250):Field => ({label,input:h("input",{type:"text",required:true,maxlength:max,value})});
const decimal = (label:string,value:string):Field => ({label,input:decimalField(h("input",{type:"text",required:true,maxlength:100,value}))});
function select(label:string,choices:{id:string;label:string}[],value="",optional=false):Field {
  return {label,input:h("select",{required:!optional},h("option",{value:"",selected:!value},optional?"Geen":"Maak een keuze"),choices.map(x=>h("option",{value:x.id,selected:x.id===value},x.label)))};
}
function opts(xs:Class[]) { return xs.map(x=>({id:x.id,label:x.code+" — "+x.name})); }
const value = (f:Field) => f.input.value.trim();
const nullable = (f:Field) => value(f)||null;
const unitOpts = (c:Catalog) => c.units.map(u=>({id:u.id,label:u.code+" — "+readableUnit(u.symbol)+" ("+u.name+")"}));
const EXP_SYMBOL = ["m","kg","s","A","K","mol","cd"];
const superscript = (n:number) => String(n).replace(/[-0-9]/g,c=>c==="-"?"⁻":"⁰¹²³⁴⁵⁶⁷⁸⁹"[Number(c)]);
/** 118: gewone notatie, eerst de positieve machten: kg·m⁻³. Zonder machten: een verhouding. */
const siNotation = (d:Dimension) => EXP.map((key,i)=>({symbol:EXP_SYMBOL[i],power:Number(d[key])})).filter(x=>x.power!==0).sort((a,b)=>Number(b.power>0)-Number(a.power>0))
  .map(x=>x.symbol+(x.power===1?"":superscript(x.power))).join("·")||"1 (verhouding zonder eenheid)";
const dimensionLabel = siNotation;
const SEMANTICS:Record<string,string>={ratio:"Verhouding",absolute:"Absolute waarde",difference:"Verschil"};
const latest = <T extends {revision:number}>(xs:T[]) => [...xs].sort((a,b)=>b.revision-a.revision)[0];
function table(headers:string[],rows:Cell[][]) {
  return rows.length?tabel(headers,rows,"compact"):h("p",{class:"leeg"},"Nog niets vastgelegd.");
}
function block(title:string,...nodes:(Node|null)[]) { return h("section",{class:"blok mes-kaart-structuur engineering-kaart"},h("h2",{},title),nodes); }
function form(title:string,fields:Field[],path:string|(()=>string),body:()=>object,current:()=>boolean,reload:()=>Promise<void>,button="Opslaan") {
  const error=h("p",{class:"foutmelding",role:"alert"});
  const submit=h("button",{class:"knop knop-hoofd",type:"submit"},button);
  const f=h("form",{class:"formulier-blok",onsubmit:async(e:Event)=>{
    e.preventDefault();
    if(!current()||!magMateriaalstamdata())return;
    error.textContent="";
    try {
      await stuur("POST",typeof path==="function"?path():path,body());
    } catch(e) {
      if(current())error.textContent=(e as Error).message;
      return;
    }
    if(!current())return;
    melding("Opgeslagen","ok");
    await reload();
  }},fields.map(x=>h("label",{},x.label,x.input)),error,submit);
  return h("details",{class:"engineering-details"},h("summary",{},title),f);
}
function context() {
  const route=vastHouden(), token=sessie.token, hash=location.hash;
  return ()=>route()&&sessie.token===token&&location.hash===hash;
}
const heading=(title:string,desc:string)=>kop(title,desc);
function failure(e:unknown,current:()=>boolean,reload:()=>Promise<void>) {
  if(current())toon(h("p",{class:"foutmelding",role:"alert"},(e as Error).message),h("button",{class:"knop",onclick:reload},"Opnieuw proberen"));
}

/** Het gekozen materiaal blijft staan na opslaan. */
let chosenMaterial:Id|null=null;
export async function materialen() {
  const current=context();
  if(!magMateriaalstamdata())return;
  toon(h("p",{class:"sub"},"Materialen ophalen…"));
  try {
    const [m,c,props]=await Promise.all([haal<Materials>("/materials/"),haal<Catalog>("/units/"),haal<MaterialProperty[]>("/materials/properties")]);
    if(!current())return;
    const code=text("Code","",100),name=text("Naam");
    const matCode=text("Code","",100),matName=text("Naam");
    const cls=select("Soort",opts(m.classes),"",true);
    const unit=select("Eenheid",unitOpts(c));
    // D149: de grondstof die operators invullen; alleen bij het aanmaken te kiezen en per grondstof één materiaal.
    const raw=m.raw_materials??[];
    const rawName=(id:Id|null)=>{const g=raw.find(x=>x.id===id);return g?g.code+" — "+g.naam:id??"";};
    const linked=new Set(m.definitions.map(d=>d.raw_material_id).filter(Boolean));
    const rawSel=select("Gekoppelde grondstof",raw.filter(g=>!linked.has(g.id)).map(g=>({id:g.id,label:g.code+" — "+g.naam+(g.eenheid?" ("+readableUnit(g.eenheid)+")":"")})),"",true);
    const unitName=(v:MaterialVersion)=>v.measurement_unit_id?readableUnit(v.unit):(v.unit??"")+" (nog niet gekoppeld)";
    const className=(id:Id|null)=>m.classes.find(x=>x.id===id)?.name??"—";
    const eigenschappen=(v:MaterialVersion)=>{
      const eigen=props.filter(x=>x.material_version_id===v.id);
      const soort=select("Eigenschap",[{id:"density",label:"Dichtheid (massa per volume)"},{id:"molar_mass",label:"Molmassa (massa per stofhoeveelheid)"}]);
      const waarde=decimal("Waarde",""),eh=select("Eenheid",unitOpts(c)),cond=text("Waarbij gemeten (bijvoorbeeld temperatuur)","",500),bron=text("Bron","",500);
      return h("div",{},h("h3",{},"Dichtheid en molmassa (revisie "+v.revision+")"),
        h("p",{class:"sub"},"Nodig als een recept van gewicht naar volume rekent. Een nieuwe waarde geldt voor nieuw werk, niet voor batches die al lopen."),
        eigen.length?table(["Eigenschap","Revisie","Waarde","Gemeten bij","Bron","Aangemaakt"],[...eigen].sort((a,b)=>a.property_kind.localeCompare(b.property_kind)||b.revision-a.revision)
          .map(x=>[SOORT_EIGENSCHAP[x.property_kind],x.revision,formatExactDecimal(x.value)+" "+readableUnit(x.symbol),x.conditions,x.source_reference,formatDateTime(x.created_at)])):h("p",{class:"leeg"},"Nog geen dichtheid of molmassa."),
        form("Nieuwe dichtheid of molmassa",[soort,waarde,eh,cond,bron],"/materials/versions/"+v.id+"/properties",()=>({property_kind:value(soort),
          expected_revision:Math.max(0,...eigen.filter(x=>x.property_kind===value(soort)).map(x=>x.revision)),value:value(waarde),unit_id:value(eh),conditions:value(cond),source_reference:value(bron)}),
          current,materialen,"Eigenschap opslaan"));
    };
    // 117: een doorzoekbare lijst; één regel per materiaal, de rest bij het gekozen materiaal.
    const search=h("input",{type:"search",id:"material-search",placeholder:"Code, naam, soort of grondstof",autocomplete:"off"}) as HTMLInputElement;
    const list=h("div",{}),detail=h("div",{id:"material-detail"});
    const sorted=[...m.definitions].sort((a,b)=>a.code.localeCompare(b.code,"nl",{numeric:true})).map(d=>({d,v:latest(m.versions.filter(x=>x.material_definition_id===d.id))}));
    const showDetail=(focus:boolean)=>{
      const chosen=sorted.find(x=>x.d.id===chosenMaterial);
      if(!chosen){detail.replaceChildren();return;}
      const {d,v}=chosen,versions=m.versions.filter(x=>x.material_definition_id===d.id);
      const n=text("Naam",v?.name??""),cl=select("Soort",opts(m.classes),v?.material_class_id??"",true),u=select("Eenheid",unitOpts(c),v?.measurement_unit_id??"");
      detail.replaceChildren(block((v?.name??d.code)+" ("+d.code+")",
        v&&c.units.length?form("Wijzigen",[n,cl,u],"/materials/definitions/"+d.id+"/versions/with-unit",()=>({expected_revision:v.revision,name:value(n),material_class_id:nullable(cl),measurement_unit_id:value(u)}),current,materialen,"Nieuwe revisie opslaan"):null,
        ...(v?[eigenschappen(v)]:[]),
        h("h3",{},"Revisies"),table(["Revisie","Naam","Soort","Eenheid","Gemaakt op"],[...versions].sort((a,b)=>b.revision-a.revision).map(x=>[x.revision,x.name,className(x.material_class_id),unitName(x),formatDateTime(x.created_at)]))));
      if(focus)detail.scrollIntoView({block:"nearest"});
    };
    const render=()=>{
      const q=search.value.trim().toLocaleLowerCase("nl");
      const shown=sorted.filter(({d,v})=>[d.code,v?.name,className(v?.material_class_id??null),rawName(d.raw_material_id)].join(" ").toLocaleLowerCase("nl").includes(q));
      list.replaceChildren(shown.length?tabel(["Materiaal","Code","Soort","Eenheid","Revisie","Grondstof voor operators"],shown.map(({d,v})=>[
        h("button",{type:"button",class:"link-button","aria-pressed":d.id===chosenMaterial?"true":"false",onclick:()=>{chosenMaterial=d.id;render();showDetail(true);}},v?.name??d.code),d.code,
        className(v?.material_class_id??null),v?unitName(v):"",v?.revision??null,d.raw_material_id?rawName(d.raw_material_id):"Niet gekoppeld"])):h("p",{class:"leeg"},"Geen materiaal gevonden."));
    };
    search.addEventListener("input",render);
    toon(kop("Materialen","Alle materialen voor recepten. Een wijziging is een nieuwe revisie; eerdere revisies blijven bewaard.",h("label",{class:"filter",for:"material-search"},"Zoeken",search)),
      list,detail,
      h("div",{class:"split-even"},
        block("Nieuw materiaal",
          c.units.length?form("Materiaal aanmaken",[matCode,matName,cls,unit,rawSel],"/materials/definitions/with-unit",()=>({code:value(matCode),name:value(matName),material_class_id:nullable(cls),measurement_unit_id:value(unit),product_id:null,raw_material_id:nullable(rawSel)}),current,materialen)
            :h("p",{},"Maak eerst een eenheid aan bij ",h("a",{href:"#/engineering/eenheden"},"Eenheden"),"."),
          h("p",{class:"sub"},"Vullen operators dit materiaal in tijdens het werk? Kies dan de grondstof erbij. Die keuze ligt daarna vast.")),
        block("Soorten materiaal",table(["Soort","Code"],m.classes.map(x=>[x.name,x.code])),
          form("Nieuwe soort",[code,name],"/materials/classes",()=>({code:value(code),name:value(name)}),current,materialen))));
    render();showDetail(false);
  }catch(e){failure(e,current,materialen);}
}

function factors(v?:ConversionVersion) {
  const numerator=decimal("Vermenigvuldigen met",v?.factor_numerator??"1");
  const denominator=decimal("Delen door",v?.factor_denominator??"1");
  const offset=decimal("Optellen (meestal 0)",v?.additive_offset??"0");
  const source=text("Bron",v?.source_reference??"",2000);
  return {fields:[numerator,denominator,offset,source],body:()=>({factor_numerator:value(numerator),factor_denominator:value(denominator),additive_offset:value(offset),source_reference:value(source)})};
}
export async function eenheden() {
  const current=context();
  if(!magMateriaalstamdata())return;
  // Na opslaan blijft openstaan wat open stond.
  const blockLabels=(selector:string)=>[...document.querySelectorAll<HTMLDetailsElement>(".unit-background > .mes-disclosure"+selector)];
  const opened=blockLabels("[open]").map(d=>d.firstElementChild?.textContent);
  toon(h("p",{class:"sub"},"Eenheden ophalen…"));
  try {
    const [c,cf]=await Promise.all([haal<Catalog>("/units/"),haal<CoherentFactor[]>("/units/coherent-factors")]);
    if(!current())return;
    const siUnit=select("Eenheid",unitOpts(c)),siNum=decimal("Vermenigvuldigen met","1"),siDen=decimal("Delen door","1"),siBron=text("Bron","",2000);
    const exps=EXP.map((key,i)=>({label:EXP_LABEL[i],input:h("input",{type:"number",required:true,min:-32768,max:32767,step:1,value:0})}));
    const dim=select("Opbouw",c.dimensions.map(d=>({id:d.id,label:dimensionLabel(d)})));
    const kcode=text("Code","",100),kn=text("Naam");
    const sem=select("Betekenis",[{id:"ratio",label:"Verhouding"},{id:"absolute",label:"Absolute waarde"},{id:"difference",label:"Verschil"}]);
    const kind=select("Grootheid",opts(c.quantity_kinds));
    const ucode=text("Code","",100),symbol=text("Symbool","",40),uname=text("Naam");
    const from=select("Van",unitOpts(c));
    const to=select("Naar",[]);
    from.input.addEventListener("change",()=>{
      const source=c.units.find(u=>u.id===value(from));
      to.input.replaceChildren(h("option",{value:""},"Maak een keuze"),...unitOpts(c).filter(x=>c.units.some(u=>u.id===x.id&&u.id!==source?.id&&u.quantity_kind_id===source?.quantity_kind_id)).map(x=>h("option",{value:x.id},x.label)));
    });
    const f=factors();
    const un=(id:Id)=>c.units.find(x=>x.id===id)?.code??id;
    const qn=(id:Id)=>c.quantity_kinds.find(x=>x.id===id)?.name??id;
    // Een omrekening als zin: "1 g = 0,001 kg" leest prettiger dan teller en noemer (punten 52 en 53).
    const sentence=(from:string,to:string,x:{factor_numerator:string;factor_denominator:string;additive_offset?:string})=>{
      const dec=formatExactDecimal,offset=x.additive_offset&&Number(x.additive_offset)!==0?x.additive_offset:null;
      const factor=dec(x.factor_numerator)+(Number(x.factor_denominator)===1?"":" / "+dec(x.factor_denominator));
      return to+" = "+from+(factor==="1"?"":" × "+factor)+(offset?(offset.startsWith("-")?" − "+dec(offset.slice(1)):" + "+dec(offset)):"");
    };
    const symbolOf=(id:Id)=>readableUnit(c.units.find(x=>x.id===id)?.symbol)||un(id);
    const factorOf=(id:Id)=>latest(cf.filter(x=>x.unit_id===id));
    const byName=(a:Unit,b:Unit)=>qn(a.quantity_kind_id).localeCompare(qn(b.quantity_kind_id),"nl")||a.name.localeCompare(b.name,"nl");
    toon(heading("Eenheden","Welke eenheden er zijn en hoe je ze omrekent. Een nieuwe omrekening is een nieuwe revisie."),
      h("div",{class:"split-even"},
        block("Alle eenheden",table(["Eenheid","Naam","Grootheid","Code","Voor rekenregels"],[...c.units].sort(byName).map(u=>[h("strong",{},readableUnit(u.symbol)),u.name,qn(u.quantity_kind_id),u.code,factorOf(u.id)?"Klaar":"Factor ontbreekt"])),
          c.quantity_kinds.length?form("Nieuwe eenheid",[kind,ucode,symbol,uname],"/units/units",()=>({quantity_kind_id:value(kind),code:value(ucode),symbol:value(symbol),name:value(uname)}),current,eenheden):h("p",{class:"sub"},"Maak eerst een grootheid aan.")),
        block("Omrekenen",
          c.conversions.length?null:h("p",{class:"leeg"},"Nog geen omrekeningen."),
          ...c.conversions.map(conv=>{
            const versions=c.versions.filter(v=>v.conversion_id===conv.id),v=latest(versions),fields=factors(v),from=symbolOf(conv.from_unit_id),to=symbolOf(conv.to_unit_id);
            return h("div",{class:"unit-conversion"},h("p",{},h("strong",{},v?sentence(from,to,v):from+" naar "+to)),
              v?h("p",{class:"sub"},"Revisie "+v.revision+" · bron: "+v.source_reference):null,
              versions.length>1?disclosure("Eerdere revisies",table(["Revisie","Omrekening","Bron","Gemaakt op"],[...versions].sort((a,b)=>b.revision-a.revision).slice(1).map(x=>[x.revision,sentence(from,to,x),x.source_reference,formatDateTime(x.created_at)]))):null,
              v?form("Omrekening "+from+" naar "+to+" wijzigen",fields.fields,"/units/conversions/"+conv.id+"/versions",()=>({expected_revision:v.revision,...fields.body()}),current,eenheden,"Nieuwe revisie opslaan"):null);
          }),
          c.units.length>=2?form("Nieuwe omrekening",[from,to,...f.fields],"/units/conversions",()=>({from_unit_id:value(from),to_unit_id:value(to),...f.body()}),current,eenheden):h("p",{class:"sub"},"Daarvoor zijn minstens twee eenheden nodig."),
          h("p",{class:"sub"},"Uitkomst = waarde × vermenigvuldigen met ÷ delen door + optellen. Voorbeeld van gram naar kilogram: vermenigvuldigen met 1, delen door 1.000, optellen 0."))),
      h("section",{class:"blok engineering-kaart unit-background"},
        disclosure("Grootheden",h("p",{class:"sub"},"Wat je meet, bijvoorbeeld massa of temperatuur. Alleen eenheden van dezelfde grootheid kun je omrekenen. Een absolute waarde (zoals een temperatuur) heeft een nulpunt; een verschil (tien graden warmer) niet; bij een verhouding is twee keer zo veel ook echt het dubbele."),
          table(["Grootheid","Code","Opgebouwd uit","Betekenis"],c.quantity_kinds.map(k=>[k.name,k.code,c.dimensions.find(d=>d.id===k.dimension_id)?dimensionLabel(c.dimensions.find(d=>d.id===k.dimension_id)!):k.dimension_id,SEMANTICS[k.value_semantics]??k.value_semantics])),
          c.dimensions.length?form("Nieuwe grootheid",[dim,kcode,kn,sem],"/units/quantity-kinds",()=>({dimension_id:value(dim),code:value(kcode),name:value(kn),value_semantics:value(sem)}),current,eenheden):h("p",{class:"sub"},"Maak eerst een opbouw aan.")),
        disclosure("Factoren voor rekenregels",h("p",{class:"sub"},"Een rekenregel in een recept rekent in basiseenheden (kilogram, meter, seconde, kelvin). Daarvoor heeft elke eenheid in de regel een factor nodig."),
          table(["Eenheid","In basiseenheid","Revisie","Bron","Gemaakt op"],[...cf].sort((a,b)=>un(a.unit_id).localeCompare(un(b.unit_id))||b.revision-a.revision)
            .map(x=>[symbolOf(x.unit_id),sentence(symbolOf(x.unit_id),"basiseenheid",x),x.revision,x.source_reference,formatDateTime(x.created_at)])),
          c.units.length?form("Factor vastleggen",[siUnit,siNum,siDen,siBron],()=>"/units/units/"+value(siUnit)+"/coherent-factor",
            ()=>({expected_revision:Math.max(0,...cf.filter(x=>x.unit_id===value(siUnit)).map(x=>x.revision)),factor_numerator:value(siNum),factor_denominator:value(siDen),source_reference:value(siBron)}),
            current,eenheden,"Factor opslaan"):h("p",{class:"sub"},"Maak eerst een eenheid aan.")),
        disclosure("Opbouw in basiseenheden",h("p",{class:"sub"},"Waaruit een grootheid is opgebouwd. Dichtheid is bijvoorbeeld kg·m⁻³."),
          table(["Opbouw","Gebruikt door"],c.dimensions.map(d=>[siNotation(d),c.quantity_kinds.filter(k=>k.dimension_id===d.id).map(k=>k.name).join(", ")])),
          form("Nieuwe opbouw",exps,"/units/dimensions",()=>Object.fromEntries(EXP.map((k,i)=>[k,Number(value(exps[i]))])),current,eenheden))));
    for(const d of blockLabels(""))if(opened.includes(d.firstElementChild?.textContent))d.open=true;
  }catch(e){failure(e,current,eenheden);}
}
