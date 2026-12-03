#!/usr/bin/env python3
"""Read-only MES catalog evidence from two databases in an exclusive disposable cluster."""
import argparse
import collections
import hashlib
import json
import re
import subprocess
import time
import uuid
from pathlib import Path

import psycopg
from psycopg import sql
from psycopg.rows import dict_row

if __package__:
    from .database_integrity import collect_record_integrity, empty_table_candidates, record_summary
    from .fixture_evidence import reconcile
    from .routine_dependencies import collect as collect_routines, summarize as summarize_routines
else:
    from database_integrity import collect_record_integrity, empty_table_candidates, record_summary
    from fixture_evidence import reconcile
    from routine_dependencies import collect as collect_routines, summarize as summarize_routines

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = "fabriek"
TECHNICAL_ROLES = ("mes_app", "batchgui_app", "mes_security_channel")
DATABASES = ("mes_catalog_clean", "mes_catalog_fixture")
QUERIES = {
    "schemas": """SELECT nspname AS name, pg_get_userbyid(nspowner) AS owner,
        nspacl::text AS acl FROM pg_namespace WHERE nspname='fabriek'""",
    "relations": """SELECT c.relname AS name, c.relkind AS kind,
        pg_get_userbyid(c.relowner) AS owner, c.relacl::text AS acl,
        c.relrowsecurity AS row_security, c.relforcerowsecurity AS force_row_security,
        c.relpersistence AS persistence
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='fabriek' ORDER BY c.relname""",
    "columns": """SELECT c.relname AS relation, a.attname AS name, a.attnum AS position,
        format_type(a.atttypid,a.atttypmod) AS type, a.attnotnull AS not_null,
        a.attidentity AS identity_kind, a.attgenerated AS generated_kind,
        pg_get_expr(d.adbin,d.adrelid) AS default_expression, a.attacl::text AS acl
        FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid
        JOIN pg_namespace n ON n.oid=c.relnamespace
        LEFT JOIN pg_attrdef d ON d.adrelid=c.oid AND d.adnum=a.attnum
        WHERE n.nspname='fabriek' AND c.relkind IN ('r','p','v','m','f','c')
        AND a.attnum>0 AND NOT a.attisdropped ORDER BY c.relname,a.attnum""",
    "views": """SELECT c.relname AS name, pg_get_viewdef(c.oid,false) AS definition
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='fabriek' AND c.relkind IN ('v','m') ORDER BY c.relname""",
    "routines": """SELECT p.proname AS name, pg_get_function_identity_arguments(p.oid) AS arguments,
        pg_get_function_result(p.oid) AS result, p.prokind AS kind, l.lanname AS language,
        pg_get_userbyid(p.proowner) AS owner, p.prosecdef AS security_definer,
        p.proconfig AS configuration, p.proacl::text AS acl, p.provolatile AS volatility,
        CASE WHEN p.prokind<>'a' THEN pg_get_functiondef(p.oid) END AS definition,
        p.prosrc ~* '\\mEXECUTE\\M' AS possible_dynamic_sql, p.prosrc AS body,
        pg_get_function_identity_arguments(p.oid) AS identity_arguments,
        (pg_identify_object('pg_proc'::regclass,p.oid,0)).identity AS identity,
        p.pronargs AS input_arity,p.pronargdefaults AS default_arguments,p.provariadic<>0 AS variadic
        FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        JOIN pg_language l ON l.oid=p.prolang WHERE n.nspname='fabriek'
        ORDER BY p.proname,arguments""",
    "constraints": """SELECT co.conname AS name, c.relname AS relation, co.contype AS kind,
        co.convalidated AS validated, co.condeferrable AS deferrable,
        CASE WHEN co.conindid<>0 THEN co.conindid::regclass::text END AS index_reference,
        co.condeferred AS initially_deferred, pg_get_constraintdef(co.oid,false) AS definition
        FROM pg_constraint co JOIN pg_namespace n ON n.oid=co.connamespace
        LEFT JOIN pg_class c ON c.oid=co.conrelid WHERE n.nspname='fabriek'
        ORDER BY c.relname,co.conname""",
    "indexes": """SELECT t.relname AS relation, i.relname AS name,
        x.indisvalid AS valid, x.indisready AS ready, x.indisunique AS unique_index,
        x.indisprimary AS primary_index, pg_get_indexdef(i.oid) AS definition
        FROM pg_index x JOIN pg_class t ON t.oid=x.indrelid
        JOIN pg_class i ON i.oid=x.indexrelid JOIN pg_namespace n ON n.oid=t.relnamespace
        WHERE n.nspname='fabriek' ORDER BY t.relname,i.relname""",
    "triggers": """SELECT c.relname AS relation,t.tgname AS name,t.tgenabled AS enabled,
        t.tgisinternal AS internal, co.conname AS constraint_name, pg_get_triggerdef(t.oid,false) AS definition
        FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
        JOIN pg_namespace n ON n.oid=c.relnamespace LEFT JOIN pg_constraint co ON co.oid=t.tgconstraint
        WHERE n.nspname='fabriek' ORDER BY c.relname,t.tgname""",
    "sequences": """SELECT c.relname AS name, s.seqstart AS start_value,s.seqincrement AS increment,
        s.seqmin AS minimum,s.seqmax AS maximum,s.seqcache AS cache,s.seqcycle AS cycle
        FROM pg_sequence s JOIN pg_class c ON c.oid=s.seqrelid
        JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='fabriek'
        ORDER BY c.relname""",
    "types": """SELECT t.typname AS name,t.typtype AS kind,pg_get_userbyid(t.typowner) AS owner,
        t.typacl::text AS acl,
        CASE WHEN t.typrelid<>0 THEN t.typrelid::regclass::text END AS relation_identity,
        CASE WHEN t.typelem<>0 THEN t.typelem::regtype::text END AS element_identity
        FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace
        WHERE n.nspname='fabriek' ORDER BY t.typname""",
    "policies": """SELECT tablename AS relation,policyname AS name,permissive,roles,cmd,qual,with_check
        FROM pg_policies WHERE schemaname='fabriek' ORDER BY tablename,policyname""",
    "roles": """SELECT rolname AS name,rolsuper AS superuser,rolinherit AS inherit,
        rolcreaterole AS create_role,rolcreatedb AS create_database,rolcanlogin AS login,
        rolreplication AS replication,rolbypassrls AS bypass_rls
        FROM pg_roles ORDER BY rolname""",
    "memberships": """SELECT r.rolname AS role,m.rolname AS member,g.rolname AS grantor,
        a.admin_option,a.inherit_option,a.set_option
        FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid
        JOIN pg_roles m ON m.oid=a.member JOIN pg_roles g ON g.oid=a.grantor
        ORDER BY r.rolname,m.rolname,g.rolname""",
    "default_acl": """SELECT pg_get_userbyid(d.defaclrole) AS owner,n.nspname AS schema,
        d.defaclobjtype AS kind,d.defaclacl::text AS acl
        FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
        ORDER BY owner,schema,kind""",
    "public_routine_execute": """SELECT p.proname AS name,pg_get_function_identity_arguments(p.oid) AS arguments,
        EXISTS(SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE') AS public_execute
        FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='fabriek' ORDER BY p.proname,arguments""",
    "effective_database": """SELECT r.rolname AS role,v.privilege,
        has_database_privilege(r.oid,current_database(),v.privilege) AS allowed
        FROM pg_roles r CROSS JOIN (VALUES ('CONNECT'),('CREATE'),('TEMPORARY')) v(privilege)
        WHERE r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,v.privilege""",
    "effective_schema": """SELECT r.rolname AS role, v.privilege,
        has_schema_privilege(r.oid,n.oid,v.privilege) AS allowed
        FROM pg_roles r CROSS JOIN pg_namespace n
        CROSS JOIN (VALUES ('USAGE'),('CREATE')) v(privilege)
        WHERE n.nspname='fabriek' AND r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,v.privilege""",
    "effective_relations": """SELECT r.rolname AS role,c.relname AS relation,v.privilege,
        has_table_privilege(r.oid,c.oid,v.privilege) AS allowed
        FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        CROSS JOIN (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),('TRUNCATE'),
        ('REFERENCES'),('TRIGGER'),('MAINTAIN')) v(privilege)
        WHERE n.nspname='fabriek' AND c.relkind IN ('r','p','v','m','f')
        AND r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,c.relname,v.privilege""",
    "effective_columns": """SELECT r.rolname AS role,c.relname AS relation,a.attname AS column,
        v.privilege,has_column_privilege(r.oid,c.oid,a.attnum,v.privilege) AS allowed
        FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        JOIN pg_attribute a ON a.attrelid=c.oid
        CROSS JOIN (VALUES ('SELECT'),('INSERT'),('UPDATE'),('REFERENCES')) v(privilege)
        WHERE n.nspname='fabriek' AND c.relkind IN ('r','p','v','m','f')
        AND a.attnum>0 AND NOT a.attisdropped
        AND r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,c.relname,a.attname,v.privilege""",
    "effective_routines": """SELECT r.rolname AS role,p.proname AS name,
        pg_get_function_identity_arguments(p.oid) AS arguments,
        has_function_privilege(r.oid,p.oid,'EXECUTE') AS allowed
        FROM pg_roles r CROSS JOIN pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='fabriek' AND r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,p.proname,arguments""",
    "effective_sequences": """SELECT r.rolname AS role,c.relname AS name,v.privilege,
        has_sequence_privilege(r.oid,c.oid,v.privilege) AS allowed
        FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        CROSS JOIN (VALUES ('USAGE'),('SELECT'),('UPDATE')) v(privilege)
        WHERE n.nspname='fabriek' AND c.relkind='S'
        AND r.rolname IN ('mes_app','batchgui_app','mes_security_channel')
        ORDER BY role,c.relname,v.privilege""",
    "dependencies": """SELECT a.type AS dependent_type,a.identity AS dependent,
        b.type AS referenced_type,b.identity AS referenced,d.deptype AS kind
        FROM pg_depend d
        CROSS JOIN LATERAL pg_identify_object(d.classid,d.objid,d.objsubid) a
        CROSS JOIN LATERAL pg_identify_object(d.refclassid,d.refobjid,d.refobjsubid) b
        WHERE a.schema='fabriek' OR b.schema='fabriek'
        ORDER BY 1,2,3,4,5""",
    "shared_dependencies": """SELECT a.type AS dependent_type,a.identity AS dependent,
        b.type AS referenced_type,b.identity AS referenced,d.deptype AS kind
        FROM pg_shdepend d
        CROSS JOIN LATERAL pg_identify_object(d.classid,d.objid,d.objsubid) a
        CROSS JOIN LATERAL pg_identify_object(d.refclassid,d.refobjid,0) b
        WHERE d.dbid=(SELECT oid FROM pg_database WHERE datname=current_database())
        AND a.schema='fabriek' ORDER BY 1,2,3,4,5""",
}
FK_QUERY = """SELECT co.conname AS name,cn.nspname AS child_schema,c.relname AS child,
    pn.nspname AS parent_schema,p.relname AS parent,co.confmatchtype AS match_type,
    co.convalidated AS validated,
    ARRAY(SELECT a.attname::text FROM unnest(co.conkey) WITH ORDINALITY k(num,pos)
          JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=k.num ORDER BY k.pos) AS child_columns,
    ARRAY(SELECT a.attname::text FROM unnest(co.confkey) WITH ORDINALITY k(num,pos)
          JOIN pg_attribute a ON a.attrelid=p.oid AND a.attnum=k.num ORDER BY k.pos) AS parent_columns,
    ARRAY(SELECT o.oprname::text FROM unnest(co.conpfeqop) WITH ORDINALITY k(op,pos)
          JOIN pg_operator o ON o.oid=k.op ORDER BY k.pos) AS equality_operators
    FROM pg_constraint co JOIN pg_class c ON c.oid=co.conrelid
    JOIN pg_namespace cn ON cn.oid=c.relnamespace JOIN pg_class p ON p.oid=co.confrelid
    JOIN pg_namespace pn ON pn.oid=p.relnamespace
    WHERE co.contype='f' AND (cn.nspname='fabriek' OR pn.nspname='fabriek')
    ORDER BY cn.nspname,c.relname,co.conname"""

LEGACY_TOKENS = set("""gebruiker gebruikersnaam wachtwoord_hash processtap stapregistratie
    herbewerking keuring waarde waarde_actueel grondstof grondstof_gebruik stapplanning
    lot_voorstel lot_voorstel_batch capaciteit_stap capaciteit_afwijking product_stap
    veld veld_product stap_grondstof specificatie specificatie_regel batch_besluit
    start_stap rond_stap_af maak_lot lever_stap_na poging certificaat control_recipe_markering
    pc pc_stap ploeg rooster rooster_ploeg overdracht stilstand oorzaak inlogpoging
    config_log controleer_login invoerconflict geweigerde_invoer schema_versie onderhoud_log
    plan_batches bewaar_lot_voorstel markering""".split())
CONTRACT = re.compile(r"indexedDB|batch-invoer|x-batchgui-|wachtrij|registraties|volgnr|localStorage|sessionStorage|openapi", re.I)
DYNAMIC = re.compile(r"\b(?:execute|format|quote_ident|quote_literal|to_regclass|to_regprocedure)\b|\$\{", re.I)
TOKEN = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")


def run(*args, input_bytes=None):
    return subprocess.run(args, cwd=ROOT, input=input_bytes, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, check=True).stdout


def git(*args):
    return run("git", *args).decode().strip()


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, default=str) + "\n", encoding="utf-8")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def install(container, database, fixture=False):
    def psql(data):
        # Never echo statement bodies or fixture credentials to logs on error.
        run("docker", "exec", "-i", container, "psql", "-X", "-q", "-v",
            "ON_ERROR_STOP=1", "-U", "postgres", "-d", database, "-f", "-", input_bytes=data)

    for name in ("db/schema.sql", "db/rechten.sql"):
        psql((ROOT / name).read_bytes())
    if fixture:
        # Match the existing dump loader's psql meta-command filtering; do not
        # shift timestamps or replace identities in this reproducible raw snapshot.
        dump = (ROOT / "tools/pakket/testdata.sql").read_bytes()
        dump = b"\n".join(line for line in dump.splitlines() if not line.startswith(b"\\"))
        psql(b"BEGIN;\nSET LOCAL session_replication_role=replica;\n" + dump + b"\nCOMMIT;\n")


def qualified(schema, name):
    return sql.Identifier(schema, name)


def fk_counts(connection, fk):
    child = qualified(fk["child_schema"], fk["child"])
    parent = qualified(fk["parent_schema"], fk["parent"])
    columns = [sql.Identifier("c", x) for x in fk["child_columns"]]
    all_present = sql.SQL(" AND ").join(sql.SQL("{} IS NOT NULL").format(x) for x in columns)
    any_present = sql.SQL(" OR ").join(sql.SQL("{} IS NOT NULL").format(x) for x in columns)
    if fk["match_type"] not in ("s", "f") or any(x != "=" for x in fk["equality_operators"]):
        raise RuntimeError("Unsupported foreign key comparison: " + fk["name"])
    equality = sql.SQL(" AND ").join(sql.SQL("{} = {}").format(sql.Identifier("p", p), c)
                                    for p, c in zip(fk["parent_columns"], columns, strict=True))
    query = sql.SQL("""SELECT count(*) AS child_rows,
        count(*) FILTER (WHERE {present}) AS populated_keys,
        count(*) FILTER (WHERE ({any_present}) AND NOT ({present})) AS partial_null_keys,
        count(*) FILTER (WHERE ({present}) AND NOT EXISTS
          (SELECT 1 FROM {parent} p WHERE {equality})) AS orphan_keys
        FROM {child} c""").format(present=all_present, any_present=any_present,
                                 parent=parent, equality=equality, child=child)
    result = connection.execute(query).fetchone()
    result["violations"] = result["orphan_keys"] + (
        result["partial_null_keys"] if fk["match_type"] == "f" else 0)
    return dict(result)


def snapshot(connection):
    # All catalog and record queries share one consistent read-only snapshot.
    connection.execute("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY")
    connection.execute("SET LOCAL search_path=pg_catalog")
    connection.execute("SET LOCAL statement_timeout='120s'")
    metadata = dict(connection.execute("""SELECT current_setting('server_version') AS postgres_version,
        current_setting('session_replication_role') AS replication_role,
        (SELECT max(nummer) FROM fabriek.schema_versie) AS schema_version""").fetchone())
    catalog = {name: connection.execute(query).fetchall() for name, query in QUERIES.items()}
    fks = connection.execute(FK_QUERY).fetchall()
    counts = {}
    for relation in catalog["relations"]:
        if relation["kind"] in ("r", "p"):
            counts[relation["name"]] = connection.execute(sql.SQL("SELECT count(*) AS n FROM {}")
                .format(qualified(SCHEMA, relation["name"]))).fetchone()["n"]
    integrity = [{**fk, **fk_counts(connection, fk)} for fk in fks]
    record_integrity = collect_record_integrity(connection, integrity)
    connection.execute("COMMIT")
    return {"metadata": metadata, "catalog": catalog, "row_counts": counts,
            "foreign_keys": integrity, "record_integrity": record_integrity}


def scan_sources(catalog):
    names = {row["name"].lower() for rows in catalog.values() for row in rows
             if "name" in row and isinstance(row["name"], str)}
    names.update(LEGACY_TOKENS)
    identifiers = collections.defaultdict(list)
    manifest = []
    contracts = []
    dynamic = []
    paths = run("git", "ls-files", "-z").decode().split("\0")
    for filename in sorted(filter(None, paths)):
        path = ROOT / filename
        if not path.is_file() or path.is_symlink():
            raise RuntimeError("Tracked path is not a regular file: " + filename)
        data = path.read_bytes()
        record = {"path": filename, "sha256": sha256(data), "bytes": len(data)}
        if filename.startswith("db/migraties/") or filename.startswith("db/baseline/"):
            category = "historical_migration"
        elif filename in ("db/schema.sql", "docs/DATABASE.md") or filename.endswith(".svg"):
            category = "generated"
        elif filename.startswith("docs/") or filename.endswith(".md"):
            category = "documentation"
        else:
            category = "source_or_fixture"
        record["category"] = category
        if filename == "tools/pakket/testdata.sql" or filename.endswith(".svg") or b"\0" in data:
            record["scan"] = "hash_only"
            manifest.append(record)
            continue
        try:
            content = data.decode("utf-8")
        except UnicodeDecodeError:
            record["scan"] = "hash_only_non_utf8"
            manifest.append(record)
            continue
        record["scan"] = "lexical"
        manifest.append(record)
        found = collections.defaultdict(lambda: {"count": 0, "lines": []})
        for number, line in enumerate(content.splitlines(), 1):
            for token in TOKEN.findall(line):
                key = token.lower()
                if key in names:
                    hit = found[key]
                    hit["count"] += 1
                    if len(hit["lines"]) < 12 and number not in hit["lines"]:
                        hit["lines"].append(number)
            if category != "historical_migration" and CONTRACT.search(line):
                contracts.append({"path": filename, "line": number})
            if category in ("source_or_fixture", "generated") and DYNAMIC.search(line):
                dynamic.append({"path": filename, "line": number})
        for name, hit in sorted(found.items()):
            identifiers[name].append({"path": filename, "category": category, **hit})
    # Token hits are leads, not a resolved call graph. Overloads remain separate in the catalog.
    return {"manifest": manifest, "identifier_hits": dict(sorted(identifiers.items())),
            "durable_contract_candidates": contracts, "dynamic_sql_candidates": dynamic,
            "legacy_candidates": sorted(LEGACY_TOKENS),
            "classification": "unclassified; manual semantic and call-site review required"}


def comparable_rows(section, rows):
    # PostgreSQL names internal RI triggers with cluster-local OIDs. Preserve
    # their raw names in the evidence; compare the normalized multiset only
    # in affected sections, including constraint and trigger definition.
    if section not in ("triggers", "dependencies", "shared_dependencies"):
        return rows
    def canonical(row):
        row = dict(row)
        # Proven by the first real audit: TOAST names include the owning
        # table's OID. Normalize only the internal dependency to that
        # exact owning table; preserve its identity and edge multiplicity.
        if (section == "dependencies" and row.get("dependent_type") == "toast table"
                and row.get("kind") == "i" and row.get("referenced_type") == "table"
                and re.fullmatch(r"pg_toast\.pg_toast_[0-9]+", row.get("dependent", ""))):
            row["dependent"] = "pg_toast.pg_toast_<oid>"
        return re.sub(r"RI_ConstraintTrigger_[ac]_[0-9]+",
                      lambda m: m.group(0).rsplit("_", 1)[0] + "_<oid>",
                      json.dumps(row, sort_keys=True, default=str))
    return sorted(canonical(row) for row in rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    if output.exists():
        raise SystemExit("Output directory must not already exist")
    if git("status", "--porcelain", "--untracked-files=no"):
        raise SystemExit("Tracked working tree must be clean")
    run("python3", "tools/schema_preflight.py")
    output.mkdir(parents=True)
    metadata = {"commit": git("rev-parse", "HEAD"), "tree": git("rev-parse", "HEAD^{tree}"),
                "schema_sha256": sha256((ROOT / "db/schema.sql").read_bytes()),
                "rights_sha256": sha256((ROOT / "db/rechten.sql").read_bytes()),
                "fixture_sha256": sha256((ROOT / "tools/pakket/testdata.sql").read_bytes()),
                "fixture_mode": "raw committed fictitious dump; no time shift or bootstrap rewrite",
                "image": "postgres:18", "status": "incomplete"}
    write_json(output / "metadata.json", metadata)
    name = "mes-catalog-" + uuid.uuid4().hex
    # No external DSN, host mounts or production server. Trust is confined to
    # a disposable cluster published only on a random loopback port.
    container = run("docker", "run", "--rm", "-d", "--name", name,
                    "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "-p", "127.0.0.1::5432",
                    "postgres:18").decode().strip()
    try:
        for _ in range(90):
            ready = subprocess.run(["docker", "exec", container, "pg_isready", "-h", "127.0.0.1",
                                    "-U", "postgres"], stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL)
            if ready.returncode == 0:
                break
            time.sleep(1)
        else:
            raise RuntimeError("Disposable PostgreSQL did not become ready")
        port = int(run("docker", "port", container, "5432/tcp").decode().strip().rsplit(":", 1)[1])
        metadata["image_id"] = run("docker", "inspect", "--format", "{{.Image}}", container).decode().strip()
        for index, database in enumerate(DATABASES):
            run("docker", "exec", container, "createdb", "-U", "postgres", database)
            install(container, database, fixture=bool(index))
        reports = {}
        for database in DATABASES:
            with psycopg.connect(host="127.0.0.1", port=port, user="postgres",
                                 dbname=database, autocommit=True, row_factory=dict_row) as connection:
                report = snapshot(connection)
            reports[database] = report
            write_json(output / (database + ".json"), report)
        clean, fixture = (reports[d] for d in DATABASES)
        source = scan_sources(clean["catalog"])
        write_json(output / "source-dependencies.json", source)
        routines = collect_routines(clean["catalog"], source, ROOT)
        write_json(output / "routine-dependencies.json", routines)
        candidates = empty_table_candidates(fixture["row_counts"], source)
        write_json(output / "empty-table-candidates.json", candidates)
        register = json.loads((ROOT / "docs/project/fixture-evidence.json").read_text(encoding="utf-8"))
        fixture_evidence = reconcile(register, metadata["fixture_sha256"],
                                     fixture["metadata"]["schema_version"], fixture["row_counts"])
        write_json(output / "fixture-evidence-reconciliation.json", fixture_evidence)
        # Read the validated header instead of hard-coding the current schema.
        with (ROOT / "tools/pakket/testdata.sql").open(encoding="utf-8") as stream:
            next(stream)
            expected_version = int(next(stream).split(":")[1])
        violations = []
        for database, report in reports.items():
            if report["metadata"]["schema_version"] != expected_version:
                violations.append(database + ": schema version mismatch")
            if report["metadata"]["replication_role"] != "origin":
                violations.append(database + ": unexpected replication role")
            if not report["row_counts"] or not report["foreign_keys"] or not report["catalog"]["routines"]:
                violations.append(database + ": empty catalog")
            for check in report["record_integrity"]["checks"] + report["record_integrity"]["self_references"]:
                if check["violations"]:
                    violations.append(database + ": " + check.get("id", check.get("constraint", "unknown")))
            for fk in report["foreign_keys"]:
                if fk["violations"]:
                    violations.append(database + ": " + fk["child"] + "." + fk["name"])
        # A nonempty reference dataset must cover major execution entities.
        for table in ("batch", "lot", "control_recipe", "production_order", "job_order"):
            if fixture["row_counts"].get(table, 0) <= 0:
                violations.append("fixture missing records: " + table)
        differing = [key for key in clean["catalog"] if comparable_rows(key, clean["catalog"][key]) != comparable_rows(key, fixture["catalog"][key])]
        if differing:
            violations.append("catalog differs between clean and fixture: " + ", ".join(differing))
        if differing:
            differences = {}
            for key in differing:
                left = collections.Counter(json.dumps(x, sort_keys=True, default=str)
                    for x in comparable_rows(key, clean["catalog"][key]))
                right = collections.Counter(json.dumps(x, sort_keys=True, default=str)
                    for x in comparable_rows(key, fixture["catalog"][key]))
                differences[key] = {"clean_only": dict(left - right), "fixture_only": dict(right - left)}
            write_json(output / "catalog-differences.json", differences)
        summary = {"schema_version": expected_version,
                   "routine_dependencies": summarize_routines(routines),
                   "fixture_evidence": fixture_evidence,
                   "record_integrity": {k: record_summary(v["record_integrity"]) for k,v in reports.items()},
                   "fixture_record_checks": fixture["record_integrity"]["checks"],
                   "fixture_self_references": fixture["record_integrity"]["self_references"],
                   "fixture_observations": fixture["record_integrity"]["observations"],
                   "empty_table_candidate_counts": dict(collections.Counter(x["classification"] for x in candidates)),
                   "relation_kinds": dict(collections.Counter(x["kind"] for x in clean["catalog"]["relations"])),
                   "security_definer_routines": sum(x["security_definer"] for x in clean["catalog"]["routines"]),
                   "public_execute_routines": sum(x["public_execute"] for x in clean["catalog"]["public_routine_execute"]),
                   "invalid_indexes": sum(not x["valid"] or not x["ready"] for x in clean["catalog"]["indexes"]),
                   "unvalidated_constraints": sum(not x["validated"] for x in clean["catalog"]["constraints"]),
                   "populated_fixture_tables": sum(n > 0 for n in fixture["row_counts"].values()),
                   "empty_fixture_tables": sorted(k for k, n in fixture["row_counts"].items() if n == 0),
                   "populated_fixture_foreign_keys": sum(x["populated_keys"] > 0 for x in fixture["foreign_keys"]), "postgres_version": clean["metadata"]["postgres_version"],
                   "catalog_section_counts": {k: len(v) for k, v in clean["catalog"].items()},
                   "foreign_keys": len(clean["foreign_keys"]),
                   "clean_rows": sum(clean["row_counts"].values()),
                   "fixture_rows": sum(fixture["row_counts"].values()),
                   "catalog_differences": differing, "violations": violations,
                   "source_files": len(source["manifest"]),
                   "lexically_scanned_files": sum(x["scan"] == "lexical" for x in source["manifest"])}
        write_json(output / "summary.json", summary)
        metadata["status"] = "failed" if violations else "collected"
        write_json(output / "metadata.json", metadata)
        print(json.dumps(summary, indent=2))
        if violations:
            raise SystemExit("Catalog audit found integrity or evidence issues")
    finally:
        run("docker", "rm", "-f", container)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        # Command names and exit status only; subprocess output can contain fixture secrets.
        raise SystemExit("Catalog subprocess failed: " + str(error.cmd[0]) +
                         " (exit " + str(error.returncode) + ")") from None
