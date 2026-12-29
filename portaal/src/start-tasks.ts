// Startpagina: wat er nu op deze persoon wacht (66, 157; D209). Elke bron telt alleen wat hij mag zien. Lukt een bron niet,
// dan ontbreekt die regel en zegt de startpagina dat de lijst niet compleet is.
import { haal, heeftProductRecht, heeftRecht, magMiddelenstatus, magReceptbeoordeling, magReceptconcept, magWerkplanning, rechten } from "./basis";
import { latestRound, loadCatalog } from "./engineering/catalog";
import { needsMe } from "./engineering/beoordelingen";

export interface Task { text: string; count: number; href: string }
export interface OpenTasks { tasks: Task[]; complete: boolean; /** Er is een bron die deze persoon mag zien. */ any: boolean }

export async function openTasks(): Promise<OpenTasks> {
  if (!rechten()?.personal) return { tasks: [], complete: true, any: false };
  let complete = true;
  const pending: Promise<Task[]>[] = [];
  const add = (allowed: boolean, load: () => Promise<[count: number, one: string, more: string, href: string][]>) => {
    if (allowed) pending.push(load().then((rows) => rows.filter(([n]) => n > 0).map(([count, one, more, href]) => ({ count, text: count === 1 ? one : more, href })), () => { complete = false; return []; }));
  };
  const count = async <T>(path: string, use: (x: T) => boolean = () => true) => (await haal<T[]>(path)).filter(use).length;
  // Kwaliteit
  add(heeftRecht("inspection.batch.decide"), async () => [[await count("/analyse/te-beoordelen"), "batch wacht op een besluit van Kwaliteit", "batches wachten op een besluit van Kwaliteit", "#/kwaliteit/beoordelen"]]);
  add(heeftRecht("inspection.record", "inspection.decide"), async () => {
    const rows = await haal<{ te_meten: number }[]>("/keuringen"), measure = rows.filter((k) => k.te_meten > 0).length;
    return [[heeftRecht("inspection.record") ? measure : 0, "stap wacht op een meting van Kwaliteit", "stappen wachten op een meting van Kwaliteit", "#/kwaliteit/beoordelen"],
      [heeftRecht("inspection.decide") ? rows.length - measure : 0, "stap wacht op een keuringsbesluit", "stappen wachten op een keuringsbesluit", "#/kwaliteit/beoordelen"]];
  });
  // Ploegleider
  // Onderhoud kijkt naar middelen; de productie naar stappen, met of zonder middel.
  add(heeftRecht("downtime.read") && heeftRecht("execution.read", "analysis.execution.read"), async () => [[await count("/stilstand"), "stap staat stil", "stappen staan stil", "#/productie/stilstand"]]);
  add(heeftRecht("maintenance.downtime.read"), async () => [[await count("/stilstand/middelen"), "middel staat stil", "middelen staan stil", "#/maintenance/middelstilstand"]]);
  add(heeftRecht("execution.correct"), async () => [[await count("/conflicten/offline-invoer?open=true"), "keer invoer om na te kijken", "keer invoer om na te kijken", "#/productie/offline-invoer"]]);
  add(heeftProductRecht("execution.hold"), async () => [[await count<{ state: string; may_hold: boolean }>("/control-recipe-changes/execution", (b) => b.state === "held" && b.may_hold), "batch wordt vastgehouden", "batches worden vastgehouden", "#/productie/uitvoering"]]);
  add(magWerkplanning() && heeftProductRecht("dispatch.release"), async () => {
    const endOfDay = new Date(); endOfDay.setHours(24, 0, 0, 0);
    const { orders } = await haal<{ orders: { status: string; jobs: Work[]; requests: { jobs: Work[] }[] }[] }>("/work-planning/overview");
    const jobs = orders.filter((o) => o.status === "released").flatMap((o) => [...o.jobs, ...o.requests.flatMap((r) => r.jobs)]).filter((j) => j.status === "planned" && Date.parse(j.planned_start) < endOfDay.getTime());
    return [[new Set(jobs.map((j) => j.id)).size, "keer gepland werk voor vandaag of eerder is nog niet uitgegeven", "keer gepland werk voor vandaag of eerder is nog niet uitgegeven", "#/planning/werkvrijgave"]];
  });
  // Wijzigingen van lopende recepten
  for (const [role, portal] of [["engineering", "engineering"], ["quality", "kwaliteit"]] as const)
    add(heeftProductRecht(`control_recipe.change.approve.${role}`), async () => [[await count<{ can_decide: string[] }>("/control-recipe-changes?open=true", (x) => x.can_decide.includes(role)), "receptwijziging van een lopende batch wacht op je goedkeuring", "receptwijzigingen van lopende batches wachten op je goedkeuring", `#/${portal}/receptwijzigingen`]]);
  // Recepten
  add(magReceptconcept() || magReceptbeoordeling(), async () => {
    const groups = await loadCatalog((p) => p.can_edit || p.can_review);
    const review = groups.flatMap((g) => g.product.can_review ? (g.rounds ?? []).filter((r) => needsMe(g.product.id, r)) : []).length;
    const rejected = groups.flatMap((g) => g.recipes.flatMap((r) => r.versions.filter((v) => v.lifecycle_status === "draft" && latestRound(g.rounds, v)?.rejected_domains?.length))).length;
    return [[review, "recept wacht op jou", "recepten wachten op jou", "#/engineering/beoordelingen"], [rejected, "recept is afgewezen en moet worden aangepast", "recepten zijn afgewezen en moeten worden aangepast", "#/engineering/overzicht"]];
  });
  // Onderhoud en technisch beheer
  add(magMiddelenstatus() && heeftProductRecht("resource.status.manage"), async () => {
    const rows = await haal<{ status: string }[]>("/resources/statuses"), of = (s: string) => rows.filter((x) => x.status === s).length;
    return [[of("unknown"), "middel heeft nog geen technische status", "middelen hebben nog geen technische status", "#/maintenance/middelkaart"], [of("blocked"), "middel is geblokkeerd", "middelen zijn geblokkeerd", "#/maintenance/middelkaart"]];
  });
  add(heeftRecht("system.read"), async () => [[(await haal<{ waarschuwingen: unknown[] }>("/beheer/server?brief=true")).waarschuwingen.length, "waarschuwing van de server", "waarschuwingen van de server", "#/beheer/server"]]);
  const any = pending.length > 0, tasks = (await Promise.all(pending)).flat();
  return { tasks, complete, any };
}
interface Work { id: string; status: string; planned_start: string }
