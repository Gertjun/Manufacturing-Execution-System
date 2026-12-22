// Read-only evidence for the original and effective recording of a field in one exact registration.
// The caller retains its existing object/product authorization. No lookup by display number or step code.
// Multiple roots/current rows are ambiguous, not a reason to guess an actor or a time.
export const measurementEvidenceColumns = `
  evidence.original_recorded_by, evidence.original_recorded_at,
  evidence.effective_recorded_by, evidence.effective_recorded_at`;

export function measurementEvidenceJoin(registration: string, field: string): string {
  // Both arguments are fixed SQL column expressions from trusted callsites, never request data.
  return `LEFT JOIN LATERAL (
    SELECT CASE WHEN origin.n=1 AND current_value.n=1 THEN origin.recorded_by END AS original_recorded_by,
           CASE WHEN origin.n=1 AND current_value.n=1 THEN origin.recorded_at END AS original_recorded_at,
           CASE WHEN origin.n=1 AND current_value.n=1 THEN current_value.recorded_by END AS effective_recorded_by,
           CASE WHEN origin.n=1 AND current_value.n=1 THEN current_value.recorded_at END AS effective_recorded_at
    FROM (
      SELECT count(*) AS n, min(o.naam) AS recorded_by, min(w.ingevoerd_op) AS recorded_at
      FROM waarde w LEFT JOIN operator o ON o.id=w.ingevoerd_door
      WHERE w.stapregistratie_id=${registration} AND w.veld_id=${field} AND w.vervangt_waarde_id IS NULL
    ) origin CROSS JOIN (
      SELECT count(*) AS n,
             min(CASE WHEN w.vervangt_waarde_id IS NULL THEN o.naam ELSE g.gebruikersnaam END) AS recorded_by,
             min(w.ingevoerd_op) AS recorded_at
      FROM waarde_actueel w LEFT JOIN operator o ON o.id=w.ingevoerd_door
      LEFT JOIN gebruiker g ON g.id=w.gecorrigeerd_door
      WHERE w.stapregistratie_id=${registration} AND w.veld_id=${field}
    ) current_value
  ) evidence ON true`;
}
