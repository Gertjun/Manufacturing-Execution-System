import type { FastifyError, FastifyReply, FastifyRequest } from "fastify";

/** Fout die de API zelf opgooit, met HTTP-status. */
export class ApiFout extends Error {
  constructor(public status: number, bericht: string) {
    super(bericht);
  }
}

/** Leesbare meldingen voor dubbele waarden. */
const UNIEK: Record<string, string> = {
  batch_batchnummer_key: "Dit batchnummer bestaat al",
  lot_lotnummer_key: "Dit lotnummer bestaat al",
  veld_code_key: "Deze veldcode bestaat al",
  waarde_een_origineel: "Dit veld is al ingevuld; een ploegleider kan corrigeren",
  rooster_ploeg_code_key: "Deze ploeg bestaat al",
  waarde_vervangt_waarde_id_key: "Deze waarde is net door iemand anders gecorrigeerd; bekijk de stap opnieuw",
  grondstof_gebruik_vervangt_id_key: "Deze regel is net door iemand anders gecorrigeerd; bekijk de stap opnieuw",
  gebruiker_gebruikersnaam_key: "Deze gebruikersnaam bestaat al",
  gebruiker_naam_klein: "Deze gebruikersnaam bestaat al (hoofdletters tellen niet mee)",
  operator_naam_key: "Deze naam bestaat al in de namenlijst; kies hem bij \"Bestaande naam\" of gebruik een andere",
  operator_gebruiker_id_key: "Dit account heeft al een naam",
};

interface PgFout {
  code?: string;
  message: string;
  constraint?: string;
}

/**
 * Vertaalt fouten naar een vaste vorm: { fout: "..." }.
 * Regels uit de database (RAISE EXCEPTION) komen als 422 met hun eigen tekst terug,
 * zodat de invoerapplicatie die direct aan de operator kan tonen.
 */
export function foutAfhandeling(err: FastifyError | ApiFout | PgFout, req: FastifyRequest, reply: FastifyReply) {
  if (err instanceof ApiFout) {
    return reply.status(err.status).send({ fout: err.message });
  }
  const pgCode = (err as PgFout).code;
  switch (pgCode) {
    case "42501": // Onvoldoende databasebevoegdheid, geen interne details aan client
      req.log.warn({ pgCode }, "Databasebevoegdheid geweigerd");
      return reply.status(403).send({ fout: "Geen geldige bevoegdheid voor deze handeling" });
    case "P0001": // RAISE EXCEPTION uit een databaseregel
      return reply.status(422).send({ fout: err.message });
    case "23514": { // CHECK; een databaseregel zonder constraint heeft een eigen Nederlandse uitleg
      const c = (err as PgFout).constraint;
      if (!c) return reply.status(422).send({ fout: err.message });
      return reply.status(422).send({ fout: CONTROLE[c] ?? invalidInput(c) });
    }
    case "23505": { // UNIQUE
      const c = (err as PgFout).constraint ?? "";
      return reply.status(409).send({ fout: UNIEK[c] ?? `Bestaat al (${c || "uniek"})` });
    }
    case "23P01": // Overlappende historische toewijzing
      return reply.status(409).send({ fout: "Deze asset heeft al een overlappende toewijzing" });
    case "22023": // Ongeldige parameter uit een databaseregel; de tekst is voor de gebruiker geschreven
      return reply.status(422).send({ fout: err.message });
    case "22004": // Verplichte waarde ontbreekt
      return reply.status(422).send({ fout: "Verplichte waarde ontbreekt" });
    case "55000": // Handeling niet toegestaan in huidige objectstatus
      return reply.status(409).send({ fout: err.message || "Handeling niet toegestaan in de huidige status" });
    case "0A000": // Nog niet ondersteund in deze fase (bijvoorbeeld lotvorming via planning)
    case "54000": // Nummerreeks op
      return reply.status(409).send({ fout: err.message });
    case "40001": // Verouderde revisie of serialisatieconflict
      return reply.status(409).send({ fout: "Gegevens zijn ondertussen gewijzigd; laad opnieuw" });
    case "23503": // FOREIGN KEY; een databaseregel zonder constraint heeft een eigen Nederlandse uitleg
      if (!(err as PgFout).constraint) return reply.status(422).send({ fout: err.message });
      return reply.status(422).send({ fout: "Verwijst naar iets dat niet bestaat" });
    case "22P02":
      return reply.status(400).send({ fout: "Ongeldige waarde" });
  }
  const fe = err as FastifyError;
  if (fe.validation) {
    return reply.status(400).send({ fout: fe.message });
  }
  if (fe.statusCode && fe.statusCode < 500) {
    return reply.status(fe.statusCode).send({ fout: fe.message });
  }
  req.log.error(err);
  return reply.status(500).send({ fout: "Interne fout" });
}

export const niet = (wat: string) => new ApiFout(404, `${wat} niet gevonden`);

/** Leesbare controles die de database doet (CHECK), voor meldingen per regel. */
/** Bevinding 131: gewone uitleg voorop; de code staat er alleen bij om het te kunnen nazoeken. */
const invalidInput = (constraint: string) => `Een van de waarden mag hier niet. Controleer wat je hebt ingevuld. (Ongeldige invoer, code ${constraint})`;

const CONTROLE: Record<string, string> = {
  recipe_lot_material_scale_check: "Deze grondslag klopt niet. Bij gemeten massa zijn de massa, de eenheid en een referentiemassa groter dan nul nodig",
  recipe_lot_limit_scale_check: "Deze grondslag klopt niet. Bij gemeten massa zijn de massa, de eenheid en een referentiemassa groter dan nul nodig",
  veld_check: "De ondergrens is hoger dan de bovengrens",
  veld_check1: "Alleen een procesparameter heeft een tolerantie",
  veld_tolerantie_check: "De tolerantie kan niet negatief zijn",
  veld_decimalen_check: "Decimalen moet een getal van 0 tot en met 6 zijn",
  veld_product_check: "De ondergrens is hoger dan de bovengrens",
  veld_product_tolerantie_check: "De tolerantie kan niet negatief zijn",
};

/** Een fout als korte Nederlandse tekst (voor meldingen per regel, bijvoorbeeld bij een import). */
export function leesbaar(e: unknown): string {
  if (e instanceof ApiFout) return e.message;
  const f = e as PgFout;
  if (f.code === "P0001") return f.message;
  if (f.code === "23514") return CONTROLE[f.constraint ?? ""] ?? invalidInput(f.constraint ?? "controle");
  if (f.code === "23505") return UNIEK[f.constraint ?? ""] ?? "Bestaat al";
  if (f.code === "22P02" || f.code === "22003") return "Ongeldige waarde";
  return (e as Error).message ?? "Onbekende fout";
}
