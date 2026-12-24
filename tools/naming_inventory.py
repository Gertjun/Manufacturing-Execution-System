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



def supporting_inventory(catalog, mapping):
    """Preserve exact catalog identities, not guessed object-name substitutions."""
    relation_names={r["name"] for r in catalog["relations"]}
    seq={r["name"]:r["proposed"] for r in mapping.get("sequence_proposals",[])}
    if len(seq)!=len(mapping.get("sequence_proposals",[])):
        raise ValueError("Duplicate sequence proposal")
    if set(seq)-{r["name"] for r in catalog.get("sequences",[])}:
        raise ValueError("Missing sequence identity")
    if len(set(seq.values()))!=len(seq) or set(seq.values())&relation_names:
        raise ValueError("Sequence proposal collision")
    words={r["name"]:r["proposed"] for r in mapping.get("column_vocabulary",[])}
    if len(words)!=len(mapping.get("column_vocabulary",[])):
        raise ValueError("Duplicate vocabulary term")
    unresolved=set(mapping.get("column_unresolved",[]))
    legacy_names=set(words)|unresolved|{r["name"] for r in mapping["relations"]}|{r["name"] for r in mapping["routines"]}
    # Exact underscore-delimited occurrence only. False positives/negatives remain
    # candidates; never derive a new constraint or trigger name by replacement.
    patterns=[re.compile(r"(?:^|_)"+re.escape(name)+r"(?:_|$)") for name in sorted(legacy_names)]
    def hint(name):
        return "legacy_token_candidate" if any(p.search(name) for p in patterns) else "inventory_only"
    rows=[]
    def add(kind,identity,name,status,**details):
        rows.append({"kind":kind,"identity":identity,"name":name,"status":status,
                     "rename_authorized":False,**details})
    for c in catalog.get("constraints",[]):
        add("constraint",(c["relation"] or "<domain>")+"."+c["name"],c["name"],hint(c["name"]),
            relation=c["relation"],constraint_kind=c["kind"],index_reference=c.get("index_reference"),
            index_is_backing=c["kind"] in ("p","u","x") and bool(c.get("index_reference")),
            definition=c["definition"])
    for i in catalog.get("indexes",[]):
        add("index",i["name"],i["name"],hint(i["name"]),relation=i["relation"],definition=i["definition"])
    # PostgreSQL executes triggers of the same kind for the same event in
    # alphabetical name order. Record the full table order conservatively.
    groups=collections.defaultdict(list)
    for t in catalog.get("triggers",[]):
        if not t["internal"]:
            groups[t["relation"]].append(t["name"])
    for t in catalog.get("triggers",[]):
        if t["internal"]:
            continue
        add("trigger",t["relation"]+"."+t["name"],t["name"],hint(t["name"]),
            relation=t["relation"],definition=t["definition"],enabled=t["enabled"],
            table_name_order=sorted(groups[t["relation"]]).index(t["name"])+1,
            order_review_required=True)
    for s in catalog.get("sequences",[]):
        target=seq.get(s["name"])
        add("sequence",s["name"],s["name"],"proposal_only" if target else hint(s["name"]),
            proposed=target,ownership_review_required=True)
    for t in catalog.get("types",[]):
        # Composite table/view row types and their arrays are derived from relations.
        generated=bool(t.get("relation_identity") or t.get("element_identity"))
        add("type",t["name"],t["name"],"derived_type_review" if generated else hint(t["name"]),
            type_kind=t["kind"],relation_identity=t.get("relation_identity"),element_identity=t.get("element_identity"))
    identities={(r["kind"],r["identity"]) for r in rows}
    if len(identities)!=len(rows):
        raise ValueError("Duplicate supporting object identity")
    return rows


def column_review(catalog, mapping):
    vocabulary={x["name"]:x["proposed"] for x in mapping.get("column_vocabulary",[])}
    overrides={(x["relation"],x["name"]):x for x in mapping.get("column_context",[])}
    if len(vocabulary)!=len(mapping.get("column_vocabulary",[])) or len(overrides)!=len(mapping.get("column_context",[])):
        raise ValueError("Duplicate column mapping")
    columns=collections.defaultdict(set)
    for c in catalog["columns"]:
        columns[c["relation"]].add(c["name"])
    identities={(r,n) for r,ns in columns.items() for n in ns}
    if overrides.keys()-identities or vocabulary.keys()-{n for _,n in identities}:
        raise ValueError("Column proposal source absent")
    unresolved=set(mapping.get("column_unresolved",[]))
    candidates={}
    for rel,name in sorted(identities):
        override=overrides.get((rel,name))
        target=override["proposed"] if override else vocabulary.get(name)
        status=override["disposition"] if override else "proposal_only" if target else "semantic_review_required" if name in unresolved else "inventory_only"
        candidates[(rel,name)]={"proposed":target,"status":status,"basis":"exact_context" if override else "provisional_vocabulary" if target else "unresolved_context" if name in unresolved else "inventory_only",
                                "reason":override.get("reason") if override else None}
    target_counts=collections.Counter((rel,p["proposed"]) for (rel,n),p in candidates.items() if p["proposed"])
    for (rel,name),p in candidates.items():
        target=p["proposed"]
        if target and target!=name and (target in columns[rel] or target_counts[(rel,target)]>1):
            p["status"]="collision_review_required"
        if rel=="schema_versie" and target:
            p["status"]="retain_compatibility_interface"
    return candidates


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
    reviewed_columns=column_review(catalog,mapping)
    for c in catalog["columns"]:
        if c["relation"] in rels:
            rows.append({"kind":"column","identity":c["relation"]+"."+c["name"],
                         "name":c["name"],"type":c["type"],
                         "parent_proposal":rm.get(c["relation"],{}).get("proposed"),
                         **reviewed_columns[(c["relation"],c["name"])],"rename_authorized":False})
    rows.extend(supporting_inventory(catalog,mapping))
    # Preserve separate namespaces, never silently merge names/columns.
    identities={(r["kind"],r["identity"]) for r in rows}
    if len(identities)!=len(rows):
        raise ValueError("Duplicate naming inventory identity")
    return {"rows":rows,"counts":dict(collections.Counter(r["kind"] for r in rows)),
            "status_counts":dict(collections.Counter(r["status"] for r in rows)),
            "proposal_counts":dict(collections.Counter(r["kind"] for r in rows if r.get("proposal"))),
            "protected_contracts":mapping["protected_contracts"],
            "internal_triggers_excluded":sum(t["internal"] for t in catalog.get("triggers",[])),
            "column_proposal_counts":dict(collections.Counter(r["status"] for r in rows if r["kind"]=="column")),
            "limitations":"Inventory-only does not mean English or compliant. Column vocabulary is provisional; supporting object lexical hints are not rename proposals. API DTOs, tests, durable values and complete semantic mapping remain open. Collision check is conservative current-name check only.",
            "rename_authorized":False}
