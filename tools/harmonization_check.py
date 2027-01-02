#!/usr/bin/env python3
"""#29 inventory and exact assertion syntax comparison; no skip permission."""
import argparse
import ast
import collections
import json
import posixpath
import re
import subprocess
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
SQL_FILES = ("tests/test_regels.py", "tests/db_security_group.py",
             "tests/db_authorization_group.py", "tests/db_production_fixture.py",
             "tests/db_stabilization_group.py")
ASSERTIONS = {"check", "faalt"}

def git(*args):
    return subprocess.check_output(["git",*args],cwd=ROOT,text=True)

def paths_in_scope(paths):
    return {"documents":{p for p in paths if p.lower().endswith(".md")},
        "tests":{p for p in paths if p.startswith(("tests/","api/test/","invoer/e2e/","portaal/e2e/"))},
        "workflows":{p for p in paths if p.startswith(".github/workflows/")}}

def reconcile(register, paths, groups):
    findings={}
    for category,actual in paths_in_scope(paths).items():
        entries=register[category]
        expected={row["path"] for row in entries}
        if len(expected)!=len(entries):
            raise ValueError("Duplicate path in "+category)
        findings[category]={"tracked":len(actual),"registered":len(expected),
            "missing":sorted(actual-expected),"stale":sorted(expected-actual)}
    for row in register["tests"]:
        if row["group"] not in groups or not row["fixture"] or row["disposition"]!="retain":
            raise ValueError("Unreviewed test entry "+row["path"])
    return findings

def assertion_counter(texts):
    counts=collections.Counter()
    for source in texts:
        for node in ast.walk(ast.parse(source)):
            if isinstance(node,ast.Call) and isinstance(node.func,ast.Name) and node.func.id in ASSERTIONS:
                counts[ast.dump(node,include_attributes=False)]+=1
    return counts

def compare_assertions(before,after):
    a,b=assertion_counter(before),assertion_counter(after)
    return {"before":sum(a.values()),"after":sum(b.values()),
        "removed":sum((a-b).values()),"added":sum((b-a).values()),
        "removed_signatures":sorted((a-b).items()),"added_signatures":sorted((b-a).items()),
        "identical_multiset":a==b,
        "proof_boundary":"Exact Python AST call syntax multiset (check/faalt), including repeated calls. Does not prove control flow, fixture identity, execution or behavior."}

LINK=re.compile(r"\]\((?:<([^>\n]+)>|([^\s)\n]+))\)")
def local_links(path,text,tracked):
    missing=[]
    fence=None
    for line_no,line in enumerate(text.splitlines(),1):
        m=re.match(r"^\s*(\x60{3,}|~{3,})",line)
        if m:
            marker=m[1][0]
            if fence is None: fence=marker
            elif fence==marker: fence=None
            continue
        if fence: continue
        for match in LINK.finditer(line):
            target=match[1] or match[2]
            u=urlsplit(target)
            if u.scheme or u.netloc or not u.path or u.path.startswith("/"):
                continue
            resolved=posixpath.normpath(posixpath.join(posixpath.dirname(path),unquote(u.path)))
            if resolved not in tracked and not any(p.startswith(resolved.rstrip("/")+"/") for p in tracked):
                missing.append({"path":path,"line":line_no,"target":target})
    return missing

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base",required=True)
    parser.add_argument("--head",required=True)
    parser.add_argument("--output",required=True,type=Path)
    args=parser.parse_args()
    if not all(re.fullmatch(r"[a-f0-9]{40}",v) for v in (args.base,args.head)):
        raise SystemExit("Require exact commit IDs")
    if git("rev-parse","HEAD").strip()!=args.head or git("merge-base",args.base,args.head).strip()!=args.base:
        raise SystemExit("Unexpected head/base")
    reg=json.loads((ROOT/"docs/project/harmonization-register.json").read_text())
    manifest=json.loads((ROOT/"tools/test-groups.json").read_text())
    paths=set(git("ls-files","-z").split("\0"))-{""}
    findings=reconcile(reg,paths,manifest["groups"])
    before=git("show",reg["inventory_base"]+":tests/test_regels.py")
    baseline=git("show",reg["sql_evidence"]["baseline"]["head"]+":tests/test_regels.py")
    if before!=baseline:
        raise SystemExit("Historical baseline source differs")
    comparison=compare_assertions([before],[(ROOT/p).read_text() for p in SQL_FILES])
    links=[x for p in sorted(paths_in_scope(paths)["documents"]) for x in local_links(p,(ROOT/p).read_text(),paths)]
    report={"head":args.head,"base":args.base,"tree":git("rev-parse","HEAD^{tree}").strip(),
        "inventory":findings,"sql_assertion_syntax":comparison,"local_file_link_candidates":links,
        "historical_sql_evidence":reg["sql_evidence"],
        "reuse_authorized":False,"removal_authorized":False}
    args.output.mkdir(parents=True,exist_ok=True)
    (args.output/"harmonization-review.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")
    print(json.dumps({**report,"sql_assertion_syntax":{k:v for k,v in comparison.items() if not k.endswith("signatures")}},indent=2,ensure_ascii=False))
    if any(v["missing"] or v["stale"] for v in findings.values()) or not comparison["identical_multiset"]:
        raise SystemExit("Inventory or assertion syntax mismatch; review required")

if __name__=="__main__":
    main()
