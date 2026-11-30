// Stilstand, ploegoverdracht en gelezen meldingen (#151, TESTDATA.md §3 "Overig"). Alleen fictieve gegevens.
import { api, sessie, nieuwId, minuten, uren, dagen } from "./kern.js";
import type { Context } from "./productie.js";
import { OPERATORS, PLOEGLEIDERS } from "./stam.js";

const OORZAKEN: [string, number][] = [["STOR-MACH", 4], ["STOR-ELEK", 2], ["WACHT-GS", 3], ["WACHT-KW", 2], ["OMSTEL", 3], ["SCHOON", 2], ["ONDERH", 1], ["OVERIG", 1]];
const TOELICHTING: Record<string, string[]> = {
  "STOR-MACH": ["lager maakt geluid", "transportband loopt aan", "klep sluit niet"],
  "STOR-ELEK": ["sensor geeft geen signaal", "zekering gesprongen"],
  "WACHT-GS": ["grondstof nog niet geleverd", "partij nog niet vrijgegeven"],
  "WACHT-KW": ["wacht op labuitslag"],
};

function kiesOorzaak(c: Context) {
  let r = c.rnd.getal() * OORZAKEN.reduce((a, [, w]) => a + w, 0);
  for (const [code, w] of OORZAKEN) { if ((r -= w) <= 0) return code; }
  return "OVERIG";
}

/** Per dag één tot twee stilstanden op een batchstap; PS7 valt vaker stil (patroon voor de analyse). */
export function planOverig(c: Context, van: Date, tot: Date) {
  for (let d = new Date(van); d < tot; d = dagen(d, 1)) {
    const aantal = c.rnd.geheel(1, 2);
    for (let i = 0; i < aantal; i++) {
      const begin = minuten(uren(d, 6), c.rnd.geheel(0, 14 * 60));
      const stap = c.rnd.getal() < 0.3 ? "PS7" : `PS${c.rnd.geheel(1, 15)}`;
      const oorzaak = stap === "PS7" ? "STOR-MACH" : kiesOorzaak(c);
      const operator = c.rnd.kies(OPERATORS);
      const pc = `PC-${stap.slice(2).padStart(2, "0")}`;
      c.agenda.plan(begin, async () => {
        const token = await sessie(c.k, operator, pc);
        // Loopt er in die stap al een stilstand, dan is er niets nieuws te melden (409).
        const s = await api(c.k, "POST", "/stilstand", token, { id: nieuwId(), stapcode: stap, oorzaak,
          toelichting: TOELICHTING[oorzaak] ? c.rnd.kies(TOELICHTING[oorzaak]) : null }, [200, 201, 409]);
        if (!s?.id) return;
        c.stats.stilstand++;
        c.agenda.plan(minuten(begin, c.rnd.geheel(10, 120)), async () => {
          await api(c.k, "POST", `/stilstand/${s.id}/einde`, token, { notitie: c.rnd.getal() < 0.5 ? "opgelost" : undefined });
        });
      });
    }
    // Op de laatste dag loopt er "nu" een stilstand (nog niet beëindigd).
    if (dagen(d, 1) >= tot) {
      const begin = minuten(c.stop, -40);
      c.agenda.plan(begin, async () => {
        await api(c.k, "POST", "/stilstand", await sessie(c.k, OPERATORS[1], "PC-07"), { id: nieuwId(), stapcode: "PS7", oorzaak: "STOR-MACH", toelichting: "transportband loopt aan" }, [200, 201, 409]);
        c.stats.stilstand++;
      });
    }
    // Ploegoverdracht aan het eind van de vroege en de late dienst.
    for (const [uur, wie] of [[13.75, PLOEGLEIDERS[0]], [21.75, PLOEGLEIDERS[1]]] as const) {
      c.agenda.plan(uren(d, uur), async () => {
        const token = await sessie(c.k, wie, "PC-01");
        await api(c.k, "POST", "/overdracht", token, { id: nieuwId(), moment: uren(d, uur).toISOString(),
          bijzonderheden: c.rnd.kies(["Rustige dienst", "Menger 3 liep warm, in de gaten houden", "Twee batches vertraagd door stilstand PS7", "Alles volgens planning"]),
          aandachtspunten: c.rnd.getal() < 0.6 ? c.rnd.kies(["Grondstof GS-A bijna op", "Lab-uitslag lot nog open", "Schoonmaak PS9 gepland"]) : null });
      });
    }
    // Wekelijks leest de ploegleider alle meldingen; daarna blijven er weer ongelezen.
    if (d.getUTCDay() === 1) c.agenda.plan(uren(d, 7), async () => {
      await api(c.k, "POST", "/meldingen/alles-gelezen", await sessie(c.k, PLOEGLEIDERS[0]));
    });
  }
}
