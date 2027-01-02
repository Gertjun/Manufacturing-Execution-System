import schema from "./genealogy-schema.json";
import { disclosure, h } from "./ui";

// Browser subset of the generated, closed TypeBox contract. Unknown types fail closed.
interface Shape {
  type?: string; const?: unknown; format?: string; anyOf?: Shape[]; properties?: Record<string, Shape>;
  minimum?: number; minItems?: number; maxItems?: number; items?: Shape;
}
function matches(rule: Shape, value: unknown): boolean {
  if (rule.anyOf) return rule.anyOf.some(option => matches(option, value));
  if ("const" in rule) return rule.const === value;
  switch (rule.type) {
    case "null": return value === null;
    case "boolean": return typeof value === "boolean";
    case "integer": return typeof value === "number" && Number.isSafeInteger(value) && value >= (rule.minimum ?? 0);
    case "string":
      if (typeof value !== "string") return false;
      if (rule.format === "uuid") return /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);
      if (rule.format === "date-time") return /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,6})?(Z|\+00:00)$/.test(value) && Number.isFinite(Date.parse(value));
      return !rule.format;
    case "array": return Array.isArray(value) && value.length >= (rule.minItems ?? 0)
      && value.length <= (rule.maxItems ?? Infinity) && value.every(item => matches(rule.items!, item));
    case "object": {
      if (!value || typeof value !== "object" || Array.isArray(value) || !rule.properties) return false;
      const fields = Object.entries(rule.properties);
      return fields.length === Object.keys(value).length && fields.every(([key, child]) =>
        Object.hasOwn(value, key) && matches(child, (value as Record<string, unknown>)[key]));
    }
    default: return false;
  }
}
/** Closed contract plus semantic invariants: the only gate before DOM and exports. */
export function validProjection(value: unknown): boolean {
  return matches(schema as Shape, value) && semanticallyValid(value as Projection);
}
/** B1-F05: invariants a JSON schema cannot express. Any violation fails closed like a shape error. */
export function semanticallyValid(data: Projection): boolean {
  const contract = data.sections.contract;
  if (contract.status === "recorded") {
    const value = contract.data as { original_release: unknown; selected_release: unknown };
    if (canonical(value.original_release) !== canonical(value.selected_release)) return false;
  }
  const original = data.sections.original_norm_release;
  if (contract.status === "recorded" && (original.status !== "recorded"
    || canonical(original.data) !== canonical((contract.data as { original_release: unknown }).original_release))) return false;
  const formation = data.sections.formation, frozen = data.sections.frozen_members;
  if (formation.status === "recorded" && frozen.status === "recorded"
    && (formation.data as { actual_batch_count: number }).actual_batch_count !== (frozen.data as unknown[]).length) return false;
  if (formation.status === "recorded" && (formation.data as { lot_id: string }).lot_id !== data.lot.id) return false;
  // G-H3a-B2 N07: a recorded contract belongs to this lot and needs recorded formation and composition.
  if (contract.status === "recorded" && ((contract.data as { snapshot_lot_id: string }).snapshot_lot_id !== data.lot.id
    || formation.status !== "recorded" || frozen.status !== "recorded")) return false;
  // Source identities are unique within their section.
  const unique = (key: string, field: string) => {
    const section = data.sections[key];
    if (section.status !== "recorded" || !Array.isArray(section.data)) return true;
    const ids = section.data.map(item => item[field]);
    return new Set(ids).size === ids.length;
  };
  return unique("current_members", "batch_id") && unique("frozen_members", "batch_id") && unique("frozen_members", "job_order_id")
    && unique("registrations", "registration_id") && unique("rework_orders", "rework_id") && unique("batch_decisions", "decision_id")
    && crossLinksValid(data);
}
type Linked = { status: string; value: Record<string, unknown> | null };
/** G-H3a-B3 F11: links between recorded sections must agree. Sections that are not recorded are respected
 * as such and never reconstructed; a contradiction between two recorded sections fails closed. */
function crossLinksValid(data: Projection): boolean {
  const recorded = (key: string) => data.sections[key].status === "recorded" && Array.isArray(data.sections[key].data)
    ? data.sections[key].data as Record<string, unknown>[] : null;
  const members = [recorded("current_members"), recorded("frozen_members")].filter(Boolean).flat() as Record<string, unknown>[];
  const batches = new Set(members.map(item => item.batch_id));
  const membersKnown = data.sections.current_members.status === "recorded";
  const subjectOk = (item: Record<string, unknown>) => item.subject_kind === "lot" ? item.subject_id === data.lot.id
    : item.subject_kind === "batch" && (!membersKnown || batches.has(item.subject_id));
  const registrations = recorded("registrations"), orders = recorded("rework_orders"), decisions = recorded("batch_decisions");
  if (decisions && membersKnown && decisions.some(item => !batches.has(item.batch_id))) return false;
  const byRegistration = new Map((registrations ?? []).map(item => [item.registration_id, item]));
  const byOrder = new Map((orders ?? []).map(item => [item.rework_id, item]));
  // G-H3a-B4 N05: an inspection, and the rework order it points to, occur once.
  const inspections = (registrations ?? []).map(item => item.inspection as { status: string; data: Record<string, unknown> | null })
    .filter(inspection => inspection.status === "recorded").map(inspection => inspection.data!);
  const reworkLinks = inspections.map(inspection => inspection.rework_id).filter(id => id !== null);
  if (new Set(inspections.map(inspection => inspection.inspection_id)).size !== inspections.length
    || new Set(reworkLinks).size !== reworkLinks.length) return false;
  // One application per (application, attempt), always with the same binding, occurrence, physical step and
  // subject (G-H3a-B5 R05).
  const applications = new Map<unknown, string>(), attempts = new Set<string>();
  for (const item of registrations ?? []) {
    const application = item.application as Linked;
    if (application.status !== "recorded") continue;
    const key = String(application.value!.application_id);
    const shape = `${application.value!.binding_id}/${application.value!.occurrence_id}/${item.step_id}/${item.subject_id}`;
    if ((applications.has(key) && applications.get(key) !== shape) || attempts.has(`${key}#${item.attempt_no}`)) return false;
    applications.set(key, shape); attempts.add(`${key}#${item.attempt_no}`);
  }
  // The recorded contract names its formation registration: attempt 1 of the formation application, on the lot.
  const contract = data.sections.contract;
  if (contract.status === "recorded" && registrations) {
    const formation = contract.data as Record<string, unknown>;
    const registration = byRegistration.get(formation.formation_registration_id);
    const application = registration?.application as Linked | undefined;
    if (!registration || registration.subject_kind !== "lot" || registration.subject_id !== data.lot.id
      || registration.attempt_no !== formation.formation_attempt_no || application?.status !== "recorded"
      || application.value!.application_id !== formation.formation_application_id
      || application.value!.binding_id !== formation.formation_binding_id) return false;
  }
  for (const item of registrations ?? []) {
    if (!subjectOk(item)) return false;
    const application = item.application as Linked;
    if (application.status === "recorded" && item.subject_kind !== "lot") return false;
    const inspection = item.inspection as { status: string; data: Record<string, unknown> | null };
    if (inspection.status !== "recorded") continue;
    const own = inspection.data!;
    if (own.registration_id !== item.registration_id) return false;
    if (own.rework_id !== null && orders) {
      const order = byOrder.get(own.rework_id);
      const origin = order?.origin_inspection as Linked | undefined;
      if (!order || order.subject_id !== item.subject_id
        || origin?.status !== "recorded" || origin.value?.inspection_id !== own.inspection_id) return false;
    }
  }
  // A registration is the follow-up of at most one rework order.
  const followups = (orders ?? []).map(order => order.followup_registration as Linked)
    .filter(link => link.status === "recorded").map(link => link.value!.registration_id);
  if (new Set(followups).size !== followups.length) return false;
  for (const order of orders ?? []) {
    if (!subjectOk(order)) return false;
    const followup = order.followup_registration as Linked;
    if (followup.status === "recorded" && registrations) {
      const registration = byRegistration.get(followup.value?.registration_id);
      if (!registration || registration.subject_id !== order.subject_id
        || registration.attempt_no !== followup.value?.attempt_no || registration.step_id !== order.target_step_id) return false;
    }
    const origin = order.origin_inspection as Linked;
    if (origin.status === "recorded" && registrations && !(registrations).some(item => {
      const inspection = item.inspection as { status: string; data: Record<string, unknown> | null };
      return inspection.status === "recorded" && inspection.data!.inspection_id === origin.value?.inspection_id
        && inspection.data!.rework_id === order.rework_id && item.subject_id === order.subject_id;
    })) return false;
  }
  return true;
}
type Cell = string | number | null;
type Row = Record<string, Cell>;
type Section = { status: string; data: Record<string, unknown> | Record<string, unknown>[] | null };
interface Projection {
  lot: { id: string; number: string }; schema_version: number; read_at: string; sections: Record<string, Section>;
}
const titles: Record<string, string> = {
  current_members: "Actuele batches", frozen_members: "Samenstelling", formation: "Lotvorming",
  original_norm_release: "Oorspronkelijke normvrijgave", contract: "Gekozen lotcontract",
  legacy_membership_reconciliation: "Historische volledigheid", registrations: "Registraties en keuringen",
  rework_orders: "Herbewerkingsopdrachten", batch_decisions: "Batchbesluiten",
};
const names: Record<string, string> = {
  batch_number: "Batch", job_order_code: "Batchopdracht", control_recipe_code: "Control Recipe",
  revision: "Revisie", work_request_code: "Werkopdracht", production_order_code: "Productieorder",
  nominal_batch_count: "Lotnorm (batches)", actual_batch_count: "Werkelijk bij vorming",
  approval_required: "Goedkeuring vereist bij afwijking", approved_by: "Vastgelegde goedkeurder",
  formed_at: "Vormingsmoment (UTC)", formed_by: "Gevormd door", approval_at: "Goedkeuringsmoment",
  deviation_reason: "Reden normafwijking", lot_route: "Lotroute", original_release: "Normvrijgave",
  selected_release: "Gekozen vrijgave", recipe_version_name: "Receptversie", recipe_code: "Recept",
  reason: "Reden", status: "Status", result: "Resultaat", subject_kind: "Onderwerp", inspection: "Keuring",
  decided_at: "Besluitmoment", decided_by: "Beslist door", created_by: "Aangemaakt door",
  created_at: "Aangemaakt op", started_at: "Gestart", completed_at: "Voltooid", attempt_no: "Poging",
  withdrawn_at: "Ingetrokken op", withdrawn_by: "Ingetrokken door", withdrawal_reason: "Reden intrekking",
  identifier: "Huidige identificatie", label_kind: "Soort identificatie", value: "Waarde",
  decision: "Besluit", data: "Gegevens", transition: "Overgang", application: "Toepassing",
  origin_inspection: "Oorspronkelijke keuring", followup_registration: "Vervolgregistratie",
  measurement_cutoff: "Meetgrens", recorded_at: "Vastgelegd op", formation_attempt_no: "Vormingspoging",
};
const messages: Record<string, string> = {
  recorded: "Vastgelegd", unknown: "Onbekend", unavailable: "Historisch bewijs ontbreekt",
  inconsistent: "Brongegevens niet eenduidig.", not_applicable: "Niet van toepassing",
  proven_exclusions: "Niet alle batchopdrachten zijn in dit lot opgenomen; de historische uitsluiting is onderbouwd.",
  complete: "De historische samenstelling is volledig.", current_identifier: "Huidige identificatie",
};
// B1-F06: column type from the source field name, never from a display label.
const TIME_FIELDS = new Set(["formed_at", "started_at", "completed_at", "created_at", "withdrawn_at", "decided_at",
  "measurement_cutoff", "recorded_at"]);
const COUNT_FIELDS = new Set(["nominal_batch_count", "actual_batch_count", "revision", "attempt_no", "formation_attempt_no"]);
export type ColumnKind = "time" | "count" | "text";
function flatten(source: Record<string, unknown>, row: Row = {}, prefix = "", kinds: Record<string, ColumnKind> = {}, parent = ""): Row {
  for (const [key, value] of Object.entries(source)) {
    const label = prefix + (names[key] ?? key.replaceAll("_", " "));
    const field = key === "value" ? parent : key;
    if (Array.isArray(value)) { row[label] = value.join(" → "); kinds[label] = "text"; }
    else if (value && typeof value === "object") flatten(value as Record<string, unknown>, row, label + " · ", kinds, key);
    else {
      row[label] = typeof value === "boolean" ? value ? "Ja" : "Nee" : value as Cell;
      kinds[label] = TIME_FIELDS.has(field) ? "time" : COUNT_FIELDS.has(field) && typeof value === "number" ? "count" : "text";
    }
  }
  return row;
}
export function tables(data: Projection) {
  return Object.entries(titles).map(([key, title]) => {
    const { status, data: content } = data.sections[key];
    const records = Array.isArray(content) ? content : content ? [content] : [];
    const kinds: Record<string, ColumnKind> = {};
    const rows = records.map(record => flatten(record, {}, "", kinds));
    const headers = [...new Set(rows.flatMap(row => Object.keys(row)))];
    return { key, title, status, rows, headers, kinds };
  });
}
const SYSTEM_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** Tijd op het scherm: plaatselijke tijd met seconden (bevinding 67); de exacte UTC-tijd staat in Excel en bij aanwijzen. */
const preciseTime = (iso: string) => new Date(iso).toLocaleString("nl-NL", { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit", second: "2-digit" });
function render(data: Projection) {
  const panel = h("article", { class: "formation-evidence" },
    h("h2", {}, "Lotgenealogie " + data.lot.number),
    h("p", {}, "Gelezen op " + preciseTime(data.read_at)),
    h("p", { class: "sub" }, "Dit is het bewijs van het samenvoegen, zoals het toen is vastgelegd. De tabel bovenaan het lotpaspoort toont dezelfde batches. Het moment van samenvoegen is niet automatisch het moment van goedkeuring."));
  for (const { key, title, status, rows, kinds } of tables(data)) {
    const summary = key === "legacy_membership_reconciliation" && status === "unavailable"
      ? "De volledigheid van de historische samenstelling is niet vast te stellen." : messages[status];
    const group = h("details", { open: ["formation", "current_members", "legacy_membership_reconciliation"].includes(key) },
      h("summary", {}, title + " — " + summary));
    if (key === "current_members") group.append(h("ul", {}, rows.map(row => h("li", {}, row.Batch))));
    for (const row of rows) {
      // Bevinding 51: kenmerken die alleen het systeem gebruikt, staan achter een uitklapper; op papier staan ze er gewoon bij.
      const fields = h("dl", { class: "feiten" }), technical = h("dl", { class: "feiten" });
      for (const [label, value] of Object.entries(row)) {
        if (value === null || (key === "current_members" && label === "Batch")) continue;
        const caption = /(^| · )(Status|Resultaat|Soort identificatie)$/.test(label) ? messages[String(value)] : null;
        const time = kinds[label] === "time" && typeof value === "string";
        (typeof value === "string" && SYSTEM_ID.test(value) ? technical : fields).append(h("div", {}, h("dt", {}, time ? label.replace(" (UTC)", "") : label),
          h("dd", time ? { title: value } : {}, caption ?? (time ? preciseTime(value) : value))));
      }
      if (fields.childElementCount) group.append(fields);
      if (technical.childElementCount) group.append(disclosure("Technische kenmerken", technical));
    }
    panel.append(group);
  }
  panel.append(disclosure("Technische kenmerken van het lot", h("p", {}, "Lot-ID " + data.lot.id + " · Schema 1 · Gelezen op " + data.read_at)));
  return panel;
}
function canonical(value: unknown): string {
  return JSON.stringify(value, (_k, item) => item && typeof item === "object" && !Array.isArray(item)
    ? Object.fromEntries(Object.keys(item).sort().map(key => [key, item[key]])) : item);
}
export interface Selection {
  number: string; token: () => string | null; scope: () => unknown; active: () => boolean;
  /** B1-F06: the request is really aborted when the selection becomes invalid; the generation stays decisive. */
  fetch: (signal: AbortSignal) => Promise<unknown>; excel?: (data: Projection) => void;
}
export function genealogyPanel(selection: Selection) {
  const root = h("section", { class: "blok kwaliteit-kaart", "aria-live": "polite" });
  const token = selection.token(), scope = selection.scope(), route = location.hash;
  const controller = new AbortController();
  const options = { signal: controller.signal };
  let generation = 0;
  let previous: string | undefined;
  const current = () => !controller.signal.aborted && root.isConnected && selection.active()
    && route === location.hash && token === selection.token() && scope === selection.scope() && navigator.onLine;
  const clear = () => {
    generation++;
    previous = undefined;
    root.replaceChildren();
    if (root.isConnected && !navigator.onLine) root.append(h("p", {}, "Lotgenealogie kan niet worden opgehaald. Maak verbinding en kies het lot opnieuw."));
    controller.abort();
    observer.disconnect();
    clearInterval(timer);
  };
  const observer = new MutationObserver(() => { if (!current()) clear(); });
  const timer = setInterval(() => { if (!current()) clear(); }, 250);
  observer.observe(document.body, { childList: true, subtree: true });
  for (const event of ["offline", "hashchange", "pagehide", "genealogy-invalidated"]) window.addEventListener(event, clear, options);
  window.addEventListener("storage", () => { if (!current()) clear(); }, options);
  async function load(action?: "excel" | "print") {
    if (!current() || !token) return clear();
    const request = ++generation;
    root.replaceChildren(h("p", {}, "Lotgenealogie ophalen…"));
    try {
      const result = await selection.fetch(controller.signal);
      if (request !== generation || !current()) return;
      if (!validProjection(result)) throw new Error("Ongeldige gegevens");
      const data = result as Projection;
      if (data.lot.number !== selection.number) throw new Error("Ander lot");
      const { read_at, ...semantic } = data;
      const next = canonical(semantic);
      if (action && next !== previous) {
        previous = undefined;
        root.replaceChildren(h("p", {}, "Lotgegevens gewijzigd. Kies het lot opnieuw."));
        return;
      }
      previous = next;
      const panel = render(data);
      root.replaceChildren(panel);
      if (selection.excel) panel.prepend(h("div", { class: "knoppen-klein geen-print" },
        h("button", { class: "knop", onclick: () => load("excel") }, "Naar Excel"),
        h("button", { class: "knop", onclick: () => load("print") }, "Genealogie afdrukken")));
      if (!current() || request !== generation) return;
      if (action === "excel") selection.excel?.(data);
      if (action === "print") {
        const frame = h("iframe", { title: "Lotgenealogie afdrukken" });
        frame.style.position = "fixed";
        frame.style.width = frame.style.height = "0";
        root.append(frame);
        const copy = panel.cloneNode(true) as HTMLElement;
        copy.querySelector(".geen-print")?.remove();
        copy.querySelectorAll("details").forEach(group => group.open = true);
        frame.contentDocument!.body.append(copy);
        frame.contentWindow!.print();
        frame.remove();
      }
    } catch (error) {
      if (!current() || request !== generation) return;
      previous = undefined;
      const status = (error as { status?: number })?.status;
      root.replaceChildren(h("p", {}, status === 404 ? "Lot niet beschikbaar" : status === 401
        ? "Sessie verlopen" : "Lotgenealogie kan niet worden opgehaald"));
      if (status !== 404 && status !== 401) root.append(h("button", { onclick: () => load() }, "Opnieuw proberen"));
    }
  }
  root.classList.add("geen-print");
  queueMicrotask(() => { void load(); });
  return root;
}
