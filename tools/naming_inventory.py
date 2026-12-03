"""D137 evidence only: hash-bound dynamic candidate review and naming inventory."""
import collections
import hashlib
import json
import re
from pathlib import Path


def review_dynamic(registry, candidates, root, sources):
    approved = {}
    seen = set()
    for entry in registry["files"]:
        path = entry["path"]
        if path in seen or entry["kind"] not in registry["categories"]:
            raise ValueError("Invalid reviewed source: "+path)
        seen.add(path)
        matches = path in sources and hashlib.sha256((root/path).read_bytes()).hexdigest()==entry["sha256"]
        for line in entry["lines"]:
            key=(path,line)
            if key in approved:
                raise ValueError("Duplicate dynamic candidate")
            approved[key]=(entry["kind"],matches)
    actual={(x["path"],x["line"]) for x in candidates}
    if len(actual)!=len(candidates):
        raise ValueError("Duplicate actual dynamic candidate")
    rows=[]
    for path,line in sorted(actual):
        kind,match=approved.get((path,line),("unreviewed",False))
        if not match:
            kind="unreviewed"
        # Separate existence probes, role quoting and actual ACL statements.
        if kind=="acl":
            text=sources[path].splitlines()[line-1]
            kind=("acl_catalog_probe" if re.search(r"to_reg(?:class|procedure)",text,re.I)
                  else "acl_role_quoting" if not re.search(r"EXECUTE",text,re.I)
                  else "acl_statement")
        if kind=="api_mixed":
            kind=("api_column_allowlist" if (path.endswith("beheer.ts") and line in (100,284))
                  or (path.endswith("planning.ts") and line==458)
                  else "api_finite_choice" if path.endswith("planning.ts") and line==772
                  else "static_fragment")
        rows.append({"path":path,"line":line,"category":kind,
                     "status":"classified_source_candidate" if match else "review_required",
                     "runtime_target_proven":False})
    missing=sorted(approved.keys()-actual)
    return {"rows":rows,"missing_reviewed_candidates":[{"path":p,"line":n} for p,n in missing],
            "counts":dict(collections.Counter(r["category"] for r in rows)),
            "review_required":sum(r["status"]=="review_required" for r in rows),
            "removal_authorized":False}


def inventory(catalog, dependencies, source, mapping, schema_version):
    if mapping["schema_version"]!=schema_version or mapping["approval"]!="not_approved":
        raise ValueError("Naming registry outside reviewed scope")
    rels={r["name"]:r for r in catalog["relations"] if r["kind"] in ("r","p","v","m","f")}
    funcs=collections.defaultdict(list)
    for r in catalog["routines"]:
        funcs[r["name"]].append(r)
    rm={r["name"]:r for r in mapping["relations"]}
    fm={r["name"]:r for r in mapping["routines"]}
    if len(rm)!=len(mapping["relations"]) or len(fm)!=len(mapping["routines"]):
        raise ValueError("Duplicate mapping")
    missing=sorted((rm.keys()-rels.keys())|(fm.keys()-funcs.keys()))
    if missing:
        raise ValueError("Mapping source absent: "+", ".join(missing))
    nodes={r["identity"]:r for r in dependencies["routines"]}
    if set(nodes)!={r["identity"] for rs in funcs.values() for r in rs}:
        raise ValueError("Routine identity mismatch")
    relation_namespace={r["name"] for r in catalog["relations"]}
    proposals=set()
    rows=[]
    for name,r in sorted(rels.items()):
        proposal=rm.get(name)
        if proposal and proposal["proposed"]:
            target=proposal["proposed"]
            if target in relation_namespace or target in proposals:
                raise ValueError("Relation name collision: "+target)
            proposals.add(target)
        rows.append({"kind":"table" if r["kind"] in ("r","p","f") else "view",
                     "identity":name,"name":name,"proposal":proposal,
                     "lexical_reference_files":len(source["identifier_hits"].get(name,[])),
                     "status":proposal["disposition"] if proposal else "inventory_only",
                     "rename_authorized":False})
    proposed_funcs=set()
    for name,rs in sorted(funcs.items()):
        proposal=fm.get(name)
        if proposal and len(rs)!=1:
            raise ValueError("Overload mapping requires exact signature: "+name)
        if proposal and proposal["proposed"]:
            target=proposal["proposed"]
            if target in funcs or target in proposed_funcs:
                raise ValueError("Routine name collision: "+target)
            proposed_funcs.add(target)
        for r in rs:
            rows.append({"kind":"routine","identity":r["identity"],"name":name,
                         "proposal":proposal,"classification":nodes[r["identity"]]["classification"],
                         "status":proposal["disposition"] if proposal else "inventory_only",
                         "rename_authorized":False})
    for c in catalog["columns"]:
        if c["relation"] in rels:
            rows.append({"kind":"column","identity":c["relation"]+"."+c["name"],
                         "name":c["name"],"type":c["type"],
                         "parent_proposal":rm.get(c["relation"],{}).get("proposed"),
                         "status":"inventory_only","rename_authorized":False})
    # Preserve separate namespaces, never silently merge names/columns.
    identities={(r["kind"],r["identity"]) for r in rows}
    if len(identities)!=len(rows):
        raise ValueError("Duplicate naming inventory identity")
    return {"rows":rows,"counts":dict(collections.Counter(r["kind"] for r in rows)),
            "status_counts":dict(collections.Counter(r["status"] for r in rows)),
            "proposal_counts":dict(collections.Counter(r["kind"] for r in rows if r.get("proposal"))),
            "protected_contracts":mapping["protected_contracts"],
            "limitations":"Inventory-only does not mean English or compliant. Column semantics, constraint/index/trigger names, API DTOs, tests and durable values need separate mapping. Collision check is conservative current-name check only.",
            "rename_authorized":False}
