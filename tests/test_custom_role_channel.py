"""Isolated K3 lifecycle and ACL checks. Pass a new fictitious DB DSN explicitly."""
import sys
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import psycopg
from psycopg import sql
from psycopg.types.json import Jsonb


ROOT = Path(__file__).resolve().parents[1]
DEMO = "demo"


def scalar(conn, statement, params=()):
    return conn.execute(statement, params).fetchone()[0]


def check(label, condition):
    if not condition:
        raise AssertionError(label)
    print(f"OK {label}", flush=True)


def refuses(label, action, code):
    try:
        action()
    except psycopg.Error as error:
        check(label, error.sqlstate == code)
        return
    raise AssertionError(label)


def command(conn, operation, payload, command_id=None, password=DEMO):
    return scalar(conn, "SELECT fabriek.custom_role_channel_command(%s,%s,%s,%s)",
                  (command_id or uuid.uuid4(), operation, Jsonb({"reason": "Fictieve K3-proef", **payload}), password))


def run(dsn):
    logins = ["k3_test_" + uuid.uuid4().hex for _ in range(2)]
    with psycopg.connect(dsn, autocommit=True) as db:
        for path in ("db/schema.sql", "db/seed_config.sql", "db/seed_accounts_demo.sql", "db/rechten.sql"):
            db.execute((ROOT / path).read_text())
        baseline = db.execute("SELECT id,role_code,revoked_at FROM fabriek.authorization_grant ORDER BY id").fetchall()
        try:
            for index, name in enumerate(logins):
                account = ("mes.security.a", "mes.security.b")[index]
                db.execute(sql.SQL("CREATE ROLE {} LOGIN INHERIT").format(sql.Identifier(name)))
                db.execute(sql.SQL("GRANT mes_security_channel TO {}").format(sql.Identifier(name)))
                db.execute("""SELECT fabriek.authorization_channel_bind(%s,id,'Fictieve K3-proef')
                  FROM fabriek.gebruiker WHERE gebruikersnaam=%s""", (name, account))
            with psycopg.connect(dsn, user=logins[0], autocommit=True) as maker, \
                 psycopg.connect(dsn, user=logins[1], autocommit=True) as reviewer, \
                 psycopg.connect(dsn, user="mes_app", autocommit=True) as app:
                overview = "SELECT fabriek.custom_role_channel_overview()"
                refuses("K3 standaard uitgeschakeld", lambda: scalar(maker, overview), "55000")
                refuses("K3 normale app heeft geen EXECUTE", lambda: scalar(app, overview), "42501")
                refuses("K3 geen directe persoonlijke tabeltoegang",
                        lambda: scalar(maker, "SELECT count(*) FROM fabriek.custom_role_command"), "42501")
                db.execute("INSERT INTO fabriek.custom_role_test_channel VALUES(true)")
                target = str(scalar(db, """INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash,wachtwoord_wijzigen)
                    VALUES('fictieve-k3-ontvanger','analist',fabriek.wachtwoord_hash('fictief-k3'),false) RETURNING id"""))
                product = str(scalar(db, "SELECT id FROM fabriek.product WHERE code='PRD-A'"))

                custom = {"domain": "operations", "label": "Fictieve leesrol", "permissions": ["execution.read"]}
                refuses("K3 geweigerde domeinmenging", lambda: command(maker, "role_submit",
                    {**custom, "permissions": ["execution.read", "authorization.approve"]}), "42501")
                check("K3 fout wachtwoord bewaart geen rol", command(maker, "role_submit", custom, password="fictief-fout")["status"] == "denied")
                first_id = uuid.uuid4()
                first = command(maker, "role_submit", custom, first_id)
                check("K3 exact verzoek herhaald", command(maker, "role_submit", custom, first_id) == first)
                refuses("K3 ander verzoek onder hetzelfde ID",
                        lambda: command(maker, "role_submit", {**custom, "label": "Andere rol"}, first_id), "55000")
                version = first["version_id"]
                refuses("K3 geen zelfgoedkeuring", lambda: command(maker, "role_decide",
                    {"version_id": version, "approve": True}), "42501")
                check("K3 onafhankelijk geactiveerd", command(reviewer, "role_decide",
                    {"version_id": version, "approve": True})["status"] == "active")
                check("K3 oude vaste grants bleven gelijk",
                      db.execute("SELECT id,role_code,revoked_at FROM fabriek.authorization_grant ORDER BY id").fetchall() == baseline)
                role = scalar(db, "SELECT role_code FROM fabriek.custom_role_version WHERE id=%s", (version,))
                refuses("K3 oude CLI kan geen custom grant indienen", lambda: maker.execute(
                    "SELECT * FROM fabriek.authorization_channel_submit(%s,%s,NULL,%s,NULL,now(),NULL,'Fictief',%s)",
                    (target, role, product, DEMO)), "55000")
                grant_spec = {"version_id": version, "user_id": target, "product_id": product,
                              "valid_from": "2020-01-01T00:00:00Z"}
                accepted = command(maker, "grant_submit", grant_spec)
                refuses("K3 oude CLI kan geen custom grant besluiten", lambda: reviewer.execute(
                    "SELECT * FROM fabriek.authorization_channel_decide(%s,true,'Fictief',%s)",
                    (accepted["request_id"], DEMO)), "55000")
                grant = command(reviewer, "grant_decide", {"request_id": accepted["request_id"], "approve": True})["grant_id"]
                check("K3 productscope is effectief zonder andere grant",
                      scalar(db, "SELECT fabriek.authorization_permits(%s,'execution.read',NULL,%s,NULL)", (target, product))
                      and not scalar(db, "SELECT fabriek.authorization_permits(%s,'execution.read',NULL,NULL,NULL)", (target,)))
                pending = command(maker, "grant_submit", grant_spec)
                db.execute("UPDATE fabriek.gebruiker SET actief=false WHERE id=%s", (target,))
                refuses("K3 gedeactiveerd doel kan geen grant krijgen", lambda: command(reviewer, "grant_decide",
                    {"request_id": pending["request_id"], "approve": True}), "P0001")
                db.execute("UPDATE fabriek.gebruiker SET actief=true WHERE id=%s", (target,))
                replacement = command(maker, "role_submit",
                    {**custom, "family_id": first["family_id"], "previous_id": version, "permissions": ["execution.start"]})
                new_version = replacement["version_id"]
                check("K3 opvolger activeert en faseert voorganger uit", command(reviewer, "role_decide",
                      {"version_id": new_version, "approve": True})["status"] == "active")
                refuses("K3 lopende goedkeuring na retirement geweigerd", lambda: command(reviewer, "grant_decide",
                    {"request_id": pending["request_id"], "approve": True}), "55000")
                check("K3 afwijzing na retirement blijft mogelijk", command(reviewer, "grant_decide",
                    {"request_id": pending["request_id"], "approve": False})["grant_id"] is None)
                check("K3 bestaande grant blijft effectief bij uitfasering",
                      scalar(db, "SELECT revoked_at IS NULL FROM fabriek.authorization_grant WHERE id=%s", (grant,)))
                replacing = command(maker, "grant_submit", {**grant_spec, "version_id": new_version, "replaces": grant})
                db.execute(sql.SQL("ALTER TABLE fabriek.authorization_grant ADD CONSTRAINT k3_test_failure CHECK (role_code <> {})").format(
                    sql.Literal("custom_" + new_version.replace("-", ""))))
                try:
                    refuses("K3 fout na intrekking rolt gehele replacement terug", lambda: command(reviewer, "grant_decide",
                        {"request_id": replacing["request_id"], "approve": True}), "23514")
                    check("K3 oude grant hersteld", scalar(db,
                        "SELECT revoked_at IS NULL FROM fabriek.authorization_grant WHERE id=%s", (grant,)))
                finally:
                    db.execute("ALTER TABLE fabriek.authorization_grant DROP CONSTRAINT k3_test_failure")
                new_grant = command(reviewer, "grant_decide", {"request_id": replacing["request_id"], "approve": True})["grant_id"]
                check("K3 vervangt exacte grant atomair", scalar(db, """
                    SELECT a.revoked_at IS NOT NULL AND b.revoked_at IS NULL AND a.product_id=b.product_id AND a.user_id=b.user_id
                    FROM fabriek.authorization_grant a,fabriek.authorization_grant b WHERE a.id=%s AND b.id=%s
                    """, (grant, new_grant)))
                race = command(maker, "grant_submit", {**grant_spec, "version_id": new_version})
                with psycopg.connect(dsn, user=logins[1], autocommit=True) as second, ThreadPoolExecutor(2) as pool:
                    retirement = pool.submit(command, reviewer, "role_retire", {"version_id": new_version})
                    approval = pool.submit(command, second, "grant_decide", {"request_id": race["request_id"], "approve": True})
                    check("K3 retirement commit gelukt", retirement.result()["status"] == "retired")
                    try:
                        result = approval.result()
                        check("K3 concurrent besluit dat eerst won is duurzaam", result["grant_id"] is not None)
                    except psycopg.Error as error:
                        check("K3 concurrent besluit na retirement faalt gesloten", error.sqlstate == "55000")
                db.execute((ROOT / "db/rechten.sql").read_text())
                check("K3 ACL-herinstallatie behoudt persoonlijke bediening", scalar(reviewer, overview)["actor"] == "mes.security.b")
                check("K3 intrekking werkt ook na retirement", command(reviewer, "grant_revoke",
                    {"grant_id": new_grant})["status"] == "revoked")
                db.execute("SELECT fabriek.authorization_channel_unbind(%s,'Fictieve intrekking van binding')", (logins[1],))
                refuses("K3 ingetrokken binding geeft geen toegang op open verbinding", lambda: scalar(reviewer, overview), "P0001")
        finally:
            for name in logins:
                db.execute(sql.SQL("DROP ROLE IF EXISTS {}").format(sql.Identifier(name)))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Gebruik: python3 tests/test_custom_role_channel.py '<DSN van nieuwe fictieve database>'")
    run(sys.argv[1])
