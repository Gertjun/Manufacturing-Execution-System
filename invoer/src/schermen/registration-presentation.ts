// Display only: never recalculate or change a stored assessment or a unit identity.
import type { Registratie } from "../types";

export function displayUnit(unit: string | null | undefined): string {
  return unit === "l" ? "L" : unit ?? "";
}

export function completionSummary(reg: Registratie, waitsForQuality: boolean) {
  const subject = reg.batchnummer ? `batch ${reg.batchnummer}`
    : reg.lotnummer ? `lot ${reg.lotnummer}` : "deze registratie";
  const deviations = (reg.velden ?? []).filter(v => v.waarde && v.waarde.markering !== "ok")
    .map(v => ({ code: v.code, name: v.naam, marking: v.waarde!.markering, pending: !!v.waarde!.wacht }));
  const outcome = waitsForQuality
    ? `Na afronding wacht ${subject} op de metingen en de vrijgave van Kwaliteit.`
    : `Na afronding bepaalt de server of vervolgwerk voor ${subject} is toegestaan.`;
  return { title: `${reg.stapnaam} afronden voor ${subject}?`, deviations, outcome };
}
