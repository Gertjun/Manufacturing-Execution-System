// MES-testdatagenerator (#151, docs/mes/TESTDATA.md). Alleen fictieve gegevens.
// Gebruik (vanuit api/): npx tsx ../tools/testdata/genereer.ts <eigenaar-url> <mes_app-url> [dagen]
import { startKern, stopKern, op, zetTijdenTerug, zetVirtueleReeks, dagen } from "./kern.js";
import { maakStam } from "./stam.js";
import { maakRecept } from "./recept.js";

const [eigenaarUrl, appUrl, dagenArg] = process.argv.slice(2);
if (!eigenaarUrl || !appUrl) {
  console.error("Gebruik: genereer.ts <eigenaar-url> <mes_app-url> [dagen]");
  process.exit(2);
}
const periode = Number(dagenArg ?? 90);

// De nagebootste periode eindigt 30 dagen vóór nu (zie TESTDATA.md §2), op een hele dag.
const eind = new Date(); eind.setUTCHours(0, 0, 0, 0);
const eindSim = dagen(eind, -30);
const beginSim = dagen(eindSim, -periode);

const k = await startKern(eigenaarUrl, appUrl);
try {
  zetVirtueleReeks(beginSim);
  const stam = await op(dagen(beginSim, -30), () => maakStam(k, beginSim));
  const recepten = [];
  for (const [i, code] of ["PRD-A", "PRD-B", "PRD-C"].entries()) {
    recepten.push(await op(dagen(beginSim, -14 + i), () => maakRecept(k, stam, code)));
  }
  await zetTijdenTerug(k);
  console.log(`Klaar: ${recepten.length} recepten, periode ${beginSim.toISOString().slice(0, 10)} t/m ${eindSim.toISOString().slice(0, 10)}`);
} finally {
  await stopKern(k);
}
