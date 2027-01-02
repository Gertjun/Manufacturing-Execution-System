"""Reconcile reviewed historical fixture evidence with an exact catalog snapshot."""
from collections import Counter


def reconcile(register, fixture_hash, schema_version, row_counts):
    """Report evidence applicability; never authorize skipping a regression."""
    entries = register["entries"]
    names = [entry["table"] for entry in entries]
    if len(names) != len(set(names)):
        raise ValueError("Duplicate fixture evidence entry")
    for entry in entries:
        if entry["evidence"] not in register["evidence"] or not entry["assertion"] or not entry["scope"] or not entry["limitation"]:
            raise ValueError("Incomplete fixture evidence: " + entry["table"])
        if entry["log_matches"] < 1:
            raise ValueError("Missing historical assertion: " + entry["table"])
    empty = {name for name, count in row_counts.items() if count == 0}
    matching = (register["fixture_sha256"] == fixture_hash
                and register["schema_version"] == schema_version)
    missing = sorted(empty - set(names))
    unexpected = sorted(set(names) - empty)
    status = "historical_scoped" if matching and not missing and not unexpected else "stale_or_incomplete"
    return {"status": status, "empty_tables": len(empty), "reviewed_entries": len(entries),
            "missing": missing, "unexpected": unexpected,
            "historical_evidence_by_kind": dict(Counter(e["evidence"] for e in entries)),
            "applicable_entries": len(entries) if status == "historical_scoped" else 0,
            "regression_exemption": False}
