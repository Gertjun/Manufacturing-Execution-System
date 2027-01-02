#!/usr/bin/env python3
"""D137 lexical inventory, never scope resolution or permission to rename."""
import argparse
import bisect
import collections
import hashlib
import json
import re
import subprocess
from pathlib import Path

import pygments
from pygments.lexers import (TypeScriptLexer, JavascriptLexer, PythonLexer,
    BashLexer, BatchLexer, PowerShellLexer, PostgresLexer, YamlLexer, CssLexer)
from pygments.token import Name, String, Comment, Error, Keyword

ROOT = Path(__file__).resolve().parents[1]
LEXERS = {".ts": TypeScriptLexer, ".tsx": TypeScriptLexer, ".js": JavascriptLexer,
    ".mjs": JavascriptLexer, ".cjs": JavascriptLexer, ".py": PythonLexer,
    ".sh": BashLexer, ".bat": BatchLexer, ".ps1": PowerShellLexer,
    ".sql": PostgresLexer, ".yml": YamlLexer, ".yaml": YamlLexer, ".css": CssLexer}
IDENT = re.compile(r"^[A-Za-z_$][A-Za-z0-9_$]*$")
WORD = re.compile(r"[A-Za-z][A-Za-z0-9_]*")
PART = re.compile(r"[A-Z]+(?=[A-Z][a-z]|\d|$)|[A-Z]?[a-z]+|\d+")
EVIDENCE_ID = re.compile(r"\b(?:F\d+-\d+-[A-Z]\d+[a-z]?|WP\d+(?:\.\d+)?[a-z]?|W46-\d+(?:-[A-Z])?|D\d{2,3}|CAT-[A-Z]+-\d+)\b")
LABEL_CALL = re.compile(r"\b(?:check|test|faalt|assertion|it)\s*\(\s*(?:[rfbuRFBU]{0,2})?(['\x22])")
EXCLUDE = set("in of is as at id op pc lot batch code data type test status operator product schema form plan start stop log set unit parameter material proces proc rol dag van tot fixture moment planning".split())
DECLARATION = set("function class interface type def const let var enum namespace".split())
SOURCE_TERMS = set("""
lees schrijf stuur haal zet weg bouw maak verwerk meld controleer bewaar wis opslag
wachtrij sessie stap rechten regel fout waarde gebruiker gebruikersnaam beheer beheerder
invoer portaal scherm schermen aanvraag aanvragen afronden afgerond afmelden aanmelden
inloggen uitloggen recept recepten revisie werkpakket werkvoorraad grondstof grondstoffen
keuring keuringen herwerking herbewerking meting metingen meetwaarde meetwaarden verwijder
wijzig wijziging gewijzigd toevoegen toegevoegd vernieuw opnieuw verbonden verbinding
beoordeling beoordeel beoordelaar goedkeuren vrijgave vrijgeven gepland overdracht
stilstand melding meldingen eigendom eigenaar wachtwoord sleutel toegestaan verboden
huidig huidige vorige volgende nieuw nieuwe oud oude geldig geldigheid tijdstip
verzonden ontvangen bewaard bewaarde naam namen tekst reden aantal aangemaakt
begonnen gestart volgnummer volgorde ploeg rooster veld velden grens grenzen eenheid
hoeveelheid beschikbaar resultaat fabriek configuratie afwijking terugval herstel
herstellen onderhoud migreer migratie versie versies pakket pakketten testdata testgegevens
genereer gegenereerd vergelijk vergelijking verwacht verwachting geslaagd mislukt falen
faalt foutmelding bevestig bevestiging intrekken ingetrokken koppeling koppel identiteit
persoon persoonlijk persoonlijke bevoegdheid bevoegdheden toegang afhankelijkheid
afhankelijkheden samenstelling samenstellen lotnummer batchnummer stapcode stapnaam
deel selectie keuze gekozen bereken berekening berekeningen tabel kolom kolommen regels
regelkaart regelkaarten certificaat specificatie specificaties handtekening ondertekening
ondertekend nummer bron soort stand statussen verwijzing verwijzingen voorstel voorstellen
verschil verschillen gegevens toets toetsen verifieer beperkt beperking afgesloten
geopend openen sluiten onbekend weiger weigering geweigerd verzoek verzoeken antwoord
antwoorden inhoud eigenschappen instellingen instelling tijdstempel tijdzone opschonen
opschoning opslaan laden geheugen bewerken bewerking actueel vervallen verwijderd
verzamel verzameling afdrukken afdruk bereik weergave toon tonen overzicht teller
aantallen datum dagplanning fictief fictieve vereiste vereisten verplicht optioneel
leeg lege invul invullen nummers kenmerk kenmerken
""".split()) | set("""
transactie registratie registraties uitvoering uitvoeringskeuzes uitvoeringsscenario
productie kwaliteit kwaliteitsbesluit productiemanager stappen stappenlijst stappenkeuze
staptegel batchuitvoering lotstap lotstappen stapnr lotstappenkeuze lijst lijsten kop tijd
tijden tijdlijn tijdelijk klaar fouten foutafhandeling vraag vragen poort dagen waarden
rij rijen opties eigen eigenaar toeval zaad getal tussen geheel kies kiesbaar
minuten uren verschuif datumkolommen herleiding herleid nalevering herbewerkingen herbewerken
bediening bewaking terug terugdraaien stroom toestand toestandsovergang zichtbaar zichtbare
werk werkstation werkstationkoppelingen werkblad werkvrijgave werkplanning werkstationbeheer
leeftijd groot grootte klein groter kleinere afkorting bijwerken bewerk vast houden
toepassing toepassings uitvoerings toepassingstart vastgehouden stilstanden reserve
geheim meerdere enige beide zelfde alle andere eerste laatste overige volg volgen volgorde
uitgeschakeld ingeschakeld bevestigde bevestigen resultaat resultaten grafiek grafieken
aandacht aandachtspunt aandachtsgebied afwijkingen duur doorlooptijden doorlooptijd
bezig begin eind bereiken einde slag voltooid volledigheid volledig
""".split())
AUDIT_PREFIXES = ("tools/database_", "tools/routine_dependencies", "tools/fixture_evidence",
    "tools/contract_inventory", "tools/naming_inventory", "tools/source_naming_inventory",
    "tests/test_database_catalog", "tests/test_contract_inventory", "tests/test_source_naming_inventory")


def candidate_terms(name, vocabulary):
    normalized = name.strip("$").lower()
    pieces = [p.lower() for chunk in name.strip("$").split("_") for p in PART.findall(chunk)]
    found = {normalized} & vocabulary
    for i in range(len(pieces)):
        for j in range(i+1, min(len(pieces),i+5)+1):
            term = "_".join(pieces[i:j])
            if term in vocabulary:
                found.add(term)
    return sorted(found)


def wire_names(spec):
    names = set()
    def visit(value):
        if isinstance(value, dict):
            if isinstance(value.get("properties"), dict):
                names.update(value["properties"])
            if value.get("in") in ("path","query","header","cookie") and isinstance(value.get("name"), str):
                names.add(value["name"])
            for v in value.values():
                visit(v)
        elif isinstance(value, list):
            for v in value:
                visit(v)
    visit(spec)
    return names


def source_kind(path):
    if path.startswith(("db/migraties/","db/baseline/")):
        return "historical_migration"
    if path in ("db/schema.sql","tools/pakket/testdata.sql"):
        return "generated_sql"
    if path.startswith(AUDIT_PREFIXES):
        return "audit_tool"
    if path.startswith(("tests/","api/test/","invoer/e2e/","portaal/e2e/")):
        return "test"
    if path.startswith("tools/testdata/"):
        return "generator"
    if path.startswith("api/"):
        return "api"
    if path.startswith(("invoer/","portaal/","gedeeld/","demo/")):
        return "client"
    if path.startswith(".github/"):
        return "ci"
    if path.startswith("db/"):
        return "database_support"
    if path.startswith("tools/"):
        return "operations"
    return "other_source"


def token_inventory(path, text, vocabulary, wire, db):
    lexer = LEXERS[Path(path).suffix.lower()]()
    starts = [0]+[m.end() for m in re.finditer("\n",text)]
    def line(offset):
        return bisect.bisect_right(starts, offset)
    names = {}
    literal_hits = collections.defaultdict(set)
    error_lines = set()
    label_code_offsets = set()
    label_starts = {m.start():m for m in LABEL_CALL.finditer(text)} if source_kind(path)=="test" else {}
    previous = ""
    for pos, typ, value in lexer.get_tokens_unprocessed(text):
        if typ in Error:
            error_lines.add(line(pos))
        if typ in Comment:
            continue
        if typ in String:
            for match in WORD.finditer(value):
                word = match.group()
                if (word in wire or word in db) and candidate_terms(word,vocabulary):
                    literal_hits[word].add(line(pos+match.start()))
            previous = ""
            continue
        if typ in Name:
            if pos in label_starts:
                label_code_offsets.add(pos)
            name = value.strip()
            if IDENT.fullmatch(name):
                normalized = name.strip("$")
                if normalized:
                    row = names.setdefault(normalized,{"name":normalized,"occurrences":0,
                        "lines":set(),"declaration_candidate_lines":set()})
                    row["occurrences"] += 1
                    row["lines"].add(line(pos))
                    if previous in DECLARATION:
                        row["declaration_candidate_lines"].add(line(pos))
        if value.strip():
            previous = value.strip() if typ in Keyword else ""
    rows = []
    for name,row in sorted(names.items()):
        terms = candidate_terms(name,vocabulary)
        flags = []
        if name in wire:
            flags.append("openapi_field_name_match")
        if name in db:
            flags.append("database_identifier_match")
        status = ("contract_review_required" if terms and flags else
                  "language_review_candidate" if terms else "inventory_only")
        rows.append({**row,"lines":sorted(row["lines"]),
            "declaration_candidate_lines":sorted(row["declaration_candidate_lines"]),
            "legacy_terms":terms,"contract_flags":flags,"status":status,"rename_authorized":False})
    # First plain literal only; never export a full message or label value.
    labels = []
    for offset in sorted(label_code_offsets):
        m = label_starts[offset]
        start = end = m.end()
        while end<len(text) and text[end]!="\n":
            if text[end]=="\\":
                end += 2
                continue
            if text[end]==m[1]:
                break
            end += 1
        if end>=len(text) or text[end]!=m[1]:
            continue
        literal = text[start:end]
        labels.append({"line":line(offset),"literal_sha256":hashlib.sha256(literal.encode()).hexdigest(),
                       "evidence_ids":sorted(set(EVIDENCE_ID.findall(literal))),
                       "status":"preserve_evidence_label_candidate"})
    return {"identifiers":rows,"protected_literal_candidates":[{"name":k,"lines":sorted(v)}
                for k,v in sorted(literal_hits.items())],
            "evidence_label_candidates":labels,"lexer_error_lines":sorted(error_lines)}


def collect(root,mapping,spec,naming):
    vocabulary = (SOURCE_TERMS|{x["name"] for x in mapping["relations"]}|
        {x["name"] for x in mapping["routines"]}|{x["name"] for x in mapping.get("column_vocabulary",[])}|
        set(mapping.get("column_unresolved",[])))-EXCLUDE
    wire = wire_names(spec)
    db = {r["name"] for r in naming["rows"]}
    files = []
    paths = subprocess.check_output(["git","ls-files","-z"],cwd=root).decode().split("\0")
    for path in sorted(filter(None,paths)):
        if Path(path).suffix.lower() not in LEXERS:
            continue
        kind = source_kind(path)
        p = root/path
        if p.is_symlink():
            files.append({"path":path,"kind":kind,"status":"symlink_review_required"})
            continue
        raw = p.read_bytes()
        meta = {"path":path,"kind":kind,"sha256":hashlib.sha256(raw).hexdigest(),"bytes":len(raw),
                "path_legacy_terms":sorted({term for part in re.split(r"[/._-]",path) for term in candidate_terms(part,vocabulary)}),
                "path_rename_authorized":False}
        if kind in ("historical_migration","generated_sql"):
            files.append({**meta,"status":"preserved_excluded"})
            continue
        try:
            text = raw.decode("utf-8-sig")
        except UnicodeDecodeError:
            files.append({**meta,"status":"encoding_review_required"})
            continue
        files.append({**meta,"status":"lexically_inventoried",**token_inventory(path,text,vocabulary,wire,db)})
    by_kind = collections.defaultdict(collections.Counter)
    distinct = set()
    terms = collections.Counter()
    for f in files:
        c = by_kind[f["kind"]]
        c["files"] += 1
        if f["status"]!="lexically_inventoried":
            c[f["status"]] += 1
            continue
        c["lexically_inventoried"] += 1
        c["path_review_candidates"] += bool(f["path_legacy_terms"])
        c["identifier_rows"] += len(f["identifiers"])
        c["evidence_label_candidates"] += len(f["evidence_label_candidates"])
        c["literal_candidates"] += len(f["protected_literal_candidates"])
        c["lexer_error_lines"] += len(f["lexer_error_lines"])
        for row in f["identifiers"]:
            distinct.add(row["name"])
            c[row["status"]] += 1
            c["identifier_occurrences"] += row["occurrences"]
            c["declaration_candidates"] += bool(row["declaration_candidate_lines"])
            terms.update(row["legacy_terms"])
    summary = {"lexer_version":pygments.__version__,"files":len(files),
        "distinct_identifier_spellings":len(distinct),"by_kind":{k:dict(v) for k,v in sorted(by_kind.items())},
        "top_candidate_terms":terms.most_common(30),"openapi_field_spellings":len(wire),
        "database_name_spellings":len(db),"rename_authorized":False,
        "proof_boundary":"Lexical name tokens per file, not AST declarations, language certification, binding resolution, complete shell/SQL/template parsing or proof of unused code. Shared names and literals are candidate matches only. Evidence label anchors are lexical and partial; preserve all historical labels. Generated SQL and historical migrations hashed only. JSON/HTML and non-source files not inventoried here."}
    return {"summary":summary,"files":files}



def validate_proposals(registry, inventory):
    """Match reviewed file bytes and declaration candidate; never infer scope."""
    if registry.get("approval")!="not_approved":
        raise ValueError("Unexpected source proposal approval")
    files={f["path"]:f for f in inventory["files"]}
    seen=set()
    rows=[]
    for proposal in registry["proposals"]:
        key=(proposal["path"],proposal["name"])
        if key in seen or not IDENT.fullmatch(proposal["proposed"]) or proposal["proposed"]==proposal["name"]:
            raise ValueError("Invalid source proposal: "+str(key))
        seen.add(key)
        file=files.get(key[0],{})
        entries={x["name"]:x for x in file.get("identifiers",[])}
        old=entries.get(key[1],{})
        reasons=[]
        if file.get("sha256")!=proposal["sha256"]:
            reasons.append("source_hash_changed")
        if proposal["line"] not in old.get("declaration_candidate_lines",[]):
            reasons.append("declaration_anchor_changed")
        if proposal["proposed"] in entries:
            reasons.append("proposed_spelling_already_in_file")
        rows.append({**proposal,"status":"review_required" if reasons else "proposal_anchor_matched",
                     "reasons":reasons,"rename_authorized":False})
    return {"rows":rows,"counts":dict(collections.Counter(r["status"] for r in rows)),
            "rename_authorized":False,
            "proof_boundary":"Hash-bound candidate declaration and same-file spelling check, not scope/type/import/export or compatibility proof."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output",required=True,type=Path)
    args = parser.parse_args()
    mapping = json.loads((ROOT/"docs/project/naming-proposals.json").read_text())
    spec = json.loads((args.output/"openapi-generated.json").read_text())
    naming = json.loads((args.output/"naming-inventory.json").read_text())
    result = collect(ROOT,mapping,spec,naming)
    proposals=validate_proposals(json.loads((ROOT/"docs/project/source-naming-proposals.json").read_text()),result)
    result["summary"]["proposal_counts"]=proposals["counts"]
    (args.output/"source-naming-proposal-review.json").write_text(json.dumps(proposals,ensure_ascii=False,indent=2)+"\n")
    (args.output/"source-naming-inventory.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    (args.output/"source-naming-summary.json").write_text(json.dumps(result["summary"],ensure_ascii=False,indent=2)+"\n")
    print(json.dumps(result["summary"],ensure_ascii=False,indent=2))
    if proposals["counts"].get("review_required",0):
        raise SystemExit("Source name proposal anchors need review")


if __name__=="__main__":
    main()
