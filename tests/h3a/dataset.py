"""G-H3a-B5 R01/R02/R06: genealogy on real writer output.

The official fictive dataset (tools/pakket/testdata.sql, tools/testdata/maak.sh) forms its lots through the
API, so every contract lot carries a snapshot, frozen limits and measurement sources exactly as the real
writer (work_request_form_lot_contract, work_request_lot_formation_limits) wrote them. This script reads all
of them, then changes one real lot at a time inside a savepoint and checks the complete section vector under
an unscoped and a product-scoped grant, with the legacy reader. Fictive data only.

Usage: python3 tests/h3a/dataset.py "<dsn of a database loaded like tests/test_schermen.sh testdata()>"
"""
import json
import sys

import psycopg
from psycopg.types.json import Json

DSN = sys.argv[1]
POSITIVE = {"current_members": "recorded", "formation": "recorded", "frozen_members": "recorded",
            "original_norm_release": "recorded", "contract": "recorded",
            "legacy_membership_reconciliation": "not_applicable", "registrations": "recorded",
            "rework_orders": "recorded", "batch_decisions": "recorded"}
CONTRADICTION = dict(POSITIVE, formation="inconsistent", frozen_members="inconsistent", contract="inconsistent",
                     registrations="inconsistent", rework_orders="inconsistent", batch_decisions="inconsistent")
failures = 0


def check(label, ok, detail=""):
    global failures
    print(("PASS " if ok else "FAIL ") + label + ("" if ok else "  " + str(detail)[:300]))
    failures += 0 if ok else 1


db = psycopg.connect(DSN, options="-c search_path=fabriek")
user = db.execute("SELECT id FROM gebruiker WHERE gebruikersnaam='kwaliteit1'").fetchone()[0]


def val(sql, params=()):
    return db.execute(sql, params).fetchone()[0]


def read(number):
    db.execute("SET LOCAL ROLE mes_app")
    proof = val("SELECT session_proof FROM execution_session_login('kwaliteit1','demo',NULL)")
    db.execute("SELECT execution_bind_transaction(%s,%s)", (proof, user))
    result = (val("SELECT lot_genealogy_read(%s)", (number,)), val("SELECT lot_control_recipe_read(%s)", (number,)))
    db.execute("RESET ROLE")
    return result


def vector(projection):
    return None if projection is None else {k: v["status"] for k, v in projection["sections"].items()}


def normalized(pair):
    return json.dumps([{k: v for k, v in (x or {}).items() if k != "read_at"} if isinstance(x, dict) else x for x in pair],
                      sort_keys=True, default=str)


import os
FULL_ONLY = os.environ.get("H3A_FULL_ONLY") == "1"   # discrimination runs on slow old readers: one read per case
ONLY = os.environ.get("H3A_CASES", "")                 # substring filter on case labels


def both(number, product):
    """(unscoped read, product-scoped read) of one lot."""
    full = read(number)
    if FULL_ONLY:
        return full, full
    db.execute("SAVEPOINT scoped")
    db.execute("SET LOCAL session_replication_role=replica")
    db.execute("UPDATE authorization_grant SET product_id=%s WHERE user_id=%s", (product, user))
    db.execute("SET LOCAL session_replication_role=origin")
    scoped = read(number)
    db.execute("ROLLBACK TO scoped")
    return full, scoped


with db.transaction():
    lots = db.execute("""SELECT l.lotnummer FROM lot l JOIN lot_contract_snapshot s ON s.lot_id=l.id
        WHERE l.direct_product_id IS NULL ORDER BY 1""").fetchall()
    vectors = {}
    for (number,) in ([] if FULL_ONLY else lots):
        vectors[number] = vector(read(number)[0])
    # G-H3a-B6 F03: the fixed official dataset: exactly 135 contract lots (134 plus SCN-NIVEAU, D200) covering all four limit kinds.
    kinds = {r[0] for r in db.execute("""SELECT x->>'basis'||CASE WHEN (x->>'deferred')::boolean THEN ':deferred'
        WHEN x->>'basis'='measured_mass' THEN ':summed' ELSE '' END FROM lot_contract_snapshot s
        CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,formation_limits}') x
        WHERE NOT EXISTS (SELECT 1 FROM lot l WHERE l.id=s.lot_id AND l.direct_product_id IS NOT NULL)""")}
    check("F03 fixture: 135 real contract lots with fixed, batch_count, summed and deferred measured limits",
          len(lots) == 135 and kinds == {"fixed", "batch_count", "measured_mass:summed", "measured_mass:deferred"}, (len(lots), kinds))
    check(f"R02 all {len(lots)} real contract lots read with the complete positive vector",
          FULL_ONLY or (len(lots) > 0 and all(v == POSITIVE for v in vectors.values())),
          [n for n, v in vectors.items() if v != POSITIVE][:5])
    # D199: a lot without batches has no composition; it has its own passport and never a made-up genealogy here.
    direct = [n for (n,) in db.execute("SELECT lotnummer FROM lot WHERE direct_product_id IS NOT NULL ORDER BY 1").fetchall()]
    check("D199 lots without batches: no composition reading, legacy reader included",
          len(direct) == 3 and all(x is None for n in direct for x in read(n)), direct)
    # A real lot with a summed measured limit and at least two distinct sources.
    number, lot, product, rule = db.execute("""SELECT l.lotnummer,l.id,(s.evidence#>>'{candidate,source_evidence,product_id}')::uuid,x->>'rule_id'
        FROM lot l JOIN lot_contract_snapshot s ON s.lot_id=l.id
        CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,formation_limits}') x
        WHERE x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean AND jsonb_array_length(x->'sources')>=2
        ORDER BY 1 LIMIT 1""").fetchone()
    full, scoped = both(number, product)
    check(f"R06 {number}: identical complete reading under unscoped and product-scoped grant, legacy reader included",
          vector(full[0]) == POSITIVE and full[1] is not None and normalized(full) == normalized(scoped))
    limits = val("SELECT evidence#>'{candidate,formation_limits}' FROM lot_contract_snapshot WHERE lot_id=%s", (lot,))
    index = next(i for i, x in enumerate(limits) if x["rule_id"] == rule)
    sources = limits[index]["sources"]
    source = sources[0]
    other_lot_source = db.execute("""SELECT x FROM lot_contract_snapshot s CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,formation_limits}') l
        CROSS JOIN jsonb_array_elements(l->'sources') x WHERE s.lot_id<>%s AND (s.evidence#>>'{candidate,source_evidence,product_id}')::uuid=%s
        LIMIT 1""", (lot, product)).fetchone()[0]

    def frozen(change, copy_change=None):
        """SQL that writes changed limits into both frozen copies (copy_change: only the scale_evidence copy)."""
        new = json.loads(json.dumps(limits))
        change(new)
        copy = json.loads(json.dumps(new))
        if copy_change:
            copy_change(copy)
        return ("""UPDATE lot_contract_snapshot SET evidence=jsonb_set(jsonb_set(evidence,'{candidate,formation_limits}',%s::jsonb),
                   '{candidate,scale_evidence,limits}',%s::jsonb) WHERE lot_id=%s""", (Json(new), Json(copy), lot))

    def at(field, value, i=0):
        def change(new):
            new[index]["sources"][i][field] = value
        return change

    attempt, value = source["attempt_id"], source["value_id"]
    later_attempt = ["""WITH r AS (INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(a)||jsonb_build_object(
            'id',gen_random_uuid(),'poging',a.poging+1,'gestart_op',a.afgerond_ontvangen_op,'gestart_ontvangen_op',a.afgerond_ontvangen_op))).*
            FROM stapregistratie a WHERE a.id=%s RETURNING id,(SELECT id FROM control_recipe_execution_link WHERE stapregistratie_id=%s) AS link),
          l AS (INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id)
            SELECT r.id,o.revision_id FROM r JOIN control_recipe_execution_link o ON o.id=r.link RETURNING id)
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id)
          SELECT l.id,o.control_recipe_step_id FROM l CROSS JOIN r JOIN control_recipe_execution_step o ON o.execution_link_id=r.link""",
                     (attempt, attempt)]
    other_field = ["""WITH v AS (INSERT INTO waarde SELECT (jsonb_populate_record(NULL::waarde,to_jsonb(x)||jsonb_build_object('id',gen_random_uuid(),
            'veld_id',(SELECT f.id FROM veld f WHERE f.id<>x.veld_id ORDER BY f.id LIMIT 1)))).* FROM waarde x WHERE x.id=%s RETURNING id)
        UPDATE lot_contract_snapshot s SET evidence=jsonb_set(jsonb_set(evidence,%s,to_jsonb((SELECT id::text FROM v))),%s,to_jsonb((SELECT id::text FROM v)))
        WHERE lot_id=%s""", (value, ["candidate", "formation_limits", str(index), "sources", "0", "value_id"],
                             ["candidate", "scale_evidence", "limits", str(index), "sources", "0", "value_id"], lot)]
    inspection_open = ["""INSERT INTO keuring(stapregistratie_id,status,aangemaakt_op,besloten_door,besloten_op)
        SELECT a.id,'vrijgegeven',a.afgerond_ontvangen_op,%s,s.measurement_cutoff+interval '1 minute'
        FROM stapregistratie a CROSS JOIN lot_contract_snapshot s WHERE a.id=%s AND s.lot_id=%s
        ON CONFLICT (stapregistratie_id) DO UPDATE SET status='vrijgegeven',aangemaakt_op=excluded.aangemaakt_op,
          besloten_door=excluded.besloten_door,besloten_op=excluded.besloten_op""", (user, attempt, lot)]
    rework_start = ["""INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object(
            'id',gen_random_uuid(),'herbewerking_start',true,'reden','Fictieve herbewerking','poging',r.poging+50,
            'control_recipe_step_id',NULL,'procedural_element_id',NULL,
            'gestart_op',coalesce(a.gestart_ontvangen_op,a.gestart_op)+interval '1 second',
            'gestart_ontvangen_op',coalesce(a.gestart_ontvangen_op,a.gestart_op)+interval '1 second'))).*
        FROM stapregistratie a JOIN stapregistratie r ON r.id=(SELECT x.id FROM stapregistratie x WHERE x.batch_id=a.batch_id
          AND x.processtap_id<>a.processtap_id AND x.lot_id IS NULL ORDER BY x.id LIMIT 1) WHERE a.id=%s""", (attempt,)]
    zero = ["UPDATE waarde SET gemeten=0 WHERE id=%s", (value,)]
    fixed_index = next((i for i, x in enumerate(limits) if x["basis"] == "fixed"), None)

    cases = [
        # (label, statements, expectation): "contradiction" = 200 with the exact vector, legacy 404, both grants identical;
        # "missing" = identical 404 on both readers under both grants.
        ("R02 rule identity not a scale rule of the frozen version", [frozen(lambda n: n[index].update(rule_id="00000000-0000-4000-8000-000000000001"))], "contradiction"),
        ("R02 the same rule frozen twice", [frozen(lambda n: n[(index + 1) % len(n)].update(rule_id=rule))], "contradiction"),
        ("R02 limit category differs from its rule", [frozen(lambda n: n[index].update(category="fictive"))], "contradiction"),
        ("R02 value of another field on the same attempt", [other_field], "contradiction"),
        ("R02 later attempt of the occurrence before the cutoff", [later_attempt], "contradiction"),
        ("R02 inspection of the attempt still open at the cutoff", [inspection_open], "contradiction"),
        ("R02 rework start between attempt and cutoff", [rework_start], "contradiction"),
        ("R02 non-positive measurement", [zero, frozen(at("measured", 0))], "contradiction"),
        ("R02 frozen receipt time differs from the value", [frozen(at("received_at", "2001-01-01T00:00:00+00:00"))], "contradiction"),
        ("R02 frozen cutoffs differ", [("""UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,scale_evidence,cutoff}',
            to_jsonb(measurement_cutoff-interval '1 second')) WHERE lot_id=%s""", (lot,))], "contradiction"),
        ("R02 resolvable extra source of another lot (same product)", [frozen(lambda n: n[index]["sources"].append(other_lot_source))], "contradiction"),
        ("R02 duplicate source instead of a participant", [frozen(lambda n: n[index]["sources"].__setitem__(1, n[index]["sources"][0]))], "contradiction"),
        ("R02 fewer sources than participants", [frozen(lambda n: n[index]["sources"].pop())], "missing"),
        ("R02 unknown value", [frozen(at("value_id", "00000000-0000-4000-8000-000000000002"))], "missing"),
        # R01: the requirement survives the loss of snapshot, applications, attempts, parent, activation and claim.
        ("R01 contract lot without snapshot, applications, attempts, parent and activation; request still claims it",
         [("""WITH t AS (DELETE FROM lot_contract_attempt WHERE application_id IN (SELECT id FROM lot_contract_application WHERE lot_id=%s) RETURNING 1),
                 a AS (DELETE FROM lot_contract_application WHERE lot_id=%s RETURNING 1),
                 s AS (DELETE FROM lot_contract_snapshot WHERE lot_id=%s RETURNING work_request_id),
                 act AS (DELETE FROM work_request_lot_activation WHERE work_request_id IN (SELECT work_request_id FROM s) RETURNING 1)
            DELETE FROM lot_control_recipe WHERE lot_id=%s""", (lot, lot, lot, lot))], "missing"),
        ("R01 the same, and no request claims the lot (only the members' job release remains)",
         [("""WITH t AS (DELETE FROM lot_contract_attempt WHERE application_id IN (SELECT id FROM lot_contract_application WHERE lot_id=%s) RETURNING 1),
                 a AS (DELETE FROM lot_contract_application WHERE lot_id=%s RETURNING 1),
                 s AS (DELETE FROM lot_contract_snapshot WHERE lot_id=%s RETURNING work_request_id),
                 act AS (DELETE FROM work_request_lot_activation WHERE work_request_id IN (SELECT work_request_id FROM s) RETURNING 1),
                 f AS (DELETE FROM lot_control_recipe WHERE lot_id=%s RETURNING 1)
            UPDATE work_request SET lot_id=NULL,status='planned' WHERE lot_id=%s""", (lot, lot, lot, lot, lot))], "missing"),
    ]
    assert fixed_index is not None, "F03: the fixed-limit negative is mandatory"
    cases.append(("R02 measured sources on a fixed limit", [frozen(lambda n: n[fixed_index].update(sources=sources))], "contradiction"))
    # G-H3a-B6 F01: frozen scale rules field by field, limit unit, executed snapshot step, parameter context, NULL time.
    rule_position = val("""SELECT p-1 FROM lot_contract_snapshot s CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,scale_rules}')
        WITH ORDINALITY r(x,p) WHERE s.lot_id=%s AND x->>'id'=%s""", (lot, rule))
    def scale_rule(field, value):
        return ("""UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,%s,to_jsonb(%s::text)) WHERE lot_id=%s""",
                (["candidate", "scale_rules", str(rule_position), field], value, lot))
    link_step = ["""UPDATE control_recipe_execution_step e SET control_recipe_step_id=(SELECT o.id FROM control_recipe_step o
            WHERE o.revision_id=l.revision_id AND o.id<>e.control_recipe_step_id ORDER BY o.id LIMIT 1)
        FROM control_recipe_execution_link l WHERE l.id=e.execution_link_id AND l.stapregistratie_id=%s""", (attempt,)]
    cp_context = lambda column, value: [f"""UPDATE control_recipe_parameter cp SET {column}={value}
        FROM recipe_lot_parameter_scale r, control_recipe_execution_link l
        WHERE r.id=%s AND cp.recipe_parameter_id=r.mass_parameter_id AND l.stapregistratie_id=%s AND cp.revision_id=l.revision_id""", (rule, attempt)]
    other_unit = val("SELECT id::text FROM measurement_unit WHERE id<>(SELECT mass_unit_id FROM recipe_lot_parameter_scale WHERE id=%s) ORDER BY id LIMIT 1", (rule,))
    cases += [
        ("F01 frozen scale rule with another mass unit", [scale_rule("mass_unit_id", other_unit)], "contradiction"),
        ("F01 frozen scale rule with another aggregation", [scale_rule("aggregation", "single_lot_attempt")], "contradiction"),
        ("F01 frozen scale rule with another parameter", [scale_rule("parameter_id", "00000000-0000-4000-8000-000000000003")], "contradiction"),
        ("F01 measured limit with another unit", [frozen(lambda n: n[index].update(unit_id=other_unit))], "contradiction"),
        ("F01 source attempt executed on another snapshot step", [link_step], "contradiction"),
        ("F01 control recipe parameter with another unit text", [cp_context("unit", "'fictief'")], "contradiction"),
        ("F01 control recipe parameter on another field step", [cp_context("veld_processtap_id",
            "(SELECT id FROM processtap WHERE id<>cp.veld_processtap_id ORDER BY id LIMIT 1)")], "contradiction"),
        ("F01 source attempt without receipt time", [("UPDATE stapregistratie SET afgerond_ontvangen_op=NULL WHERE id=%s", (attempt,))], "contradiction"),
    ]
    # G-H3a-B7 F01: the frozen rule is the writer's row exactly, key set included. The fixed rule's nullable
    # fields are explicit nulls in the writer's output; a missing key or an extra key is a different row.
    fixed_rule = limits[fixed_index]["rule_id"]
    fixed_position = val("""SELECT p-1 FROM lot_contract_snapshot s CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,scale_rules}')
        WITH ORDINALITY r(x,p) WHERE s.lot_id=%s AND x->>'id'=%s AND x->'reference_mass'='null'::jsonb AND x->'mass_unit_id'='null'::jsonb""", (lot, fixed_rule))
    assert fixed_position is not None, "B7 F01: the fixed rule is frozen with explicit null fields"
    drop_key = lambda position, key: ("""UPDATE lot_contract_snapshot SET evidence=evidence #- %s WHERE lot_id=%s""",
                                      (["candidate", "scale_rules", str(position), key], lot))
    cases += [
        ("B7 F01 fixed rule frozen without its null reference_mass key", [drop_key(fixed_position, "reference_mass")], "contradiction"),
        ("B7 F01 fixed rule frozen without its null mass_unit_id key", [drop_key(fixed_position, "mass_unit_id")], "contradiction"),
        ("B7 F01 frozen measured rule with an extra key", [("""UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,%s,'"fictief"')
            WHERE lot_id=%s""", (["candidate", "scale_rules", str(rule_position), "note"], lot))], "contradiction"),
    ]
    for label, statements, expected in cases:
        if ONLY and ONLY not in label:
            continue
        db.execute("SAVEPOINT h3a_case")
        try:
            db.execute("SET LOCAL session_replication_role=replica")
            for sql, params in statements:
                assert db.execute(sql, params).rowcount > 0, label
            db.execute("SET LOCAL session_replication_role=origin")
            full, scoped = both(number, product)
            if expected == "missing":
                check(f"{label}: identical 404 on both readers, both grants", full == (None, None) and scoped == (None, None),
                      (vector(full[0]), vector(scoped[0])))
            else:
                check(f"{label}: exact contradiction vector, legacy reader 404, both grants identical",
                      vector(full[0]) == CONTRADICTION and full[1] is None
                      and all(full[0]["sections"][k]["data"] is None for k, v in CONTRADICTION.items() if v == "inconsistent")
                      and normalized(full) == normalized(scoped), (vector(full[0]), vector(scoped[0])))
        finally:
            db.execute("ROLLBACK TO h3a_case")
    raise psycopg.Rollback()  # fictive changes and reads never persist

print(f"{'FAIL' if failures else 'PASS'} H3a dataset: {failures} failure(s)")
sys.exit(1 if failures else 0)
