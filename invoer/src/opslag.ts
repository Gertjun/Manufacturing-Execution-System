// Kleine laag boven IndexedDB. Drie bakken:
//  wachtrij     – acties die nog naar de server moeten
//  registraties – lokale kopie van registraties (ook die offline gestart zijn)
//  cache        – laatst bekende antwoorden van de server (config, werkvoorraad)

const NAAM = "batch-invoer";
const VERSIE = 1;

let dbBelofte: Promise<IDBDatabase> | null = null;

function open(): Promise<IDBDatabase> {
  if (!dbBelofte) {
    dbBelofte = new Promise((ok, fout) => {
      const req = indexedDB.open(NAAM, VERSIE);
      req.onupgradeneeded = () => {
        const db = req.result;
        db.createObjectStore("wachtrij", { keyPath: "volgnr", autoIncrement: true });
        db.createObjectStore("registraties", { keyPath: "id" });
        db.createObjectStore("cache");
      };
      req.onsuccess = () => ok(req.result);
      req.onerror = () => fout(req.error);
    });
  }
  return dbBelofte;
}

function verzoek<T>(r: IDBRequest<T>): Promise<T> {
  return new Promise((ok, fout) => {
    r.onsuccess = () => ok(r.result);
    r.onerror = () => fout(r.error);
  });
}

async function bak(naam: string, modus: IDBTransactionMode = "readonly") {
  return (await open()).transaction(naam, modus).objectStore(naam);
}

export const opslag = {
  async voegActiesToe(acties: unknown[], registratie: { sleutel: string; waarde: unknown } | undefined, controleer: (queue?: unknown[]) => void): Promise<void> {
    const db = await open();
    controleer();
    await new Promise<void>((ok, fout) => {
      const tx = db.transaction(["wachtrij", "cache"], "readwrite");
      tx.oncomplete = () => ok();
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij");
      const existing = queue.getAll();
      existing.onsuccess = () => {
        try {
          controleer(existing.result);
          for (const actie of acties) queue.add(actie);
          if (registratie) tx.objectStore("cache").put(registratie.waarde, registratie.sleutel);
        } catch (e) {
          tx.abort();
          fout(e);
        }
      };
    });
  },
  async alle<T>(naam: string): Promise<T[]> {
    return verzoek((await bak(naam)).getAll()) as Promise<T[]>;
  },
  async haal<T>(naam: string, sleutel: IDBValidKey): Promise<T | undefined> {
    return verzoek((await bak(naam)).get(sleutel)) as Promise<T | undefined>;
  },
  async zet(naam: string, waarde: unknown, sleutel?: IDBValidKey): Promise<IDBValidKey> {
    return verzoek((await bak(naam, "readwrite")).put(waarde, sleutel));
  },
  async weg(naam: string, sleutel: IDBValidKey): Promise<void> {
    await verzoek((await bak(naam, "readwrite")).delete(sleutel));
  },
  /**
   * #161 (D164): één wachtrijregel in één readwrite-transactie bijwerken of verwijderen, op basis van de
   * actuele regel en de actuele wachtrij. `decide` geeft "delete", een nieuwe waarde of null (niets doen).
   */
  async updateQueueEntry<T>(key: IDBValidKey, decide: (current: T | undefined, queue: T[]) => "delete" | T | null): Promise<"deleted" | "updated" | "unchanged"> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction("wachtrij", "readwrite");
      const store = tx.objectStore("wachtrij");
      let outcome: "deleted" | "updated" | "unchanged" = "unchanged";
      tx.oncomplete = () => ok(outcome);
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const all = store.getAll();
      all.onsuccess = () => {
        try {
          const queue = all.result as T[];
          const current = queue.find((entry) => (entry as { volgnr?: IDBValidKey }).volgnr === key);
          const decision = decide(current, queue);
          if (decision === "delete") { store.delete(key); outcome = "deleted"; }
          else if (decision !== null) { store.put(decision); outcome = "updated"; }
        } catch (e) {
          tx.abort();
          fout(e);
        }
      };
    });
  },
};
