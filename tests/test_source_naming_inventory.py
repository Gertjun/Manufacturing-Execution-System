import unittest

from tools.source_naming_inventory import (candidate_terms, source_kind, token_inventory, wire_names, validate_proposals)


class SourceNamingInventoryTest(unittest.TestCase):
    def test_exact_words_not_substrings(self):
        vocabulary={"lees","waarde","processtap_id","stap"}
        self.assertEqual(candidate_terms("leesWaarde",vocabulary),["lees","waarde"])
        self.assertEqual(candidate_terms("unreleased",vocabulary),[])
        self.assertEqual(candidate_terms("processtapId",vocabulary),["processtap_id"])

    def test_identifier_vs_string_comment_and_wire(self):
        text='const gebruiker = { naam: "Nederlandse gebruiker" }; // ongebruikt\nfunction leesWaarde() { return gebruiker.naam; }\n'
        r=token_inventory("api/src/x.ts",text,{"gebruiker","naam","lees","waarde","ongebruikt"},{"naam"},{"gebruiker"})
        rows={x["name"]:x for x in r["identifiers"]}
        self.assertEqual(rows["naam"]["status"],"contract_review_required")
        self.assertEqual(rows["gebruiker"]["status"],"contract_review_required")
        self.assertEqual(rows["leesWaarde"]["status"],"language_review_candidate")
        self.assertEqual(rows["leesWaarde"]["declaration_candidate_lines"],[2])
        self.assertNotIn("ongebruikt",rows)
        self.assertNotIn("Nederlandse",rows)
        self.assertFalse(any(x["rename_authorized"] for x in rows.values()))

    def test_test_label_and_python(self):
        p=token_inventory("tests/test_x.py",'def lees_waarde():\n    check("F6-120-A01 waarde behouden", True)\n    # check("F6-120-A02 fictief", True)\n',{"lees","waarde"},set(),set())
        self.assertEqual(next(x for x in p["identifiers"] if x["name"]=="lees_waarde")["declaration_candidate_lines"],[1])
        self.assertEqual(len(p["evidence_label_candidates"]),1)
        self.assertEqual(p["evidence_label_candidates"][0]["evidence_ids"],["F6-120-A01"])
        self.assertNotIn("waarde behouden",str(p["evidence_label_candidates"]))

    def test_paths_and_recursive_contract_fields(self):
        self.assertEqual(source_kind("db/migraties/0186_gate.sql"),"historical_migration")
        self.assertEqual(source_kind("tools/pakket/testdata.sql"),"generated_sql")
        self.assertEqual(source_kind("api/test/api.test.ts"),"test")
        self.assertEqual(source_kind("tools/testdata/kern.ts"),"generator")
        spec={"parameters":[{"in":"path","name":"stapcode"}],"schema":{"properties":{"naam":{"properties":{"waarde":{}}}}}}
        self.assertEqual(wire_names(spec),{"stapcode","naam","waarde"})



    def test_hash_bound_source_proposal(self):
        registry={"approval":"not_approved","proposals":[{"path":"x.ts","name":"lees","proposed":"readRows","sha256":"abc","line":5}]}
        file={"path":"x.ts","sha256":"abc","identifiers":[{"name":"lees","declaration_candidate_lines":[5]}]}
        result=validate_proposals(registry,{"files":[file]})
        self.assertEqual(result["counts"],{"proposal_anchor_matched":1})
        self.assertFalse(result["rows"][0]["rename_authorized"])
        file["identifiers"].append({"name":"readRows","declaration_candidate_lines":[6]})
        self.assertEqual(validate_proposals(registry,{"files":[file]})["counts"],{"review_required":1})
        file["sha256"]="changed"
        self.assertIn("source_hash_changed",validate_proposals(registry,{"files":[file]})["rows"][0]["reasons"])


if __name__=="__main__":
    unittest.main()
