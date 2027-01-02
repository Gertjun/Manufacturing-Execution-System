#!/usr/bin/env python3
"""Compare live OpenAPI generation, route evidence and durable client contracts."""
import argparse
import collections
import hashlib
import json
import re
import subprocess
from pathlib import Path

if __package__:
    from .naming_inventory import review_dynamic, inventory
else:
    from naming_inventory import review_dynamic, inventory

ROOT = Path(__file__).resolve().parents[1]
METHODS = {"get","post","put","patch","delete","head","options","trace"}
PREFIX = re.compile(r'import\s+(\w+)\s+from\s+["\']\./routes/([^"\']+)\.js["\']')
REGISTER = re.compile(r'app\.register\(\s*(\w+)\s*,\s*\{\s*prefix:\s*["\']([^"\']+)["\']')
ROUTE = re.compile(r'\bapp\.(get|post|put|patch|delete|head|options)\s*\(\s*["\']([^"\']+)["\']\s*,')
CALL = re.compile(r'\b(?:fabriek\s*\.\s*)?([A-Za-z_][A-Za-z_0-9]*)\s*\(')
DYNAMIC = re.compile(r'\b(?:EXECUTE\s+format|quote_ident|quote_literal|to_regclass|to_regprocedure|escapeIdentifier|escapeLiteral|sqlBestand)\s*\(?|(?:\.query|\.execute)\s*(?:<[^>\n]*>)?\s*\(\s*(?:[A-Za-z_][\w.]*\s*[,)]|[^\n]*\$\{)',re.I)
STORAGE = re.compile(r'\b(?:indexedDB|localStorage|sessionStorage|createObjectStore|caches\.(?:open|delete|keys|match)|opslag\.(?:alle|haal|zet|weg|voegActiesToe|updateQueueEntry)|navigator\.storage)\b')
HEADER = re.compile(r'x-batchgui-[a-z-]+',re.I)


def canonical(value):
    return json.dumps(value,ensure_ascii=False,sort_keys=True,separators=(",",":"))


def digest(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def normalize_path(path):
    path = re.sub(r':([A-Za-z_][A-Za-z_0-9]*)',r'{\1}',path)
    return path.rstrip("/") or "/"


def operations(spec):
    result = {}
    for path, obj in spec["paths"].items():
        for method, operation in obj.items():
            if method not in METHODS:
                continue
            key = method.upper()+" "+normalize_path(path)
            if key in result:
                raise ValueError("Duplicate normalized OpenAPI operation: "+key)
            result[key] = {"path":path,"method":method.upper(),"operation":operation,
                           "path_parameters":obj.get("parameters",[])}
    return result


def compare_specs(committed, generated):
    old,new = operations(committed),operations(generated)
    changes = []
    for key in sorted(old.keys() & new.keys()):
        if old[key] != new[key]:
            fields = sorted(k for k in old[key]["operation"].keys() | new[key]["operation"].keys()
                            if old[key]["operation"].get(k)!=new[key]["operation"].get(k))
            old_body=old[key]["operation"].get("requestBody",{}).get("content",{}).get("application/json",{}).get("schema",{})
            new_body=new[key]["operation"].get("requestBody",{}).get("content",{}).get("application/json",{}).get("schema",{})
            changes.append({"operation":key,"changed_fields":fields,
                            "path_or_path_parameter_changed":old[key]["path"]!=new[key]["path"] or old[key]["path_parameters"]!=new[key]["path_parameters"],
                            "request_properties_added":sorted(new_body.get("properties",{}).keys()-old_body.get("properties",{}).keys()),
                            "request_properties_removed":sorted(old_body.get("properties",{}).keys()-new_body.get("properties",{}).keys())})
    return {"committed_operations":len(old),"generated_operations":len(new),
            "added":sorted(new.keys()-old.keys()),"removed":sorted(old.keys()-new.keys()),"changed":changes,
            "other_document_fields_changed":sorted(k for k in committed.keys() | generated.keys()
                if k!="paths" and committed.get(k)!=generated.get(k)),
            "committed_sha256":digest(committed),"generated_sha256":digest(generated),
            "identical":committed==generated}



def reviewed_resource_dispatch(text, routine_names):
    """Recognize only the reviewed finite server-side dispatch, never client input.

    Any changed array, route construction or SQL template needs renewed review.
    """
    definitions = [
        ('for (const [path, fn] of [["classes","class"],["assets","asset"]] as const) {',
         'app.post("/"+path,', 'SELECT resource_"+fn+"_create($1,$2) AS id',
         "POST", "", "create", [("classes","class"),("assets","asset")]),
        ('for (const [path, fn] of [["hierarchy","hierarchy"],["equipment","equipment"],["classes","class"],["assets","asset"]] as const) {',
         'app.patch("/"+path+"/:id",', 'SELECT resource_"+fn+"_rename($1,$2,$3) AS change_no',
         "PATCH", "/{id}", "rename", [("hierarchy","hierarchy"),("equipment","equipment"),("classes","class"),("assets","asset")])
    ]
    rows=[]
    for header,route,query,method,suffix,action,pairs in definitions:
        if text.count(header)!=1:
            continue
        start=text.index(header)
        end_match=re.search(r'\n  }\s*\n',text[start:])
        if not end_match:
            continue
        end=start+end_match.end()
        region=text[start:end]
        if region.count(route)!=1 or region.count(query)!=1:
            continue
        for path,fn in pairs:
            name="resource_"+fn+"_"+action
            if name not in routine_names:
                continue
            rows.append({"operation":method+" /resources/"+path+suffix,
                         "path":"api/src/routes/resources.ts",
                         "start_line":text.count("\n",0,start)+1,
                         "end_line":text.count("\n",0,end)+1,
                         "routine_name_candidates":[name],
                         "binding":"reviewed_static_dispatch"})
    return rows


def source_routes(sources, routine_names):
    app=sources["api/src/app.ts"]
    imported=dict(PREFIX.findall(app))
    registered=REGISTER.findall(app)
    locations=collections.defaultdict(list)
    for symbol,prefix in registered:
        if symbol not in imported:
            continue
        locations["api/src/routes/"+imported[symbol]+".ts"].append(prefix)
    locations["api/src/app.ts"].append("")
    rows=[]
    for path,prefixes in sorted(locations.items()):
        text=sources[path]
        matches=list(ROUTE.finditer(text))
        for i,m in enumerate(matches):
            end=matches[i+1].start() if i+1<len(matches) else len(text)
            region=text[m.start():end]
            candidates=sorted(set(CALL.findall(region)) & routine_names)
            for prefix in prefixes:
                rows.append({"operation":m[1].upper()+" "+normalize_path(prefix+m[2]),
                             "path":path,"start_line":text.count("\n",0,m.start())+1,
                             "end_line":text.count("\n",0,end)+1,
                             "routine_name_candidates":candidates,
                             "binding":"source_region_only"})
    if "api/src/routes/resources.ts" in locations and locations["api/src/routes/resources.ts"] == ["/resources"]:
        rows.extend(reviewed_resource_dispatch(sources["api/src/routes/resources.ts"],routine_names))
    return rows, sorted(locations)


def load_sources(root):
    paths=subprocess.check_output(["git","ls-files","-z"],cwd=root).decode().split("\0")
    result={}
    for path in filter(None,paths):
        if not path.startswith(("api/src/","invoer/","portaal/","gedeeld/","tools/","db/","tests/")):
            continue
        if path in ("db/schema.sql","tools/pakket/testdata.sql") or path.startswith(("db/migraties/","db/baseline/")):
            continue
        if Path(path).suffix not in (".ts",".js",".mjs",".sql",".sh",".py",".bat"):
            continue
        if path.startswith(("tools/database_","tools/routine_dependencies","tools/fixture_evidence","tools/contract_inventory","tools/naming_inventory","tools/source_naming_inventory","tests/test_database_catalog","tests/test_contract_inventory","tests/test_source_naming_inventory")):
            continue
        result[path]=(root/path).read_text(encoding="utf-8")
    return result


def scan(sources):
    storage,headers,dynamic=[],[],[]
    for path,text in sorted(sources.items()):
        for no,line in enumerate(text.splitlines(),1):
            if STORAGE.search(line):
                storage.append({"path":path,"line":no})
            for name in sorted(set(HEADER.findall(line.lower()))):
                headers.append({"path":path,"line":no,"header":name})
            if DYNAMIC.search(line):
                dynamic.append({"path":path,"line":no})
    return {"storage_candidates":storage,"header_candidates":headers,"dynamic_sql_candidates":dynamic}


def validate_registry(registry,sources,generated):
    ops=operations(generated)
    findings=[]
    seen=set()
    for entry in registry["contracts"]:
        if entry["id"] in seen:
            raise ValueError("Duplicate contract ID")
        seen.add(entry["id"])
        missing=[]
        for anchor in entry["anchors"]:
            text=sources.get(anchor["path"],"")
            if anchor["literal"] not in text:
                missing.append({"path":anchor["path"],"literal":anchor["literal"]})
        for operation in entry.get("operations",[]):
            if operation not in ops:
                missing.append({"operation":operation})
        findings.append({"id":entry["id"],"scope":entry["scope"],
                         "status":"anchor_matched" if not missing else "review_required","missing":missing})
    return findings


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog",required=True,type=Path)
    parser.add_argument("--openapi",required=True,type=Path)
    parser.add_argument("--output",required=True,type=Path)
    args=parser.parse_args()
    catalog=json.loads(args.catalog.read_text())["catalog"]
    committed=json.loads((ROOT/"api/openapi.json").read_text())
    generated=json.loads(args.openapi.read_text())
    sources=load_sources(ROOT)
    registry=json.loads((ROOT/"docs/project/durable-contracts.json").read_text())
    ops=operations(generated)
    routes,modules=source_routes(sources,{r["name"] for r in catalog["routines"]})
    route_index=collections.defaultdict(list)
    for row in routes:
        route_index[row["operation"]].append(row)
    mapped=[]
    for key,op in sorted(ops.items()):
        matches=route_index.get(key,[])
        mapped.append({"operation":key,"source_candidates":matches,"operation_sha256":digest(op),
                       "mapping_status":("reviewed_static_dispatch" if matches[0]["binding"]=="reviewed_static_dispatch"
                                         else "single_source_candidate") if len(matches)==1 else "unresolved"})
    findings=validate_registry(registry,sources,generated)
    scans=scan(sources)
    dynamic=review_dynamic(json.loads((ROOT/"docs/project/dynamic-sql-review.json").read_text()), scans["dynamic_sql_candidates"], ROOT, sources)
    naming=inventory(catalog,json.loads((args.output/"routine-dependencies.json").read_text()),json.loads((args.output/"source-dependencies.json").read_text()),json.loads((ROOT/"docs/project/naming-proposals.json").read_text()),json.loads(args.catalog.read_text())["metadata"]["schema_version"])
    (args.output/"dynamic-sql-review.json").write_text(json.dumps(dynamic,indent=2,ensure_ascii=False)+"\n")
    (args.output/"naming-inventory.json").write_text(json.dumps(naming,indent=2,ensure_ascii=False)+"\n")
    report={"openapi_comparison":compare_specs(committed,generated),
            "operations":mapped,"registered_source_modules":modules,
            "source_routes_without_generated_operation":[r for r in routes if r["operation"] not in ops],
            "registry":findings,**scans,
            "proof_boundary":"Generated OpenAPI is actual app registration/schema output, not proof of authorization or all response fields. Source regions and dynamic/storage token hits are candidates. Six finite resource-dispatch targets are source-reviewed, not runtime executed. No client upgrade or runtime SQL execution.",
            "removal_authorized":False}
    args.output.mkdir(parents=True,exist_ok=True)
    (args.output/"contract-inventory.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")
    (args.output/"openapi-generated.json").write_text(json.dumps(generated,indent=2,ensure_ascii=False)+"\n")
    summary={"dynamic_review":{k:v for k,v in dynamic.items() if k!="rows"},
             "naming_inventory":{k:v for k,v in naming.items() if k!="rows"},
             "openapi_comparison":report["openapi_comparison"],
             "mapping_counts":dict(collections.Counter(m["mapping_status"] for m in mapped)),
             "registered_source_modules":len(modules),
             "source_routes_without_generated_operation":len(report["source_routes_without_generated_operation"]),
             "registry_counts":dict(collections.Counter(f["status"] for f in findings)),
             "storage_candidates":len(scans["storage_candidates"]),"header_candidates":len(scans["header_candidates"]),
             "dynamic_sql_candidates":len(scans["dynamic_sql_candidates"])}
    (args.output/"contract-summary.json").write_text(json.dumps(summary,indent=2,ensure_ascii=False)+"\n")
    print(json.dumps(summary,indent=2,ensure_ascii=False))
    if dynamic["review_required"] or dynamic["missing_reviewed_candidates"]:
        raise SystemExit("Dynamic SQL candidate review stale or incomplete")
    if any(f["missing"] for f in findings):
        raise SystemExit("Durable contract anchors changed; review required")


if __name__=="__main__":
    main()
