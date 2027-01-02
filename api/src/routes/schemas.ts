import { WorkContext } from "./work-context.js";
import { Type } from "@fastify/type-provider-typebox";

const Tijd = Type.String({ format: "date-time" });
const OptTijd = Type.Union([Tijd, Type.Null()]);
/**
 * Getal of null. Bewust een JSON-schema met twee types in plaats van anyOf: Fastify zet invoer om
 * (coerceTypes) en zou bij anyOf [null, getal] de waarde 0 omzetten naar null (0.23.0).
 */
export const NulGetal = (o: Record<string, unknown> = {}) => Type.Unsafe<number | null>({ type: ["number", "null"], ...o });
/** Geheel getal of null; zie NulGetal. */
export const NulGeheel = (o: Record<string, unknown> = {}) => Type.Unsafe<number | null>({ type: ["integer", "null"], ...o });
const OptGetal = NulGetal();
const OptTekst = Type.Union([Type.Null(), Type.String()]);

export const Markering = Type.Union([Type.Literal("ok"), Type.Literal("buiten_tolerantie"), Type.Literal("buiten_grens")]);

export const Fout = Type.Object({ fout: Type.String() });

export const BatchNummer = Type.String({ pattern: "^B-[0-9]{4}-[0-9]{4}$", examples: ["B-2026-0161"] });
/** D189: de vorm van een lotnummer is per product in te stellen; de database kent de uitgegeven nummers. */
export const LotNummer = Type.String({ pattern: "^(?!B-)[A-Z][A-Z0-9-]{2,29}$", examples: ["L-2026-0042"] });
/** Processtap PS3, tussenkeuring TK1 of eindkeuring EK (keuringsstappen sinds 0.51.0, #80). */
export const StapCode = Type.String({ pattern: "^(PS[0-9]+|TK[0-9]+|EK[0-9]*)$", examples: ["PS3", "TK1", "EK"] });

export const RegistratieKort = Type.Object({
  work_context: Type.Optional(WorkContext),
  id: Type.String({ format: "uuid" }),
  stapcode: Type.String(),
  stapnaam: Type.String(),
  niveau: Type.String(),
  batchnummer: OptTekst,
  lotnummer: OptTekst,
  poging: Type.Integer(),
  herbewerking_start: Type.Boolean(),
  reden: OptTekst,
  status: Type.Union([Type.Literal("open"), Type.Literal("afgerond"), Type.Literal("afgebroken")]),
  operator: Type.String(),
  pc: Type.String(),
  gestart_op: Tijd,
  afgerond_op: OptTijd,
  product: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Productcode van de batch of het lot (D55)" })),
  product_name: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Productnaam, om te tonen (D203)" })),
  afgerond_door: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Wie de stap afrondde; kan een ander zijn dan wie startte (#55). Leeg vóór 0.39.0." })),
  afgerond_pc: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Pc waarop de stap werd afgerond (#55)" })),
  nageleverd_door: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Gebruiker die de stap van papier nainvoerde (#75); leeg als hij gewoon is ingevoerd" })),
  nageleverd_reden: Type.Optional(Type.Union([Type.Null(), Type.String()])),
  subject_status: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Status van de batch of het lot nu; in beoordeling, afgekeurd of geblokkeerd houdt afronden tegen (#185)" })),
  recipe_phase: Type.Optional(Type.Object({ element_code: Type.String(), element_name: Type.String(),
    repeat_no: Type.Optional(Type.Integer()), repeat_count: Type.Optional(Type.Integer()), attempt_no: Type.Optional(Type.Union([Type.Null(), Type.Integer()])),
  }, { description: "Receptfase in de geschiedenis van een batch of lot: het hoeveelste voorkomen, en de poging binnen die fase (D175)" })),
});

export const MeasurementNote = Type.Object({ id: Type.String({ format: "uuid" }), note: Type.String(), written_by: Type.String(), written_at: Type.String(), current: Type.Boolean() });
export const MeasurementCorrection = Type.Object({ id: Type.String({ format: "uuid" }), setting: OptGetal, measured: Type.Number(), reason: Type.String(),
  requested_by: Type.String(), requested_at: Type.String() }, { description: "Gemelde tikfout die nog op een beoordeling wacht (D192)" });

export const VeldMetWaarde = Type.Object({
  code: Type.String(),
  naam: Type.String(),
  soort: Type.String(),
  eenheid: OptTekst,
  grens_min: OptGetal,
  grens_max: OptGetal,
  tolerantie: OptGetal,
  tolerantie_soort: Type.String(),
  verplicht: Type.Boolean(),
  decimalen: Type.Optional(NulGeheel({ description: "Aantal decimalen bij het tonen; leeg = automatisch" })),
  gemeten_door: Type.Optional(Type.Union([Type.Literal("productie"), Type.Literal("kwaliteit")], { description: "Wie meet (sinds 0.37.0, #64)" })),
  recept: Type.Optional(Type.Object({
    parameter: Type.String(), doelwaarde: OptGetal, bediening_min: OptGetal, bediening_max: OptGetal, procesgrens_min: OptGetal, procesgrens_max: OptGetal,
    specificatie_min: OptGetal, specificatie_max: OptGetal, regelgrens_min: OptGetal, regelgrens_max: OptGetal,
  }, { description: "Receptwaarden uit de Control Recipe-revisie van deze registratie (#120.7); alleen bij een gekoppeld veld van een batch met Control Recipe" })),
  waarde: Type.Union([
    Type.Object({
      id: Type.String({ format: "uuid" }),
      setting: OptGetal,
      gemeten: Type.Number(),
      markering: Markering,
      gecorrigeerd: Type.Boolean(),
      ingevoerd_op: Tijd,
    }),
    Type.Null(),
  ]),
  notes: Type.Optional(Type.Array(MeasurementNote, { description: "Toelichtingen bij dit veld (D193); current = hoort bij de waarde die nu geldt" })),
  correction: Type.Optional(MeasurementCorrection),
});

export const GrondstofMetGebruik = Type.Object({
  code: Type.String(),
  naam: Type.String(),
  eenheid: OptTekst,
  verplicht: Type.Boolean(),
  recept: Type.Optional(Type.Union([Type.Null(), Type.Object({
    materiaal: Type.String(), naam: Type.String(), revisie: Type.Integer(),
    hoeveelheid: OptGetal, eenheid: Type.String(),
  })], { description: "Materiaal en hoeveelheid volgens het recept (D149); leeg als de stap geen receptmaterialen heeft" })),
  gebruik: Type.Union([
    Type.Object({
      id: Type.String({ format: "uuid" }),
      partij: Type.String(),
      hoeveelheid: OptGetal,
      gecorrigeerd: Type.Boolean(),
      ingevoerd_op: Tijd,
    }),
    Type.Null(),
  ]),
});

/** Keuring door Kwaliteit bij deze registratie (sinds 0.37.0, #64); leeg als de stap niets van Kwaliteit heeft. */
export const Keuring = Type.Object({
  id: Type.String({ format: "uuid" }),
  status: Type.Union([Type.Literal("open"), Type.Literal("vrijgegeven"), Type.Literal("herbewerken"), Type.Literal("afgekeurd")]),
  reden: OptTekst,
  besloten_door: OptTekst,
  besloten_op: OptTijd,
});

/** Open conflict: een veld of grondstof is twee keer ingevuld (sinds 0.52.0, #85, D75). */
export const Conflict = Type.Object({
  id: Type.String({ format: "uuid" }),
  soort: Type.Union([Type.Literal("waarde"), Type.Literal("grondstof")]),
  code: Type.String({ description: "Veldcode of grondstofcode" }),
  bestaand: Type.String({ description: "Wat er nu staat, als tekst" }),
  bestaand_door: OptTekst,
  bestaand_op: Tijd,
  nieuw: Type.String({ description: "De tweede invoer, als tekst" }),
  nieuw_door: Type.String(),
  nieuw_op: Tijd,
  wie_kiest: Type.Union([Type.Literal("ploegleider"), Type.Literal("kwaliteit")]),
});

export const RegistratieDetail = Type.Intersect([
  RegistratieKort,
  Type.Object({
    velden: Type.Array(VeldMetWaarde),
    grondstoffen: Type.Array(GrondstofMetGebruik),
    keuring: Type.Optional(Type.Union([Type.Null(), Keuring])),
    conflicten: Type.Optional(Type.Array(Conflict, { description: "Open conflicten in deze stap (sinds 0.52.0, #85)" })),
    start_context_changes: Type.Optional(Type.Array(Type.Object({ kind: Type.Union([Type.Literal("field"), Type.Literal("material")]), code: Type.String(),
      unit: Type.Union([Type.Null(), Type.String()]), shown: Type.Record(Type.String(), OptGetal), applied: Type.Record(Type.String(), OptGetal) }),
      { description: "Bij de start golden andere grenzen of hoeveelheden dan de medewerker zag; aanwezig tot hij dat bevestigt (D177)" })),
    control_recipe: Type.Optional(Type.Union([Type.Null(), Type.Object({
      code: Type.String(), revisie: Type.Integer(), baseline: Type.String(), actuele_revisie: Type.Integer(),
      receptfase: Type.Optional(Type.Union([Type.Null(), Type.Object({ element_code: Type.String(), element_name: Type.String(),
        herhaling: Type.Optional(Type.Object({ nummer: Type.Integer(), aantal: Type.Integer() },
          { description: "Herhaalde lotstap: het hoeveelste voorkomen van deze stap in het recept (D151)" })) })])),
      occurrence_identity: Type.Optional(Type.Union([Type.Null(), Type.Object({
        revision_id: Type.String({ format: "uuid" }),
        snapshot_id: Type.String({ format: "uuid" }),
        occurrence_id: Type.String({ format: "uuid" }),
      })], { description: "Vastgelegde batchtoepassing bij deze registratie" })),
      instructies: Type.Optional(Type.Array(Type.Object({
        code: Type.String(), element: Type.String(), receptfase: Type.Boolean(), tekst: Type.String(), bevestigen: Type.Boolean(),
        bevestigd_op: Type.Union([Type.String(), Type.Null()]), bevestigd_door: Type.Union([Type.String(), Type.Null()]),
      }), { description: "Instructies van deze stap uit de geldende revisie (#121/U1); bevestigingsplichtige moeten vóór het afronden bevestigd zijn" })),
      middelen: Type.Optional(Type.Array(Type.Object({ eis: Type.String(), middel: Type.String(), status: Type.String() }),
        { description: "Toegewezen middelen voor deze receptfase met actuele status (#121/U2)" })),
      hold_reason: Type.Optional(Type.String({ description: "Reden van vasthouden (D204)" })),
      vastgehouden: Type.Optional(Type.Boolean({ description: "De ploegleider houdt de batch vast; geen nieuwe stap (#121/U3)" })),
      middelkeuze: Type.Optional(Type.Array(Type.Object({
        eis: Type.String(), omschrijving: Type.String(), aantal: Type.Integer(), gekozen: Type.Array(Type.String()),
        kandidaten: Type.Array(Type.Object({ middel: Type.String(), naam: Type.String(), reden: Type.Union([Type.String(), Type.Null()]), gepland: Type.Optional(Type.Boolean()) })),
        gemeld: Type.Optional(Type.Array(Type.Object({ middel: Type.String(), status: Type.Union([Type.Literal("review"), Type.Literal("rejected")]),
          reden: Type.String(), gemeld_op: Type.Union([Type.String(), Type.Null()]) }),
          { description: "Gebruikt gemeld zonder verbinding, maar niet vanzelf bevestigd: wacht op een ploegleider of kreeg geen akkoord (D172)" })),
      }), { description: "Lotstap: per middelenvereiste de gekozen middelen en de kandidaten met de reden waarom ze niet kunnen (D151)" })),
      materialen: Type.Optional(Type.Array(Type.Object({
        code: Type.String(), materiaal: Type.String(), naam: Type.String(), revisie: Type.Integer(),
        richting: Type.Union([Type.Literal("input"), Type.Literal("output")]), hoeveelheid: OptGetal, eenheid: Type.String(),
        grondstof: Type.Union([Type.String(), Type.Null()]),
      }), { description: "Materialen van deze receptfase (D149); ingaande materialen legt de operator vast via de gekoppelde grondstof" })),
    })], { description: "Control Recipe-revisie die voor deze registratie geldt (#120.7); leeg zonder Control Recipe" })),
  }),
]);

export const Batch = Type.Object({
  batchnummer: Type.String(),
  status: Type.String(),
  bron: Type.String(),
  lotnummer: OptTekst,
  aangemaakt_op: Tijd,
  laatst_afgeronde_stap: OptTekst,
  open_stap: OptTekst,
  product: Type.Optional(Type.Union([Type.Null(), Type.String()], { description: "Productcode (D55)" })),
});

export const Besluit = Type.Object({
  besluit: Type.String(),
  reden: Type.String(),
  besloten_door: Type.String(),
  besloten_op: Tijd,
});

// D18: additive fields, keep the old step operator and completion timestamp unchanged.
export const MeasurementEvidence = {
  original_recorded_by: Type.Optional(OptTekst),
  original_recorded_at: Type.Optional(OptTijd),
  effective_recorded_by: Type.Optional(OptTekst),
  effective_recorded_at: Type.Optional(OptTijd),
};

export const PaspoortRegel = Type.Object({
  ...MeasurementEvidence,
  registration_id: Type.Optional(Type.String({ format: "uuid" })),
  batch_of_lot: Type.String(),
  stap: Type.String(),
  stapnaam: Type.Optional(Type.String()),
  poging: Type.Integer(),
  herbewerking_reden: OptTekst,
  veld: Type.String(),
  veldnaam: Type.String(),
  eenheid: OptTekst,
  setting: OptGetal,
  gemeten: Type.Number(),
  grens_min: OptGetal,
  grens_max: OptGetal,
  tolerantie: OptGetal,
  tolerantie_soort: OptTekst,
  markering: Markering,
  gecorrigeerd: Type.Boolean(),
  operator: Type.String(),
  pc: Type.String(),
  afgerond_op: OptTijd,
  decimalen: Type.Optional(NulGeheel({ description: "Aantal decimalen bij het tonen; leeg = automatisch" })),
  nageleverd: Type.Optional(Type.Boolean({ description: "De stap is van papier nageleverd (#75)" })),
});

export const REGISTRATIE_SQL = `
  SELECT r.id, s.code AS stapcode, s.naam AS stapnaam, s.niveau, b.batchnummer, l.lotnummer,
         r.poging, r.herbewerking_start, r.reden, r.status, o.naam AS operator, p.naam AS pc,
         r.gestart_op, r.afgerond_op, pr.code AS product, pr.naam AS product_name, ao.naam AS afgerond_door, ap.naam AS afgerond_pc,
         ng.gebruikersnaam AS nageleverd_door, r.nageleverd_reden, coalesce(b.status, l.status) AS subject_status
    FROM stapregistratie r
    LEFT JOIN gebruiker ng ON ng.id = r.nageleverd_door
    LEFT JOIN operator ao ON ao.id = r.afgerond_door
    LEFT JOIN pc ap ON ap.id = r.afgerond_pc_id
    LEFT JOIN product pr ON pr.id = r.product_id
    JOIN processtap s ON s.id = r.processtap_id
    LEFT JOIN batch b ON b.id = r.batch_id
    LEFT JOIN lot l ON l.id = r.lot_id
    JOIN operator o ON o.id = r.operator_id
    JOIN pc p ON p.id = r.pc_id`;
