// Vormen zoals de API ze teruggeeft (zie openapi.json).

export type Markering = "ok" | "buiten_tolerantie" | "buiten_grens";
export type Rol = "operator" | "ploegleider" | "kwaliteit" | "beheerder" | "analist" | "planner" | "scherm" | "productiemanager";

export interface Veld {
  code: string;
  naam: string;
  soort: "procesparameter" | "gewicht" | "overig";
  eenheid: string | null;
  grens_min: number | null;
  grens_max: number | null;
  tolerantie: number | null;
  tolerantie_soort: string;
  volgnummer: number;
  verplicht: boolean;
  actief: boolean;
  op_certificaat?: boolean;
  /** Aantal decimalen bij het tonen; leeg = automatisch (sinds 0.23.0). */
  decimalen?: number | null;
  /** Eigen grenzen per product; vervangen dan alle vier de grenswaarden (sinds 0.29.0, D55). */
  per_product?: GrensPerProduct[];
  /** D185: grenzen uit de vastgestelde productspecificatie, per product. */
  specification_per_product?: { product: string; grens_min: number | null; grens_max: number | null }[];
  /** Wie meet: de operator of Kwaliteit (sinds 0.37.0, #64). Ontbreekt in een oudere configuratie: productie. */
  gemeten_door?: "productie" | "kwaliteit";
  /** W46-12-A: doel van de meting (procesregelkaart of productregelkaart). */
  measurement_purpose?: "process" | "product";
}

export interface GrensPerProduct {
  product: string;
  grens_min: number | null;
  grens_max: number | null;
  tolerantie: number | null;
  tolerantie_soort: string;
}

export interface Stap {
  code: string;
  naam: string;
  volgorde: number;
  niveau: "batch" | "lot";
  is_lot_stap: boolean;
  /** Keuringsstap (TK, EK): alleen Kwaliteit start, meet en beslist (#80). Ontbreekt in een configuratie van vóór 0.51.0 (= proces). */
  soort?: "proces" | "keuring";
  velden: Veld[];
  /** Sinds 0.11.0; ontbreekt in een oudere opgeslagen configuratie. */
  grondstoffen?: { code: string; naam: string; eenheid: string | null; verplicht: boolean }[];
}

/** Middelenvereiste van een lotstap met keuze (D151). reden: waarom een kandidaat nu niet kan (class, area, capacity, capacity_unknown, blocked, status_unknown, in_use). */
export interface EquipmentChoice { eis: string; omschrijving: string; aantal: number; gekozen: string[]; wacht?: boolean;
  kandidaten: { middel: string; naam: string; reden: string | null; gepland?: boolean }[];
  /** #169 pakket 3 (D172): gebruikt gemeld zonder verbinding. "wacht": nog op deze pc; "review": de server legde het niet
   *  vanzelf vast en een ploegleider beoordeelt het; "rejected": de ploegleider gaf geen akkoord. */
  gemeld?: { middel: string; status: "wacht" | "review" | "rejected"; reden?: string; gemeld_op?: string | null }[] }

/** Receptmaat van een grondstof: het materiaal (met revisie) en de voorgeschreven hoeveelheid (D149). */
export interface RecipeMeasure { materiaal: string; naam: string; revisie: number; hoeveelheid: number | null; eenheid: string }

export interface GrondstofMetGebruik {
  code: string;
  naam: string;
  eenheid: string | null;
  verplicht: boolean;
  /** Materiaal en hoeveelheid volgens het recept (D149); dan is de hoeveelheid verplicht. */
  recept?: RecipeMeasure | null;
  gebruik: { id: string; partij: string; hoeveelheid: number | null; gecorrigeerd: boolean; ingevoerd_op: string; wacht?: boolean } | null;
}

export interface Waarde {
  id: string;
  setting: number | null;
  gemeten: number;
  markering: Markering;
  gecorrigeerd: boolean;
  ingevoerd_op: string;
  /** Alleen lokaal: nog niet bij de server aangekomen. */
  wacht?: boolean;
}

export interface VeldMetWaarde {
  code: string;
  naam: string;
  soort: Veld["soort"];
  eenheid: string | null;
  grens_min: number | null;
  grens_max: number | null;
  tolerantie: number | null;
  tolerantie_soort: string;
  verplicht: boolean;
  decimalen?: number | null;
  /** Sinds 0.37.0 (#64); ontbreekt = productie. */
  gemeten_door?: "productie" | "kwaliteit";
  /** Receptwaarden uit de Control Recipe (#120.7); alleen bij een gekoppeld veld van een batch met Control Recipe. */
  recept?: Recept;
  /** D185: vastgestelde productspecificatie van Kwaliteit; geldt ook als het veld niet in het recept staat. */
  specification?: { grens_min: number | null; grens_max: number | null } | null;
  waarde: Waarde | null;
  /** D193: toelichtingen; current = hoort bij de waarde die nu geldt. */
  notes?: { id: string; note: string; written_by: string; written_at: string; current: boolean }[];
  /** D192: gemelde tikfout die nog op een beoordeling wacht. */
  correction?: { id: string; setting: number | null; measured: number; reason: string; requested_by: string; requested_at: string };
}

/** Doelwaarde en grenzen per soort uit de Control Recipe-revisie van de registratie (#120.7, D124/C2). */
export interface Recept {
  parameter: string;
  doelwaarde: number | null;
  bediening_min: number | null; bediening_max: number | null;
  procesgrens_min: number | null; procesgrens_max: number | null;
  specificatie_min: number | null; specificatie_max: number | null;
  regelgrens_min: number | null; regelgrens_max: number | null;
}

/** Keuring door Kwaliteit van een stap (sinds 0.37.0, #64). */
export interface Keuring {
  id: string;
  status: "open" | "vrijgegeven" | "herbewerken" | "afgekeurd";
  reden: string | null;
  besloten_door: string | null;
  besloten_op: string | null;
  /** Alleen lokaal: het besluit is nog niet bij de server. */
  wacht?: boolean;
}

/** Een veld of grondstof die twee keer is ingevuld (sinds 0.52.0, #85, D75). */
export interface Conflict {
  id: string;
  soort: "waarde" | "grondstof";
  code: string;
  bestaand: string;
  bestaand_door: string | null;
  bestaand_op: string;
  nieuw: string;
  nieuw_door: string;
  nieuw_op: string;
  wie_kiest: "ploegleider" | "kwaliteit";
}

export interface Registratie {
  id: string;
  stapcode: string;
  stapnaam: string;
  niveau: "batch" | "lot";
  batchnummer: string | null;
  lotnummer: string | null;
  poging: number | null;
  herbewerking_start: boolean;
  reden: string | null;
  status: "open" | "afgerond" | "afgebroken";
  operator: string;
  pc: string;
  gestart_op: string;
  afgerond_op: string | null;
  /** Wie afrondde en waar (#55); kan een ander zijn dan wie startte. Ontbreekt bij oudere servers. */
  afgerond_door?: string | null;
  afgerond_pc?: string | null;
  /** Van papier nageleverd (#75): door wie en waarom. */
  nageleverd_door?: string | null;
  nageleverd_reden?: string | null;
  velden?: VeldMetWaarde[];
  grondstoffen?: GrondstofMetGebruik[];
  /** Productcode van de batch of het lot (sinds 0.29.0, D55). */
  product?: string | null;
  /** Productnaam (D203); ontbreekt bij een oudere kopie. */
  product_name?: string | null;
  /** Keuring door Kwaliteit (sinds 0.37.0, #64). */
  keuring?: Keuring | null;
  /** Control Recipe-revisie die voor deze registratie geldt (#120.7); ontbreekt bij oudere servers en lokale registraties. */
  control_recipe?: { code: string; revisie: number; baseline: string; actuele_revisie: number;
    receptfase?: { element_code: string; element_name: string; herhaling?: { nummer: number; aantal: number } } | null;
    occurrence_identity?: { revision_id: string; snapshot_id: string; occurrence_id: string } | null;
    /** Instructies van deze stap (#121/U1); bevestigingsplichtige moeten vóór het afronden bevestigd zijn. */
    instructies?: Instructie[];
    /** Toegewezen middelen voor deze receptfase met actuele status (#121/U2). */
    middelen?: { eis: string; middel: string; status: string }[];
    /** De ploegleider houdt de batch vast: geen nieuwe stap (#121/U3). */
    vastgehouden?: boolean;
    /** Waarom (D204). */
    hold_reason?: string;
    /** Lotstap: per middelenvereiste de gekozen middelen en de kandidaten (D151). */
    middelkeuze?: EquipmentChoice[];
    /** Materialen van deze receptfase (D149). */
    materialen?: { code: string; materiaal: string; naam: string; revisie: number; richting: "input" | "output";
      hoeveelheid: number | null; eenheid: string; grondstof: string | null }[] } | null;
  /** Bij de start golden andere grenzen of hoeveelheden dan getoond (D177); aanwezig tot de medewerker dat bevestigt. */
  start_context_changes?: StartContextChange[];
  /** Open conflicten: een veld of grondstof is twee keer ingevuld (sinds 0.52.0, #85). */
  conflicten?: Conflict[];
  /** Alleen lokaal: er wachten nog acties voor deze registratie. */
  lokaal?: boolean;
  /** Alleen lokaal (D175): lotstap met lotcontract waarvan de server de start nog niet bevestigde; nog geen invoer. */
  contextPending?: boolean;
  /** Geschiedenis van een batch of lot (D175): receptfase, voorkomen en poging binnen die fase. */
  recipe_phase?: { element_code: string; element_name: string; repeat_no?: number; repeat_count?: number; attempt_no?: number | null };
  /** Product, recept met revisie en order (H4); ontbreekt bij een oudere kopie. */
  work_context?: import("./work-context").WorkContext;
  /** Status van de batch of het lot nu (#185); ontbreekt bij een oudere kopie. */
  subject_status?: string | null;
}

export interface Instructie {
  code: string; element: string; receptfase: boolean; tekst: string; bevestigen: boolean;
  bevestigd_op: string | null; bevestigd_door: string | null;
  /** Alleen lokaal: bevestiging staat nog in de wachtrij. */
  wacht?: boolean;
}

export interface Werkvoorraad {
  open: Registratie[];
  /** Uitgegeven werk voor een latere dag dat in deze stap begint (D204); ontbreekt bij een oudere server. */
  planned_later?: { batch_number: string; product_code: string | null; product_name: string | null; planned_day: string }[];
  wachtend: { soort: "batch" | "lot"; work_context?: import("./work-context").WorkContext; nummer: string; sinds: string | null; product?: string | null; product_name?: string | null; hold_reason?: string | null; herbewerking?: string | null; recipe_application_required?: boolean;
    /** Lot met lotcontract (D175): invoer pas na bevestiging van de start. */
    lot_contract_required?: boolean;
    /** Wat er te starten was toen de lijst werd opgehaald (D177); gaat mee met de start. */
    start_expectation?: StartExpectation | null;
    /** D201, alleen op de pc: de ploegleider houdt dit lot vast. */
    held?: boolean }[];
  /** Lots waarvan de grenzen bij de start afweken van wat de medewerker zag (D177). */
  start_notices?: { id: string; lotnummer: string }[];
}
export interface StartExpectation { attempt: number; rework_id: string | null }
/** Eén verschil tussen de getoonde en de bij de start vastgelegde receptgegevens (D177). */
export interface StartContextChange { kind: "field" | "material"; code: string; unit: string | null; shown: Record<string, number | null>; applied: Record<string, number | null> }

export interface Overzicht {
  stapcode: string;
  open: number;
  wachtend: number;
}
