// Afzonderlijke fictieve uitzonderingsorders (#151-B); uitsluitend echte MES-API's.
import { api, sessie, nieuwId, uren, dagen, v } from "./kern.js";
import { planWeek, geefVrij, type Context } from "./productie.js";

export async function planUitzonderingen(c: Context) {
  const dag = dagen(c.eind, 2);
  const jobs = await planWeek(c, [{ product: "PRD-A", slots: [6, 9, 12, 15].map(u => uren(dag, u)), eerste: 0 }], "SCN-WERKVRIJGAVE");
  const sv = await sessie(c.k, "mes.supervisor");
  const pl = await sessie(c.k, "mes.planner");
  const mg = await sessie(c.k, "mes.manager");
  const pad = "/work-planning";
  const detail = (id: string) => api(c.k, "GET", pad + "/jobs/" + id, pl);
  const wijzig = async (id: string, actie: string, token: string, reason: string) =>
    api(c.k, "POST", pad + "/jobs/" + id + "/" + actie, token,
      { expected_change_no: (await detail(id)).job.change_no, reason, password: "demo" });
  await geefVrij(c, jobs.slice(0, 3), "mes.supervisor");
  const nummer = jobs[0].batchnummer;
  await wijzig(jobs[0].id, "revoke", mg, "Fictief: werkvolgorde aangepast");
  await geefVrij(c, [jobs[0]], "mes.supervisor");
  if (jobs[0].batchnummer !== nummer) throw new Error("Hervrijgave veranderde batchnummer");
  await wijzig(jobs[1].id, "cancel-released", sv, "Fictief: productieorder vervalt");
  await wijzig(jobs[2].id, "revoke", mg, "Fictief: wacht op grondstoffen");
  const id = jobs[3].id;
  const spoed = await api(c.k, "POST", pad + "/releases", sv, {
    request_id: nieuwId(), job_order_ids: [id], expected_released_ids: [id],
    rush: true, reason: "Fictief: urgente klantvraag", valid_until: v(uren(dag, 23)), password: "demo"
  });
  if (spoed.status !== "completed" || !spoed.items?.[0]?.batchnummer) throw new Error("Spoedvrijgave onvolledig");
  const [a,b,d,e] = await Promise.all(jobs.map(j => detail(j.id)));
  if (a.job.status !== "dispatched" || a.dispatches.length !== 2 ||
      b.job.status !== "cancelled" || d.job.status !== "planned" ||
      e.job.status !== "dispatched" || !e.dispatches.some((x: any) => x.rush === true))
    throw new Error("Uitzonderingsscenario's werkvrijgave onvolledig");
  c.stats.uitzonderingsbatches = jobs.length;
}
