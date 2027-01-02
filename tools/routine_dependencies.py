"""Conservative signature-level database dependency evidence; never a removal proof."""
import bisect
import collections
import re

IDENT = r'(?:"(?:[^"]|"")*"|[A-Za-z_][A-Za-z_0-9$]*)'
CALL = re.compile(r'(?<![\w$])(?:(?P<schema>'+IDENT+r')\s*\.\s*)?(?P<name>'+IDENT+r')\s*\(')
TOKEN = re.compile(r'[A-Za-z_][A-Za-z_0-9$]*')
DYNAMIC = re.compile(r'\bEXECUTE\b', re.I)
AUDIT_PATHS = {
    "tools/database_catalog.py", "tools/database_integrity.py", "tools/fixture_evidence.py",
    "tools/routine_dependencies.py", "tests/test_database_catalog.py",
}


def identifier(value):
    if value is None:
        return None
    return value[1:-1].replace('""','"') if value.startswith('"') else value.lower()


def sql_mask(body):
    """Mask SQL comments and literals, preserving locations; keep literal candidates separate.

    Not a PostgreSQL parser. Nested block comments and dollar quoting are handled;
    ambiguous string escape settings remain a limitation, not resolved call evidence.
    """
    masked = list(body)
    literals = []
    pos = 0
    while pos < len(body):
        start = pos
        literal = False
        if body.startswith("--", pos):
            end = body.find("\n", pos)
            pos = len(body) if end < 0 else end
        elif body.startswith("/*", pos):
            depth = 1
            pos += 2
            while pos < len(body) and depth:
                if body.startswith("/*",pos):
                    depth += 1
                    pos += 2
                elif body.startswith("*/",pos):
                    depth -= 1
                    pos += 2
                else:
                    pos += 1
        elif body[pos] == '"':
            pos += 1
            while pos < len(body):
                if body.startswith('""',pos):
                    pos += 2
                elif body[pos] == '"':
                    pos += 1
                    break
                else:
                    pos += 1
            continue
        elif body[pos] == "'":
            literal = True
            escape = pos > 0 and body[pos-1] in "eE" and (pos == 1 or not re.match(r'\w',body[pos-2]))
            pos += 1
            while pos < len(body):
                if escape and body[pos] == "\\":
                    pos += min(2,len(body)-pos)
                elif body.startswith("''",pos):
                    pos += 2
                elif body[pos] == "'":
                    pos += 1
                    break
                else:
                    pos += 1
        elif body[pos] == "$":
            tag = re.match(r'\$(?:[A-Za-z_][A-Za-z_0-9]*)?\$',body[pos:])
            if not tag:
                pos += 1
                continue
            literal = True
            delimiter = tag.group(0)
            end = body.find(delimiter,pos+len(delimiter))
            pos = len(body) if end < 0 else end+len(delimiter)
        else:
            pos += 1
            continue
        if literal:
            literals.append((start,body[start:pos]))
        for i in range(start,pos):
            if masked[i] != "\n":
                masked[i] = " "
    return "".join(masked),literals


def call_candidates(text, names):
    """Lexical call-shaped occurrences, not overload resolution or execution proof."""
    newline = [m.start() for m in re.finditer("\n",text)]
    for match in CALL.finditer(text):
        name = identifier(match.group("name"))
        schema = identifier(match.group("schema"))
        if name in names and schema in (None,"fabriek"):
            yield {"name":name,"line":bisect.bisect_left(newline,match.start())+1,
                   "qualification":"fabriek" if schema else "unqualified"}


def source_kind(path):
    if path in AUDIT_PATHS:
        return "audit_tool"
    if path.startswith("api/src/"):
        return "api"
    if path.startswith(("invoer/src/","portaal/src/")):
        return "browser"
    if path.startswith(("tests/","api/test/","invoer/e2e/","portaal/e2e/")):
        return "test"
    if path.startswith("tools/testdata/"):
        return "generator"
    if path.startswith("tools/pakket/"):
        return "distribution"
    if path.startswith("tools/"):
        return "operations"
    if path.startswith(("db/","docs/",".")) or path.endswith(".md"):
        return "other"
    return "other"


def collect(catalog, source, root):
    routines = {r["identity"]:r for r in catalog["routines"]}
    if len(routines) != len(catalog["routines"]):
        raise ValueError("Duplicate routine identity")
    names = collections.defaultdict(list)
    by_signature = {}
    for identity,routine in routines.items():
        names[routine["name"]].append(identity)
        by_signature[(routine["name"],routine["arguments"])] = identity
    nodes = {identity:{"identity":identity,"name":r["name"],"arguments":r["arguments"],
              "language":r["language"],"security_definer":r["security_definer"],
              "input_arity":r["input_arity"],"default_arguments":r["default_arguments"],
              "variadic":r["variadic"],"direct_execute_roles":[],"catalog_incoming":[],
              "catalog_outgoing":[],"body_incoming_candidates":[],"body_outgoing_candidates":[],
              "literal_name_candidates":[],"source_call_candidates":[],"source_token_references":[],
              "dynamic_execute_lines":[],"unresolved_reasons":[],
              "removal_authorized":False} for identity,r in routines.items()}
    for grant in catalog["effective_routines"]:
        identity = by_signature[(grant["name"],grant["arguments"])]
        if grant["allowed"]:
            nodes[identity]["direct_execute_roles"].append(grant["role"])
    # Exact pg_depend identity, not text name joins. Triggers and rules
    # are represented as catalog dependents; routine calls are separate.
    for edge in catalog["dependencies"]:
        if edge["referenced"] in nodes and edge["referenced_type"] in ("function","procedure","aggregate"):
            nodes[edge["referenced"]]["catalog_incoming"].append(edge)
        if edge["dependent"] in nodes and edge["dependent_type"] in ("function","procedure","aggregate"):
            nodes[edge["dependent"]]["catalog_outgoing"].append(edge)
    for identity,routine in routines.items():
        body = routine["body"] or ""
        masked,literals = sql_mask(body)
        for hit in call_candidates(masked,names):
            targets = sorted(names[hit["name"]])
            candidate = {**hit,"targets":targets,"resolution":"unresolved_overload" if len(targets)>1 else "name_only"}
            nodes[identity]["body_outgoing_candidates"].append(candidate)
            for target in targets:
                nodes[target]["body_incoming_candidates"].append({"caller":identity,**candidate})
        for offset,literal in literals:
            # Includes quoted signatures and dynamic SQL strings; never export literal text.
            for name in sorted(set(TOKEN.findall(literal.lower())) & names.keys()):
                for target in names[name]:
                    nodes[target]["literal_name_candidates"].append({"caller":identity,
                        "line":body.count("\n",0,offset)+1,"resolution":"literal_token_only"})
        if routine["language"] == "plpgsql":
            nodes[identity]["dynamic_execute_lines"] = [masked.count("\n",0,m.start())+1 for m in DYNAMIC.finditer(masked)]
    for name in names:
        for hit in source["identifier_hits"].get(name,[]):
            for identity in names[name]:
                nodes[identity]["source_token_references"].append(hit)
    scanned = []
    for item in source["manifest"]:
        if item["scan"] != "lexical" or item["category"] != "source_or_fixture":
            continue
        kind = source_kind(item["path"])
        if kind in ("audit_tool","other"):
            continue
        text = (root/item["path"]).read_text(encoding="utf-8")
        scanned.append({"path":item["path"],"kind":kind})
        # Host code embeds SQL in strings/templates; do not strip them.
        # Comments, local functions and non-SQL occurrences may match too.
        for hit in call_candidates(text,names):
            targets = sorted(names[hit["name"]])
            for identity in targets:
                nodes[identity]["source_call_candidates"].append({"path":item["path"],"kind":kind,**hit,
                    "resolution":"unresolved_overload" if len(targets)>1 else "name_only"})
    for identity,node in nodes.items():
        if node["direct_execute_roles"]:
            classification = "direct_execute_grant"
        elif any(e["dependent_type"] in ("trigger","rule") for e in node["catalog_incoming"]):
            classification = "catalog_bound"
        elif node["catalog_incoming"]:
            classification = "other_catalog_reference"
        elif node["body_incoming_candidates"] or node["literal_name_candidates"]:
            classification = "internal_reference_candidate"
        elif node["source_call_candidates"]:
            classification = "source_reference_candidate"
        else:
            classification = "unresolved"
        node["classification"] = classification
        if len(names[node["name"]])>1:
            node["unresolved_reasons"].append("overload_call_resolution")
        if node["body_incoming_candidates"] or node["source_call_candidates"] or node["literal_name_candidates"]:
            node["unresolved_reasons"].append("lexical_references_not_bound")
        if node["dynamic_execute_lines"]:
            node["unresolved_reasons"].append("dynamic_sql_target_resolution")
        if classification == "unresolved":
            node["unresolved_reasons"].append("no_classifiable_incoming_evidence")
        node["unresolved_reasons"].append("runtime_and_external_contract_review_required")
    report = {"routines":[nodes[k] for k in sorted(nodes)],"overloads":{k:sorted(v) for k,v in sorted(names.items()) if len(v)>1},
              "scanned_source_files":scanned,"proof_boundary":"catalog/grants exact; body and host matches are candidates only; no runtime reachability proof",
              "removal_authorized":False}
    return report


def summarize(report):
    nodes=report["routines"]
    return {"routines":len(nodes),"distinct_names":len({n["name"] for n in nodes}),
            "overloaded_names":len(report["overloads"]),
            "classification":dict(collections.Counter(n["classification"] for n in nodes)),
            "granted_by_role":dict(collections.Counter(role for n in nodes for role in n["direct_execute_roles"])),
            "catalog_trigger_edges":sum(e["dependent_type"]=="trigger" for n in nodes for e in n["catalog_incoming"]),
            "catalog_rule_edges":sum(e["dependent_type"]=="rule" for n in nodes for e in n["catalog_incoming"]),
            "body_call_candidates":sum(len(n["body_outgoing_candidates"]) for n in nodes),
            "literal_target_candidates":sum(len(n["literal_name_candidates"]) for n in nodes),
            "source_candidate_routines":sum(bool(n["source_call_candidates"]) for n in nodes),
            "source_files_scanned":len(report["scanned_source_files"]),
            "dynamic_execute_routines":[n["identity"] for n in nodes if n["dynamic_execute_lines"]],
            "unresolved_routines":[n["identity"] for n in nodes if n["classification"]=="unresolved"],
            "removal_authorized":False}
