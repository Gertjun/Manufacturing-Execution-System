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
 * G-161-B7 T02: alle persoonlijke kopieën van één registratie, ongeacht de schrijfwijze van het ID in de sleutel
 * (prefix = "registratie:v2:<identiteit>:", id in kleine letters). Geeft de sleutels en hun waarden.
 */
function registrationVariants(cache: IDBObjectStore, prefix: string, id: string, done: (found: { key: string; value: unknown }[]) => void) {
  const keys = cache.getAllKeys(IDBKeyRange.bound(prefix, prefix + "\uffff"));
  keys.onsuccess = () => {
    const matching = (keys.result as IDBValidKey[]).filter((k): k is string => typeof k === "string" && k.slice(prefix.length).toLowerCase() === id);
    if (!matching.length) return done([]);
    const found: { key: string; value: unknown }[] = [];
    let left = matching.length;
    for (const key of matching) {
      const read = cache.get(key);
      read.onsuccess = () => { if (read.result !== undefined) found.push({ key, value: read.result }); if (--left === 0) done(found); };
    }
  };
}
/** Inhoud van een kopie zonder de technische velden, om varianten te vergelijken. */
function copyContent(value: unknown): string {
  const { cacheRevision: _r, staleAfterRejection: _s, id, ...rest } = value as Record<string, unknown>;
  return JSON.stringify({ ...rest, id: typeof id === "string" ? id.toLowerCase() : id });
}
/**
 * Eén samengevoegde kopie: de canonieke sleutel eerst; een markering op welke variant ook telt mee. Wijken varianten
 * inhoudelijk af, dan krijgt de kopie `divergentVariants` (G-161-B8 U02): die is niet te gebruiken voor optimistische
 * invoer of als offline weergave, en de varianten worden niet weggegooid zolang er eigen invoer openstaat.
 */
function mergeVariants(found: { key: string; value: unknown }[], canonical: string): unknown {
  if (!found.length) return undefined;
  const main = (found.find((f) => f.key === canonical) ?? found[0]).value as Record<string, unknown>;
  const stale = found.some((f) => (f.value as { staleAfterRejection?: boolean }).staleAfterRejection);
  const divergent = new Set(found.map((f) => copyContent(f.value))).size > 1;
  return stale || divergent ? { ...main, ...(stale ? { staleAfterRejection: true } : {}), ...(divergent ? { divergentVariants: true } : {}) } : main;
}
/** Staat er in de wachtrij nog niet-gearchiveerde invoer voor deze registratie? (ID in kleine letters) */
function hasOpenQueueEntries(queue: unknown[], id: string): boolean {
  return queue.some((a) => {
    const r = a as { registratieId?: string; pad?: string; caseStatus?: string; caseId?: string; status?: string };
    const archived = r.status !== "wacht" && !!r.caseId && (r.caseStatus === "handled" || r.caseStatus === "rejected");
    const reg = r.registratieId?.toLowerCase() ?? /^\/registraties\/([0-9a-f-]{36})\//i.exec(r.pad ?? "")?.[1]?.toLowerCase();
    return !archived && reg === id;
  });
}

export const opslag = {
  /** G-161-B7 T01: kopie (alle varianten) en wachtrij in één leestransactie, dus één samenhangende momentopname. */
  async registrationSnapshot(prefix: string, id: string): Promise<{ copy: unknown; queue: unknown[] }> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(["wachtrij", "cache"], "readonly");
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij").getAll();
      queue.onsuccess = () => registrationVariants(tx.objectStore("cache"), prefix, id, (found) =>
        ok({ copy: mergeVariants(found, prefix + id), queue: queue.result }));
    });
  },
  /**
   * Een kopie bewaren onder de canonieke sleutel en oudere varianten in dezelfde transactie opruimen (G-161-B7 T02).
   * `next` krijgt de samengevoegde huidige kopie en geeft de te bewaren waarde.
   */
  async putRegistrationCopy(prefix: string, id: string, next: (current: unknown) => unknown): Promise<unknown> {
    const db = await open();
    return new Promise((ok, fout) => {
      const tx = db.transaction(["cache", "wachtrij"], "readwrite");
      const cache = tx.objectStore("cache");
      let stored: unknown;
      tx.oncomplete = () => ok(stored);
      tx.onabort = () => fout(tx.error ?? new Error("Opslagtransactie afgebroken"));
      const queue = tx.objectStore("wachtrij").getAll();
      queue.onsuccess = () => registrationVariants(cache, prefix, id, (found) => {
        const merged = mergeVariants(found, prefix + id) as { divergentVariants?: boolean } | undefined;
        stored = next(merged);
        delete (stored as { divergentVariants?: boolean }).divergentVariants;
        cache.put(stored, prefix + id);
        // Oudere varianten alleen weg als ze niet afwijken, of als er geen eigen invoer meer openstaat (G-161-B8 U02).
        if (!merged?.divergentVariants || !hasOpenQueueEntries(queue.result, id))
          for (const f of found) if (f.key !== prefix + id) cache.delete(f.key);
      });
    });
  },
  /**
   * Acties toevoegen en de lokale registratiekopie bijwerken in één transactie. `controleer` krijgt de actuele
   * wachtrij en de actuele kopie (eerst de genormaliseerde sleutel, anders een oudere schrijfwijze), zodat
   * markering, eigenaar en versie in dezelfde transactie worden getoetst (G-161-B6 S03).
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
      let variantKeys: string[] = [];
      const existing = queue.getAll();
      existing.onsuccess = () => {
        const finish = (currentCopy: unknown) => {
          try {
            // controleer() geeft de te bewaren kopie terug (de wijziging op de actuele kopie), anders de meegegeven waarde.
            const value = controleer(existing.result, currentCopy);
            for (const actie of acties) queue.add(actie);
            if (registratie) {
              cache.put(value ?? registratie.waarde, registratie.prefix + registratie.id);
              for (const key of variantKeys) if (key !== registratie.prefix + registratie.id) cache.delete(key);
            }
          } catch (e) {
            tx.abort();
            fout(e);
          }
        };
        if (!registratie) return finish(undefined);
        registrationVariants(cache, registratie.prefix, registratie.id, (found) => {
          variantKeys = found.map((f) => f.key);
          finish(mergeVariants(found, registratie.prefix + registratie.id));
        });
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
              // Alle varianten van de kopie (G-161-B7 T02).
              registrationVariants(cache, cacheEffect.prefix, cacheEffect.id, (found) => {
                for (const f of found) { const next = cacheEffect.apply(f.value); if (next !== null) cache.put(next, f.key); }
              });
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
