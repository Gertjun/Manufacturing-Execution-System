// Schrijft openapi.json, waaruit later ook een .NET-client gegenereerd kan worden.
import { writeFileSync } from "node:fs";
import { bouwApp } from "./app.js";
import { Genealogy } from "./routes/genealogy.js";
import { maakPool } from "./db.js";

const app = await bouwApp({ db: maakPool("postgres://ongebruikt@localhost/x"), jwtGeheim: "x".repeat(32) });
await app.ready();
writeFileSync("openapi.json", JSON.stringify(app.swagger(), null, 2));
// Keep the offline-free browser validator in sync with the same closed schema.
writeFileSync(new URL("../../gedeeld/genealogy-schema.json", import.meta.url), JSON.stringify(Genealogy) + "\n");
console.log("openapi.json geschreven");
await app.close();
process.exit(0);
