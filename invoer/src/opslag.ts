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

/**
 * De persoonlijke kopie van één registratie staat onder precies één sleutel: prefix + ID in kleine letters
 * (D164, besluit Geert na G-161-B9). Andere schrijfwijzen worden bewust niet ondersteund: ID's ontstaan altijd in
 * kleine letters en er zijn geen pilotgegevens (D97).
 */
function readCopy(cache: IDBObjectStore, key: string, done: (value: unknown) => void) {
  const read = cache.get(key);
  read.onsuccess = () => done(read.result);
}

export const opslag = {
  /** G-161-B7 T01: kopie en wachtrij in één leestransactie, dus één samenhangende momentopname. */
  async registrationSnapshot(prefix: string, id: string): Promise<{ copy: unknown; queue: unknown[] }> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(["wachtrij", "cache"], "readonly");
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij").getAll();
      queue.onsuccess = () => readCopy(tx.objectStore("cache"), prefix + id, (copy) => ok({ copy, queue: queue.result }));
    });
  },
  /**
   * Een kopie bewaren onder de enige sleutel; `next` krijgt de huidige kopie en geeft de te bewaren waarde.
   * #165 (D175): met `keep` leest dezelfde transactie ook de wachtrij. Zegt `keep` dat er nog invoer openstaat, dan blijft een
   * bestaande kopie ongewijzigd en komt zij terug; tussen die toets en het schrijven kan geen nieuwe invoer komen.
   */
  async putRegistrationCopy(prefix: string, id: string, next: (current: unknown) => unknown, keep?: (queue: unknown[]) => boolean): Promise<unknown> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(keep ? ["wachtrij", "cache"] : ["cache"], "readwrite");
      const cache = tx.objectStore("cache");
      let stored: unknown;
      tx.oncomplete = () => ok(stored);
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const write = (pending: boolean) => readCopy(cache, prefix + id, (current) => {
        if (pending && current !== undefined) { stored = current; return; }
        stored = next(current);
        cache.put(stored, prefix + id);
      });
      if (!keep) return write(false);
      const queue = tx.objectStore("wachtrij").getAll();
      queue.onsuccess = () => {
        let pending: boolean;
        try { pending = keep(queue.result); } catch (e) { tx.abort(); return fout(e); }
        write(pending);
      };
    });
  },
  /**
   * Acties toevoegen en de lokale registratiekopie bijwerken in één transactie. `controleer` krijgt de actuele
   * wachtrij en de actuele kopie, zodat markering, eigenaar en inhoud in dezelfde transactie worden getoetst (G-161-B6 S03).
   */
  async voegActiesToe(acties: unknown[], registratie: { prefix: string; id: string; waarde: unknown } | undefined,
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
            if (registratie) cache.put(value ?? registratie.waarde, registratie.prefix + registratie.id);
          } catch (e) {
            tx.abort();
            fout(e);
          }
        };
        if (!registratie) return finish(undefined);
        readCopy(cache, registratie.prefix + registratie.id, finish);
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
   * Eén cachewaarde lezen en bijwerken in één transactie, met de wachtrij van dat moment erbij; `decide` geeft "delete",
   * een nieuwe waarde of null, of gooit een fout (dan verandert er niets). Geeft de waarde daarna.
   */
  async updateCacheEntry<T>(key: string, decide: (current: T | undefined, queue: unknown[]) => "delete" | T | null): Promise<T | undefined> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(["wachtrij", "cache"], "readwrite");
      const cache = tx.objectStore("cache");
      let result: T | undefined;
      tx.oncomplete = () => ok(result);
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij").getAll();
      queue.onsuccess = () => readCopy(cache, key, (value) => {
        try {
          const current = value as T | undefined;
          const decision = decide(current, queue.result);
          if (decision === "delete") cache.delete(key);
          else if (decision !== null) { cache.put(decision, key); result = decision; }
          else result = current;
        } catch (e) {
          tx.abort();
          fout(e);
        }
      });
    });
  },
  /**
   * #161 (D164): één wachtrijregel in één readwrite-transactie bijwerken of verwijderen, op basis van de
   * actuele regel en de actuele wachtrij. `decide` geeft "delete", een nieuwe waarde of null (niets doen).
   */
  async updateQueueEntry<T>(key: IDBValidKey, decide: (current: T | undefined, queue: T[]) => "delete" | T | null,
      // G-161-B6 S04: optioneel, in dezelfde transactie, lokale kopieën bijwerken als de beslissing dat vraagt.
      cacheEffect?: { prefix: string; id: string; when: (decision: T) => boolean; apply: (value: unknown) => unknown | null }): Promise<"deleted" | "updated" | "unchanged"> {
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
              const key = cacheEffect.prefix + cacheEffect.id;
              readCopy(cache, key, (value) => { const next = value === undefined ? null : cacheEffect.apply(value); if (next !== null) cache.put(next, key); });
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
