/**
 * Bevat deze inhoud een wachtwoord, token of vergelijkbaar geheim? Dezelfde namen als het invoerscherm uit de wachtrij
 * weert (invoer/src/wachtrij.ts). Zulke inhoud wordt nergens als zaak bewaard (D166).
 */
export function containsSecret(body: unknown): boolean {
  if (!body || typeof body !== "object") return false;
  return Object.entries(body).some(([key, value]) => /wachtwoord|password|passphrase|authorization|token|sessionproof/i.test(key) || containsSecret(value));
}
