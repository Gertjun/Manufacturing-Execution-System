// #181 (D176): een lopende herbewerking van een batch of lot in gewone woorden; dezelfde tekst in het portaal en het invoerscherm.
export interface Rework { processtap_code: string; processtap_name: string; reason: string; ordered_at: string; status: "open" | "running" | "quality" }
const STATUS: Record<Rework["status"], string> = { open: "nog te starten", running: "bezig; daarna volgen alle verdere stappen, ook die al eens zijn gedaan", quality: "wacht op de keuring van Kwaliteit" };
export const reworkText = (r: Rework): string => `Herbewerking vanaf ${/^Processtap /.test(r.processtap_name) ? r.processtap_name : `${r.processtap_code} ${r.processtap_name}`}: ${STATUS[r.status] ?? r.status}. Reden: ${r.reason}`;
