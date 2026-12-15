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
  /**
   * Acties toevoegen en de lokale registratiekopie bijwerken in één transactie. `controleer` krijgt de actuele
   * wachtrij en de actuele kopie (eerst de genormaliseerde sleutel, anders een oudere schrijfwijze), zodat
   * markering, eigenaar en versie in dezelfde transactie worden getoetst (G-161-B6 S03).
   */
  async voegActiesToe(acties: unknown[], registratie: { sleutel: string; legacySleutel?: string; waarde: unknown } | undefined,
      controleer: (queue?: unknown[], currentCopy?: unknown) => unknown): Promise<void> {
    const db = await open();
    controleer();
    await new Promise<void>((ok, fout) => {
      const tx = db.transaction(["wachtrij", "cache"], "readwrite");
      tx.oncomplete = () => ok();
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij");
      const cache = tx.objectStore("cache");
      const existing = queue.getAll();
      existing.onsuccess = () => {
        const finish = (currentCopy: unknown) => {
          try {
            // controleer() geeft de te bewaren kopie terug (de wijziging op de actuele kopie), anders de meegegeven waarde.
            const value = controleer(existing.result, currentCopy);
            for (const actie of acties) queue.add(actie);
            if (registratie) cache.put(value ?? registratie.waarde, registratie.sleutel);
          } catch (e) {
            tx.abort();
            fout(e);
          }
        };
        if (!registratie) return finish(undefined);
        const now = cache.get(registratie.sleutel);
        now.onsuccess = () => {
          if (now.result !== undefined || !registratie.legacySleutel) return finish(now.result);
          const old = cache.get(registratie.legacySleutel);
          old.onsuccess = () => finish(old.result);
        };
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
  async updateQueueEntry<T>(key: IDBValidKey, decide: (current: T | undefined, queue: T[]) => "delete" | T | null,
      // G-161-B6 S04: optioneel, in dezelfde transactie, lokale kopieën bijwerken als de beslissing dat vraagt.
      cacheEffect?: { keys: string[]; when: (decision: T) => boolean; apply: (value: unknown) => unknown | null }): Promise<"deleted" | "updated" | "unchanged"> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(cacheEffect ? ["wachtrij", "cache"] : ["wachtrij"], "readwrite");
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
          else if (decision !== null) {
            store.put(decision); outcome = "updated";
            if (cacheEffect && cacheEffect.when(decision)) {
              const cache = tx.objectStore("cache");
              for (const cacheKey of cacheEffect.keys) {
                const read = cache.get(cacheKey);
                read.onsuccess = () => { const next = read.result === undefined ? null : cacheEffect.apply(read.result); if (next !== null) cache.put(next, cacheKey); };
              }
            }
          }
        } catch (e) {
          tx.abort();
          fout(e);
        }
      };
    });
  },
};
