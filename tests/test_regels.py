"""Test de regels van datamodel v1 tegen een lege database met fictieve configuratie.

Gebruik:  python3 tests/test_regels.py "host=/tmp port=5433 user=postgres dbname=batchgui"
Het script laadt schema.sql, seed_config.sql en seed_accounts_demo.sql opnieuw, dus de database wordt leeggemaakt.
"""
import argparse
import os
import json
import pathlib
import sys

from db_security_group import run_db_security
from db_authorization_group import run_db_authorization
from db_production_fixture import production_fixture
from db_stabilization_group import run_db_stabilization

import datetime as dt
import psycopg
from psycopg.types.json import Json

DEFAULT_DSN = "host=/tmp port=5433 user=postgres dbname=batchgui"
DSN = DEFAULT_DSN
ROOT = pathlib.Path(__file__).resolve().parent.parent

resultaten = []


def check(naam, ok, detail=""):
    resultaten.append((naam, ok, detail))
    print(("  OK   " if ok else "  FOUT ") + naam + (f"  [{detail}]" if detail and not ok else ""))


def main(group="full"):
    if group not in ("full", "db-security", "db-authorization", "db-batch-lot", "db-master-recipe", "db-resources", "db-planning-release", "db-control-execution"):
        raise ValueError("Unknown database regression group")
    resultaten.clear()
    with psycopg.connect(DSN, autocommit=True) as c:
        c.execute((ROOT / "db/schema.sql").read_text())
        c.execute((ROOT / "db/seed_config.sql").read_text())
        check("W46-03-A geen automatische middelengrants vóór demo-bootstrap",
              c.execute("SELECT count(*) FROM fabriek.authorization_grant WHERE role_code IN ('resource_catalog_manager','resource_status_manager','resource_status_reader','resource_scope_administrator')").fetchone()[0]==0)
        c.execute((ROOT / "db/seed_accounts_demo.sql").read_text())
        check("W46-03-A uitsluitend expliciete globale demo-middelengrants",
              c.execute("""SELECT u.gebruikersnaam, a.role_code, a.area_code, a.product_id, a.equipment_code, a.valid_until, a.revoked_at
                           FROM fabriek.authorization_grant a JOIN fabriek.gebruiker u ON u.id=a.user_id
                           WHERE a.role_code IN ('resource_catalog_manager','resource_status_manager','resource_status_reader','resource_scope_administrator')
                           ORDER BY u.gebruikersnaam,a.role_code""").fetchall()==[
                  ('mes.maintenance','resource_catalog_manager',None,None,None,None,None),
                  ('mes.maintenance','resource_status_manager',None,None,None,None,None),
                  ('mes.security.a','resource_scope_administrator',None,None,None,None,None)])

    con = psycopg.connect(DSN, autocommit=True)
    con.execute("SET search_path = fabriek")
    # De meeste regels hieronder zijn van vóór de keuring (#64): daar meet de operator alles. De keuring zelf staat onderaan.
    con.execute("UPDATE veld SET gemeten_door = 'productie' WHERE processtap_id IN (SELECT id FROM processtap WHERE soort = 'proces')")

    def one(sql, p=()):
        return (con.execute(sql, p) if p else con.execute(sql)).fetchone()

    def val(sql, p=()):
        return one(sql, p)[0]

    def faalt(naam, sql, p=(), bevat="", sqlstate=None):
        try:
            con.execute(sql, p) if p else con.execute(sql)
        except psycopg.Error as e:
            msg = str(e).splitlines()[0]
            check(naam, bevat.lower() in msg.lower() and (sqlstate is None or e.sqlstate == sqlstate), msg)
            return
        check(naam, False, "geen foutmelding")

    con.execute((ROOT / "db/rechten.sql").read_text())
    run_db_security(con, one, val, faalt, check, ROOT)
    rechten_sql = (ROOT / "db/rechten.sql").read_text()
    if group == "db-security":
        con.close()
        return report_results()
    run_db_authorization(con, one, val, faalt, check, ROOT, rechten_sql)
    if group == "db-authorization":
        con.close()
        return report_results()

    (pc, op, pl, op_account, kw, mes_corrector, mes_quality_decider,
     bh, veld, soort, stap_gs, vul_in, doorloop, nieuwe_batch) = production_fixture(con, val)

    print("\nBatchstappen")
    b = [nieuwe_batch(f"B-2026-000{i}") for i in range(1, 7)]
    faalt("Batchnummer moet het formaat B-JJJJ-nnnn hebben",
          "INSERT INTO batch (batchnummer) VALUES ('batch 7')", bevat="check")
    faalt("PS2 kan niet voor PS1", "SELECT start_stap('PS2', %s, NULL, %s, %s)", (b[0], pc, op), "PS1 moet eerst afgerond")
    faalt("Lotstap kan niet per batch", "SELECT start_stap('PS17', %s, NULL, %s, %s)", (b[0], pc, op), "per lot")

    reg = val("SELECT start_stap('PS1', %s, NULL, %s, %s)", (b[0], pc, op))
    faalt("Zelfde stap twee keer open", "SELECT start_stap('PS1', %s, NULL, %s, %s)", (b[0], pc, op), "staat nog open")
    faalt("Dubbel starten zegt wie startte, waar en wanneer (#55)", "SELECT start_stap('PS1', %s, NULL, %s, %s)", (b[0], pc, op),
          "gestart door Operator A op PC-01 om ")
    faalt("Afronden zonder verplichte velden en grondstof", "SELECT rond_stap_af(%s)", (reg,), "Nog niet ingevuld: S1.1, S1.2, grondstof GS-A")
    gs = {c: i for c, i in con.execute("SELECT code, id FROM grondstof")}
    faalt("Grondstof die niet bij de stap hoort",
          "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, ingevoerd_door) VALUES (%s,%s,'P-1',%s)",
          (reg, gs["GS-B"], op), "hoort niet bij deze stap")
    faalt("Partijnummer mag niet leeg zijn",
          "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, ingevoerd_door) VALUES (%s,%s,'  ',%s)",
          (reg, gs["GS-A"], op), "check")
    faalt("Procesparameter zonder setting",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,81,%s)",
          (reg, veld["S1.1"], op), "setting is verplicht")
    faalt("Veld van een andere stap",
          "INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)",
          (reg, veld["S2.1"], op), "hoort niet bij deze stap")
    vul_in(reg, 1, {"S1.1": (80, 86.0)})
    check("Markering: 86 bij setting 80 (tol 5) = buiten tolerantie",
          val("SELECT markering FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s", (reg, veld["S1.1"])) == "buiten_tolerantie")
    con.execute("SELECT rond_stap_af(%s)", (reg,))
    check("Zonder naam: afgerond door wie startte, op dezelfde pc (#55)",
          con.execute("SELECT afgerond_door = operator_id AND afgerond_pc_id = pc_id FROM stapregistratie WHERE id = %s", (reg,)).fetchone()[0])
    faalt("Waarde toevoegen na afronden",
          "INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)",
          (reg, veld["S1.1"], op), "al afgerond")
    faalt("Grondstof toevoegen na afronden",
          "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, ingevoerd_door) VALUES (%s,%s,'P-2',%s)",
          (reg, gs["GS-A"], op), "al afgerond")
    gid = val("SELECT id FROM grondstof_gebruik WHERE stapregistratie_id = %s", (reg,))
    faalt("Grondstofregel wijzigen kan niet", "UPDATE grondstof_gebruik SET partij = 'X' WHERE id = %s", (gid,), "niet gewijzigd")
    faalt("Correctie van een grondstof door kwaliteit kan niet",
          "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, vervangt_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,'P-3',%s,'tikfout',%s)",
          (reg, gs["GS-A"], gid, kw), "MES-correctiebevoegdheid")
    faalt("D101 oude ploegleider zonder MES-grant corrigeert geen grondstof",
          "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, vervangt_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,'P-3',%s,'tikfout',%s)",
          (reg, gs["GS-A"], gid, pl), "MES-correctiebevoegdheid")
    con.execute("UPDATE gebruiker SET rol='pending' WHERE id=%s", (mes_corrector,))
    con.execute("INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, vervangt_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,'P-3',%s,'tikfout',%s)",
                (reg, gs["GS-A"], gid, mes_corrector))
    check("Correctie door ploegleider: actuele partij is P-3",
          val("SELECT partij FROM grondstof_gebruik_actueel WHERE stapregistratie_id = %s", (reg,)) == "P-3")
    faalt("PS1 herhalen zonder herbewerking", "SELECT start_stap('PS1', %s, NULL, %s, %s)", (b[0], pc, op), "al doorlopen")

    doorloop(b[0], 2, 15)
    for x in b[1:3]:
        doorloop(x)
    # Batch 4 met een afwijkend gewicht en druk in PS3.
    doorloop(b[3], 1, 2)
    reg = val("SELECT start_stap('PS3', %s, NULL, %s, %s)", (b[3], pc, op))
    vul_in(reg, 3, {"S3.2": (None, 452), "S3.3": (5, 5.6)})
    con.execute("SELECT rond_stap_af(%s)", (reg,))
    check("Markering: gewicht 452 kg (max 440) = buiten grens",
          val("SELECT markering FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s", (reg, veld["S3.2"])) == "buiten_grens")
    check("Markering: druk 5,6 bij setting 5 (tol 10%) = buiten tolerantie",
          val("SELECT markering FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s", (reg, veld["S3.3"])) == "buiten_tolerantie")
    doorloop(b[3], 4, 14)  # PS15 nog niet gedaan

    print("\nLot samenstellen (PS16)")
    faalt("Lot met 3 batches", "SELECT maak_lot('L-2026-0001', %s, %s, %s)", (b[:3], pc, op), "precies 4")
    faalt("Lot met batch die PS15 nog niet afrondde",
          "SELECT maak_lot('L-2026-0001', %s, %s, %s)", (b[:4], pc, op), "B-2026-0004: PS15 niet afgerond")

    print("\nAfkeur")
    doorloop(b[4], 1, 15)
    faalt("Operator-account mag geen besluit vastleggen",
          "INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','twijfel',%s)",
          (b[4], op_account), "MES-blokkeerbevoegdheid")
    faalt("D101 oude kwaliteitsrol zonder grant mag geen batch blokkeren",
          "INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door) VALUES (%s,'in_beoordeling','test',%s)",
          (b[4],kw),"MES-blokkeerbevoegdheid")
    faalt("Keurresultaat zonder eerst in beoordeling",
          "INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'afgekeurd','x',%s)",
          (b[4], mes_quality_decider), "in beoordeling")
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','kleur wijkt af',%s)", (b[4], mes_corrector))
    faalt("Batch in beoordeling kan niet in een lot",
          "SELECT maak_lot('L-2026-0001', %s, %s, %s)", ([b[0], b[1], b[2], b[4]], pc, op), "status in_beoordeling")
    faalt("Ploegleider mag geen keurresultaat invoeren",
          "INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'afgekeurd','x',%s)",
          (b[4], mes_corrector), "MES-batchbeslisbevoegdheid")
    faalt("Beheerder mag geen keurresultaat invoeren",
          "INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'vrijgegeven','x',%s)",
          (b[4], bh), "MES-batchbeslisbevoegdheid")
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'afgekeurd','NOK: afvoeren',%s)", (b[4], mes_quality_decider))
    check("Afgekeurde batch heeft status afgekeurd", val("SELECT status FROM batch WHERE id=%s", (b[4],)) == "afgekeurd")
    faalt("Afgekeurde batch kan niet meer vrijgegeven worden",
          "INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'vrijgegeven','x',%s)",
          (b[4], mes_quality_decider), "geen besluit meer")
    # Kwaliteit mag ook in beoordeling zetten; OK geeft de batch weer vrij.
    doorloop(b[5], 1, 1)
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','steekproef',%s)", (b[5], mes_quality_decider))
    faalt("Batch in beoordeling kan niet naar de volgende stap", "SELECT start_stap('PS2', %s, NULL, %s, %s)", (b[5], pc, op), "in_beoordeling")
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'vrijgegeven','OK',%s)", (b[5], mes_quality_decider))
    check("Keurresultaat OK: batch weer in productie", val("SELECT status FROM batch WHERE id=%s", (b[5],)) == "in_productie")
    reg2 = val("SELECT start_stap('PS2', %s, NULL, %s, %s)", (b[5], pc, op))
    check("Na OK kan de batch door naar de volgende stap", reg2 is not None)
    # NOK terwijl PS2 open staat: die stap wordt afgebroken.
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','tweede steekproef',%s)", (b[5], mes_corrector))
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'afgekeurd','vervuild',%s)", (b[5], mes_quality_decider))
    st, reden, eind = one("SELECT status, reden, afgerond_op FROM stapregistratie WHERE id=%s", (reg2,))
    check("NOK sluit de open stap af als afgebroken", st == "afgebroken" and reden == "Batch afgekeurd: vervuild" and eind is not None, f"{st} {reden}")
    faalt("Afgebroken stap kan niet meer worden afgerond", "SELECT rond_stap_af(%s)", (reg2,), "al afgerond")
    faalt("Geen waarden in een afgebroken stap",
          "INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)",
          (reg2, veld["S2.1"], op), "al afgerond")
    check("Gegevens afgekeurde batch blijven bewaard",
          val("SELECT count(*) FROM stapregistratie WHERE batch_id=%s", (b[4],)) == 15)

    print("\nLot en lotstappen")
    doorloop(b[3], 15, 15)
    lot = val("SELECT maak_lot('L-2026-0001', %s, %s, %s)", (b[:4], pc, op))
    check("4 batches staan in het lot", val("SELECT count(*) FROM batch WHERE lot_id=%s AND status='in_lot'", (lot,)) == 4)
    faalt("Batch kan niet in een tweede lot",
          "SELECT maak_lot('L-2026-0002', %s, %s, %s)", ([b[0], b[1], b[2], b[5]], pc, op), "status in_lot")
    faalt("Batch in lot kan geen batchstap meer doen",
          "SELECT start_stap('PS15', %s, NULL, %s, %s)", (b[0], pc, op), "status in_lot")
    ps16 = val("SELECT r.id FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id WHERE r.lot_id=%s AND s.code='PS16'", (lot,))
    faalt("PS16 kan niet nog eens handmatig gestart worden",
          "SELECT start_stap('PS16', NULL, %s, %s, %s)", (lot, pc, op), "staat nog open")
    faalt("PS17 voordat PS16 is afgerond", "SELECT start_stap('PS17', NULL, %s, %s, %s)", (lot, pc, op), "PS16 moet eerst afgerond")
    vul_in(ps16, 16)
    con.execute("SELECT rond_stap_af(%s)", (ps16,))
    r17 = val("SELECT start_stap('PS17', NULL, %s, %s, %s)", (lot, pc, op)); vul_in(r17, 17); con.execute("SELECT rond_stap_af(%s)", (r17,))
    r18 = val("SELECT start_stap('PS18', NULL, %s, %s, %s)", (lot, pc, op)); vul_in(r18, 18, {"S18.3": (None, 5.1)}); con.execute("SELECT rond_stap_af(%s)", (r18,))
    check("Lot is gereed na PS18", val("SELECT status FROM lot WHERE id=%s", (lot,)) == "gereed")
    check("Vochtgehalte 5,1% (max 4,0) = buiten grens",
          val("SELECT markering FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s", (r18, veld["S18.3"])) == "buiten_grens")

    print("\nHerbewerking")
    faalt("PS18 herhalen zonder herbewerking", "SELECT start_stap('PS18', NULL, %s, %s, %s)", (lot, pc, op), "al doorlopen")
    faalt("Herbewerking zonder reden",
          "SELECT start_herbewerking(%s, 'PS17', '', %s, %s)", (lot, pc, op), "check")
    faalt("Herbewerking naar een batchstap", "SELECT start_herbewerking(%s, 'PS10', 'x', %s, %s)", (lot, pc, op), "lot-stap")
    faalt("Opdrachtloze herbewerking geweigerd","SELECT start_herbewerking(%s, 'PS17', 'te nat na verpakken', %s, %s)",(lot,pc,op),"Vooraf geregistreerde")
    check("Geweigerde herbewerking laat lot gereed",val("SELECT status FROM lot WHERE id=%s",(lot,))=="gereed")
    rework_approver = mes_quality_decider
    first_order = val("SELECT maak_herbewerking((SELECT lotnummer FROM lot WHERE id=%s),'PS17','te nat na verpakken',%s)",(lot,rework_approver))
    faalt("Afwijkende reden bij opdracht geweigerd","SELECT start_herbewerking(%s,'PS17','andere reden',%s,%s)",(lot,pc,op),"Vooraf geregistreerde")
    # De historische fictieve Operator A krijgt geen impliciete MES-rechten.
    faalt("Operator zonder actuele uitvoeringsbevoegdheid geweigerd",
          "SELECT start_herbewerking(%s,'PS17','te nat na verpakken',%s,%s)",(lot,pc,op),"uitvoeringsbevoegdheid")
    check("Geweigerde uitvoering consumeert opdracht niet",
          val("SELECT status FROM herbewerking WHERE id=%s",(first_order,))=="open")
    # Expliciete fixturegrant door eigenaar, uitsluitend voor deze fictieve test.
    rework_fixture_user = val("SELECT gebruiker_id FROM operator WHERE id=%s",(op,))
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(rework_fixture_user,))
    h17 = val("SELECT start_herbewerking(%s, 'PS17', 'te nat na verpakken', %s, %s)", (lot, pc, op))
    check("Vooraf bestaande opdracht gekoppeld",val("SELECT stapregistratie_id FROM herbewerking WHERE id=%s",(first_order,))==h17)
    check("Herbewerking zet het lot terug in productie", val("SELECT status FROM lot WHERE id=%s", (lot,)) == "in_productie")
    check("Herbewerking PS17 is poging 2", val("SELECT poging FROM stapregistratie WHERE id=%s", (h17,)) == 2)
    faalt("PS18 voordat herbewerkte PS17 is afgerond", "SELECT start_stap('PS18', NULL, %s, %s, %s)", (lot, pc, op), "PS17 moet eerst afgerond")
    vul_in(h17, 17, {"S17.1": (95, 94.2)}); con.execute("SELECT rond_stap_af(%s)", (h17,))
    h18 = val("SELECT start_stap('PS18', NULL, %s, %s, %s)", (lot, pc, op))
    check("Na herbewerking doorloopt het lot PS18 opnieuw (poging 2)", val("SELECT poging FROM stapregistratie WHERE id=%s", (h18,)) == 2)
    vul_in(h18, 18, {"S18.3": (None, 3.6)}); con.execute("SELECT rond_stap_af(%s)", (h18,))
    check("Na herbewerkte PS18 is het lot weer gereed", val("SELECT status FROM lot WHERE id=%s", (lot,)) == "gereed")

    print("\nCertificaat")
    faalt("Certificaat door een planner kan niet",
          "INSERT INTO certificaat (lot_id, inhoud, uitgegeven_door) VALUES (%s, '{}', (SELECT id FROM gebruiker WHERE gebruikersnaam = 'planner1'))",
          (lot,), "Alleen Kwaliteit")
    cid = val("INSERT INTO certificaat (lot_id, inhoud, uitgegeven_door) VALUES (%s, '{\"a\": 1}', %s) RETURNING id", (lot, kw))
    check("Certificaat door Kwaliteit voor een gereed lot", cid is not None)
    faalt("Certificaat wijzigen kan niet", "UPDATE certificaat SET inhoud = '{}' WHERE id = %s", (cid,), "niet gewijzigd")

    print("\nCorrecties")
    w_oud = val("SELECT id FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s", (h18, veld["S18.2"]))
    faalt("Waarde wijzigen kan niet", "UPDATE waarde SET gemeten = 1 WHERE id=%s", (w_oud,), "correctie")
    faalt("Stapregistratie verwijderen kan niet", "DELETE FROM stapregistratie WHERE id=%s", (h18,), "niet verwijderd")
    faalt("Operator-account mag niet corrigeren",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,1650,%s,'tikfout',%s)",
          (h18, veld["S18.2"], w_oud, op_account), "MES-correctiebevoegdheid")
    faalt("D101 oude beheerder zonder inhoudelijke MES-grant corrigeert niet",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,1650,%s,'tikfout',%s)",
          (h18, veld["S18.2"], w_oud, bh), "MES-correctiebevoegdheid")
    faalt("Correctie zonder reden",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,1650,%s,'',%s)",
          (h18, veld["S18.2"], w_oud, mes_corrector), "check")
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door) VALUES (%s,%s,1650,%s,'tikfout',%s)",
                (h18, veld["S18.2"], w_oud, mes_corrector))
    check("Actuele waarde is de correctie", val("SELECT gemeten FROM waarde_actueel WHERE stapregistratie_id=%s AND veld_id=%s", (h18, veld["S18.2"])) == 1650)
    check("Origineel blijft opvraagbaar", val("SELECT gemeten FROM waarde WHERE id=%s", (w_oud,)) == 1640)

    print("\nConfiguratie")
    faalt("Veldcode kan niet veranderen", "UPDATE veld SET code='S1.9' WHERE code='S1.1'", (), "mag niet veranderen")
    faalt("Veld verwijderen kan niet", "DELETE FROM veld WHERE code='S1.1'", (), "inactief")
    con.execute("SELECT set_config('fabriek.gebruiker', 'beheerder1', false)")
    con.execute("UPDATE veld SET tolerantie = 8 WHERE code='S1.1'")
    check("Grenswijziging staat in het logboek",
          val("SELECT gewijzigd_door FROM config_log WHERE tabel='veld' AND record_id=%s ORDER BY id DESC LIMIT 1", (veld["S1.1"],)) == "[niet persoonlijk bewezen]")
    check("Onbewezen audit heeft geen persoonlijke ID",
          one("SELECT actor_origin, actor_user_id FROM config_log WHERE tabel='veld' AND record_id=%s ORDER BY id DESC LIMIT 1", (veld["S1.1"],)) == ("unverified", None))
    faalt("Persoonlijke audit vereist een stabiele ID",
          "INSERT INTO config_log(tabel,record_id,actie,actor_origin) VALUES ('test',gen_random_uuid(),'INSERT','personal')", (), "config_log_actor_origin_check")
    check("Oude meting houdt de tolerantie van toen (5)",
          val("SELECT tolerantie FROM waarde WHERE veld_id=%s ORDER BY ingevoerd_op LIMIT 1", (veld["S1.1"],)) == 5)

    print("\nBeheer en logboek")
    con.execute("UPDATE gebruiker SET wachtwoord_hash = public.crypt('nieuw-ww', public.gen_salt('bf')) WHERE gebruikersnaam = 'analist1'")
    log = one("SELECT nieuw FROM config_log WHERE tabel = 'gebruiker' ORDER BY id DESC LIMIT 1")[0]
    check("Wachtwoordwijziging gelogd zonder hash", log.get("wachtwoord") == "gewijzigd" and "wachtwoord_hash" not in log)
    # D101: oude rol is geen beschikbaarheidsvoorwaarde. Eigenaar-fixture
    # deactiveert legacy-identiteiten zonder historische records te verwijderen.
    # MES-grant blijft onafhankelijk van legacy-rol; rollback bewaart fixtures.
    con.execute("BEGIN")
    try:
        con.execute("UPDATE gebruiker SET rol='pending' WHERE gebruikersnaam='mes.system'")
        check("System Administrator zonder legacy beheerdersrol behoudt expliciete MES-bevoegdheid",
              val("SELECT authorization_permits(id,'system.read',NULL,NULL,NULL) FROM gebruiker WHERE gebruikersnaam='mes.system'"))
        con.execute("UPDATE gebruiker SET actief=false WHERE rol='beheerder'")
        check("Geen actieve legacy-beheerder vereist",
              val("SELECT count(*) FROM gebruiker WHERE rol='beheerder' AND actief") == 0)
        check("Oude beheerdersidentiteit historisch behouden",
              val("SELECT count(*) FROM gebruiker WHERE gebruikersnaam='beheerder1'") == 1)
        check("MES-technische bevoegdheid blijft beschikbaar zonder legacy-beheerder",
              val("SELECT authorization_permits(id,'system.read',NULL,NULL,NULL) FROM gebruiker WHERE gebruikersnaam='mes.system'"))
    finally:
        con.execute("ROLLBACK")
    faalt("Gebruikersnaam verandert niet", "UPDATE gebruiker SET gebruikersnaam = 'x' WHERE gebruikersnaam = 'analist1'", (), "verandert niet")
    pc2 = val("SELECT id FROM pc WHERE naam = 'PC-02'")
    ps1 = val("SELECT id FROM processtap WHERE code = 'PS1'")
    con.execute("INSERT INTO pc_stap (pc_id, processtap_id) VALUES (%s, %s)", (pc2, ps1))
    con.execute("DELETE FROM pc_stap WHERE pc_id = %s", (pc2,))
    check("Koppeling pc en stap: toevoegen en verwijderen gelogd",
          val("SELECT count(*) FROM config_log WHERE tabel = 'pc_stap' AND record_id = %s", (pc2,)) == 2)
    faalt("Operator verwijderen kan niet", "DELETE FROM operator WHERE naam = 'Operator H'", (), "inactief")

    print("\nLotpaspoort")
    rijen = val("SELECT count(*) FROM lotpaspoort WHERE lotnummer='L-2026-0001'")
    # 4 batches x (15 stappen x 2 velden + S3.3 + S7.3); PS16-PS18 (2+2+3); herbewerkte PS17+PS18 (2+3)
    verwacht = 4 * (15 * 2 + 2) + (2 + 2 + 3) + (2 + 3)
    check(f"Lotpaspoort bevat alle actuele waarden ({rijen})", rijen == verwacht, f"verwacht {verwacht}")
    afw = con.execute("""SELECT batch_of_lot, stap, poging, veld, markering FROM lotpaspoort
                          WHERE lotnummer='L-2026-0001' AND markering <> 'ok' ORDER BY volgorde, batch_of_lot""").fetchall()
    for r in afw:
        print("       afwijking:", r)
    check("Lotpaspoort toont de 4 ingebouwde afwijkingen", len(afw) == 4, str(len(afw)))

    print("\nPloegen en overdracht")
    check("03:00 hoort bij de nachtploeg van de dag ervoor",
          one("SELECT code, dag::text FROM ploeg_van('2026-11-19 03:00')") == ("N", "2026-11-18"))
    check("14:00 is het begin van de middagploeg", val("SELECT code FROM ploeg_van('2026-11-19 14:00')") == "M")
    check("De database staat op de tijdzone van de fabriek",
          val("""SELECT EXISTS (SELECT 1 FROM unnest(s.setconfig) c WHERE lower(c) = lower('timezone=' || fabriekstijdzone())) FROM pg_db_role_setting s
                  JOIN pg_database d ON d.oid = s.setdatabase WHERE d.datname = current_database() AND s.setrole = 0""") is True)
    con.execute("SET timezone = 'UTC'")
    check("Ook met UTC begint de nachtploeg om 22:00 Nederlandse tijd",
          one("SELECT code, to_char(begin_op AT TIME ZONE 'Europe/Amsterdam', 'HH24:MI') FROM ploeg_van('2026-11-19 21:30+00')") == ("N", "22:00"))
    con.execute("SET timezone = 'Europe/Amsterdam'")
    check("Wintertijdnacht: 05:30 hoort bij de nachtploeg, die 9 uur duurt",
          one("SELECT code, extract(epoch FROM eind_op - begin_op)/3600 FROM ploeg_van('2026-10-25 05:30+01')") == ("N", 9))
    check("Zomertijdnacht: de nachtploeg duurt 7 uur en eindigt om 06:00",
          one("SELECT code, extract(epoch FROM eind_op - begin_op)/3600, to_char(eind_op, 'HH24:MI') FROM ploeg_van('2026-03-29 05:30+02')") == ("N", 7, "06:00"))
    check("Zomertijdnacht: 06:30 is de ochtendploeg", val("SELECT code FROM ploeg_van('2026-03-29 06:30+02')") == "O")
    ploeg = val("SELECT id FROM ploeg WHERE code = 'O'")
    faalt("Lege overdracht kan niet",
          "INSERT INTO overdracht (dag, ploeg_id, bijzonderheden, gebruiker_id) VALUES ('2026-11-19', %s, '  ', %s)", (ploeg, pl), "check")
    oid = val("INSERT INTO overdracht (dag, ploeg_id, aandachtspunten, gebruiker_id) VALUES ('2026-11-19', %s, 'Menger 2 trilt', %s) RETURNING id", (ploeg, pl))
    faalt("Overdracht wijzigen kan niet", "UPDATE overdracht SET aandachtspunten = 'x' WHERE id = %s", (oid,), "niet gewijzigd")

    print("\nStilstand")
    ps5 = val("SELECT id FROM processtap WHERE code = 'PS5'")
    mach = val("SELECT id FROM stilstand_oorzaak WHERE code = 'STOR-MACH'")
    sid = val("INSERT INTO stilstand (processtap_id, oorzaak_id, toelichting, pc_id, operator_id, gemeld_door) VALUES (%s,%s,'lager',%s,%s,%s) RETURNING id",
              (ps5, mach, pc, op, pl))
    check("Storing geeft een melding voor de ploegleider",
          val("SELECT voor_rollen FROM melding WHERE bron_id = %s", (sid,)) == ["ploegleider"])
    # D204: "Wachten op Kwaliteit" gaat naar wie meet en wie beslist, en is een taak zolang de stilstand loopt.
    con.execute("BEGIN")
    wait204 = val("INSERT INTO stilstand (processtap_id, oorzaak_id, pc_id, operator_id, gemeld_door) SELECT s.id, o.id, %s, %s, %s FROM processtap s, stilstand_oorzaak o WHERE s.code='PS6' AND o.code='WACHT-KW' RETURNING id", (pc, op, pl))
    check("D204 stilstand door Kwaliteit geeft een melding voor meten en beslissen",
          one("SELECT soort, ernst, voor_rollen FROM melding WHERE bron_id = %s", (wait204,)) == ("wacht_kwaliteit", "kritiek", ["kwaliteit", "kwaliteit_meten"]))
    open204 = lambda: val("SELECT notification_task_open(%s,'wacht_kwaliteit',%s,NULL)", (pl, wait204))
    check("D204 melding staat er zolang de stilstand loopt", open204() is True)
    con.execute("UPDATE stilstand SET eind_op = now() WHERE id = %s", (wait204,))
    check("D204 daarna is de melding weg", open204() is False)
    # D203: tijdens een stilstand van de stap start er niets; een start van eerder of van papier wel (D18).
    down203 = lambda: con.execute("INSERT INTO stilstand (processtap_id, oorzaak_id, pc_id, operator_id, gemeld_door) SELECT s.id, o.id, %s, %s, %s FROM processtap s, stilstand_oorzaak o WHERE s.code='PS1' AND o.code='SCHOON'", (pc, op, pl))
    batch203 = val("INSERT INTO batch (batchnummer, product_id) SELECT 'B-2026-0203', id FROM product WHERE code='PRD-A' RETURNING id")
    insert203 = "INSERT INTO stapregistratie (processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) SELECT id,%s,1,%s,%s,now()+%s::interval FROM processtap WHERE code='PS1' RETURNING id"
    down203()
    con.execute("SAVEPOINT s203")
    faalt("D203 geen start tijdens een stilstand van deze stap", insert203, (batch203, pc, op, "0"), "staat stil", "55000")
    con.execute("ROLLBACK TO SAVEPOINT s203")
    check("D203 een start van vóór de stilstand komt nog binnen", val(insert203, (batch203, pc, op, "-10 minutes")) is not None)
    con.execute("ROLLBACK TO SAVEPOINT s203")
    con.execute("UPDATE stilstand SET eind_op=now() WHERE eind_op IS NULL AND processtap_id=(SELECT id FROM processtap WHERE code='PS1')")
    check("D203 na het einde start de stap", val(insert203, (batch203, pc, op, "0")) is not None)
    check("D204 een gewone melding is geen taak", val("SELECT notification_task_open(%s,'storing',%s,NULL)", (pl, sid)) is None)
    con.execute("ROLLBACK")
    faalt("Tweede lopende stilstand in dezelfde stap",
          "INSERT INTO stilstand (processtap_id, oorzaak_id, gemeld_door) VALUES (%s,%s,%s)", (ps5, mach, pl), "stilstand_een_lopend")
    faalt("Oorzaak achteraf wijzigen kan niet", "UPDATE stilstand SET toelichting = 'x' WHERE id = %s", (sid,), "alleen het einde")
    faalt("Einde voor het begin kan niet", "UPDATE stilstand SET eind_op = begin_op - interval '1 minute' WHERE id = %s", (sid,), "check")
    faalt("Notitie zonder einde kan niet (#31)", "UPDATE stilstand SET eind_notitie = 'lager vervangen' WHERE id = %s", (sid,), "hoort bij het einde")
    faalt("Notitie met spaties eromheen kan niet", "UPDATE stilstand SET eind_op = now(), eind_notitie = ' x ' WHERE id = %s", (sid,), "check")
    faalt("Notitie langer dan 500 tekens kan niet", "UPDATE stilstand SET eind_op = now(), eind_notitie = repeat('x', 501) WHERE id = %s", (sid,), "check")
    con.execute("UPDATE stilstand SET eind_op = begin_op + interval '20 minutes', eind_notitie = 'lager vervangen' WHERE id = %s", (sid,))
    check("Notitie wordt samen met het einde bewaard", val("SELECT eind_notitie FROM stilstand WHERE id = %s", (sid,)) == "lager vervangen")
    faalt("Notitie achteraf wijzigen kan niet", "UPDATE stilstand SET eind_notitie = 'iets anders' WHERE id = %s", (sid,), "al beëindigd")
    faalt("Einde twee keer invullen kan niet", "UPDATE stilstand SET eind_op = now() WHERE id = %s", (sid,), "al beëindigd")
    faalt("Stilstand verwijderen kan niet", "DELETE FROM stilstand WHERE id = %s", (sid,), "niet verwijderd")

    print("\nGeweigerde invoer en instellingen van het pilotoverzicht (#77)")
    con.execute("SELECT leg_weigering_vast(%s, NULL, gen_random_uuid(), '', 999, repeat('x', 900), '  ', repeat('B', 60))", (pc,))
    g = con.execute("SELECT pc_id, operator_id, pad, status, char_length(fout), stapcode, char_length(batchnummer) FROM geweigerde_invoer ORDER BY id DESC LIMIT 1").fetchone()
    check("Vastleggen mislukt nooit: onbekende operator leeg, teksten ingekort, status begrensd",
          g[0] == pc and g[1] is None and g[2] == "?" and g[3] == 599 and g[4] == 500 and g[5] is None and g[6] == 40)
    faalt("Geweigerde invoer wijzigen kan niet", "UPDATE geweigerde_invoer SET fout = 'x'", (), "niet gewijzigd")
    faalt("Minder dan 30 dagen bewaren kan niet", "SELECT ruim_weigeringen_op(7)", (), "minstens 30 dagen")
    faalt("Te laat na 0 minuten kan niet", "INSERT INTO instelling (sleutel, waarde) VALUES ('te_laat_minuten', '0')", (), "instelling_pilot")
    faalt("Startdatum moet een datum zijn", "INSERT INTO instelling (sleutel, waarde) VALUES ('pilot_start', 'morgen')", (), "instelling_pilot")
    con.execute("INSERT INTO instelling (sleutel, waarde) VALUES ('pilot_start', '') ON CONFLICT (sleutel) DO UPDATE SET waarde = ''")
    check("Geen startdatum (leeg) mag", val("SELECT waarde FROM instelling WHERE sleutel = 'pilot_start'") == "")

    print("\nTijdstip van het apparaat (offline invoer)")
    def met_moment(moment, sql, p=()):
        """Voer sql uit zoals de API: in een transactie met fabriek.moment."""
        with con.transaction():
            con.execute("SELECT set_config('fabriek.moment', %s, true)", (moment,))
            r = con.execute(sql, p)
            return r.fetchone()[0] if r.description else None
    nu = val("SELECT clock_timestamp()")
    check("Zonder moment geldt de servertijd", abs((val("SELECT apparaat_moment()") - nu).total_seconds()) < 5)
    bid = val("INSERT INTO batch (batchnummer, aangemaakt_door) VALUES ('B-2026-9001', %s) RETURNING id", (op,))
    twee_uur = (nu - dt.timedelta(hours=2)).isoformat()
    reg = met_moment(twee_uur, "SELECT start_stap('PS1', %s, NULL, %s, %s)", (bid, pc, op))
    g, ontv = one("SELECT gestart_op, gestart_ontvangen_op FROM stapregistratie WHERE id = %s", (reg,))
    check("Start krijgt het moment van de pc (2 uur geleden)", abs((g - (nu - dt.timedelta(hours=2))).total_seconds()) < 1, str(g))
    check("Aankomst op de server apart bewaard", ontv - g > dt.timedelta(minutes=110), str(ontv))
    een_uur = (nu - dt.timedelta(hours=1)).isoformat()
    for code in sorted(c for c in veld if c.startswith("S1.")):
        setting, gemeten = (80, 81.5) if code.endswith(".1") else (None, 410)
        met_moment(een_uur, "INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,%s,%s,%s)",
                   (reg, veld[code], setting, gemeten, op))
    if "PS1" in stap_gs:
        met_moment(een_uur, "INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, ingevoerd_door) VALUES (%s,%s,'LEV-TEST-01',%s)",
                   (reg, stap_gs["PS1"], op))
    check("Meetwaarde krijgt het moment van de pc",
          val("SELECT bool_and(abs(extract(epoch FROM ingevoerd_op - %s::timestamptz)) < 1) FROM waarde WHERE stapregistratie_id = %s", (een_uur, reg)))
    met_moment((nu - dt.timedelta(hours=3)).isoformat(), "SELECT rond_stap_af(%s)", (reg,))
    a_op, a_ontv = one("SELECT afgerond_op, afgerond_ontvangen_op FROM stapregistratie WHERE id = %s", (reg,))
    check("Afronden vóór het starten wordt het starttijdstip", a_op == g, str(a_op))
    check("Aankomst van het afronden bewaard", a_ontv is not None and a_ontv > a_op)
    reg2 = met_moment((nu - dt.timedelta(hours=5)).isoformat(), "SELECT start_stap('PS2', %s, NULL, %s, %s)", (bid, pc, op))
    check("Volgende stap start niet vóór het afronden van de vorige",
          val("SELECT gestart_op FROM stapregistratie WHERE id = %s", (reg2,)) == a_op)
    morgen = (nu + dt.timedelta(days=1)).isoformat()
    check("Een moment in de toekomst (klok vooruit) wordt de servertijd",
          abs((met_moment(morgen, "SELECT apparaat_moment()") - nu).total_seconds()) < 60)
    check("Een moment van meer dan 7 dagen geleden wordt de servertijd",
          abs((met_moment((nu - dt.timedelta(days=8)).isoformat(), "SELECT apparaat_moment()") - nu).total_seconds()) < 60)
    check("Een onleesbaar moment wordt de servertijd",
          abs((met_moment("gisteren", "SELECT apparaat_moment()") - nu).total_seconds()) < 60)

    print("\nPlanning: stand van de vorige stap (D52)")
    stap = {code: sid for code, sid in con.execute("SELECT code, id FROM processtap")}
    pl_acc = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'planner1'")
    vandaag = val("SELECT current_date")
    morgen_d, overmorgen_d = vandaag + dt.timedelta(days=1), vandaag + dt.timedelta(days=2)
    gisteren_d = vandaag - dt.timedelta(days=1)
    nr = val("SELECT plan_batches(1, %s, NULL, NULL, %s)", (morgen_d, pl_acc))
    pb = val("SELECT id FROM batch WHERE batchnummer = %s", (nr,))

    def vorige(code, dag, batch=None, lot=None):
        return one("SELECT stand, vorige, dag, nr FROM planning_vorige_stap(%s, %s, %s, %s)", (stap[code], batch or pb, lot, dag))

    check("Eerste stap heeft geen vorige stap", vorige("PS1", morgen_d)[0] == "eerste")
    r = vorige("PS2", morgen_d)
    check("PS2 op de startdag: vorige stap dezelfde dag (startdag uit de weekplanning)", r[0] == "vandaag" and r[1] == "PS1" and r[3] == 1, str(r))
    check("PS2 vóór de startdag: vorige stap pas later gepland", vorige("PS2", vandaag)[0] == "later")
    r = vorige("PS2", overmorgen_d)
    check("PS2 na de startdag die nog moet komen: in orde (eerder)", r[0] == "eerder" and r[2] == morgen_d, str(r))
    check("PS3 terwijl PS2 nergens gepland is: niet gepland", vorige("PS3", overmorgen_d)[0] == "niet_gepland")
    con.execute("INSERT INTO stapplanning (dag, processtap_id, batch_id, volgorde, aangemaakt_door) VALUES (%s,%s,%s,3,%s)",
                (overmorgen_d, stap["PS2"], pb, pl_acc))
    r = vorige("PS3", overmorgen_d)
    check("PS3 op dezelfde dag als de geplande PS2: vandaag, met de plek in de volgorde", r[0] == "vandaag" and r[3] == 3, str(r))
    con.execute("INSERT INTO stapplanning (dag, processtap_id, batch_id, volgorde, aangemaakt_door) VALUES (%s,%s,%s,1,%s)",
                (gisteren_d, stap["PS3"], pb, pl_acc))
    r = vorige("PS4", vandaag)
    check("PS4 vandaag terwijl PS3 gisteren gepland stond en niet klaar is: achter", r[0] == "achter" and r[2] == gisteren_d, str(r))
    los = nieuwe_batch("B-2026-0961")
    check("Ongeplande batch zonder PS1: niet gepland", vorige("PS2", vandaag, batch=los)[0] == "niet_gepland")
    reg = val("SELECT start_stap('PS1', %s, NULL, %s, %s)", (los, pc, op))
    check("PS1 staat open: bezig", vorige("PS2", vandaag, batch=los)[0] == "bezig")
    vul_in(reg, 1)
    con.execute("SELECT rond_stap_af(%s)", (reg,))
    check("PS1 afgerond: klaar", vorige("PS2", gisteren_d, batch=los)[0] == "klaar")
    lot_id = val("SELECT id FROM lot LIMIT 1")
    if lot_id:
        check("Eerste stap na het lot: vorige stap (lot samenstellen) is klaar", vorige("PS17", vandaag, batch=None, lot=lot_id)[0] == "klaar", str(vorige("PS17", vandaag, batch=None, lot=lot_id)))
    con.execute("DELETE FROM stapplanning WHERE batch_id = %s", (pb,))

    print("\nEigen inlog per persoon (D53)")
    gedeeld = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'operator'")
    acc_a = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'operator.a'")
    acc_b = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'operator.b'")
    op_a = val("SELECT id FROM operator WHERE naam = 'Operator A'")
    op_b = val("SELECT id FROM operator WHERE naam = 'Operator B'")
    op_c = val("SELECT id FROM operator WHERE naam = 'Operator C'")
    pc1 = val("SELECT id FROM pc WHERE naam = 'PC-01'")
    pc2 = val("SELECT id FROM pc WHERE naam = 'PC-02'")
    check("Gedeeld account heeft geen eigen naam", val("SELECT operator_van_account(%s)", (gedeeld,)) is None)
    check("Eigen account geeft zijn gekoppelde naam", val("SELECT operator_van_account(%s)", (acc_a,)) == op_a)
    pl_op = val("SELECT operator_van_account(%s)", (pl,))
    check("Ploegleider zonder naam krijgt er een, met de gebruikersnaam",
          val("SELECT naam FROM operator WHERE id = %s", (pl_op,)) == "ploegleider1")
    check("Daarna steeds dezelfde naam", val("SELECT operator_van_account(%s)", (pl,)) == pl_op)
    check("Tweede keer dezelfde naam, geen nieuwe", val("SELECT count(*) FROM operator WHERE gebruiker_id = %s", (pl,)) == 1)
    check("Planner heeft geen operatornaam", val("SELECT operator_van_account((SELECT id FROM gebruiker WHERE gebruikersnaam = 'planner1'))") is None)
    check("Eigen naam: mag", val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_a, pc1)))
    check("Naam van een ander zonder inlog op deze pc: mag niet", not val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_b, pc1)))
    con.execute("SELECT * FROM inloggen('operator.b', 'demo', 'PC-01')")
    check("Eerdere login B geeft A geen bevoegdheid", not val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_b, pc1)))
    check("Maar niet vanaf een andere pc", not val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_b, pc2)))
    check("Gedeeld account mag geen naam gebruiken", not val("SELECT mag_invoeren_namens(%s, %s, %s)", (gedeeld, op_c, pc2)))
    check("Andere operator op deze pc: mag niet", not val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_c, pc2)))
    con.execute("SELECT * FROM inloggen('operator', 'demo', 'PC-02')")
    check("Gedeelde eerdere login verleent geen bevoegdheid",
          not val("SELECT mag_invoeren_namens(%s, %s, %s)", (acc_a, op_c, pc2)))
    con.execute("UPDATE gebruiker SET actief = false WHERE id = %s", (acc_b,))
    check("Uitgezet account heeft geen naam meer", val("SELECT operator_van_account(%s)", (acc_b,)) is None)
    con.execute("UPDATE gebruiker SET actief = true WHERE id = %s", (acc_b,))

    print("\nRoute per product (D55)")
    prd = {c: i for c, i in con.execute("SELECT code, id FROM product")}
    sid = {c: i for c, i in con.execute("SELECT code, id FROM processtap")}

    def routecodes(p):
        return [r[0] for r in con.execute(
            "SELECT s.code FROM route(%s) r JOIN processtap s ON s.id = r.processtap_id ORDER BY r.plek", (p,))]
    check("Zonder product: alle 18 processtappen, geen keuringsstappen (#80)", routecodes(None) == [f"PS{i}" for i in range(1, 19)])
    check("PRD-A zonder eigen route volgt de standaardroute", routecodes(prd["PRD-A"]) == routecodes(None))
    route_c = ["PS1", "PS2", "PS3", "PS4", "PS5", "PS7", "PS8", "PS9", "PS11", "PS10", "PS12", "PS13", "PS15", "PS16", "PS18"]
    route_c_keuring = route_c[:3] + ["TK1"] + route_c[3:8] + ["TK2"] + route_c[8:] + ["EK"]
    check("PRD-C: eigen volgorde (PS11 vóór PS10), zonder PS6, PS14 en PS17, met keuringsstappen", routecodes(prd["PRD-C"]) == route_c_keuring, routecodes(prd["PRD-C"]))
    # De regels hieronder zijn van vóór de keuringsstappen; die komen onderaan (#80).
    con.execute("SELECT zet_route(%s, %s)", (prd["PRD-C"], route_c))
    faalt("Route zonder lotstap", "SELECT zet_route(%s, ARRAY['PS1','PS2'])", (prd["PRD-A"],), "lotstap PS16")
    faalt("Route met de lotstap vóór een batchstap", "SELECT zet_route(%s, ARRAY['PS1','PS16','PS2'])", (prd["PRD-A"],), "eerst de batchstappen")
    faalt("Route met een lotstap vóór de lotstap", "SELECT zet_route(%s, ARRAY['PS1','PS17','PS16'])", (prd["PRD-A"],), "eerst de batchstappen")
    faalt("Route zonder batchstap", "SELECT zet_route(%s, ARRAY['PS16','PS17'])", (prd["PRD-A"],), "minstens één batchstap")
    faalt("Route met een onbekende stap", "SELECT zet_route(%s, ARRAY['PS1','PS99','PS16'])", (prd["PRD-A"],), "Onbekende")
    faalt("Route met een stap twee keer", "SELECT zet_route(%s, ARRAY['PS1','PS1','PS16'])", (prd["PRD-A"],), "twee keer")
    check("Na een geweigerde route nog steeds de standaardroute", routecodes(prd["PRD-A"]) == routecodes(None))

    def batch_met(nr, product):
        return val("INSERT INTO batch (batchnummer, aangemaakt_door, product_id) VALUES (%s, %s, %s) RETURNING id", (nr, op, product))

    def doe(b, code, lot=None):
        reg = val("SELECT start_stap(%s, %s, %s, %s, %s)", (code, b, lot, pc, op))
        vul_in(reg, int(code[2:]))
        con.execute("SELECT rond_stap_af(%s)", (reg,))

    def voorraad(code):
        return {r[0] for r in con.execute("SELECT nummer FROM werkvoorraad(%s)", (code,))}

    c = [batch_met(f"B-2026-07{i:02d}", prd["PRD-C"]) for i in range(1, 5)]
    for code in route_c[:8]:
        doe(c[0], code)
    faalt("PRD-C: PS6 hoort niet bij de route", "SELECT start_stap('PS6', %s, NULL, %s, %s)", (c[0], pc, op), "hoort niet bij de route van product PRD-C")
    faalt("PRD-C: PS10 kan niet vóór PS11", "SELECT start_stap('PS10', %s, NULL, %s, %s)", (c[0], pc, op), "PS11 moet eerst afgerond")
    check("Werkvoorraad PS11 volgt de route (na PS9)", "B-2026-0701" in voorraad("PS11") and "B-2026-0701" not in voorraad("PS10"))
    check("Werkvoorraad PS6 toont geen PRD-C-batches", not any(n.startswith("B-2026-07") for n in voorraad("PS6")))
    for code in route_c[8:13]:
        doe(c[0], code)
    check("Klaar voor een lot na de batchstappen van de eigen route", val("SELECT batch_klaar_voor_lot(%s)", (c[0],)))
    check("D191 een batch zonder recept wacht niet meer in de lotstap", voorraad("PS16") == set())
    v = one("SELECT stand, vorige FROM planning_vorige_stap(%s, %s, NULL, current_date)", (sid["PS6"], c[1]))
    check("Planning: PS6 voor een PRD-C-batch = niet in de route", v[0] == "niet_in_route" and v[1] == "PRD-C", v)
    v = one("SELECT stand, vorige FROM planning_vorige_stap(%s, %s, NULL, current_date)", (sid["PS10"], c[1]))
    check("Planning: de vorige stap van PS10 is bij PRD-C PS11", v[1] == "PS11", v)
    for b in c[1:]:
        for code in route_c[:13]:
            doe(b, code)
    zonder = batch_met("B-2026-0705", None)
    doorloop(zonder, 1, 15)
    faalt("Lot van verschillende producten", "SELECT maak_lot('L-2026-0701', %s, %s, %s)", (c[:3] + [zonder], pc, op), "hetzelfde product")
    lot_c = val("SELECT maak_lot('L-2026-0701', %s, %s, %s)", (c, pc, op))
    reg = val("SELECT id FROM stapregistratie WHERE lot_id = %s AND status = 'open'", (lot_c,))
    vul_in(reg, 16)
    con.execute("SELECT rond_stap_af(%s)", (reg,))
    check("Werkvoorraad: het lot slaat PS17 over", "L-2026-0701" not in voorraad("PS17") and "L-2026-0701" in voorraad("PS18"))
    faalt("PRD-C-lot: PS17 hoort niet bij de route", "SELECT start_stap('PS17', NULL, %s, %s, %s)", (lot_c, pc, op), "hoort niet bij de route")
    doe(None, "PS18", lot_c)
    check("Lot gereed na de laatste lotstap van zijn route (PS18)", val("SELECT status FROM lot WHERE id = %s", (lot_c,)) == "gereed")
    pl_acc2 = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'planner1'")
    nrs = [r[0] for r in con.execute("SELECT plan_batches(3, current_date + 5, %s, NULL, %s)", (prd["PRD-B"], pl_acc2))]
    gepl = [val("SELECT id FROM batch WHERE batchnummer = %s", (n,)) for n in nrs]
    nr_a = val("SELECT plan_batches(1, current_date + 5, %s, NULL, %s)", (prd["PRD-A"], pl_acc2))
    gepl_a = val("SELECT id FROM batch WHERE batchnummer = %s", (nr_a,))
    faalt("Lotvoorstel van verschillende producten", "SELECT bewaar_lot_voorstel(NULL, %s, NULL, %s)", (gepl + [gepl_a], pl_acc2), "hetzelfde product")
    con.execute("UPDATE batch SET product_id = %s WHERE id = %s", (prd["PRD-B"], gepl_a))
    con.execute("SELECT bewaar_lot_voorstel(NULL, %s, NULL, %s)", (gepl + [gepl_a], pl_acc2))
    faalt("Product wijzigen van een batch in een open lotvoorstel", "UPDATE batch SET product_id = %s WHERE id = %s",
          (prd["PRD-A"], gepl_a), "open lotvoorstel")
    con.execute("SELECT zet_route(%s, NULL)", (prd["PRD-C"],))
    check("Route leegmaken = standaardroute", routecodes(prd["PRD-C"]) == routecodes(None))
    check("Routewijzigingen staan in het logboek",
          val("SELECT count(*) FROM config_log WHERE tabel = 'product_stap' AND record_id = %s", (prd["PRD-C"],)) >= 15)

    print("\nGrenzen per product (D55)")
    def markering_van(reg, code):
        return one("""SELECT markering, grens_min::float, grens_max::float, tolerantie::float FROM waarde
                       WHERE stapregistratie_id = %s AND veld_id = %s""", (reg, veld[code]))
    con.execute("SELECT zet_route(%s, %s)", (prd["PRD-C"], route_c))  # weer de eigen route (hierboven leeggemaakt)
    gc = batch_met("B-2026-0711", prd["PRD-C"])
    for code in ["PS1", "PS2", "PS3", "PS4", "PS5", "PS7", "PS8"]:
        doe(gc, code)
    reg9 = val("SELECT start_stap('PS9', %s, NULL, %s, %s)", (gc, pc, op))
    check("Registratie onthoudt het product", val("SELECT product_id FROM stapregistratie WHERE id = %s", (reg9,)) == prd["PRD-C"])
    vul_in(reg9, 9, {"S9.2": (None, 455)})
    m = markering_van(reg9, "S9.2")
    check("PRD-C: 455 kg in PS9 is binnen de eigen grens (400-460)", m[0] == "ok" and m[1:3] == (400.0, 460.0), m)
    ga = batch_met("B-2026-0712", prd["PRD-A"])
    doorloop(ga, 1, 8)
    reg9a = val("SELECT start_stap('PS9', %s, NULL, %s, %s)", (ga, pc, op))
    vul_in(reg9a, 9, {"S9.2": (None, 455)})
    check("PRD-A: 455 kg is buiten de grens van het veld (380-440)", markering_van(reg9a, "S9.2")[0] == "buiten_grens")
    gb = batch_met("B-2026-0713", prd["PRD-B"])
    doorloop(gb, 1, 4)
    reg5b = val("SELECT start_stap('PS5', %s, NULL, %s, %s)", (gb, pc, op))
    vul_in(reg5b, 5, {"S5.1": (80, 84)})
    check("PRD-B: 4 graden verschil is buiten de eigen tolerantie (3)", markering_van(reg5b, "S5.1")[0] == "buiten_tolerantie")
    reg5a = val("SELECT id FROM stapregistratie WHERE batch_id = %s AND processtap_id = %s", (ga, sid["PS5"]))
    con.execute("""INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door)
                   SELECT stapregistratie_id, veld_id, 80, 84, id, 'tikfout', %s FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s""",
                (mes_corrector, reg5a, veld["S5.1"]))
    check("PRD-A: 4 graden verschil is binnen de tolerantie van het veld (5)",
          val("SELECT markering FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s", (reg5a, veld["S5.1"])) == "ok")
    faalt("Tolerantie per product bij een gewicht", "INSERT INTO veld_product (veld_id, product_id, tolerantie) VALUES (%s, %s, 1)",
          (veld["S9.2"], prd["PRD-A"]), "procesparameter")
    faalt("Ondergrens boven bovengrens per product", "INSERT INTO veld_product (veld_id, product_id, grens_min, grens_max) VALUES (%s, %s, 10, 5)",
          (veld["S9.2"], prd["PRD-A"]), "check")
    con.execute("UPDATE veld_product SET grens_max = 470 WHERE veld_id = %s AND product_id = %s", (veld["S9.2"], prd["PRD-C"]))
    check("Gewijzigde grens per product geldt niet voor eerdere metingen", markering_van(reg9, "S9.2")[2] == 460.0)
    con.execute("DELETE FROM veld_product WHERE veld_id = %s AND product_id = %s", (veld["S9.2"], prd["PRD-C"]))
    check("Weghalen: daarna gelden de grenzen van het veld",
          one("SELECT grens_min::float, grens_max::float FROM grenzen_van(%s, %s)", (veld["S9.2"], prd["PRD-C"])) == (380.0, 440.0))
    check("Grenzen per product staan in het logboek",
          val("SELECT count(*) FROM config_log WHERE tabel = 'veld_product' AND actie = 'DELETE'") == 1)

    print("\nCapaciteit per stap en product (D55)")
    check("PS1: 8 per dag voor PRD-A, 3 voor PRD-B",
          val("SELECT capaciteit_stap_voor(%s, %s)", (sid["PS1"], prd["PRD-A"])) == 8 and val("SELECT capaciteit_stap_voor(%s, %s)", (sid["PS1"], prd["PRD-B"])) == 3)
    check("PS2: nog niet ingevuld", val("SELECT capaciteit_stap_voor(%s, %s)", (sid["PS2"], prd["PRD-A"])) is None)
    faalt("Geen regel meer voor alle producten (D71)", "INSERT INTO capaciteit_stap (processtap_id, max_per_dag) VALUES (%s, 5)", (sid["PS2"],), "null")
    faalt("Twee regels voor hetzelfde product in één stap", "INSERT INTO capaciteit_stap (processtap_id, product_id, max_per_dag) VALUES (%s, %s, 5)", (sid["PS1"], prd["PRD-A"]), "unique")
    faalt("Capaciteit 0", "INSERT INTO capaciteit_stap (processtap_id, product_id, max_per_dag) VALUES (%s, %s, 0)", (sid["PS2"], prd["PRD-A"]), "check")
    check("Elke stap uit de route staat in capaciteit_route; PRD-B zonder PS12 (#81)",
          val("SELECT count(*) FROM capaciteit_route WHERE product_id = %s", (prd["PRD-A"],)) == val("SELECT count(*) FROM route(%s)", (prd["PRD-A"],))
          and val("SELECT count(*) FROM capaciteit_route WHERE product_id = %s AND processtap_id = %s", (prd["PRD-B"], sid["PS12"])) == 0)
    check("Zonder capaciteit: nog invullen (NULL)",
          val("SELECT max_per_dag FROM capaciteit_route WHERE product_id = %s AND processtap_id = %s", (prd["PRD-A"], sid["PS2"])) is None
          and val("SELECT max_per_dag FROM capaciteit_route WHERE product_id = %s AND processtap_id = %s", (prd["PRD-C"], sid["PS1"])) == 8)

    print("\nAfwijkende capaciteit per product en stap (D69)")
    afdag = val("SELECT current_date + 40")
    def cap_op(stap, product, dag=None):
        return val("SELECT capaciteit_stap_op(%s, %s, %s)", (sid[stap], prd[product] if product else None, dag or afdag))
    con.execute("INSERT INTO capaciteit_afwijking (van, tot, product_id, procent, reden) VALUES (%s, %s + 1, %s, 0, 'onderhoud lijn 2')", (afdag, afdag, prd["PRD-B"]))
    con.execute("INSERT INTO capaciteit_afwijking (van, tot, processtap_id, procent, reden) VALUES (%s, %s, %s, 50, 'korte dag')", (afdag, afdag, sid["PS1"]))
    check("PRD-B die dag dicht (0 %), ook in een stap zonder capaciteit", cap_op("PS1", "PRD-B") == 0 and cap_op("PS2", "PRD-B") == 0)
    check("PS1 voor PRD-A: 50 % van 8 = 4", cap_op("PS1", "PRD-A") == 4)
    check("Laagste percentage telt bij twee regels", val("SELECT procent FROM capaciteit_afwijking_voor(%s, %s, %s)", (sid["PS1"], prd["PRD-B"], afdag)) == 0)
    check("Stap zonder capaciteit en zonder dicht: niet ingesteld", cap_op("PS2", "PRD-A") is None)
    check("Dag erna: alleen PRD-B dicht, PS1 weer 8", cap_op("PS1", "PRD-A", val("SELECT current_date + 41")) == 8 and cap_op("PS1", "PRD-B", val("SELECT current_date + 41")) == 0)
    con.execute("INSERT INTO capaciteit_afwijking (van, tot, processtap_id, product_id, procent, reden) VALUES (current_date + 45, current_date + 45, %s, %s, 10, 'storing')", (sid["PS1"], prd["PRD-B"]))
    check("Naar beneden afgerond, maar minstens 1 (10 % van 3)", cap_op("PS1", "PRD-B", val("SELECT current_date + 45")) == 1)
    faalt("Tot vóór van", "INSERT INTO capaciteit_afwijking (van, tot, procent, reden) VALUES (%s, %s - 1, 0, 'fout')", (afdag, afdag), "check")
    faalt("Meer dan 100 %", "INSERT INTO capaciteit_afwijking (van, tot, procent, reden) VALUES (%s, %s, 120, 'fout')", (afdag, afdag), "check")
    faalt("Zonder reden", "INSERT INTO capaciteit_afwijking (van, tot, procent, reden) VALUES (%s, %s, 0, ' ')", (afdag, afdag), "check")
    faalt("Afwijking verwijderen kan niet (uitzetten wel)", "DELETE FROM capaciteit_afwijking", (), "inactief")
    con.execute("UPDATE capaciteit_afwijking SET actief = false")
    check("Uitgezet: weer de gewone capaciteit", cap_op("PS1", "PRD-B") == 3 and cap_op("PS1", "PRD-A") == 4 * 2)
    capdag = val("SELECT current_date + 20")
    na = [r[0] for r in con.execute("SELECT plan_batches(2, %s, %s, NULL, %s)", (capdag, prd["PRD-A"], pl_acc2))]
    nb = [r[0] for r in con.execute("SELECT plan_batches(1, %s, %s, NULL, %s)", (capdag, prd["PRD-B"], pl_acc2))]
    def belasting(stap, dag):
        return {r[0]: r[1:] for r in con.execute(
            "SELECT coalesce(p.code, '-'), aantal, van_week, max_per_dag FROM stap_belasting(%s, %s) b LEFT JOIN product p ON p.id = b.product_id",
            (sid[stap], dag))}
    check("Weekplanning telt mee in de eerste stap", belasting("PS1", capdag) == {"PRD-A": (2, 2, 8), "PRD-B": (1, 1, 3)}, belasting("PS1", capdag))
    con.execute("""INSERT INTO stapplanning (dag, processtap_id, batch_id, volgorde, aangemaakt_door)
                   SELECT %s, %s, id, 1, %s FROM batch WHERE batchnummer = %s""", (capdag, sid["PS1"], pl_acc2, nb[0]))
    check("Een batch die ook in de stapplanning staat, telt één keer", belasting("PS1", capdag)["PRD-B"] == (1, 0, 3))
    con.execute("""INSERT INTO stapplanning (dag, processtap_id, batch_id, volgorde, aangemaakt_door)
                   SELECT %s, %s, id, 1, %s FROM batch WHERE batchnummer = %s""", (capdag, sid["PS9"], pl_acc2, na[0]))
    check("Andere stap: alleen de stapplanning, met de regel voor alle producten", belasting("PS9", capdag) == {"PRD-A": (1, 0, 6)})
    check("Vervallen batch telt niet mee", (con.execute("UPDATE batch SET status = 'vervallen', vervallen_reden = 'test' WHERE batchnummer = %s", (na[1],)) and
          belasting("PS1", capdag)["PRD-A"] == (1, 1, 8)))

    print("\nHerbewerking met opdracht (#61)")
    pm = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.manager'")
    hb = batch_met("B-2026-0801", prd["PRD-A"])
    for k in range(1, 7):
        doe(hb, f"PS{k}")
    faalt("Ploegleider maakt geen herbewerking aan", "SELECT maak_herbewerking('B-2026-0801', 'PS3', 'kleur', %s)", (pl,), "MES-herbewerkingsbevoegdheid")
    faalt("D101 oude productiemanager zonder grant maakt geen opdracht",
          "SELECT maak_herbewerking('B-2026-0801','PS3','test',%s)",
          (val("SELECT id FROM gebruiker WHERE gebruikersnaam='productiemanager1'"),),"MES-herbewerkingsbevoegdheid")
    faalt("Herbewerking naar een stap die nog niet doorlopen is", "SELECT maak_herbewerking('B-2026-0801', 'PS8', 'x', %s)", (pm,), "nog niet doorlopen")
    faalt("Batch naar een lotstap", "SELECT maak_herbewerking('B-2026-0801', 'PS17', 'x', %s)", (pm,), "geen batchstap")
    faalt("Herbewerking zonder reden", "SELECT maak_herbewerking('B-2026-0801', 'PS3', '  ', %s)", (pm,), "reden")
    h = val("SELECT maak_herbewerking('B-2026-0801', 'PS3', 'kleur wijkt af na PS6', %s)", (pm,))
    stand = lambda: val("SELECT stand FROM herbewerking_stand WHERE id = %s", (h,))
    check("Nieuwe herbewerking: te plannen", stand() == "te_plannen", stand())
    check("Melding voor vloer, planner, Kwaliteit en productiemanager",
          val("SELECT voor_rollen FROM melding WHERE bron_id = %s", (h,)) == ["ploegleider", "planner", "kwaliteit", "productiemanager"])
    # D207: de melding over een herbewerking is een vraag; zij vervalt zodra de herbewerking is ingetrokken of gestart.
    con.execute("BEGIN")
    open207 = lambda kind, source: val("SELECT notification_task_open(%s,%s,%s,NULL)", (kw, kind, source))
    check("D207 melding over een herbewerking staat open zolang er niets mee is gedaan", open207("herbewerking", h) is True)
    check("D207 de melding weet wie de herbewerking aanmaakte", val("SELECT m.actor_id = h.aangemaakt_door FROM melding m JOIN herbewerking h ON h.id = m.bron_id WHERE h.id = %s", (h,)) is True)
    con.execute("UPDATE herbewerking SET status='ingetrokken', ingetrokken_reden='proef', ingetrokken_door=aangemaakt_door, ingetrokken_op=now() WHERE id=%s", (h,))
    check("D207 na intrekken is de melding weg", open207("herbewerking", h) is False)
    con.execute("ROLLBACK")
    review207 = val("SELECT d.id FROM batch_besluit d JOIN batch b ON b.id = d.batch_id WHERE d.besluit = 'in_beoordeling' AND b.status = 'afgekeurd' LIMIT 1")
    check("D207 melding over een beoordeling vervalt na het besluit", review207 is not None and open207("beoordeling", review207) is False)
    limit207 = val("SELECT w.id FROM waarde_actueel w JOIN stapregistratie r ON r.id = w.stapregistratie_id JOIN batch b ON b.id = r.batch_id WHERE w.markering = 'buiten_grens' AND b.status = 'in_productie' LIMIT 1")
    if limit207:
        con.execute("BEGIN")
        check("D207 melding over een grenswaarde staat open zolang de batch loopt", open207("buiten_grens", limit207) is True)
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE batch SET status='afgekeurd' WHERE id=(SELECT r.batch_id FROM waarde w JOIN stapregistratie r ON r.id=w.stapregistratie_id WHERE w.id=%s)", (limit207,))
        check("D207 na afkeur vraagt de grenswaarde niets meer", open207("buiten_grens", limit207) is False)
        con.execute("ROLLBACK")
    check("D207 besluitteksten zonder OK of NOK", val("SELECT count(*) FROM melding WHERE tekst LIKE '%%keurresultaat%%'") == 0)
    faalt("Tweede open herbewerking voor dezelfde batch", "SELECT maak_herbewerking('B-2026-0801', 'PS4', 'x', %s)", (mes_quality_decider,), "al een herbewerking")
    check("Batch staat in de werkvoorraad van PS3", "B-2026-0801" in voorraad("PS3"))
    check("... en niet meer in die van PS7", "B-2026-0801" not in voorraad("PS7"))
    faalt("Een andere stap starten kan niet", "SELECT start_stap('PS7', %s, NULL, %s, %s)", (hb, pc, op), "eerst terug naar stap PS3")
    vandaag = val("SELECT current_date")
    con.execute("INSERT INTO stapplanning (dag, processtap_id, batch_id, volgorde, aangemaakt_door) VALUES (%s, %s, %s, 1, %s)",
                (vandaag, sid["PS3"], hb, pl_acc2))
    plan_id = val("SELECT id FROM stapplanning WHERE batch_id = %s AND processtap_id = %s", (hb, sid["PS3"]))
    check("Ingepland: stand gepland", stand() == "gepland")
    check("Planning per stap: gepland (niet 'gedaan' door de eerste keer PS3)", val("SELECT plan_stand(%s)", (plan_id,)) == "gepland")
    # De operator start gewoon PS3 (zoals een ouder invoerscherm): dat wordt de herbewerking.
    r3 = val("SELECT start_stap('PS3', %s, NULL, %s, %s)", (hb, pc, op))
    check("Gewone start wordt de herbewerking, met de reden", one("SELECT herbewerking_start, reden, poging FROM stapregistratie WHERE id = %s", (r3,)) == (True, "kleur wijkt af na PS6", 2))
    check("Herbewerking gestart: bezig", stand() == "bezig")
    check("Planning per stap: bezig", val("SELECT plan_stand(%s)", (plan_id,)) == "bezig")
    vul_in(r3, 3); con.execute("SELECT rond_stap_af(%s)", (r3,))
    check("Na PS3: PS4 opnieuw in de werkvoorraad", "B-2026-0801" in voorraad("PS4"))
    check("... en PS7 nog niet", "B-2026-0801" not in voorraad("PS7"))
    faalt("PS5 overslaan kan niet", "SELECT start_stap('PS5', %s, NULL, %s, %s)", (hb, pc, op), "PS4 moet eerst afgerond")
    for k in range(4, 7):
        doe(hb, f"PS{k}")
    check("Na PS4 t/m PS6 opnieuw: verder met PS7", "B-2026-0801" in voorraad("PS7"))
    for k in range(7, 16):
        doe(hb, f"PS{k}")
    check("Klaar met de batchstappen: herbewerking klaar en batch klaar voor een lot", stand() == "klaar" and val("SELECT batch_klaar_voor_lot(%s)", (hb,)))
    # Kwaliteit: herbewerken als keurresultaat van een batch in beoordeling.
    hb2 = batch_met("B-2026-0802", prd["PRD-A"])
    for k in range(1, 4):
        doe(hb2, f"PS{k}")
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','druk te laag',%s)", (hb2, pm))
    faalt("Batch in beoordeling: productiemanager kan blokkade niet omzeilen", "SELECT maak_herbewerking('B-2026-0802', 'PS2', 'x', %s)", (pm,), "Kwaliteitsblokkade")
    faalt("Ook Kwaliteit kan blokkade niet via herbewerking opheffen", "SELECT maak_herbewerking('B-2026-0802', 'PS2', 'opnieuw mengen', %s)", (mes_quality_decider,), "Kwaliteitsblokkade")
    check("Blokkade en besluit blijven behouden",
          val("SELECT besluit FROM batch_besluit WHERE batch_id = %s ORDER BY besloten_op DESC LIMIT 1", (hb2,)) == "in_beoordeling"
          and val("SELECT status FROM batch WHERE id = %s", (hb2,)) == "in_beoordeling")
    check("Geen opdracht ontstaan tijdens blokkade", val("SELECT count(*) FROM herbewerking WHERE batch_id=%s",(hb2,)) == 0)
    # Afzonderlijk eigenaar-fixturebesluit; de bevestigde API-route wordt elders getest.
    con.execute("INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door) VALUES (%s,'vrijgegeven','afzonderlijk kwaliteitsbesluit',%s)",(hb2,mes_quality_decider))
    h2 = val("SELECT maak_herbewerking('B-2026-0802', 'PS2', 'opnieuw mengen', %s)", (mes_quality_decider,))
    faalt("Intrekken zonder reden", "SELECT trek_herbewerking_in(%s, '', %s)", (h2, mes_quality_decider), "reden")
    con.execute("SELECT trek_herbewerking_in(%s, 'toch niet nodig', %s)", (h2, mes_quality_decider))
    check("Ingetrokken: batch gaat gewoon verder met PS4", val("SELECT stand FROM herbewerking_stand WHERE id = %s", (h2,)) == "ingetrokken" and "B-2026-0802" in voorraad("PS4"))
    faalt("Intrekken kan maar één keer", "SELECT trek_herbewerking_in(%s, 'x', %s)", (h2, mes_quality_decider), "al gestart of ingetrokken")
    h3 = val("SELECT maak_herbewerking('B-2026-0802', 'PS1', 'grondstof verkeerd', %s)", (pm,))
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'in_beoordeling','toch afkeuren',%s)", (hb2, mes_quality_decider))
    con.execute("INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (%s,'afgekeurd','afvoeren',%s)", (hb2, mes_quality_decider))
    check("Batch afgekeurd: open herbewerking vervalt", val("SELECT stand FROM herbewerking_stand WHERE id = %s", (h3,)) == "ingetrokken")
    # Lot: opdracht vooraf; de oude functie zonder opdracht blijft werken (oudere invoerschermen, D18).
    faalt("Batch die in een lot zit", "SELECT maak_herbewerking((SELECT batchnummer FROM batch WHERE lot_id = %s LIMIT 1), 'PS3', 'x', %s)", (lot, mes_quality_decider), "zit al in een lot")
    hl = val("SELECT maak_herbewerking((SELECT lotnummer FROM lot WHERE id = %s), 'PS17', 'opnieuw drogen', %s)", (lot, mes_quality_decider))
    check("Lot: herbewerking te plannen, lot staat in de werkvoorraad van PS17", val("SELECT stand FROM herbewerking_stand WHERE id = %s", (hl,)) == "te_plannen"
          and val("SELECT lotnummer FROM lot WHERE id = %s", (lot,)) in voorraad("PS17"))
    rl = val("SELECT start_herbewerking(%s, 'PS17', 'opnieuw drogen', %s, %s)", (lot, pc, op))
    check("Start via de oude functie koppelt aan de opdracht", val("SELECT stapregistratie_id FROM herbewerking WHERE id = %s", (hl,)) == rl)
    check("Geen nieuwe opdrachtloze herbewerking",
          val("SELECT count(*) FROM herbewerking_stand WHERE lot_id = %s AND door IS NULL", (lot,)) == 0)

    print("\nKeuring door Kwaliteit (#64)")
    con.execute("UPDATE veld SET gemeten_door = 'kwaliteit' WHERE code IN ('S18.3', 'S5.2')")
    kw_op = val("SELECT operator_van_account(id) FROM gebruiker WHERE gebruikersnaam='mes.quality'")
    check("Kwaliteit heeft een naam voor de invoer", kw_op is not None)
    kb = batch_met("B-2026-0971", prd["PRD-A"])
    for k in range(1, 5):
        doe(kb, f"PS{k}")
    r5 = val("SELECT start_stap('PS5', %s, NULL, %s, %s)", (kb, pc, op))
    faalt("Operator vult een veld van Kwaliteit niet in",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,410,%s)", (r5, veld["S5.2"], op), "meet Kwaliteit")
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)", (r5, veld["S5.1"], op))
    con.execute("SELECT rond_stap_af(%s)", (r5,))
    check("Afronden kan zonder de meting van Kwaliteit", val("SELECT status FROM stapregistratie WHERE id = %s", (r5,)) == "afgerond")
    k5 = val("SELECT id FROM keuring WHERE stapregistratie_id = %s", (r5,))
    check("Na afronden wacht de stap op Kwaliteit, met een melding", k5 is not None
          and val("SELECT count(*) FROM melding WHERE bron_id = %s AND 'kwaliteit' = ANY(voor_rollen)", (k5,)) == 1)
    # D204: wie meet krijgt de melding ook, ziet haar tot er is gemeten, en krijgt na een uur een dringende.
    con.execute("BEGIN")
    meter204 = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.quality'")
    task204 = lambda who, kind="keuring": val("SELECT notification_task_open(%s,%s,%s,%s)", (who, kind, k5, prd["PRD-A"]))
    late204 = lambda: val("SELECT count(*) FROM melding WHERE soort='meting_te_laat' AND bron_id=%s", (k5,))
    check("D204 melding ook voor wie meet, zonder beslisrecht", val("SELECT voor_rollen FROM melding WHERE bron_id=%s", (k5,)) == ["kwaliteit", "kwaliteit_meten"]
          and val("SELECT notification_permits(%s,ARRAY['kwaliteit_meten'],NULL) AND NOT notification_permits(%s,ARRAY['kwaliteit'],NULL)", (meter204, meter204)))
    con.execute("SELECT quality_notifications_refresh()")
    check("D204 binnen het uur nog geen dringende melding", late204() == 0 and task204(meter204))
    con.execute("SET LOCAL session_replication_role = replica")
    con.execute("UPDATE keuring SET aangemaakt_op=now()-interval '61 minutes' WHERE id=%s", (k5,))
    con.execute("SET LOCAL session_replication_role = origin")
    con.execute("SELECT quality_notifications_refresh()"); con.execute("SELECT quality_notifications_refresh()")
    check("D204 na een uur precies één dringende melding", late204() == 1 and val("SELECT ernst FROM melding WHERE soort='meting_te_laat' AND bron_id=%s", (k5,)) == "kritiek")
    # D205: de tijd is per product en keuring in te stellen; langer zetten haalt een melding weg die nog niet te laat is.
    limit205 = "INSERT INTO inspection_wait_limit(product_id,processtap_id,wait_minutes) SELECT %s,id,%s FROM processtap WHERE code='PS5' ON CONFLICT (product_id,processtap_id) DO UPDATE SET wait_minutes=EXCLUDED.wait_minutes"
    con.execute(limit205, (prd["PRD-B"], 240))
    check("D205 de tijd van een ander product telt niet", task204(meter204, "meting_te_laat"))
    con.execute(limit205, (prd["PRD-A"], 90))
    check("D205 langere tijd: na 61 minuten nog niet te laat", not task204(meter204, "meting_te_laat"))
    con.execute(limit205, (prd["PRD-A"], 45))
    con.execute("SET LOCAL session_replication_role = replica")
    con.execute("DELETE FROM melding WHERE soort='meting_te_laat' AND bron_id=%s", (k5,))
    con.execute("UPDATE keuring SET aangemaakt_op=now()-interval '44 minutes' WHERE id=%s", (k5,))
    con.execute("SET LOCAL session_replication_role = origin")
    con.execute("SELECT quality_notifications_refresh()")
    before205 = late204()
    con.execute("SET LOCAL session_replication_role = replica")
    con.execute("UPDATE keuring SET aangemaakt_op=now()-interval '46 minutes' WHERE id=%s", (k5,))
    con.execute("SET LOCAL session_replication_role = origin")
    con.execute("SELECT quality_notifications_refresh()")
    check("D205 kortere tijd: na 45 minuten te laat, met die tijd in de melding", before205 == 0 and late204() == 1
          and "meer dan 45 minuten" in val("SELECT tekst FROM melding WHERE soort='meting_te_laat' AND bron_id=%s", (k5,)))
    check("D205 tijd in gewone woorden", val("SELECT ARRAY[inspection_wait_text(60),inspection_wait_text(90),inspection_wait_text(240),inspection_wait_text(1440),inspection_wait_text(2880)]")
          == ["1 uur", "90 minuten", "4 uur", "1 dag", "2 dagen"])
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,410,%s)", (r5, veld["S5.2"], kw_op))
    check("D204 na het meten is de taak weg voor wie meet, en blijft het besluit over",
          not task204(meter204) and not task204(meter204, "meting_te_laat") and task204(mes_quality_decider))
    con.execute("ROLLBACK")
    check("Volgende stap nog niet in de werkvoorraad", "B-2026-0971" not in voorraad("PS6"))
    check("... en PS5 ook niet opnieuw", "B-2026-0971" not in voorraad("PS5"))
    faalt("PS6 starten kan niet", "SELECT start_stap('PS6', %s, NULL, %s, %s)", (kb, pc, op), "Wacht op Kwaliteit")
    faalt("D101 oude kwaliteitsrol zonder grant beslist niet over keuring",
          "SELECT beslis_keuring(%s,'vrijgegeven',NULL,%s)",(k5,kw),"MES-keuringsbeslisbevoegdheid")
    faalt("Vrijgeven zonder meting", "SELECT beslis_keuring(%s, 'vrijgegeven', NULL, %s)", (k5, mes_quality_decider), "Nog niet gemeten: S5.2")
    faalt("Ploegleider beslist niet over een keuring", "SELECT beslis_keuring(%s, 'vrijgegeven', NULL, %s)", (k5, pl), "MES-keuringsbeslisbevoegdheid")
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,412,%s)", (r5, veld["S5.2"], kw_op))
    check("Kwaliteit meet na het afronden", val("SELECT count(*) FROM waarde WHERE stapregistratie_id = %s AND veld_id = %s", (r5, veld["S5.2"])) == 1)
    con.execute("SELECT beslis_keuring(%s, 'vrijgegeven', NULL, %s)", (k5, mes_quality_decider))
    con.execute("SELECT beslis_keuring(%s, 'vrijgegeven', NULL, %s)", (k5, mes_quality_decider))
    check("Vrijgegeven (twee keer versturen mag): PS6 in de werkvoorraad", "B-2026-0971" in voorraad("PS6"))
    faalt("Na de vrijgave meet Kwaliteit niet meer zonder correctie",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,1,%s)", (r5, veld["S5.1"], kw_op), "")
    # Herbewerken: terug naar PS5.
    doe(kb, "PS6"); doe(kb, "PS7")
    kb2 = batch_met("B-2026-0972", prd["PRD-A"])
    for k in range(1, 5):
        doe(kb2, f"PS{k}")
    r5b = val("SELECT start_stap('PS5', %s, NULL, %s, %s)", (kb2, pc, op))
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)", (r5b, veld["S5.1"], op))
    con.execute("SELECT rond_stap_af(%s)", (r5b,))
    k5b = val("SELECT id FROM keuring WHERE stapregistratie_id = %s", (r5b,))
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,470,%s)", (r5b, veld["S5.2"], kw_op))
    faalt("Herbewerken zonder reden", "SELECT beslis_keuring(%s, 'herbewerken', '', %s)", (k5b, mes_quality_decider), "reden")
    con.execute("SELECT beslis_keuring(%s, 'herbewerken', 'te zwaar', %s, 'PS5')", (k5b, mes_quality_decider))
    check("Herbewerken: opdracht terug naar PS5, batch staat daar klaar",
          val("SELECT stand FROM herbewerking_stand WHERE id = (SELECT herbewerking_id FROM keuring WHERE id = %s)", (k5b,)) == "te_plannen"
          and "B-2026-0972" in voorraad("PS5") and "B-2026-0972" not in voorraad("PS6"))
    r5c = val("SELECT start_stap('PS5', %s, NULL, %s, %s)", (kb2, pc, op))
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,80.5,%s)", (r5c, veld["S5.1"], op))
    con.execute("SELECT rond_stap_af(%s)", (r5c,))
    k5c = val("SELECT id FROM keuring WHERE stapregistratie_id = %s", (r5c,))
    check("De herbewerkte stap wacht opnieuw op Kwaliteit", k5c is not None and k5c != k5b)
    # Afkeuren: keurresultaat NOK.
    con.execute("SELECT beslis_keuring(%s, 'afgekeurd', 'veel te zwaar', %s)", (k5c, mes_quality_decider))
    check("Afkeuren: batch afgekeurd, met in beoordeling ervoor",
          val("SELECT status FROM batch WHERE id = %s", (kb2,)) == "afgekeurd"
          and [r[0] for r in con.execute("SELECT besluit FROM batch_besluit WHERE batch_id = %s ORDER BY besloten_op", (kb2,))][-2:] == ["in_beoordeling", "afgekeurd"])
    # Lot: na PS18 pas gereed na de vrijgave.
    lots = {r[0]: r[1] for r in con.execute("SELECT lotnummer, id FROM lot WHERE status = 'gereed'")}
    lk = next(iter(lots.values()))
    hk = val("SELECT maak_herbewerking((SELECT lotnummer FROM lot WHERE id = %s), 'PS18', 'opnieuw meten', %s)", (lk, mes_quality_decider))
    r18k = val("SELECT start_stap('PS18', NULL, %s, %s, %s)", (lk, pc, op))
    for code in ("S18.1", "S18.2"):
        con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,%s,%s,%s)",
                    (r18k, veld[code], 80 if soort[code] == "procesparameter" else None, 81 if code.endswith(".1") else 1640, op))
    con.execute("SELECT rond_stap_af(%s)", (r18k,))
    check("Lot na PS18 nog niet gereed: wacht op Kwaliteit", val("SELECT status FROM lot WHERE id = %s", (lk,)) == "in_productie")
    k18 = val("SELECT id FROM keuring WHERE stapregistratie_id = %s", (r18k,))
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,3.1,%s)", (r18k, veld["S18.3"], kw_op))
    con.execute("SELECT beslis_keuring(%s, 'vrijgegeven', 'droog genoeg', %s)", (k18, mes_quality_decider))
    check("Na de vrijgave is het lot gereed", val("SELECT status FROM lot WHERE id = %s", (lk,)) == "gereed")

    print("\nEen gestarte stap overnemen (#55)")
    ob = val("SELECT id FROM operator WHERE naam = 'Operator B'")
    pc2 = val("SELECT id FROM pc WHERE naam = 'PC-02'")
    bo = nieuwe_batch("B-2026-0973")
    ro = val("SELECT start_stap('PS1', %s, NULL, %s, %s)", (bo, pc, op))
    vul_in(ro, 1)
    con.execute("SELECT rond_stap_af(%s, %s, %s)", (ro, ob, pc2))
    check("Operator B rondt op PC-02 af wat Operator A op PC-01 startte",
          con.execute("""SELECT r.status = 'afgerond' AND o.naam = 'Operator A' AND a.naam = 'Operator B' AND p.naam = 'PC-02'
                           FROM stapregistratie r JOIN operator o ON o.id = r.operator_id
                           JOIN operator a ON a.id = r.afgerond_door JOIN pc p ON p.id = r.afgerond_pc_id
                          WHERE r.id = %s""", (ro,)).fetchone()[0])
    faalt("Afgerond door kan daarna niet meer veranderen",
          "UPDATE stapregistratie SET afgerond_door = %s WHERE id = %s", (op, ro), "kan niet meer veranderen")

    print("\nNainvoeren na papier (#75)")
    import json
    con.execute("UPDATE veld SET gemeten_door = 'productie' WHERE processtap_id IN (SELECT id FROM processtap WHERE soort = 'proces')")   # de keuringstest hierboven zette velden op Kwaliteit
    pl = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'ploegleider1'")
    opa = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'operator.a'")
    bn = nieuwe_batch("B-2026-0974")
    nu = val("SELECT clock_timestamp()")
    w1 = json.dumps([{"veldcode": "S1.1", "setting": 80, "gemeten": 81}, {"veldcode": "S1.2", "gemeten": 410}])
    g1 = json.dumps([{"code": "GS-A", "partij": "LEV-PAPIER-01", "hoeveelheid": 120}])
    na = "SELECT lever_stap_na(%s, %s, NULL, %s, %s, %s, %s, %s, %s, %s, %s)"
    faalt("Een operator kan niet nainvoeren", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "storing", opa, w1, g1), "MES-bevoegdheid")
    faalt("D101 oude ploegleider zonder grant kan niet nainvoeren", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "storing", pl, w1, g1), "MES-bevoegdheid")
    faalt("D101 oude beheerder zonder grant kan niet nainvoeren", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "storing", bh, w1, g1), "MES-bevoegdheid")
    faalt("Zonder reden kan niet", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "  ", mes_corrector, w1, g1), "reden")
    faalt("Meer dan 7 dagen terug kan niet", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(days=8), nu - dt.timedelta(days=8, hours=-1), "storing", mes_corrector, w1, g1), "7 dagen")
    faalt("Einde in de toekomst kan niet", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=1), nu + dt.timedelta(hours=1), "storing", mes_corrector, w1, g1), "toekomst")
    faalt("Einde vóór het begin kan niet", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=1), nu - dt.timedelta(hours=2), "storing", mes_corrector, w1, g1), "na het begin")
    # De eerdere kwalificatietest heeft voor execution.record een fictieve
    # opleiding verplicht gemaakt. Toets die eis ook bij papieren nalevering,
    # en geef uitsluitend deze testidentiteit de passende fictieve kwalificatie.
    check("D101 supervisor zonder vereiste kwalificatie mag niet registreren",
          not val("SELECT authorization_permits(%s,'execution.record',NULL,(SELECT product_id FROM batch WHERE id=%s),NULL)", (mes_corrector,bn)))
    faalt("D101 papieren nalevering zonder kwalificatie geweigerd", na,
          ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "storing", mes_corrector, w1, g1), "MES-bevoegdheid")
    con.execute("INSERT INTO personnel_qualification(user_id,qualification_code) VALUES (%s,'test_training')", (mes_corrector,))
    for permission in ("execution.correct","execution.start","execution.record","execution.complete","execution.lot.create"):
        check("D101 bevoegde gekwalificeerde supervisor: "+permission,
              val("SELECT authorization_permits(%s,%s,NULL,(SELECT product_id FROM batch WHERE id=%s),NULL)", (mes_corrector,permission,bn)))
    rn = val(na, ("PS1", "B-2026-0974", pc, op, nu - dt.timedelta(hours=3), nu - dt.timedelta(hours=2), "server en pc uit", mes_corrector, w1, g1))
    r = con.execute("""SELECT status, gestart_op, afgerond_op, nageleverd_door, nageleverd_reden, afgerond_door,
                              (SELECT count(*) FROM waarde w WHERE w.stapregistratie_id = r.id AND w.ingevoerd_op = r.afgerond_op)
                         FROM stapregistratie r WHERE id = %s""", (rn,)).fetchone()
    check("Nageleverd: afgerond met de tijden van het papier, waarden op het einde",
          r[0] == "afgerond" and r[1] == nu - dt.timedelta(hours=3) and r[2] == nu - dt.timedelta(hours=2) and r[6] == 2, str(r))
    check("Nageleverd: wie, waarom, en de operator van het papier", r[3] == mes_corrector and r[4] == "server en pc uit" and r[5] == op)
    check("Nageleverd: in het logboek",
          val("SELECT count(*) FROM config_log WHERE tabel = 'nalevering' AND record_id = %s", (rn,)) == 1)
    w2 = json.dumps([{"veldcode": c, "setting": 80 if soort[c] == "procesparameter" else None, "gemeten": 81 if c.endswith(".1") else 410}
                     for c in sorted(veld) if c.startswith("S2.")])
    faalt("Begin vóór het einde van de vorige stap kan niet", na,
          ("PS2", "B-2026-0974", pc, op, nu - dt.timedelta(hours=2, minutes=30), nu - dt.timedelta(hours=1), "storing", mes_corrector, w2, "[]"), "vóór het einde van de vorige stap")
    faalt("Gewone regels gelden: verplicht veld ontbreekt", na,
          ("PS2", "B-2026-0974", pc, op, nu - dt.timedelta(hours=2), nu - dt.timedelta(hours=1), "storing", mes_corrector, "[]", "[]"), "Nog niet ingevuld")
    check("Na een geweigerde nalevering staat er niets half",
          val("SELECT count(*) FROM stapregistratie r JOIN processtap s ON s.id = r.processtap_id WHERE r.batch_id = %s AND s.code = 'PS2'", (bn,)) == 0)
    # Lot samenstellen van papier: 4 batches door PS15, dan PS16 nainvoeren.
    lb = [nieuwe_batch(f"B-2026-097{i}") for i in range(5, 9)]
    for x in lb:
        doorloop(x, 1, 15)
    begin = val("SELECT max(afgerond_op) + interval '1 second' FROM stapregistratie WHERE batch_id = ANY(%s)", (lb,))
    con.execute("SELECT pg_sleep(1.2)")
    eind = val("SELECT clock_timestamp()")
    w16 = json.dumps([{"veldcode": c, "setting": 80 if soort[c] == "procesparameter" else None, "gemeten": 81 if c.endswith(".1") else 1640}
                      for c in sorted(veld) if c.startswith("S16.")])
    rl = val("SELECT lever_stap_na('PS16', 'L-2026-0975', %s, %s, %s, %s, %s, %s, %s, %s, '[]')",
             ([f"B-2026-097{i}" for i in range(5, 9)], pc, op, begin, eind, "lot op papier samengesteld", mes_corrector, w16))
    lr = con.execute("""SELECT l.aangemaakt_op, r.gestart_op, r.afgerond_op, r.status, (SELECT count(*) FROM batch b WHERE b.lot_id = l.id)
                          FROM stapregistratie r JOIN lot l ON l.id = r.lot_id WHERE r.id = %s""", (rl,)).fetchone()
    check("Lot nageleverd: 4 batches, met de tijden van het papier",
          lr[0] == begin and lr[1] == begin and lr[2] == eind and lr[3] == "afgerond" and lr[4] == 4, str(lr))

    print("\nBegrensde wachtwoordcontrole (D99)")
    check("Gedeeld account kan niet authenticeren", one("SELECT * FROM inloggen('operator','demo',NULL)") is None)
    auth_test = val("INSERT INTO gebruiker (gebruikersnaam,rol,wachtwoord_hash) VALUES ('mes.auth.test','planner',wachtwoord_hash('test-wachtwoord')) RETURNING id")
    for _ in range(5):
        check("Onjuiste herbevestiging geweigerd", val("SELECT change_password_confirmed(%s,'fout','nieuw-wachtwoord')",(auth_test,)) == "denied")
    check("Mislukte herbevestiging blijft geregistreerd", val("SELECT count(*) FROM inlogpoging WHERE gebruikersnaam='mes.auth.test' AND uitkomst='mislukt'") == 5)
    check("Ook juiste wachtwoordwijziging tijdelijk geblokkeerd", val("SELECT change_password_confirmed(%s,'test-wachtwoord','nieuw-wachtwoord')",(auth_test,)) == "locked")
    print("\nEigen wachtwoord na een tijdelijk wachtwoord (#76)")
    tg = val("INSERT INTO gebruiker (gebruikersnaam, rol, wachtwoord_hash, wachtwoord_wijzigen) VALUES ('tijdelijk.t', 'planner', wachtwoord_hash('tijdelijk-1'), true) RETURNING id")
    faalt("Huidig wachtwoord moet kloppen", "SELECT wijzig_eigen_wachtwoord(%s, 'fout', 'nieuw-wachtwoord')", (tg,), "klopt niet")
    faalt("Minstens 8 tekens", "SELECT wijzig_eigen_wachtwoord(%s, 'tijdelijk-1', 'kort')", (tg,), "minstens 8")
    faalt("Niet hetzelfde als het tijdelijke", "SELECT wijzig_eigen_wachtwoord(%s, 'tijdelijk-1', 'tijdelijk-1')", (tg,), "ander wachtwoord")
    con.execute("SELECT wijzig_eigen_wachtwoord(%s, 'tijdelijk-1', 'eigen-wachtwoord')", (tg,))
    check("Gewijzigd: niet meer tijdelijk, inloggen met het nieuwe",
          con.execute("SELECT NOT wachtwoord_wijzigen AND wachtwoord_hash = public.crypt('eigen-wachtwoord', wachtwoord_hash) FROM gebruiker WHERE id = %s", (tg,)).fetchone()[0])
    check("Wachtwoorden niet in het logboek",
          val("SELECT count(*) FROM config_log WHERE tabel = 'gebruiker' AND record_id = %s AND (nieuw ? 'wachtwoord_hash')", (tg,)) == 0)

    print("\nIets melden (#78)")
    import uuid
    mid = str(uuid.uuid4())
    faalt("Een melding van minder dan 3 tekens kan niet", "SELECT meld_iets(%s, %s, %s, %s, 'PS3', NULL, ' a ')", (mid, pl, op, pc), "minstens 3 tekens")
    con.execute("SELECT meld_iets(%s, %s, %s, %s, 'PS3', 'invoer: stap', 'Knop Opslaan staat te ver weg')", (mid, pl, op, pc))
    con.execute("SELECT meld_iets(%s, %s, %s, %s, 'PS3', 'invoer: stap', 'Knop Opslaan staat te ver weg')", (mid, pl, op, pc))
    check("Twee keer versturen (wachtrij) geeft één melding", val("SELECT count(*) FROM terugmelding WHERE id = %s", (mid,)) == 1)
    bh = val("SELECT id FROM gebruiker WHERE gebruikersnaam = 'beheerder1'")
    con.execute("SELECT handel_terugmelding_af(%s, %s, ' #80 ')", (mid, bh))
    check("Afgehandeld met notitie", con.execute("SELECT status = 'afgehandeld' AND notitie = '#80' AND afgehandeld_door = %s FROM terugmelding WHERE id = %s", (bh, mid)).fetchone()[0])
    faalt("Niet twee keer afhandelen", "SELECT handel_terugmelding_af(%s, %s, NULL)", (mid, bh), "al afgehandeld")

    print("\nKeuringsstappen en specificaties (#80, D73)")
    con.execute("SELECT zet_route(%s, %s)", (prd["PRD-C"], route_c_keuring))
    kw_op = val("SELECT operator_van_account(id) FROM gebruiker WHERE gebruikersnaam='mes.quality'")
    tk = batch_met("B-2026-0980", prd["PRD-C"])
    for code in ["PS1", "PS2", "PS3"]:
        doe(tk, code)
    check("Werkvoorraad TK1 toont de batch na PS3", "B-2026-0980" in voorraad("TK1"))
    faalt("Een operator start geen keuringsstap", "SELECT start_stap('TK1', %s, NULL, %s, %s)", (tk, pc, op), "is een keuring")
    faalt("Nainvoeren van een keuring kan niet", "SELECT lever_stap_na('TK1', 'B-2026-0980', NULL, %s, %s, now() - interval '2 hours', now() - interval '1 hour', 'papier', %s, '[]', '[]')",
          (pc, kw_op, pl), "is een keuring")
    legacy_kw_op = val("SELECT operator_van_account(%s)", (kw,))
    faalt("D101 oude kwaliteitsrol zonder grant start geen keuring",
          "SELECT start_stap('TK1', %s, NULL, %s, %s)", (tk, pc, legacy_kw_op), "MES-keuringsbevoegdheid")
    con.execute("UPDATE gebruiker SET rol='pending' WHERE gebruikersnaam='mes.quality'")
    check("D101 kwaliteitsidentiteit zonder legacyrol heeft startpermission",
          val("SELECT authorization_permits(id,'inspection.start',NULL,%s,NULL) FROM gebruiker WHERE gebruikersnaam='mes.quality'", (prd["PRD-C"],)))
    rtk = val("SELECT start_stap('TK1', %s, NULL, %s, %s)", (tk, pc, kw_op))
    check("Kwaliteit start TK1: meteen afgerond, keuring open",
          one("SELECT r.status, k.status FROM stapregistratie r JOIN keuring k ON k.stapregistratie_id = r.id WHERE r.id = %s", (rtk,)) == ("afgerond", "open"))
    faalt("PS4 wacht op de keuring", "SELECT start_stap('PS4', %s, NULL, %s, %s)", (tk, pc, op), "wacht op Kwaliteit")
    veld_tk = {c: i for c, i in con.execute("SELECT code, id FROM veld WHERE code LIKE 'TK%%' OR code LIKE 'EK%%'")}
    spec_tk1 = val("SELECT id FROM specificatie WHERE processtap_id = %s AND status = 'vastgesteld'", (sid["TK1"],))
    faalt("D101 oude kwaliteitsrol zonder grant meet niet",
          "INSERT INTO waarde(stapregistratie_id,veld_id,gemeten,ingevoerd_door) VALUES (%s,%s,4.4,%s)",
          (rtk,veld_tk["TK1.1"],legacy_kw_op),"MES-meetbevoegdheid")
    w = one("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s, %s, 4.4, %s) RETURNING markering, grens_max::float, specificatie_id",
            (rtk, veld_tk["TK1.1"], kw_op))
    check("Meting getoetst aan de specificatie: max 4,0, buiten grens, versie bewaard", w == ("buiten_grens", 4.0, spec_tk1), str(w))
    faalt("Een operator meet niet in een keuringsstap", "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s, %s, 250, %s)",
          (rtk, veld_tk["TK1.2"], op), "meet Kwaliteit")
    faalt("Een veld van Productie in een keuringsstap kan niet",
          "INSERT INTO veld (processtap_id, code, naam, soort, volgnummer, gemeten_door) VALUES (%s, 'TK1.9', 'Test', 'overig', 9, 'productie')", (sid["TK1"],), "meet Kwaliteit")
    faalt("Een processtap met velden van Productie wordt geen keuringsstap", "UPDATE processtap SET soort = 'keuring' WHERE code = 'PS4'", (), "velden van Productie")
    faalt("De lotstap wordt geen keuringsstap", "UPDATE processtap SET soort = 'keuring' WHERE code = 'PS16'", (), "")
    faalt("Een specificatie hoort bij een keuringsstap", "INSERT INTO specificatie (product_id, processtap_id, versie) VALUES (%s, %s, 1)", (prd["PRD-C"], sid["PS3"]), "keuringsstap")
    faalt("Een vastgestelde specificatie verandert niet", "UPDATE specificatie_regel SET grens_max = 5 WHERE specificatie_id = %s", (spec_tk1,), "verandert niet")
    faalt("Een vastgestelde specificatie gaat niet weg", "DELETE FROM specificatie WHERE id = %s", (spec_tk1,), "Alleen een concept")
    faalt("Een operator maakt geen specificatie", "SELECT nieuwe_specificatie(%s, %s, %s)", (prd["PRD-C"], sid["TK1"], acc_a), "Alleen Kwaliteit")
    faalt("Geen specificatie voor een keuringsstap buiten de route", "SELECT nieuwe_specificatie(%s, %s, %s)", (prd["PRD-A"], sid["TK1"], kw), "hoort niet bij de route")
    v2 = val("SELECT nieuwe_specificatie(%s, %s, %s)", (prd["PRD-C"], sid["TK1"], kw))
    check("Nieuwe versie: concept 2 met de regels van versie 1",
          one("SELECT versie, status FROM specificatie WHERE id = %s", (v2,)) == (2, "concept")
          and val("SELECT count(*) FROM specificatie_regel WHERE specificatie_id = %s", (v2,)) == 2)
    check("Nog een keer: hetzelfde concept", val("SELECT nieuwe_specificatie(%s, %s, %s)", (prd["PRD-C"], sid["TK1"], kw)) == v2)
    con.execute("UPDATE specificatie_regel SET grens_max = 4.5 WHERE specificatie_id = %s AND veld_id = %s", (v2, veld_tk["TK1.1"]))
    faalt("Een veld van een andere stap in de specificatie kan niet", "INSERT INTO specificatie_regel (specificatie_id, veld_id, grens_max) VALUES (%s, %s, 1)", (v2, veld_tk["EK.1"]), "hoort niet bij")
    faalt("Een regel zonder minimum en maximum kan niet", "INSERT INTO specificatie_regel (specificatie_id, veld_id) VALUES (%s, %s)", (v2, veld_tk["TK1.2"]), "check")
    check("Concept geldt nog niet", val("SELECT grens_max::float FROM grenzen_van(%s, %s)", (veld_tk["TK1.1"], prd["PRD-C"])) == 4.0)
    con.execute("SELECT stel_specificatie_vast(%s, %s)", (v2, kw))
    check("Vastgesteld: versie 2 geldt, versie 1 vervallen",
          val("SELECT grens_max::float FROM grenzen_van(%s, %s)", (veld_tk["TK1.1"], prd["PRD-C"])) == 4.5
          and val("SELECT status FROM specificatie WHERE id = %s", (spec_tk1,)) == "vervallen")
    check("De eerdere meting houdt de grens van versie 1", val("SELECT grens_max::float FROM waarde WHERE stapregistratie_id = %s AND veld_id = %s", (rtk, veld_tk["TK1.1"])) == 4.0)
    faalt("Een vastgesteld concept nog eens vaststellen kan niet", "SELECT stel_specificatie_vast(%s, %s)", (v2, kw), "Alleen een concept")
    v3 = val("SELECT nieuwe_specificatie(%s, %s, %s)", (prd["PRD-C"], sid["TK1"], kw))
    con.execute("DELETE FROM specificatie WHERE id = %s", (v3,))
    check("Een concept weggooien kan, met zijn regels", val("SELECT count(*) FROM specificatie WHERE id = %s", (v3,)) == 0
          and val("SELECT count(*) FROM specificatie_regel WHERE specificatie_id = %s", (v3,)) == 0)
    check("Specificaties staan in het logboek", val("SELECT count(*) FROM config_log WHERE tabel = 'specificatie'") >= 3)
    print("\nTikfout in een meting van Kwaliteit en toelichting (D192, D193)")
    con.execute("BEGIN")
    try:
        gen=lambda: str(uuid.uuid4())
        def refuse(label,sql,params=(),bevat="",sqlstate=None):
            con.execute("SAVEPOINT d192"); faalt(label,sql,params,bevat,sqlstate)
            con.execute("ROLLBACK TO SAVEPOINT d192"); con.execute("RELEASE SAVEPOINT d192")
        def als(naam):
            con.execute("RESET ROLE"); con.execute("SET ROLE mes_app")
            con.execute("SELECT set_config('fabriek.execution_proof',(SELECT session_proof FROM execution_session_login(%s,'demo',NULL)),true)",(naam,))
        actueel=lambda code: one("SELECT id,gemeten::float,gecorrigeerd_door FROM waarde_actueel WHERE stapregistratie_id=%s AND veld_id=%s",(rtk,veld_tk[code]))
        meld="SELECT measurement_correction_report(%s,%s,NULL,%s::numeric,%s,%s)"
        beslis="SELECT measurement_correction_decide(%s,%s,%s,%s)"
        con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s, %s, 250, %s)", (rtk, veld_tk["TK1.2"], kw_op))
        origineel=actueel("TK1.1")
        als("mes.operator")
        refuse("D192 een operator meldt geen tikfout van Kwaliteit",meld,(gen(),origineel[0],3.4,"cijfers verwisseld",pc),"Geen bevoegdheid","42501")
        als("mes.quality")
        eerste=gen()
        con.execute(meld,(eerste,origineel[0],3.4,"cijfers verwisseld",pc)); con.execute(meld,(eerste,origineel[0],3.4,"cijfers verwisseld",pc))
        con.execute("RESET ROLE")
        check("D192 melden verandert de waarde niet; opnieuw versturen geeft één melding",actueel("TK1.1")==origineel
              and val("SELECT count(*) FROM measurement_correction_request WHERE registration_id=%s",(rtk,))==1)
        check("D192 melding alleen voor Kwaliteit, met het product",one("SELECT voor_rollen,product_id FROM melding WHERE bron_id=%s",(eerste,))==(["kwaliteit"],prd["PRD-C"]))
        als("mes.quality")
        refuse("D192 hetzelfde nummer met een andere waarde",meld,(eerste,origineel[0],3.5,"cijfers verwisseld",pc),"andere melding","23505")
        refuse("D192 één open melding per veld",meld,(gen(),origineel[0],3.6,"nog een keer",pc),"staat al een melding open","55000")
        refuse("D192 zonder beslisrecht geen beoordeling",beslis,(eerste,"accepted",None,"demo"),"beslisrecht van Kwaliteit","42501")
        con.execute("RESET ROLE")
        refuse("D192 geen vrijgave met een open melding","SELECT beslis_keuring((SELECT id FROM keuring WHERE stapregistratie_id=%s),'vrijgegeven',NULL,%s)",(rtk,mes_quality_decider),"gemelde tikfout open","55000")
        als("mes.quality.approver")
        check("D192 onjuist wachtwoord: niets besloten",val(beslis,(eerste,"accepted",None,"fout"))=="denied")
        refuse("D192 afwijzen vraagt een reden",beslis,(eerste,"rejected",None,"demo"),"Geef een reden","22023")
        check("D192 iemand anders keurt goed",val(beslis,(eerste,"accepted",None,"demo"))=="decided")
        check("D192 opnieuw versturen geeft dezelfde uitkomst",val(beslis,(eerste,"accepted",None,"demo"))=="decided")
        refuse("D192 een afgehandelde melding verandert niet",beslis,(eerste,"rejected","toch niet","demo"),"al afgehandeld","55000")
        con.execute("RESET ROLE")
        hersteld=actueel("TK1.1")
        check("D192 de nieuwe waarde geldt, met de beslisser; de oude blijft",hersteld[1]==3.4 and hersteld[2]==mes_quality_decider
              and val("SELECT gemeten::float FROM waarde WHERE id=%s",(origineel[0],))==origineel[1]
              and val("SELECT count(*) FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s",(rtk,veld_tk["TK1.1"]))==2)
        als("mes.quality.approver")
        eigen=gen(); con.execute(meld,(eigen,hersteld[0],3.3,"zelf gemeld",pc))
        refuse("D192 je eigen melding beoordeel je niet",beslis,(eigen,"accepted",None,"demo"),"eigen melding","42501")
        als("mes.quality")
        refuse("D192 een ander trekt je melding niet in","SELECT measurement_correction_withdraw(%s)",(eigen,),"Alleen wie de tikfout meldde","42501")
        als("mes.quality.approver")
        con.execute("SELECT measurement_correction_withdraw(%s)",(eigen,)); con.execute("SELECT measurement_correction_withdraw(%s)",(eigen,))
        con.execute("RESET ROLE")
        check("D192 ingetrokken: niets veranderd",actueel("TK1.1")==hersteld and val("SELECT decision FROM measurement_correction_decision WHERE request_id=%s",(eigen,))=="withdrawn")
        # Dubbele invoer: wie de tweede waarde invoerde, kiest haar niet zelf; en met een open dubbele invoer geen vrijgave (#191).
        dubbel=gen(); approver_op=val("SELECT operator_van_account(%s)",(mes_quality_decider,))
        val("SELECT leg_invoerconflict_vast(%s,%s,NULL,3.9,%s,%s,%s)",(rtk,veld_tk["TK1.1"],approver_op,pc,dubbel))
        dubbel_id=val("SELECT id FROM invoerconflict WHERE invoer_id=%s",(dubbel,))
        refuse("#191 geen vrijgave met een open dubbele invoer","SELECT beslis_keuring((SELECT id FROM keuring WHERE stapregistratie_id=%s),'vrijgegeven',NULL,%s)",(rtk,mes_quality_decider),"dubbele invoer open","55000")
        refuse("#191 je eigen tweede waarde kies je niet","SELECT los_invoerconflict_op(%s,'nieuw',%s,'fictief')",(dubbel_id,mes_quality_decider),"eigen tweede waarde","42501")
        con.execute("SAVEPOINT afkeur")
        con.execute("SELECT beslis_keuring((SELECT id FROM keuring WHERE stapregistratie_id=%s),'afgekeurd','fictief',%s)",(rtk,mes_quality_decider))
        check("#191 afkeuren kan wel met een open dubbele invoer",val("SELECT status FROM keuring WHERE stapregistratie_id=%s",(rtk,))=="afgekeurd")
        con.execute("ROLLBACK TO SAVEPOINT afkeur")
        con.execute("SELECT los_invoerconflict_op(%s,'bestaand',%s,'fictief')",(dubbel_id,mes_quality_decider))
        # Toelichting: vrijwillig, alleen bij een afwijking, en verandert niets aan de meting.
        con.execute("INSERT INTO waarde (stapregistratie_id,veld_id,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door) "
                    "SELECT %s,%s,9,id,'fictief',%s FROM (SELECT id,set_config('fabriek.conflict','aan',true) FROM waarde_actueel WHERE stapregistratie_id=%s AND veld_id=%s) w",
                    (rtk,veld_tk["TK1.1"],mes_quality_decider,rtk,veld_tk["TK1.1"]))
        afwijkend=actueel("TK1.1"); tekst=gen()
        check("D193 fixture: de waarde valt buiten de grens",val("SELECT markering FROM waarde WHERE id=%s",(afwijkend[0],))!="ok")
        als("mes.operator")
        refuse("D193 een operator licht een meting van Kwaliteit niet toe","SELECT measurement_note_add(%s,%s,'fictief')",(gen(),afwijkend[0]),"Geen bevoegdheid","42501")
        als("mes.quality")
        refuse("D193 geen toelichting bij een waarde binnen de grenzen","SELECT measurement_note_add(%s,(SELECT id FROM waarde_actueel WHERE stapregistratie_id=%s AND veld_id=%s),'fictief')",(gen(),rtk,veld_tk["TK1.2"]),"binnen de grenzen","22023")
        for _ in range(2): con.execute("SELECT measurement_note_add(%s,%s,'monster was nog warm')",(tekst,afwijkend[0]))
        overzicht=one("SELECT notes,correction,recipe_code FROM measurement_review(ARRAY[%s]::uuid[]) WHERE field_id=%s",(rtk,veld_tk["TK1.1"]))
        check("D193 toelichting met naam bij de actuele waarde, één keer",[(n["note"],n["written_by"],n["current"]) for n in overzicht[0]]==[("monster was nog warm","mes.quality",True)] and overzicht[1] is None)
        refuse("D193 de app leest de toelichtingen niet rechtstreeks","SELECT * FROM measurement_note",(),"permission denied","42501")
        con.execute("RESET ROLE")
        check("D193 de toelichting verandert de meting niet",actueel("TK1.1")==afwijkend)
        refuse("D193 een toelichting blijft bewaard","DELETE FROM measurement_note",(),"blijven bewaard","55000")
        refuse("D192 een melding blijft bewaard","UPDATE measurement_correction_request SET reason='anders'",(),"blijven bewaard","55000")
        # Na het besluit verandert de waarde langs geen enkele weg.
        als("mes.quality"); laat=gen(); con.execute(meld,(laat,afwijkend[0],4,"te laat beoordeeld",pc)); con.execute("RESET ROLE")
        con.execute("UPDATE keuring SET status='afgekeurd',besloten_door=%s,besloten_op=now(),reden='fictief' WHERE stapregistratie_id=%s",(mes_quality_decider,rtk))
        als("mes.quality.approver")
        refuse("D192 na het besluit wordt een melding niet meer goedgekeurd",beslis,(laat,"accepted",None,"demo"),"al beslist","55000")
        check("D192 na het besluit kan een open melding nog worden afgewezen",val(beslis,(laat,"rejected","te laat","demo"))=="decided")
        refuse("D192 na het besluit geen nieuwe melding",meld,(gen(),afwijkend[0],4,"te laat",pc),"al beslist","55000")
        con.execute("SELECT measurement_note_add(%s,%s,'nagekomen uitleg')",(gen(),afwijkend[0])); con.execute("RESET ROLE")
        check("D193 toelichten kan ook na het besluit",val("SELECT count(*) FROM measurement_note WHERE value_id=%s",(afwijkend[0],))==2)
        refuse("#191 na het besluit geen tweede waarde meer","SELECT leg_invoerconflict_vast(%s,%s,NULL,3,%s,%s,%s)",(rtk,veld_tk["TK1.1"],approver_op,pc,gen()),"al beslist","55000")
        refuse("#191 na het besluit ook niet rechtstreeks","INSERT INTO waarde (stapregistratie_id,veld_id,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door) VALUES (%s,%s,3,%s,'fictief',%s)",
               (rtk,veld_tk["TK1.1"],afwijkend[0],mes_quality_decider),"al beslist","55000")
    finally:
        con.execute("ROLLBACK"); con.execute("RESET ROLE")

    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s, %s, 250, %s)", (rtk, veld_tk["TK1.2"], kw_op))
    con.execute("SELECT beslis_keuring((SELECT id FROM keuring WHERE stapregistratie_id = %s), 'vrijgegeven', NULL, %s)", (rtk, mes_quality_decider))
    r4 = val("SELECT start_stap('PS4', %s, NULL, %s, %s)", (tk, pc, op))
    check("Na de vrijgave gaat de batch verder met PS4", r4 is not None)

    print("\nConflicten bij gelijktijdige invoer (#85)")
    con.execute("UPDATE veld SET gemeten_door = 'productie' WHERE processtap_id = (SELECT id FROM processtap WHERE code = 'PS1')")
    bc = nieuwe_batch("B-2026-0991")
    rc = val("SELECT start_stap('PS1', %s, NULL, %s, %s)", (bc, pc, op))
    op_b = val("SELECT id FROM operator WHERE naam = 'Operator B'")
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,80,81,%s)", (rc, veld["S1.1"], op))
    check("Dezelfde waarde nog eens is geen conflict",
          val("SELECT leg_invoerconflict_vast(%s, %s, 80, 81, %s, %s)", (rc, veld["S1.1"], op_b, pc)) == "zelfde"
          and val("SELECT count(*) FROM invoerconflict WHERE stapregistratie_id = %s", (rc,)) == 0)
    inv = "11111111-1111-4111-8111-111111111111"
    check("Een andere waarde is een conflict",
          val("SELECT leg_invoerconflict_vast(%s, %s, 80, 83, %s, %s, %s)", (rc, veld["S1.1"], op_b, pc, inv)) == "conflict")
    val("SELECT leg_invoerconflict_vast(%s, %s, 80, 83, %s, %s, %s)", (rc, veld["S1.1"], op_b, pc, inv))
    check("Opnieuw versturen (zelfde id) maakt geen tweede conflict",
          val("SELECT count(*) FROM invoerconflict WHERE stapregistratie_id = %s", (rc,)) == 1)
    cid = val("SELECT id FROM invoerconflict WHERE invoer_id = %s", (inv,))
    check("De eerste waarde blijft staan tot er gekozen is",
          val("SELECT gemeten::float FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.1"])) == 81)
    check("Melding voor ploegleider en beheerder, met beide waarden",
          one("SELECT voor_rollen, tekst LIKE '%%81 en 83%%' FROM melding WHERE bron_id = %s", (cid,)) == (["ploegleider", "beheerder"], True))
    faalt("Een operator lost geen conflict op", "SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (cid, op_account), "MES-conflictbeslisbevoegdheid")
    faalt("Kwaliteit lost een conflict in een veld van Productie niet op", "SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (cid, kw), "MES-conflictbeslisbevoegdheid")
    faalt("Een conflict wijzig je niet zomaar", "UPDATE invoerconflict SET gemeten = 1 WHERE id = %s", (cid,), "niet gewijzigd")
    con.execute("SELECT los_invoerconflict_op(%s, 'nieuw', %s, 'weegschaal B is geijkt')", (cid, mes_corrector))
    w = one("SELECT gemeten::float, vervangt_waarde_id IS NOT NULL, correctie_reden FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.1"]))
    check("Kiezen voor de tweede: correctie met reden, origineel bewaard",
          w[0] == 83 and w[1] and "Operator B" in w[2] and "geijkt" in w[2]
          and val("SELECT count(*) FROM waarde WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.1"])) == 2)
    con.execute("SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (cid, mes_corrector))
    check("Hetzelfde besluit opnieuw versturen verandert niets",
          val("SELECT count(*) FROM waarde WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.1"])) == 2)
    faalt("Een opgelost conflict kies je niet opnieuw", "SELECT los_invoerconflict_op(%s, 'bestaand', %s)", (cid, bh), "al opgelost door mes.supervisor")
    con.execute("INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, ingevoerd_door) VALUES (%s,%s,'LEV-1',%s)", (rc, gs["GS-A"], op))
    check("Zelfde partij (andere hoofdletters) is geen conflict",
          val("SELECT leg_grondstofconflict_vast(%s, %s, ' lev-1', NULL, %s, %s)", (rc, gs["GS-A"], op_b, pc)) == "zelfde")
    check("Andere partij is een conflict",
          val("SELECT leg_grondstofconflict_vast(%s, %s, 'LEV-2', NULL, %s, %s)", (rc, gs["GS-A"], op_b, pc)) == "conflict")
    gcid = val("SELECT id FROM invoerconflict WHERE stapregistratie_id = %s AND grondstof_id IS NOT NULL", (rc,))
    con.execute("SELECT los_invoerconflict_op(%s, 'bestaand', %s)", (gcid, mes_corrector))
    check("Kiezen voor de eerste: partij blijft, conflict gesloten",
          val("SELECT partij FROM grondstof_gebruik_actueel WHERE stapregistratie_id = %s AND grondstof_id = %s", (rc, gs["GS-A"])) == "LEV-1"
          and val("SELECT status FROM invoerconflict WHERE id = %s", (gcid,)) == "bestaand")
    con.execute("UPDATE veld SET gemeten_door = 'kwaliteit' WHERE code = 'S1.2'")
    kw_op1 = val("SELECT operator_van_account(id) FROM gebruiker WHERE gebruikersnaam='mes.quality'")
    con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, ingevoerd_door) VALUES (%s,%s,410,%s)", (rc, veld["S1.2"], kw_op1))
    val("SELECT leg_invoerconflict_vast(%s, %s, NULL, 415, %s, %s)", (rc, veld["S1.2"], kw_op1, pc))
    kcid = val("SELECT id FROM invoerconflict WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.2"]))
    check("Conflict in een veld van Kwaliteit: melding voor Kwaliteit",
          val("SELECT voor_rollen FROM melding WHERE bron_id = %s", (kcid,)) == ["kwaliteit", "beheerder"])
    faalt("Een ploegleider lost een conflict van Kwaliteit niet op", "SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (kcid, mes_corrector), "MES-conflictbeslisbevoegdheid")
    faalt("D101 oude kwaliteitsrol zonder grant beslist niet",
          "SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (kcid, kw), "MES-conflictbeslisbevoegdheid")
    con.execute("SELECT los_invoerconflict_op(%s, 'nieuw', %s)", (kcid, mes_quality_decider))
    check("Kwaliteit kiest de tweede meting",
          val("SELECT gemeten::float FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s", (rc, veld["S1.2"])) == 415)
    faalt("Kwaliteit corrigeert verder niet zelf",
          "INSERT INTO waarde (stapregistratie_id, veld_id, gemeten, vervangt_waarde_id, correctie_reden, gecorrigeerd_door) "
          "SELECT stapregistratie_id, veld_id, 1, id, 'x', %s FROM waarde_actueel WHERE stapregistratie_id = %s AND veld_id = %s",
          (mes_quality_decider, rc, veld["S1.2"]), "gecontroleerde conflictafhandeling")
    con.execute("UPDATE veld SET gemeten_door = 'productie' WHERE code = 'S1.2'")

    print("\nPloegen en rooster (#86)")
    per_dienst = con.execute("""SELECT d::date, x.dienst, count(*), count(DISTINCT x.divisie)
                                  FROM generate_series(date '2025-12-20', date '2026-02-10', interval '1 day') d
                                  CROSS JOIN LATERAL rooster_op(d::date) x GROUP BY 1, 2""").fetchall()
    check("Elke dag en dienst: precies twee ploegen, één per divisie (ook vóór de startdag)",
          len(per_dienst) == 53 * 3 and all(r[2] == 2 and r[3] == 2 for r in per_dienst))
    check("Een ploeg werkt 6 van de 10 dagen: 2 ochtend, 2 middag, 2 nacht",
          con.execute("""SELECT array_agg(x.dienst ORDER BY d) FROM generate_series(date '2026-01-05', date '2026-01-14', interval '1 day') d
                          CROSS JOIN LATERAL rooster_op(d::date) x WHERE x.code = 'A1'""").fetchone()[0] == ["O", "O", "M", "M", "N", "N"])
    check("5 januari: A1 en A2 in de ochtend", val("SELECT ploegen_in_dienst('2026-01-05', 'O')") == ["A1", "A2"])
    check("7 januari: B in de ochtend, A in de middag",
          val("SELECT ploegen_in_dienst('2026-01-07', 'O')") == ["B1", "B2"] and val("SELECT ploegen_in_dienst('2026-01-07', 'M')") == ["A1", "A2"])
    faalt("Een onbekende dienst in het rooster kan niet", "UPDATE rooster SET patroon = ARRAY['O','X','-']", (), "Onbekende dienst in het rooster: X")
    faalt("Een rooster met alleen vrije dagen kan niet", "UPDATE rooster SET patroon = ARRAY['-','-']", (), "minstens één dienst")
    faalt("Er is maar één rooster", "INSERT INTO rooster (patroon) VALUES (ARRAY['O'])", (), "")
    faalt("Ploegletter is één hoofdletter", "INSERT INTO rooster_ploeg (letter, divisie, cyclus_start) VALUES ('AB', 1, '2026-01-01')", (), "check")
    faalt("Dezelfde ploeg twee keer kan niet", "INSERT INTO rooster_ploeg (letter, divisie, cyclus_start) VALUES ('A', 1, '2026-01-01')", (), "")
    con.execute("UPDATE rooster_ploeg SET actief = false WHERE code = 'A2'")
    check("Een ploeg die uit staat, telt niet mee", val("SELECT ploegen_in_dienst('2026-01-05', 'O')") == ["A1"])
    con.execute("UPDATE rooster_ploeg SET actief = true WHERE code = 'A2'")
    check("Rooster en ploegen staan in het logboek", val("SELECT count(*) FROM config_log WHERE tabel = 'rooster_ploeg'") >= 12)

    print("\nCapaciteit in kilogram (#90)")
    sidk = {c: i for c, i in con.execute("SELECT code, id FROM processtap")}
    prdk = {c: i for c, i in con.execute("SELECT code, id FROM product")}
    check("Seed: PS1 voor PRD-A 3280 kg per dag bij 410 kg per batch = 8 batches",
          one("SELECT kg_per_dag::int, capaciteit_stap_voor(%s, %s) FROM capaciteit_stap WHERE processtap_id = %s AND product_id = %s",
              (sidk["PS1"], prdk["PRD-A"], sidk["PS1"], prdk["PRD-A"])) == (3280, 8))
    check("Lotstap: 3280 kg per dag = 2 lots van 4 × 410 kg", val("SELECT capaciteit_stap_voor(%s, %s)", (sidk["PS16"], prdk["PRD-A"])) == 2)
    con.execute("UPDATE product SET batchgewicht_kg = 500 WHERE code = 'PRD-A'")
    check("Ander gewicht per batch: 3280 kg = 6 batches (naar beneden)", val("SELECT capaciteit_stap_voor(%s, %s)", (sidk["PS1"], prdk["PRD-A"])) == 6)
    con.execute("UPDATE product SET batchgewicht_kg = NULL WHERE code = 'PRD-A'")
    check("Zonder gewicht per batch: nog invullen", val("SELECT capaciteit_stap_voor(%s, %s)", (sidk["PS1"], prdk["PRD-A"])) is None
          and val("SELECT max_per_dag FROM capaciteit_route WHERE product_id = %s AND processtap_id = %s", (prdk["PRD-A"], sidk["PS1"])) is None)
    con.execute("UPDATE product SET batchgewicht_kg = 410 WHERE code = 'PRD-A'")
    check("Minder dan één batch per dag telt als 1", (con.execute("UPDATE capaciteit_stap SET kg_per_dag = 100 WHERE processtap_id = %s AND product_id = %s", (sidk["PS9"], prdk["PRD-A"])) and
          val("SELECT capaciteit_stap_voor(%s, %s)", (sidk["PS9"], prdk["PRD-A"])) == 1))
    con.execute("UPDATE capaciteit_stap SET kg_per_dag = 2460 WHERE processtap_id = %s AND product_id = %s", (sidk["PS9"], prdk["PRD-A"]))
    faalt("Een regel zonder kilogram en zonder stuks kan niet", "UPDATE capaciteit_stap SET kg_per_dag = NULL, max_per_dag = NULL WHERE processtap_id = %s AND product_id = %s",
          (sidk["PS9"], prdk["PRD-A"]), "capaciteit_stap_ingevuld")
    faalt("Een gewicht per batch van 0 kan niet", "UPDATE product SET batchgewicht_kg = 0 WHERE code = 'PRD-A'", (), "check")
    check("Productie-uren per dag: de drie diensten samen = 24", float(val("SELECT productie_uren_per_dag()")) == 24)

    if group == "db-batch-lot":
        con.close()
        return report_results()

    print("\nFase 2: materiaalstamdatafundament (#109)")
    for tabel in ("material_class", "material_definition", "material_definition_version"):
        for privilege in ("SELECT", "INSERT", "UPDATE", "DELETE", "TRUNCATE"):
            check(f"#109 {tabel}: geen directe app-{privilege}",
                  not val("SELECT has_table_privilege('mes_app',%s,%s)", ("fabriek."+tabel, privilege)))
    con.execute("BEGIN")
    try:
        mid = val("INSERT INTO material_definition(code,product_id) SELECT 'TEST-MAT',id FROM product ORDER BY id LIMIT 1 RETURNING id")
        cid = val("INSERT INTO material_class(code,name) VALUES ('TEST-CLASS','Fictieve klasse') RETURNING id")
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        vid = val("INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,created_by) VALUES (%s,1,'Fictief',%s,%s) RETURNING id", (mid,cid,actor))
        con.execute("INSERT INTO material_definition_version(material_definition_id,revision,name,created_by) VALUES (%s,2,'Fictief revisie 2',%s)", (mid,actor))
        check("#109 twee versies naast elkaar", val("SELECT count(*) FROM material_definition_version WHERE material_definition_id=%s",(mid,)) == 2)
        for label, sql, params, msg in (
            ("dubbele identiteit","INSERT INTO material_definition(code) VALUES ('TEST-MAT')",(),"duplicate"),
            ("dubbele bronkoppeling","INSERT INTO material_definition(code,product_id) SELECT 'TEST-DUP',product_id FROM material_definition WHERE id=%s",(mid,),"duplicate"),
            ("dubbele revisie","INSERT INTO material_definition_version(material_definition_id,revision,name,created_by) VALUES (%s,1,'Dubbel',%s)",(mid,actor),"duplicate"),
            ("ongeldige revisie","INSERT INTO material_definition_version(material_definition_id,revision,name,created_by) VALUES (%s,0,'Ongeldig',%s)",(mid,actor),"check"),
            ("onbekende materiaalidentiteit","INSERT INTO material_definition_version(material_definition_id,revision,name,created_by) VALUES (gen_random_uuid(),1,'Onbekend',%s)",(actor,),"foreign key"),
            ("versie wijzigen","UPDATE material_definition_version SET name='Gewijzigd' WHERE id=%s",(vid,),"onveranderlijk"),
            ("versie verwijderen","DELETE FROM material_definition_version WHERE id=%s",(vid,),"onveranderlijk"),
        ):
            con.execute("SAVEPOINT material_test")
            faalt("#109 "+label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT material_test")
            con.execute("RELEASE SAVEPOINT material_test")
    finally:
        con.execute("ROLLBACK")

    print("\n#109 persoonlijk materiaalbeheer")
    con.execute("BEGIN")
    try:
        # Afzonderlijke fictieve accounts; geen invloed van eerdere fixtures.
        for naam in ("mat.engineer","mat.operator","mat.system","mat.legacy","mat.scoped","mat.expired"):
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('test-materiaal'))",(naam,))
        for naam, rol in (("mat.engineer","process_engineer"),("mat.operator","operator"),("mat.system","system_administrator")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) SELECT id,%s FROM gebruiker WHERE gebruikersnaam=%s",(rol,naam))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) SELECT g.id,'process_engineer',p.id FROM gebruiker g CROSS JOIN (SELECT id FROM product ORDER BY id LIMIT 1) p WHERE g.gebruikersnaam='mat.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,valid_from,valid_until) SELECT id,'process_engineer',now()-interval '2 days',now()-interval '1 day' FROM gebruiker WHERE gebruikersnaam='mat.expired'")
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mat.engineer'")
        con.execute("SET LOCAL ROLE mes_app")
        def mat_denied(label, sql, params=(), msg="MES-materiaalbeheerbevoegdheid"):
            con.execute("SAVEPOINT mat_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT mat_guard")
            con.execute("RELEASE SAVEPOINT mat_guard")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        mat_denied("#109 geen sessiebewijs","SELECT material_list()",msg="Geldig persoonlijk")
        for naam in ("mat.operator","mat.system","mat.legacy","mat.scoped","mat.expired"):
            proof = val("SELECT session_proof FROM execution_session_login(%s,'test-materiaal',NULL)",(naam,))
            check("#109 persoonlijk bewijs "+naam,bool(proof))
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
            mat_denied("#109 lezen geweigerd "+naam,"SELECT material_list()")
            mat_denied("#109 schrijven geweigerd "+naam,"SELECT material_create_class('NO','Geen')")
        proof = val("SELECT session_proof FROM execution_session_login('mat.engineer','test-materiaal',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        cid = val("SELECT material_create_class('MAT-C','Fictief')")
        mid = val("SELECT material_create_definition('MAT-D','Fictief',%s,'kg',NULL,NULL)",(cid,))
        vid = val("SELECT material_append_version(%s,1,'Fictief 2',%s,'kg')",(mid,cid))
        check("#109 persoonlijke versiecreatie",bool(vid))
        data = val("SELECT material_list()")
        versions = [v for v in data["versions"] if v["material_definition_id"] == str(mid)]
        check("#109 versiehistorie en persoonlijke actor",len(versions)==2 and all(v["created_by"]==str(actor) for v in versions))
        mat_denied("#109 oude verwachte revisie geweigerd","SELECT material_append_version(%s,1,'Oud',%s,'kg')",(mid,cid),"revisie is gewijzigd")
        mat_denied("#109 ongeldige eerste versie atomair","SELECT material_create_definition('MAT-BAD','',NULL,NULL,NULL,NULL)",msg="check")
        check("#109 geen halve identiteit",not any(d["code"]=="MAT-BAD" for d in val("SELECT material_list()")["definitions"]))
        mat_denied("#109 directe tabelwrite geweigerd","INSERT INTO material_class(code,name) VALUES ('DIRECT','Direct')",msg="permission denied")
        mat_denied("#109 interne helper geweigerd","SELECT material_manage_actor()",msg="permission denied")
        con.execute("RESET ROLE")
        mat_denied("#109 klasse onveranderlijk","UPDATE material_class SET name='Anders' WHERE id=%s",(cid,),"onveranderlijk")
        mat_denied("#109 identiteit onveranderlijk","UPDATE material_definition SET code='ANDERS' WHERE id=%s",(mid,),"onveranderlijk")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#109-110 MBR-identiteit en conceptversies")
    con.execute("BEGIN")
    try:
        pa = val("SELECT id FROM product WHERE code='PRD-A'")
        pb = val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('mbr.scoped','analist',wachtwoord_hash('test-recept'))")
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mbr.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        con.execute("SET LOCAL ROLE mes_app")
        def mbr_denied(label, sql, params=(), msg="MES-receptbevoegdheid"):
            con.execute("SAVEPOINT mbr_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT mbr_guard")
            con.execute("RELEASE SAVEPOINT mbr_guard")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        mbr_denied("#110 recept zonder bewijs geweigerd","SELECT recipe_list(%s)",(pa,),"Geldig persoonlijk")
        proof = val("SELECT session_proof FROM execution_session_login('mbr.scoped','test-recept',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        ra = val("SELECT recipe_create(%s,'MBR-A','Fictief A','')",(pa,))
        rb = val("SELECT recipe_create(%s,'MBR-B','Fictief B','')",(pa,))
        v = val("SELECT recipe_create_next_version(%s,1,'Fictief A2','')",(ra,))
        data = val("SELECT recipe_list(%s)",(pa,))
        check("#110 meerdere MBR's per product",len(data)==2 and ra!=rb)
        versions = next(r["versions"] for r in data if r["id"]==str(ra))
        check("#110 gescheiden revisiehistorie en actor",[x["revision"] for x in versions]==[1,2] and all(x["created_by"]==str(actor) for x in versions) and versions[1]["id"]==str(v))
        mbr_denied("#110 andere productscope lezen","SELECT recipe_list(%s)",(pb,))
        mbr_denied("#110 andere productscope schrijven","SELECT recipe_create(%s,'NO','Geen','')",(pb,))
        mbr_denied("#110 dubbele receptcode","SELECT recipe_create(%s,'MBR-A','Dubbel','')",(pa,),"duplicate")
        mbr_denied("#110 stale revisie","SELECT recipe_create_next_version(%s,1,'Oud','')",(ra,),"revisie is gewijzigd")
        mbr_denied("#110 atomaire eerste versie","SELECT recipe_create(%s,'BAD','','')",(pa,),"check")
        check("#110 geen halve MBR",len(val("SELECT recipe_list(%s)",(pa,)))==2)
        check("#110 conceptwijziging telt op",val("SELECT recipe_update_draft(%s,0,'Fictief gewijzigd','Nieuwe inhoud')",(v,))==1)
        mbr_denied("#110 stale conceptwijziging","SELECT recipe_update_draft(%s,0,'Oud','')",(v,),"ondertussen gewijzigd")
        mbr_denied("#110 ongeldige conceptnaam","SELECT recipe_update_draft(%s,1,'','')",(v,),"check")
        versions = next(r["versions"] for r in val("SELECT recipe_list(%s)",(pa,)) if r["id"]==str(ra))
        check("#110 conceptinhoud en eerdere revisie behouden",versions[0]["name"]=="Fictief A" and versions[1]["name"]=="Fictief gewijzigd" and versions[1]["change_no"]==1)
        check("#110 persoonlijke audit voor conceptwijziging",val("SELECT count(*) FROM config_log WHERE tabel='master_recipe_version' AND record_id=%s AND actie='UPDATE' AND actor_origin='personal' AND actor_user_id=%s AND oud->>'name'='Fictief A2' AND nieuw->>'name'='Fictief gewijzigd'",(v,actor))==1)
        mbr_denied("#110 directe conceptwrite","UPDATE master_recipe_version SET name='Direct' WHERE false",msg="permission denied")
        mbr_denied("#110 directe tabelwrite","INSERT INTO master_recipe DEFAULT VALUES",msg="permission denied")
        mbr_denied("#110 interne helper","SELECT recipe_draft_actor(%s)",(pa,),"permission denied")
        con.execute("RESET ROLE")
        mbr_denied("#110 onveranderlijke productkoppeling","UPDATE master_recipe SET product_id=%s WHERE id=%s",(pb,ra),"onveranderlijk")
        mbr_denied("#110 onveranderlijke versie-identiteit","UPDATE master_recipe_version SET revision=5 WHERE id=%s",(v,),"onveranderlijk")
        mbr_denied("#110 versie verwijderen","DELETE FROM master_recipe_version WHERE id=%s",(v,),"niet worden verwijderd")
        for tabel in ("master_recipe","master_recipe_version"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#110 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#103/110 procedurehiërarchie en afhankelijkheden")
    con.execute("BEGIN")
    try:
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        pa = val("SELECT id FROM product WHERE code='PRD-A'")
        rid = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'PROC-TEST',%s) RETURNING id",(pa,actor))
        v1 = val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Procedure test',%s) RETURNING id",(rid,actor))
        v2 = val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,2,'Procedure test 2',%s) RETURNING id",(rid,actor))
        def elem(v, parent, pk, kind, code, pos, required=True):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required) VALUES (%s,%s,%s,%s,%s,%s,%s,%s) RETURNING id",(v,parent,pk,kind,code,code,pos,required))
        root = elem(v1,None,None,"procedure","ROOT",1)
        unit = elem(v1,root,"procedure","unit_procedure","UP",1)
        op = elem(v1,unit,"unit_procedure","operation","OP",1)
        p1 = elem(v1,op,"operation","phase","P1",1)
        p2 = elem(v1,op,"operation","phase","P2",2,False)
        root2 = elem(v2,None,None,"procedure","ROOT",1)
        dep = val("INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s) RETURNING id",(v1,p1,p2))
        check("#110 geldige vierlaagse boom en optionele handeling",bool(dep) and val("SELECT required FROM recipe_procedural_element WHERE id=%s",(p2,)) is False)
        def proc_denied(label, sql, params=(), msg="check"):
            con.execute("SAVEPOINT proc_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT proc_guard")
            con.execute("RELEASE SAVEPOINT proc_guard")
        proc_denied("#110 terugwaartse edge/cyclus geweigerd","INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",(v1,p2,p1),"voorwaarts")
        proc_denied("#110 edge over versiegrens geweigerd","INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",(v1,p1,root2),"voorwaarts")
        proc_denied("#110 edge over hiërarchiegroep geweigerd","INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",(v1,unit,p2),"voorwaarts")
        proc_denied("#110 zelfverwijzing geweigerd","INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",(v1,p1,p1),"voorwaarts")
        proc_denied("#110 positie maakt edge ongeldig","UPDATE recipe_procedural_element SET position=3 WHERE id=%s",(p1,),"afhankelijkheid ongeldig")
        proc_denied("#110 parent in andere versie","UPDATE recipe_procedural_element SET parent_id=%s WHERE id=%s",(root2,unit),"foreign key")
        # Isoleer de parenttypeconstraint: geen bestaande edge op deze fixture.
        standalone = elem(v1,op,"operation","phase","P3-PARENT-TEST",3)
        proc_denied("#110 verkeerde parentsoort","UPDATE recipe_procedural_element SET parent_id=%s,parent_kind='procedure' WHERE id=%s",(root,standalone),"check")
        check("#110 geweigerde parentwijziging behoudt oorspronkelijke relatie",val("SELECT parent_id FROM recipe_procedural_element WHERE id=%s",(standalone,))==op)
        proc_denied("#110 dubbele root","INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT2','Dubbel',2)",(v1,),"duplicate")
        proc_denied("#110 dubbele positie","UPDATE recipe_procedural_element SET position=1 WHERE id=%s",(p2,),"afhankelijkheid ongeldig")
        proc_denied("#110 versie van element onveranderlijk","UPDATE recipe_procedural_element SET recipe_version_id=%s WHERE id=%s",(v2,p1),"onveranderlijk")
        for tabel in ("recipe_procedural_element","recipe_dependency"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#110 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#110 persoonlijk procedurebeheer en gezamenlijke teller")
    con.execute("BEGIN")
    try:
        pa = val("SELECT id FROM product WHERE code='PRD-A'")
        pb = val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('proc.scoped','analist',wachtwoord_hash('test-proc'))")
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='proc.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        other = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'PROC-OTHER',%s) RETURNING id",(pb,actor))
        other_version = val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Other',%s) RETURNING id",(other,actor))
        con.execute("SET LOCAL ROLE mes_app")
        proof = val("SELECT session_proof FROM execution_session_login('proc.scoped','test-proc',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        rid = val("SELECT recipe_create(%s,'PROC-MANAGE','Fictief','')",(pa,))
        version = next(r["versions"][0]["id"] for r in val("SELECT recipe_list(%s)",(pa,)) if r["id"]==str(rid))
        def denied(label,sql,params=(),msg="MES-receptbevoegdheid"):
            con.execute("SAVEPOINT proc_manage")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT proc_manage")
            con.execute("RELEASE SAVEPOINT proc_manage")
        def save(n,parent,kind,code,pos,required=True,element=None):
            return val("SELECT recipe_save_element(%s,%s,%s,%s,%s,%s,%s,%s,%s)",(version,n,element,parent,kind,code,code,pos,required))
        denied("#110 procedure andere productscope","SELECT recipe_procedure_list(%s)",(other_version,))
        denied("#110 procedurewrite andere productscope","SELECT recipe_save_element(%s,0,NULL,NULL,'procedure','NO','NO',1,true)",(other_version,))
        root = save(0,None,"procedure","ROOT",1)
        unit = save(1,root["id"],"unit_procedure","UP",1)
        op = save(2,unit["id"],"operation","OP",1)
        first = save(3,op["id"],"phase","P1",1)
        second = save(4,op["id"],"phase","P2",2,False)
        check("#110 procedurewijzigingen tellen gezamenlijk",second["change_no"]==5)
        denied("#110 stale header na kindwijziging","SELECT recipe_update_draft(%s,0,'Oud','')",(version,),"ondertussen gewijzigd")
        denied("#110 stale procedurewijziging","SELECT recipe_save_element(%s,4,NULL,NULL,'procedure','OLD','OLD',1,true)",(version,),"ondertussen gewijzigd")
        dep = val("SELECT recipe_add_dependency(%s,5,%s,%s)",(version,first["id"],second["id"]))
        check("#110 edge verhoogt teller",dep["change_no"]==6)
        denied("#110 ongeldige edge zonder tellerwijziging","SELECT recipe_add_dependency(%s,6,%s,%s)",(version,second["id"],first["id"]),"voorwaarts")
        denied("#110 element met edge niet verwijderen","SELECT recipe_delete_element(%s,6,%s)",(version,first["id"]),"foreign key")
        check("#110 mislukte operatie atomair",val("SELECT recipe_procedure_list(%s)",(version,))["change_no"]==6)
        changed = save(6,op["id"],"phase","P2-EDIT",2,False,second["id"])
        check("#110 stabiele identiteit bij edit",changed["id"]==second["id"] and changed["change_no"]==7)
        check("#110 edge verwijderen",val("SELECT recipe_delete_dependency(%s,7,%s)",(version,dep["id"]))==8)
        check("#110 element verwijderen",val("SELECT recipe_delete_element(%s,8,%s)",(version,second["id"]))==9)
        data=val("SELECT recipe_procedure_list(%s)",(version,))
        check("#110 consistente boom en teller",data["change_no"]==9 and len(data["elements"])==4 and not data["dependencies"])
        check("#110 persoonlijke delete-audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_procedural_element' AND record_id=%s AND actie='DELETE' AND actor_user_id=%s AND actor_origin='personal' AND oud->>'code'='P2-EDIT' AND nieuw IS NULL",(second["id"],actor))==1)
        denied("#110 interne lock niet uitvoerbaar","SELECT recipe_lock_draft(%s,9)",(version,),"permission denied")
        denied("#110 directe procedurewrite geweigerd","DELETE FROM recipe_procedural_element WHERE false",msg="permission denied")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#111 versiegebonden parameters en vijf voorwaarden")
    con.execute("BEGIN")
    try:
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        product = val("SELECT id FROM product WHERE code='PRD-A'")
        recipe = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'PARAM-TEST',%s) RETURNING id",(product,actor))
        def version(n):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Param test',%s) RETURNING id",(recipe,n,actor))
        v1,v2 = version(1),version(2)
        def root(v):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
        e1,e2 = root(v1),root(v2)
        def param(v,e,code,typ,unit=None):
            return val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,%s,%s,%s,%s,'per batch',true,'productie',true) RETURNING id",(v,e,code,code,typ,unit))
        p1=param(v1,e1,"TEMP","decimal","degC")
        p2=param(v2,e2,"TEMP","decimal","degC")
        pi=param(v1,e1,"COUNT","integer","count")
        pt=param(v1,e1,"NOTE","text")
        def limit(v,p,typ,cat,target=None,lo=None,hi=None):
            return val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value) VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id",(v,p,typ,cat,target,lo,hi))
        limit(v1,p1,"decimal","target",90)
        limit(v1,p1,"decimal","operating_tolerance",None,88,92)
        limit(v1,p1,"decimal","process_limit",None,85,95)
        limit(v1,p1,"decimal","specification_limit",None,82,98)
        limit(v1,p1,"decimal","statistical_control_limit",None,87,93)
        limit(v2,p2,"decimal","target",92)
        limit(v1,pi,"integer","process_limit",None,0,None)
        check("#111 vijf onafhankelijke categorieën",val("SELECT count(*) FROM recipe_parameter_limit WHERE parameter_id=%s",(p1,))==5)
        check("#111 zelfde parametercode afzonderlijk per revisie",val("SELECT target_value FROM recipe_parameter_limit WHERE parameter_id=%s AND category='target'",(p2,))==92)
        check("#111 eenzijdige limiet",val("SELECT upper_value IS NULL FROM recipe_parameter_limit WHERE parameter_id=%s",(pi,)))
        def rejected(label,sql,params=(),msg="check"):
            con.execute("SAVEPOINT parameter_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT parameter_guard")
            con.execute("RELEASE SAVEPOINT parameter_guard")
        insert_limit="INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value) VALUES (%s,%s,%s,%s,%s,%s,%s)"
        rejected("#111 verkeerde versiegrens",insert_limit,(v2,p1,"decimal","target",1,None,None),"foreign key")
        rejected("#111 tekstparameter geen numerieke grenzen",insert_limit,(v1,pt,"decimal","target",1,None,None),"foreign key")
        rejected("#111 integer geen fractioneel doel",insert_limit,(v1,pi,"integer","target",1.5,None,None))
        rejected("#111 doel vereist afzonderlijke waarde",insert_limit,(v1,pi,"integer","target",None,1,2))
        rejected("#111 lege grens",insert_limit,(v1,pi,"integer","specification_limit",None,None,None))
        rejected("#111 omgekeerde grenzen",insert_limit,(v1,pi,"integer","specification_limit",None,5,2))
        rejected("#111 niet-eindig getal",insert_limit,(v1,pi,"integer","target","NaN",None,None))
        rejected("#111 dubbele categorie",insert_limit,(v1,p1,"decimal","target",90,None,None),"duplicate")
        rejected("#111 procedure uit andere revisie","UPDATE recipe_parameter SET procedural_element_id=%s WHERE id=%s",(e2,p1),"foreign key")
        rejected("#111 eenheid niet stilzwijgend wijzigen","UPDATE recipe_parameter SET unit='K' WHERE id=%s",(p1,),"eenheidswijziging")
        rejected("#111 datatype niet stilzwijgend wijzigen","UPDATE recipe_parameter SET data_type='integer' WHERE id=%s",(p1,),"foreign key")
        rejected("#111 procedure met parameter niet verwijderen","DELETE FROM recipe_procedural_element WHERE id=%s",(e1,),"foreign key")
        rejected("#111 parameter met voorwaarden niet verwijderen","DELETE FROM recipe_parameter WHERE id=%s",(p1,),"foreign key")
        for tabel in ("recipe_parameter","recipe_parameter_limit"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#111 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#111 referentieformule en expliciete schaalregels")
    con.execute("BEGIN")
    try:
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        product = val("SELECT id FROM product WHERE code='PRD-A'")
        recipe = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'FORMULA-TEST',%s) RETURNING id",(product,actor))
        def fv(n):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Formula test',%s) RETURNING id",(recipe,n,actor))
        v1,v2 = fv(1),fv(2)
        def fe(v):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
        e1,e2=fe(v1),fe(v2)
        mid=val("INSERT INTO material_definition(code) VALUES ('FORMULA-MAT') RETURNING id")
        mv=val("INSERT INTO material_definition_version(material_definition_id,revision,name,unit,created_by) VALUES (%s,1,'Fictief','kg',%s) RETURNING id",(mid,actor))
        unknown=val("INSERT INTO material_definition_version(material_definition_id,revision,name,created_by) VALUES (%s,2,'Onbekend',%s) RETURNING id",(mid,actor))
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit) VALUES (%s,1000,'kg') RETURNING id",(v1,))
        form2=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit) VALUES (%s,2000,'kg') RETURNING id",(v2,))
        req_sql="INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)"
        con.execute(req_sql,(v1,form,e1,mv,"INPUT","input",600,"kg","linear"))
        con.execute(req_sql,(v1,form,None,mv,"OUTPUT","output",500,"kg","fixed"))
        check("#111 vaste en lineaire hoeveelheden afzonderlijk",val("SELECT count(DISTINCT scaling) FROM recipe_material_requirement WHERE formula_id=%s",(form,))==2)
        check("#111 verwijzing naar exacte materiaalversie",val("SELECT count(*) FROM recipe_material_requirement WHERE formula_id=%s AND material_version_id=%s",(form,mv))==2)
        def fp(v,e):
            return val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'TEMP','Temp','decimal','degC','per batch',true,'productie',true) RETURNING id",(v,e))
        p1,p2=fp(v1,e1),fp(v2,e2)
        target=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value) VALUES (%s,%s,'decimal','target',90) RETURNING id",(v1,p1))
        check("#111 standaard vaste parameterwaarde",val("SELECT scaling FROM recipe_parameter_limit WHERE id=%s",(target,))=="fixed")
        con.execute("UPDATE recipe_parameter_limit SET scaling='linear' WHERE id=%s",(target,))
        check("#111 expliciete schaalkeuze",val("SELECT scaling FROM recipe_parameter_limit WHERE id=%s",(target,))=="linear")
        def denied(label,sql,params=(),msg="check"):
            con.execute("SAVEPOINT formula_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT formula_guard")
            con.execute("RELEASE SAVEPOINT formula_guard")
        denied("#111 verkeerde formuleversie",req_sql,(v1,form2,e1,mv,"BAD1","input",1,"kg","fixed"),"foreign key")
        denied("#111 verkeerde procedureversie",req_sql,(v1,form,e2,mv,"BAD2","input",1,"kg","fixed"),"foreign key")
        denied("#111 verkeerde materiaaleenheid",req_sql,(v1,form,e1,mv,"BAD3","input",1,"g","fixed"),"Materiaaleenheid")
        denied("#111 onbekende materiaaleenheid",req_sql,(v1,form,e1,unknown,"BAD4","input",1,"kg","fixed"),"Materiaaleenheid")
        denied("#111 negatieve hoeveelheid",req_sql,(v1,form,e1,mv,"BAD5","input",-1,"kg","fixed"))
        denied("#111 niet-eindige hoeveelheid",req_sql,(v1,form,e1,mv,"BAD6","input","Infinity","kg","fixed"))
        denied("#111 onbekende schaalregel",req_sql,(v1,form,e1,mv,"BAD7","input",1,"kg","auto"))
        denied("#111 referentie niet stilzwijgend wijzigen","UPDATE recipe_formula SET reference_quantity=500 WHERE id=%s",(form,),"Herdefinieer eerst")
        denied("#111 referentie niet stilzwijgend hernoemen","UPDATE recipe_formula SET reference_unit='g' WHERE id=%s",(form,),"Herdefinieer eerst")
        denied("#111 dubbele formule","INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit) VALUES (%s,100,'kg')",(v1,),"duplicate")
        denied("#111 negatieve referentie","UPDATE recipe_formula SET reference_quantity=-1 WHERE id=%s",(form2,))
        con.execute("DELETE FROM recipe_formula WHERE id=%s",(form2,))
        denied("#111 schalen zonder referentie","INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES (%s,%s,'decimal','target',90,'linear')",(v2,p2),"referentieformule")
        denied("#111 formule met schaalvoorwaarde niet verwijderen","DELETE FROM recipe_formula WHERE id=%s",(form,),"referentieformule")
        for tabel in ("recipe_formula","recipe_material_requirement"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#111 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#141 eenheden, dimensies en onveranderlijke conversieversies")
    con.execute("BEGIN")
    try:
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        mass = val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        temp = val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,0,0,0,1,0,0) RETURNING id")
        def qkind(dim,code,sem):
            return val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,%s,%s,%s) RETURNING id",(dim,code,code,sem))
        qm=qkind(mass,"MASS","ratio")
        qt=qkind(temp,"TEMP_ABS","absolute")
        qd=qkind(temp,"TEMP_DELTA","difference")
        def unit(q,code,symbol):
            return val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,%s,%s,%s) RETURNING id",(q,code,symbol,code))
        kg,g=unit(qm,"KG","kg"),unit(qm,"G","g")
        c,k=unit(qt,"CELSIUS_ABS","degC"),unit(qt,"KELVIN_ABS","K")
        dc,dk=unit(qd,"CELSIUS_DELTA","delta_degC"),unit(qd,"KELVIN_DELTA","delta_K")
        def conversion(q,a,b):
            return val("INSERT INTO unit_conversion(quantity_kind_id,from_unit_id,to_unit_id) VALUES (%s,%s,%s) RETURNING id",(q,a,b))
        cm,ct,cd=conversion(qm,kg,g),conversion(qt,c,k),conversion(qd,dc,dk)
        version_sql="INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by) VALUES (%s,%s,%s,%s,%s,%s,%s,'fictieve testdefinitie',%s)"
        con.execute(version_sql,(cm,qm,"ratio",1,1000,1,0,actor))
        con.execute(version_sql,(ct,qt,"absolute",1,1,1,273.15,actor))
        con.execute(version_sql,(cd,qd,"difference",1,1,1,0,actor))
        con.execute(version_sql,(cm,qm,"ratio",2,1000,1,0,actor))
        check("#141 revisies naast elkaar behouden",val("SELECT count(*) FROM unit_conversion_version WHERE conversion_id=%s",(cm,))==2)
        check("#141 absolute en verschiltemperatuur zelfde dimensie, aparte grootheid",val("SELECT count(*) FROM quantity_kind WHERE dimension_id=%s",(temp,))==2)
        def denied(label,sql,params=(),msg="check"):
            con.execute("SAVEPOINT unit_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT unit_guard")
            con.execute("RELEASE SAVEPOINT unit_guard")
        conv_sql="INSERT INTO unit_conversion(quantity_kind_id,from_unit_id,to_unit_id) VALUES (%s,%s,%s)"
        denied("#141 verschillende dimensies niet direct converteren",conv_sql,(qm,kg,k),"foreign key")
        denied("#141 absolute en verschiltemperatuur niet direct converteren",conv_sql,(qt,c,dk),"foreign key")
        denied("#141 offset bij verschiltemperatuur geweigerd",version_sql,(cd,qd,"difference",2,1,1,273.15,actor))
        denied("#141 offset bij ratio geweigerd",version_sql,(cm,qm,"ratio",3,1,1,1,actor))
        denied("#141 nulnoemer geweigerd",version_sql,(cm,qm,"ratio",3,1,0,0,actor))
        denied("#141 niet-eindige factor geweigerd",version_sql,(cm,qm,"ratio",3,"Infinity",1,0,actor))
        denied("#141 verkeerde semantiek geweigerd",version_sql,(cm,qm,"absolute",3,1,1,0,actor),"foreign key")
        denied("#141 dubbele revisie geweigerd",version_sql,(cm,qm,"ratio",1,1000,1,0,actor),"duplicate")
        denied("#141 conversieversie niet aanpassen","UPDATE unit_conversion_version SET factor_numerator=2 WHERE conversion_id=%s AND revision=1",(cm,),"onveranderlijk")
        denied("#141 eenheid niet aanpassen","UPDATE measurement_unit SET symbol='wrong' WHERE id=%s",(kg,),"onveranderlijk")
        denied("#141 grootheid niet verwijderen","DELETE FROM quantity_kind WHERE id=%s",(qt,),"onveranderlijk")
        mid=val("INSERT INTO material_definition(code) VALUES ('UNIT-MAT-TEST') RETURNING id")
        mv=val("INSERT INTO material_definition_version(material_definition_id,revision,name,unit,measurement_unit_id,created_by) VALUES (%s,1,'Fictief','kg',%s,%s) RETURNING id",(mid,kg,actor))
        denied("#141 afwijkende eenheidstekst","INSERT INTO material_definition_version(material_definition_id,revision,name,unit,measurement_unit_id,created_by) VALUES (%s,2,'Fictief','g',%s,%s)",(mid,kg,actor),"Eenheidstekst")
        check("#141 materiaalversie expliciet gekoppeld",val("SELECT measurement_unit_id FROM material_definition_version WHERE id=%s",(mv,))==kg)
        for tabel in ("quantity_dimension","quantity_kind","measurement_unit","unit_conversion","unit_conversion_version"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#141 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#141 getypeerde schaalregelgrafiek")
    con.execute("BEGIN")
    try:
        actor = val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        product = val("SELECT id FROM product WHERE code='PRD-A'")
        dim = val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        q = val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'SCALE-MASS','Testmassa','ratio') RETURNING id",(dim,))
        def su(code,symbol):
            return val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,%s,%s,%s) RETURNING id",(q,code,symbol,code))
        kg,g=su("SCALE-KG","kg"),su("SCALE-G","g")
        cv=val("INSERT INTO unit_conversion(quantity_kind_id,from_unit_id,to_unit_id) VALUES (%s,%s,%s) RETURNING id",(q,kg,g))
        cvv=val("INSERT INTO unit_conversion_version(conversion_id,quantity_kind_id,value_semantics,revision,factor_numerator,factor_denominator,additive_offset,source_reference,created_by) VALUES (%s,%s,'ratio',1,1000,1,0,'test',%s) RETURNING id",(cv,q,actor))
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'SCALING-TEST',%s) RETURNING id",(product,actor))
        def sv(n):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Scale test',%s) RETURNING id",(rid,n,actor))
        v1,v2=sv(1),sv(2)
        def se(v):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
        e1,e2=se(v1),se(v2)
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(v1,kg))
        def sp(v,e,code):
            p=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id) VALUES (%s,%s,%s,%s,'decimal','kg','per batch',true,'productie',true,%s) RETURNING id",(v,e,code,code,kg))
            l=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value) VALUES (%s,%s,'decimal','target',10) RETURNING id",(v,p))
            return p,l
        pa,la=sp(v1,e1,"A")
        pb,lb=sp(v1,e1,"B")
        pc,lc=sp(v2,e2,"C")
        def sr(v,code,unit=kg):
            return val("INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES (%s,%s,'Fictieve definitie','parameter_dependent',%s,'test','testbereik') RETURNING id",(v,code,unit))
        ra,rb=sr(v1,"RA"),sr(v1,"RB")
        wrong=sr(v1,"WRONG",g)
        bind_sql="INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,parameter_limit_id) VALUES (%s,%s,%s)"
        con.execute(bind_sql,(v1,ra,la))
        con.execute(bind_sql,(v1,rb,lb))
        input_sql="INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,parameter_id,unit_id,conversion_version_id) VALUES (%s,%s,%s,%s,%s,%s,%s)"
        con.execute(input_sql,(v1,ra,"BATCH","batch_quantity",None,g,cvv))
        con.execute(input_sql,(v1,rb,"SOURCE-A","parameter",pa,kg,None))
        check("#141 expliciete conversieversie en invoer behouden",val("SELECT count(*) FROM recipe_scaling_input WHERE rule_id=%s AND conversion_version_id=%s",(ra,cvv))==1)
        def denied(label,sql,params=(),msg="check"):
            con.execute("SAVEPOINT scale_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT scale_guard")
            con.execute("RELEASE SAVEPOINT scale_guard")
        denied("#141 cyclus tussen regels",input_sql,(v1,ra,"SOURCE-B","parameter",pb,kg,None),"Circulaire")
        denied("#141 zelfafhankelijkheid",input_sql,(v1,ra,"SELF","parameter",pa,kg,None),"Circulaire")
        denied("#141 invoer andere versie",input_sql,(v1,ra,"OTHER","parameter",pc,kg,None),"bekende numerieke bron")
        denied("#141 conversie niet impliciet",input_sql,(v1,ra,"NO-CONV","batch_quantity",None,g,None),"Expliciete conversieversie")
        denied("#141 conversie verkeerde richting",input_sql,(v1,ra,"BAD-CONV","batch_quantity",None,kg,cvv),"past niet")
        denied("#141 doel andere versie",bind_sql,(v1,wrong,lc),"dezelfde bekende cataloguseenheid")
        denied("#141 uitvoereenheid wijzigen","UPDATE recipe_scaling_rule SET output_unit_id=%s WHERE id=%s",(g,ra),"uitvoerkoppelingen")
        denied("#141 referentiebron niet stilzwijgend aanpassen","UPDATE recipe_formula SET reference_quantity=2000 WHERE id=%s",(form,),"schaalinvoer")
        denied("#141 gebruikte parameter niet verwijderen","DELETE FROM recipe_parameter WHERE id=%s",(pa,),"foreign key")
        check("#141 geweigerde cycli wijzigen grafiek niet",val("SELECT count(*) FROM recipe_scaling_input WHERE recipe_version_id=%s",(v1,))==2)
        for tabel in ("recipe_scaling_rule","recipe_scaling_input","recipe_scaling_binding"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#141 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#111 middelenvereisten, instructies en specificaties")
    con.execute("BEGIN")
    try:
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        product=val("SELECT id FROM product WHERE code='PRD-A'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'REQUIREMENTS-TEST',%s) RETURNING id",(product,actor))
        def rv(n):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Requirements test',%s) RETURNING id",(rid,n,actor))
        v1,v2=rv(1),rv(2)
        def re(v):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
        e1,e2=re(v1),re(v2)
        con.execute("INSERT INTO qualification(code,description) VALUES ('recipe_test_training','Fictieve recepttraining')")
        eqsql="INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count) VALUES (%s,%s,%s,'MIXER','Fictief mengvat',%s)"
        con.execute(eqsql,(v1,e1,"EQ",1))
        persql="INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,qualification_description,required_count) VALUES (%s,%s,%s,%s,%s,%s)"
        con.execute(persql,(v1,e1,"PERSON","recipe_test_training","Fictieve recepttraining",2))
        insql="INSERT INTO recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES (%s,%s,%s,%s,%s,%s)"
        con.execute(insql,(v1,e1,"I1",1,"Controleer fictieve werkopdracht",True))
        con.execute(insql,(v1,e1,"I2",2,"Lees fictieve toelichting",False))
        def rp(v,e):
            p=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'Q','Quality','decimal','kg','per batch',true,'kwaliteit',true) RETURNING id",(v,e))
            spec=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value) VALUES (%s,%s,'decimal','specification_limit',1,2) RETURNING id",(v,p))
            proc=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value) VALUES (%s,%s,'decimal','process_limit',0,3) RETURNING id",(v,p))
            return spec,proc
        s1,p1=rp(v1,e1)
        s2,p2=rp(v2,e2)
        specsql="INSERT INTO recipe_specification_link(recipe_version_id,parameter_limit_id,code,description) VALUES (%s,%s,%s,'Fictieve kwaliteitseis')"
        con.execute(specsql,(v1,s1,"SPEC"))
        check("#111 equipmentvereiste vastgelegd",val("SELECT required_count FROM recipe_equipment_requirement WHERE recipe_version_id=%s",(v1,))==1)
        check("#111 kwalificatievereiste zonder toekenning",val("SELECT count(*) FROM personnel_qualification WHERE qualification_code='recipe_test_training'")==0)
        check("#111 instructies aparte bevestigingsplicht",val("SELECT count(*) FROM recipe_instruction WHERE recipe_version_id=%s AND confirmation_required",(v1,))==1)
        def denied(label,sql,params=(),msg="check"):
            con.execute("SAVEPOINT requirement_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT requirement_guard")
            con.execute("RELEASE SAVEPOINT requirement_guard")
        denied("#111 equipmentvereiste verkeerde versie",eqsql,(v1,e2,"BAD",1),"foreign key")
        denied("#111 nul middelen",eqsql,(v1,e1,"BAD",0))
        denied("#111 capaciteit zonder eenheid","UPDATE recipe_equipment_requirement SET minimum_capacity=100 WHERE recipe_version_id=%s",(v1,))
        denied("#111 onbekende kwalificatie",persql,(v1,e1,"BAD","unknown_recipe_training","Onbekend",1),"exacte bekende")
        denied("#111 afwijkende kwalificatieomschrijving",persql,(v1,e1,"BAD","recipe_test_training","Onjuist",1),"exacte bekende")
        denied("#111 dubbele instructiepositie",insql,(v1,e1,"BAD",1,"Fictief",True),"duplicate")
        denied("#111 lege instructie",insql,(v1,e1,"BAD",3,"  ",True))
        denied("#111 andere versie specificatie",specsql,(v1,s2,"BAD"),"dezelfde receptversie")
        denied("#111 procesgrens geen specificatie",specsql,(v1,p1,"BAD"),"specificatiegrens")
        denied("#111 gekoppelde categorie niet wijzigen","UPDATE recipe_parameter_limit SET category='operating_tolerance' WHERE id=%s",(s1,),"specificatiegrens")
        denied("#111 gekoppelde specificatie niet verwijderen","DELETE FROM recipe_parameter_limit WHERE id=%s",(s1,),"foreign key")
        for tabel in ("recipe_equipment_requirement","recipe_personnel_requirement","recipe_instruction","recipe_specification_link"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#111 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#111 lotnorm en expliciete receptincompatibiliteit")
    con.execute("BEGIN")
    try:
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        product=val("SELECT id FROM product WHERE code='PRD-A'")
        other_product=val("SELECT id FROM product WHERE id<>%s ORDER BY id LIMIT 1",(product,))
        def lr(p,code):
            return val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(p,code,actor))
        r1,r2,r3=lr(product,"LOT-RULE-A"),lr(product,"LOT-RULE-B"),lr(other_product,"LOT-RULE-C")
        def lv(r,n):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Lot rule test',%s) RETURNING id",(r,n,actor))
        v1,v2,v3,v4,v5=lv(r1,1),lv(r1,2),lv(r2,1),lv(r3,1),lv(r1,3)
        lsql="INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,%s,%s)"
        con.execute(lsql,(v1,4,True))
        con.execute(lsql,(v2,6,False))
        con.execute(lsql,(v3,1,True))
        con.execute(lsql,(v5,50,True))
        check("#111 verschillende lotnormen binnen product",val("SELECT count(DISTINCT nominal_batch_count) FROM recipe_lot_rule WHERE recipe_version_id IN (%s,%s)",(v1,v2))==2)
        check("#111 reden altijd vereist",val("SELECT bool_and(deviation_reason_required) FROM recipe_lot_rule WHERE recipe_version_id IN (%s,%s)",(v1,v2)))
        check("#111 goedkeuring per recept",val("SELECT deviation_approval_required FROM recipe_lot_rule WHERE recipe_version_id=%s",(v1,)) and not val("SELECT deviation_approval_required FROM recipe_lot_rule WHERE recipe_version_id=%s",(v2,)))
        csql="INSERT INTO recipe_compatibility_rule(recipe_version_id,other_recipe_version_id,reason) VALUES (%s,%s,%s)"
        con.execute(csql,(v2,v1,"Fictief verschil in materiaalvereiste"))
        con.execute(csql,(v3,v2,"Fictief verschil tussen receptidentiteiten"))
        check("#111 oudere revisie niet gemuteerd",val("SELECT count(*) FROM recipe_compatibility_rule WHERE recipe_version_id=%s",(v1,))==0)
        check("#111 expliciet verbod tussen receptidentiteiten van hetzelfde product",val("SELECT count(*) FROM recipe_compatibility_rule WHERE recipe_version_id=%s AND other_recipe_version_id=%s",(v3,v2))==1)
        check("#111 geen impliciet verbod tussen overige revisies",val("SELECT count(*) FROM recipe_compatibility_rule WHERE (recipe_version_id=%s AND other_recipe_version_id=%s) OR (recipe_version_id=%s AND other_recipe_version_id=%s)",(v1,v3,v3,v1))==0)
        def denied(label,sql,params=(),msg="check",sqlstate=None):
            con.execute("SAVEPOINT lot_rule_guard")
            faalt(label,sql,params,msg,sqlstate)
            con.execute("ROLLBACK TO SAVEPOINT lot_rule_guard")
            con.execute("RELEASE SAVEPOINT lot_rule_guard")
        denied("#111 nul batches",lsql,(v4,0,True))
        denied("#111 norm groter dan 50",lsql,(v4,51,True))
        denied("#111 dubbele lotnorm",lsql,(v1,5,True),"duplicate")
        denied("#111 afwijkingsreden niet uitzetten","UPDATE recipe_lot_rule SET deviation_reason_required=false WHERE recipe_version_id=%s",(v1,))
        denied("#111 lotregel niet verplaatsen","UPDATE recipe_lot_rule SET recipe_version_id=%s WHERE recipe_version_id=%s",(v4,v1),"MBR-inhoud kan niet naar een andere versie worden verplaatst","55000")
        check("#111 lotregel blijft bij oorspronkelijke versie",val("SELECT count(*) FROM recipe_lot_rule WHERE recipe_version_id=%s",(v1,))==1 and val("SELECT count(*) FROM recipe_lot_rule WHERE recipe_version_id=%s",(v4,))==0)
        denied("#111 zelfincompatibiliteit",csql,(v1,v1,"Fictief"))
        denied("#111 incompatibiliteit andere producten",csql,(v1,v4,"Fictief"),"hetzelfde product")
        denied("#111 lege incompatibiliteitsreden",csql,(v1,v3," "))
        denied("#111 dubbele incompatibiliteit",csql,(v2,v1,"Fictief"),"duplicate")
        for tabel in ("recipe_lot_rule","recipe_compatibility_rule"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"):
                check(f"#111 {tabel}: geen directe app-{privilege}",not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+tabel,privilege)))
    finally:
        con.execute("ROLLBACK")

    print("\n#111 persoonlijk parameter- en formulebeheer")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('content.scoped','analist',wachtwoord_hash('test-content'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='content.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        other=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'CONTENT-OTHER',%s) RETURNING id",(pb,actor))
        ov=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Other',%s) RETURNING id",(other,actor))
        mid=val("INSERT INTO material_definition(code) VALUES ('CONTENT-MATERIAL') RETURNING id")
        mv=val("INSERT INTO material_definition_version(material_definition_id,revision,name,unit,created_by) VALUES (%s,1,'Fictief','kg',%s) RETURNING id",(mid,actor))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('content.scoped','test-content',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        rid=val("SELECT recipe_create(%s,'CONTENT-MANAGE','Fictief','')",(pa,))
        v=next(r["versions"][0]["id"] for r in val("SELECT recipe_list(%s)",(pa,)) if r["id"]==str(rid))
        root=val("SELECT recipe_save_element(%s,0,NULL,NULL,'procedure','ROOT','Root',1,true)",(v,))["id"]
        def denied(label,sql,params=(),msg="MES-receptbevoegdheid"):
            con.execute("SAVEPOINT content_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT content_guard")
            con.execute("RELEASE SAVEPOINT content_guard")
        denied("#111 andere productscope lezen","SELECT recipe_content_list(%s)",(ov,))
        denied("#111 andere productscope schrijven","SELECT recipe_save_formula(%s,0,NULL,1000,'kg',NULL)",(ov,))
        p=val("SELECT recipe_save_parameter(%s,1,NULL,%s,'TEMP','Temperatuur','decimal','degC','per batch',true,'productie',true,NULL)",(v,root))
        l=val("SELECT recipe_save_parameter_limit(%s,2,NULL,%s,'decimal','target',90,NULL,NULL,'fixed')",(v,p["id"]))
        form=val("SELECT recipe_save_formula(%s,3,NULL,1000,'kg',NULL)",(v,))
        mat=val("SELECT recipe_save_material_requirement(%s,4,NULL,%s,%s,%s,'INPUT','input',600,'kg','linear',NULL)",(v,form["id"],root,mv))
        data=val("SELECT recipe_content_list(%s)",(v,))
        check("#111 gezamenlijke teller en consistente inhoud",data["change_no"]==5 and len(data["parameters"])==1 and len(data["parameter_limits"])==1 and len(data["formulas"])==1 and len(data["material_requirements"])==1)
        denied("#111 stale conceptheader","SELECT recipe_update_draft(%s,4,'Oud','')",(v,),"ondertussen gewijzigd")
        denied("#111 foutieve parametergrens atomair","SELECT recipe_save_parameter_limit(%s,5,NULL,%s,'decimal','process_limit',NULL,99,80,'fixed')",(v,p["id"]),"check")
        denied("#111 parameter met grens niet verwijderen","SELECT recipe_delete_parameter(%s,5,%s)",(v,p["id"]),"foreign key")
        denied("#111 formule met materiaal niet verwijderen","SELECT recipe_delete_formula(%s,5,%s)",(v,form["id"]),"foreign key")
        denied("#111 directe parameterwrite","DELETE FROM recipe_parameter WHERE false",msg="permission denied")
        check("#111 afgewezen wijzigingen behouden teller",val("SELECT recipe_content_list(%s)",(v,))["change_no"]==5)
        changed=val("SELECT recipe_save_parameter_limit(%s,5,%s,%s,'decimal','target',91,NULL,NULL,'fixed')",(v,l["id"],p["id"]))
        check("#111 stabiele grensidentiteit",changed["id"]==l["id"] and changed["change_no"]==6)
        check("#111 materiaal verwijderen",val("SELECT recipe_delete_material_requirement(%s,6,%s)",(v,mat["id"]))==7)
        check("#111 formule verwijderen",val("SELECT recipe_delete_formula(%s,7,%s)",(v,form["id"]))==8)
        check("#111 grens verwijderen",val("SELECT recipe_delete_parameter_limit(%s,8,%s)",(v,l["id"]))==9)
        check("#111 parameter verwijderen",val("SELECT recipe_delete_parameter(%s,9,%s)",(v,p["id"]))==10)
        check("#111 persoonlijke delete-audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_parameter' AND record_id=%s AND actie='DELETE' AND actor_user_id=%s AND actor_origin='personal'",(p["id"],actor))==1)
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actor,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#111 ingetrokken receptbevoegdheid","SELECT recipe_content_list(%s)",(v,))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#111 persoonlijk beheer van receptvereisten en lotregels")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('requirements.scoped','analist',wachtwoord_hash('test-requirements'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='requirements.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        con.execute("INSERT INTO qualification(code,description) VALUES ('requirements_manage_training','Fictieve training')")
        def version(product,code):
            rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(product,code,actor))
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        v,compatible,other=version(pa,"REQ-MANAGE"),version(pa,"REQ-COMPARE"),version(pb,"REQ-OTHER")
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('requirements.scoped','test-requirements',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        root=val("SELECT recipe_save_element(%s,0,NULL,NULL,'procedure','ROOT','Root',1,true)",(v,))["id"]
        p=val("SELECT recipe_save_parameter(%s,1,NULL,%s,'Q','Quality','decimal','kg','per batch',true,'kwaliteit',true,NULL)",(v,root))["id"]
        limit=val("SELECT recipe_save_parameter_limit(%s,2,NULL,%s,'decimal','specification_limit',NULL,1,2,'fixed')",(v,p))["id"]
        def denied(label,sql,params=(),msg="MES-receptbevoegdheid"):
            con.execute("SAVEPOINT req_manage")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT req_manage")
            con.execute("RELEASE SAVEPOINT req_manage")
        denied("#111 vereisten lezen andere productscope","SELECT recipe_requirements_list(%s)",(other,))
        denied("#111 lotregel andere productscope","SELECT recipe_save_lot_rule(%s,0,NULL,4,true)",(other,))
        eq=val("SELECT recipe_save_equipment_requirement(%s,3,NULL,%s,'EQ','MIXER','Fictief',1,NULL,NULL)",(v,root))
        per=val("SELECT recipe_save_personnel_requirement(%s,4,NULL,%s,'PERSON','requirements_manage_training',2)",(v,root))
        ins=val("SELECT recipe_save_instruction(%s,5,NULL,%s,'I',1,'Fictieve instructie',true)",(v,root))
        spec=val("SELECT recipe_save_specification_link(%s,6,NULL,%s,'S','Fictieve eis')",(v,limit))
        lot=val("SELECT recipe_save_lot_rule(%s,7,NULL,6,true)",(v,))
        comp=val("SELECT recipe_save_compatibility_rule(%s,8,NULL,%s,'Fictieve incompatibiliteit')",(v,compatible))
        data=val("SELECT recipe_requirements_list(%s)",(v,))
        check("#111 alle vereisten en gezamenlijke teller",data["change_no"]==9 and all(len(data[k])==1 for k in ("equipment_requirements","personnel_requirements","instructions","specification_links","lot_rules","compatibility_rules")))
        check("#111 kwalificatieomschrijving uit vertrouwde catalogus",data["personnel_requirements"][0]["qualification_description"]=="Fictieve training")
        check("#111 redenplicht niet door client instelbaar",data["lot_rules"][0]["deviation_reason_required"] is True)
        denied("#111 stale lotnorm","SELECT recipe_save_lot_rule(%s,8,%s,4,false)",(v,lot["id"]),"ondertussen gewijzigd")
        denied("#111 ongeldige lotnorm","SELECT recipe_save_lot_rule(%s,9,%s,51,false)",(v,lot["id"]),"check")
        denied("#111 andere productversie incompatibiliteit","SELECT recipe_save_compatibility_rule(%s,9,NULL,%s,'Fictief')",(v,other),"hetzelfde product")
        denied("#111 onbekende kwalificatie","SELECT recipe_save_personnel_requirement(%s,9,NULL,%s,'BAD','missing_training',1)",(v,root),"Onbekende kwalificatie")
        denied("#111 specificatiegrens met link niet verwijderen","SELECT recipe_delete_parameter_limit(%s,9,%s)",(v,limit),"foreign key")
        denied("#111 directe lotwrite","DELETE FROM recipe_lot_rule WHERE false",msg="permission denied")
        denied("#111 vreemd record niet verwijderen","SELECT recipe_delete_lot_rule(%s,0,%s)",(compatible,lot["id"]),"Onbekende receptinhoud")
        check("#111 afgewezen vereistenmutaties atomair",val("SELECT recipe_requirements_list(%s)",(v,))["change_no"]==9)
        changed=val("SELECT recipe_save_lot_rule(%s,9,%s,8,false)",(v,lot["id"]))
        check("#111 lotregel stabiele identiteit",changed["id"]==lot["id"] and changed["change_no"]==10)
        n=10
        for kind,item in (("compatibility_rule",comp),("lot_rule",lot),("specification_link",spec),("instruction",ins),("personnel_requirement",per),("equipment_requirement",eq)):
            n+=1
            check("#111 verwijderen "+kind,val("SELECT recipe_delete_"+kind+"(%s,%s,%s)",(v,n-1,item["id"]))==n)
        data=val("SELECT recipe_requirements_list(%s)",(v,))
        check("#111 vereisten leeg na gecontroleerd verwijderen",data["change_no"]==16 and all(not data[k] for k in ("equipment_requirements","personnel_requirements","instructions","specification_links","lot_rules","compatibility_rules")))
        check("#111 persoonlijke lotregel-audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_lot_rule' AND record_id=%s AND actie='DELETE' AND actor_user_id=%s AND actor_origin='personal'",(lot["id"],actor))==1)
        # #116.3: the same historical row is only verified after explicit linking.
        con.execute("RESET ROLE")
        cls=val("INSERT INTO equipment_class(code,name) VALUES ('F116-C-MIXER','Fictief') RETURNING id")
        con.execute("SET LOCAL ROLE mes_app")
        legacy=val("SELECT recipe_save_equipment_requirement(%s,16,NULL,%s,'F116-EQ','F116-C-MIXER','Fictief',1,NULL,NULL)",(v,root))
        con.execute("RESET ROLE")
        snapshot=val("SELECT recipe_review_snapshot(%s)",(v,))
        row=snapshot["recipe_equipment_requirement"][0]
        check("F4-116-C04 historische snapshot zonder nieuwe null-sleutels","equipment_class_id" not in row and "capacity_property_definition_id" not in row)
        check("F4-116-C04 bestaande code is geen impliciete koppeling",val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='equipment_class_unverified' AND record_id=%s)",(v,legacy["id"])))
        con.execute("SET LOCAL ROLE mes_app")
        denied("F4-116-C05 andere productscope","SELECT recipe_save_equipment_requirement_linked(%s,0,NULL,%s,'F116-EQ',%s,'Fictief',1,NULL,NULL)",(other,root,cls))
        denied("F4-116-C05 capaciteit zonder definitie","SELECT recipe_save_equipment_requirement_linked(%s,17,%s,%s,'F116-EQ',%s,'Fictief',1,10,NULL)",(v,legacy["id"],root,cls),"Minimumcapaciteit vereist")
        linked=val("SELECT recipe_save_equipment_requirement_linked(%s,17,%s,%s,'F116-EQ',%s,'Fictief',1,NULL,NULL)",(v,legacy["id"],root,cls))
        check("F4-116-C05 stabiele identiteit en teller",linked["id"]==legacy["id"] and linked["change_no"]==18)
        denied("F4-116-C05 legacy-interface mag koppeling niet wissen","SELECT recipe_save_equipment_requirement(%s,18,%s,%s,'F116-EQ','F116-C-MIXER','Fictief',1,NULL,NULL)",(v,legacy["id"],root),"expliciete middelencataloguskoppeling")
        con.execute("RESET ROLE")
        current=val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_equipment_requirement"][0]
        check("F4-116-C04 gekoppelde snapshot bevat expliciete identiteit",current["equipment_class_id"]==str(cls) and "capacity_property_definition_id" not in current)
        check("F4-116-C04 definitieblokkade vervalt",not val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='equipment_class_unverified' AND record_id=%s)",(v,legacy["id"])))
        check("F4-116-C05 persoonlijke wijzigingsaudit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_equipment_requirement' AND record_id=%s AND actie='UPDATE' AND actor_user_id=%s AND actor_origin='personal'",(legacy["id"],actor))==1)
        con.execute("SET LOCAL ROLE mes_app")
        # #116.3e: capacity behaviour; exact value, server-derived unit, no silent unit change (0161).
        con.execute("RESET ROLE")
        con.execute("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) ON CONFLICT DO NOTHING")
        cap_dim=val("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        cap_kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F116-CAP-MASS','Massa','ratio') RETURNING id",(cap_dim,))
        cap_kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F116-CAP-KG','kg','Kilogram') RETURNING id",(cap_kind,))
        cap_g=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F116-CAP-G','g','Gram') RETURNING id",(cap_kind,))
        prop_kg=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F116-CAP-KG-P','Fictieve capaciteit kg',%s,%s) RETURNING id",(cap_kind,cap_kg))
        prop_g=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F116-CAP-G-P','Fictieve capaciteit g',%s,%s) RETURNING id",(cap_kind,cap_g))
        con.execute("SET LOCAL ROLE mes_app")
        cap=val("SELECT recipe_save_equipment_requirement(%s,18,NULL,%s,'F116-CAP','F116-C-MIXER','Fictief',1,1000.125,%s)",(v,root,cap_kg))
        check("F4-116-C07 historische capaciteitseis vastgelegd",cap["change_no"]==19)
        con.execute("RESET ROLE")
        check("F4-116-C07 historische capaciteit is geen impliciete koppeling",val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='equipment_capacity_unverified' AND record_id=%s)",(v,cap["id"])))
        con.execute("SET LOCAL ROLE mes_app")
        denied("F4-116-C07 eigenschap zonder capaciteit","SELECT recipe_save_equipment_requirement_linked(%s,19,%s,%s,'F116-CAP',%s,'Fictief',1,NULL,%s)",(v,cap["id"],root,cls,prop_kg),"Minimumcapaciteit vereist")
        denied("F4-116-C07 onbekende capaciteitseigenschap","SELECT recipe_save_equipment_requirement_linked(%s,19,%s,%s,'F116-CAP',%s,'Fictief',1,1000.125,gen_random_uuid())",(v,cap["id"],root,cls),"Onbekende capaciteitseigenschap")
        denied("F4-116-C07 geen stilzwijgende eenheidswissel","SELECT recipe_save_equipment_requirement_linked(%s,19,%s,%s,'F116-CAP',%s,'Fictief',1,1000.125,%s)",(v,cap["id"],root,cls,prop_g),"andere eenheid")
        denied("F4-116-C07 verouderde teller","SELECT recipe_save_equipment_requirement_linked(%s,18,%s,%s,'F116-CAP',%s,'Fictief',1,1000.125,%s)",(v,cap["id"],root,cls,prop_kg),"ondertussen gewijzigd")
        check("F4-116-C07 geweigerde capaciteitsmutaties atomair",val("SELECT recipe_requirements_list(%s)",(v,))["change_no"]==19)
        cap_linked=val("SELECT recipe_save_equipment_requirement_linked(%s,19,%s,%s,'F116-CAP',%s,'Fictief',1,1000.125,%s)",(v,cap["id"],root,cls,prop_kg))
        check("F4-116-C07 stabiele identiteit en teller",cap_linked["id"]==cap["id"] and cap_linked["change_no"]==20)
        con.execute("RESET ROLE")
        stored=con.execute("SELECT minimum_capacity::text,capacity_unit_id,capacity_property_definition_id FROM recipe_equipment_requirement WHERE id=%s",(cap["id"],)).fetchone()
        check("F4-116-C07 exacte waarde en serverafgeleide eenheid",stored==("1000.125",cap_kg,prop_kg),str(stored))
        cap_snapshot=[r for r in val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_equipment_requirement"] if r["id"]==str(cap["id"])][0]
        check("F4-116-C07 snapshot bevat expliciete capaciteitseigenschap",cap_snapshot.get("capacity_property_definition_id")==str(prop_kg) and cap_snapshot.get("capacity_unit_id")==str(cap_kg))
        check("F4-116-C07 capaciteitsblokkade vervalt",not val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='equipment_capacity_unverified' AND record_id=%s)",(v,cap["id"])))
        check("F4-116-C07 persoonlijke capaciteitsaudit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_equipment_requirement' AND record_id=%s AND actie='UPDATE' AND actor_user_id=%s AND actor_origin='personal'",(cap["id"],actor))==1)
        con.execute("SET LOCAL ROLE mes_app")
        denied("F4-116-C07 gekoppelde capaciteit niet naar andere eenheid","SELECT recipe_save_equipment_requirement_linked(%s,20,%s,%s,'F116-CAP',%s,'Fictief',1,1000.125,%s)",(v,cap["id"],root,cls,prop_g),"andere eenheid")
        cleared=val("SELECT recipe_save_equipment_requirement_linked(%s,20,%s,%s,'F116-CAP',%s,'Fictief',1,NULL,NULL)",(v,cap["id"],root,cls))
        renewed=val("SELECT recipe_save_equipment_requirement_linked(%s,21,%s,%s,'F116-CAP',%s,'Fictief',1,500,%s)",(v,cap["id"],root,cls,prop_g))
        check("F4-116-C07 expliciet nieuwe capaciteit in andere eenheid",cleared["change_no"]==21 and renewed["id"]==cap["id"] and renewed["change_no"]==22)
        con.execute("RESET ROLE")
        check("F4-116-C07 nieuwe capaciteit exact vastgelegd",con.execute("SELECT minimum_capacity::text,capacity_unit_id FROM recipe_equipment_requirement WHERE id=%s",(cap["id"],)).fetchone()==("500",cap_g))
        con.execute("SET LOCAL ROLE mes_app")

        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actor,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#111 ingetrokken bevoegdheid vereisten","SELECT recipe_requirements_list(%s)",(v,))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#141 persoonlijk eenhedencatalogusbeheer")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('catalog.global','analist',wachtwoord_hash('test-catalog')),('catalog.scoped','analist',wachtwoord_hash('test-catalog'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='catalog.global'")
        scoped=val("SELECT id FROM gebruiker WHERE gebruikersnaam='catalog.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',NULL),(%s,'process_engineer',%s)",(actor,scoped,pa))
        con.execute("SET LOCAL ROLE mes_app")
        def login(name):
            proof=val("SELECT session_proof FROM execution_session_login(%s,'test-catalog',NULL)",(name,))
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        def denied(label,sql,params=(),msg="MES-materiaalbeheerbevoegdheid"):
            con.execute("SAVEPOINT catalog_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT catalog_guard")
            con.execute("RELEASE SAVEPOINT catalog_guard")
        login("catalog.scoped")
        denied("#141 productscope geen globaal catalogusbeheer","SELECT unit_catalog_list()")
        denied("#141 productscope geen dimensiecreatie","SELECT unit_catalog_create_dimension(0::smallint,1::smallint,0::smallint,0::smallint,0::smallint,0::smallint,0::smallint)")
        login("catalog.global")
        dim=val("SELECT unit_catalog_create_dimension(0::smallint,1::smallint,0::smallint,0::smallint,0::smallint,0::smallint,0::smallint)")
        kind=val("SELECT unit_catalog_create_kind(%s,'CAT_MASS','Massa','ratio')",(dim,))
        kg=val("SELECT unit_catalog_create_unit(%s,'CAT_KG','kg','Kilogram')",(kind,))
        g=val("SELECT unit_catalog_create_unit(%s,'CAT_G','g','Gram')",(kind,))
        mg=val("SELECT unit_catalog_create_unit(%s,'CAT_MG','mg','Milligram')",(kind,))
        c=val("SELECT unit_catalog_create_conversion(%s,%s,1000,1,0,'Fictieve bron')",(kg,g))
        denied("#141 ongeldige conversie atomair","SELECT unit_catalog_create_conversion(%s,%s,1000,0,0,'Fictieve bron')",(g,mg),"check")
        denied("#141 stale conversierevisie","SELECT unit_catalog_append_conversion(%s,0,1000,1,0,'Fictieve bron')",(c,),"revisie is gewijzigd")
        denied("#141 ratio-offset geweigerd","SELECT unit_catalog_append_conversion(%s,1,1000,1,1,'Fictieve bron')",(c,),"check")
        v2=val("SELECT unit_catalog_append_conversion(%s,1,1000,1,0,'Fictieve bron tweede versie')",(c,))
        data=val("SELECT unit_catalog_list()")
        versions=[x for x in data["versions"] if x["conversion_id"]==str(c)]
        check("#141 exacte revisies en persoonlijke actor",[x["revision"] for x in versions]==[1,2] and all(x["created_by"]==str(actor) for x in versions))
        check("#141 ongeldige identiteit niet opgeslagen",not any(x["from_unit_id"]==str(g) and x["to_unit_id"]==str(mg) for x in data["conversions"]))
        denied("#141 directe catalogusmutatie","DELETE FROM measurement_unit WHERE false",msg="permission denied")
        con.execute("RESET ROLE")
        check("#141 persoonlijke conversie-audit",val("SELECT count(*) FROM config_log WHERE tabel='unit_conversion_version' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal' AND actie='INSERT'",(v2,actor))==1)
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actor,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#141 ingetrokken catalogusbevoegdheid","SELECT unit_catalog_list()")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#141 persoonlijk schaalregelconceptbeheer")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('scaling.scoped','analist',wachtwoord_hash('test-scaling'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='scaling.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        def version(product,code):
            rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(product,code,actor))
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        v,other=version(pa,"SCALE-MANAGE"),version(pb,"SCALE-OTHER")
        dim=val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'SCALE_MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'SCALE_KG','kg','Kilogram') RETURNING id",(kind,))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('scaling.scoped','test-scaling',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        def denied(label,sql,params=(),msg="MES-receptbevoegdheid"):
            con.execute("SAVEPOINT scaling_manage")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT scaling_manage")
            con.execute("RELEASE SAVEPOINT scaling_manage")
        denied("#141 schaalregels andere productscope lezen","SELECT recipe_scaling_list(%s)",(other,))
        denied("#141 schaalregels andere productscope schrijven","SELECT recipe_save_scaling_rule(%s,0,NULL,'R','Fictief','nonlinear',%s,'Bron','Test')",(other,kg))
        root=val("SELECT recipe_save_element(%s,0,NULL,NULL,'procedure','ROOT','Root',1,true)",(v,))["id"]
        p=val("SELECT recipe_save_parameter(%s,1,NULL,%s,'Q','Massa','decimal','kg','per batch',true,'productie',true,%s)",(v,root,kg))["id"]
        limit=val("SELECT recipe_save_parameter_limit(%s,2,NULL,%s,'decimal','target',2,NULL,NULL,'fixed')",(v,p))["id"]
        r=val("SELECT recipe_save_scaling_rule(%s,3,NULL,'R','Fictief','nonlinear',%s,'Bron','Test')",(v,kg))
        i=val("SELECT recipe_save_scaling_input(%s,4,NULL,%s,'I','constant',NULL,NULL,2,%s,NULL)",(v,r["id"],kg))
        b=val("SELECT recipe_save_scaling_binding(%s,5,NULL,%s,%s,NULL)",(v,r["id"],limit))
        data=val("SELECT recipe_scaling_list(%s)",(v,))
        check("#141 schaalregels en gedeelde teller",data["change_no"]==6 and all(len(data[k])==1 for k in ("rules","inputs","bindings")))
        denied("#141 stale schaalregel","SELECT recipe_delete_scaling_binding(%s,5,%s)",(v,b["id"]),"ondertussen gewijzigd")
        denied("#141 zelfafhankelijkheid via persoonlijke functie","SELECT recipe_save_scaling_input(%s,6,NULL,%s,'CYCLE','parameter',%s,NULL,NULL,%s,NULL)",(v,r["id"],p,kg),"Circulaire afhankelijkheid")
        denied("#141 gebonden schaalregel niet verwijderen","SELECT recipe_delete_scaling_rule(%s,6,%s)",(v,r["id"]),"foreign key")
        denied("#141 directe schaalregelmutatie","DELETE FROM recipe_scaling_rule WHERE false",msg="permission denied")
        check("#141 afgewezen schaalmutaties atomair",val("SELECT recipe_scaling_list(%s)",(v,))["change_no"]==6)
        changed=val("SELECT recipe_save_scaling_rule(%s,6,%s,'R','Gewijzigd','nonlinear',%s,'Bron','Test')",(v,r["id"],kg))
        check("#141 stabiele schaalregelidentiteit",changed["id"]==r["id"] and changed["change_no"]==7)
        check("#141 gecontroleerde uitvoerkoppeling verwijderen",val("SELECT recipe_delete_scaling_binding(%s,7,%s)",(v,b["id"]))==8)
        check("#141 gecontroleerde invoer verwijderen",val("SELECT recipe_delete_scaling_input(%s,8,%s)",(v,i["id"]))==9)
        check("#141 gecontroleerde regel verwijderen",val("SELECT recipe_delete_scaling_rule(%s,9,%s)",(v,r["id"]))==10)
        data=val("SELECT recipe_scaling_list(%s)",(v,))
        check("#141 lege schaalgrafiek na verwijderen",data["change_no"]==10 and all(not data[k] for k in ("rules","inputs","bindings")))
        con.execute("RESET ROLE")
        check("#141 persoonlijke schaalregel-audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_scaling_rule' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal' AND actie='DELETE'",(r["id"],actor))==1)
        prop=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F116-SCALE','Fictief',%s,%s) RETURNING id",(kind,kg))
        con.execute("SET LOCAL ROLE mes_app")
        rule=val("SELECT recipe_save_scaling_rule(%s,10,NULL,'F116-R','Fictief','nonlinear',%s,'Bron','Test')",(v,kg))
        old=val("SELECT recipe_save_scaling_input(%s,11,NULL,%s,'F116-I','equipment_property',NULL,'F116-SCALE',NULL,%s,NULL)",(v,rule["id"],kg))
        con.execute("RESET ROLE")
        old_snapshot=val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_scaling_input"][0]
        check("F4-116-C06 historische schaalbron zonder nieuwe null-sleutel","equipment_property_definition_id" not in old_snapshot)
        con.execute("SET LOCAL ROLE mes_app")
        denied("F4-116-C06 andere productscope","SELECT recipe_save_scaling_input_linked(%s,0,NULL,%s,'F116-I',%s)",(other,rule["id"],prop))
        denied("F4-116-C06 onbekende eigenschap","SELECT recipe_save_scaling_input_linked(%s,12,%s,%s,'F116-I',gen_random_uuid())",(v,old["id"],rule["id"]),"Onbekende middeleneigenschap")
        linked=val("SELECT recipe_save_scaling_input_linked(%s,12,%s,%s,'F116-I',%s)",(v,old["id"],rule["id"],prop))
        check("F4-116-C06 stabiele bronidentiteit en teller",linked["id"]==old["id"] and linked["change_no"]==13)
        denied("F4-116-C06 legacy-interface mag koppeling niet wissen","SELECT recipe_save_scaling_input(%s,13,%s,%s,'F116-I','constant',NULL,NULL,2,%s,NULL)",(v,old["id"],rule["id"],kg),"expliciete eigenschapskoppeling")
        con.execute("RESET ROLE")
        scale_g=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F116-SCALE-G','g','Gram') RETURNING id",(kind,))
        prop_scale_g=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F116-SCALE-G','Fictief gram',%s,%s) RETURNING id",(kind,scale_g))
        con.execute("SET LOCAL ROLE mes_app")
        denied("F4-116-C06 geen stilzwijgende eenheidswissel schaalbron","SELECT recipe_save_scaling_input_linked(%s,13,%s,%s,'F116-I',%s)",(v,old["id"],rule["id"],prop_scale_g),"andere eenheid")
        con.execute("RESET ROLE")
        current=val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_scaling_input"][0]
        check("F4-116-C06 exacte eigenschap en eenheid",current["equipment_property_definition_id"]==str(prop) and current["equipment_property"]=="F116-SCALE" and current["unit_id"]==str(kg))
        check("F4-116-C06 complexe schaling blijft geblokkeerd",val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='complex_scaling_unproven' AND record_id=%s)",(v,rule["id"])))
        check("F4-116-C06 persoonlijke schaalbronaudit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_scaling_input' AND record_id=%s AND actie='UPDATE' AND actor_user_id=%s AND actor_origin='personal'",(old["id"],actor))==1)

        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actor,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#141 ingetrokken schaalregelbevoegdheid","SELECT recipe_scaling_list(%s)",(v,))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#141 begrensde schaalformuledefinitie")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'EXPRESSION-TEST',%s) RETURNING id",(pa,actor))
        v=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        dim=val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'EXPR_MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'EXPR_KG','kg','Kilogram') RETURNING id",(kind,))
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('expression.scoped','analist',wachtwoord_hash('test-expression'))")
        user=val("SELECT id FROM gebruiker WHERE gebruikersnaam='expression.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(user,pa))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('expression.scoped','test-expression',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        r=val("SELECT recipe_save_scaling_rule(%s,0,NULL,'R','Fictief','nonlinear',%s,'Bron','Test')",(v,kg))["id"]
        i=val("SELECT recipe_save_scaling_input(%s,1,NULL,%s,'I','constant',NULL,NULL,2,%s,NULL)",(v,r,kg))["id"]
        from psycopg.types.json import Jsonb
        token={"op":"input","id":str(i)}
        valid=Jsonb([token,token,{"op":"add"}])
        sql="SELECT recipe_save_scaling_expression(%s,%s,%s,%s)"
        def denied(label,query,params=(),msg="schaalformule"):
            con.execute("SAVEPOINT expression_guard")
            faalt(label,query,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT expression_guard")
            con.execute("RELEASE SAVEPOINT expression_guard")
        denied("#141 script geweigerd",sql,(v,2,r,Jsonb([{"op":"eval","script":"1+1"}])),"schaalformuletoken")
        denied("#141 ontbrekende operand",sql,(v,2,r,Jsonb([token,{"op":"add"}])),"Onvoldoende operanden")
        denied("#141 meerdere resultaten",sql,(v,2,r,Jsonb([token,token])),"precies één resultaat")
        denied("#141 onbekende input",sql,(v,2,r,Jsonb([{"op":"input","id":"00000000-0000-0000-0000-000000000000"}])),"dezelfde regel")
        expression=val(sql,(v,2,r,valid))
        data=val("SELECT recipe_scaling_list(%s)",(v,))
        check("#141 formule en teller",data["change_no"]==3 and len(data["expressions"])==1 and data["expressions"][0]["tokens"]==[token,token,{"op":"add"}])
        denied("#141 stale formule",sql,(v,2,r,valid),"ondertussen gewijzigd")
        denied("#141 invoer beschermd","SELECT recipe_delete_scaling_input(%s,3,%s)",(v,i),"Verwijder eerst de schaalformule")
        denied("#141 directe formulewrite","DELETE FROM recipe_scaling_expression WHERE false",msg="permission denied")
        check("#141 afwijzingen behouden teller",val("SELECT recipe_scaling_list(%s)",(v,))["change_no"]==3)
        changed=val(sql,(v,3,r,Jsonb([token])))
        check("#141 stabiele formule-identiteit",changed["id"]==expression["id"] and changed["change_no"]==4)
        check("#141 formule verwijderen",val("SELECT recipe_delete_scaling_expression(%s,4,%s)",(v,r))==5)
        check("#141 invoer daarna verwijderen",val("SELECT recipe_delete_scaling_input(%s,5,%s)",(v,i))==6)
        con.execute("RESET ROLE")
        check("#141 persoonlijke formule-audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_scaling_expression' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal' AND actie='DELETE'",(expression["id"],user))==1)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#141 statische fysische schaalformulevalidatie")
    con.execute("BEGIN")
    try:
        from psycopg.types.json import Jsonb
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'PHYSICAL-TEST',%s) RETURNING id",(pa,actor))
        v=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        def unit(code,symbol,dims,sem="ratio"):
            con.execute("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (%s,%s,%s,%s,%s,%s,%s) ON CONFLICT DO NOTHING",dims)
            dim=val("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(%s,%s,%s,%s,%s,%s,%s)",dims)
            kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,%s,%s,%s) RETURNING id",(dim,code,code,sem))
            return val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,%s,%s,%s) RETURNING id",(kind,code,symbol,code))
        kg=unit("PHYS_KG","kg",(0,1,0,0,0,0,0))
        volume=unit("PHYS_VOLUME","m3",(3,0,0,0,0,0,0))
        density=unit("PHYS_DENSITY","kg/m3",(-3,1,0,0,0,0,0))
        kelvin=unit("PHYS_K","K",(0,0,0,0,1,0,0),"absolute")
        one_unit=unit("PHYS_ONE","1",(0,0,0,0,0,0,0))
        square=unit("PHYS_SQUARE","kg2",(0,2,0,0,0,0,0))
        def rule(code,output):
            return val("INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES (%s,%s,'Fictief','nonlinear',%s,'Bron','Test') RETURNING id",(v,code,output))
        def inp(r,code,u,value):
            i=val("INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,constant_value,unit_id) VALUES (%s,%s,%s,'constant',%s,%s) RETURNING id",(v,r,code,value,u))
            return {"op":"input","id":str(i)}
        sql="INSERT INTO recipe_scaling_expression(recipe_version_id,rule_id,tokens) VALUES (%s,%s,%s)"
        def denied(label,r,tokens,msg):
            con.execute("SAVEPOINT physical_guard")
            faalt(label,sql,(v,r,Jsonb(tokens)),msg)
            con.execute("ROLLBACK TO SAVEPOINT physical_guard")
            con.execute("RELEASE SAVEPOINT physical_guard")
        r=rule("ADD",kg); a=inp(r,"A",kg,2); b=inp(r,"B",volume,3)
        denied("#141 massa en volume optellen",r,[a,b,{"op":"add"}],"dezelfde bewezen eenheid")
        con.execute(sql,(v,r,Jsonb([a,a,{"op":"add"}])))
        r=rule("DENSITY",density); a=inp(r,"M",kg,2); b=inp(r,"V",volume,3)
        con.execute(sql,(v,r,Jsonb([a,b,{"op":"divide"}])))
        r=rule("BAD_OUTPUT",kg); a=inp(r,"M",kg,2); b=inp(r,"V",volume,3)
        denied("#141 verkeerde uitvoerdimensie",r,[a,b,{"op":"divide"}],"past niet bij dimensie")
        r=rule("ABS",kelvin); a=inp(r,"T",kelvin,300)
        denied("#141 absolute temperatuur niet als ratio",r,[a,a,{"op":"multiply"}],"Absolute grootheden")
        r=rule("POWER",square); a=inp(r,"M",kg,2); b=inp(r,"EXP",one_unit,2); c=inp(r,"BAD_EXP",one_unit,1.5)
        denied("#141 fractionele exponent nog niet ondersteund",r,[a,c,{"op":"power"}],"gehele constante")
        con.execute(sql,(v,r,Jsonb([a,b,{"op":"power"}])))
        check("#141 drie geldige dimensieconcepten",val("SELECT count(*) FROM recipe_scaling_expression WHERE recipe_version_id=%s",(v,))==3)
    finally:
        con.execute("ROLLBACK")


    print("\n#141 expliciete materiaaleenheidskoppeling")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('mapping.global','analist',wachtwoord_hash('test-mapping')),('mapping.scoped','analist',wachtwoord_hash('test-mapping'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mapping.global'")
        scoped=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mapping.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',NULL),(%s,'process_engineer',%s)",(actor,scoped,pa))
        dim=val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'MAP_MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'MAP_KG','kg','Kilogram') RETURNING id",(kind,))
        g=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'MAP_G','g','Gram') RETURNING id",(kind,))
        con.execute("SET LOCAL ROLE mes_app")
        def login(name):
            proof=val("SELECT session_proof FROM execution_session_login(%s,'test-mapping',NULL)",(name,))
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        def denied(label,sql,params=(),msg="MES-materiaalbeheerbevoegdheid"):
            con.execute("SAVEPOINT mapping_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT mapping_guard")
            con.execute("RELEASE SAVEPOINT mapping_guard")
        login("mapping.global")
        legacy=val("SELECT material_create_definition('MAP-LEGACY','Fictief',NULL,'kg',NULL,NULL)")
        v2=val("SELECT material_append_version_with_unit(%s,1,'Fictief',NULL,%s)",(legacy,kg))
        new=val("SELECT material_create_definition_with_unit('MAP-NEW','Fictief',NULL,%s,NULL,NULL)",(kg,))
        denied("#141 onbekende eenheid atomair","SELECT material_create_definition_with_unit('MAP-BAD','Fictief',NULL,NULL,NULL,NULL)",msg="Onbekende cataloguseenheid")
        denied("#141 stale materiaaleenheidskoppeling","SELECT material_append_version_with_unit(%s,1,'Fictief',NULL,%s)",(legacy,g),"Materiaalrevisie is gewijzigd")
        denied("#141 oude tekstinterface verliest koppeling niet","SELECT material_append_version(%s,2,'Fictief',NULL,'kg')",(legacy,),"Expliciete cataloguseenheid")
        v3=val("SELECT material_append_version_with_unit(%s,2,'Fictief',NULL,%s)",(legacy,g))
        data=val("SELECT material_list()")
        versions=[x for x in data["versions"] if x["material_definition_id"]==str(legacy)]
        check("#141 historische materiaalrevisies behouden",[(x["revision"],x["unit"],x["measurement_unit_id"]) for x in versions]==[(1,"kg",None),(2,"kg",str(kg)),(3,"g",str(g))])
        check("#141 ongeldige materiaalidentiteit teruggerold",not any(x["code"]=="MAP-BAD" for x in data["definitions"]))
        login("mapping.scoped")
        check("#141 productgebonden catalogusselectie",any(x["id"]==str(kg) for x in val("SELECT recipe_unit_catalog_list(%s)",(pa,))["units"]))
        denied("#141 vreemde productscope cataloguslezing","SELECT recipe_unit_catalog_list(%s)",(pb,),"MES-receptbevoegdheid")
        denied("#141 productgebonden engineer geen materiaalmutatie","SELECT material_append_version_with_unit(%s,3,'Fictief',NULL,%s)",(legacy,kg))
        denied("#141 productgebonden engineer geen catalogusmutatie","SELECT unit_catalog_create_unit(%s,'MAP-BAD','bad','bad')",(kind,))
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(scoped,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#141 ingetrokken productscope cataloguslezing","SELECT recipe_unit_catalog_list(%s)",(pa,),"MES-receptbevoegdheid")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#112 MBR-levenscyclusfundament")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'LIFECYCLE-TEST',%s) RETURNING id",(pa,actor))
        v=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        check("#112 nieuwe versie uitsluitend concept",val("SELECT lifecycle_status FROM master_recipe_version WHERE id=%s",(v,))=="draft")
        def denied(label,sql,params=(),msg="MBR"):
            con.execute("SAVEPOINT lifecycle_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT lifecycle_guard")
            con.execute("RELEASE SAVEPOINT lifecycle_guard")
        denied("#112 geen directe statusovergang","UPDATE master_recipe_version SET lifecycle_status='released',change_no=change_no+1 WHERE id=%s",(v,),"statusovergang")
        denied("#112 geen vrijgegeven versie bij creatie","INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,2,'Fictief',%s,'released')",(rid,actor),"moet een concept zijn")
        check("#112 statusafwijzing laat teller intact",val("SELECT change_no FROM master_recipe_version WHERE id=%s",(v,))==0)
        tables=["recipe_procedural_element","recipe_dependency","recipe_parameter","recipe_parameter_limit","recipe_formula","recipe_material_requirement","recipe_equipment_requirement","recipe_personnel_requirement","recipe_instruction","recipe_specification_link","recipe_lot_rule","recipe_compatibility_rule","recipe_scaling_rule","recipe_scaling_input","recipe_scaling_binding","recipe_scaling_expression"]
        for table in tables:
            check("#112 lifecycleguard "+table,val("SELECT count(*) FROM pg_trigger WHERE tgrelid=%s::regclass AND tgname=%s AND tgenabled='O' AND NOT tgisinternal",("fabriek."+table,table+"_00_lifecycle"))==1)
        check("#112 geen directe app-statusmutatie",not val("SELECT has_column_privilege('mes_app','fabriek.master_recipe_version','lifecycle_status','UPDATE')"))
    finally:
        con.execute("ROLLBACK")


    print("\n#112 versiegebonden MOC-concept")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('moc.scoped','analist',wachtwoord_hash('test-moc'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='moc.scoped'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        def version(product,code):
            rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(product,code,actor))
            first=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
            second=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,2,'Fictief',%s) RETURNING id",(rid,actor))
            return first,second
        first,v=version(pa,"MOC-A")
        foreign,_=version(pb,"MOC-B")
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('moc.scoped','test-moc',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        def denied(label,sql,params=(),msg="MOC"):
            con.execute("SAVEPOINT moc_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT moc_guard")
            con.execute("RELEASE SAVEPOINT moc_guard")
        denied("#112 MOC vreemde productscope","SELECT recipe_change_list(%s)",(foreign,),"MES-receptbevoegdheid")
        denied("#112 MOC verkeerde referentie","SELECT recipe_create_change_request(%s,0,%s,'Reden','Impact')",(v,foreign),"eerdere revisie")
        denied("#112 MOC revisie zonder referentie","SELECT recipe_create_change_request(%s,0,NULL,'Reden','Impact')",(v,),"eerste receptrevisie")
        initial=val("SELECT recipe_create_change_request(%s,0,NULL,'Initiële invoer','Fictief')",(first,))
        req=val("SELECT recipe_create_change_request(%s,0,%s,'Wijziging','Fictief')",(v,first))
        check("#112 MOC initiële en revisieclassificatie",val("SELECT recipe_change_list(%s)",(first,))["request"]["change_kind"]=="initial" and val("SELECT recipe_change_list(%s)",(v,))["request"]["change_kind"]=="revision")
        denied("#112 MOC stale","SELECT recipe_update_change_request(%s,0,%s,'Oud','Oud')",(v,req["id"]),"ondertussen gewijzigd")
        impact=val("SELECT recipe_save_change_impact(%s,1,NULL,%s,'formula','Fictief')",(v,req["id"]))
        denied("#112 MOC impact vreemd dossier","SELECT recipe_save_change_impact(%s,2,NULL,%s,'quality','Fictief')",(v,initial["id"]),"foreign key")
        denied("#112 MOC impact onbekend","SELECT recipe_save_change_impact(%s,2,NULL,%s,'unknown','Fictief')",(v,req["id"]),"check constraint")
        data=val("SELECT recipe_change_list(%s)",(v,))
        check("#112 MOC dossier en teller",data["change_no"]==2 and data["request"]["baseline_version_id"]==str(first) and data["impacts"][0]["area"]=="formula")
        denied("#112 MOC directe tabelmutatie","DELETE FROM recipe_change_request WHERE false",msg="permission denied")
        check("#112 MOC impact verwijderen",val("SELECT recipe_delete_change_impact(%s,2,%s)",(v,impact["id"]))==3)
        updated=val("SELECT recipe_update_change_request(%s,3,%s,'Nieuwe reden','Nieuwe impact')",(v,req["id"]))
        check("#112 MOC stabiele identiteit",updated["id"]==req["id"] and updated["change_no"]==4)
        con.execute("RESET ROLE")
        check("#112 MOC persoonlijke audit",val("SELECT count(*) FROM config_log WHERE tabel='recipe_change_request' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal' AND actie='UPDATE'",(req["id"],actor))==1)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#112 inhoudelijke MBR-versievergelijking")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'COMPARE-TEST',%s) RETURNING id",(pa,actor))
        def version(rev):
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,%s,'Fictief',%s) RETURNING id",(rid,rev,actor))
        a,b=version(1),version(2)
        for v in (a,b):
            root=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
            con.execute("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'P','Fictief','decimal','kg','per batch',true,'productie',false)",(v,root))
        con.execute("INSERT INTO recipe_change_request(recipe_version_id,baseline_version_id,change_kind,reason,impact_description,created_by) VALUES (%s,%s,'revision','Fictief','Fictief',%s)",(b,a,actor))
        check("#112 vergelijking negeert lokale record-ID's",val("SELECT count(*) FROM (SELECT * FROM recipe_comparison_rows(%s) EXCEPT SELECT * FROM recipe_comparison_rows(%s)) q",(a,b))==0)
        con.execute("UPDATE recipe_parameter SET name='Gewijzigd' WHERE recipe_version_id=%s",(b,))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,6,true)",(b,))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,true)",(a,))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('mes.engineer','demo',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        data=val("SELECT recipe_compare_change(%s)",(b,))
        check("#112 gewijzigde inhoud onafhankelijk van impactlabels",data["baseline_version_id"]==str(a) and {(x["area"],x["change"]) for x in data["differences"]}=={("parameters","changed"),("lot","changed")})
        check("#112 vergelijking behoudt tellers",data["change_no"]==0 and data["baseline_change_no"]==0)
        check("#112 geen directe projectiefunctie",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_comparison_rows(uuid)','EXECUTE')"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\nD108 beoordelingsmatrix v1")
    for area,expected in [
        ("header",["engineering"]),
        ("personnel",["engineering","production"]),
        ("quality",["engineering","quality"]),
        *[(a,["engineering","production","quality"]) for a in
          ("procedure","parameters","formula","materials","equipment","instructions","lot","scaling","other","unknown")]
    ]:
        check("D108 matrix "+area,val("SELECT recipe_review_matrix_v1(false,%s::text[])",([area],))==expected)
    check("D108 initiële definitie alle domeinen",val("SELECT recipe_review_matrix_v1(true,ARRAY[]::text[])")==["engineering","production","quality"])
    check("D108 combinatie personeel en kwaliteit",val("SELECT recipe_review_matrix_v1(false,ARRAY['personnel','quality'])")==["engineering","production","quality"])
    check("D108 onbekende gebieden fail closed",val("SELECT recipe_review_matrix_v1(false,NULL)")==["engineering","production","quality"])
    check("D108 interne actorfunctie afgeschermd",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_review_actor(uuid,text)','EXECUTE')"))
    check("D108 preview beschikbaar",val("SELECT has_function_privilege('mes_app','fabriek.recipe_review_requirements(uuid)','EXECUTE')"))
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'REVIEW-MATRIX-TEST',%s) RETURNING id",(pa,actor))
        a=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        b=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,2,'Fictief',%s) RETURNING id",(rid,actor))
        con.execute("INSERT INTO recipe_change_request(recipe_version_id,baseline_version_id,change_kind,reason,impact_description,created_by) VALUES (%s,%s,'revision','Fictief','Fictief',%s)",(b,a,actor))
        req=val("SELECT id FROM recipe_change_request WHERE recipe_version_id=%s",(b,))
        con.execute("INSERT INTO recipe_change_impact(recipe_version_id,request_id,area,explanation) VALUES (%s,%s,'header','Fictief')",(b,req))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,true),(%s,6,true)",(a,b))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('mes.engineer','demo',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        data=val("SELECT recipe_review_requirements(%s)",(b,))
        check("D108 automatische impact voegt verplichte beoordelingen toe",data["impact_areas"]==["header","lot"] and data["required_reviews"]==["engineering","production","quality"])
        check("D108 preview versiegebonden",data["matrix_version"]==1 and data["change_no"]==0 and data["baseline_version_id"]==str(a))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\nD108 beoordelingsbewijs afgeschermd")
    for sig in ("recipe_review_snapshot(uuid)","recipe_review_contributors(uuid)","recipe_prepare_review_round(uuid,integer,integer)"):
        check("D108 interne functie afgeschermd "+sig,not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,)))
    for table in ("recipe_review_round","recipe_review_decision"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("D108 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('mes.engineer','demo',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        rid=val("SELECT recipe_create(%s,'ROUND-TEST','Fictief','')",(pa,))
        v=val("SELECT (x->'versions'->0->>'id')::uuid FROM jsonb_array_elements(recipe_list(%s)) x WHERE x->>'id'=%s",(pa,str(rid)))
        req=val("SELECT recipe_create_change_request(%s,0,NULL,'Reden','Impact')",(v,))
        con.execute("RESET ROLE")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        r=val("SELECT recipe_prepare_review_round(%s,1,NULL)",(v,))
        check("D108 exacte ronde en auteurs",val("SELECT change_no=1 AND contributors=ARRAY[%s]::uuid[] AND required_reviews=ARRAY['engineering','production','quality'] FROM recipe_review_round WHERE id=%s",(actor,r)))
        check("D108 ronde legt volledige MOC vast",val("SELECT snapshot->'current'->'recipe_change_request'->0->>'id' FROM recipe_review_round WHERE id=%s",(r,))==req["id"])
        def denied(label,sql,params=(),msg=""):
            con.execute("SAVEPOINT review_round_guard")
            faalt(label,sql,params,msg)
            con.execute("ROLLBACK TO SAVEPOINT review_round_guard")
            con.execute("RELEASE SAVEPOINT review_round_guard")
        denied("D108 bijdrager mag niet beoordelen","INSERT INTO recipe_review_decision(round_id,domain,decision,reason,reviewer_id) VALUES (%s,'engineering','approve','Fictief',%s)",(r,actor),"Zelfgoedkeuring")
        other=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.eng.approver'")
        denied("D108 besluiten buiten actuele ronde gesloten","INSERT INTO recipe_review_decision(round_id,domain,decision,reason,reviewer_id) VALUES (%s,'engineering','approve','Fictief',%s)",(r,other),"niet actueel")
        denied("D108 ronde onveranderlijk","UPDATE recipe_review_round SET change_no=2 WHERE id=%s",(r,),"onveranderlijk")
        denied("D108 ronde niet verwijderbaar","DELETE FROM recipe_review_round WHERE id=%s",(r,),"onveranderlijk")
        check("D108 voorbereiding opent geen statusovergang",val("SELECT lifecycle_status FROM master_recipe_version WHERE id=%s",(v,))=="draft")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\nD108 persoonlijke beoordelingsworkflow")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        con.execute("SET LOCAL ROLE mes_app")
        def review_login(name):
            proof=val("SELECT session_proof FROM execution_session_login(%s,'demo',NULL)",(name,))
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        review_login("mes.engineer")
        rid=val("SELECT recipe_create(%s,'REVIEW-WORKFLOW-TEST','Fictief','')",(pa,))
        v=val("SELECT (x->'versions'->0->>'id')::uuid FROM jsonb_array_elements(recipe_list(%s)) x WHERE x->>'id'=%s",(pa,str(rid)))
        val("SELECT recipe_create_change_request(%s,0,NULL,'Reden','Impact')",(v,))
        check("D108 verkeerde indienersbevestiging",val("SELECT recipe_submit_review_confirmed(%s,1,NULL,'onjuist')",(v,))["status"]=="denied")
        submitted=val("SELECT recipe_submit_review_confirmed(%s,1,NULL,'demo')",(v,))
        r=submitted["round_id"]
        check("D108 indiening met herbevestiging",submitted["status"]=="submitted")
        con.execute("RESET ROLE")
        check("D108 review bevriest inhoud zonder tellerwijziging",val("SELECT lifecycle_status='in_review' AND change_no=1 FROM master_recipe_version WHERE id=%s",(v,)))
        check("D108 onjuist wachtwoord geregistreerd",val("SELECT count(*) FROM inlogpoging WHERE gebruikersnaam='mes.engineer' AND uitkomst='mislukt'")>0)
        con.execute("SET LOCAL ROLE mes_app")
        review_login("mes.eng.approver")
        check("D108 onjuist beoordelaarswachtwoord",val("SELECT recipe_decide_review_confirmed(%s,1,'engineering','approve','Fictief','onjuist')",(r,))["status"]=="denied")
        con.execute("RESET ROLE")
        check("D108 geen besluit bij onjuist wachtwoord",val("SELECT count(*) FROM recipe_review_decision WHERE round_id=%s",(r,))==0)
        con.execute("SET LOCAL ROLE mes_app")
        review_login("mes.eng.approver")
        a=val("SELECT recipe_decide_review_confirmed(%s,1,'engineering','approve','Fictief','demo')",(r,))
        check("D108 engineering alleen onvoldoende",a["status"]=="decided" and a["lifecycle_status"]=="in_review")
        review_login("mes.manager")
        b=val("SELECT recipe_decide_review_confirmed(%s,1,'production','approve','Fictief','demo')",(r,))
        check("D108 productie alleen onvoldoende",b["lifecycle_status"]=="in_review")
        review_login("mes.quality.approver")
        c=val("SELECT recipe_decide_review_confirmed(%s,1,'quality','approve','Fictief','demo')",(r,))
        check("D108 alle drie besluiten vereist",c["lifecycle_status"]=="approved")
        con.execute("RESET ROLE")
        check("D108 goedkeuring is geen vrijgave",val("SELECT lifecycle_status='approved' AND change_no=1 FROM master_recipe_version WHERE id=%s",(v,)))
        check("D108 drie onafhankelijke historische besluiten",val("SELECT count(DISTINCT reviewer_id) FROM recipe_review_decision WHERE round_id=%s",(r,))==3)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#112 inhoudelijke vrijgavevalidatie")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'RELEASE-VALIDATION-TEST',%s) RETURNING id",(pa,actor))
        v=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,actor))
        def codes():
            return set(val("SELECT array_agg(DISTINCT code) FROM recipe_release_blockers(%s)",(v,)) or [])
        check("#112 onvolledig recept geblokkeerd",codes()=={"missing_moc","missing_root","missing_formula","missing_lot_rule","no_batch_phase"})
        root=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','ROOT','Root',1) RETURNING id",(v,))
        check("#112 lege proceduretak geblokkeerd","empty_procedure_branch" in codes())
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit) VALUES (%s,100,'kg')",(v,))
        check("#112 onbekende referentie-eenheid geblokkeerd","unmapped_formula_unit" in codes())
        con.execute("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'P','Fictief','decimal','kg','per batch',true,'productie',false)",(v,root))
        check("#112 onbekende parametereenheid geblokkeerd","unmapped_parameter_unit" in codes())
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,6,true)",(v,))
        check("#112 expliciete variabele lotnorm","missing_lot_rule" not in codes())
        con.execute("SAVEPOINT release_guard")
        faalt("#112 assert blokkeert onvolledig recept","SELECT recipe_assert_release_content(%s)",(v,),"vrijgave geblokkeerd")
        con.execute("ROLLBACK TO SAVEPOINT release_guard")
        con.execute("RELEASE SAVEPOINT release_guard")
        check("#112 interne poort afgeschermd",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_assert_release_content(uuid)','EXECUTE')"))
        check("#112 validatie verandert geen inhoud",val("SELECT lifecycle_status='draft' AND change_no=0 FROM master_recipe_version WHERE id=%s",(v,)))
    finally:
        con.execute("ROLLBACK")


    print("\n#112 vrijgavebewijs en geldigheid")
    for table in ("recipe_release","recipe_release_withdrawal"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("#112 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    for sig in ("recipe_effective_release(uuid,timestamptz,timestamptz)","recipe_release_intervals(uuid,timestamptz)"):
        check("#112 interne geldigheidsfunctie "+sig,not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,)))
    con.execute("BEGIN")
    try:
        check("#112 geen impliciet geldig recept",val("SELECT recipe_effective_release(gen_random_uuid(),now(),now())") is None)
    finally:
        con.execute("ROLLBACK")


    print("\nD109 persoonlijke vrijgavebevoegdheden")
    for role,permission in [
        ("engineering_approver","recipe.release"),
        ("engineering_approver","recipe.withdraw.engineering"),
        ("quality_approver","recipe.withdraw.quality")
    ]:
        check("D109 "+role+" "+permission,val("SELECT EXISTS(SELECT 1 FROM authorization_role_permission WHERE role_code=%s AND permission_code=%s)",(role,permission)))
    check("D109 geen vrijgaverecht auteur of beheer",not val("SELECT EXISTS(SELECT 1 FROM authorization_role_permission WHERE permission_code='recipe.release' AND role_code<>'engineering_approver')"))
    for sig in ("recipe_release_confirmed(uuid,uuid,integer,timestamptz,text,text)","recipe_withdraw_confirmed(uuid,text,text)"):
        check("D109 persoonlijke interface "+sig,val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,)))
    check("D109 interne actor afgeschermd",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_release_actor(uuid,boolean)','EXECUTE')"))


    print("\n#112 persoonlijke beoordelingsleestoegang")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('review.read.scoped','analist',wachtwoord_hash('test-review-read'))")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='review.read.scoped'")
        grant_id=val("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'quality_approver',%s) RETURNING id",(actor,pa))
        check("#112 review read scope positief",val("SELECT recipe_review_read_permitted(%s,%s)",(actor,pa)))
        check("#112 review read scope negatief",not val("SELECT recipe_review_read_permitted(%s,%s)",(actor,pb)))
        check("#112 review read geen conceptrecht",not val("SELECT authorization_permits(%s,'recipe.draft.manage',NULL,%s,NULL)",(actor,pa)))
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('review.read.scoped','test-review-read',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        check("#112 lege review inbox toegestaan",isinstance(val("SELECT recipe_review_inbox(%s)",(pa,)),list))
        def denied(label,sql,params=()):
            con.execute("SAVEPOINT review_read_guard")
            faalt(label,sql,params,"Geen actuele MES-beoordelingsleestoegang")
            con.execute("ROLLBACK TO SAVEPOINT review_read_guard")
            con.execute("RELEASE SAVEPOINT review_read_guard")
        denied("#112 vreemde review scope","SELECT recipe_review_inbox(%s)",(pb,))
        denied("#112 onbekend dossier niet lekken","SELECT recipe_review_dossier(gen_random_uuid())")
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE id=%s",(grant_id,))
        con.execute("SET LOCAL ROLE mes_app")
        denied("#112 ingetrokken reviewrecht","SELECT recipe_review_inbox(%s)",(pa,))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")
    check("#112 interne leeshelper afgeschermd",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_review_read_permitted(uuid,uuid)','EXECUTE')"))
    check("#112 geen directe snapshottoegang",not val("SELECT has_table_privilege('mes_app','fabriek.recipe_review_round','SELECT')"))

    print("\nWP5.3 D140 en D141: persoonlijke MOC-vrijgaven met lotcontract")
    con.execute("BEGIN")
    try:
        product=val("SELECT id FROM product WHERE code='PRD-A'")
        engineer=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        batch_step=val("SELECT id FROM processtap WHERE code='PS1'")
        formation_step=val("SELECT id FROM processtap WHERE code='PS16'")
        dim=one("""SELECT id FROM quantity_dimension
                   WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)""")
        dimension_id=dim[0] if dim else val("""INSERT INTO quantity_dimension
            (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)
            VALUES (0,1,0,0,0,0,0) RETURNING id""")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'MASS-M2','Fictief','ratio') RETURNING id",(dimension_id,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'KG-M2','kg','Fictief') RETURNING id",(kind,))
        # D185: de overige meetvelden van deze stappen meten in graden; hun eenheid staat in de catalogus.
        celsius_dim=one("""SELECT id FROM quantity_dimension
                   WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,0,0,0,1,0,0)""")
        celsius_dim=celsius_dim[0] if celsius_dim else val("""INSERT INTO quantity_dimension
            (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,0,0,0,1,0,0) RETURNING id""")
        con.execute("""WITH k AS (INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'TEMP-M2','Fictief','absolute') RETURNING id)
                       INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) SELECT id,'CEL-M2','°C','Fictief' FROM k
                        WHERE NOT EXISTS (SELECT 1 FROM measurement_unit WHERE symbol='°C')""",(celsius_dim,))
        field_ids={}
        for code,step in (("SOURCE",batch_step),("TARGET",formation_step)):
            field_ids[code]=val("""INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer)
                                  VALUES (%s,%s,'Fictief M2','gewicht','kg',990) RETURNING id""",(step,"M2-"+code))
        recipe=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'M2-LOT-CONTRACT',%s) RETURNING id",(product,engineer))

        def lot_review_login(name):
            session=val("SELECT session_proof FROM execution_session_login(%s,'demo',NULL)",(name,))
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(session,))

        def lot_revision(revision,baseline=None,changed_batch=False):
            con.execute("RESET ROLE")
            lot_review_login("mes.engineer")
            version=val("""INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by)
                            VALUES (%s,%s,'Fictief M2',%s) RETURNING id""",(recipe,revision,engineer))
            parent=None
            parent_kind=None
            for kind,code in (("procedure","P"),("unit_procedure","UP"),("operation","OP")):
                parent=val("""INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position)
                               VALUES (%s,%s,%s,%s,%s,%s,1) RETURNING id""",(version,parent,parent_kind,kind,code,code))
                parent_kind=kind
            steps=[("SOURCE",batch_step)]
            if baseline:
                steps.append(("TARGET",formation_step))
            parameters={}
            for position,(code,step) in enumerate(steps,1):
                element=val("""INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position)
                                VALUES (%s,%s,'operation','phase',%s,%s,%s) RETURNING id""",
                            (version,parent,code,"Gewijzigde batchfase" if changed_batch and code=="SOURCE" else code,position))
                binding=val("""INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level)
                                SELECT %s,%s,id,code,naam,niveau FROM processtap WHERE id=%s RETURNING id""",(version,element,step))
                parameter=val("""INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,
                                  measurement_unit_id,frequency,required,responsible_activity,critical)
                                VALUES (%s,%s,%s,%s,'decimal','kg',%s,'per toepassing',true,'productie',false) RETURNING id""",
                              (version,element,code,code,kg))
                con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,
                                   veld_code,veld_naam,veld_soort)
                               VALUES (%s,%s,%s,%s,'-','-','-')""",(version,parameter,field_ids[code],step))
                parameters[code]=(parameter,binding)
            con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,100,'kg',%s)",(version,kg))
            con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,3,true)",(version,))
            counter=val("SELECT (recipe_create_change_request(%s,0,%s,'Fictief M2','Fictieve lotprocedure')->>'change_no')::int",
                        (version,baseline))
            if baseline:
                parameter,binding=parameters["TARGET"]
                con.execute("""INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value)
                               VALUES (%s,%s,'decimal','target',10,NULL,NULL),(%s,%s,'decimal','operating_tolerance',NULL,5,15),
                                      (%s,%s,'decimal','process_limit',NULL,1,30)""",(version,parameter)*3)
                counter=val("SELECT recipe_save_lot_formation(%s,%s,%s)",(version,counter,binding))
                check("D140 lotgrens zonder grondslag blokkeert vrijgave",
                      val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='lot_parameter_scale_missing'",(version,))==3)
                for category,basis,source,unit,reference,aggregation in (
                    ("target","fixed",None,None,None,None),
                    ("operating_tolerance","batch_count",None,None,None,None),
                    ("process_limit","measured_mass",parameters["SOURCE"][0],kg,100,"sum_participating_batches"),
                ):
                    counter=val("SELECT recipe_save_lot_parameter_scale(%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                                (version,counter,parameter,category,basis,source,unit,reference,aggregation))
                check("D140 geldige contractconfiguratie en vier persoonlijke mutaties",
                      counter==5 and val("SELECT count(*) FROM recipe_lot_contract_blockers(%s)",(version,))==0)
            # D185: elk meetveld zonder grens krijgt een vastgelegde reden; anders blokkeert de vrijgave.
            for phase185,field185 in con.execute("""SELECT b.procedural_element_id,f.id FROM recipe_step_binding b JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief
                    WHERE b.recipe_version_id=%s AND recipe_field_limit_state(%s,b.procedural_element_id,f.id)='missing'""",(version,version)).fetchall():
                counter=val("SELECT (recipe_set_field_limit(%s,%s,%s,%s,'none',NULL,NULL,NULL,'Fictieve testfixture')->>'change_no')::int",(version,counter,phase185,field185))
            baseline_counter=val("SELECT change_no FROM master_recipe_version WHERE id=%s",(baseline,)) if baseline else None
            con.execute("SET LOCAL ROLE mes_app")
            round_id=val("SELECT recipe_submit_review_confirmed(%s,%s,%s,'demo')->>'round_id'",(version,counter,baseline_counter))
            con.execute("RESET ROLE")
            domains=val("SELECT required_reviews FROM recipe_review_round WHERE id=%s",(round_id,))
            if baseline:
                check("D140 daadwerkelijke MOC-ronde bevat de vorming en alle schaalregels",
                      val("""SELECT snapshot->'current'->'recipe_lot_formation'->>'step_binding_id'=%s
                                    AND jsonb_array_length(snapshot->'current'->'recipe_lot_parameter_scale')=3
                             FROM recipe_review_round WHERE id=%s""",(str(binding),round_id)))
            con.execute("SET LOCAL ROLE mes_app")
            reviewers={"engineering":"mes.eng.approver","production":"mes.manager","quality":"mes.quality.approver"}
            for domain in domains:
                lot_review_login(reviewers[domain])
                val("SELECT recipe_decide_review_confirmed(%s,%s,%s,'approve','Fictief M2','demo')",(round_id,counter,domain))
            lot_review_login("mes.eng.approver")
            release=val("SELECT recipe_release_confirmed(%s,%s,%s,NULL,'Fictief M2','demo')->>'release_id'",(version,round_id,counter))
            con.execute("RESET ROLE")
            return version,release

        original,original_release=lot_revision(1)
        equivalent,equivalent_release=lot_revision(2,original)
        con.execute("SAVEPOINT lot_contract_immutable")
        faalt("D140 vrijgegeven schaalcontract is onveranderlijk",
              "DELETE FROM recipe_lot_parameter_scale WHERE recipe_version_id=%s",(equivalent,),sqlstate="55000")
        con.execute("ROLLBACK TO SAVEPOINT lot_contract_immutable")
        con.execute("RELEASE SAVEPOINT lot_contract_immutable")
        check("D140 contractbewerkingen zijn intern",
              not val("SELECT has_function_privilege('mes_app','fabriek.recipe_save_lot_formation(uuid,integer,uuid)','EXECUTE')"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    if group == "db-master-recipe":
        con.close()
        return report_results()

    print("\n#114.2 middelenhiërarchie")
    con.execute("BEGIN")
    try:
        def add_node(code, level, parent=None, name="Fictief"):
            return val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES (%s,%s,%s,%s) RETURNING id",
                       (code,name,level,parent))
        ent=add_node("F4-ENT","enterprise")
        site=add_node("F4-SITE","site",ent)
        other_site=add_node("F4-SITE2","site",ent)
        area=add_node("F4-AREA","area",site)
        cell=add_node("F4-CELL","cell",area)
        unit=add_node("F4-UNIT","unit",cell)
        check("F4-114-A01 volledige hiërarchie en tweede site",
              val("SELECT count(*) FROM equipment_hierarchy")==6 and other_site!=site)
        def hierarchy_denied(label,sql,params=(),state=None):
            con.execute("SAVEPOINT hierarchy_guard")
            try:
                faalt(label,sql,params,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT hierarchy_guard")
                con.execute("RELEASE SAVEPOINT hierarchy_guard")
        insert="INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES (%s,'Fictief',%s,%s)"
        for label,params,state in [
            ("unit onder site",("F4-BAD","unit",site),"23503"),
            ("site zonder ouder",("F4-BAD","site",None),"23514"),
            ("enterprise met ouder",("F4-BAD","enterprise",ent),"23514"),
            ("onbekende ouder",("F4-BAD","site","00000000-0000-0000-0000-000000000001"),"23503"),
            ("onbekend niveau",("F4-BAD","module",cell),"23514"),
            ("dubbele code",("F4-ENT","enterprise",None),"23505"),
            ("lege code",("   ","enterprise",None),"23514"),
        ]:
            hierarchy_denied("F4-114-A02/A03 "+label,insert,params,state)
        hierarchy_denied("F4-114-A02 zelfverwijzing",
            "INSERT INTO equipment_hierarchy(id,code,name,level,parent_id) VALUES (%s,'F4-SELF','Fictief','unit',%s)",
            ("00000000-0000-0000-0000-000000000002",)*2,"23503")
        for label,statement,params in [
            ("id","UPDATE equipment_hierarchy SET id=gen_random_uuid() WHERE id=%s",(unit,)),
            ("code","UPDATE equipment_hierarchy SET code='F4-NEW' WHERE id=%s",(unit,)),
            ("niveau","UPDATE equipment_hierarchy SET level='area' WHERE id=%s",(unit,)),
            ("ouder","UPDATE equipment_hierarchy SET parent_id=%s WHERE id=%s",(other_site,area)),
            ("verwijderen","DELETE FROM equipment_hierarchy WHERE id=%s",(unit,)),
        ]:
            hierarchy_denied("F4-114-A03 "+label,statement,params,"55000")
        con.execute("UPDATE equipment_hierarchy SET name='Nieuwe fictieve naam' WHERE id=%s",(unit,))
        check("F4-114-A03 naamcorrectie behoudt identiteit",
              val("SELECT name FROM equipment_hierarchy WHERE id=%s",(unit,))=="Nieuwe fictieve naam")
        for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE","REFERENCES","TRIGGER"):
            check("F4-114-A07 geen directe app-"+privilege,
                  not val("SELECT has_table_privilege('mes_app','fabriek.equipment_hierarchy',%s)",(privilege,)))
        check("F4-114-A07 geen directe triggerfunctie",
              not val("SELECT has_function_privilege('mes_app','fabriek.equipment_hierarchy_identity_guard()','EXECUTE')"))
        con.execute("SET LOCAL ROLE mes_app")
        hierarchy_denied("F4-114-A07 werkelijk lezen geweigerd","SELECT * FROM fabriek.equipment_hierarchy",state="42501")
        hierarchy_denied("F4-114-A07 werkelijk invoegen geweigerd",
                         "INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('F4-APP','Fictief','enterprise')",state="42501")
        hierarchy_denied("F4-114-A07 werkelijk wijzigen geweigerd",
                         "UPDATE fabriek.equipment_hierarchy SET name='Fictief'",state="42501")
        con.execute("RESET ROLE")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")
    check("F4-114-A10 geen automatische middelenmapping",
          val("SELECT count(*) FROM equipment_hierarchy")==0)

    print("\n#114.3 equipmentcatalogus")
    con.execute("BEGIN")
    try:
        h=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F4-CAT-ENT','Fictief','enterprise') RETURNING id")
        h2=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F4-CAT-ENT2','Fictief','enterprise') RETURNING id")
        k1=val("INSERT INTO equipment_class(code,name) VALUES ('F4-REACTOR','Fictief') RETURNING id")
        k2=val("INSERT INTO equipment_class(code,name) VALUES ('F4-MIXER','Fictief') RETURNING id")
        e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-R101','Fictief',%s) RETURNING id",(h,))
        e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-R102','Fictief',%s) RETURNING id",(h,))
        for e,k in ((e1,k1),(e1,k2),(e2,k1)):
            con.execute("INSERT INTO equipment_class_assignment VALUES (%s,%s)",(e,k))
        check("F4-114-A04 meerdere middelen en meerdere klassen",
              val("SELECT count(*) FROM equipment_class_assignment")==3 and
              val("SELECT count(*) FROM equipment_class_assignment WHERE equipment_id=%s",(e1,))==2 and
              val("SELECT count(*) FROM equipment_class_assignment WHERE equipment_class_id=%s",(k1,))==2)
        def catalog_denied(label,sql,params=(),state=None):
            con.execute("SAVEPOINT catalog_guard")
            try:
                faalt(label,sql,params,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT catalog_guard")
                con.execute("RELEASE SAVEPOINT catalog_guard")
        missing="00000000-0000-0000-0000-000000000001"
        for label,sql,params,state in [
            ("dubbele klasse","INSERT INTO equipment_class(code,name) VALUES ('F4-REACTOR','Fictief')",(),"23505"),
            ("dubbel middel","INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-R101','Fictief',%s)",(h,),"23505"),
            ("lege klassecode","INSERT INTO equipment_class(code,name) VALUES (' ','Fictief')",(),"23514"),
            ("lege middelnaam","INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-BAD',' ',%s)",(h,),"23514"),
            ("locatie ontbreekt","INSERT INTO equipment(code,name) VALUES ('F4-BAD','Fictief')",(),"23502"),
            ("onbekende locatie","INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-BAD','Fictief',%s)",(missing,),"23503"),
            ("dubbele koppeling","INSERT INTO equipment_class_assignment VALUES (%s,%s)",(e1,k1),"23505"),
            ("onbekend middel","INSERT INTO equipment_class_assignment VALUES (%s,%s)",(missing,k1),"23503"),
            ("onbekende klasse","INSERT INTO equipment_class_assignment VALUES (%s,%s)",(e1,missing),"23503"),
            ("klassecode wijzigen","UPDATE equipment_class SET code='F4-NEW' WHERE id=%s",(k1,),"55000"),
            ("klasse-id wijzigen","UPDATE equipment_class SET id=gen_random_uuid() WHERE id=%s",(k1,),"55000"),
            ("middelcode wijzigen","UPDATE equipment SET code='F4-NEW' WHERE id=%s",(e1,),"55000"),
            ("middel-id wijzigen","UPDATE equipment SET id=gen_random_uuid() WHERE id=%s",(e1,),"55000"),
            ("middel verplaatsen","UPDATE equipment SET hierarchy_id=%s WHERE id=%s",(h2,e1),"55000"),
            ("klasse verwijderen","DELETE FROM equipment_class WHERE id=%s",(k1,),"55000"),
            ("middel verwijderen","DELETE FROM equipment WHERE id=%s",(e1,),"55000"),
            ("koppeling wijzigen","UPDATE equipment_class_assignment SET equipment_class_id=%s WHERE equipment_id=%s AND equipment_class_id=%s",(k2,e2,k1),"55000"),
            ("koppeling verwijderen","DELETE FROM equipment_class_assignment WHERE equipment_id=%s AND equipment_class_id=%s",(e1,k1),"55000"),
        ]:
            catalog_denied("F4-114-A04 "+label,sql,params,state)
        con.execute("UPDATE equipment SET name='Fictieve correctie' WHERE id=%s",(e1,))
        con.execute("UPDATE equipment_class SET name='Fictieve klassecorrectie' WHERE id=%s",(k1,))
        check("F4-114-A04 naamcorrecties behouden identiteit en koppelingen",
              val("SELECT name FROM equipment WHERE id=%s",(e1,))=="Fictieve correctie" and
              val("SELECT name FROM equipment_class WHERE id=%s",(k1,))=="Fictieve klassecorrectie" and
              val("SELECT count(*) FROM equipment_class_assignment")==3)
        for table in ("equipment_class","equipment","equipment_class_assignment"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE","REFERENCES","TRIGGER"):
                check("F4-114-A07 geen directe app-"+privilege+" "+table,
                      not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
        for fn in ("equipment_catalog_identity_guard","equipment_location_guard","equipment_class_assignment_guard"):
            check("F4-114-A07 geen directe functie "+fn,
                  not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+fn+"()",)))
        con.execute("SET LOCAL ROLE mes_app")
        for table in ("equipment_class","equipment","equipment_class_assignment"):
            catalog_denied("F4-114-A07 werkelijk lezen geweigerd "+table,"SELECT * FROM fabriek."+table,state="42501")
        catalog_denied("F4-114-A07 werkelijk koppelen geweigerd",
                       "INSERT INTO fabriek.equipment_class_assignment VALUES (%s,%s)",(e1,k1),"42501")
        con.execute("RESET ROLE")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")
    for table in ("equipment_class","equipment","equipment_class_assignment"):
        check("F4-114-A10 geen automatische mapping "+table,val("SELECT count(*) FROM "+table)==0)

    print("\n#114.4 fysieke assets")
    con.execute("BEGIN")
    try:
        h=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F4-ASSET-ENT','Fictief','enterprise') RETURNING id")
        e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-ASSET-E1','Fictief',%s) RETURNING id",(h,))
        e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-ASSET-E2','Fictief',%s) RETURNING id",(h,))
        a1=val("INSERT INTO physical_asset(code,name) VALUES ('F4-ASSET-A1','Fictief') RETURNING id")
        a2=val("INSERT INTO physical_asset(code,name) VALUES ('F4-ASSET-A2','Fictief') RETURNING id")
        insert="INSERT INTO equipment_asset_assignment(equipment_id,physical_asset_id,valid_from,valid_until) VALUES (%s,%s,%s,%s)"
        t1="2026-01-01T00:00:00Z"
        t2="2026-02-01T00:00:00Z"
        t3="2026-03-01T00:00:00Z"
        first=val(insert+" RETURNING id",(e1,a1,t1,None))
        con.execute(insert,(e1,a2,t1,None))
        def asset_denied(label,sql,params=(),state=None):
            con.execute("SAVEPOINT asset_guard")
            try:
                faalt(label,sql,params,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT asset_guard")
                con.execute("RELEASE SAVEPOINT asset_guard")
        asset_denied("F4-114-A06 open overlap",insert,(e2,a1,t2,None),"23P01")
        con.execute("UPDATE equipment_asset_assignment SET valid_until=%s WHERE id=%s",(t2,first))
        second=val(insert+" RETURNING id",(e2,a1,t2,None))
        check("F4-114-A05 historische en aansluitende toewijzing behouden",
              val("SELECT count(*) FROM equipment_asset_assignment WHERE physical_asset_id=%s",(a1,))==2 and
              val("SELECT count(*) FROM equipment_asset_assignment WHERE equipment_id=%s",(e1,))==2)
        for label,sql,params,state in [
            ("historische overlap",insert,(e2,a1,t1,t2),"23P01"),
            ("overlap zelfde middel",insert,(e2,a1,t3,None),"23P01"),
            ("nulduur",insert,(e2,a2,t3,t3),"23514"),
            ("negatieve duur",insert,(e2,a2,t3,t2),"23514"),
            ("oneindige start",insert,(e2,a2,"-infinity",None),"23514"),
            ("oneindig einde",insert,(e2,a2,t3,"infinity"),"23514"),
            ("onbekende asset",insert,(e2,"00000000-0000-0000-0000-000000000001",t3,None),"23503"),
            ("afgesloten periode wijzigen","UPDATE equipment_asset_assignment SET valid_until=%s WHERE id=%s",(t3,first),"55000"),
            ("afgesloten periode heropenen","UPDATE equipment_asset_assignment SET valid_until=NULL WHERE id=%s",(first,),"55000"),
            ("middel overschrijven","UPDATE equipment_asset_assignment SET equipment_id=%s,valid_until=%s WHERE id=%s",(e1,t3,second),"55000"),
            ("asset overschrijven","UPDATE equipment_asset_assignment SET physical_asset_id=%s,valid_until=%s WHERE id=%s",(a2,t3,second),"55000"),
            ("start overschrijven","UPDATE equipment_asset_assignment SET valid_from=%s,valid_until=%s WHERE id=%s",(t1,t3,second),"55000"),
            ("historie verwijderen","DELETE FROM equipment_asset_assignment WHERE id=%s",(first,),"55000"),
            ("assetcode wijzigen","UPDATE physical_asset SET code='F4-NEW' WHERE id=%s",(a1,),"55000"),
            ("asset verwijderen","DELETE FROM physical_asset WHERE id=%s",(a1,),"55000"),
        ]:
            asset_denied("F4-114-A05/A06 "+label,sql,params,state)
        for table in ("physical_asset","equipment_asset_assignment"):
            for privilege in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE","REFERENCES","TRIGGER"):
                check("F4-114-A07 geen directe app-"+privilege+" "+table,
                      not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
        check("F4-114-A07 geen directe assetguard",
              not val("SELECT has_function_privilege('mes_app','fabriek.equipment_asset_assignment_guard()','EXECUTE')"))
        con.execute("SET LOCAL ROLE mes_app")
        asset_denied("F4-114-A07 asset lezen geweigerd","SELECT * FROM fabriek.physical_asset",state="42501")
        asset_denied("F4-114-A07 historie lezen geweigerd","SELECT * FROM fabriek.equipment_asset_assignment",state="42501")
        asset_denied("F4-114-A07 afsluiten geweigerd","UPDATE fabriek.equipment_asset_assignment SET valid_until=%s WHERE id=%s",(t3,second),"42501")
        con.execute("RESET ROLE")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")
    for table in ("physical_asset","equipment_asset_assignment"):
        check("F4-114-A10 geen automatische mapping "+table,val("SELECT count(*) FROM "+table)==0)

    # F4-114-A09: echte onafhankelijke transacties, uitsluitend fictieve testdata.
    # De fixture blijft aan het einde van deze wegwerpdatabase staan; geen
    # productiegegevens, geen uitschakeling van immutabiliteitstriggers.
    print("\n#114.4 gelijktijdige assettoewijzing")
    import time
    from concurrent.futures import ThreadPoolExecutor
    h=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F4-RACE-ENT','Fictief','enterprise') RETURNING id")
    e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-RACE-E1','Fictief',%s) RETURNING id",(h,))
    e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F4-RACE-E2','Fictief',%s) RETURNING id",(h,))
    for outcome in ("commit","rollback"):
        a=val("INSERT INTO physical_asset(code,name) VALUES (%s,'Fictief') RETURNING id",("F4-RACE-"+outcome,))
        sql="INSERT INTO fabriek.equipment_asset_assignment(equipment_id,physical_asset_id,valid_from) VALUES (%s,%s,'2026-01-01T00:00:00Z')"
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            first.execute("SET LOCAL statement_timeout='20s'")
            second.execute("SET LOCAL statement_timeout='20s'")
            first.execute(sql,(e1,a))
            pid=second.info.backend_pid
            def contender():
                try:
                    second.execute(sql,(e2,a))
                    second.commit()
                    return "committed"
                except psycopg.Error as error:
                    second.rollback()
                    return error.sqlstate
            with ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(contender)
                blocked=False
                try:
                    deadline=time.monotonic()+10
                    while time.monotonic()<deadline and not future.done():
                        if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,pid)):
                            blocked=True
                            break
                        time.sleep(0.02)
                    check("F4-114-A09 tweede transactie wacht op eerste ("+outcome+")",blocked)
                finally:
                    if outcome=="commit":
                        first.commit()
                    else:
                        first.rollback()
                result=future.result(timeout=25)
            check("F4-114-A09 correcte uitkomst "+outcome,
                  result==("23P01" if outcome=="commit" else "committed"),str(result))
        check("F4-114-A09 precies een toewijzing "+outcome,
              val("SELECT count(*) FROM equipment_asset_assignment WHERE physical_asset_id=%s",(a,))==1)
        check("F4-114-A09 juiste winnaar "+outcome,
              val("SELECT equipment_id FROM equipment_asset_assignment WHERE physical_asset_id=%s",(a,))==(e1 if outcome=="commit" else e2))

    print("\n#114.5a persoonlijk equipmentklassebeheer")
    check("F4-114-A07 alleen expliciete demo-middelenbeheergrant",
          con.execute("SELECT u.gebruikersnaam FROM authorization_grant a JOIN gebruiker u ON u.id=a.user_id WHERE a.role_code='resource_catalog_manager'").fetchall()==[("mes.maintenance",)])
    check("F4-114-A07 interne actorhelper afgeschermd",
          not val("SELECT has_function_privilege('mes_app','fabriek.resource_catalog_actor()','EXECUTE')"))
    con.execute("BEGIN")
    try:
        for name in ("manager","scoped","maintenance","engineer"):
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('test-f4-catalog'))",("f4.catalog."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f4.catalog."+name,)) for name in ("manager","scoped","maintenance","engineer")}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_catalog_manager')",(actors["manager"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_catalog_manager','LEGACY-AREA')",(actors["scoped"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'maintenance_technician'),(%s,'process_engineer')",(actors["maintenance"],actors["engineer"]))
        def resource_denied(label,sql,params=(),state="42501"):
            con.execute("SAVEPOINT resource_guard")
            try:
                faalt(label,sql,params,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT resource_guard")
                con.execute("RELEASE SAVEPOINT resource_guard")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        resource_denied("F4-114-A07 zonder persoonlijk bewijs","SELECT resource_class_create('F4-DENIED','Fictief')")
        for name in ("scoped","maintenance","engineer","manager"):
            proof=val("SELECT session_proof FROM execution_session_login(%s,'test-f4-catalog',NULL)",("f4.catalog."+name,))
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actors[name]))
            if name!="manager":
                resource_denied("F4-114-A07 geweigerd "+name,"SELECT resource_class_create('F4-DENIED','Fictief')")
        cls=val("SELECT resource_class_create('F4-PERSONAL','Fictieve klasse')")
        check("F4-114-A03 eerste persoonlijke wijziging",val("SELECT resource_class_rename(%s,0,'Nieuwe naam')",(cls,))==1)
        resource_denied("F4-114-A09 verouderde change_no","SELECT resource_class_rename(%s,0,'Verouderd')",(cls,),"40001")
        resource_denied("F4-114-A07 directe tabelmutatie","UPDATE fabriek.equipment_class SET name='Onbevoegd' WHERE id=%s",(cls,))
        # 114.5b: dezelfde persoonlijke autorisatie voor alle drie objecttypen.
        h=val("SELECT resource_hierarchy_create('F4-PERS-ENT','Enterprise','enterprise',NULL)")
        site=val("SELECT resource_hierarchy_create('F4-PERS-SITE','Site','site',%s)",(h,))
        e=val("SELECT resource_equipment_create('F4-PERS-E','Middel',%s)",(site,))
        a=val("SELECT resource_asset_create('F4-PERS-A','Asset')")
        resource_denied("F4-114-A02 ongeldige ouder","SELECT resource_hierarchy_create('F4-PERS-BAD','Fictief','unit',%s)",(h,),"23503")
        resource_denied("F4-114-A03 dubbele assetcode","SELECT resource_asset_create('F4-PERS-A','Dubbel')",state="23505")
        resource_denied("F4-114-A03 onbekende locatie","SELECT resource_equipment_create('F4-PERS-BAD','Fictief',gen_random_uuid())",state="23503")
        for table,prefix,obj in (("equipment_hierarchy","hierarchy",site),("equipment","equipment",e),("physical_asset","asset",a)):
            rename="SELECT resource_"+prefix+"_rename(%s,%s,%s)"
            check("F4-114-A03 persoonlijke naamcorrectie "+table,val(rename,(obj,0,"Correctie"))==1)
            resource_denied("F4-114-A09 verouderde teller "+table,rename,(obj,0,"Verouderd"),"40001")
            resource_denied("F4-114-A07 directe mutatie "+table,"UPDATE fabriek."+table+" SET name='Onbevoegd' WHERE id=%s",(obj,))
        # 114.5c: persoonlijke koppelingen, halfopen historie en audit.
        link=val("SELECT resource_class_assign(%s,%s)",(e,cls))
        resource_denied("F4-114-A03 dubbele klassekoppeling","SELECT resource_class_assign(%s,%s)",(e,cls),"23505")
        resource_denied("F4-114-A03 onbekende klasse","SELECT resource_class_assign(%s,gen_random_uuid())",(e,),"23503")
        ass=val("SELECT resource_asset_assign(%s,%s,'2025-01-01T00:00:00Z')",(e,a))
        resource_denied("F4-114-A04 overlap","SELECT resource_asset_assign(%s,%s,'2025-01-02T00:00:00Z')",(e,a),"23P01")
        resource_denied("F4-114-A04 ongeldig einde","SELECT resource_asset_close(%s,'2024-12-31T00:00:00Z')",(ass,),"23514")
        resource_denied("F4-114-A04 leeg einde","SELECT resource_asset_close(%s,NULL)",(ass,),"22004")
        check("F4-114-A04 persoonlijke afsluiting",val("SELECT resource_asset_close(%s,'2025-01-02T00:00:00Z')",(ass,))==ass)
        resource_denied("F4-114-A04 herhaalde afsluiting","SELECT resource_asset_close(%s,'2025-01-03T00:00:00Z')",(ass,),"40001")
        ass2=val("SELECT resource_asset_assign(%s,%s,'2025-01-02T00:00:00Z')",(e,a))
        resource_denied("F4-114-A07 directe klassekoppeling","INSERT INTO fabriek.equipment_class_assignment(equipment_id,equipment_class_id) VALUES (%s,%s)",(e,cls))
        resource_denied("F4-114-A07 directe verwijdering historie","DELETE FROM fabriek.equipment_asset_assignment WHERE id=%s",(ass,))
        con.execute("RESET ROLE")
        check("F4-114-A08 klassekoppeling auditidentiteit",
              val("""SELECT count(*) FROM config_log WHERE tabel='equipment_class_assignment' AND record_id=%s
                     AND actor_user_id=%s AND actor_origin='personal' AND actie='INSERT'
                     AND (nieuw->>'equipment_id')::uuid=%s AND (nieuw->>'equipment_class_id')::uuid=%s""",
                  (link,actors["manager"],e,cls))==1)
        check("F4-114-A08 assetaudit aanmaak en afsluiting",
              val("""SELECT count(*) FROM config_log WHERE tabel='equipment_asset_assignment' AND record_id=%s
                     AND actor_user_id=%s AND actor_origin='personal'""",(ass,actors["manager"]))==2 and
              val("""SELECT count(*) FROM config_log WHERE tabel='equipment_asset_assignment' AND record_id=%s
                     AND actie='UPDATE' AND oud->>'valid_until' IS NULL AND nieuw->>'valid_until' IS NOT NULL""",(ass,))==1)
        check("F4-114-A04 historie behouden",
              val("SELECT count(*) FROM equipment_asset_assignment WHERE physical_asset_id=%s",(a,))==2)
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("RESET ROLE")
        for table,obj in (("equipment_hierarchy",site),("equipment",e),("physical_asset",a)):
            check("F4-114-A08 persoonlijk auditbewijs "+table,
                  val("""SELECT count(*) FROM config_log WHERE tabel=%s AND record_id=%s
                         AND actor_user_id=%s AND actor_origin='personal'""",(table,obj,actors["manager"]))==2 and
                  val("""SELECT count(*) FROM config_log WHERE tabel=%s AND record_id=%s
                         AND actie='UPDATE' AND nieuw->>'name'='Correctie' AND nieuw->>'change_no'='1'""",(table,obj))==1)
        check("F4-114-A03 locatie en ouder behouden",
              val("SELECT parent_id FROM equipment_hierarchy WHERE id=%s",(site,))==h and
              val("SELECT hierarchy_id FROM equipment WHERE id=%s",(e,))==site)
        con.execute("SET LOCAL ROLE mes_app")
        for name in ("scoped","maintenance","engineer"):
            proof=val("SELECT session_proof FROM execution_session_login(%s,'test-f4-catalog',NULL)",("f4.catalog."+name,))
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actors[name]))
            for label,query,params in (
                ("hierarchy create","SELECT resource_hierarchy_create('NO','Geen','enterprise',NULL)",()),
                ("equipment create","SELECT resource_equipment_create('NO','Geen',%s)",(site,)),
                ("asset create","SELECT resource_asset_create('NO','Geen')",()),
                ("hierarchy rename","SELECT resource_hierarchy_rename(%s,1,'Geen')",(site,)),
                ("equipment rename","SELECT resource_equipment_rename(%s,1,'Geen')",(e,)),
                ("asset rename","SELECT resource_asset_rename(%s,1,'Geen')",(a,)),
                ("class assign","SELECT resource_class_assign(%s,%s)",(e,cls)),
                ("asset assign","SELECT resource_asset_assign(%s,%s,now())",(e,a)),
                ("asset close","SELECT resource_asset_close(%s,now())",(ass2,)),
            ):
                resource_denied("F4-114-A07 "+name+" "+label,query,params)
        proof=val("SELECT session_proof FROM execution_session_login('f4.catalog.manager','test-f4-catalog',NULL)")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actors["manager"]))
        con.execute("RESET ROLE")
        check("F4-114-A08 persoonlijk auditbewijs",
              val("""SELECT count(*) FROM config_log WHERE tabel='equipment_class' AND record_id=%s
                     AND actor_user_id=%s AND actor_origin='personal' AND gewijzigd_door='f4.catalog.manager'""",(cls,actors["manager"]))==2 and
              val("""SELECT count(*) FROM config_log WHERE tabel='equipment_class' AND record_id=%s
                     AND actie='UPDATE' AND oud->>'name'='Fictieve klasse' AND nieuw->>'name'='Nieuwe naam'""",(cls,))==1)
        # 114.5d: expliciete mapping, geen toegang op toevallig gelijke codes.
        con.execute("SET LOCAL ROLE mes_app")
        catalog=val("SELECT resource_catalog_list()")
        check("F4-114-A07 globale leesprojectie",catalog["global"] is True and any(str(x["id"])==str(e) for x in catalog["equipment"]))
        resource_denied("F4-114-A07 catalogusbeheer geen securityprojectie","SELECT resource_scope_list()")
        area=val("SELECT resource_hierarchy_create('LEGACY-AREA','Area','area',%s)",(site,))
        scoped_e=val("SELECT resource_equipment_create('F4-SCOPED','Middel',%s)",(area,))
        scoped_proof=val("SELECT session_proof FROM execution_session_login('f4.catalog.scoped','test-f4-catalog',NULL)")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(scoped_proof,actors["scoped"]))
        resource_denied("F4-114-A07 code is geen mapping","SELECT resource_equipment_rename(%s,0,'Geen')",(scoped_e,))
        resource_denied("F4-114-A07 directe scopemapping","INSERT INTO fabriek.resource_area_scope(area_code,hierarchy_id) VALUES ('LEGACY-AREA',%s)",(area,))
        con.execute("RESET ROLE")
        check("F4-114-A07 alleen expliciete demo-mappinggrant",
              con.execute("SELECT u.gebruikersnaam FROM authorization_grant a JOIN gebruiker u ON u.id=a.user_id WHERE a.role_code='resource_scope_administrator'").fetchall()==[("mes.security.a",)])
        check("F4-114-A07 scopehelper afgeschermd",
              not val("SELECT has_function_privilege('mes_app','fabriek.resource_scope_actor()','EXECUTE')"))
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f4.catalog.mapper','pending',wachtwoord_hash('test-f4-catalog'))")
        mapper=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f4.catalog.mapper'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_scope_administrator')",(mapper,))
        con.execute("SET LOCAL ROLE mes_app")
        resource_denied("F4-114-A07 scoped manager kan geen mapping maken","SELECT resource_area_scope_create('LEGACY-AREA',%s)",(area,))
        con.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actors["manager"]))
        resource_denied("F4-114-A07 global manager kan geen mapping maken","SELECT resource_area_scope_create('LEGACY-AREA',%s)",(area,))
        map_proof=val("SELECT session_proof FROM execution_session_login('f4.catalog.mapper','test-f4-catalog',NULL)")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(map_proof,mapper))
        area_map=val("SELECT resource_area_scope_create('LEGACY-AREA',%s)",(area,))
        mapping=val("SELECT resource_scope_list()")
        check("F4-114-A07 beperkte securityprojectie",set(mapping)=={"areas","equipment","area_scopes","equipment_scopes"} and any(str(x["id"])==str(area_map) for x in mapping["area_scopes"]))
        resource_denied("F4-114-A07 security geen catalogusprojectie","SELECT resource_catalog_list()")
        resource_denied("F4-114-A07 mapper kan geen middel beheren","SELECT resource_equipment_rename(%s,0,'Geen')",(scoped_e,))
        resource_denied("F4-114-A07 mapper geen directe mutatie","DELETE FROM fabriek.resource_area_scope WHERE id=%s",(area_map,))
        resource_denied("F4-114-A07 mapping alleen naar area","SELECT resource_area_scope_create('BAD',%s)",(site,),"23503")
        resource_denied("F4-114-A07 dubbele mapping","SELECT resource_area_scope_create('LEGACY-AREA',%s)",(area,),"23505")
        con.execute("RESET ROLE")
        check("F4-114-A08 persoonlijke mappingaudit",val("SELECT count(*) FROM config_log WHERE tabel='resource_area_scope' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(area_map,mapper))==1)
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(scoped_proof,actors["scoped"]))
        con.execute("RESET ROLE")
        con.execute("SET LOCAL ROLE mes_app")
        check("F4-114-A07 expliciete gebiedsscope",val("SELECT resource_equipment_rename(%s,0,'Toegestaan')",(scoped_e,))==1)
        scoped_catalog=val("SELECT resource_catalog_list()")
        check("F4-114-A07 gebiedsprojectie geen ander middel",scoped_catalog["global"] is False and {str(x["id"]) for x in scoped_catalog["equipment"]}=={str(scoped_e)})
        check("F4-114-A07 gebiedsprojectie geen vreemde assethistorie",scoped_catalog["assets"]==[] and scoped_catalog["asset_assignments"]==[])
        resource_denied("F4-114-A07 directe leestabel","SELECT * FROM fabriek.equipment")
        resource_denied("F4-114-A07 interne leeshelper","SELECT resource_catalog_visible(%s,NULL,%s)",(actors["manager"],e))
        resource_denied("F4-114-A07 buiten gebied","SELECT resource_equipment_rename(%s,1,'Geen')",(e,))
        resource_denied("F4-114-A07 klasse blijft globaal","SELECT resource_class_rename(%s,1,'Geen')",(cls,))
        resource_denied("F4-114-A07 asset blijft globaal","SELECT resource_asset_rename(%s,1,'Geen')",(a,))
        resource_denied("F4-114-A07 assetopening blijft globaal","SELECT resource_asset_assign(%s,%s,now())",(scoped_e,a))
        con.execute("RESET ROLE")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(map_proof,mapper))
        equipment_map=val("SELECT resource_equipment_scope_create('EXPLICIT-E',%s)",(e,))
        con.execute("RESET ROLE")
        check("F4-114-A08 persoonlijke middelscopeaudit",val("SELECT count(*) FROM config_log WHERE tabel='resource_equipment_scope' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(equipment_map,mapper))==1)
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(scoped_proof,actors["scoped"]))
        con.execute("RESET ROLE")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code) VALUES (%s,'resource_catalog_manager','EXPLICIT-E')",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        check("F4-114-A07 expliciete middelscope",val("SELECT resource_equipment_rename(%s,1,'Middelscope')",(e,))==2)
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s AND equipment_code='EXPLICIT-E'",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        resource_denied("F4-114-A07 ingetrokken middelscope","SELECT resource_equipment_rename(%s,2,'Geen')",(e,))
        con.execute("RESET ROLE")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code,valid_from,valid_until) VALUES (%s,'resource_catalog_manager','EXPLICIT-E',now()-interval '2 days',now()-interval '1 day'),(%s,'resource_catalog_manager','EXPLICIT-E',now()+interval '1 day',NULL)",(actors["scoped"],actors["scoped"]))
        con.execute("SET LOCAL ROLE mes_app")
        resource_denied("F4-114-A07 verlopen en toekomstige scopes","SELECT resource_equipment_rename(%s,2,'Geen')",(e,))
        con.execute("RESET ROLE")
        check("F4-114-A07 beide rollen in centraal register",
              val("""SELECT count(*) FROM authorization_role r JOIN authorization_role_permission rp ON rp.role_code=r.code
                     JOIN authorization_permission p ON p.code=rp.permission_code AND p.domain=r.domain
                     WHERE (r.code,r.domain,p.code) IN (('resource_catalog_manager','maintenance','resource.catalog.manage'),
                       ('resource_scope_administrator','security','resource.scope.manage'))""")==2)
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_catalog_manager')",(mapper,))
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(map_proof,mapper))
        resource_denied("F4-114-A07 gemengde rollen geen mapping","SELECT resource_area_scope_create('NO',%s)",(area,))
        resource_denied("F4-114-A07 gemengde rollen geen catalogus","SELECT resource_equipment_rename(%s,2,'Geen')",(e,))
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(mapper,))
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(map_proof,mapper))
        resource_denied("F4-114-A07 ingetrokken mappingrecht","SELECT resource_area_scope_create('NO',%s)",(area,))
        con.execute("SELECT execution_bind_transaction(%s,%s)",(proof,actors["manager"]))
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actors["manager"],))
        con.execute("SET LOCAL ROLE mes_app")
        resource_denied("F4-114-A07 ingetrokken middelenbeheerrecht","SELECT resource_class_rename(%s,1,'Ingetrokken')",(cls,))
        resource_denied("F4-114-A07 ingetrokken koppelingbeheer","SELECT resource_asset_close(%s,now())",(ass2,))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    print("\n#115.1 getypeerde middelenkenmerken")
    from decimal import Decimal
    for table in ("equipment_property_definition","equipment_capability","equipment_capability_revision"):
        check("F4-115-A05 geen automatische mapping "+table,val("SELECT count(*) FROM "+table)==0)
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F4-115-A04 geen directe "+privilege+" "+table,
                  not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    con.execute("BEGIN")
    try:
        # Fictieve grootheden met dezelfde dimensie maar verschillende semantiek.
        dim=val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,0,0,0,1,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F115-ABS','Temperatuur','absolute') RETURNING id",(dim,))
        other_kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F115-DIFF','Verschil','difference') RETURNING id",(dim,))
        unit=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F115-C','degC','Celsius') RETURNING id",(kind,))
        other_unit=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F115-DC','deltaC','Verschil Celsius') RETURNING id",(other_kind,))
        for name in ("manager","scoped","mapper","maintenance"):
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115'))",("f115."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f115."+name,)) for name in ("manager","scoped","mapper","maintenance")}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_catalog_manager'),(%s,'resource_scope_administrator'),(%s,'maintenance_technician')",(actors["manager"],actors["mapper"],actors["maintenance"]))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_catalog_manager','F115-GRANT')",(actors["scoped"],))
        def deny115(label,query,params=(),state="42501"):
            con.execute("SAVEPOINT f115_guard")
            try:
                faalt(label,query,params,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f115_guard")
                con.execute("RELEASE SAVEPOINT f115_guard")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        deny115("F4-115-A04 geen persoonlijk bewijs","SELECT resource_property_create('F115-NO','Geen',%s,%s)",(kind,unit))
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115',NULL)",("f115."+name,)) for name in actors}
        def bind115(name):
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proofs[name],actors[name]))
        bind115("manager")
        ent=val("SELECT resource_hierarchy_create('F115-ENT','Enterprise','enterprise',NULL)")
        site=val("SELECT resource_hierarchy_create('F115-SITE','Site','site',%s)",(ent,))
        area=val("SELECT resource_hierarchy_create('F115-AREA','Area','area',%s)",(site,))
        e=val("SELECT resource_equipment_create('F115-E','Middel',%s)",(area,))
        outside=val("SELECT resource_equipment_create('F115-OUT','Ander',%s)",(site,))
        prop=val("SELECT resource_property_create('F115-TEMP','Temperatuur',%s,%s)",(kind,unit))
        deny115("F4-115-A02 afwijkende grootheidsemantiek","SELECT resource_property_create('F115-BAD','Fout',%s,%s)",(kind,other_unit),"23503")
        deny115("F4-115-A03 dubbele definitiecode","SELECT resource_property_create('F115-TEMP','Dubbel',%s,%s)",(kind,unit),"23505")
        create="SELECT resource_capability_create(%s,%s,%s::numeric,%s)"
        revise="SELECT resource_capability_revise(%s,%s,%s::numeric,%s)"
        for bad in ("NaN","Infinity","-Infinity"):
            deny115("F4-115-A02 niet eindig "+bad,create,(e,prop,bad,"Test"),"23514")
        deny115("F4-115-A02 lege reden",create,(e,prop,"1"," "),"23514")
        con.execute("RESET ROLE")
        check("F4-115-A03 geen lege identiteit na fout",val("SELECT count(*) FROM equipment_capability WHERE equipment_id=%s",(e,))==0)
        con.execute("SET LOCAL ROLE mes_app")
        cap=val(create,(e,prop,"9007199254740993.123456789","Exact"))
        outside_cap=val(create,(outside,prop,"10","Fictief"))
        deny115("F4-115-A03 dubbele capability",create,(e,prop,"1","Dubbel"),"23505")
        bind115("scoped")
        deny115("F4-115-A04 scope zonder mapping",revise,(cap,1,"0","Geen"))
        deny115("F4-115-A04 definitie blijft globaal","SELECT resource_property_create('F115-NO','Geen',%s,%s)",(kind,unit))
        bind115("maintenance")
        deny115("F4-115-A04 maintenance zonder catalogusgrant",revise,(cap,1,"0","Geen"))
        bind115("mapper")
        deny115("F4-115-A04 security geen capabilitymutatie",revise,(cap,1,"0","Geen"))
        con.execute("SELECT resource_area_scope_create('F115-GRANT',%s)",(area,))
        bind115("scoped")
        check("F4-115-A04 gebiedsgebonden revisie",val(revise,(cap,1,"-12.345","Correctie"))==2)
        deny115("F4-115-A04 buiten gebied",revise,(outside_cap,1,"0","Geen"))
        deny115("F4-115-A04 stale revisie",revise,(cap,1,"0","Verouderd"),"40001")
        deny115("F4-115-A04 directe revisiemutatie","UPDATE fabriek.equipment_capability_revision SET value=1 WHERE capability_id=%s",(cap,))
        con.execute("RESET ROLE")
        check("F4-115-A01 vaste eenheid",one("SELECT quantity_kind_id,measurement_unit_id FROM equipment_property_definition WHERE id=%s",(prop,))==(kind,unit))
        check("F4-115-A01 exacte waarden en historie",
              con.execute("SELECT revision,value,created_by FROM equipment_capability_revision WHERE capability_id=%s ORDER BY revision",(cap,)).fetchall()==[(1,Decimal("9007199254740993.123456789"),actors["manager"]),(2,Decimal("-12.345"),actors["scoped"])])
        check("F4-115-A04 persoonlijke revisieaudit",
              val("""SELECT count(*) FROM config_log l JOIN equipment_capability_revision v ON v.id=l.record_id
                     WHERE v.capability_id=%s AND l.tabel='equipment_capability_revision'
                       AND l.actor_user_id=v.created_by AND l.actor_origin='personal'""",(cap,))==2)
        for table,query,params in (
            ("definitie","UPDATE equipment_property_definition SET name='Geen' WHERE id=%s",(prop,)),
            ("capability","DELETE FROM equipment_capability WHERE id=%s",(cap,)),
            ("revisie","DELETE FROM equipment_capability_revision WHERE capability_id=%s",(cap,)),
        ):
            deny115("F4-115-A03 onveranderlijke "+table,query,params,"55000")
        deny115("F4-115-A03 revisiegat","INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES (%s,4,0,%s,'Test')",(cap,actors["manager"]),"40001")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        bind115("scoped")
        deny115("F4-115-A04 ingetrokken scope",revise,(cap,2,"0","Geen"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    # F4-115-A04: echte concurrerende inserts op dezelfde capability.
    # Eigenaarfixture in wegwerpdatabase; persoonlijke stale-controle hierboven.
    print("\n#115.1 gelijktijdige capabilityrevisies")
    dim=val("""INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)
               VALUES (0,0,0,0,0,0,0) ON CONFLICT DO NOTHING RETURNING id""") if not val("""SELECT EXISTS(SELECT 1 FROM quantity_dimension WHERE
               length_exp=0 AND mass_exp=0 AND time_exp=0 AND current_exp=0 AND temperature_exp=0 AND amount_exp=0 AND luminous_exp=0)""") else val("""SELECT id FROM quantity_dimension WHERE length_exp=0 AND mass_exp=0 AND time_exp=0 AND current_exp=0 AND temperature_exp=0 AND amount_exp=0 AND luminous_exp=0""")
    kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F115-RACE-Q','Fictief','ratio') RETURNING id",(dim,))
    unit=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F115-RACE-U','1','Fictief') RETURNING id",(kind,))
    prop=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F115-RACE-P','Fictief',%s,%s) RETURNING id",(kind,unit))
    actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
    ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F115-RACE-ENT','Fictief','enterprise') RETURNING id")
    for outcome in ("commit","rollback"):
        equipment=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F115-RACE-"+outcome,ent))
        cap=val("INSERT INTO equipment_capability(equipment_id,property_definition_id) VALUES (%s,%s) RETURNING id",(equipment,prop))
        insert_sql="INSERT INTO fabriek.equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES (%s,%s,%s,%s,'Fictief')"
        con.execute(insert_sql,(cap,1,0,actor))
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            first.execute("SET LOCAL statement_timeout='20s'")
            second.execute("SET LOCAL statement_timeout='20s'")
            first.execute(insert_sql,(cap,2,11,actor))
            pid=second.info.backend_pid
            def contender115():
                try:
                    second.execute(insert_sql,(cap,2,22,actor))
                    second.commit()
                    return "committed"
                except psycopg.Error as error:
                    second.rollback()
                    return error.sqlstate
            with ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(contender115)
                blocked=False
                try:
                    deadline=time.monotonic()+10
                    while time.monotonic()<deadline and not future.done():
                        if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,pid)):
                            blocked=True
                            break
                        time.sleep(0.02)
                    check("F4-115-A04 tweede revisie wacht "+outcome,blocked)
                finally:
                    if outcome=="commit":
                        first.commit()
                    else:
                        first.rollback()
                result=future.result(timeout=25)
            check("F4-115-A04 gelijktijdige uitkomst "+outcome,result==("40001" if outcome=="commit" else "committed"),str(result))
        check("F4-115-A04 juiste winnaar en historie "+outcome,
              con.execute("SELECT revision,value FROM equipment_capability_revision WHERE capability_id=%s ORDER BY revision",(cap,)).fetchall()==[(1,0),(2,11 if outcome=="commit" else 22)])


    print("\n#115.2 capaciteit en technische geschiktheid")
    check("F4-115-B05 geen automatische capaciteitsaanwijzing",val("SELECT count(*) FROM equipment_capacity")==0)
    for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
        check("F4-115-B03 geen directe "+privilege,
              not val("SELECT has_table_privilege('mes_app','fabriek.equipment_capacity',%s)",(privilege,)))
    check("F4-115-B03 interne vergelijking afgesloten",
          not val("SELECT has_function_privilege('mes_app','fabriek.equipment_suitability(uuid,uuid,uuid,uuid,text,numeric,boolean)','EXECUTE')"))
    con.execute("BEGIN")
    try:
        # Hergebruik de fictieve, reeds gecommitteerde 115.1 eenhedencatalogus.
        alt_unit=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F115-B-ALT','alt','Andere eenheid') RETURNING id",(kind,))
        missing_prop=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F115-B-MISSING','Ontbreekt',%s,%s) RETURNING id",(kind,unit))
        for name in ("manager","scoped","mapper","maintenance"):
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115b'))",("f115b."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f115b."+name,)) for name in ("manager","scoped","mapper","maintenance")}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_catalog_manager'),(%s,'resource_scope_administrator'),(%s,'maintenance_technician')",(actors["manager"],actors["mapper"],actors["maintenance"]))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_catalog_manager','F115-B-GRANT')",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        designate="SELECT resource_capacity_designate(%s,%s)"
        deny115("F4-115-B03 geen persoonlijk bewijs",designate,(cap,2))
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115b',NULL)",("f115b."+name,)) for name in actors}
        bind115("manager")
        site=val("SELECT resource_hierarchy_create('F115-B-SITE','Site','site',%s)",(ent,))
        area=val("SELECT resource_hierarchy_create('F115-B-AREA','Area','area',%s)",(site,))
        e=val("SELECT resource_equipment_create('F115-B-E','Middel',%s)",(area,))
        outside=val("SELECT resource_equipment_create('F115-B-OUT','Ander',%s)",(site,))
        cls=val("SELECT resource_class_create('F115-B-CLASS','Klasse')")
        other_cls=val("SELECT resource_class_create('F115-B-OTHER','Andere klasse')")
        con.execute("SELECT resource_class_assign(%s,%s)",(e,cls))
        create="SELECT resource_capability_create(%s,%s,%s::numeric,%s)"
        revise="SELECT resource_capability_revise(%s,%s,%s::numeric,%s)"
        bcap=val(create,(e,prop,"9007199254740993.123456789","Exact"))
        outcap=val(create,(outside,prop,"0","Nul"))
        deny115("F4-115-B02 nul geen capaciteit",designate,(outcap,1),"23514")
        con.execute("SELECT resource_capability_revise(%s,1,-1,'Negatief')",(outcap,))
        deny115("F4-115-B02 negatief geen capaciteit",designate,(outcap,2),"23514")
        deny115("F4-115-B02 onbekende capability", "SELECT resource_capacity_designate(gen_random_uuid(),1)")
        bind115("scoped")
        deny115("F4-115-B03 scope zonder mapping",designate,(bcap,1))
        bind115("maintenance")
        deny115("F4-115-B03 maintenance geen catalogusgrant",designate,(bcap,1))
        bind115("mapper")
        deny115("F4-115-B03 security geen aanwijzing",designate,(bcap,1))
        con.execute("SELECT resource_area_scope_create('F115-B-GRANT',%s)",(area,))
        bind115("scoped")
        deny115("F4-115-B03 buiten gebied",designate,(outcap,2))
        deny115("F4-115-B03 verouderde revisie",designate,(bcap,0),"40001")
        con.execute("RESET ROLE")
        compare="SELECT equipment_suitability(%s,%s,%s,%s,%s,%s::numeric,%s)"
        def suitability(equipment,klass,property_id,unit_id,operator,limit,capacity=False):
            return val(compare,(equipment,klass,property_id,unit_id,operator,limit,capacity))
        check("F4-115-B04 ontbrekende aanwijzing onbekend",suitability(e,cls,prop,unit,"minimum","1",True)["property"]["reason"]=="missing_capacity_designation")
        con.execute("SET LOCAL ROLE mes_app")
        designation=val(designate,(bcap,1))
        deny115("F4-115-B02 dubbele aanwijzing",designate,(bcap,1),"23505")
        for bad in ("0","-1","NaN","Infinity","-Infinity"):
            deny115("F4-115-B02 ongeldige capaciteitsrevisie "+bad,revise,(bcap,1,bad,"Fout"),"23514")
        deny115("F4-115-B03 directe aanwijzing","INSERT INTO fabriek.equipment_capacity(capability_id) VALUES (%s)",(outcap,))
        check("F4-115-B01 volgende positieve revisie",val(revise,(bcap,1,"9007199254740993.123456790","Nieuw"))==2)
        con.execute("RESET ROLE")
        result=suitability(e,cls,prop,unit,"minimum","9007199254740993.123456790",True)
        check("F4-115-B01 actuele exacte capaciteit en revisie",result["status"]=="suitable" and result["property"]["actual_value"]=="9007199254740993.123456790" and result["property"]["revision_id"]==str(val("SELECT id FROM equipment_capability_revision WHERE capability_id=%s AND revision=2",(bcap,))))
        for op,limit,status in (("minimum","9007199254740993.123456791","unsuitable"),("maximum","9007199254740993.123456790","suitable"),("maximum","9007199254740993.123456789","unsuitable"),("equal","9007199254740993.123456790","suitable"),("equal","9007199254740993.123456789","unsuitable")):
            check("F4-115-B04 exacte grens "+op+" "+status,suitability(e,cls,prop,unit,op,limit)["status"]==status)
        check("F4-115-B04 alleen klasse",val("SELECT equipment_suitability(%s,%s)",(e,cls))["status"]=="suitable")
        check("F4-115-B04 ontbrekende capability",suitability(e,cls,missing_prop,unit,"minimum","1")["status"]=="unknown")
        check("F4-115-B04 andere eenheid zelfde grootheid",suitability(e,cls,prop,alt_unit,"minimum","1")["property"]["reason"]=="unit_mismatch")
        check("F4-115-B04 negatieve klasse prevaleert",suitability(e,other_cls,missing_prop,unit,"minimum","1")["status"]=="unsuitable")
        check("F4-115-B04 onbekend middel",val("SELECT equipment_suitability(gen_random_uuid(),%s)",(cls,))["status"]=="unknown")
        for op,limit,capacity in (("bad","1",False),("minimum","NaN",False),("maximum","1",True),("minimum","0",True)):
            deny115("F4-115-B04 ongeldig criterium "+op+" "+limit,compare,(e,cls,prop,unit,op,limit,capacity),"22023")
        check("F4-115-B03 persoonlijke aanwijzingsaudit",val("SELECT count(*) FROM config_log WHERE tabel='equipment_capacity' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(designation,actors["scoped"]))==1)
        deny115("F4-115-B02 aanwijzing onveranderlijk","DELETE FROM equipment_capacity WHERE id=%s",(designation,),"55000")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        bind115("scoped")
        deny115("F4-115-B03 ingetrokken scope",designate,(bcap,2))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # Beide volgordes van de race, inclusief rollback van de eerste schrijver.
    for designation_first in (True,False):
        for outcome in ("commit","rollback"):
            label=("aanwijzing-eerst" if designation_first else "revisie-eerst")+" "+outcome
            equipment=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F115-B-RACE-"+label,ent))
            race_cap=val("INSERT INTO equipment_capability(equipment_id,property_definition_id) VALUES (%s,%s) RETURNING id",(equipment,prop))
            con.execute(insert_sql,(race_cap,1,10,actor))
            designate_sql="INSERT INTO fabriek.equipment_capacity(capability_id) VALUES (%s)"
            d=(designate_sql,(race_cap,))
            v=(insert_sql,(race_cap,2,-1,actor))
            first_cmd,second_cmd=(d,v) if designation_first else (v,d)
            with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
                first.execute("SET LOCAL statement_timeout='20s'")
                second.execute("SET LOCAL statement_timeout='20s'")
                first.execute(*first_cmd)
                def contender_b():
                    try:
                        second.execute(*second_cmd)
                        second.commit()
                        return "committed"
                    except psycopg.Error as error:
                        second.rollback()
                        return error.sqlstate
                with ThreadPoolExecutor(max_workers=1) as pool:
                    future=pool.submit(contender_b)
                    blocked=False
                    try:
                        deadline=time.monotonic()+10
                        while time.monotonic()<deadline and not future.done():
                            if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,second.info.backend_pid)):
                                blocked=True
                                break
                            time.sleep(0.02)
                        check("F4-115-B02 tweede schrijver wacht "+label,blocked)
                    finally:
                        if outcome=="commit":
                            first.commit()
                        else:
                            first.rollback()
                    result=future.result(timeout=25)
                check("F4-115-B02 race-uitkomst "+label,result==("23514" if outcome=="commit" else "committed"),str(result))
            expected_designation=designation_first==(outcome=="commit")
            check("F4-115-B02 consistente eindtoestand "+label,
                  val("SELECT EXISTS(SELECT 1 FROM equipment_capacity WHERE capability_id=%s)",(race_cap,))==expected_designation and
                  val("SELECT value FROM equipment_capability_revision WHERE capability_id=%s ORDER BY revision DESC LIMIT 1",(race_cap,))==(10 if expected_designation else -1))
    with psycopg.connect(DSN) as isolation:
        isolation.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        try:
            isolation.execute("INSERT INTO fabriek.equipment_capacity(capability_id) VALUES (%s)",(race_cap,))
        except psycopg.Error as error:
            check("F4-115-B02 hogere isolatie aanwijzing geweigerd",error.sqlstate=="25001",str(error))
        else:
            check("F4-115-B02 hogere isolatie aanwijzing geweigerd",False)
        finally:
            isolation.rollback()
        isolation.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        try:
            isolation.execute(insert_sql,(race_cap,3,1,actor))
        except psycopg.Error as error:
            check("F4-115-B02 hogere isolatie revisie geweigerd",error.sqlstate=="25001",str(error))
        else:
            check("F4-115-B02 hogere isolatie revisie geweigerd",False)
        finally:
            isolation.rollback()


    print("\n#115.3 technische middelenstatus")
    check("F4-115-C01 geen impliciete beginstatus",val("SELECT count(*) FROM equipment_status_history")==0)
    for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
        check("F4-115-C03 geen directe "+privilege,
              not val("SELECT has_table_privilege('mes_app','fabriek.equipment_status_history',%s)",(privilege,)))
    check("F4-115-C03 persoonlijke functie beschikbaar",
          val("SELECT has_function_privilege('mes_app','fabriek.resource_status_set(uuid,integer,text,text)','EXECUTE')"))
    legacy_queries=("SELECT md5(coalesce(string_agg(to_jsonb(t)::text,'' ORDER BY id),'')) FROM stilstand t",
                    "SELECT md5(coalesce(string_agg(to_jsonb(t)::text,'' ORDER BY id),'')) FROM recipe_release t",
                    "SELECT md5(coalesce(string_agg(to_jsonb(t)::text,'' ORDER BY id),'')) FROM equipment_capacity t")
    before=[val(q) for q in legacy_queries]
    con.execute("BEGIN")
    try:
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F115-C-SITE','Site','site',%s) RETURNING id",(ent,))
        area=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F115-C-AREA','Area','area',%s) RETURNING id",(site,))
        e=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-C-E','Middel',%s) RETURNING id",(area,))
        outside=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-C-OUT','Ander',%s) RETURNING id",(site,))
        names=("global","area","equipment","catalog","maintenance","security")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115c'))",("f115c."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f115c."+name,)) for name in names}
        for name,role in (("global","resource_status_manager"),("catalog","resource_catalog_manager"),
                          ("maintenance","maintenance_technician"),("security","resource_scope_administrator")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(actors[name],role))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_status_manager','F115-C-GRANT')",(actors["area"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code) VALUES (%s,'resource_status_manager','F115-C-EQ-GRANT')",(actors["equipment"],))
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        status_sql="SELECT resource_status_set(%s,%s,%s,%s)"
        deny115("F4-115-C03 ontbrekend persoonlijk bewijs",status_sql,(e,0,"blocked","Test"))
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115c',NULL)",("f115c."+name,)) for name in names}
        for name in ("catalog","maintenance","security","area","equipment"):
            bind115(name)
            deny115("F4-115-C03 onbevoegd of ongemapt "+name,status_sql,(e,0,"blocked","Test"))
        bind115("security")
        con.execute("SELECT resource_area_scope_create('F115-C-GRANT',%s)",(area,))
        con.execute("SELECT resource_equipment_scope_create('F115-C-EQ-GRANT',%s)",(e,))
        bind115("global")
        deny115("F4-115-C03 onbekend middel","SELECT resource_status_set(gen_random_uuid(),0,'blocked','Test')")
        for status,reason,state in (("unknown","Test","23514"),(None,"Test","23502"),("blocked","   ","23514"),("blocked",None,"23502")):
            deny115("F4-115-C02 ongeldige invoer "+str((status,reason)),status_sql,(e,0,status,reason),state)
        check("F4-115-C01 eerste expliciete vrijgave",val(status_sql,(outside,0,"available","Beoordeeld"))==1)
        bind115("area")
        deny115("F4-115-C03 buiten gebied",status_sql,(outside,1,"blocked","Test"))
        check("F4-115-C01 eerste blokkade",val(status_sql,(e,0,"blocked","Onderhoud"))==1)
        deny115("F4-115-C04 verouderde revisie",status_sql,(e,0,"available","Test"),"40001")
        deny115("F4-115-C02 dubbele status",status_sql,(e,1,"blocked","Test"),"23514")
        bind115("equipment")
        deny115("F4-115-C03 buiten middel",status_sql,(outside,1,"blocked","Test"))
        check("F4-115-C01 persoonlijke vrijgave",val(status_sql,(e,1,"available","Gecontroleerd"))==2)
        deny115("F4-115-C03 directe mutatie","UPDATE fabriek.equipment_status_history SET reason='Geen' WHERE equipment_id=%s",(e,))
        con.execute("RESET ROLE")
        check("F4-115-C01 volledige historie",con.execute("SELECT revision,status,created_by FROM equipment_status_history WHERE equipment_id=%s ORDER BY revision",(e,)).fetchall()==[(1,"blocked",actors["area"]),(2,"available",actors["equipment"])])
        check("F4-115-C03 persoonlijke audit",val("""SELECT count(*) FROM equipment_status_history h JOIN config_log l ON l.record_id=h.id
            WHERE h.equipment_id=%s AND l.tabel='equipment_status_history' AND l.actor_origin='personal' AND l.actor_user_id=h.created_by""",(e,))==2)
        deny115("F4-115-C02 historie niet wijzigbaar","UPDATE equipment_status_history SET reason='Geen' WHERE equipment_id=%s",(e,),"55000")
        deny115("F4-115-C02 historie niet verwijderbaar","DELETE FROM equipment_status_history WHERE equipment_id=%s",(e,),"55000")
        deny115("F4-115-C02 revisiegat","INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,4,'blocked','Test',%s)",(e,actors["global"]),"40001")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actors["equipment"],))
        con.execute("SET LOCAL ROLE mes_app")
        bind115("equipment")
        deny115("F4-115-C03 ingetrokken bevoegdheid",status_sql,(e,2,"blocked","Test"))
        con.execute("RESET ROLE")
        check("F4-115-C05 geen neveneffecten op stilstand, vrijgave en capaciteit",[val(q) for q in legacy_queries]==before)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # Concurrerende eerste registratie en latere overgang; echte rijlock.
    status_insert="INSERT INTO fabriek.equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,%s,%s,%s,%s)"
    for initial in (True,False):
        for outcome in ("commit","rollback"):
            label=("eerste" if initial else "overgang")+" "+outcome
            equipment=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F115-C-RACE-"+label,ent))
            revision=1 if initial else 2
            if not initial:
                con.execute(status_insert,(equipment,1,"blocked","Begin",actor))
            first_status="blocked" if initial else "available"
            second_status="available"
            with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
                first.execute("SET LOCAL statement_timeout='20s'")
                second.execute("SET LOCAL statement_timeout='20s'")
                first.execute(status_insert,(equipment,revision,first_status,"Eerste",actor))
                def contender_c():
                    try:
                        second.execute(status_insert,(equipment,revision,second_status,"Tweede",actor))
                        second.commit()
                        return "committed"
                    except psycopg.Error as error:
                        second.rollback()
                        return error.sqlstate
                with ThreadPoolExecutor(max_workers=1) as pool:
                    future=pool.submit(contender_c)
                    blocked=False
                    try:
                        deadline=time.monotonic()+10
                        while time.monotonic()<deadline and not future.done():
                            if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,second.info.backend_pid)):
                                blocked=True
                                break
                            time.sleep(0.02)
                        check("F4-115-C04 tweede schrijver wacht "+label,blocked)
                    finally:
                        if outcome=="commit":
                            first.commit()
                        else:
                            first.rollback()
                    result=future.result(timeout=25)
                check("F4-115-C04 race-uitkomst "+label,result==("40001" if outcome=="commit" else "committed"),str(result))
            expected=(revision,first_status if outcome=="commit" else second_status,"Eerste" if outcome=="commit" else "Tweede")
            check("F4-115-C04 juiste historie "+label,one("SELECT revision,status,reason FROM equipment_status_history WHERE equipment_id=%s ORDER BY revision DESC LIMIT 1",(equipment,))==expected and val("SELECT count(*) FROM equipment_status_history WHERE equipment_id=%s",(equipment,))==revision)
    # De eigenaarfixture kan geen tijd terugdateren; de guard overschrijft die.
    e=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-C-TIME','Fictief',%s) RETURNING id",(ent,))
    con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by,created_at) VALUES (%s,1,'blocked','Test',%s,'2000-01-01')",(e,actor))
    check("F4-115-C02 serverdatum",val("SELECT created_at > '2000-01-02'::timestamptz AND created_at<=clock_timestamp() FROM equipment_status_history WHERE equipment_id=%s",(e,)))
    with psycopg.connect(DSN) as isolation:
        isolation.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        try:
            isolation.execute(status_insert,(e,2,"available","Test",actor))
        except psycopg.Error as error:
            check("F4-115-C04 hogere isolatie geweigerd",error.sqlstate=="25001",str(error))
        else:
            check("F4-115-C04 hogere isolatie geweigerd",False)
        finally:
            isolation.rollback()


    print("\n#115.4 werkstationkoppelingen")
    check("F4-115-D01 geen automatische koppelingen",val("SELECT count(*) FROM equipment_workstation")==0)
    for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
        check("F4-115-D03 geen directe "+privilege,
              not val("SELECT has_table_privilege('mes_app','fabriek.equipment_workstation',%s)",(privilege,)))
    for signature in ("resource_workstation_open(uuid,uuid,text)","resource_workstation_close(uuid,text)"):
        check("F4-115-D03 persoonlijke functie "+signature,
              val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    con.execute("BEGIN")
    try:
        p1=val("INSERT INTO pc(naam) VALUES ('F115-D-PC1') RETURNING id")
        p2=val("INSERT INTO pc(naam) VALUES ('F115-D-PC2') RETURNING id")
        p3=val("INSERT INTO pc(naam,actief) VALUES ('F115-D-PC3',false) RETURNING id")
        e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-D-E1','Middel',%s) RETURNING id",(ent,))
        e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-D-E2','Middel',%s) RETURNING id",(ent,))
        names=("manager","scoped","maintenance","status")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115d'))",("f115d."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f115d."+name,)) for name in names}
        for name,role in (("manager","resource_catalog_manager"),("maintenance","maintenance_technician"),("status","resource_status_manager")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(actors[name],role))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_catalog_manager','F115-D-AREA')",(actors["scoped"],))
        before=con.execute("SELECT pc_id,processtap_id FROM pc_stap ORDER BY pc_id,processtap_id").fetchall()
        before_binding=val("SELECT mag_invoeren_namens(%s,%s,%s)",(acc_a,op_a,pc1))
        open_sql="SELECT resource_workstation_open(%s,%s,%s)"
        close_sql="SELECT resource_workstation_close(%s,%s)"
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        deny115("F4-115-D03 geen persoonlijk bewijs",open_sql,(p1,e1,"Test"))
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115d',NULL)",("f115d."+name,)) for name in names}
        for name in ("scoped","maintenance","status"):
            bind115(name)
            deny115("F4-115-D03 geen globale catalogusbevoegdheid "+name,open_sql,(p1,e1,"Test"))
        bind115("manager")
        deny115("F4-115-D02 inactieve pc",open_sql,(p3,e1,"Test"),"23514")
        deny115("F4-115-D02 onbekende pc","SELECT resource_workstation_open(gen_random_uuid(),%s,'Test')",(e1,),"23503")
        deny115("F4-115-D02 onbekend middel","SELECT resource_workstation_open(%s,gen_random_uuid(),'Test')",(p1,),"23503")
        deny115("F4-115-D02 lege reden",open_sql,(p1,e1,"  "),"23514")
        a=val(open_sql,(p1,e1,"Eerste"))
        b=val(open_sql,(p1,e2,"Tweede middel"))
        c=val(open_sql,(p2,e1,"Tweede pc"))
        check("F4-115-D01 N:M verschillende koppelingen",len({a,b,c})==3)
        deny115("F4-115-D02 dubbele actieve koppeling",open_sql,(p1,e1,"Dubbel"),"23505")
        deny115("F4-115-D03 directe update","UPDATE equipment_workstation SET open_reason='Geen' WHERE id=%s",(a,))
        deny115("F4-115-D02 lege afsluitreden",close_sql,(a,"  "),"23514")
        for name in ("scoped","maintenance","status"):
            bind115(name)
            deny115("F4-115-D03 onbevoegd afsluiten "+name,close_sql,(a,"Geen"))
        bind115("manager")
        check("F4-115-D01 gecontroleerde afsluiting",val(close_sql,(a,"Afgesloten"))==a)
        d=val(open_sql,(p1,e1,"Opnieuw"))
        check("F4-115-D01 nieuwe identiteit na heropening",d!=a)
        deny115("F4-115-D04 oude koppeling niet opnieuw afsluiten",close_sql,(a,"Verouderd"),"40001")
        con.execute("RESET ROLE")
        check("F4-115-D01 drie actieve en een historische koppeling",one("SELECT count(*),count(*) FILTER (WHERE closed_at IS NULL) FROM equipment_workstation WHERE pc_id IN (%s,%s)",(p1,p2))==(4,3))
        check("F4-115-D03 persoonlijke openings- en afsluitactor",one("SELECT opened_by,closed_by,close_reason FROM equipment_workstation WHERE id=%s",(a,))==(actors["manager"],actors["manager"],"Afgesloten"))
        check("F4-115-D03 vijf persoonlijke auditregels",val("SELECT count(*) FROM config_log WHERE tabel='equipment_workstation' AND record_id IN (%s,%s,%s,%s) AND actor_origin='personal' AND actor_user_id=%s",(a,b,c,d,actors["manager"]))==5)
        deny115("F4-115-D02 historie niet verwijderen","DELETE FROM equipment_workstation WHERE id=%s",(a,),"55000")
        deny115("F4-115-D02 identiteit niet wijzigen","UPDATE equipment_workstation SET equipment_id=%s,closed_at=clock_timestamp(),closed_by=%s,close_reason='Geen' WHERE id=%s",(e2,actors["manager"],d),"55000")
        con.execute("UPDATE pc SET actief=false WHERE id=%s",(p1,))
        con.execute("SET LOCAL ROLE mes_app")
        bind115("manager")
        check("F4-115-D01 afsluiten na deactivering",val(close_sql,(d,"Pc inactief"))==d)
        deny115("F4-115-D02 niet opnieuw koppelen aan inactieve pc",open_sql,(p1,e1,"Geen"),"23514")
        con.execute("RESET ROLE")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s",(actors["manager"],))
        con.execute("SET LOCAL ROLE mes_app")
        bind115("manager")
        deny115("F4-115-D03 ingetrokken grant openen",open_sql,(p2,e2,"Geen"))
        deny115("F4-115-D03 ingetrokken grant sluiten",close_sql,(c,"Geen"))
        con.execute("RESET ROLE")
        check("F4-115-D05 bestaande stapselectie ongewijzigd",con.execute("SELECT pc_id,processtap_id FROM pc_stap ORDER BY pc_id,processtap_id").fetchall()==before)
        check("F4-115-D05 bestaande persoonlijke pc-bevoegdheid ongewijzigd",val("SELECT mag_invoeren_namens(%s,%s,%s)",(acc_a,op_a,pc1))==before_binding)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # Concurrerende eigenaarfixtures; persoonlijke autorisatie afzonderlijk hierboven.
    ws_insert="INSERT INTO fabriek.equipment_workstation(pc_id,equipment_id,opened_by,open_reason) VALUES (%s,%s,%s,%s)"
    for closing in (False,True):
        for outcome in ("commit","rollback"):
            label=("afsluiten" if closing else "openen")+" "+outcome
            station=val("INSERT INTO pc(naam) VALUES (%s) RETURNING id",("F115-D-RACE-"+label,))
            eq=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F115-D-RACE-"+label,ent))
            if closing:
                assignment=val(ws_insert+" RETURNING id",(station,eq,actor,"Begin"))
                query="UPDATE fabriek.equipment_workstation SET closed_by=%s,closed_at=clock_timestamp(),close_reason=%s WHERE id=%s AND closed_at IS NULL RETURNING id"
                args1=(actor,"Eerste",assignment)
                args2=(actor,"Tweede",assignment)
            else:
                query=ws_insert+" RETURNING id"
                args1=(station,eq,actor,"Eerste")
                args2=(station,eq,actor,"Tweede")
            with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
                first.execute("SET LOCAL statement_timeout='20s'")
                second.execute("SET LOCAL statement_timeout='20s'")
                if closing:
                    first.execute("SELECT id FROM fabriek.pc WHERE id=%s FOR UPDATE",(station,))
                first.execute(query,args1)
                def contender_d():
                    try:
                        if closing:
                            second.execute("SELECT id FROM fabriek.pc WHERE id=%s FOR UPDATE",(station,))
                        result=second.execute(query,args2).fetchone()
                        second.commit()
                        return "committed" if result else "stale"
                    except psycopg.Error as error:
                        second.rollback()
                        return error.sqlstate
                with ThreadPoolExecutor(max_workers=1) as pool:
                    future=pool.submit(contender_d)
                    blocked=False
                    try:
                        deadline=time.monotonic()+10
                        while time.monotonic()<deadline and not future.done():
                            if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,second.info.backend_pid)):
                                blocked=True
                                break
                            time.sleep(0.02)
                        check("F4-115-D04 tweede schrijver wacht "+label,blocked)
                    finally:
                        if outcome=="commit":
                            first.commit()
                        else:
                            first.rollback()
                    result=future.result(timeout=25)
                expected=("stale" if closing else "23505") if outcome=="commit" else "committed"
                check("F4-115-D04 race-uitkomst "+label,result==expected,str(result))
            winner="Eerste" if outcome=="commit" else "Tweede"
            check("F4-115-D04 juiste eindhistorie "+label,
                  one("SELECT count(*),max(close_reason) FROM equipment_workstation WHERE pc_id=%s",(station,))==(1,winner) if closing else
                  one("SELECT count(*),max(open_reason) FROM equipment_workstation WHERE pc_id=%s",(station,))==(1,winner))


    print("\n#115.5 middelgebonden stilstand")
    for signature in ("resource_downtime_open(uuid,uuid,uuid,uuid,uuid,text)","resource_downtime_close(uuid,text)"):
        check("F4-115-E03 gecontroleerde persoonlijke functie "+signature,
              val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("F4-115-E01 bestaande registraties behouden NULL-context",
          val("SELECT count(*) FROM stilstand WHERE equipment_id IS NOT NULL")==0)
    con.execute("BEGIN")
    try:
        station=val("INSERT INTO pc(naam) VALUES ('F115-E-PC') RETURNING id")
        other_pc=val("INSERT INTO pc(naam) VALUES ('F115-E-OTHER') RETURNING id")
        step=val("SELECT id FROM processtap WHERE actief AND soort='proces' ORDER BY volgorde LIMIT 1")
        other_step=val("SELECT id FROM processtap WHERE actief AND soort='proces' AND id<>%s ORDER BY volgorde LIMIT 1",(step,))
        cause=val("SELECT id FROM stilstand_oorzaak WHERE actief AND categorie='storing' LIMIT 1")
        con.execute("INSERT INTO pc_stap(pc_id,processtap_id) VALUES (%s,%s),(%s,%s)",(station,step,station,other_step))
        e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-E-E1','Fictief',%s) RETURNING id",(ent,))
        e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-E-E2','Fictief',%s) RETURNING id",(ent,))
        e3=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-E-E3','Fictief',%s) RETURNING id",(ent,))
        for eq in (e1,e2):
            con.execute(ws_insert,(station,eq,actor,"Test"))
        names=("operator","other","maintenance","scoped")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115e'))",("f115e."+name,))
        actors={name:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f115e."+name,)) for name in names}
        operators={name:val("INSERT INTO operator(naam,gebruiker_id) VALUES (%s,%s) RETURNING id",("F115-E-"+name,actors[name])) for name in names}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator'),(%s,'operator'),(%s,'maintenance_technician')",(actors["operator"],actors["other"],actors["maintenance"]))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'operator','F115-E-AREA')",(actors["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115e','F115-E-PC')",("f115e."+name,)) for name in names}
        con.execute("RESET ROLE")
        # Persoonlijke interface; eigenaarfixture voor directe controles.
        open_sql="SELECT resource_downtime_open(%s,%s,%s,%s,%s,%s)"
        close_sql="SELECT resource_downtime_close(%s,%s)"
        a,b,c,legacy=[val("SELECT gen_random_uuid()") for _ in range(4)]
        args=(a,station,step,e1,cause,"Test")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        deny115("F4-115-E03 geen persoonlijk bewijs",open_sql,args)
        for name in ("maintenance","scoped"):
            bind115(name)
            deny115("F4-115-E03 onbevoegd "+name,open_sql,args)
        bind115("operator")
        check("F4-115-E03 sessiebewijs bevat juiste pc",val("SELECT execution_transaction_workstation(%s)",(station,))==station)
        unbound=val("SELECT session_proof FROM execution_session_login('f115e.operator','fictief-f115e',NULL)")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(unbound,actors["operator"]))
        deny115("F4-115-E03 ongebonden bewijs",open_sql,args)
        child=val("SELECT execution_session_workstation(%s,%s)",(unbound,other_pc))
        check("F4-115-E03 nieuw bewijs bij pc-keuze",child!=unbound)
        check("F4-115-E03 geldigheid niet verlengd",val("SELECT a.expires_at=b.expires_at FROM execution_session a,execution_session b WHERE a.proof_hash=public.digest(%s,'sha256') AND b.proof_hash=public.digest(%s,'sha256')",(unbound,child)))
        deny115("F4-115-E03 origineel bewijs blijft ongebonden","SELECT execution_transaction_workstation(%s)",(other_pc,))
        con.execute("SELECT execution_bind_transaction(%s,%s)",(child,actors["operator"]))
        check("F4-115-E03 nieuw bewijs juiste pc",val("SELECT execution_transaction_workstation(%s)",(other_pc,))==other_pc)
        deny115("F4-115-E03 verkeerde pc met nieuw bewijs",open_sql,args)
        bind115("operator")
        deny115("F4-115-E03 verkeerde pc",open_sql,(a,other_pc,step,e1,cause,"Test"))
        deny115("F4-115-E03 geen actieve middelmapping",open_sql,(a,station,step,e3,cause,"Test"))
        deny115("F4-115-E03 onbekende stap geweigerd",open_sql,(a,station,val("SELECT gen_random_uuid()"),e1,cause,"Test"),state="23514")
        # D156: het middel aan de pc bepaalt; een stap zonder pc-koppeling is alleen context.
        con.execute("SAVEPOINT d156")
        free_step=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F156-STEP','Fictief',(SELECT max(volgorde)+1 FROM processtap),'batch') RETURNING id")
        check("D156 stap zonder pc-koppeling: keuzelijst uit de middelen van de pc",
              [x["id"] for x in val("SELECT resource_downtime_choices(%s,%s)",(station,free_step))]==[str(e1),str(e2)])
        d156=val(open_sql,(val("SELECT gen_random_uuid()"),station,free_step,e1,cause,"D156"))
        check("D156 middelstilstand gemeld met stap als context",
              one("SELECT processtap_id,equipment_id FROM stilstand WHERE id=%s",(d156,))==(free_step,e1))
        con.execute("ROLLBACK TO SAVEPOINT d156"); con.execute("RELEASE SAVEPOINT d156")
        con.execute("SET LOCAL ROLE mes_app")
        deny115("F4-115-E03 geen directe middelinsert","INSERT INTO stilstand(id,processtap_id,oorzaak_id,gemeld_door,equipment_id) VALUES (%s,%s,%s,%s,%s)",(a,step,cause,actors["operator"],e1))
        con.execute("RESET ROLE")
        # Gebruik eigen fictieve stapcontext voor legacy naast middelstilstand;
        # bestaande testdata kan al een open stapmelding hebben.
        legacy_step=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F115-E-STEP','Fictief',(SELECT max(volgorde)+1 FROM processtap),'batch') RETURNING id")
        con.execute("INSERT INTO pc_stap(pc_id,processtap_id) VALUES (%s,%s)",(station,legacy_step))
        args=(a,station,legacy_step,e1,cause,"Test")
        before_status=val("SELECT count(*) FROM equipment_status_history")
        con.execute("INSERT INTO stilstand(id,processtap_id,oorzaak_id,gemeld_door) VALUES (%s,%s,%s,%s)",(legacy,legacy_step,cause,actors["operator"]))
        check("F4-115-E01 eerste middel naast legacy",val(open_sql,args)==a)
        check("F4-115-E02 tweede middel zelfde stap",val(open_sql,(b,station,legacy_step,e2,cause,"Ander"))==b)
        check("F4-115-E04 identieke UUID herhaling",val(open_sql,args)==a)
        deny115("F4-115-E04 afwijkende toelichting zelfde UUID",open_sql,(a,station,legacy_step,e1,cause,"Anders"),"23505")
        deny115("F4-115-E04 afwijkend middel zelfde UUID",open_sql,(a,station,legacy_step,e2,cause,"Test"),"23505")
        deny115("F4-115-E04 legacy UUID niet herbruikbaar",open_sql,(legacy,station,legacy_step,e1,cause,"Test"),"23505")
        deny115("F4-115-E02 tweede open registratie zelfde middel andere stap",open_sql,(c,station,other_step,e1,cause,"Test"),"23505")
        bind115("other")
        deny115("F4-115-E04 andere actor zelfde UUID",open_sql,args,"23505")
        bind115("operator")
        check("F4-115-E05 precies een melding per middel",val("SELECT count(*) FROM melding WHERE bron_id IN (%s,%s)",(a,b))==2)
        check("F4-115-E05 herkenbare middelcode",val("SELECT tekst LIKE '%%[middel F115-E-E1]' FROM melding WHERE bron_id=%s",(a,)))
        check("F4-115-E03 persoonlijke openingsaudit",val("SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(a,actors["operator"]))==1)
        deny115("F4-115-E02 middelcontext onveranderlijk","UPDATE stilstand SET equipment_id=%s WHERE id=%s",(e3,a),"55000")
        con.execute("SET LOCAL ROLE mes_app")
        deny115("F4-115-E03 geen directe middelafsluiting","UPDATE stilstand SET eind_op=clock_timestamp(),beeindigd_door=%s WHERE id=%s",(operators["operator"],a))
        con.execute("RESET ROLE")
        con.execute("UPDATE equipment_workstation SET closed_by=%s,closed_at=clock_timestamp(),close_reason='Ontkoppeld' WHERE pc_id=%s AND equipment_id=%s",(actor,station,e1))
        check("F4-115-E03 afsluiten na ontkoppeling",val(close_sql,(a,"Hersteld"))==a)
        check("F4-115-E04 identieke afsluitreplay",val(close_sql,(a,"Hersteld"))==a)
        deny115("F4-115-E04 afwijkende afsluitreplay",close_sql,(a,"Anders"),"40001")
        deny115("F4-115-E01 legacy niet via middelinterface",close_sql,(legacy,"Geen"),"P0002")
        check("F4-115-E05 geen technische statuswijziging",val("SELECT count(*) FROM equipment_status_history")==before_status)
        check("F4-115-E05 contexten apart",one("SELECT count(*) FILTER (WHERE equipment_id IS NULL),count(*) FILTER (WHERE equipment_id IS NOT NULL) FROM stilstand WHERE processtap_id=%s",(legacy_step,))==(1,2))
        check("F4-115-E03 persoonlijke afsluitaudit",val("SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(a,actors["operator"]))==2)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")


    # Gecommitteerde fictieve fixtures voor twee onafhankelijke transacties.
    # Eigenaarfixture met persoonlijk bewijs; app-interface afzonderlijk getest.
    race_actor=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f115e.race','pending',wachtwoord_hash('fictief-race')) RETURNING id")
    race_operator=val("INSERT INTO operator(naam,gebruiker_id) VALUES ('F115-E-RACE',%s) RETURNING id",(race_actor,))
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(race_actor,))
    race_pc=val("INSERT INTO pc(naam) VALUES ('F115-E-RACE-PC') RETURNING id")
    race_step=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F115-E-RACE-STEP','Fictief',(SELECT max(volgorde)+1 FROM processtap),'batch') RETURNING id")
    con.execute("INSERT INTO pc_stap(pc_id,processtap_id) VALUES (%s,%s)",(race_pc,race_step))
    race_cause=val("SELECT id FROM stilstand_oorzaak WHERE actief AND categorie='storing' LIMIT 1")
    race_proof=val("SELECT session_proof FROM execution_session_login('f115e.race','fictief-race','F115-E-RACE-PC')")
    race_actor2=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f115e.race2','pending',wachtwoord_hash('fictief-race2')) RETURNING id")
    race_operator2=val("INSERT INTO operator(naam,gebruiker_id) VALUES ('F115-E-RACE2',%s) RETURNING id",(race_actor2,))
    con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(race_actor2,))
    race_proof2=val("SELECT session_proof FROM execution_session_login('f115e.race2','fictief-race2','F115-E-RACE-PC')")
    race_open="SELECT fabriek.resource_downtime_open(%s,%s,%s,%s,%s,%s)"
    race_close="SELECT fabriek.resource_downtime_close(%s,%s)"

    def bind_e(connection,other=False):
        connection.execute("SET LOCAL statement_timeout='20s'")
        connection.execute("SELECT fabriek.execution_bind_transaction(%s,%s)",
                           (race_proof2,race_actor2) if other else (race_proof,race_actor))

    def race_e(label,query1,args1,query2,args2,outcome,expected,other=False):
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            bind_e(first)
            first.execute(query1,args1)
            def contender_e():
                try:
                    # Same-user replay serializes at binding (0129).
                    # Distinct users must reach the resource operation itself.
                    bind_e(second,other)
                    second.execute(query2,args2)
                    second.commit()
                    return "committed"
                except psycopg.Error as error:
                    second.rollback()
                    return error.sqlstate
            with ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(contender_e)
                blocked=False
                try:
                    deadline=time.monotonic()+10
                    while time.monotonic()<deadline and not future.done():
                        if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,second.info.backend_pid)):
                            blocked=True
                            break
                        time.sleep(0.02)
                    check("F4-115-E04 waargenomen lock "+label,blocked)
                    if other:
                        active_query=val("SELECT query FROM pg_stat_activity WHERE pid=%s",(second.info.backend_pid,))
                        check("F4-115-E04 afzonderlijke actor bereikt middeloperatie "+label,
                              blocked and query2.split("(")[0] in active_query)
                finally:
                    if outcome=="commit":
                        first.commit()
                    else:
                        first.rollback()
                result=future.result(timeout=25)
            check("F4-115-E04 race-uitkomst "+label,result==expected,str(result))

    for mode in ("replay","duplicate","close-same","close-different","close-other","legacy-collision","legacy-reverse"):
        for outcome in ("commit","rollback"):
            label=mode+"-"+outcome
            eq=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F115-E-"+label,ent))
            con.execute(ws_insert,(race_pc,eq,race_actor,"Race"))
            rid=val("SELECT gen_random_uuid()")
            rid2=val("SELECT gen_random_uuid()") if mode=="duplicate" else rid
            args1=(rid,race_pc,race_step,eq,race_cause,"Test")
            args2=(rid2,race_pc,race_step,eq,race_cause,"Test")
            if mode.startswith("close-"):
                with psycopg.connect(DSN) as setup:
                    bind_e(setup)
                    setup.execute(race_open,args1)
                note2="Eerste" if mode=="close-same" else "Tweede"
                race_e(label,race_close,(rid,"Eerste"),race_close,(rid,note2),outcome,
                       "40001" if mode in ("close-different","close-other") and outcome=="commit" else "committed",
                       other=mode=="close-other")
                check("F4-115-E04 juiste afsluitnotitie "+label,
                      val("SELECT eind_notitie FROM stilstand WHERE id=%s",(rid,))==("Eerste" if outcome=="commit" else note2))
                closing_actor=race_actor2 if mode=="close-other" and outcome=="rollback" else race_actor
                check("F4-115-E05 juiste afsluitende operator "+label,
                      val("SELECT beeindigd_door FROM stilstand WHERE id=%s",(rid,))==
                      (race_operator2 if closing_actor==race_actor2 else race_operator))
                check("F4-115-E05 precies twee persoonlijke auditregels "+label,
                      val("SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s AND actor_origin='personal'",(rid,))==2 and
                      val("SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(rid,race_actor))==(2 if closing_actor==race_actor else 1) and
                      val("SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(rid,race_actor2))==(0 if closing_actor==race_actor else 1))
            elif mode in ("legacy-collision","legacy-reverse"):
                # Beide volgordes: de oude insert neemt geen advisory lock; de PK beslist.
                legacy_step=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES (%s,'Fictief',(SELECT max(volgorde)+1 FROM processtap),'batch') RETURNING id",("F115-E-LEG-"+label,))
                legacy_insert="INSERT INTO fabriek.stilstand(id,processtap_id,oorzaak_id,gemeld_door) VALUES (%s,%s,%s,%s)"
                legacy_first=mode=="legacy-collision"
                legacy_args=(rid,legacy_step,race_cause,race_actor if legacy_first else race_actor2)
                first_cmd,second_cmd=((legacy_insert,legacy_args),(race_open,args2)) if legacy_first else ((race_open,args1),(legacy_insert,legacy_args))
                race_e(label,*first_cmd,*second_cmd,outcome,
                       "23505" if outcome=="commit" else "committed",other=True)
                legacy_wins=legacy_first==(outcome=="commit")
                check("F4-115-E04 winnende context en actor "+label,
                      one("SELECT processtap_id,equipment_id,gemeld_door FROM stilstand WHERE id=%s",(rid,))==
                      (legacy_step if legacy_wins else race_step,None if legacy_wins else eq,race_actor if outcome=="commit" else race_actor2))
            else:
                race_e(label,race_open,args1,race_open,args2,outcome,
                       "23505" if mode=="duplicate" and outcome=="commit" else "committed",other=mode=="duplicate")
                winner=rid if outcome=="commit" else rid2
                check("F4-115-E04 juiste winnende ID "+label,
                      one("SELECT count(*),count(*) FILTER (WHERE id=%s) FROM stilstand WHERE equipment_id=%s",(winner,eq))==(1,1))
            check("F4-115-E05 geen dubbele storingmelding "+label,
                  val("SELECT count(*) FROM melding WHERE bron_id IN (%s,%s)",(rid,rid2))==1)


    # F4-115-E06: forceer exact de advisory replay-lock, niet de accountlock.
    # Eigenaarfixture simuleert een reeds gecommitteerde grantintrekking;
    # de publieke intrekkingsinterface serialiseert zelf op het gebruikersrecord.
    eq=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-E-REVOKE','Fictief',%s) RETURNING id",(ent,))
    con.execute(ws_insert,(race_pc,eq,race_actor,"Race"))
    rid=val("SELECT gen_random_uuid()")
    replay_args=(rid,race_pc,race_step,eq,race_cause,"Test")
    with psycopg.connect(DSN) as setup:
        bind_e(setup)
        setup.execute(race_open,replay_args)
    before=one("SELECT (SELECT count(*) FROM stilstand WHERE id=%s),(SELECT count(*) FROM melding WHERE bron_id=%s),(SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s)",(rid,rid,rid))
    with psycopg.connect(DSN) as blocker, psycopg.connect(DSN) as contender:
        blocker.execute("SELECT pg_advisory_xact_lock(hashtextextended('resource-downtime:'||%s::text,0))",(rid,))
        def revoked_replay():
            try:
                bind_e(contender)
                contender.execute("SET LOCAL ROLE mes_app")
                contender.execute(race_open,replay_args)
                contender.commit()
                return "committed"
            except psycopg.Error as error:
                contender.rollback()
                return error.sqlstate
        with ThreadPoolExecutor(max_workers=1) as pool:
            future=pool.submit(revoked_replay)
            blocked=False
            try:
                deadline=time.monotonic()+10
                while time.monotonic()<deadline and not future.done():
                    if val("SELECT %s=ANY(pg_blocking_pids(%s)) AND EXISTS (SELECT 1 FROM pg_locks WHERE pid=%s AND locktype='advisory' AND NOT granted)",(blocker.info.backend_pid,contender.info.backend_pid,contender.info.backend_pid)):
                        blocked=True
                        break
                    time.sleep(0.02)
                check("F4-115-E06 wacht op exacte advisory replay-lock",blocked)
                if blocked:
                    blocker.execute("UPDATE fabriek.authorization_grant SET revoked_at=clock_timestamp() WHERE user_id=%s AND role_code='operator' AND revoked_at IS NULL",(race_actor,))
                    check("F4-115-E06 intrekking raakt precies één grant",blocker.execute("SELECT count(*) FROM fabriek.authorization_grant WHERE user_id=%s AND role_code='operator' AND revoked_at IS NOT NULL",(race_actor,)).fetchone()[0]==1)
            finally:
                blocker.commit()
            result=future.result(timeout=25)
        check("F4-115-E06 replay na intrekking geweigerd",result=="42501",str(result))
    check("F4-115-E06 historie en meldingen ongewijzigd",one("SELECT (SELECT count(*) FROM stilstand WHERE id=%s),(SELECT count(*) FROM melding WHERE bron_id=%s),(SELECT count(*) FROM config_log WHERE tabel='stilstand' AND record_id=%s)",(rid,rid,rid))==before)


    print("\n#115.6 gescheiden middelenleesprojecties")
    con.execute("BEGIN")
    try:
        # Eigen fixtures, uitsluitend fictieve gegevens en rollback.
        root=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F115-F-ENT','Fictief','enterprise') RETURNING id")
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F115-F-SITE','Fictief','site',%s) RETURNING id",(root,))
        area=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F115-F-AREA','Fictief','area',%s) RETURNING id",(site,))
        e1=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-F-A','Fictief A',%s) RETURNING id",(area,))
        e2=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-F-B','Fictief B',%s) RETURNING id",(site,))
        dim=val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (9,0,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F115-F-Q','Fictief','ratio') RETURNING id",(dim,))
        unit=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F115-F-U','uF','Fictief') RETURNING id",(kind,))
        prop=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F115-F-P','Fictief',%s,%s) RETURNING id",(kind,unit))
        names=("catalog","catalog_area","status","status_area","status_equipment","reader","reader_area","reader_equipment","mixed","mapper","operator","maintenance","none")
        actors={}
        for name in names:
            actors[name]=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f115f')) RETURNING id",("f115f."+name,))
        for name,role in (("catalog","resource_catalog_manager"),("status","resource_status_manager"),("mapper","resource_scope_administrator"),("operator","operator"),("maintenance","maintenance_technician")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(actors[name],role))
        for name,role in (("catalog_area","resource_catalog_manager"),("status_area","resource_status_manager")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,%s,'F115-F-GRANT')",(actors[name],role))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code) VALUES (%s,'resource_status_manager','F115-F-EQ')",(actors["status_equipment"],))
        for name in ("reader","mixed"):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'resource_status_reader')",(actors[name],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'resource_status_reader','F115-F-GRANT')",(actors["reader_area"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code) VALUES (%s,'resource_status_reader','F115-F-EQ')",(actors["reader_equipment"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,equipment_code) VALUES (%s,'resource_status_manager','F115-F-EQ')",(actors["mixed"],))
        op=val("INSERT INTO operator(naam,gebruiker_id) VALUES ('F115-F-OP',%s) RETURNING id",(actors["operator"],))
        pc=val("INSERT INTO pc(naam) VALUES ('F115-F-PC') RETURNING id")
        other_pc=val("INSERT INTO pc(naam) VALUES ('F115-F-OTHER') RETURNING id")
        step=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F115-F-STEP','Fictief',(SELECT max(volgorde)+1 FROM processtap),'batch') RETURNING id")
        con.execute("INSERT INTO pc_stap(pc_id,processtap_id) VALUES (%s,%s)",(pc,step))
        cause=val("SELECT id FROM stilstand_oorzaak WHERE actief AND categorie='storing' LIMIT 1")
        con.execute("SET LOCAL ROLE mes_app")
        proofs={name:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f115f',%s)",("f115f."+name,"F115-F-PC" if name=="operator" else None)) for name in names}
        bind115("mapper")
        con.execute("SELECT resource_area_scope_create('F115-F-GRANT',%s)",(area,))
        con.execute("SELECT resource_equipment_scope_create('F115-F-EQ',%s)",(e1,))
        bind115("catalog")
        cap=val("SELECT resource_capability_create(%s,%s,%s::numeric,'Exact')",(e1,prop,"9007199254740993.123456789"))
        con.execute("SELECT resource_capability_create(%s,%s,10,'Ander')",(e2,prop))
        con.execute("SELECT resource_capacity_designate(%s,1)",(cap,))
        assignment=val("SELECT resource_workstation_open(%s,%s,'Test')",(pc,e1))
        closed=val("SELECT resource_workstation_open(%s,%s,'Test')",(pc,e2))
        con.execute("SELECT resource_workstation_close(%s,'Ontkoppeld')",(closed,))
        con.execute("SELECT resource_workstation_open(%s,%s,'Andere pc')",(other_pc,e2))
        bind115("status")
        con.execute("SELECT resource_status_set(%s,0,'blocked','Test')",(e1,))
        con.execute("SELECT resource_status_set(%s,1,'available','Hersteld')",(e1,))
        bind115("operator")
        rid=val("SELECT gen_random_uuid()")
        con.execute("SELECT resource_downtime_open(%s,%s,%s,%s,%s,'Test')",(rid,pc,step,e1,cause))
        choices=val("SELECT resource_downtime_choices(%s,%s)",(pc,step))
        check("F4-115-F04 alleen actieve middelen eigen pc",[(x["id"],x["open_downtime_id"]) for x in choices]==[(str(e1),str(rid))])
        deny115("F4-115-F04 andere pc geweigerd","SELECT resource_downtime_choices(%s,%s)",(other_pc,step))
        deny115("F4-115-F04 onbekende stap geweigerd","SELECT resource_downtime_choices(%s,gen_random_uuid())",(pc,))
        check("F4-115-F05 operator ziet actuele middelstilstand",any(x["id"]==str(rid) for x in val("SELECT resource_downtime_list()")))
        deny115("F4-115-F01 operator geen capabilitycatalogus","SELECT resource_capability_list()")
        deny115("F4-115-F02 operator geen statusbeheerprojectie","SELECT resource_status_list()")
        bind115("maintenance")
        check("F4-115-F05 maintenance ziet actuele middelstilstand",any(x["id"]==str(rid) for x in val("SELECT resource_downtime_list()")))
        deny115("F4-115-F04 onderhoud geen operatorkeuzelijst","SELECT resource_downtime_choices(%s,%s)",(pc,step))
        bind115("catalog_area")
        data=val("SELECT resource_capability_list()")
        check("F4-115-F01 catalogus scope exact",[x["id"] for x in data["equipment"]]==[str(e1)])
        check("F4-115-F01 exacte capaciteit als tekst",len(data["capabilities"])==1 and data["capabilities"][0]["value"]=="9007199254740993.123456789" and data["capabilities"][0]["capacity"] is True)
        deny115("F4-115-F03 begrensd catalogusrecht geen werkstationlijst","SELECT resource_workstation_list()")
        deny115("F4-115-F02 catalogus geen statuslijst","SELECT resource_status_list()")
        bind115("catalog")
        work=val("SELECT resource_workstation_list()")
        check("F4-115-F03 historie en actieve koppeling",any(x["id"]==str(assignment) and x["closed_at"] is None for x in work["assignments"]) and any(x["id"]==str(closed) and x["close_reason"]=="Ontkoppeld" for x in work["assignments"]))
        deny115("F4-115-F05 catalogus geen stilstandleesrecht","SELECT resource_downtime_list()")
        for name in ("status_area","status_equipment"):
            bind115(name)
            statuses=val("SELECT resource_status_list()")
            check("F4-115-F02 uitsluitend toegestane status "+name,len(statuses)==1 and statuses[0]["id"]==str(e1) and statuses[0]["revision"]==2 and statuses[0]["status"]=="available")
            history=val("SELECT resource_status_history(%s)",(e1,))
            check("F4-115-F02 historie en actor "+name,[x["revision"] for x in history]==[2,1] and all(x["created_by"]==str(actors["status"]) for x in history))
            deny115("F4-115-F02 buiten-scope historie "+name,"SELECT resource_status_history(%s)",(e2,))
            deny115("F4-115-F01 status geen catalogus "+name,"SELECT resource_capability_list()")
        bind115("status")
        unknown=next(x for x in val("SELECT resource_status_list()") if x["id"]==str(e2))
        check("F4-115-F02 onbekend niet beschikbaar",unknown["status"]=="unknown" and unknown["revision"]==0 and unknown["reason"] is None)
        for name in ("reader","reader_area","reader_equipment","mixed"):
            bind115(name)
            statuses=val("SELECT resource_status_list()")
            check("F4-116-A01 menusignaal "+name,val("SELECT resource_status_access()") is True)
            visible={x["id"]:x for x in statuses}
            check("F4-116-A01 leesscope "+name,str(e1) in visible and (str(e2) in visible)==(name in ("reader","mixed")))
            if name in ("reader_area","reader_equipment"):
                check("F4-116-A01 uitsluitend begrensde rij "+name,len(statuses)==1)
                deny115("F4-116-A01 buiten-scope historie "+name,"SELECT resource_status_history(%s)",(e2,))
            check("F4-116-A02 mutatiesignaal "+name,all(x["can_manage"]==(name=="mixed" and x["id"]==str(e1)) for x in statuses))
            check("F4-116-A01 historie "+name,[x["revision"] for x in val("SELECT resource_status_history(%s)",(e1,))]==[2,1])
            if name!="mixed":
                deny115("F4-116-A02 reader geen mutatie "+name,"SELECT resource_status_set(%s,2,'blocked','Test')",(e1,))
            deny115("F4-116-A02 geen catalogus "+name,"SELECT resource_capability_list()")
            deny115("F4-116-A02 geen stilstand "+name,"SELECT resource_downtime_list()")
        bind115("mixed")
        deny115("F4-116-A02 mixed geen mutatie buiten scope","SELECT resource_status_set(%s,0,'blocked','Test')",(e2,))
        check("F4-116-A02 mixed mutatie binnen scope",val("SELECT resource_status_set(%s,2,'blocked','Test')",(e1,))==3)
        bind115("none")
        for query in ("resource_capability_list()","resource_status_list()","resource_workstation_list()","resource_downtime_list()"):
            deny115("F4-115-F06 geen rechten "+query,"SELECT "+query)
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        deny115("F4-115-F06 geen persoonlijk bewijs","SELECT resource_status_list()")
        con.execute("RESET ROLE")
        for signature in ("resource_capability_list()","resource_status_list()","resource_status_history(uuid)","resource_workstation_list()","resource_downtime_choices(uuid,uuid)","resource_downtime_list()"):
            check("F4-115-F06 app functiegrant "+signature,val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
        check("F4-115-F06 interne helper afgesloten",not val("SELECT has_function_privilege('mes_app','fabriek.resource_status_visible(uuid,uuid)','EXECUTE')"))
        check("F4-116-A02 interne mutatiescopehelper afgesloten",not val("SELECT has_function_privilege('mes_app','fabriek.resource_status_manage_visible(uuid,uuid)','EXECUTE')"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#116.3 catalogusreferenties: schema- en definitiecontract")
    # Inspect the installed database constraints, independent of application projections.
    for table, constraint, typ in (
        ("recipe_equipment_requirement","recipe_equipment_requirement_class_fk","f"),
        ("recipe_equipment_requirement","recipe_equipment_requirement_capacity_ref_fk","f"),
        ("recipe_equipment_requirement","recipe_equipment_requirement_capacity_ref_check","c"),
        ("recipe_scaling_input","recipe_scaling_input_equipment_ref_fk","f"),
        ("recipe_scaling_input","recipe_scaling_input_equipment_ref_check","c"),
    ):
        check("F4-116-C01 gevalideerde constraint "+constraint,
              val("SELECT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid=%s::regclass AND conname=%s AND contype::text=%s AND convalidated)",("fabriek."+table,constraint,typ)))
    check("F4-116-C02 klasse en code gezamenlijk geborgd",
          val("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname='recipe_equipment_requirement_class_fk' AND conrelid='fabriek.recipe_equipment_requirement'::regclass").startswith("FOREIGN KEY (equipment_class_id, equipment_class_code)"))
    check("F4-116-C02 capaciteit en eenheid gezamenlijk geborgd",
          val("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname='recipe_equipment_requirement_capacity_ref_fk' AND conrelid='fabriek.recipe_equipment_requirement'::regclass").startswith("FOREIGN KEY (capacity_property_definition_id, capacity_unit_id)"))
    check("F4-116-C02 schaalbron, code en eenheid gezamenlijk geborgd",
          val("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname='recipe_scaling_input_equipment_ref_fk' AND conrelid='fabriek.recipe_scaling_input'::regclass").startswith("FOREIGN KEY (equipment_property_definition_id, equipment_property, unit_id)"))
    for signature in (
        "recipe_save_equipment_requirement_linked(uuid,integer,uuid,uuid,text,uuid,text,integer,numeric,uuid)",
        "recipe_save_scaling_input_linked(uuid,integer,uuid,uuid,text,uuid)",
    ):
        check("F4-116-C03 beperkte app-interface "+signature,
              val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("recipe_equipment_requirement","recipe_scaling_input"):
        check("F4-116-C03 geen directe app-mutatie "+table,
              not any(one("SELECT has_table_privilege('mes_app',%s,'INSERT'),has_table_privilege('mes_app',%s,'UPDATE'),has_table_privilege('mes_app',%s,'DELETE')",("fabriek."+table,)*3)))

    print("\nH2 (0294, D187): middelkaart")
    con.execute("BEGIN")
    try:
        h187=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('D187-ENT','Fictief','enterprise') RETURNING id")
        e187=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('D187-E','Fictief middel',%s) RETURNING id",(h187,))
        for n_ in ("maint","reader","none"): con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief'))",("d187."+n_,))
        g187=lambda n_: val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("d187."+n_,))
        for n_,r_ in (("maint","resource_catalog_manager"),("maint","resource_status_manager"),("maint","maintenance_technician"),("reader","resource_status_reader")):
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(g187(n_),r_))
        step187,cause187=val("SELECT id FROM processtap WHERE code='PS1'"),val("SELECT id FROM stilstand_oorzaak LIMIT 1")
        con.execute("SET LOCAL session_replication_role = replica")
        for n_,st_,days_ in ((1,"available",20),(2,"blocked",3)):
            con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_at,created_by) VALUES (%s,%s,%s,'Fictief',now()-%s*interval '1 day',%s)",(e187,n_,st_,days_,g187("maint")))
        for b_,e_ in ((10,9),(2,None)):
            con.execute("INSERT INTO stilstand(processtap_id,oorzaak_id,begin_op,eind_op,gemeld_door,equipment_id) VALUES (%s,%s,now()-%s*interval '1 day',now()-%s*interval '1 day',%s,%s)",(step187,cause187,b_,e_,g187("maint"),e187))
        con.execute("SET LOCAL session_replication_role = origin")
        def card187(who,days=None,until=None):
            con.execute("SET LOCAL ROLE mes_app")
            con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(val("SELECT session_proof FROM execution_session_login(%s,'fictief',NULL)",("d187."+who,)),))
            try: return val("SELECT resource_card_read(%s,now()-%s::int*interval '1 day',now()-%s::int*interval '1 day')",(e187,days,until))
            finally:
                if con.info.transaction_status!=psycopg.pq.TransactionStatus.INERROR: con.execute("RESET ROLE")
        full=card187("maint")
        check("D187 kaart met status, historie en stilstand",full["status"]["status"]=="blocked" and [x_["status"] for x_ in full["status_history"]]==["blocked","available"]
              and [x_["minutes"] for x_ in full["downtime"]]==[None,1440] and full["location"]==["Fictief"],str(full)[:300])
        check("D187 periode: een lopende of rakende stilstand telt mee, oudere historie niet",[len(card187("maint",5)[k_]) for k_ in ("status_history","downtime")]==[1,1]
              and [len(card187("maint",12,5)[k_]) for k_ in ("status_history","downtime")]==[0,1])
        part=card187("reader")
        check("D187 zonder recht geen inzage in dat onderdeel (niet leeg maar afwezig)",part["status"]["status"]=="blocked" and all(part[k_] is None for k_ in ("classes","properties","assets","workstations","downtime")),str(part)[:300])
        for label_,who_,args_ in (("D187 zonder middelenrecht geen kaart","none",()),("D187 omgekeerde periode geweigerd","maint",(1,5))):
            con.execute("SAVEPOINT d187")
            try: card187(who_,*args_); check(label_,False)
            except psycopg.Error as e_: check(label_,e_.sqlstate==("42501" if who_=="none" else "22023"),str(e_))
            con.execute("ROLLBACK TO SAVEPOINT d187"); con.execute("RELEASE SAVEPOINT d187")
    finally:
        con.execute("ROLLBACK"); con.execute("RESET ROLE")

    if group == "db-resources":
        con.close()
        return report_results()

    print("\n#117.2 productieorders en work schedules (intern fundament)")
    f117_tables=("planning_code_counter","production_order","production_order_status_history","work_schedule","work_schedule_status_history")
    for table in f117_tables:
        check("F5-117-N10 geen automatische legacy-koppeling "+table,val("SELECT count(*) FROM "+table)==0)
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F5-117-N08 geen directe "+privilege+" "+table,
                  not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    for signature in ("planning_issue_code(text,timestamptz)","production_order_guard()","work_schedule_guard()"):
        check("F5-117-N08 geen app-uitvoering "+signature,
              not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    con.execute("BEGIN")
    try:
        def f117(label,query,params=(),state=None,bevat=""):
            con.execute("SAVEPOINT f117")
            try:
                faalt(label,query,params,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f117")
                con.execute("RELEASE SAVEPOINT f117")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f117.planner','pending',wachtwoord_hash('fictief-f117'))")
        planner=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f117.planner'")
        prod=val("SELECT id FROM product WHERE actief ORDER BY code LIMIT 1")
        other_prod=val("SELECT id FROM product WHERE actief AND id<>%s ORDER BY code LIMIT 1",(prod,))
        row=one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        dim=row[0] if row else val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F117-MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F117-KG','kg','Kilogram') RETURNING id",(kind,))
        t0="2026-12-15 10:00+01"
        def new_order(qty="12.500",due="2027-01-10 06:00+01"):
            oid=val("""INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by,created_at)
                       VALUES (%s,%s,%s,%s,5,%s,%s) RETURNING id""",(prod,qty,kg,due,planner,t0))
            con.execute("INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by) VALUES (%s,0,NULL,'draft',%s)",(oid,planner))
            return oid
        o1=new_order(); o2=new_order()
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        codes=[val("SELECT code FROM production_order WHERE id=%s",(o,)) for o in (o1,o2)]
        check("F5-117-A02 ordercodes door database uitgegeven en oplopend",codes==["PO-2026-0001","PO-2026-0002"],str(codes))
        check("F5-117-A01 exacte hoeveelheid en eenheid behouden",
              one("SELECT requested_quantity::text,measurement_unit_id FROM production_order WHERE id=%s",(o1,))==("12.500",kg))
        f117("F5-117-A02 eigen ordercode geweigerd","INSERT INTO production_order(code,product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by) VALUES ('PO-2026-9999',%s,1,%s,now(),5,%s)",(prod,kg,planner),"22023")
        f117("F5-117-A02 ordercode onveranderlijk","UPDATE production_order SET code='PO-2026-0099',change_no=change_no+1 WHERE id=%s",(o1,),"55000")
        for bad in ("0","-1","NaN","Infinity"):
            f117("F5-117-N01 ongeldige hoeveelheid "+bad,"INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by) VALUES (%s,%s::numeric,%s,now(),5,%s)",(prod,bad,kg,planner),"23514")
        f117("F5-117-N01 onbekende eenheid","INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by) VALUES (%s,1,gen_random_uuid(),now(),5,%s)",(prod,planner),"23503")
        f117("F5-117-A05 nieuwe order niet direct vrijgegeven","INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by,status) VALUES (%s,1,%s,now(),5,%s,'released')",(prod,kg,planner),"22023")
        con.execute("SAVEPOINT f117h")
        try:
            con.execute("INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by) VALUES (%s,1,%s,now(),5,%s)",(prod,kg,planner))
            faalt("F5-117-A05 order zonder statushistorie geweigerd bij commit","SET CONSTRAINTS production_order_history_required IMMEDIATE",bevat="mist statushistorie",sqlstate="23514")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT f117h"); con.execute("RELEASE SAVEPOINT f117h")
        f117("F5-117-N06 verouderde wijzigingsteller","UPDATE production_order SET priority=1 WHERE id=%s",(o1,),"40001")
        f117("F5-117-A05 ongeldige overgang concept naar afgesloten","UPDATE production_order SET status='closed',change_no=change_no+1 WHERE id=%s",(o1,),"22023")
        con.execute("SAVEPOINT f117h")
        try:
            con.execute("UPDATE production_order SET status='released',change_no=change_no+1 WHERE id=%s",(o2,))
            faalt("F5-117-A05 statuswijziging zonder historie geweigerd","SET CONSTRAINTS production_order_history_required IMMEDIATE",bevat="statushistorie",sqlstate="23514")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT f117h"); con.execute("RELEASE SAVEPOINT f117h")
        con.execute("UPDATE production_order SET due_at='2027-01-12 06:00+01',change_no=change_no+1 WHERE id=%s",(o1,))
        con.execute("UPDATE production_order SET status='released',change_no=change_no+1 WHERE id=%s",(o1,))
        f117("F5-117-A05 historie buiten de keten geweigerd","INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by) VALUES (%s,2,'released','closed',%s)",(o1,planner),"22023")
        con.execute("INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by) VALUES (%s,2,'draft','released',%s)",(o1,planner))
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-117-A05 vrijgave met historie en teller",one("SELECT status,change_no FROM production_order WHERE id=%s",(o1,))==("released",2))
        f117("F5-117-A01 product ligt vast na vrijgave","UPDATE production_order SET product_id=%s,change_no=change_no+1 WHERE id=%s",(other_prod,o1),"55000")
        f117("F5-117-A01 hoeveelheid ligt vast na vrijgave","UPDATE production_order SET requested_quantity=13,change_no=change_no+1 WHERE id=%s",(o1,),"55000")
        con.execute("UPDATE production_order SET priority=2,change_no=change_no+1 WHERE id=%s",(o1,))
        check("F5-117-A05 prioriteit na vrijgave aanpasbaar",val("SELECT priority FROM production_order WHERE id=%s",(o1,))==2)
        f117("F5-117-A05 annuleren zonder reden geweigerd","""WITH u AS (UPDATE production_order SET status='cancelled',change_no=change_no+1 WHERE id=%s RETURNING change_no)
             INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by) SELECT %s,change_no,'released','cancelled',%s FROM u""",(o1,o1,planner),"23514")
        con.execute("UPDATE production_order SET status='cancelled',change_no=change_no+1 WHERE id=%s",(o1,))
        con.execute("INSERT INTO production_order_status_history(production_order_id,change_no,from_status,to_status,changed_by,reason) VALUES (%s,4,'released','cancelled',%s,'Fictieve annulering')",(o1,planner))
        f117("F5-117-A05 geannuleerde order onveranderlijk","UPDATE production_order SET priority=3,change_no=change_no+1 WHERE id=%s",(o1,),"55000")
        f117("F5-117-A05 order niet verwijderbaar","DELETE FROM production_order WHERE id=%s",(o2,),"55000")
        f117("F5-117-A05 historie onveranderlijk","UPDATE production_order_status_history SET reason='x' WHERE production_order_id=%s",(o1,),"55000")
        f117("F5-117-A05 historie niet verwijderbaar","DELETE FROM production_order_status_history WHERE production_order_id=%s",(o1,),"55000")
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-117-A05 volledige historieketen",
              [r[0] for r in con.execute("SELECT coalesce(from_status,'-')||'>'||to_status FROM production_order_status_history WHERE production_order_id=%s ORDER BY change_no",(o1,)).fetchall()]==["->draft","draft>released","released>cancelled"])

        # Work schedules op een fictief gebied.
        ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F117-ENT','Enterprise','enterprise') RETURNING id")
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F117-SITE','Site','site',%s) RETURNING id",(ent,))
        area=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F117-AREA','Hal','area',%s) RETURNING id",(site,))
        def new_ws(frm,until,pred=None,rev=1,h=area,lvl="area"):
            sid=val("""INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,created_by,created_at)
                       VALUES (%s,%s,%s,%s,%s,%s,%s,%s) RETURNING id""",(h,lvl,frm,until,rev,pred,planner,t0))
            con.execute("INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by) VALUES (%s,0,NULL,'draft',%s)",(sid,planner))
            return sid
        def publish(sid):
            n=val("UPDATE work_schedule SET status='published',change_no=change_no+1 WHERE id=%s RETURNING change_no",(sid,))
            con.execute("INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by) VALUES (%s,%s,'draft','published',%s)",(sid,n,planner))
        f117("F5-117-A03 schedule niet op siteniveau","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,created_by) VALUES (%s,'site','2027-01-04','2027-01-11',1,%s)",(site,planner),"23514")
        f117("F5-117-A03 opgegeven niveau moet kloppen","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,created_by) VALUES (%s,'area','2027-01-04','2027-01-11',1,%s)",(site,planner),"23503")
        f117("F5-117-A03 lege periode geweigerd","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,created_by) VALUES (%s,'area','2027-01-04','2027-01-04',1,%s)",(area,planner),"23514")
        w1=new_ws("2027-01-04 00:00+01","2027-01-11 00:00+01")
        check("F5-117-A02 schedulecode uitgegeven",val("SELECT code FROM work_schedule WHERE id=%s",(w1,))=="WS-2026-0001")
        publish(w1)
        w_next=new_ws("2027-01-11 00:00+01","2027-01-18 00:00+01")
        publish(w_next)
        check("F5-117-A03 aansluitende periodes toegestaan",val("SELECT count(*) FROM work_schedule WHERE status='published' AND hierarchy_id=%s",(area,))==2)
        w_over=new_ws("2027-01-10 00:00+01","2027-01-12 00:00+01")
        f117("F5-117-N04 overlappende gepubliceerde schedule geweigerd","UPDATE work_schedule SET status='published',change_no=change_no+1 WHERE id=%s",(w_over,),"23P01")
        f117("F5-117-N05 gepubliceerde schedule bevroren","UPDATE work_schedule SET period_until='2027-01-12 00:00+01',change_no=change_no+1 WHERE id=%s",(w1,),"55000")
        f117("F5-117-A03 revisie volgt gepubliceerde revisie","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,created_by) VALUES (%s,'area','2027-01-04','2027-01-11',2,%s,%s)",(area,w_over,planner),"22023")
        f117("F5-117-A03 revisienummer moet aansluiten","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,created_by) VALUES (%s,'area','2027-01-04','2027-01-11',3,%s,%s)",(area,w1,planner),"22023")
        # Geannuleerd concept blokkeert geen latere opvolger.
        w_cancel=new_ws("2027-01-04 00:00+01","2027-01-11 00:00+01",pred=w1,rev=2)
        n=val("UPDATE work_schedule SET status='cancelled',change_no=change_no+1 WHERE id=%s RETURNING change_no",(w_cancel,))
        con.execute("INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason) VALUES (%s,%s,'draft','cancelled',%s,'Fictief vervallen concept')",(w_cancel,n,planner))
        w2=new_ws("2027-01-04 00:00+01","2027-01-11 00:00+01",pred=w1,rev=2)
        f117("F5-117-A03 tweede open opvolger geweigerd","INSERT INTO work_schedule(hierarchy_id,hierarchy_level,period_from,period_until,revision,supersedes_id,created_by) VALUES (%s,'area','2027-01-04','2027-01-11',2,%s,%s)",(area,w1,planner),"23505")
        con.execute("SAVEPOINT f117h")
        try:
            n=val("UPDATE work_schedule SET status='superseded',change_no=change_no+1 WHERE id=%s RETURNING change_no",(w1,))
            con.execute("INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by) VALUES (%s,%s,'published','superseded',%s)",(w1,n,planner))
            faalt("F5-117-A03 vervangen zonder gepubliceerde opvolger geweigerd","SET CONSTRAINTS work_schedule_history_required IMMEDIATE",bevat="zonder gepubliceerde opvolger",sqlstate="23514")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT f117h"); con.execute("RELEASE SAVEPOINT f117h")
        n=val("UPDATE work_schedule SET status='superseded',change_no=change_no+1 WHERE id=%s RETURNING change_no",(w1,))
        con.execute("INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by) VALUES (%s,%s,'published','superseded',%s)",(w1,n,planner))
        publish(w2)
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-117-A03 revisie vervangt vorige expliciet",
              con.execute("SELECT status FROM work_schedule WHERE id IN (%s,%s) ORDER BY revision",(w1,w2)).fetchall()==[("superseded",),("published",)])
        f117("F5-117-A03 vervangen revisie onveranderlijk","UPDATE work_schedule SET description='x',change_no=change_no+1 WHERE id=%s",(w1,),"55000")
        f117("F5-117-A03 gepubliceerde schedule niet annuleren","UPDATE work_schedule SET status='cancelled',change_no=change_no+1 WHERE id=%s",(w2,),"22023")
        f117("F5-117-A03 schedule niet verwijderbaar","DELETE FROM work_schedule WHERE id=%s",(w_over,),"55000")
        # Codes per jaar (Europe/Amsterdam): 31 dec 23:30 UTC is al 2027.
        con.execute("SAVEPOINT f117h")
        try:
            check("F5-117-A02 jaargrens in fabriekstijdzone",val("SELECT planning_issue_code('PO','2026-12-31 23:30+00')")=="PO-2027-0001")
            con.execute("UPDATE planning_code_counter SET last_no=9999 WHERE prefix='PO' AND year=2027")
            faalt("F5-117-A02 codes op","SELECT planning_issue_code('PO','2027-06-01 12:00+01')",bevat="zijn op",sqlstate="54000")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT f117h"); con.execute("RELEASE SAVEPOINT f117h")
    finally:
        con.execute("ROLLBACK")

    print("\n#117.3 rechten en persoonlijk planningsbeheer (D121)")
    matrix=set(con.execute("""SELECT rp.role_code,rp.permission_code FROM authorization_role_permission rp
        WHERE rp.permission_code IN ('planning.read','planning.order.manage','planning.schedule.manage','dispatch.release','dispatch.revoke')""").fetchall())
    check("F5-117-A06 rolmatrix werkvrijgave volgens D121",matrix=={
        ("production_planner","planning.read"),("shift_supervisor","planning.read"),("manufacturing_manager","planning.read"),
        ("production_planner","planning.order.manage"),("production_planner","planning.schedule.manage"),
        ("shift_supervisor","dispatch.release"),("work_release_delegate","dispatch.release"),
        ("shift_supervisor","dispatch.revoke"),("manufacturing_manager","dispatch.revoke")},str(sorted(matrix)))
    check("F5-117-A06 werkvrijgave los van recept- en kwaliteitsvrijgave",
          val("""SELECT count(*) FROM authorization_role_permission WHERE permission_code IN ('dispatch.release','dispatch.revoke')
                 AND role_code IN (SELECT role_code FROM authorization_role_permission WHERE permission_code IN ('recipe.release','inspection.decide'))""")==0)
    check("F5-117-A06 geen technische of securityrol met planningsrecht",
          val("""SELECT count(*) FROM authorization_role_permission rp JOIN authorization_role r ON r.code=rp.role_code
                 WHERE r.domain IN ('technical','security') AND (rp.permission_code LIKE 'planning.%%' OR rp.permission_code LIKE 'dispatch.%%')""")==0)
    f117_app=("planning_order_create(uuid,numeric,uuid,timestamptz,integer,text,text)","planning_order_update(uuid,integer,numeric,uuid,timestamptz,integer,text,text)",
              "planning_order_release(uuid,integer)","planning_order_close(uuid,integer,text)","planning_order_cancel(uuid,integer,text)",
              "planning_schedule_create(uuid,timestamptz,timestamptz,text)","planning_schedule_update(uuid,integer,timestamptz,timestamptz,text)",
              "planning_schedule_revise(uuid,integer,timestamptz,timestamptz,text)","planning_schedule_publish(uuid,integer)","planning_schedule_cancel(uuid,integer,text)")
    for signature in f117_app:
        check("F5-117-A06 beperkte app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("planning_actor(text,uuid,uuid)","planning_area_code(uuid)","planning_order_lock(uuid,integer)","planning_order_transition(uuid,integer,text,text)","planning_schedule_lock(uuid,integer)"):
        check("F5-117-N08 interne helper afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    con.execute("BEGIN")
    try:
        names=("planner","scoped","supervisor","manager","delegate","sysadmin","areaplanner")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f1173'))",("f1173."+name,))
        act={n:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f1173."+n,)) for n in names}
        prod=val("SELECT id FROM product WHERE actief ORDER BY code LIMIT 1")
        other_prod=val("SELECT id FROM product WHERE actief AND id<>%s ORDER BY code LIMIT 1",(prod,))
        con.execute("""INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'production_planner'),(%s,'shift_supervisor'),
                       (%s,'manufacturing_manager'),(%s,'work_release_delegate'),(%s,'system_administrator')""",
                    (act["planner"],act["supervisor"],act["manager"],act["manager"],act["sysadmin"]))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'production_planner',%s)",(act["scoped"],prod))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'production_planner','F1173-HAL')",(act["areaplanner"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'production_planner')",(act["delegate"],))
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'work_release_delegate')",(act["delegate"],))
        check("F5-117-A06 planner zonder delegatie geeft geen werk vrij",
              not val("SELECT authorization_permits(%s,'dispatch.release',NULL,NULL,NULL)",(act["planner"],)) and
              not val("SELECT authorization_permits(%s,'dispatch.revoke',NULL,NULL,NULL)",(act["planner"],)))
        check("F5-117-A06 planner met afzonderlijke grant geeft vrij, trekt niet in",
              val("SELECT authorization_permits(%s,'dispatch.release',NULL,NULL,NULL)",(act["delegate"],)) and
              not val("SELECT authorization_permits(%s,'dispatch.revoke',NULL,NULL,NULL)",(act["delegate"],)))
        check("F5-117-A06 supervisor geeft vrij en trekt in",
              val("SELECT authorization_permits(%s,'dispatch.release',NULL,NULL,NULL) AND authorization_permits(%s,'dispatch.revoke',NULL,NULL,NULL)",(act["supervisor"],)*2))
        check("F5-117-A06 manager trekt in en geeft alleen met afzonderlijke grant vrij",
              val("SELECT authorization_permits(%s,'dispatch.revoke',NULL,NULL,NULL) AND authorization_permits(%s,'dispatch.release',NULL,NULL,NULL)",(act["manager"],)*2))
        con.execute("SAVEPOINT f1173m")
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s AND role_code='work_release_delegate'",(act["manager"],))
        check("F5-117-A06 manager zonder delegatie geeft niet vrij",not val("SELECT authorization_permits(%s,'dispatch.release',NULL,NULL,NULL)",(act["manager"],)))
        con.execute("ROLLBACK TO SAVEPOINT f1173m"); con.execute("RELEASE SAVEPOINT f1173m")
        check("F5-117-A06 technisch beheer zonder planningsrecht",
              not val("SELECT authorization_permits(%s,'planning.order.manage',NULL,NULL,NULL) OR authorization_permits(%s,'dispatch.release',NULL,NULL,NULL)",(act["sysadmin"],)*2))
        row=one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        dim=row[0] if row else val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F1173-MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F1173-KG','kg','Kilogram') RETURNING id",(kind,))
        ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F1173-ENT','Enterprise','enterprise') RETURNING id")
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1173-SITE','Site','site',%s) RETURNING id",(ent,))
        hal=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1173-A','Hal A','area',%s) RETURNING id",(site,))
        cell=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1173-A1','Cel A1','cell',%s) RETURNING id",(hal,))
        hal_b=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1173-B','Hal B','area',%s) RETURNING id",(site,))
        con.execute("INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES ('F1173-HAL',%s)",(hal,))
        def d1173(label,query,params=(),state="42501",bevat=""):
            con.execute("SAVEPOINT f1173")
            try:
                faalt(label,query,params,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f1173"); con.execute("RELEASE SAVEPOINT f1173")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        create="SELECT planning_order_create(%s,%s,%s,%s,5,%s,%s)"
        d1173("F5-117-N07 zonder persoonlijk bewijs geweigerd",create,(prod,"10",kg,"2027-02-01 06:00+01",None,""))
        proofs={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f1173',NULL)",("f1173."+n,)) for n in names}
        def bind(n): con.execute("SELECT execution_bind_transaction(%s,%s)",(proofs[n],act[n]))
        def als_eigenaar(sql,p=()):
            con.execute("RESET ROLE")
            try:
                return one(sql,p)
            finally:
                con.execute("SET LOCAL ROLE mes_app")
        d1173("F5-117-N08 directe insert als mes_app geweigerd","INSERT INTO production_order(product_id,requested_quantity,measurement_unit_id,due_at,priority,created_by) VALUES (%s,1,%s,now(),5,%s)",(prod,kg,act["planner"]))
        for n in ("supervisor","manager","sysadmin"):
            bind(n); d1173("F5-117-N07 "+n+" maakt geen productieorder",create,(prod,"10",kg,"2027-02-01 06:00+01",None,""))
        bind("planner")
        r=val(create,(prod,"10.250",kg,"2027-02-01 06:00+01","  EXT-0001  ","Fictieve vraag"))
        oid=r["id"]
        check("F5-117-A06 planner maakt order met uitgegeven code",r["change_no"]==0 and r["code"].startswith("PO-"))
        check("F5-117-A01 externe referentie getrimd en hoeveelheid exact",
              als_eigenaar("SELECT external_reference,requested_quantity::text,created_by FROM production_order WHERE id=%s",(oid,))==("EXT-0001","10.250",act["planner"]))
        check("F5-117-A05 persoonlijke audit bij aanmaak",
              als_eigenaar("SELECT count(*) FROM config_log WHERE tabel='production_order' AND record_id=%s AND actor_user_id=%s AND actor_origin='personal'",(oid,act["planner"]))[0]==1)
        bind("scoped")
        d1173("F5-117-N07 productscope: ander product geweigerd",create,(other_prod,"1",kg,"2027-02-01 06:00+01",None,""))
        own=val(create,(prod,"2",kg,"2027-02-02 06:00+01",None,""))["id"]
        check("F5-117-A06 productscope: eigen product toegestaan",own is not None)
        bind("planner")
        other=val(create,(other_prod,"3",kg,"2027-02-03 06:00+01",None,""))["id"]
        bind("scoped")
        d1173("F5-117-N07 productscope: order van ander product niet wijzigen","SELECT planning_order_update(%s,0,4,%s,%s,5,NULL,'')",(other,kg,"2027-02-03 06:00+01"))
        bind("planner")
        d1173("F5-117-N06 verouderde teller bij wijzigen","SELECT planning_order_update(%s,5,11,%s,%s,5,NULL,'')",(oid,kg,"2027-02-01 06:00+01"),"40001")
        d1173("F5-117-N01 nulhoeveelheid bij wijzigen","SELECT planning_order_update(%s,0,0,%s,%s,5,NULL,'')",(oid,kg,"2027-02-01 06:00+01"),"23514")
        check("F5-117-A05 conceptwijziging zonder wachtwoord",val("SELECT planning_order_update(%s,0,11.5,%s,%s,4,NULL,'Aangepast')",(oid,kg,"2027-02-01 06:00+01"))==1)
        check("F5-117-A05 vrijgeven voor planning",val("SELECT planning_order_release(%s,1)",(oid,))==2)
        d1173("F5-117-A01 hoeveelheid vast na vrijgave","SELECT planning_order_update(%s,2,12,%s,%s,4,NULL,'')",(oid,kg,"2027-02-01 06:00+01"),"55000")
        check("F5-117-A05 vervaldatum na vrijgave aanpasbaar",val("SELECT planning_order_update(%s,2,11.5,%s,%s,3,NULL,'Later')",(oid,kg,"2027-02-05 06:00+01"))==3)
        d1173("F5-117-A05 annuleren zonder reden","SELECT planning_order_cancel(%s,3,'  ')",(oid,),"23514")
        d1173("F5-117-A05 concept niet afsluiten","SELECT planning_order_close(%s,0,NULL)",(own,),"22023")
        check("F5-117-A05 annuleren met reden",val("SELECT planning_order_cancel(%s,3,'Fictief vervallen vraag')",(oid,))==4)
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        con.execute("RESET ROLE")
        check("F5-117-A05 historieketen met persoonlijke actor",
              con.execute("SELECT coalesce(from_status,'-'),to_status,changed_by=%s,reason FROM production_order_status_history WHERE production_order_id=%s ORDER BY change_no",(act["planner"],oid)).fetchall()
              ==[("-","draft",True,None),("draft","released",True,None),("released","cancelled",True,"Fictief vervallen vraag")])
        con.execute("UPDATE authorization_grant SET revoked_at=now() WHERE user_id=%s AND role_code='production_planner'",(act["scoped"],))
        con.execute("SET LOCAL ROLE mes_app")
        bind("scoped")
        d1173("F5-117-N07 ingetrokken grant geweigerd","SELECT planning_order_update(%s,0,5,%s,%s,5,NULL,'')",(own,kg,"2027-02-02 06:00+01"))

        # Schedules met gebiedsscope uit de expliciete mapping.
        sc="SELECT planning_schedule_create(%s,%s,%s,%s)"
        bind("areaplanner")
        w1=val(sc,(hal,"2027-03-01 00:00+01","2027-03-08 00:00+01","Week 9"))["id"]
        wc=val(sc,(cell,"2027-03-01 00:00+01","2027-03-08 00:00+01",""))["id"]
        check("F5-117-A06 gebiedsscope geldt ook voor onderliggende cel",wc is not None)
        d1173("F5-117-N07 gebied zonder mapping buiten scope",sc,(hal_b,"2027-03-01 00:00+01","2027-03-08 00:00+01",""))
        d1173("F5-117-N07 gebiedsplanner zonder area-context op siteniveau",sc,(site,"2027-03-01 00:00+01","2027-03-08 00:00+01",""))
        bind("planner")
        d1173("F5-117-A03 schedule op siteniveau geweigerd",sc,(site,"2027-03-01 00:00+01","2027-03-08 00:00+01",""),"23514")
        bind("areaplanner")
        bind("supervisor")
        d1173("F5-117-N07 supervisor beheert geen schedule","SELECT planning_schedule_publish(%s,0)",(w1,))
        bind("areaplanner")
        check("F5-117-A03 publiceren zonder wachtwoord",val("SELECT planning_schedule_publish(%s,0)",(w1,))==1)
        d1173("F5-117-N05 gepubliceerd niet wijzigen","SELECT planning_schedule_update(%s,1,%s,%s,'x')",(w1,"2027-03-01 00:00+01","2027-03-09 00:00+01"),"55000")
        w2=val("SELECT planning_schedule_revise(%s,1,%s,%s,'Week 9 herzien')",(w1,"2027-03-01 00:00+01","2027-03-08 00:00+01"))
        check("F5-117-A03 revisie als nieuw concept",w2["revision"]==2)
        check("F5-117-A03 publiceren vervangt voorganger",val("SELECT planning_schedule_publish(%s,0)",(w2["id"],))==1)
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-117-A03 voorganger vervangen met reden",
              als_eigenaar("SELECT s.status,h.reason FROM work_schedule s JOIN work_schedule_status_history h ON h.work_schedule_id=s.id AND h.to_status='superseded' WHERE s.id=%s",(w1,))
              ==("superseded","Vervangen door "+w2["code"]))
        d1173("F5-117-A03 concept annuleren zonder reden","SELECT planning_schedule_cancel(%s,0,'')",(wc,),"23514")
        check("F5-117-A03 concept annuleren met reden",val("SELECT planning_schedule_cancel(%s,0,'Fictief niet nodig')",(wc,))==1)
        bind("planner")
        d1173("F5-117-N04 overlap via persoonlijk pad geweigerd","SELECT planning_schedule_publish(((planning_schedule_create(%s,%s,%s,''))->>'id')::uuid,0)",(hal,"2027-03-07 00:00+01","2027-03-10 00:00+01"),"23P01")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#118.1 work requests (lot) en job orders (batch) (D121)")
    for table in ("work_request","work_request_status_history","job_order","job_order_status_history"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F5-118-N08 geen directe "+privilege+" "+table,
                  not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    for signature in ("planning_request_create(uuid,uuid,uuid,integer,text)","planning_request_update(uuid,integer,text,text)",
                      "planning_request_cancel(uuid,integer,text)","planning_job_create(uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer)",
                      "planning_job_update(uuid,integer,uuid,numeric,uuid,timestamptz,timestamptz,integer)","planning_job_cancel(uuid,integer,text)"):
        check("F5-118-A06 beperkte app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("planning_request_lock(uuid,integer)","planning_job_lock(uuid,integer)","planning_release_context(uuid)"):
        check("F5-118-N08 interne helper afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    con.execute("BEGIN")
    try:
        names=("planner","areaplanner","supervisor")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f118'))",("f118."+name,))
        act={n:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f118."+n,)) for n in names}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'production_planner'),(%s,'shift_supervisor')",(act["planner"],act["supervisor"]))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'production_planner','F118-HAL')",(act["areaplanner"],))
        prod=val("SELECT id FROM product WHERE actief ORDER BY code LIMIT 1")
        other_prod=val("SELECT id FROM product WHERE actief AND id<>%s ORDER BY code LIMIT 1",(prod,))
        row=one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        dim=row[0] if row else val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F118-MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F118-KG','kg','Kilogram') RETURNING id",(kind,))
        g=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F118-G','g','Gram') RETURNING id",(kind,))
        ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F118-ENT','Enterprise','enterprise') RETURNING id")
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F118-SITE','Site','site',%s) RETURNING id",(ent,))
        hal=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F118-A','Hal A','area',%s) RETURNING id",(site,))
        hal_b=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F118-B','Hal B','area',%s) RETURNING id",(site,))
        con.execute("INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES ('F118-HAL',%s)",(hal,))
        # Eigenaarfixture: vrijgegeven receptrevisies zonder het volledige MOC-/reviewpad (fase 2 heeft
        # dat afzonderlijk bewezen). Triggers uitsluitend tijdens het klaarzetten uit; daarna gelden alle regels.
        con.execute("SET LOCAL session_replication_role = replica")
        def recipe(product,code):
            return val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(product,code,act["planner"]))
        def version(rec,rev,nominal,unit=None):
            v=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,%s,'Fictief',%s,'released') RETURNING id",(rec,rev,act["planner"]))
            con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(v,unit or kg))
            con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,%s,false)",(v,nominal))
            return v
        def release(rec,v,eff,rel):
            return val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),%s,%s,%s,'Fictieve vrijgave') RETURNING id",(rec,v,eff,rel,act["planner"]))
        main=recipe(prod,"F118-MAIN")
        v1=version(main,1,4); v2=version(main,2,4); v3=version(main,3,4)
        r1=release(main,v1,"2026-01-01 00:00+01","2026-01-01 00:00+01")
        r2=release(main,v2,"2027-03-15 00:00+01","2026-11-01 00:00+01")
        r3=release(main,v3,"2027-05-01 00:00+01","2026-11-02 00:00+01")
        alt=recipe(prod,"F118-ALT"); va=version(alt,1,6); ra=release(alt,va,"2026-01-01 00:00+01","2026-01-01 00:00+01")
        wd=recipe(prod,"F118-WD"); vw=version(wd,1,4); rw=release(wd,vw,"2026-01-01 00:00+01","2026-01-01 00:00+01")
        con.execute("INSERT INTO recipe_release_withdrawal(release_id,withdrawn_at,withdrawn_by,reason) VALUES (%s,'2026-06-01 00:00+01',%s,'Fictief ingetrokken')",(rw,act["planner"]))
        oth=recipe(other_prod,"F118-OTHER"); vo=version(oth,1,4); ro=release(oth,vo,"2026-01-01 00:00+01","2026-01-01 00:00+01")
        gr=recipe(prod,"F118-GRAM"); vg=version(gr,1,4,unit=g); rg=release(gr,vg,"2026-01-01 00:00+01","2026-01-01 00:00+01")
        con.execute("INSERT INTO recipe_compatibility_rule(recipe_version_id,other_recipe_version_id,reason) VALUES (%s,%s,'Fictief niet mengen')",(v2,v1))
        con.execute("SET LOCAL session_replication_role = origin")
        def d118(label,query,params=(),state="42501",bevat=""):
            con.execute("SAVEPOINT f118")
            try:
                faalt(label,query,params,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f118"); con.execute("RELEASE SAVEPOINT f118")
        con.execute("SET LOCAL ROLE mes_app")
        proofs={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f118',NULL)",("f118."+n,)) for n in names}
        def bind(n): con.execute("SELECT execution_bind_transaction(%s,%s)",(proofs[n],act[n]))
        def eigen(sql,p=()):
            con.execute("RESET ROLE")
            try:
                return one(sql,p)
            finally:
                con.execute("SET LOCAL ROLE mes_app")
        bind("planner")
        o=val("SELECT planning_order_create(%s,4000,%s,'2027-03-31 06:00+01',5,NULL,'')",(prod,kg))["id"]
        rq="SELECT planning_request_create(%s,%s,%s,%s,%s)"
        d118("F5-118-N02 work request bij conceptorder geweigerd",rq,(o,hal,r1,4,""),"55000")
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        d118("F5-118-N02 lotnorm wijkt af van lotregel",rq,(o,hal,r1,5,""),"23514")
        d118("F5-118-N03 lotnorm van ander product",rq,(o,hal,ro,4,""),"23514")
        d118("F5-118-N02 lotnorm van ingetrokken vrijgave",rq,(o,hal,rw,4,""),"23514")
        bind("areaplanner")
        d118("F5-118-N07 gebied buiten scope",rq,(o,hal_b,r1,4,""))
        wr=val(rq,(o,hal,r1,4,"Lot 1"))
        check("F5-118-A01 work request met uitgegeven code en expliciete lotnorm",wr["code"].startswith("WR-") and eigen("SELECT nominal_batch_count,norm_recipe_release_id FROM work_request WHERE id=%s",(wr["id"],))==(4,r1))
        bind("supervisor")
        jc="SELECT planning_job_create(%s,%s,%s,%s,%s,%s,%s)"
        d118("F5-118-N07 supervisor plant geen batch",jc,(wr["id"],r1,"1000",kg,"2027-03-01 06:00+01","2027-03-01 14:00+01",1))
        bind("planner")
        j1=val(jc,(wr["id"],r1,"1000.000",kg,"2027-03-01 06:00+01","2027-03-01 14:00+01",1))
        check("F5-118-A02 job order per batch met exacte hoeveelheid",j1["code"].startswith("JO-") and
              eigen("SELECT planned_quantity::text,recipe_release_id,status FROM job_order WHERE id=%s",(j1["id"],))==("1000.000",r1,"planned"))
        d118("F5-118-N02 niet-effectieve revisie op gepland begin (vervangen)",jc,(wr["id"],r1,"1000",kg,"2027-03-20 06:00+01","2027-03-20 14:00+01",2),"23514","effectieve")
        d118("F5-118-N02 toekomstige revisie nog niet effectief",jc,(wr["id"],r2,"1000",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514","effectieve")
        d118("F5-118-N02 ingetrokken vrijgave",jc,(wr["id"],rw,"1000",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514","effectieve")
        d118("F5-118-N03 recept van ander product",jc,(wr["id"],ro,"1000",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514","ander product")
        d118("F5-118-N01 andere eenheid dan referentieformule",jc,(wr["id"],r1,"1000000",g,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514","eenheid")
        d118("F5-118-N01 eenheid gram-recept met kg geweigerd",jc,(wr["id"],rg,"1",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514","eenheid")
        d118("F5-118-N01 nulhoeveelheid",jc,(wr["id"],r1,"0",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2),"23514")
        d118("F5-118-N01 eind voor begin",jc,(wr["id"],r1,"1",kg,"2027-03-02 14:00+01","2027-03-02 06:00+01",2),"23514")
        d118("F5-118-N04 incompatibele revisies in één lot",jc,(wr["id"],r2,"1000",kg,"2027-03-20 06:00+01","2027-03-20 14:00+01",2),"23514","incompatibel")
        j2=val(jc,(wr["id"],ra,"1000",kg,"2027-03-02 06:00+01","2027-03-02 14:00+01",2))
        j3=val(jc,(wr["id"],r3,"1000",kg,"2027-05-02 06:00+01","2027-05-02 14:00+01",3))
        check("F5-118-A03 gemengde receptversies van hetzelfde product toegestaan",
              eigen("SELECT count(DISTINCT recipe_release_id) FROM job_order WHERE work_request_id=%s",(wr["id"],))[0]==3)
        d118("F5-118-N05 dubbele volgorde in hetzelfde lot",jc,(wr["id"],r1,"1",kg,"2027-03-03 06:00+01","2027-03-03 14:00+01",1),"23505")
        d118("F5-118-N06 verouderde teller",
             "SELECT planning_job_update(%s,3,%s,1,%s,%s,%s,1)",(j1["id"],r1,kg,"2027-03-01 06:00+01","2027-03-01 14:00+01"),"40001")
        d118("F5-118-N04 incompatibiliteit ook bij wijzigen",
             "SELECT planning_job_update(%s,0,%s,1000,%s,%s,%s,3)",(j3["id"],r2,kg,"2027-03-20 06:00+01","2027-03-20 14:00+01"),"23514","incompatibel")
        check("F5-118-A02 geplande batch wijzigen zonder wachtwoord",
              val("SELECT planning_job_update(%s,0,%s,950.5,%s,%s,%s,1)",(j1["id"],r1,kg,"2027-03-01 07:00+01","2027-03-01 15:00+01"))==1)
        check("F5-118-A03 variabel aantal batches met afwijkingsreden",
              val("SELECT planning_request_update(%s,0,'Drie batches door fictieve vraag','Lot 1')",(wr["id"],))==1)
        d118("F5-118-N09 work request met open batches niet annuleren","SELECT planning_request_cancel(%s,1,'Fictief')",(wr["id"],),"55000")
        d118("F5-118-N09 order met open batches niet annuleren","SELECT planning_order_cancel(%s,1,'Fictief')",(o,),"55000")
        d118("F5-118-A05 annuleren batch zonder reden","SELECT planning_job_cancel(%s,0,'')",(j3["id"],),"23514")
        check("F5-118-A05 geplande batch annuleren met reden",val("SELECT planning_job_cancel(%s,0,'Fictief niet nodig')",(j3["id"],))==1)
        j4=val(jc,(wr["id"],r3,"1000",kg,"2027-05-03 06:00+01","2027-05-03 14:00+01",3))
        check("F5-118-N05 volgorde van geannuleerde batch herbruikbaar",j4["id"] is not None)
        d118("F5-118-N08 directe insert als mes_app","INSERT INTO job_order(work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by) VALUES (%s,%s,1,%s,now(),now()+interval '1 hour',9,%s)",(wr["id"],r1,kg,act["planner"]))
        # Vrijgegeven werk (statusovergang zoals #119 die gaat zetten) is materieel bevroren.
        con.execute("RESET ROLE")
        fixture_batch=val("INSERT INTO batch(batchnummer,bron,status,geplande_dag,product_id,gepland_door) VALUES ('B-2099-0118','planner','gepland','2027-03-02',%s,%s) RETURNING id",(prod,act["supervisor"]))
        n=val("UPDATE job_order SET status='dispatched',batch_id=%s,change_no=change_no+1 WHERE id=%s RETURNING change_no",(fixture_batch,j2["id"]))
        con.execute("INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by) VALUES (%s,%s,'planned','dispatched',%s)",(j2["id"],n,act["supervisor"]))
        d118("F5-118-N10 terug naar gepland zonder reden","""WITH u AS (UPDATE job_order SET status='planned',change_no=change_no+1 WHERE id=%s RETURNING change_no)
             INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by) SELECT %s,change_no,'dispatched','planned',%s FROM u""",(j2["id"],j2["id"],act["supervisor"]),"23514")
        d118("F5-118-N10 geannuleerd vanuit vrijgegeven niet direct","UPDATE job_order SET status='cancelled',change_no=change_no+1 WHERE id=%s",(j2["id"],),"22023")
        fixture_lot=val("INSERT INTO lot(lotnummer) VALUES ('L-2099-0118') RETURNING id")
        d118("F5-118-N09 lotvorming alleen in de lotstap (D130)","UPDATE work_request SET status='lot_formed',lot_id=%s,change_no=change_no+1 WHERE id=%s",(fixture_lot,wr["id"]),"55000")
        con.execute("SET LOCAL ROLE mes_app")
        bind("planner")
        d118("F5-118-N10 vrijgegeven batch niet materieel wijzigen",
             "SELECT planning_job_update(%s,1,%s,999,%s,%s,%s,2)",(j2["id"],ra,kg,"2027-03-02 06:00+01","2027-03-02 14:00+01"),"55000")
        d118("F5-118-N10 vrijgegeven batch niet via planning annuleren","SELECT planning_job_cancel(%s,1,'Fictief')",(j2["id"],),"55000","intrekken")
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-118-A05 historieketen batch met persoonlijke actor",
              con.execute("SELECT 1") is not None and eigen("""SELECT string_agg(coalesce(from_status,'-')||'>'||to_status||':'||(changed_by=%s)::text,',' ORDER BY change_no)
                     FROM job_order_status_history WHERE job_order_id=%s""",(act["planner"],j3["id"]))[0]=="->planned:true,planned>cancelled:true")
        check("F5-118-A05 persoonlijke audit job orders",
              eigen("SELECT count(*) FROM config_log WHERE tabel='job_order' AND actor_origin='personal' AND actor_user_id=%s",(act["planner"],))[0]>=5)
        con.execute("RESET ROLE")
        con.execute("SAVEPOINT f118x")
        try:
            con.execute("UPDATE job_order SET sequence=8,change_no=change_no+1 WHERE id=%s",(j4["id"],))
            con.execute("UPDATE job_order SET status='cancelled',change_no=change_no+1 WHERE id=%s",(j4["id"],))
            faalt("F5-118-A05 statuswijziging zonder historie bij commit geweigerd","SET CONSTRAINTS job_order_history_required IMMEDIATE",bevat="statushistorie",sqlstate="23514")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT f118x"); con.execute("RELEASE SAVEPOINT f118x")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#119 werkvrijgave, batchnummer, intrekking, annulering, collectief en D120")
    import time as time119
    from concurrent.futures import ThreadPoolExecutor as Pool119
    for table in ("work_release_request","job_dispatch","job_dispatch_revocation","work_release_request_item"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F5-119-N08 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    for signature in ("work_release_preview(uuid[])","work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text)",
                      "work_release_revoke_confirmed(uuid,integer,text,text)","work_release_cancel_confirmed(uuid,integer,text,text)"):
        check("F5-119-A06 beperkte app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("work_release_blockers(uuid,uuid)","work_release_next_batchnumber()","work_release_authenticate(uuid,text)","work_release_revoke_lock(uuid,integer)"):
        check("F5-119-N08 interne helper afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))

    # Gedeelde fictieve fixture (gecommit, zodat ook de gelijktijdigheidstests met twee verbindingen werken).
    names=("planner","supervisor","supervisor2","manager","delegate","sysadmin")
    for name in names:
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f119'))",("f119."+name,))
    act={n:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f119."+n,)) for n in names}
    con.execute("""INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'production_planner'),(%s,'shift_supervisor'),(%s,'shift_supervisor'),
                   (%s,'manufacturing_manager'),(%s,'production_planner'),(%s,'work_release_delegate'),(%s,'system_administrator')""",
                (act["planner"],act["supervisor"],act["supervisor2"],act["manager"],act["delegate"],act["delegate"],act["sysadmin"]))
    prod=val("SELECT id FROM product WHERE actief ORDER BY code LIMIT 1")
    row=one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
    dim=row[0] if row else val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
    kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F119-MASS','Massa','ratio') RETURNING id",(dim,))
    kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F119-KG','kg','Kilogram') RETURNING id",(kind,))
    ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F119-ENT','Enterprise','enterprise') RETURNING id")
    site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F119-SITE','Site','site',%s) RETURNING id",(ent,))
    hal=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F119-A','Hal A','area',%s) RETURNING id",(site,))
    # Eigenaarfixture receptvrijgave (zie #118.1), uitsluitend tijdens klaarzetten zonder triggers.
    with con.transaction():
        con.execute("SET LOCAL session_replication_role = replica")
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F119-MAIN',%s) RETURNING id",(prod,act["planner"]))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec,act["planner"]))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver,kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,act["planner"]))
        rec2=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F119-WD',%s) RETURNING id",(prod,act["planner"]))
        ver2=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec2,act["planner"]))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver2,kg))
        rel2=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec2,ver2,act["planner"]))
    def session(n,c=None):
        return val("SELECT session_proof FROM fabriek.execution_session_login(%s,'fictief-f119',NULL)",("f119."+n,)) if c is None else \
               c.execute("SELECT session_proof FROM fabriek.execution_session_login(%s,'fictief-f119',NULL)",("f119."+n,)).fetchone()[0]
    proofs={n:session(n) for n in names}
    def bind(n,c=con): c.execute("SELECT fabriek.execution_bind_transaction(%s,%s)",(proofs[n],act[n]))
    def setup_jobs(count,start="2027-04-01 06:00+02"):
        with con.transaction():
            con.execute("SET LOCAL ROLE mes_app"); bind("planner")
            o=val("SELECT planning_order_create(%s,4000,%s,'2027-04-30 06:00+02',5,NULL,'')",(prod,kg))["id"]
            con.execute("SELECT planning_order_release(%s,0)",(o,))
            wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,hal,rel))["id"]
            jobs=[val("SELECT planning_job_create(%s,%s,1000,%s,%s::timestamptz+(%s||' hours')::interval,%s::timestamptz+(%s||' hours')::interval,%s)",
                      (wr,rel,kg,start,str(i*8),start,str(i*8+8),i+1))["id"] for i in range(count)]
            con.execute("RESET ROLE")
        return o,wr,jobs
    def as_owner(sql,p=()):
        con.execute("RESET ROLE")
        try: return one(sql,p)
        finally: con.execute("SET LOCAL ROLE mes_app")
    release="SELECT work_release_confirmed(%s,%s::uuid[],%s::uuid[],%s,%s,%s,%s)"
    o,wr,jobs=setup_jobs(5)
    jw=None
    with con.transaction():
        con.execute("SET LOCAL ROLE mes_app"); bind("planner")
        jw=val("SELECT planning_job_create(%s,%s,1000,%s,'2027-04-03 06:00+02','2027-04-03 14:00+02',9)",(wr,rel2,kg))["id"]
        con.execute("RESET ROLE")
    con.execute("BEGIN")
    try:
        def d119(label,query,params=(),state="42501",bevat=""):
            con.execute("SAVEPOINT f119")
            try: faalt(label,query,params,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f119"); con.execute("RELEASE SAVEPOINT f119")
        # Ingetrokken recept na planning: zichtbaar als blokkade.
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO recipe_release_withdrawal(release_id,withdrawn_at,withdrawn_by,reason) VALUES (%s,clock_timestamp(),%s,'Fictief')",(rel2,act["planner"]))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app")
        batches_before=as_owner("SELECT count(*) FROM batch")[0]
        bind("planner")
        # D155: de planner controleert (zelfde blokkades als de ploegleider) maar geeft niet vrij.
        pv=val("SELECT work_release_preview(%s::uuid[])",([jobs[0],jw],))
        check("D155 planner controleert de werkvrijgave zonder vrijgaverecht",
              [(i["releasable"],i["blockers"],i["may_release"]) for i in pv["items"]]==[(True,[],False),(False,["release_withdrawn","recipe_not_effective"],False)],str(pv))
        check("D155 controle door de planner wijzigt niets",as_owner("SELECT count(*) FROM batch")[0]==batches_before)
        d119("F5-119-N07 planner zonder delegatie: geen vrijgave",release,(val("SELECT gen_random_uuid()"),[jobs[0]],[jobs[0]],False,None,None,"fictief-f119"))
        bind("sysadmin")
        d119("F5-119-N07 technisch beheer geeft geen werk vrij","SELECT work_release_preview(%s::uuid[])",([jobs[0]],))
        bind("manager")
        check("D155 productieleiding controleert, geeft niet vrij",
              [(i["releasable"],i["may_release"]) for i in val("SELECT work_release_preview(%s::uuid[])",([jobs[0]],))["items"]]==[(True,False)])
        d119("F5-119-N07 manager zonder delegatie geeft niet vrij",release,(val("SELECT gen_random_uuid()"),[jobs[0]],[jobs[0]],False,None,None,"fictief-f119"))
        bind("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([jobs[0],jobs[1],jw],))
        check("F5-119-A01 controle vooraf: welke batches wel en niet",
              [(i["releasable"],i["blockers"],i["may_release"]) for i in pv["items"]]==[(True,[],True),(True,[],True),(False,["release_withdrawn","recipe_not_effective"],True)],str(pv))
        check("F5-119-A01 controle wijzigt niets en geeft geen nummer",as_owner("SELECT count(*) FROM batch")[0]==batches_before)
        r1=val("SELECT gen_random_uuid()")
        out=val(release,(r1,[jobs[0]],[jobs[0]],False,None,None,"fout-wachtwoord"))
        check("F5-119-N11 verkeerd wachtwoord: geweigerd zonder uitgifte",out=={"status":"denied"} and as_owner("SELECT count(*) FROM batch")[0]==batches_before
              and as_owner("SELECT status FROM job_order WHERE id=%s",(jobs[0],))[0]=="planned")
        d119("F5-119-N12 afwijkende verwachte set",release,(val("SELECT gen_random_uuid()"),[jobs[0],jw],[jobs[0],jw],False,None,None,"fictief-f119"),"40001")
        d119("F5-119-N13 spoed zonder reden",release,(val("SELECT gen_random_uuid()"),[jobs[0]],[jobs[0]],True,"  ",None,"fictief-f119"),"23514")
        out=val(release,(r1,[jobs[0]],[jobs[0]],False,None,None,"fictief-f119"))
        nr0=out["items"][0]["batchnummer"]
        check("F5-119-A02 eerste vrijgave kent officieel batchnummer toe",out["status"]=="completed" and out["items"][0]["outcome"]=="released"
              and len(nr0)==11 and nr0.startswith("B-"),str(out))
        b0=as_owner("SELECT id,bron,status,geplande_dag::text,product_id,gepland_door,gestart_op FROM batch WHERE batchnummer=%s",(nr0,))
        check("F5-119-A02 batch gepland, niet gestart (vrijgave is geen start)",b0[1:]==("planner","gepland","2027-04-01",prod,act["supervisor"],None),str(b0))
        check("F5-119-A02 job vrijgegeven met batchkoppeling en exacte inhoud",
              as_owner("""SELECT j.status,j.batch_id=d.batch_id,d.released_by,d.recipe_release_id,d.planned_quantity::text,d.dispatch_no
                          FROM job_order j JOIN job_dispatch d ON d.job_order_id=j.id WHERE j.id=%s""",(jobs[0],))==("dispatched",True,act["supervisor"],rel,"1000",1))
        replay=val(release,(r1,[jobs[0]],[jobs[0]],False,None,None,"fictief-f119"))
        check("F5-119-N14 herhaald verzoek: zelfde uitkomst, geen nieuw nummer",replay["status"]=="replayed" and replay["items"][0]["batchnummer"]==nr0
              and as_owner("SELECT count(*) FROM batch")[0]==batches_before+1)
        d119("F5-119-N14 verzoek-ID hergebruikt voor andere selectie",release,(r1,[jobs[1]],[jobs[1]],False,None,None,"fictief-f119"),"23505")
        # Collectief, gedeeltelijk: twee wel, één niet; één herauthenticatie.
        r2=val("SELECT gen_random_uuid()")
        out=val(release,(r2,[jobs[1],jobs[2],jw],[jobs[1],jobs[2]],True,"Fictieve spoedopdracht",None,"fictief-f119"))
        nums=[i.get("batchnummer") for i in out["items"]]
        check("F5-119-A07 collectief: uitkomst per batch",[i["outcome"] for i in out["items"]]==["released","released","blocked"],str(out))
        check("F5-119-A07 collectief: eigen opeenvolgend nummer per batch",nums[0]!=nums[1] and int(nums[1][7:])==int(nums[0][7:])+1 and int(nums[0][7:])==int(nr0[7:])+1,str(nums))
        check("F5-119-A07 collectief: registratie per batch met persoon en tijd",
              as_owner("SELECT count(*),count(DISTINCT dispatch_id),bool_and(outcome='released') FILTER (WHERE dispatch_id IS NOT NULL) FROM work_release_request_item WHERE request_id=%s",(r2,))==(3,2,True)
              and as_owner("SELECT count(*) FROM job_dispatch WHERE request_id=%s AND released_by=%s AND rush AND reason='Fictieve spoedopdracht'",(r2,act["supervisor"]))[0]==2)
        check("F5-119-A07 niet vrijgegeven batch blijft gepland zonder nummer",as_owner("SELECT status,batch_id FROM job_order WHERE id=%s",(jw,))==("planned",None))
        bind("planner")
        d119("F5-119-N10 vrijgegeven werk niet materieel wijzigen","SELECT planning_job_update(%s,1,%s,999,%s,'2027-04-01 06:00+02','2027-04-01 14:00+02',1)",(jobs[0],rel,kg),"55000")
        d119("F5-119-N10 vrijgegeven werk niet via planning annuleren","SELECT planning_job_cancel(%s,1,'Fictief')",(jobs[0],),"55000")
        d119("F5-119-N07 planner trekt niet in","SELECT work_release_revoke_confirmed(%s,1,'Fictief','fictief-f119')",(jobs[0],))
        bind("manager")
        d119("F5-119-A08 intrekken zonder reden","SELECT work_release_revoke_confirmed(%s,1,' ','fictief-f119')",(jobs[0],),"23514")
        check("F5-119-N11 intrekken met verkeerd wachtwoord",val("SELECT work_release_revoke_confirmed(%s,1,'Fictief','fout')",(jobs[0],))=={"status":"denied"})
        rv=val("SELECT work_release_revoke_confirmed(%s,1,'Fictief herplannen','fictief-f119')",(jobs[0],))
        check("F5-119-A08 intrekking door manager, batchnummer behouden",rv["status"]=="revoked" and rv["batchnummer"]==nr0
              and as_owner("SELECT status,batch_id FROM job_order WHERE id=%s",(jobs[0],))==("planned",b0[0]))
        bind("planner")
        d119("F5-119-N10 eerder vrijgegeven werk niet via planning annuleren","SELECT planning_job_cancel(%s,2,'Fictief')",(jobs[0],),"55000")
        check("F5-119-A08 herplannen na intrekking",val("SELECT planning_job_update(%s,2,%s,1000,%s,'2027-04-05 06:00+02','2027-04-05 14:00+02',1)",(jobs[0],rel,kg))==3)
        bind("delegate")
        out=val(release,(val("SELECT gen_random_uuid()"),[jobs[0]],[jobs[0]],False,None,None,"fictief-f119"))
        check("F5-119-A08 hervrijgave door planner met delegatie: zelfde nummer, nieuwe dag",out["items"][0]["batchnummer"]==nr0
              and as_owner("SELECT geplande_dag::text FROM batch WHERE id=%s",(b0[0],))[0]=="2027-04-05"
              and as_owner("SELECT max(dispatch_no) FROM job_dispatch WHERE job_order_id=%s",(jobs[0],))[0]==2)
        # D120: bestaande routes kunnen de werkvrijgave niet omzeilen.
        bind("planner")
        d119("F5-119-N15 legacy laten vervallen van vrijgegeven batch geweigerd","SELECT execution_cancel_planned_batch(%s,'Legacy poging')",(nr0,),"55000","werkuitgifte")
        con.execute("RESET ROLE")
        d119("F5-119-N15 dag buiten job order om wijzigen geweigerd","UPDATE batch SET geplande_dag='2027-04-09' WHERE id=%s",(b0[0],),"55000")
        d119("F5-119-N15 product wijzigen geweigerd","UPDATE batch SET product_id=(SELECT id FROM product WHERE id<>%s LIMIT 1) WHERE id=%s",(prod,b0[0]),"55000")
        d119("F5-119-N15 batch onder werkvrijgave niet verwijderen","DELETE FROM batch WHERE id=%s",(b0[0],),"55000")
        con.execute("SET LOCAL ROLE mes_app"); bind("manager")
        con.execute("SELECT work_release_revoke_confirmed(%s,4,'Fictief stop','fictief-f119')",(jobs[0],))
        con.execute("RESET ROLE")
        d119("F5-119-N16 start van ingetrokken batch geweigerd","UPDATE batch SET status='in_productie' WHERE id=%s",(b0[0],),"55000","niet (meer) uitgegeven")
        legacy=val("SELECT id FROM batch WHERE NOT EXISTS (SELECT 1 FROM job_order j WHERE j.batch_id=batch.id) AND status='gepland' LIMIT 1")
        if legacy:
            con.execute("SAVEPOINT f119l")
            con.execute("UPDATE batch SET geplande_dag=geplande_dag+1 WHERE id=%s",(legacy,))
            check("F5-119-A09 legacy-batch zonder job order ongewijzigd planbaar",True)
            con.execute("ROLLBACK TO SAVEPOINT f119l"); con.execute("RELEASE SAVEPOINT f119l")
        # Start van vrijgegeven batch: actuele voorwaarden, job naar in uitvoering.
        b1=as_owner("SELECT batch_id FROM job_order WHERE id=%s",(jobs[1],))[0]
        con.execute("SET LOCAL ROLE mes_app"); bind("supervisor"); con.execute("RESET ROLE")
        con.execute("UPDATE batch SET status='in_productie' WHERE id=%s",(b1,))
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-119-A10 start gebruikt toegekend nummer en zet job in uitvoering",
              one("SELECT j.status,h.changed_by FROM job_order j JOIN job_order_status_history h ON h.job_order_id=j.id AND h.to_status='in_execution' WHERE j.id=%s",(jobs[1],))==("in_execution",act["supervisor"]))
        con.execute("SET LOCAL ROLE mes_app"); bind("supervisor")
        d119("F5-119-N17 gestart werk niet intrekken","SELECT work_release_revoke_confirmed(%s,2,'Fictief','fictief-f119')",(jobs[1],),"55000","Gestart werk")
        d119("F5-119-N17 gestart werk niet annuleren","SELECT work_release_cancel_confirmed(%s,2,'Fictief','fictief-f119')",(jobs[1],),"55000","Gestart werk")
        # Annuleren van vrijgegeven werk: batch vervalt, nummer blijft en wordt niet hergebruikt.
        nr2=as_owner("SELECT b.batchnummer FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.id=%s",(jobs[2],))[0]
        d119("F5-119-A11 annuleren met te korte reden","SELECT work_release_cancel_confirmed(%s,1,'x','fictief-f119')",(jobs[2],),"23514")
        cn=val("SELECT work_release_cancel_confirmed(%s,1,'Fictief vervallen','fictief-f119')",(jobs[2],))
        check("F5-119-A11 annulering vrijgegeven werk",cn["status"]=="cancelled" and cn["batchnummer"]==nr2
              and as_owner("SELECT status,vervallen_reden FROM batch WHERE batchnummer=%s",(nr2,))==("vervallen","Fictief vervallen"))
        out=val(release,(val("SELECT gen_random_uuid()"),[jobs[3]],[jobs[3]],False,None,None,"fictief-f119"))
        check("F5-119-A11 geannuleerd nummer niet hergebruikt",int(out["items"][0]["batchnummer"][7:])==int(nr2[7:])+1,str(out))
        # Verlopen vrijgave blokkeert de start.
        # De vrijgave stopt vóór de tijdstoets als de wachtwoordcontrole of afleiding
        # langer duurt dan het venster. Geef het opbouwen van de fixture voldoende tijd.
        until=val("SELECT clock_timestamp()+interval '20 seconds'")
        out=val(release,(val("SELECT gen_random_uuid()"),[jobs[4]],[jobs[4]],False,None,until,"fictief-f119"))
        con.execute("RESET ROLE")
        b4=one("SELECT batch_id FROM job_order WHERE id=%s",(jobs[4],))[0]
        b3=one("SELECT batch_id FROM job_order WHERE id=%s",(jobs[3],))[0]
        time119.sleep(max(0.0,(until-val("SELECT clock_timestamp()")).total_seconds())+0.5)
        d119("F5-119-N16 start na verlopen vrijgave geweigerd","UPDATE batch SET status='in_productie' WHERE id=%s",(b4,),"55000","verlopen")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO recipe_release_withdrawal(release_id,withdrawn_at,withdrawn_by,reason) VALUES (%s,clock_timestamp(),%s,'Fictief na vrijgave')",(rel,act["planner"]))
        con.execute("SET LOCAL session_replication_role = origin")
        d119("F5-119-N16 start met na vrijgave ingetrokken recept geweigerd","UPDATE batch SET status='in_productie' WHERE id=%s",(b3,),"55000","ingetrokken")
        con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
        check("F5-119-A12 volledige historieketen batch met intrekking en hervrijgave",
              [r[0] for r in con.execute("SELECT coalesce(from_status,'-')||'>'||to_status FROM job_order_status_history WHERE job_order_id=%s ORDER BY change_no",(jobs[0],)).fetchall()]
              ==["->planned","planned>dispatched","dispatched>planned","planned>dispatched","dispatched>planned"])
        check("F5-119-A12 batchnummers uniek en onveranderlijk",val("SELECT count(*)=count(DISTINCT batchnummer) FROM batch"))
        d119("F5-119-A12 batchkoppeling onveranderlijk","UPDATE job_order SET batch_id=NULL,change_no=change_no+1 WHERE id=%s",(jobs[0],),"55000")
        d119("F5-119-A12 vrijgavebewijs onveranderlijk","UPDATE job_dispatch SET reason='x' WHERE job_order_id=%s",(jobs[0],),"55000")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # Gelijktijdigheid en mislukte transacties met twee echte verbindingen (twee verschillende supervisors,
    # zodat zij elkaar pas bij de vrijgave zelf tegenkomen en niet al bij de persoonlijke binding).
    o,wr,cj=setup_jobs(4,start="2027-04-10 06:00+02")
    def connect119(n):
        c=psycopg.connect(DSN)
        c.execute("SET search_path=fabriek"); c.execute("SET LOCAL statement_timeout='20s'")
        c.execute("SET LOCAL ROLE mes_app")
        c.execute("SELECT execution_bind_transaction(%s,%s)",(session(n,c),act[n]))
        return c
    def race119(label,job1,job2,expect2):
        first=connect119("supervisor"); second=connect119("supervisor2")
        try:
            first.execute(release,(val("SELECT gen_random_uuid()"),[job1],[job1],False,None,None,"fictief-f119"))
            def contender():
                try:
                    r=second.execute(release,(val("SELECT gen_random_uuid()"),[job2],[job2],False,None,None,"fictief-f119")).fetchone()[0]
                    second.commit(); return r["status"]
                except psycopg.Error as e:
                    second.rollback(); return e.sqlstate
            with Pool119(max_workers=1) as pool:
                fut=pool.submit(contender)
                blocked=False; deadline=time119.monotonic()+10
                while time119.monotonic()<deadline and not fut.done():
                    if val("SELECT %s=ANY(pg_blocking_pids(%s))",(first.info.backend_pid,second.info.backend_pid)):
                        blocked=True; break
                    time119.sleep(0.02)
                check("F5-119-C01 waargenomen lock "+label,blocked)
                first.commit()
                result=fut.result(timeout=25)
            check("F5-119-C01 uitkomst "+label,result==expect2,str(result))
        finally:
            first.close(); second.close()
    race119("zelfde batch tegelijk",cj[0],cj[0],"40001")
    check("F5-119-C01 zelfde batch: precies één vrijgave en één nummer",
          one("SELECT count(*),count(DISTINCT batch_id) FROM job_dispatch WHERE job_order_id=%s",(cj[0],))==(1,1))
    race119("andere batches tegelijk",cj[1],cj[2],"completed")
    nr=[r[0] for r in con.execute("SELECT b.batchnummer FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.id IN (%s,%s,%s) ORDER BY b.batchnummer",(cj[0],cj[1],cj[2])).fetchall()]
    check("F5-119-C02 gelijktijdige vrijgaven: unieke opeenvolgende nummers",len(set(nr))==3 and [int(x[7:]) for x in nr]==list(range(int(nr[0][7:]),int(nr[0][7:])+3)),str(nr))
    failed=connect119("supervisor")
    try:
        out=failed.execute(release,(val("SELECT gen_random_uuid()"),[cj[3]],[cj[3]],False,None,None,"fictief-f119")).fetchone()[0]
        lost=out["items"][0]["batchnummer"]
        failed.rollback()
    finally:
        failed.close()
    check("F5-119-C03 mislukte transactie laat geen batch of vrijgave achter",
          val("SELECT count(*) FROM batch WHERE batchnummer=%s",(lost,))==0 and val("SELECT status FROM job_order WHERE id=%s",(cj[3],))=="planned")
    again=connect119("supervisor")
    try:
        out=again.execute(release,(val("SELECT gen_random_uuid()"),[cj[3]],[cj[3]],False,None,None,"fictief-f119")).fetchone()[0]
        again.commit()
    finally:
        again.close()
    check("F5-119-C03 na mislukte transactie één geldige uitgifte",val("SELECT count(*) FROM job_dispatch WHERE job_order_id=%s",(cj[3],))==1
          and val("SELECT count(*)=count(DISTINCT batchnummer) FROM batch"))

    print("\n#118.2 middelen, personeel en capaciteit per batch")
    for table in ("job_order_equipment_plan","job_order_personnel_plan"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F5-118-N08 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    for signature in ("planning_job_assign_equipment(uuid,integer,uuid,uuid)","planning_job_unassign_equipment(uuid,integer)",
                      "planning_job_assign_personnel(uuid,integer,uuid,uuid)","planning_job_unassign_personnel(uuid,integer)","planning_job_warnings(uuid)"):
        check("F5-118-A06 beperkte app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("F5-118-N08 interne toets afgesloten",not val("SELECT has_function_privilege('mes_app','fabriek.planning_resource_findings(uuid,boolean)','EXECUTE')"))
    con.execute("BEGIN")
    try:
        names=("planner","supervisor","op1","op2")
        for name in names:
            con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f1182'))",("f1182."+name,))
        act={n:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f1182."+n,)) for n in names}
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'production_planner'),(%s,'shift_supervisor')",(act["planner"],act["supervisor"]))
        con.execute("INSERT INTO qualification(code,description) VALUES ('F1182-Q','Fictieve reactoroperatie')")
        q_op1=val("INSERT INTO personnel_qualification(user_id,qualification_code,valid_from) VALUES (%s,'F1182-Q','2026-01-01') RETURNING id",(act["op1"],))
        prod=val("SELECT id FROM product WHERE actief ORDER BY code LIMIT 1")
        row=one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)")
        dim=row[0] if row else val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id")
        kind=val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,'F1182-MASS','Massa','ratio') RETURNING id",(dim,))
        kg=val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,'F1182-KG','kg','Kilogram') RETURNING id",(kind,))
        ent=val("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F1182-ENT','Enterprise','enterprise') RETURNING id")
        site=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1182-SITE','Site','site',%s) RETURNING id",(ent,))
        hal=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1182-A','Hal A','area',%s) RETURNING id",(site,))
        cell=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1182-A1','Cel A1','cell',%s) RETURNING id",(hal,))
        hal_b=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1182-B','Hal B','area',%s) RETURNING id",(site,))
        cls=val("INSERT INTO equipment_class(code,name) VALUES ('F1182-REACTOR','Reactor') RETURNING id")
        other_cls=val("INSERT INTO equipment_class(code,name) VALUES ('F1182-MENGER','Menger') RETURNING id")
        eq={}
        for code,h,c in (("E1",cell,cls),("E2",cell,cls),("E3",hal_b,cls),("E4",cell,other_cls),("E5",cell,cls)):
            eq[code]=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F1182-"+code,h))
            con.execute("INSERT INTO equipment_class_assignment(equipment_id,equipment_class_id) VALUES (%s,%s)",(eq[code],c))
            if code!="E2": con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,1,'available','Fictief: gecontroleerd',%s)",(eq[code],act["planner"]))  # E2 blijft onbekend (K10)
        cap=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F1182-CAP','Capaciteit',%s,%s) RETURNING id",(kind,kg))
        con.execute("SET LOCAL session_replication_role = replica")
        for code,value in (("E1","2000"),("E2","500"),("E3","2000")):
            c=val("INSERT INTO equipment_capability(equipment_id,property_definition_id) VALUES (%s,%s) RETURNING id",(eq[code],cap))
            con.execute("INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES (%s,1,%s,%s,'Fictief')",(c,value,act["planner"]))
            con.execute("INSERT INTO equipment_capacity(capability_id) VALUES (%s)",(c,))
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F1182-MAIN',%s) RETURNING id",(prod,act["planner"]))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec,act["planner"]))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver,kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        pe=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        eqreq=val("""INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count,
                     minimum_capacity,capacity_unit_id,equipment_class_id,capacity_property_definition_id)
                     VALUES (%s,%s,'R1','F1182-REACTOR','Reactor',1,1000,%s,%s,%s) RETURNING id""",(ver,pe,kg,cls,cap))
        pereq=val("""INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,qualification_description,required_count)
                     VALUES (%s,%s,'P1','F1182-Q','Fictieve reactoroperatie',1) RETURNING id""",(ver,pe))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,act["planner"]))
        con.execute("SET LOCAL session_replication_role = origin")
        def d1182(label,query,params=(),state="23514",bevat=""):
            con.execute("SAVEPOINT f1182")
            try: faalt(label,query,params,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f1182"); con.execute("RELEASE SAVEPOINT f1182")
        con.execute("SET LOCAL ROLE mes_app")
        proofs={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f1182',NULL)",("f1182."+n,)) for n in ("planner","supervisor")}
        def bind(n): con.execute("SELECT execution_bind_transaction(%s,%s)",(proofs[n],act[n]))
        def owner(sql,p=()):
            con.execute("RESET ROLE")
            try: return one(sql,p)
            finally: con.execute("SET LOCAL ROLE mes_app")
        bind("planner")
        o=val("SELECT planning_order_create(%s,3000,%s,'2027-06-30 06:00+02',5,NULL,'')",(prod,kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,hal,rel))["id"]
        jc="SELECT planning_job_create(%s,%s,1000,%s,%s,%s,%s)"
        j1=val(jc,(wr,rel,kg,"2027-06-01 06:00+02","2027-06-01 14:00+02",1))["id"]
        j2=val(jc,(wr,rel,kg,"2027-06-01 10:00+02","2027-06-01 18:00+02",2))["id"]
        j3=val(jc,(wr,rel,kg,"2027-06-03 06:00+02","2027-06-03 14:00+02",3))["id"]
        warn=lambda j: val("SELECT planning_job_warnings(%s)",(j,))["warnings"]
        check("F5-118-A07 lege bezetting geeft waarschuwing, geen weigering",warn(j1)==["equipment_missing","personnel_missing"],str(warn(j1)))
        staffing=lambda *js: val("SELECT planning_staffing(%s::uuid[])",(list(js),))
        busy=lambda j: {x["id"] for x in val("SELECT planning_occupancy(%s)",(j,))}
        check("H4-22 lege bezetting: middelen en personeel ontbreken",staffing(j1)=={j1:{"equipment_missing":True,"personnel_missing":True}},str(staffing(j1)))
        ae="SELECT planning_job_assign_equipment(%s,%s,%s,%s)"
        d1182("F5-118-N11 middel van andere klasse geweigerd",ae,(j1,0,eqreq,eq["E4"]),bevat="middelklasse")
        d1182("F5-118-N11 middel buiten gebied van het lot geweigerd",ae,(j1,0,eqreq,eq["E3"]),bevat="buiten het gebied")
        d1182("F5-118-N06 verouderde teller",ae,(j1,5,eqreq,eq["E1"]),"40001")
        p2=val(ae,(j1,0,eqreq,eq["E2"]))
        check("F5-118-A07 te kleine capaciteit: waarschuwing",warn(j1)==["personnel_missing","equipment_status_unknown","capacity_insufficient"],str(warn(j1)))
        check("K10 middel zonder technische status blokkeert ook de werkuitgifte",
              "equipment_status_unknown" in val("SELECT work_release_preview(%s::uuid[])",([j1],))["items"][0]["blockers"])
        d1182("F5-118-N12 meer middelen dan vereist",ae,(j1,1,eqreq,eq["E1"]),bevat="al gepland")
        check("F5-118-A08 middel ontkoppelen bewaart historie",val("SELECT planning_job_unassign_equipment(%s,1)",(p2["id"],))==2
              and owner("SELECT removed_by FROM job_order_equipment_plan WHERE id=%s",(p2["id"],))[0]==act["planner"])
        val(ae,(j1,2,eqreq,eq["E1"]))
        ap="SELECT planning_job_assign_personnel(%s,%s,%s,%s)"
        d1182("F5-118-N13 persoon zonder geldige kwalificatie",ap,(j1,3,pereq,act["op2"]),bevat="kwalificatie")
        val(ap,(j1,3,pereq,act["op1"]))
        check("F5-118-A07 volledige bezetting zonder waarschuwingen",warn(j1)==[],str(warn(j1)))
        check("H4-22 volledige bezetting is rond",staffing(j1)=={j1:{"equipment_missing":False,"personnel_missing":False}},str(staffing(j1)))
        check("H4-20 middel en persoon van overlappend werk zijn bezet",busy(j2)=={str(eq["E1"]),str(act["op1"])},str(busy(j2)))
        check("H4-20 eigen bezetting en werk op een andere dag tellen niet mee",busy(j1)==set() and busy(j3)==set())
        val(ae,(j2,0,eqreq,eq["E1"]))
        val(ap,(j2,1,pereq,None))
        check("F5-118-A07 overlap met ander gepland werk: waarschuwing",warn(j2)==["equipment_overlap"],str(warn(j2)))
        bind("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([j1,j2,j3],))
        check("F5-118-A09 vrijgavecontrole met middelen en personeel",
              [i["blockers"] for i in pv["items"]]==[[],[],["equipment_missing","personnel_missing"]],str(pv))
        out=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f1182')",([j1],[j1]))
        check("F5-118-A09 batch met volledige bezetting vrijgegeven",out["items"][0]["outcome"]=="released")
        check("H4-22 uitgegeven werk heeft geen bezettingsstand meer",set(staffing(j1,j2))=={j2})
        pv=val("SELECT work_release_preview(%s::uuid[])",([j2],))
        check("F5-118-A09 dubbel geboekt middel met vrijgegeven werk blokkeert",pv["items"][0]["blockers"]==["equipment_conflict"],str(pv))
        bind("planner")
        d1182("F5-118-N10 middelen van vrijgegeven werk niet wijzigen",ae,(j1,5,eqreq,eq["E2"]),"55000")
        plan_j1=owner("SELECT id FROM job_order_equipment_plan WHERE job_order_id=%s AND removed_at IS NULL",(j1,))[0]
        d1182("F5-118-N10 middel van vrijgegeven werk niet ontkoppelen","SELECT planning_job_unassign_equipment(%s,5)",(plan_j1,),"55000")
        val(ae,(j3,0,eqreq,eq["E5"]))
        val(ap,(j3,1,pereq,act["op1"]))
        check("F5-118-A07 onbekende capaciteit blijft onbekend",warn(j3)==["capacity_unknown"],str(warn(j3)))
        con.execute("RESET ROLE")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,2,'blocked','Fictieve storing',%s)",(eq["E5"],act["planner"]))
        con.execute("UPDATE personnel_qualification SET revoked_at=now() WHERE id=%s",(q_op1,))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([j3],))
        check("F5-118-A09 geblokkeerd middel, onbekende capaciteit en vervallen kwalificatie blokkeren vrijgave",
              pv["items"][0]["blockers"]==["equipment_blocked","capacity_unknown","qualification_missing"],str(pv))
        con.execute("RESET ROLE")
        d1182("F5-118-N08 middelplanning niet verwijderen","DELETE FROM job_order_equipment_plan WHERE job_order_id=%s",(j3,),"55000")
        d1182("F5-118-N08 verwijderde planning niet heractiveren","UPDATE job_order_equipment_plan SET removed_at=NULL,removed_by=NULL WHERE id=%s",(p2["id"],),"55000")
        check("F5-118-A08 persoonlijke audit middel- en personeelsplanning",
              val("SELECT count(*) FROM config_log WHERE tabel IN ('job_order_equipment_plan','job_order_personnel_plan') AND actor_origin='personal'")>=7)
        check("F5-118-A09 vrijgavebewijs wijst exacte bezetting aan (teller)",
              val("SELECT job_change_no FROM job_dispatch WHERE job_order_id=%s",(j1,))==val("SELECT change_no FROM job_order WHERE id=%s",(j1,)))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#117.4 leesprojecties en correctie vrijgegeven werk")
    for signature in ("planning_overview(boolean)","planning_schedule_list()","planning_references(uuid)","planning_job_detail(uuid)"):
        check("F5-117-A08 leesinterface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("planning_access()","planning_products()"):
        check("F5-117-A08 menusignaal en productkeuze "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("planning_can_read(uuid,uuid,uuid)","planning_job_json(uuid)"):
        check("F5-117-N08 interne leeshulp afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    u1174={n:val("SELECT id FROM gebruiker WHERE gebruikersnaam=%s",("f119."+n,)) for n in ("planner","supervisor","sysadmin")}
    p1174={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f119',NULL)",("f119."+n,)) for n in u1174}
    def bind1174(n): con.execute("SELECT execution_bind_transaction(%s,%s)",(p1174[n],u1174[n]))
    con.execute("BEGIN")
    try:
        con.execute("SET LOCAL ROLE mes_app")
        bind1174("supervisor")
        ov=val("SELECT planning_overview(true)")
        mine=[j for o in ov["orders"] for w in o["requests"] for j in w["jobs"] if j["id"] in cj]
        check("F5-117-A08 overzicht toont batches met en zonder nummer",len(mine)==4 and all(j["batchnummer"] for j in mine))
        check("F5-117-A08 exacte hoeveelheid als tekst in overzicht",all(j["planned_quantity"]=="1000" for j in mine))
        bind1174("sysadmin")
        check("F5-117-N07 technisch beheer ziet geen planning",val("SELECT planning_overview(true)")=={"orders":[]})
        con.execute("SAVEPOINT r"); faalt("H4-20 geen bezetting zonder inzage","SELECT planning_occupancy(%s)",(cj[0],),sqlstate="42501"); con.execute("ROLLBACK TO SAVEPOINT r")
        check("H4-22 geen bezettingsstand zonder inzage",val("SELECT planning_staffing((SELECT array_agg(x::uuid) FROM unnest(%s::text[]) x))",(cj,))=={})
        con.execute("SAVEPOINT r"); faalt("F5-117-N07 geen batchdetail zonder inzage","SELECT planning_job_detail(%s)",(cj[0],),sqlstate="42501"); con.execute("ROLLBACK TO SAVEPOINT r")
        bind1174("planner")
        jd=val("SELECT planning_job_detail(%s)",(cj[0],))
        check("F5-119-A13 detail met historie, vrijgave en response",jd["history"][-1]["to_status"]=="dispatched" and len(jd["dispatches"])==1
              and jd["responses"][0]["batch_status"]=="gepland")
        con.execute("SAVEPOINT r")
        faalt("F5-117-N08 geen directe leestoegang job_order voor app",
              "SELECT planning_job_update(j.id,j.change_no,j.recipe_release_id,j.planned_quantity,j.measurement_unit_id,j.planned_start,j.planned_end,j.sequence) FROM (SELECT * FROM fabriek.job_order WHERE id=%s) j",(cj[0],),sqlstate="42501")
        con.execute("ROLLBACK TO SAVEPOINT r")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")
    con.execute("BEGIN")
    try:
        j=one("SELECT id,change_no,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence FROM job_order WHERE id=%s",(cj[0],))
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        faalt("F5-118-N10 wijziging zonder verschil op vrijgegeven werk geweigerd (status)","SELECT planning_job_update(%s,%s,%s,%s,%s,%s,%s,%s)",j,bevat="intrekking",sqlstate="55000")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#119 invoerscherm: werkvoorraad toont alleen geldig vrijgegeven werk")
    check("F5-119-A14 startbaarheid alleen als ja/nee voor de app",val("SELECT has_function_privilege('mes_app','fabriek.work_release_startable(uuid)','EXECUTE')"))
    w_rel,w_prod=one("SELECT r.id,m.product_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id WHERE m.code='F119-MAIN'")
    w_hal=val("SELECT id FROM equipment_hierarchy WHERE code='F119-A'"); w_kg=val("SELECT id FROM measurement_unit WHERE code='F119-KG'")
    eerste=val("SELECT code FROM processtap WHERE id=route_eerste(%s,'batch')",(w_prod,))
    con.execute("BEGIN")
    try:
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        o=val("SELECT planning_order_create(%s,1000,%s,now()+interval '2 days',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,w_rel))["id"]
        jv=val("SELECT planning_job_create(%s,%s,1000,%s,now()-interval '1 hour',now()+interval '7 hours',1)",(wr,w_rel,w_kg))["id"]
        bind1174("supervisor")
        nr=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([jv],[jv]))["items"][0]["batchnummer"]
        lijst=lambda: [r[1] for r in con.execute("SELECT * FROM werkvoorraad(%s)",(eerste,)).fetchall()]
        check("F5-119-A14 vrijgegeven batch staat klaar om te starten met toegekend nummer",nr in lijst(),str(nr))
        con.execute("SELECT work_release_revoke_confirmed(%s,1,'Fictief','fictief-f119')",(jv,))
        check("F5-119-N18 ingetrokken batch niet startbaar in het invoerscherm",nr not in lijst())
        con.execute("RESET ROLE")
        row=one("SELECT batchnummer FROM batch b WHERE status='gepland' AND geplande_dag<=current_date AND NOT EXISTS (SELECT 1 FROM job_order j WHERE j.batch_id=b.id) AND product_id=%s LIMIT 1",(w_prod,))
        legacy=row[0] if row else val("INSERT INTO batch(batchnummer,bron,status,geplande_dag,product_id,gepland_door) VALUES ('B-2099-0119','planner','gepland',current_date,%s,%s) RETURNING batchnummer",(w_prod,u1174["planner"]))
        if legacy:
            con.execute("SET LOCAL ROLE mes_app")
            check("F5-119-A09 geplande batch zonder job order blijft in de werkvoorraad",legacy in lijst())
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#119 auditcorrectie 0170: geen planningsinformatie buiten eigen vrijgavescope")
    con.execute("BEGIN")
    try:
        w_site=val("SELECT parent_id FROM equipment_hierarchy WHERE id=%s",(w_hal,))
        w_hal_b=val("INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES ('F1170-B','Hal B','area',%s) RETURNING id",(w_site,))
        con.execute("INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES ('F1170-A',%s)",(w_hal,))
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f1170.sv','pending',wachtwoord_hash('fictief-f1170'))")
        sv70=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f1170.sv'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,area_code) VALUES (%s,'shift_supervisor','F1170-A')",(sv70,))
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        o=val("SELECT planning_order_create(%s,2000,%s,'2027-09-30 06:00+02',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        ja=val("SELECT planning_job_create((planning_request_create(%s,%s,%s,4,'')->>'id')::uuid,%s,1000,%s,'2027-09-01 06:00+02','2027-09-01 14:00+02',1)",(o,w_hal,w_rel,w_rel,w_kg))["id"]
        jb=val("SELECT planning_job_create((planning_request_create(%s,%s,%s,4,'')->>'id')::uuid,%s,1000,%s,'2027-09-02 06:00+02','2027-09-02 14:00+02',1)",(o,w_hal_b,w_rel,w_rel,w_kg))["id"]
        p70=val("SELECT session_proof FROM execution_session_login('f1170.sv','fictief-f1170',NULL)")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(p70,sv70))
        pv=val("SELECT work_release_preview(%s::uuid[])",([ja,jb],))
        check("F5-119-N19 eigen gebied: volledige controle",pv["items"][0]["releasable"] and pv["items"][0]["code"] is not None)
        check("F5-119-N19 ander gebied: alleen geen bevoegdheid, geen code",pv["items"][1]["blockers"]==["no_permission"] and pv["items"][1]["code"] is None,str(pv))
        out=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f1170')",([ja,jb],[ja]))
        check("F5-119-N19 gedeeltelijke vrijgave alleen binnen eigen gebied",[i["outcome"] for i in out["items"]]==["released","blocked"] and out["items"][1]["blockers"]==["no_permission"])
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\nR-F5-01 (0171): officiële nummeruitgifte onafhankelijk van vrij ingevoerde nummers")
    con.execute("BEGIN")
    try:
        jaar=val("SELECT to_char(clock_timestamp() AT TIME ZONE 'Europe/Amsterdam','YYYY')")
        nummer=lambda n: f"B-{jaar}-{n:04d}"
        hoogste=val("SELECT coalesce(max(substr(b.batchnummer,8)::int),0) FROM batch b JOIN job_order j ON j.batch_id=b.id WHERE b.batchnummer LIKE %s",(f"B-{jaar}-%",))
        bestaat=lambda nr: val("SELECT count(*) FROM batch WHERE batchnummer=%s",(nr,))>0
        # Fictieve legacy-batches zoals de tijdelijke operatorroute ze maakt: een ingetypt hoog nummer en het eerstvolgende vrije nummer.
        eerste_vrij=next(n for n in range(hoogste+1,9999) if not bestaat(nummer(n)))
        for nr in (nummer(9999),nummer(eerste_vrij)):
            if not bestaat(nr): con.execute("INSERT INTO batch(batchnummer,bron) VALUES (%s,'operator')",(nr,))
        verwacht=[n for n in range(hoogste+1,9999) if not bestaat(nummer(n))][:3]
        check("R-F5-01 interne helper blijft afgesloten voor de app",not val("SELECT has_function_privilege('mes_app','fabriek.work_release_next_batchnumber()','EXECUTE')"))
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        o=val("SELECT planning_order_create(%s,3000,%s,'2027-10-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,w_rel))["id"]
        jr=[val("SELECT planning_job_create(%s,%s,1000,%s,%s,%s,%s)",(wr,w_rel,w_kg,f"2027-10-0{i+1} 06:00+02",f"2027-10-0{i+1} 14:00+02",i+1))["id"] for i in range(3)]
        bind1174("supervisor")
        out=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([jr[0]],[jr[0]]))
        check("R-F5-01 ingetypt nummer "+nummer(9999)+" blokkeert de werkvrijgave niet",out["status"]=="completed" and out["items"][0]["outcome"]=="released",str(out))
        check("R-F5-01 nummer volgt op het hoogste officiële nummer en slaat een bestaand nummer over",
              out["items"][0]["batchnummer"]==nummer(verwacht[0]) and verwacht[0]!=eerste_vrij,str((out,verwacht,eerste_vrij)))
        out=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jr[1:],jr[1:]))
        check("R-F5-01 collectief: volgende vrije nummers, uniek",sorted(i["batchnummer"] for i in out["items"])==[nummer(n) for n in verwacht[1:]],str((out,verwacht)))
        con.execute("RESET ROLE")
        check("R-F5-01 legacy-nummers ongewijzigd en niet hergebruikt",
              val("SELECT count(*) FROM batch WHERE batchnummer IN (%s,%s) AND bron='operator'",(nummer(9999),nummer(eerste_vrij)))==2
              and val("SELECT count(*) FROM batch b JOIN job_order j ON j.batch_id=b.id WHERE b.batchnummer IN (%s,%s)",(nummer(9999),nummer(eerste_vrij)))==0)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    if group == "db-planning-release":
        con.close()
        return report_results()

    print("\n#120.2 (0172): koppeling receptrevisie ↔ processtappen en invoervelden (D124/C2)")
    for signature in ("recipe_execution_bindings_list(uuid)","recipe_save_step_binding(uuid,integer,uuid,uuid,uuid)","recipe_delete_step_binding(uuid,integer,uuid)",
                      "recipe_save_parameter_binding(uuid,integer,uuid,uuid,uuid)","recipe_delete_parameter_binding(uuid,integer,uuid)",
                      "recipe_set_field_limit(uuid,integer,uuid,uuid,text,numeric,numeric,text,text)","registration_field_limits(uuid,uuid)","registration_by_recipe(uuid)"):
        check("F6-120-B01 beperkte app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("F6-120-B01 interne koppelbewaking afgesloten",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_execution_binding_guard()','EXECUTE')"))
    for table in ("recipe_step_binding","recipe_parameter_binding"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F6-120-B01 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'"); pb=val("SELECT id FROM product WHERE code='PRD-B'")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f1202.pe','pending',wachtwoord_hash('fictief-f1202'))")
        pe=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f1202.pe'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(pe,pa))
        sa=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F1202-A','Fictieve mengstap',950,'batch') RETURNING id")
        sb=val("INSERT INTO processtap(code,naam,volgorde,niveau) VALUES ('F1202-B','Fictieve stap buiten route',951,'batch') RETURNING id")
        con.execute("INSERT INTO product_stap(product_id,processtap_id,plek) VALUES (%s,%s,(SELECT coalesce(max(plek),0)+1 FROM product_stap WHERE product_id=%s))",(pa,sa,pa))
        f_temp=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1202-TEMP','Temperatuur','procesparameter','°C',1,1) RETURNING id",(sa,))
        f_kg=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1202-KG','Gewicht','gewicht','kg',2,2) RETURNING id",(sa,))
        f_out=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1202-OUT','Elders','procesparameter','°C',1,1) RETURNING id",(sb,))
        def version1202(product,code):
            rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(product,code,pe))
            return val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rid,pe))
        v=version1202(pa,"F1202-MBR"); leeg=version1202(pa,"F1202-LEEG"); vreemd=version1202(pb,"F1202-ANDER")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(val("SELECT session_proof FROM execution_session_login('f1202.pe','fictief-f1202',NULL)"),))
        n=[0]
        def nxt(sql,params):
            r=val(sql,(v,n[0])+params); n[0]+=1; return r
        root=nxt("SELECT recipe_save_element(%s,%s,NULL,NULL,'procedure','P','Procedure',1,true)",())["id"]
        up=nxt("SELECT recipe_save_element(%s,%s,NULL,%s,'unit_procedure','UP','Eenheid',1,true)",(root,))["id"]
        op=nxt("SELECT recipe_save_element(%s,%s,NULL,%s,'operation','OP','Operatie',1,true)",(up,))["id"]
        ph=nxt("SELECT recipe_save_element(%s,%s,NULL,%s,'phase','PH','Mengen',1,true)",(op,))["id"]
        temp=nxt("SELECT recipe_save_parameter(%s,%s,NULL,%s,'TEMP','Temperatuur','decimal','°C','per batch',true,'productie',true,NULL)",(ph,))["id"]
        tekst=nxt("SELECT recipe_save_parameter(%s,%s,NULL,%s,'OPM','Opmerking','text',NULL,'per batch',true,'productie',false,NULL)",(ph,))["id"]
        massa=nxt("SELECT recipe_save_parameter(%s,%s,NULL,%s,'MASSA','Massa','decimal','g','per batch',true,'productie',false,NULL)",(ph,))["id"]
        temp2=nxt("SELECT recipe_save_parameter(%s,%s,NULL,%s,'TEMP2','Tweede temperatuur','decimal','°C','per batch',false,'productie',false,NULL)",(ph,))["id"]
        def d1202(label,sql,params,bevat,state=None):
            con.execute("SAVEPOINT f1202")
            try: faalt(label,sql,params,bevat=bevat,sqlstate=state) if state else faalt(label,sql,params,bevat)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f1202"); con.execute("RELEASE SAVEPOINT f1202")
        def blok1202(code,record):
            con.execute("RESET ROLE")
            try: return val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code=%s AND record_id=%s)",(v,code,record))
            finally: con.execute("SET LOCAL ROLE mes_app")
        check("F6-120-B10 ongekoppelde verplichte receptfase blokkeert vrijgave",blok1202("unbound_required_phase",ph))
        check("F6-120-B10 ongekoppelde verplichte parameter blokkeert vrijgave",blok1202("unbound_required_parameter",temp))
        check("F6-120-B10 optionele parameter blokkeert niet",not blok1202("unbound_required_parameter",temp2))
        d1202("F6-120-B02 parameter vóór receptfase geweigerd","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],temp,f_temp),"Koppel eerst")
        d1202("F6-120-B03 alleen een receptfase (phase) is koppelbaar","SELECT recipe_save_step_binding(%s,%s,NULL,%s,%s)",(v,n[0],op,sa),"foreign key","23503")
        d1202("F6-120-B03 processtap buiten de productroute geweigerd","SELECT recipe_save_step_binding(%s,%s,NULL,%s,%s)",(v,n[0],ph,sb),"hoort niet bij de route")
        d1202("F6-120-B03 andere productscope geweigerd","SELECT recipe_save_step_binding(%s,0,NULL,%s,%s)",(vreemd,ph,sa),"MES-receptbevoegdheid")
        d1202("F6-120-B03 verouderde wijzigingsteller geweigerd","SELECT recipe_save_step_binding(%s,%s,NULL,%s,%s)",(v,n[0]-1,ph,sa),"ondertussen gewijzigd")
        sbind=nxt("SELECT recipe_save_step_binding(%s,%s,NULL,%s,%s)",(ph,sa))
        check("WP5.2b bestaande API legt niveau bij nieuwe binding vast",val("SELECT recipe_execution_bindings_list(%s)",(v,))["step_bindings"][0]["execution_level"]=="batch")

        pbind=nxt("SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(temp,f_temp))
        check("F6-120-B10 gekoppelde fase en parameter blokkeren niet meer",not blok1202("unbound_required_phase",ph) and not blok1202("unbound_required_parameter",temp))
        check("F6-120-B10 niet-registreerbare tekstparameter blijft vrijgave blokkeren",blok1202("unbound_required_parameter",tekst))
        lijst=val("SELECT recipe_execution_bindings_list(%s)",(v,))
        check("F6-120-B04 receptfase gekoppeld met momentopname van de processtap",lijst["step_bindings"]==[{"id":str(sbind["id"]),"procedural_element_id":str(ph),"element_code":"PH","processtap_id":str(sa),"processtap_code":"F1202-A","processtap_naam":"Fictieve mengstap","execution_level":"batch"}],str(lijst["step_bindings"]))
        check("F6-120-B04 parameter gekoppeld met momentopname van de velddefinitie",
              [(b["parameter_code"],b["veld_code"],b["veld_soort"],b["veld_eenheid"],b["veld_decimalen"]) for b in lijst["parameter_bindings"]]==[("TEMP","F1202-TEMP","procesparameter","°C",1)],str(lijst["parameter_bindings"]))
        check("F6-120-B04 wijzigingsteller van de receptrevisie loopt mee (MOC)",lijst["change_no"]==n[0])
        check("F6-120-B04 keuzelijst toont alleen route en velden van het product",
              any(s["code"]=="F1202-A" for s in lijst["route_steps"]) and not any(s["code"]=="F1202-B" for s in lijst["route_steps"])
              and {f["code"] for f in lijst["fields"]}>={"F1202-TEMP","F1202-KG"} and "F1202-OUT" not in {f["code"] for f in lijst["fields"]})
        d1202("F6-120-B05 tekstparameter niet als meetwaarde koppelbaar","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],tekst,f_kg),"niet ondersteund")
        d1202("F6-120-B05 afwijkende eenheid geweigerd","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],massa,f_kg),"wijkt af")
        d1202("F6-120-B05 veld van een andere processtap geweigerd","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],temp,f_out),"hoort niet bij de processtap")
        d1202("F6-120-B05 één veld per receptfase","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],temp2,f_temp),"al gekoppeld binnen deze receptfase","23505")
        d1202("F6-120-B05 één koppeling per parameter","SELECT recipe_save_parameter_binding(%s,%s,NULL,%s,%s)",(v,n[0],temp,f_temp),"al gekoppeld binnen deze receptfase","23505")
        # D185 (0292): per meetveld een bewuste keuze.
        state185=lambda f: {x["veld_id"]:x["state"] for x in val("SELECT recipe_execution_bindings_list(%s)",(v,))["field_limits"]}[str(f)]
        set185="SELECT recipe_set_field_limit(%s,%s,%s,%s,%s,%s,%s,%s,%s)"
        con.execute("RESET ROLE")
        con.execute("UPDATE veld SET grens_min=5,grens_max=9 WHERE id=%s",(f_temp,))
        con.execute("INSERT INTO veld_product(veld_id,product_id,grens_min,grens_max,tolerantie,tolerantie_soort) VALUES (%s,%s,6,8,NULL,'absoluut')",(f_temp,pa))
        shape185="no_limit_reason" in val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_parameter"][0]
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SAVEPOINT f185")
        check("D185 stapgrens is alleen een voorstel: veld zonder keuze blokkeert vrijgave",state185(f_temp)=="missing" and state185(f_kg)=="missing" and blok1202("field_limit_missing",sbind["id"]))
        d1202("D185 geen grens vraagt een reden",set185,(v,n[0],ph,f_temp,"none",None,None,None,"  "),"waarom dit meetveld geen grens","23514")
        d1202("D185 eigen grens vraagt een getal",set185,(v,n[0],ph,f_temp,"own",None,None,"fixed",None),"ondergrens","23514")
        d1202("D185 eigen grens vraagt vast of meeschalend",set185,(v,n[0],ph,f_temp,"own",1,2,None,None),"meeschaalt","22023")
        d1202("D185 onbekende keuze geweigerd",set185,(v,n[0],ph,f_temp,None,1,2,"fixed",None),"Kies stapgrens","22023")
        d1202("D185 veld van een andere stap geweigerd",set185,(v,n[0],ph,f_out,"none",None,None,None,"Fictief"),"hoort niet bij","23514")
        d1202("D185 verouderde wijzigingsteller geweigerd",set185,(v,n[0]-1,ph,f_temp,"step",None,None,None,None),"ondertussen gewijzigd","40001")
        d1202("D185 zonder stapgrens niets over te nemen",set185,(v,n[0],ph,f_kg,"step",None,None,None,None),"geen stapgrens","23514")
        d1202("D185 andere productscope geweigerd",set185,(vreemd,0,ph,f_temp,"none",None,None,None,"Fictief"),"MES-receptbevoegdheid","42501")
        keep185=n[0]
        nxt("SELECT recipe_set_field_limit(%s,%s,%s,%s,'none',NULL,NULL,NULL,'Fictieve reden')",(ph,f_temp))
        check("D185 bewust geen grens met reden vastgelegd",state185(f_temp)=="stated_none")
        con.execute("RESET ROLE")
        check("D185 reden in momentopname; zonder reden houdt die haar oude vorm",not shape185 and
              [p_.get("no_limit_reason") for p_ in val("SELECT recipe_review_snapshot(%s)",(v,))["recipe_parameter"] if p_["id"]==str(temp)]==["Fictieve reden"])
        con.execute("SET LOCAL ROLE mes_app")
        d1202("D185 meeschalen vraagt een referentieformule",set185,(v,n[0],ph,f_kg,"own",380,440,"linear",None),"referentieformule")
        nxt("SELECT recipe_save_formula(%s,%s,NULL,400,'kg',NULL)",())
        made185=nxt("SELECT recipe_set_field_limit(%s,%s,%s,%s,'own',380,440,'linear',NULL)",(ph,f_kg))["id"]
        nxt("SELECT recipe_set_field_limit(%s,%s,%s,%s,'step',NULL,NULL,NULL,NULL)",(ph,f_temp))
        limits185=val("SELECT recipe_content_list(%s)",(v,))
        by185={l["parameter_id"]:(l["category"],l["lower_value"],l["upper_value"],l["scaling"]) for l in limits185["parameter_limits"]}
        check("D185 stapgrens overgenomen als receptgrens (productgrens gaat voor), reden vervalt",by185[str(temp)]==("process_limit",6,8,"fixed")
              and [p_["no_limit_reason"] for p_ in limits185["parameters"] if p_["id"]==str(temp)]==[None] and state185(f_temp)=="limit",str(by185))
        check("D185 eigen meeschalende grens maakt parameter en koppeling in één keer",by185[str(made185)]==("process_limit",380,440,"linear") and state185(f_kg)=="limit"
              and any(b_["veld_id"]==str(f_kg) and b_["parameter_id"]==str(made185) for b_ in val("SELECT recipe_execution_bindings_list(%s)",(v,))["parameter_bindings"]))
        check("D185 alle keuzes gemaakt: geen blokkade meer",not blok1202("field_limit_missing",sbind["id"]))
        d1202("D185 geen grens naast een bestaande grens geweigerd",set185,(v,n[0],ph,f_temp,"none",None,None,None,"Fictief"),"al een grens","23514")
        con.execute("ROLLBACK TO SAVEPOINT f185"); con.execute("RELEASE SAVEPOINT f185"); n[0]=keep185
        d1202("F6-120-B06 receptfase met parameterkoppeling niet los te koppelen","SELECT recipe_delete_step_binding(%s,%s,%s)",(v,n[0],sbind["id"]),"Verwijder eerst")
        d1202("F6-120-B06 geen directe schrijftoegang","DELETE FROM recipe_step_binding WHERE false",(),"permission denied")
        con.execute("SAVEPOINT f1202w")
        weg=val("SELECT recipe_delete_parameter_binding(%s,%s,%s)",(v,n[0],pbind["id"]))
        check("F6-120-B06 parameterkoppeling verwijderbaar in concept, teller loopt mee",weg==n[0]+1)
        check("F6-120-B06 daarna receptfase los te koppelen",val("SELECT recipe_delete_step_binding(%s,%s,%s)",(v,weg,sbind["id"]))==weg+1)
        con.execute("ROLLBACK TO SAVEPOINT f1202w"); con.execute("RELEASE SAVEPOINT f1202w")
        con.execute("RESET ROLE")
        rows=[r[0] for r in con.execute("SELECT entity FROM recipe_comparison_rows(%s) WHERE area='execution' ORDER BY entity",(v,)).fetchall()]
        check("F6-120-B07 koppelingen zichtbaar in de MOC-vergelijking",rows==["recipe_parameter_binding","recipe_step_binding"],str(rows))
        snap=val("SELECT recipe_review_snapshot(%s)",(v,))
        check("F6-120-B07 koppelingen in de beoordelingsmomentopname (exacte inhoud)",len(snap["recipe_step_binding"])==1 and len(snap["recipe_parameter_binding"])==1)
        check("F6-120-B07 revisie zonder koppeling: momentopname ongewijzigd van vorm",not any(k in val("SELECT recipe_review_snapshot(%s)",(leeg,)) for k in ("recipe_step_binding","recipe_parameter_binding")))
        check("F6-120-B08 koppelingen persoonlijk geaudit",val("SELECT count(*) FROM config_log WHERE tabel IN ('recipe_step_binding','recipe_parameter_binding') AND actor_user_id=%s AND actor_origin='personal'",(pe,))==2)
        con.execute("UPDATE veld SET eenheid='K' WHERE id=%s",(f_temp,))
        check("F6-120-B09 latere wijziging van de velddefinitie verandert de momentopname niet",
              val("SELECT veld_eenheid FROM recipe_parameter_binding WHERE id=%s",(pbind["id"],))=="°C")
        check("F6-120-B11 gewijzigde velddefinitie blokkeert vrijgave tot opnieuw gekoppeld",
              val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='binding_field_changed' AND record_id=%s)",(v,pbind["id"])))
        con.execute("UPDATE processtap SET naam='Hernoemde stap' WHERE id=%s",(sa,))
        check("F6-120-B11 gewijzigde processtap blokkeert vrijgave tot opnieuw gekoppeld",
              val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='binding_step_changed' AND record_id=%s)",(v,sbind["id"])))
        con.execute("UPDATE processtap SET actief=false WHERE id=%s",(sa,))
        check("F6-120-B11 processtap niet meer in actieve route blokkeert vrijgave",
              val("SELECT EXISTS(SELECT 1 FROM recipe_release_blockers(%s) WHERE code='binding_step_not_in_route' AND record_id=%s)",(v,sbind["id"])))
        check("F6-120-B09 conceptbewaking ook op koppelingen",val("SELECT count(*) FROM pg_trigger WHERE tgname IN ('recipe_step_binding_00_lifecycle','recipe_parameter_binding_00_lifecycle')")==2)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#120.3 (0175): Control Recipe bij werkvrijgave, vaste en lineaire omrekening (D124/C1, C3)")
    check("F6-120-C06 leesinterface Control Recipe voor de app",val("SELECT has_function_privilege('mes_app','fabriek.control_recipe_read(uuid)','EXECUTE')"))
    for signature in ("control_recipe_derive(uuid,uuid,uuid)","control_recipe_blockers(uuid)","control_recipe_scale(numeric,text,numeric,numeric)"):
        check("F6-120-C06 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("control_recipe","control_recipe_revision","control_recipe_parameter_limit","control_recipe_material"):
        for privilege in ("SELECT","INSERT","UPDATE","DELETE"):
            check("F6-120-C06 geen directe "+privilege+" "+table,not val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,privilege)))
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        stap,stapcode=one("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",(w_prod,))
        veld_t=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1203-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap,stap))
        con.execute("SET LOCAL session_replication_role = replica")
        mcls=val("INSERT INTO material_class(code,name) VALUES ('F1203-MC','Fictieve grondstofklasse') RETURNING id")
        mdef=val("INSERT INTO material_definition(code) VALUES ('F1203-GRONDSTOF') RETURNING id")
        mver=val("INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by,measurement_unit_id) VALUES (%s,1,'Fictieve grondstof',%s,'kg',%s,%s) RETURNING id",(mdef,mcls,owner,w_kg))
        def released1203(code):
            rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,%s,%s) RETURNING id",(w_prod,code,owner))
            ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec,owner))
            root=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
            up=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,root))
            op=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,up))
            ph=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'operation','phase','PH','Mengen',1) RETURNING id",(ver,op))
            form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(ver,w_kg))
            con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
            temp=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'TEMP','Temperatuur','decimal','°C','per batch',true,'productie',true) RETURNING id",(ver,ph))
            dos=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id) VALUES (%s,%s,'DOS','Dosering','decimal','kg','per batch',false,'productie',false,%s) RETURNING id",(ver,ph,w_kg))
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES (%s,%s,'decimal','target',80,'fixed')",(ver,temp))
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal','process_limit',70,90,'fixed')",(ver,temp))
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES (%s,%s,'decimal','target',50,'linear')",(ver,dos))
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal','process_limit',45,55,'linear')",(ver,dos))
            con.execute("INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id) VALUES (%s,%s,%s,%s,'M1','input',333.333333,'kg','linear',%s)",(ver,form,ph,mver,w_kg))
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) SELECT %s,%s,s.id,s.code,s.naam FROM processtap s WHERE s.id=%s",(ver,ph,stap))
            con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                           SELECT %s,%s,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM veld f WHERE f.id=%s""",(ver,temp,veld_t))
            rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
            return ver,rel,temp
        ver3,rel3,temp3=released1203("F1203-MBR")
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        o=val("SELECT planning_order_create(%s,6000,%s,'2027-11-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel3))["id"]
        jc=[val("SELECT planning_job_create(%s,%s,%s,%s,%s,%s,%s)",(wr,rel3,q,w_kg,f"2027-11-0{i+1} 06:00+01",f"2027-11-0{i+1} 14:00+01",i+1))["id"] for i,q in enumerate(("1500","1000","1000"))]
        bind1174("supervisor")
        req=val("SELECT gen_random_uuid()")
        pv=val("SELECT work_release_preview(%s::uuid[])",([jc[0]],))
        check("F6-120-C00 controle vooraf: afleidbaar recept zonder blokkade",pv["items"][0]["releasable"],str(pv))
        out=val("SELECT work_release_confirmed(%s,%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(req,[jc[0]],[jc[0]]))
        nr=out["items"][0]["batchnummer"]
        cr=val("SELECT control_recipe_read(%s)",(jc[0],))
        r1=cr["revisions"][0] if cr["revisions"] else {}
        check("F6-120-C01 Control Recipe bij werkvrijgave met batchnummer, één revisie als vrijgavebaseline",
              cr["control_recipe"]["code"]=="CR-"+nr and len(cr["revisions"])==1 and r1["revision"]==1 and r1["baseline"]=="release",str(cr)[:300])
        check("F6-120-C01 baseline legt MBR-revisie, geplande en referentiehoeveelheid en afrondingsregel vast",
              r1["recipe_version_id"]==str(ver3) and r1["planned_quantity"]=="1500" and r1["reference_quantity"]=="1000" and r1["unit"]=="kg"
              and r1["rounding"]=="linear_round_half_away_from_zero_6")
        lim={(p["code"],l["category"]):l for p in r1["parameters"] for l in p["limits"]}
        check("F6-120-C02 vaste doelwaarde en procesgrens ongewijzigd",lim[("TEMP","target")]["target_value"]=="80" and (lim[("TEMP","process_limit")]["lower_value"],lim[("TEMP","process_limit")]["upper_value"])==("70","90"))
        check("F6-120-C02 lineaire doelwaarde exact omgerekend, bronwaarde behouden",lim[("DOS","target")]["target_value"]=="75.000000" and lim[("DOS","target")]["source_target"]=="50",str(lim[("DOS","target")]))
        check("D185 meeschalende grens volgt de batchgrootte (45-55 bij 1000 kg wordt 67,5-82,5 bij 1500 kg)",
              [float(lim[("DOS","process_limit")][k_]) for k_ in ("lower_value","upper_value")]==[67.5,82.5],str(lim[("DOS","process_limit")]))
        mat=r1["materials"][0]
        check("F6-120-C02 lineaire materiaalhoeveelheid afgerond volgens vastgelegde regel",(mat["source_quantity"],mat["quantity"])==("333.333333","500.000000"),str(mat))
        check("F6-120-C03 receptfase met processtap en parameter met invoerveld in de Control Recipe",
              [(s_["element_code"],s_["required"],s_["processtap_code"]) for s_ in r1["steps"]]==[("PH",True,stapcode)]
              and {p["code"]:p["veld_code"] for p in r1["parameters"]}=={"TEMP":"F1203-TEMP","DOS":None})
        again=val("SELECT work_release_confirmed(%s,%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(req,[jc[0]],[jc[0]]))
        check("F6-120-C07 herhaald verzoek: geen tweede revisie of batch",again["status"]=="replayed" and len(val("SELECT control_recipe_read(%s)",(jc[0],))["revisions"])==1)
        con.execute("SELECT work_release_revoke_confirmed(%s,1,'Fictief herplannen','fictief-f119')",(jc[0],))
        bind1174("planner")
        con.execute("SELECT planning_job_update(%s,2,%s,2000,%s,'2027-11-01 06:00+01','2027-11-01 14:00+01',1)",(jc[0],rel3,w_kg))
        bind1174("supervisor")
        out2=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([jc[0]],[jc[0]]))
        cr2=val("SELECT control_recipe_read(%s)",(jc[0],))
        lim2={(p["code"],l["category"]):l["target_value"] for r in cr2["revisions"] for p in r["parameters"] for l in p["limits"] if r["revision"]==2}
        check("F6-120-C08 hervrijgave: nieuwe revisie met nieuwe omrekening, zelfde batchnummer",out2["items"][0]["batchnummer"]==nr and len(cr2["revisions"])==2
              and cr2["revisions"][1]["planned_quantity"]=="2000" and lim2[("DOS","target")]=="100.000000")
        check("F6-120-C08 oorspronkelijke vrijgavebaseline ongewijzigd",cr2["revisions"][0]==r1)
        con.execute("RESET ROLE")
        con.execute("SAVEPOINT f1203")
        faalt("F6-120-C05 baseline onveranderlijk","UPDATE control_recipe_parameter_limit SET target_value=1 WHERE parameter_id IN (SELECT id FROM control_recipe_parameter WHERE revision_id=%s)",(r1["id"],),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1203")
        faalt("F6-120-C05 baseline niet verwijderbaar","DELETE FROM control_recipe_revision WHERE id=%s",(r1["id"],),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1203")
        # Nieuwe MBR-revisie (andere receptidentiteit) verandert bestaande Control Recipes niet.
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE recipe_parameter_limit SET target_value=99 WHERE parameter_id=%s AND category='target'",(temp3,))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        cr3=val("SELECT control_recipe_read(%s)",(jc[0],))
        check("F6-120-C09 latere wijziging van receptbron verandert bestaande Control Recipe niet",cr3["revisions"]==cr2["revisions"])
        con.execute("RESET ROLE")
        # D186/K2 (0293): uitgegeven werk van een latere dag naar voren halen binnen de lopende dienst.
        con.execute("SAVEPOINT d186")
        adv="SELECT work_advance_confirmed(%s,%s,%s,%s,%s)"
        b186,n186=one("SELECT b.batchnummer,j.change_no FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.id=%s",(jc[0],))
        queue=lambda: val("SELECT count(*) FROM werkvoorraad(%s) WHERE nummer=%s",(stapcode,b186))
        new=lambda: str(val("SELECT gen_random_uuid()"))
        def d186(who,label,args,contains,state):
            con.execute("SET LOCAL ROLE mes_app"); bind1174(who); con.execute("SAVEPOINT d186x")
            try: faalt(label,adv,args,contains,state)
            finally: con.execute("ROLLBACK TO SAVEPOINT d186x"); con.execute("RELEASE SAVEPOINT d186x"); con.execute("RESET ROLE")
        def go186(args,who="supervisor"):
            con.execute("SET LOCAL ROLE mes_app"); bind1174(who)
            try: return val(adv,args)
            finally: con.execute("RESET ROLE")
        check("D186 werk van een latere dag staat niet in de werkvoorraad",queue()==0)
        d186("planner","D186 de planner haalt geen werk naar voren",(new(),jc[0],n186,"Fictief","fictief-f119"),"ploegleider","42501")
        d186("supervisor","D186 naar voren halen vraagt een reden",(new(),jc[0],n186," ","fictief-f119"),"reden","23514")
        d186("supervisor","D186 verouderde stand geweigerd",(new(),jc[0],n186-1,"Fictief","fictief-f119"),"ondertussen gewijzigd","40001")
        check("D186 verkeerd wachtwoord: geen besluit",go186((new(),jc[0],n186,"Fictief","fout"))=={"status":"denied"} and val("SELECT count(*) FROM job_order_advance")==0)
        check("D186 nog niet uitgegeven werk blijft bij de planner",go186((new(),jc[1],val("SELECT change_no FROM job_order WHERE id=%s",(jc[1],)),"Fictief","fictief-f119"))=={"status":"blocked","blockers":["not_dispatched"]})
        con.execute("SAVEPOINT d186b"); con.execute("UPDATE ploeg SET actief=false")
        d186("supervisor","D186 zonder lopende dienst geweigerd",(new(),jc[0],n186,"Fictief","fictief-f119"),"geen dienst","55000")
        con.execute("ROLLBACK TO SAVEPOINT d186b")
        con.execute("UPDATE veld SET eenheid='K' WHERE id=%s",(veld_t,))
        check("D186 actuele hercontrole: gewijzigd invoerveld blokkeert",go186((new(),jc[0],n186,"Fictief","fictief-f119"))["blockers"]==["binding_field_changed"])
        con.execute("ROLLBACK TO SAVEPOINT d186b")
        plan186="SELECT j.planned_start,j.planned_end,j.status,j.change_no,b.geplande_dag,(SELECT count(*) FROM job_dispatch d WHERE d.job_order_id=j.id),(SELECT count(*) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.job_order_id=j.id) FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.id=%s"
        before186=one(plan186,(jc[0],)); request186=new()
        r186=go186((request186,jc[0],n186,"Fictief: lijn staat leeg","fictief-f119"))
        check("D186 naar voren gehaald tot het eind van de lopende dienst",r186["status"]=="advanced"
              and val("SELECT a.valid_until=(SELECT eind_op FROM ploeg_van(now())) FROM job_order_advance a WHERE a.id=%s",(request186,)),str(r186))
        check("D186 plan, uitgifte en Control Recipe ongewijzigd",one(plan186,(jc[0],))==before186)
        check("D186 daarna staat het werk klaar in de eerste stap",queue()==1)
        con.execute("SAVEPOINT d186p")
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(u1174["supervisor"],))
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        pack186=[x_["ready_steps"] for x_ in val("SELECT production_execution_package()")["batches"] if x_["batchnummer"]==b186]
        con.execute("RESET ROLE")
        check("D186 zonder verbinding niet te starten: niet als startklaar in het werkpakket",pack186==[[]],str(pack186))
        con.execute("ROLLBACK TO SAVEPOINT d186p")
        check("D186 herhaald verzoek: geen tweede besluit",go186((request186,jc[0],n186,"Fictief","fictief-f119"))["status"]=="replayed" and val("SELECT count(*) FROM job_order_advance")==1)
        d186("supervisor","D186 verzoek-ID niet voor ander werk",(request186,jc[1],0,"Fictief","fictief-f119"),"ander besluit","23505")
        check("D186 planner en productieleiding krijgen een melding met product",one("SELECT voor_rollen,product_id,batchnummer FROM melding WHERE bron_id=%s",(request186,))==(["planner","productiemanager"],w_prod,b186))
        check("D186 besluit persoonlijk vastgelegd",val("SELECT count(*) FROM config_log WHERE tabel='job_order_advance' AND record_id=%s AND actor_origin='personal' AND actor_user_id=%s",(request186,u1174["supervisor"]))==1)
        con.execute("SAVEPOINT d186c")
        faalt("D186 besluit is niet te wijzigen","UPDATE job_order_advance SET reason='x' WHERE id=%s",(request186,),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT d186c")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE job_order_advance SET advanced_at=now()-interval '9 hours',valid_until=now()-interval '1 second' WHERE id=%s",(request186,))
        con.execute("SET LOCAL session_replication_role = origin")
        check("D186 na het eind van de dienst staat het werk weer op zijn eigen dag",queue()==0)
        con.execute("ROLLBACK TO SAVEPOINT d186c")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        val("SELECT work_release_revoke_confirmed(%s,%s,'Fictief','fictief-f119')",(jc[0],n186)); con.execute("RESET ROLE")
        check("D186 uitgifte ingetrokken: het besluit vervalt",queue()==0)
        con.execute("ROLLBACK TO SAVEPOINT d186")
        check("D186 app heeft geen directe toegang tot de besluiten",not any(val("SELECT has_table_privilege('mes_app','fabriek.job_order_advance',%s)",(x_,)) for x_ in ("SELECT","INSERT","UPDATE","DELETE"))
              and not val("SELECT has_function_privilege('mes_app','fabriek.work_advance_findings(uuid)','EXECUTE')"))
        # D186/K6: een recht op één product geeft alleen meldingen van dat product.
        scoped186=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('d186.kwaliteit','pending',wachtwoord_hash('fictief')) RETURNING id")
        other186=val("SELECT id FROM product WHERE id<>%s LIMIT 1",(w_prod,))
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'quality_approver',%s)",(scoped186,w_prod))
        permits186=lambda roles,product: val("SELECT notification_permits(%s,%s,%s)",(scoped186,roles,product))
        check("D186 melding op recht én product",permits186(["kwaliteit"],w_prod) and not permits186(["kwaliteit"],other186) and not permits186(["kwaliteit"],None) and not permits186(["planner"],w_prod)
              and val("SELECT notification_reader(%s)",(scoped186,)))
        con.execute("ROLLBACK TO SAVEPOINT d186"); con.execute("RELEASE SAVEPOINT d186")
        # Blokkades: niet-ondersteunde rekenregel, ontbrekende referentie en gewijzigde veldkoppeling.
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES (%s,'F1203-RULE','Fictief','parameter_dependent',%s,'Fictief','Fictief')",(ver3,w_kg))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([jc[1]],))
        check("F6-120-C10 niet-ondersteunde rekenregel blokkeert werkvrijgave",not pv["items"][0]["releasable"] and "control_recipe_unsupported_scaling" in pv["items"][0]["blockers"],str(pv))
        con.execute("SAVEPOINT f1203b")
        faalt("F6-120-C10 vrijgave zonder afleidbare Control Recipe geweigerd","SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([jc[1]],[jc[1]]),"","40001")
        con.execute("ROLLBACK TO SAVEPOINT f1203b")
        check("F6-120-C10 geen batch of Control Recipe na geweigerde vrijgave",val("SELECT control_recipe_read(%s)",(jc[1],))["control_recipe"] is None)
        con.execute("RESET ROLE")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("DELETE FROM recipe_scaling_rule WHERE recipe_version_id=%s",(ver3,))
        con.execute("UPDATE veld SET eenheid='K' WHERE id=%s",(veld_t,))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([jc[1]],))
        check("F6-120-C11 gewijzigde velddefinitie blokkeert nieuwe werkvrijgave",pv["items"][0]["blockers"]==["control_recipe_binding_invalid"],str(pv))
        con.execute("RESET ROLE")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE veld SET eenheid='°C' WHERE id=%s",(veld_t,))
        con.execute("DELETE FROM recipe_material_requirement WHERE recipe_version_id=%s",(ver3,))
        con.execute("DELETE FROM recipe_formula WHERE recipe_version_id=%s",(ver3,))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        pv=val("SELECT work_release_preview(%s::uuid[])",([jc[1]],))
        check("F6-120-C11 ontbrekende referentiehoeveelheid blokkeert (geen terugval)","control_recipe_no_reference" in pv["items"][0]["blockers"],str(pv))
        bind1174("sysadmin")
        con.execute("SAVEPOINT f1203c")
        faalt("F6-120-C12 Control Recipe niet zichtbaar zonder planningsinzage","SELECT control_recipe_read(%s)",(jc[0],),"planningsinzage","42501")
        con.execute("ROLLBACK TO SAVEPOINT f1203c")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#120.4 (0176): startbaseline, revisiekoppeling en kwalificatie bij uitvoering (D124/C1, C6)")
    for signature in ("control_recipe_start_baseline(uuid,uuid)","control_recipe_start_findings(uuid)","control_recipe_execution_guard()","control_recipe_current_revision(uuid)"):
        check("F6-120-D00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("control_recipe_execution_link","control_recipe_qualification_check"):
        check("F6-120-D00 geen directe schrijftoegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,pr)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        stap,stapcode=one("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",(w_prod,))
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        veld_d=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1204-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap,stap))
        con.execute("INSERT INTO qualification(code,description) VALUES ('f1204_mengen','Fictieve mengtraining')")
        gebruikers={}
        for naam in ("op_ok","op_ander","op_geen","op_verlopen","op_ingetrokken"):
            gid=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f1204')) RETURNING id",("f1204."+naam,))
            oid=val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES (%s,true,%s) RETURNING id",("F1204 "+naam,gid))
            gebruikers[naam]=(gid,oid)
        zonder=val("INSERT INTO operator(naam,actief) VALUES ('F1204 zonder account',true) RETURNING id")
        con.execute("SET LOCAL session_replication_role = replica")
        for naam,vu,rv in (("op_ok",None,None),("op_ander",None,None),("op_verlopen","now()-interval '1 day'",None),("op_ingetrokken",None,"now()-interval '1 hour'")):
            con.execute(f"INSERT INTO personnel_qualification(user_id,qualification_code,valid_from,valid_until,revoked_at) VALUES (%s,'f1204_mengen',now()-interval '30 days',{vu or 'NULL'},{rv or 'NULL'})",(gebruikers[naam][0],))
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F1204-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec,owner))
        root=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        up=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,root))
        op_=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,up))
        ph=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'operation','phase','PH','Mengen',1) RETURNING id",(ver,op_))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        temp=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'TEMP','Temperatuur','decimal','°C','per batch',true,'productie',true) RETURNING id",(ver,ph))
        con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES (%s,%s,'decimal','target',80,'fixed')",(ver,temp))
        preq=val("INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,qualification_description,required_count) VALUES (%s,%s,'MENGER','f1204_mengen','Fictieve mengtraining',1) RETURNING id",(ver,ph))
        con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) SELECT %s,%s,s.id,s.code,s.naam FROM processtap s WHERE s.id=%s",(ver,ph,stap))
        # D130/L1: een batch volgt de gekoppelde stappen van zijn Control Recipe; tweede (facultatieve) fase in de tweede routestap.
        ph2=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required) VALUES (%s,%s,'operation','phase','PH2','Persen',2,false) RETURNING id",(ver,op_))
        con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) SELECT %s,%s,s.id,s.code,s.naam FROM processtap s WHERE s.id=(SELECT r.processtap_id FROM route(%s) r JOIN processtap x ON x.id=r.processtap_id WHERE x.niveau='batch' ORDER BY r.plek OFFSET 1 LIMIT 1)",(ver,ph2,w_prod))
        con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                       SELECT %s,%s,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM veld f WHERE f.id=%s""",(ver,temp,veld_d))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        con.execute("SET LOCAL ROLE mes_app"); bind1174("planner")
        o=val("SELECT planning_order_create(%s,8000,%s,'2027-12-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel))["id"]
        jd=[val("SELECT planning_job_create(%s,%s,1000,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(4)]
        for j_ in jd:  # geplande persoon (personeelsplanning is vrijgavevoorwaarde, fase 5)
            con.execute("SELECT planning_job_assign_personnel(%s,0,%s,%s)",(j_,preq,gebruikers["op_ok"][0]))
        bind1174("supervisor")
        val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jd,jd))
        con.execute("RESET ROLE")
        batch=lambda j: val("SELECT batch_id FROM job_order WHERE id=%s",(j,))
        def start1204(j,operator,label=None,bevat="",state=None):
            sql="INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id"
            if label is None: return val(sql,(stap,batch(j),pc,operator))
            con.execute("SAVEPOINT f1204")
            try: faalt(label,sql,(stap,batch(j),pc,operator),bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f1204"); con.execute("RELEASE SAVEPOINT f1204")
        start1204(jd[1],gebruikers["op_geen"][1],"F6-120-D05 operator zonder vereiste kwalificatie geblokkeerd","Geen geldige kwalificatie","42501")
        start1204(jd[1],gebruikers["op_verlopen"][1],"F6-120-D06 verlopen kwalificatie geblokkeerd","Geen geldige kwalificatie","42501")
        start1204(jd[1],gebruikers["op_ingetrokken"][1],"F6-120-D06 ingetrokken kwalificatie geblokkeerd","Geen geldige kwalificatie","42501")
        start1204(jd[1],zonder,"F6-120-D11 uitvoerder niet vast te stellen geblokkeerd","niet worden vastgesteld","42501")
        check("F6-120-D05 geweigerde start laat batch gepland en maakt geen startbaseline",
              val("SELECT status FROM batch WHERE id=%s",(batch(jd[1]),))=="gepland" and val("SELECT count(*) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.job_order_id=%s",(jd[1],))==1)
        reg=start1204(jd[0],gebruikers["op_ok"][1])
        revs=one("SELECT array_agg(r.baseline ORDER BY r.revision) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.job_order_id=%s",(jd[0],))[0]
        check("F6-120-D01 batchstart legt onveranderlijke startbaseline vast naast de vrijgavebaseline",revs==["release","start"],str(revs))
        con.execute("SET LOCAL ROLE mes_app"); bind1174("supervisor")
        crd=val("SELECT control_recipe_read(%s)",(jd[0],))
        con.execute("RESET ROLE")
        strip=lambda r: {k:v for k,v in r.items() if k not in ("id","revision","baseline","job_dispatch_id","created_at","created_by_name")}
        check("F6-120-D01 startbaseline inhoudelijk gelijk aan de vrijgavebaseline",strip(crd["revisions"][0])==strip(crd["revisions"][1]))
        check("F6-120-D01 startbaseline persoonlijk vastgelegd",crd["revisions"][1]["created_by_name"]=="f119.supervisor")
        check("F6-120-D02 stapregistratie gekoppeld aan de startbaseline",
              val("SELECT r.baseline FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(reg,))=="start")
        planned=val("SELECT cardinality(planned_user_ids) FROM control_recipe_personnel_requirement p JOIN control_recipe_revision r ON r.id=p.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.job_order_id=%s AND r.revision=1",(jd[0],))
        check("F6-120-D03 gekwalificeerde operator: kwalificatietoets vastgelegd met gebruikte kwalificatie",
              one("SELECT result,action,performer_id FROM control_recipe_qualification_check WHERE stapregistratie_id=%s",(reg,))==("qualified","start",gebruikers["op_ok"][0]) and planned==1)
        reg2=start1204(jd[2],gebruikers["op_ander"][1])
        check("F6-120-D04 andere gekwalificeerde operator dan gepland toegestaan, afwijking vastgelegd",
              val("SELECT result FROM control_recipe_qualification_check WHERE stapregistratie_id=%s",(reg2,))=="qualified_not_planned")
        con.execute("SAVEPOINT f1204c")
        faalt("F6-120-D08 afronding door ongekwalificeerde andere persoon geblokkeerd","UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(gebruikers["op_geen"][1],reg),"Geen geldige kwalificatie","42501")
        con.execute("ROLLBACK TO SAVEPOINT f1204c"); con.execute("RELEASE SAVEPOINT f1204c")
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(gebruikers["op_ander"][1],reg))
        check("F6-120-D08 persoonswisseling bij afronding opnieuw getoetst",
              one("SELECT action,performer_id FROM control_recipe_qualification_check WHERE stapregistratie_id=%s AND action='complete'",(reg,))==("complete",gebruikers["op_ander"][0]))
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE personnel_qualification SET revoked_at=now() WHERE user_id=%s",(gebruikers["op_ok"][0],))
        con.execute("SET LOCAL session_replication_role = origin")
        check("F6-120-D07 later ingetrokken kwalificatie maakt eerdere handeling niet ongeldig",
              val("SELECT count(*) FROM control_recipe_qualification_check WHERE stapregistratie_id=%s AND action='start'",(reg,))==1)
        con.execute("SAVEPOINT f1204d")
        faalt("F6-120-D07 kwalificatietoets onveranderlijk","DELETE FROM control_recipe_qualification_check WHERE stapregistratie_id=%s",(reg,),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1204d"); con.execute("RELEASE SAVEPOINT f1204d")
        con.execute("UPDATE veld SET decimalen=3 WHERE id=%s",(veld_d,))
        start1204(jd[1],gebruikers["op_ander"][1],"F6-120-D09 gewijzigde velddefinitie na vrijgave blokkeert de start","binding_field_changed","55000")
        stap2=val("SELECT s.id FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek OFFSET 1 LIMIT 1",(w_prod,))
        reg3=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(stap2,batch(jd[0]),pc,gebruikers["op_ander"][1]))
        check("F6-120-D10 volgende registratie op gestarte batch: geen nieuwe baseline, gekoppeld aan geldende revisie",
              val("SELECT count(*) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.job_order_id=%s",(jd[0],))==2
              and val("SELECT r.baseline FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(reg3,))=="start")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#120.5 (0177): conflictproces voor geweigerde offline invoer (D124/C4)")
    for signature in ("execution_input_case_record(uuid,uuid,uuid,text,integer,text,jsonb,text,text,text,text)","execution_input_case_list(boolean)","execution_input_case_resolve_confirmed(uuid,text,text,text)"):
        check("F6-120-E00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    held="held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid)"
    check("D166 uitzondering alleen via de smalle app-interface",val("SELECT has_function_privilege('mes_app',%s,'EXECUTE') AND NOT EXISTS (SELECT 1 FROM aclexplode((SELECT proacl FROM pg_proc WHERE oid=%s::regprocedure)) a WHERE a.grantee=0)",("fabriek."+held,"fabriek."+held)))
    decide="lot_contract_equipment_decide(uuid,uuid,text,text,uuid[],timestamptz,uuid,uuid)"; select_="lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid)"
    check("D165 middel kiezen alleen via de functie met een vaste uitslag",val("SELECT has_function_privilege('mes_app',%s,'EXECUTE') AND NOT has_function_privilege('mes_app',%s,'EXECUTE')",(decide,select_)))
    report_fns=("lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid)","lot_contract_equipment_reports(uuid)")
    check("D172 gebruikt middel melden en lezen via de smalle app-interface",all(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE') AND NOT EXISTS (SELECT 1 FROM aclexplode((SELECT proacl FROM pg_proc WHERE oid=%s::regprocedure)) a WHERE a.grantee=0)",("fabriek."+f,"fabriek."+f)) for f in report_fns))
    check("D172 akkoord alleen via de afsluitfunctie (vier ogen, wachtwoord)",not val("SELECT has_function_privilege('mes_app','fabriek.lot_contract_equipment_report_accept(uuid,uuid)','EXECUTE')"))
    check("D173 blokkadetoets met ontvangstmoment niet voor de app of iedereen",not val("SELECT has_function_privilege('mes_app','fabriek.lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz)','EXECUTE')")
          and not val("SELECT EXISTS (SELECT 1 FROM aclexplode((SELECT proacl FROM pg_proc WHERE oid='fabriek.lot_contract_equipment_blocked_at(uuid,uuid,timestamptz,timestamptz)'::regprocedure)) a WHERE a.grantee=0)"))
    # G-178-B2 T04: de hele aanroep, met functienaam en alle invoerwaarden, ongeacht witruimte.
    accept_src="".join(val("SELECT prosrc FROM pg_proc WHERE oid='fabriek.lot_contract_equipment_report_accept(uuid,uuid)'::regprocedure").split())
    check("D173 Akkoord geeft het ontvangstmoment mee aan de blokkadetoets",
          "lot_contract_equipment_blocked_at(x.registration_id,x.equipment_id,CASEWHENx.problem='time'THENNULLELSEx.device_atEND,x.recorded_at)" in accept_src)
    check("D172 geen directe toegang tot middelmeldingen",not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_contract_equipment_report',%s)",(pr,)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    check("D165 geen directe toegang tot vastgelegde weigeringen",not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_contract_equipment_refusal',%s)",(pr,)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    check("F6-120-E00 geen directe tabeltoegang offline invoerzaken",not any(val("SELECT has_table_privilege('mes_app','fabriek.execution_input_case',%s)",(pr,)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    con.execute("BEGIN")
    try:
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        op_user,op_id=one("SELECT g.id,o.id FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id ORDER BY o.naam LIMIT 1")
        payload={"id":"6d7e2f9a-0000-4000-8000-000000000120","batchnummer":"B-2026-0999"}
        rec_sql="SELECT execution_input_case_record(%s,%s,%s,'/batches',409,%s,%s::jsonb,%s,%s,%s,NULL)"
        con.execute("SET LOCAL ROLE mes_app")
        c1=val(rec_sql,(pc,op_user,op_id,"Ongeplande batch aanmaken is gesloten",json.dumps(payload),"2026-11-29T05:00:00.000Z",payload["id"],"B-2026-0999"))
        c2=val(rec_sql,(pc,op_user,op_id,"Ongeplande batch aanmaken is gesloten",json.dumps(payload),"2026-11-29T05:00:00.000Z",payload["id"],"B-2026-0999"))
        c3=val("SELECT execution_input_case_record(%s,%s,%s,'/registraties',409,'Stap al doorlopen',%s::jsonb,'geen-tijd','sleutel-2','B-2026-0999','PS1')",(pc,op_user,op_id,json.dumps({"stapcode":"PS1"})))
        con.execute("RESET ROLE")
        check("F6-120-E01 herhaalde synchronisatie geeft geen tweede zaak",c1==c2 and val("SELECT count(*) FROM execution_input_case WHERE id IN (%s,%s)",(c1,c3))==2)
        row=one("SELECT payload,user_id,operator_id,pc_id,batchnummer,registered_at IS NOT NULL,received_at IS NOT NULL,reason_code,status FROM execution_input_case WHERE id=%s",(c1,))
        check("F6-120-E02 oorspronkelijke inhoud, identiteit, batch, registratie- en ontvangsttijd en reden bewaard",
              row==(payload,op_user,op_id,pc,"B-2026-0999",True,True,"legacy_unplanned_batch_closed","open"),str(row))
        check("F6-120-E02 onleesbare apparaattijd: zaak toch bewaard, tijd leeg",one("SELECT registered_at,reason_code,stapcode FROM execution_input_case WHERE id=%s",(c3,))==(None,"rejected_input","PS1"))
        con.execute("SAVEPOINT f1205")
        faalt("F6-120-E03 inhoud onveranderlijk","UPDATE execution_input_case SET payload='{}' WHERE id=%s",(c1,),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1205")
        faalt("F6-120-E03 nooit stil verwijderen","DELETE FROM execution_input_case WHERE id=%s",(c1,),"niet verwijderd","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1205")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f1205.sv','pending',wachtwoord_hash('fictief-f1205'))")
        sv=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f1205.sv'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'shift_supervisor')",(sv,))
        con.execute("SET LOCAL ROLE mes_app")
        def bind1205(naam,pw):
            con.execute("SELECT execution_bind_transaction(%s,%s)",(val("SELECT session_proof FROM execution_session_login(%s,%s,NULL)",(naam,pw)),val("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam=%s",(naam,))))
        bind1205("f1205.sv","fictief-f1205")
        lijst=val("SELECT execution_input_case_list(true)")
        check("F6-120-E04 ploegleider ziet open zaken met inhoud en herkomst",any(z["id"]==str(c1) and z["payload"]==payload and z["batchnummer"]=="B-2026-0999" for z in lijst))
        d=lambda label,sql,params,bevat,state: (con.execute("SAVEPOINT f1205b"),faalt(label,sql,params,bevat,state),con.execute("ROLLBACK TO SAVEPOINT f1205b"))
        d("F6-120-E05 afhandeling vereist reden","SELECT execution_input_case_resolve_confirmed(%s,'rejected','x','fictief-f1205')",(c1,),"reden","23514")
        held_sql="SELECT held_input_exception_record(gen_random_uuid(),%s,%s,%s,'fictief-f1205',NULL,NULL)"
        batch_step=val("SELECT id FROM stapregistratie WHERE batch_id IS NOT NULL LIMIT 1") or "6d7e2f9a-0000-4000-8000-0000000001ff"
        d("D166 uitzondering alleen in een lotstap",held_sql,(batch_step,1,"Fictieve reden"),"alleen in een lotstap","55000")
        d("D166 uitzondering vereist reden",held_sql,(batch_step,1,"  x "),"reden","23514")
        d("D165 middel kiezen alleen in een lotstap","SELECT lot_contract_equipment_decide(gen_random_uuid(),%s,'E1','M1','{}',NULL,NULL,NULL)",(batch_step,),"alleen in een lotstap","55000")
        d("D166 uitzondering vereist niet-verzonden regels",held_sql,(batch_step,0,"Fictieve reden"),"aantal","22023")
        out=val("SELECT execution_input_case_resolve_confirmed(%s,'rejected','Fictief: route gesloten, opnieuw via werkvrijgave','fout')",(c1,))
        check("F6-120-E05 verkeerd wachtwoord: geweigerd (zaak blijft open, zie E06)",out=={"status":"denied"})
        out=val("SELECT execution_input_case_resolve_confirmed(%s,'rejected','Fictief: route gesloten, opnieuw via werkvrijgave','fictief-f1205')",(c1,))
        check("F6-120-E06 geautoriseerde afhandeling vastgelegd",out=={"status":"rejected"})
        d("F6-120-E06 afgehandelde zaak niet opnieuw afhandelen","SELECT execution_input_case_resolve_confirmed(%s,'handled','Tweede besluit','fictief-f1205')",(c1,),"al afgehandeld","55000")
        con.execute("RESET ROLE")
        check("F6-120-E06 afhandeling met persoon, tijd en reden; inhoud ongewijzigd",
              one("SELECT status,resolved_by=%s,resolved_at IS NOT NULL,payload=%s::jsonb FROM execution_input_case WHERE id=%s",(sv,json.dumps(payload),c1))==("rejected",True,True,True))
        check("F6-120-E06 afhandeling in de audit",val("SELECT count(*) FROM config_log WHERE tabel='execution_input_case' AND record_id=%s AND actie='UPDATE'",(c1,))==1)
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'shift_supervisor')",(op_user,)) if not val("SELECT authorization_permits(%s,'execution.correct',NULL,NULL,NULL)",(op_user,)) else None
        con.execute("SET LOCAL ROLE mes_app")
        uname=val("SELECT gebruikersnaam FROM fabriek.gebruiker WHERE id=%s",(op_user,))
        con.execute("RESET ROLE")
        con.execute("UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash('fictief-f1205b'),wachtwoord_wijzigen=false WHERE id=%s",(op_user,))
        con.execute("SET LOCAL ROLE mes_app")
        bind1205(uname,"fictief-f1205b")
        d("F6-120-E07 eigen geweigerde invoer niet zelf afhandelen","SELECT execution_input_case_resolve_confirmed(%s,'handled','Zelf afgehandeld','fictief-f1205b')",(c3,),"door een ander","42501")
        con.execute("RESET ROLE")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f1205.op','pending',wachtwoord_hash('fictief-f1205'))")
        con.execute("INSERT INTO authorization_grant(user_id,role_code) SELECT id,'operator' FROM gebruiker WHERE gebruikersnaam='f1205.op'")
        con.execute("SET LOCAL ROLE mes_app")
        bind1205("f1205.op","fictief-f1205")
        d("F6-120-E07 zonder correctiebevoegdheid geen inzage","SELECT execution_input_case_list(true)",(),"bevoegdheid","42501")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # #178 / D173 (G-178-B1 T01): bij ontvangst lezen de blokkadetoets en de tijdtoets de klok eerder dan recorded_at (DEFAULT
    # bij de INSERT). Een melding net na die grens kreeg reden "tijd", maar was bij Akkoord met recorded_at bruikbaar. Vaste
    # tijdlijn (eigenaarsfixture, alles teruggedraaid): start T-60, ontvangst R=T-30, gemeld precies R+15 min, korte blokkade
    # T-20..T-19 tijdens de stap. Bij reden "tijd" heeft de melding geen bruikbaar moment: elke blokkade sinds de start telt.
    con.execute("BEGIN")
    try:
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        rep_user,rep_op=one("SELECT g.id,o.id FROM operator o JOIN gebruiker g ON g.id=o.gebruiker_id ORDER BY o.naam LIMIT 1")
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f173.sv','pending',wachtwoord_hash('fictief-f173'))")
        sv=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f173.sv'")
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'shift_supervisor')",(sv,))
        con.execute("SET LOCAL session_replication_role = replica")
        prod=val("SELECT id FROM product ORDER BY code LIMIT 1")
        lot=val("INSERT INTO lot(lotnummer) VALUES ('L-2099-0173') RETURNING id")
        con.execute("INSERT INTO batch(batchnummer,lot_id,product_id,status) VALUES ('B-2099-0173',%s,%s,'in_lot')",(lot,prod))
        reg=val("""INSERT INTO stapregistratie(processtap_id,lot_id,poging,pc_id,operator_id,gestart_op,status)
                   VALUES ((SELECT id FROM processtap ORDER BY code LIMIT 1),%s,1,%s,%s,now()-interval '60 minutes','open') RETURNING id""",(lot,pc,rep_op))
        app=val("INSERT INTO lot_contract_application(lot_id,recipe_occurrence_id,recipe_binding_id,position,application) VALUES (%s,gen_random_uuid(),gen_random_uuid(),1,'{}') RETURNING id",(lot,))
        evidence={"candidate":{"requirements":{"requirements":{"applications":[{"equipment_requirements":[{"code":"LIJN","required_count":2}]}]}}}}
        con.execute("""INSERT INTO lot_contract_snapshot(lot_id,work_request_id,original_release_id,selected_release_id,recipe_version_id,review_round_id,
                       formation_binding_id,formation_registration_id,measurement_cutoff,evidence)
                       SELECT %s,gen_random_uuid(),r,r,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),now(),%s FROM gen_random_uuid() r""",(lot,Json(evidence)))
        con.execute("INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no) VALUES (%s,%s,1)",(reg,app))
        eqs={}
        for code in ("F173-TIJD","F173-ELDERS"):
            eqs[code]=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictieve lijn',gen_random_uuid()) RETURNING id",(code,))
            for rev,status,minutes in ((1,"blocked",20),(2,"available",19)):
                con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by,created_at) VALUES (%s,%s,%s,'Fictief',%s,now()-%s*interval '1 minute')",(eqs[code],rev,status,sv,minutes))
        def report173(code,problem):
            case_=val("""INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,http_status,reason_code,reason)
                         VALUES (gen_random_uuid()::text,'/registraties/'||%s||'/middelen/gemeld','{}',%s,%s,%s,409,'equipment_reported','Fictief') RETURNING id""",(reg,pc,rep_user,rep_op))
            con.execute("""INSERT INTO lot_contract_equipment_report(id,registration_id,requirement_code,equipment_code,equipment_id,reported_by,operator_id,pc_id,
                           device_at,recorded_at,outcome,problem,case_id)
                           VALUES (gen_random_uuid(),%s,'LIJN',%s,%s,%s,%s,%s,now()-interval '15 minutes',now()-interval '30 minutes','review',%s,%s)""",
                        (reg,code,eqs[code],rep_user,rep_op,pc,problem,case_))
            return case_
        time_case=report173("F173-TIJD","time")
        in_use_case=report173("F173-ELDERS","in_use")
        con.execute("SET LOCAL session_replication_role = origin")
        check("D173 T01 voorbereiding: gemeld precies op ontvangst + 15 min, korte blokkade tijdens de stap",
              val("SELECT bool_and(device_at=recorded_at+interval '15 minutes') FROM lot_contract_equipment_report WHERE registration_id=%s",(reg,))
              and val("SELECT count(*) FROM lot_contract_step_equipment(%s)",(reg,))==1)
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(val("SELECT session_proof FROM execution_session_login('f173.sv','fictief-f173',NULL)"),sv))
        resolve173="SELECT execution_input_case_resolve_confirmed(%s,%s,'Fictief beoordeeld','fictief-f173')"
        # G-178-B2 T04: alleen bij de verwachte fout terugdraaien; gaat Akkoord onterecht door, dan blijft dat staan en faalt
        # ook de controle hieronder zelfstandig.
        con.execute("SAVEPOINT f173")
        err173=None
        try:
            con.execute(resolve173,(time_case,"handled"))
        except psycopg.Error as e:
            err173=e
            con.execute("ROLLBACK TO SAVEPOINT f173")
        con.execute("RELEASE SAVEPOINT f173")
        check("D173 T01 reden tijd, precies ontvangst + 15 min, korte blokkade: Akkoord geweigerd",
              err173 is not None and err173.sqlstate=="55000" and "geblokkeerd tijdens deze stap" in str(err173),
              str(err173).splitlines()[0] if err173 else "geen foutmelding")
        con.execute("RESET ROLE")
        check("D173 T01 na geweigerd Akkoord niets vastgelegd, zaak open",
              val("SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=%s",(reg,))==0
              and one("SELECT x.decision,c.status FROM lot_contract_equipment_report x JOIN execution_input_case c ON c.id=x.case_id WHERE x.case_id=%s",(time_case,))==(None,"open"))
        # G-170-B1 nit: is Akkoord onterecht gelukt, dan faalt Niet akkoord; die fout als rode controle tonen, niet als traceback.
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SAVEPOINT f173b")
        try:
            out=val(resolve173,(time_case,"rejected"))
            con.execute("RELEASE SAVEPOINT f173b")
        except psycopg.Error as e:
            out=str(e).splitlines()[0]
            con.execute("ROLLBACK TO SAVEPOINT f173b"); con.execute("RELEASE SAVEPOINT f173b")
        con.execute("RESET ROLE")
        check("D173 T01 Niet akkoord blijft mogelijk",out=={"status":"rejected"}
              and val("SELECT decision FROM lot_contract_equipment_report WHERE case_id=%s",(time_case,))=="rejected"
              and val("SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=%s",(reg,))==0)
        # Tegenproef: een andere reden had bij ontvangst een bruikbaar moment; dan telt alleen de status op dat moment (vrij).
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SAVEPOINT f173c")
        try:
            out=val(resolve173,(in_use_case,"handled"))
            con.execute("RELEASE SAVEPOINT f173c")
        except psycopg.Error as e:
            out=str(e).splitlines()[0]
            con.execute("ROLLBACK TO SAVEPOINT f173c"); con.execute("RELEASE SAVEPOINT f173c")
        con.execute("RESET ROLE")
        check("D173 T01 tegenproef: andere reden, zelfde moment, toen vrij: Akkoord vastgelegd",out=={"status":"handled"}
              and val("SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=%s AND equipment_id=%s",(reg,eqs["F173-ELDERS"]))==1)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    # #177 (D174, 0285): status van zaken van deze pc, zonder inhoud; alleen met persoonlijk bewijs.
    con.execute("BEGIN")
    try:
        pc_a,pc_b=[r[0] for r in con.execute("SELECT id FROM pc ORDER BY naam LIMIT 2").fetchall()]
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f177.op','pending',wachtwoord_hash('fictief-f177'))")
        u177=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f177.op'")
        def case177(pc_,status,key):
            closed=status!="open"
            return val("""INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,http_status,reason_code,reason,status,resolved_by,resolved_at,resolution_note)
                          VALUES (%s,'/registraties/x/waarden','{"geheim_veld":"fictieve inhoud"}',%s,400,'rejected_input','Fictief',%s,%s,%s,%s) RETURNING id""",
                       (key,pc_,status,u177 if closed else None,dt.datetime.now(dt.timezone.utc) if closed else None,"Fictief afgesloten" if closed else None))
        c_open=case177(pc_a,"open","f177-1"); c_done=case177(pc_a,"handled","f177-2"); c_no=case177(pc_a,"rejected","f177-3"); c_other=case177(pc_b,"handled","f177-4")
        asked=Json([str(c_open),str(c_done),str(c_no),str(c_other),"geen-uuid"])
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SAVEPOINT f177")
        faalt("D174 #177 zaakstatus zonder persoonlijk bewijs geweigerd","SELECT execution_input_case_pc_status(%s,%s::jsonb)",(pc_a,asked),"uitvoeringsbewijs","42501")
        con.execute("ROLLBACK TO SAVEPOINT f177"); con.execute("RELEASE SAVEPOINT f177")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(val("SELECT session_proof FROM execution_session_login('f177.op','fictief-f177',NULL)"),u177))
        out=val("SELECT execution_input_case_pc_status(%s,%s::jsonb)",(pc_a,asked))
        check("D174 #177 alleen zaken van deze pc, met alleen id en status",
              sorted((x["case_id"],x["status"]) for x in out)==sorted([(str(c_open),"open"),(str(c_done),"handled"),(str(c_no),"rejected")])
              and all(set(x)=={"case_id","status"} for x in out), json.dumps(out))
        check("D174 #177 een andere pc ziet deze zaken niet",val("SELECT execution_input_case_pc_status(%s,%s::jsonb)",(pc_b,Json([str(c_open)])))==[])
        con.execute("SAVEPOINT f177")
        faalt("D174 #177 meer dan 100 zaken in één vraag geweigerd","SELECT execution_input_case_pc_status(%s,%s::jsonb)",(pc_a,Json([str(c_open)]*101)),"Ongeldige opvraag","22023")
        con.execute("ROLLBACK TO SAVEPOINT f177"); con.execute("RELEASE SAVEPOINT f177")
        con.execute("RESET ROLE")
        check("D174 #177 functie is SECURITY DEFINER, niet voor PUBLIC, wel voor mes_app",
              val("SELECT prosecdef FROM pg_proc WHERE oid='fabriek.execution_input_case_pc_status(uuid,jsonb)'::regprocedure")
              and not val("SELECT has_function_privilege('public','fabriek.execution_input_case_pc_status(uuid,jsonb)','EXECUTE')")
              and val("SELECT has_function_privilege('mes_app','fabriek.execution_input_case_pc_status(uuid,jsonb)','EXECUTE')"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#120.5b (0178): oude operatorroute voor ongeplande batches gesloten (D98, D124/C4)")
    con.execute("BEGIN")
    try:
        con.execute("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f1206.op','pending',wachtwoord_hash('fictief-f1206'))")
        gid=val("SELECT id FROM gebruiker WHERE gebruikersnaam='f1206.op'")
        oid=val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES ('F1206 operator',true,%s) RETURNING id",(gid,))
        con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'operator')",(gid,))
        bestaand=val("INSERT INTO batch(batchnummer,bron,aangemaakt_door) VALUES ('B-2099-0971','operator',%s) RETURNING id",(oid,))
        voor=val("SELECT count(*) FROM batch")
        con.execute("SET LOCAL ROLE mes_app")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(val("SELECT session_proof FROM execution_session_login('f1206.op','fictief-f1206',NULL)"),gid))
        check("F6-120-F01 eerder aangemaakte batch bij herhaalde synchronisatie herkend (geen tweede batch)",
              val("SELECT execution_create_legacy_batch(%s,'B-2099-0971',%s)",(bestaand,oid))==bestaand)
        con.execute("SAVEPOINT f1206")
        faalt("F6-120-F02 nieuwe ongeplande batch geweigerd, ook met geldige bevoegdheid","SELECT execution_create_legacy_batch(gen_random_uuid(),'B-2099-0962',%s)",(oid,),"gesloten","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1206")
        faalt("F6-120-F02 ook zonder actie-ID geweigerd","SELECT execution_create_legacy_batch(NULL,'B-2099-0963',%s)",(oid,),"gesloten","55000")
        con.execute("ROLLBACK TO SAVEPOINT f1206")
        faalt("F6-120-F02 geen directe batchaanmaak door de app","INSERT INTO batch(batchnummer,bron) VALUES ('B-2099-0964','operator')",(),"permission denied")
        con.execute("ROLLBACK TO SAVEPOINT f1206")
        con.execute("RESET ROLE")
        check("F6-120-F02 geen batch ontstaan via de gesloten route",val("SELECT count(*) FROM batch")==voor)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#120.6 (0179): gecontroleerde wijzigingen van een gestarte Control Recipe (D124/C7)")
    app1206=("control_recipe_change_request_confirmed(uuid,uuid,text,text,text,integer,jsonb,text,uuid,text)","control_recipe_change_approve_confirmed(uuid,text,text,text)",
             "control_recipe_change_reject_confirmed(uuid,text,text,text,text)","control_recipe_change_withdraw(uuid,text)","control_recipe_change_list(boolean)",
             "control_recipe_change_batches()","control_recipe_change_context(uuid)")
    for signature in app1206:
        check("F6-120-G00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("control_recipe_change_apply(uuid,uuid)","control_recipe_change_target(uuid,text,text,text)","control_recipe_change_executed(uuid,jsonb)",
                      "control_recipe_change_recheck(uuid)","control_recipe_change_decision_lock(uuid,text,text,uuid)","control_recipe_change_permits(uuid,text,uuid)",
                      "control_recipe_change_new_value(text,jsonb,jsonb)","control_recipe_change_json(uuid,uuid)"):
        check("F6-120-G00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("control_recipe_field(uuid,uuid)","control_recipe_markering(numeric,jsonb)","control_recipe_measurement_json(uuid)","control_recipe_registration(uuid)"):
        check("F6-120-M00 smalle leesfunctie voor invoer "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("F6-120-M00 vastleggen receptwaarden niet aanroepbaar",not val("SELECT has_function_privilege('mes_app','fabriek.control_recipe_measurement_record()','EXECUTE')"))
    for table in ("control_recipe_change","control_recipe_change_approval"):
        check("F6-120-G00 geen directe tabeltoegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,pr)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    matrix=con.execute("SELECT role_code,permission_code FROM authorization_role_permission WHERE permission_code LIKE 'control_recipe.change.%%' ORDER BY 1,2").fetchall()
    check("F6-120-G00 autorisatiematrix binnen bestaande rollen, expliciet en gescheiden",
          matrix==[("engineering_approver","control_recipe.change.approve.engineering"),("quality_approver","control_recipe.change.approve.quality"),
                   ("shift_supervisor","control_recipe.change.request")],str(matrix))
    check("F6-120-G00 geen nieuwe rollen voor wijzigingen",val("SELECT count(*) FROM authorization_role WHERE code ILIKE '%%control_recipe%%' OR code ILIKE '%%change%%'")==0)
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        route2=con.execute("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",(w_prod,)).fetchall()
        (stap1,_),(stap2,stap2code)=route2
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        v_temp=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1206-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap1,stap1))
        v_druk=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1206-DRUK','Druk','procesparameter','bar',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap2,stap2))
        v_visc=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,'F1206-VISC','Viscositeit','procesparameter','mPa',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap2,stap2))
        u={}
        for naam,rollen in (("sup",["shift_supervisor"]),("sup2",["shift_supervisor"]),("eng",["engineering_approver"]),("eng2",["engineering_approver"]),
                            ("qa",["quality_approver"]),("beide",["engineering_approver","quality_approver"]),("supeng",["shift_supervisor","engineering_approver"]),
                            ("pe",["process_engineer"]),("op",["operator"])):
            gid=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f1206')) RETURNING id",("f1206."+naam,))
            for r_ in rollen: con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(gid,r_))
            u[naam]=gid
        opid=val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES ('F1206 operator',true,%s) RETURNING id",(u["op"],))
        con.execute("SET LOCAL session_replication_role = replica")
        mcls=val("INSERT INTO material_class(code,name) VALUES ('F1206-MC','Fictieve grondstofklasse') RETURNING id")
        mvs={}
        for code,eenheid,mu in (("F1206-G1","kg",w_kg),("F1206-G2","kg",w_kg),("F1206-G3","l",None)):
            md=val("INSERT INTO material_definition(code) VALUES (%s) RETURNING id",(code,))
            mvs[code]=val("INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by,measurement_unit_id) VALUES (%s,1,'Fictief',%s,%s,%s,%s) RETURNING id",(md,mcls,eenheid,owner,mu))
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F1206-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,1,'Fictief',%s,'released') RETURNING id",(rec,owner))
        root=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        up=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,root))
        op_=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,up))
        ph1=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'operation','phase','PH1','Mengen',1) RETURNING id",(ver,op_))
        ph2=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'operation','phase','PH2','Persen',2) RETURNING id",(ver,op_))
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        par={}
        for code,naam,ph,eenheid,kritisch in (("TEMP","Temperatuur",ph1,"°C",False),("DRUK","Druk",ph2,"bar",False),("VISC","Viscositeit",ph2,"mPa",True)):
            par[code]=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,%s,%s,'decimal',%s,'per batch',true,'productie',%s) RETURNING id",(ver,ph,code,naam,eenheid,kritisch))
        for code,cat,t,lo,hi in (("TEMP","target",80,None,None),("DRUK","target",80,None,None),("DRUK","process_limit",None,70,90),("DRUK","specification_limit",None,60,100),("VISC","process_limit",None,10,20),("VISC","operating_tolerance",None,13,18)):
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal',%s,%s,%s,%s,'fixed')",(ver,par[code],cat,t,lo,hi))
        con.execute("INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id) VALUES (%s,%s,%s,%s,'M2','input',400,'kg','linear',%s)",(ver,form,ph2,mvs["F1206-G1"],w_kg))
        for ph in (ph1,ph2):
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) SELECT %s,%s,s.id,s.code,s.naam FROM processtap s WHERE s.id=%s",(ver,ph,stap1 if ph==ph1 else stap2))
        for code,veld in (("TEMP",v_temp),("DRUK",v_druk),("VISC",v_visc)):
            con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                           SELECT %s,%s,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM veld f WHERE f.id=%s""",(ver,par[code],veld))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        mbr_voor=con.execute("SELECT parameter_id,category,target_value,lower_value,upper_value FROM recipe_parameter_limit WHERE recipe_version_id=%s ORDER BY 1,2",(ver,)).fetchall()+\
                 con.execute("SELECT code,material_version_id,quantity FROM recipe_material_requirement WHERE recipe_version_id=%s",(ver,)).fetchall()
        proof1206={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f1206',NULL)",("f1206."+n,)) for n in u}
        def als(n):
            con.execute("SET LOCAL ROLE mes_app")
            if n in u: con.execute("SELECT execution_bind_transaction(%s,%s)",(proof1206[n],u[n]))
            else: bind1174(n)
        def d1206(n,label,sql,p,bevat,state=None):
            con.execute("SAVEPOINT f1206")
            try:
                als(n); faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f1206"); con.execute("RELEASE SAVEPOINT f1206"); con.execute("RESET ROLE")
        def doe(n,sql,p=()):
            als(n)
            try: return val(sql,p)
            finally: con.execute("RESET ROLE")
        als("planner")
        o=val("SELECT planning_order_create(%s,3000,%s,'2027-10-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel))["id"]
        jg=[val("SELECT planning_job_create(%s,%s,1500,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(2)]
        bind1174("supervisor")
        val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jg,jg))
        con.execute("RESET ROLE")
        ba,bb=(val("SELECT batch_id FROM job_order WHERE id=%s",(j,)) for j in jg)
        rq="SELECT control_recipe_change_request_confirmed(%s,%s,%s,%s,%s,%s,%s::jsonb,%s,%s,%s)"
        lim=lambda t,lo,hi: Json({"target_value":t,"lower_value":lo,"upper_value":hi})
        d1206("sup","F6-120-G01 wijziging vóór de start geweigerd (intrekken en opnieuw vrijgeven)",rq,(val("SELECT gen_random_uuid()"),bb,"parameter_limit","DRUK","process_limit",3,lim(None,"72","88"),"Fictieve reden",None,"fictief-f1206"),"gestarte batch","55000")
        reg1=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(stap1,ba,pc,opid))
        check("F6-120-G01 fixture: batch gestart met startbaseline",val("SELECT status FROM job_order WHERE id=%s",(jg[0],))=="in_execution")
        lees=lambda: doe("planner","SELECT control_recipe_read(%s)",(jg[0],))
        voor=lees()["revisions"]
        drukreq=lambda n,cls=3,new=("72","88"),rid=None,sup=None,pw="fictief-f1206",reden="Fictieve aanpassing persdruk": doe(n,rq,(rid or val("SELECT gen_random_uuid()"),ba,"parameter_limit","DRUK","process_limit",cls,lim(None,*new),reden,sup,pw))
        args=lambda kind,code,cat,cls,new: (val("SELECT gen_random_uuid()"),ba,kind,code,cat,cls,Json(new),"Fictieve reden",None,"fictief-f1206")
        for n,label in (("pe","F6-120-G02 Process Engineer vraagt geen wijziging aan"),("eng","F6-120-G02 goedkeurder vraagt geen wijziging aan"),
                        ("op","F6-120-G02 operator vraagt geen wijziging aan"),("sysadmin","F6-120-G02 technische beheerder vraagt geen wijziging aan")):
            d1206(n,label,rq,args("parameter_limit","DRUK","process_limit",3,{"target_value":None,"lower_value":"72","upper_value":"88"}),"bevoegdheid","42501")
        d1206("sup","F6-120-G03 klasse 1 geweigerd zonder vooraf goedgekeurde keuzes in het recept",rq,args("parameter_limit","DRUK","process_limit",1,{}),"Klasse 1","23514")
        d1206("sup","F6-120-G03 klasse 2 geweigerd: recept staat aanpassing van instructies niet toe",rq,args("instruction","I1",None,2,{"text":"x"}),"Klasse 2","23514")
        d1206("sup","F6-120-G03 klasse 5 (veiligheid, niet wijzigbaar) niet via deze functie",rq,args("parameter_limit","DRUK","process_limit",5,{}),"Klasse 5","23514")
        d1206("sup","F6-120-G04 te lage classificatie geweigerd (kritische parameter is klasse 4)",rq,args("parameter_limit","VISC","process_limit",3,{"target_value":None,"lower_value":"11","upper_value":"19"}),"klasse 4","23514")
        d1206("sup","F6-120-G04 te hoge classificatie geweigerd: geen automatische keuze",rq,args("parameter_limit","DRUK","process_limit",4,{"target_value":None,"lower_value":"72","upper_value":"88"}),"klasse 3","23514")
        d1206("sup","F6-120-G04 specificatiegrens is klasse 4",rq,args("parameter_limit","DRUK","specification_limit",3,{"target_value":None,"lower_value":"61","upper_value":"99"}),"klasse 4","23514")
        d1206("sup","F6-120-G05 uitgevoerd onderdeel niet wijzigbaar (geen retrospectieve aanpassing)",rq,args("parameter_limit","TEMP","target",3,{"target_value":"81","lower_value":None,"upper_value":None}),"al in uitvoering","55000")
        d1206("sup","F6-120-G06 ondergrens boven bovengrens geweigerd",rq,args("parameter_limit","DRUK","process_limit",3,{"target_value":None,"lower_value":"91","upper_value":"88"}),"Ondergrens","22023")
        d1206("sup","F6-120-G06 grens toevoegen of weghalen alleen via het masterrecept",rq,args("parameter_limit","DRUK","process_limit",3,{"target_value":None,"lower_value":None,"upper_value":"88"}),"ligt vast","22023")
        d1206("sup","F6-120-G06 numeriek gelijke waarde is geen wijziging",rq,args("parameter_limit","DRUK","process_limit",3,{"target_value":None,"lower_value":"70.0","upper_value":"90"}),"gelijk","22023")
        d1206("sup","F6-120-G06 ongeldig getal geweigerd",rq,args("parameter_limit","DRUK","process_limit",3,{"target_value":None,"lower_value":"7e1","upper_value":"90"}),"Ongeldige","22023")
        d1206("sup","F6-120-G06 materiaal met andere eenheid niet als vervanging",rq,args("material_substitution","M2",None,4,{"material_version_id":str(mvs["F1206-G3"])}),"eenheid","22023")
        d1206("sup","F6-120-G06 grens die niet bestaat kan niet worden aangemaakt",rq,args("parameter_limit","VISC","target",4,{"target_value":"15","lower_value":None,"upper_value":None}),"masterrecept","23514")
        d1206("sup","F6-120-G06 reden verplicht",rq,(val("SELECT gen_random_uuid()"),ba,"parameter_limit","DRUK","process_limit",3,lim(None,"72","88")," ",None,"fictief-f1206"),"reden","23514")
        check("F6-120-G07 verkeerd wachtwoord: geen aanvraag",drukreq("sup",pw="fout")=={"status":"denied"} and val("SELECT count(*) FROM control_recipe_change")==0)
        rid=val("SELECT gen_random_uuid()")
        r1=drukreq("sup",rid=rid)
        check("F6-120-G08 aanvraag vastgelegd met vingerafdruk",r1["status"]=="requested" and len(r1["fingerprint"])==64,str(r1))
        from uuid import UUID as uuid1206
        rec1=one("""SELECT c.batch_id,c.job_order_id,c.recipe_version_id,r.baseline,c.element_code,c.processtap_code,c.unit,c.old_value,c.new_value,c.change_class,c.required_approvals,c.requested_by
                   FROM control_recipe_change c JOIN control_recipe_revision r ON r.id=c.base_revision_id WHERE c.id=%s""",(rid,))
        check("F6-120-G08 batch, job order, MBR-revisie, basisrevisie, processtap, oude en nieuwe waarde met eenheid, klasse en aanvrager",
              rec1==(ba,uuid1206(jg[0]),ver,"start","PH2",stap2code,"bar",{"target_value":None,"lower_value":"70","upper_value":"90"},{"target_value":None,"lower_value":"72","upper_value":"88"},3,["engineering"],u["sup"]),str(rec1))
        check("F6-120-G08 herhaald verzoek: geen tweede aanvraag",drukreq("sup",rid=rid)["status"]=="replayed" and val("SELECT count(*) FROM control_recipe_change")==1)
        d1206("sup2","F6-120-G09 geen gelijktijdige tweede wijziging",rq,args("material_quantity","M2",None,3,{"quantity":"610"}),"loopt al","55000")
        ap="SELECT control_recipe_change_approve_confirmed(%s,%s,%s,%s)"
        d1206("sup","F6-120-G10 aanvrager zonder goedkeuringsbevoegdheid keurt niet goed",ap,(rid,"engineering",r1["fingerprint"],"fictief-f1206"),"bevoegdheid","42501")
        d1206("qa","F6-120-G10 Quality is voor klasse 3 geen goedkeurder",ap,(rid,"quality",r1["fingerprint"],"fictief-f1206"),"geen goedkeuring namens","22023")
        d1206("qa","F6-120-G10 Quality keurt niet namens Engineering goed",ap,(rid,"engineering",r1["fingerprint"],"fictief-f1206"),"bevoegdheid","42501")
        d1206("eng","F6-120-G11 goedkeuring alleen op exact de aanvraag",ap,(rid,"engineering","0"*64,"fictief-f1206"),"wijkt af","40001")
        check("F6-120-G07 verkeerd wachtwoord bij goedkeuren: geen goedkeuring",doe("eng",ap,(rid,"engineering",r1["fingerprint"],"fout"))=={"status":"denied"}
              and val("SELECT count(*) FROM control_recipe_change_approval")==0)
        lijst=doe("eng","SELECT control_recipe_change_list(true)")
        check("F6-120-G12 goedkeurder ziet de open aanvraag en wat hij mag beslissen",[(x["id"],x["can_decide"]) for x in lijst]==[(str(rid),["engineering"])],str(lijst))
        check("F6-120-G12 buiten de wijzigingsrollen geen aanvragen zichtbaar",doe("pe","SELECT control_recipe_change_list(false)")==[])
        d1206("pe","F6-120-G12 buiten de wijzigingsrollen geen context",
              "SELECT control_recipe_change_context(%s)",(ba,),"bevoegdheid","42501")
        ctx=doe("sup","SELECT control_recipe_change_context(%s)",(ba,))
        klasse={(i["item_kind"],i["item_code"],i["limit_category"]):(i["change_class"],i["executed"]) for i in ctx["items"]}
        check("F6-120-G12 context: klasse en uitvoering per onderdeel",
              klasse[("parameter_limit","TEMP","target")]==(3,True) and klasse[("parameter_limit","VISC","process_limit")]==(4,False)
              and klasse[("material_substitution","M2",None)]==(4,False) and ctx["open_change_id"]==str(rid),str(klasse))
        out=doe("eng",ap,(rid,"engineering",r1["fingerprint"],"fictief-f1206"))
        check("F6-120-G13 onafhankelijke goedkeuring activeert: nieuwe revisie",out=={"status":"activated","revision":3},str(out))
        na=lees()["revisions"]
        check("F6-120-G13 vrijgave- en startbaseline ongewijzigd",[{k:v for k,v in r.items() if k!="change"} for r in na[:2]]==[{k:v for k,v in r.items() if k!="change"} for r in voor])
        druk=lambda rv,cat: next(l for p in rv["parameters"] if p["code"]=="DRUK" for l in p["limits"] if l["category"]==cat)
        check("F6-120-G13 nieuwe revisie 'change' met de goedgekeurde grens; bronwaarde behouden",
              na[2]["baseline"]=="change" and (druk(na[2],"process_limit")["lower_value"],druk(na[2],"process_limit")["upper_value"],druk(na[2],"process_limit")["source_lower"])==("72","88","70")
              and na[2]["change"]["id"]==str(rid),str(na[2]["change"]))
        zonder=lambda rv: {k:v for k,v in rv.items() if k not in ("id","revision","baseline","created_at","created_by_name","change","parameters")}
        check("F6-120-G13 overige onderdelen ongewijzigd (geen herberekening)",zonder(na[2])==zonder(na[1])
              and [p for p in na[2]["parameters"] if p["code"]!="DRUK"]==[p for p in na[1]["parameters"] if p["code"]!="DRUK"]
              and druk(na[2],"specification_limit")==druk(na[1],"specification_limit"))
        check("F6-120-G13 activering door de goedkeurder vastgelegd",na[2]["created_by_name"]=="f1206.eng" and val("SELECT status FROM control_recipe_change WHERE id=%s",(rid,))=="activated")
        d1206("eng2","F6-120-G13 geactiveerde aanvraag niet opnieuw goedkeuren",ap,(rid,"engineering",r1["fingerprint"],"fictief-f1206"),"gesloten","55000")
        # Klasse 4 met twee goedkeuringen; zelfgoedkeuring en één persoon voor twee rollen.
        r2id=val("SELECT gen_random_uuid()")
        r2=doe("supeng",rq,(r2id,ba,"parameter_limit","VISC","process_limit",4,lim(None,"11","19"),"Fictieve aanpassing viscositeit",None,"fictief-f1206"))
        check("F6-120-G14 kritische parameter: Engineering én Quality vereist",val("SELECT required_approvals FROM control_recipe_change WHERE id=%s",(r2id,))==["engineering","quality"])
        d1206("supeng","F6-120-G14 geen zelfgoedkeuring",ap,(r2id,"engineering",r2["fingerprint"],"fictief-f1206"),"eigen aanvraag","42501")
        check("F6-120-G14 eerste goedkeuring: wacht op de tweede",doe("beide",ap,(r2id,"engineering",r2["fingerprint"],"fictief-f1206"))=={"status":"approved","missing":["quality"]})
        d1206("beide","F6-120-G14 tweede goedkeuring door een andere persoon",ap,(r2id,"quality",r2["fingerprint"],"fictief-f1206"),"andere persoon","42501")
        d1206("eng","F6-120-G14 namens dezelfde rol niet twee keer",ap,(r2id,"engineering",r2["fingerprint"],"fictief-f1206"),"al beslist","55000")
        d1206("sup","F6-120-G15 alleen de aanvrager past een aanvraag aan",rq,(val("SELECT gen_random_uuid()"),ba,"parameter_limit","VISC","process_limit",4,lim(None,"12","19"),"Fictief",r2id,"fictief-f1206"),"eigen open aanvraag","55000")
        r3id=val("SELECT gen_random_uuid()")
        r3=doe("supeng",rq,(r3id,ba,"parameter_limit","VISC","process_limit",4,lim(None,"12","19"),"Fictieve aanpassing viscositeit, bijgesteld",r2id,"fictief-f1206"))
        check("F6-120-G15 aangepaste aanvraag vervangt de oude; eerdere goedkeuring gaat niet mee",
              r3["status"]=="requested" and val("SELECT status FROM control_recipe_change WHERE id=%s",(r2id,))=="superseded"
              and val("SELECT count(*) FROM control_recipe_change_approval WHERE change_id=%s",(r3id,))==0 and r3["fingerprint"]!=r2["fingerprint"])
        d1206("qa","F6-120-G15 vervangen aanvraag niet meer goed te keuren",ap,(r2id,"quality",r2["fingerprint"],"fictief-f1206"),"gesloten","55000")
        d1206("qa","F6-120-G15 goedkeuring van de oude inhoud geldt niet voor de nieuwe",ap,(r3id,"quality",r2["fingerprint"],"fictief-f1206"),"wijkt af","40001")
        check("F6-120-G15 aangepaste aanvraag opnieuw volledig goedkeuren",doe("qa",ap,(r3id,"quality",r3["fingerprint"],"fictief-f1206"))["status"]=="approved"
              and doe("eng",ap,(r3id,"engineering",r3["fingerprint"],"fictief-f1206"))=={"status":"activated","revision":4})
        # Klasse 4 alleen Quality; afwijzing.
        r4id=val("SELECT gen_random_uuid()")
        r4=doe("sup",rq,(r4id,ba,"parameter_limit","DRUK","specification_limit",4,lim(None,"62","98"),"Fictieve specificatie",None,"fictief-f1206"))
        check("F6-120-G16 specificatiegrens: alleen Quality",val("SELECT required_approvals FROM control_recipe_change WHERE id=%s",(r4id,))==["quality"])
        rj="SELECT control_recipe_change_reject_confirmed(%s,%s,%s,%s,%s)"
        d1206("qa","F6-120-G16 afwijzen vereist reden",rj,(r4id,"quality",r4["fingerprint"],"",'fictief-f1206'),"reden","23514")
        check("F6-120-G16 afwijzing door Quality vastgelegd, geen nieuwe revisie",doe("qa",rj,(r4id,"quality",r4["fingerprint"],"Fictief: niet onderbouwd","fictief-f1206"))=={"status":"rejected"}
              and val("SELECT count(*) FROM control_recipe_revision WHERE control_recipe_id=(SELECT control_recipe_id FROM control_recipe_change WHERE id=%s)",(r4id,))==4)
        # Intrekken door de aanvrager.
        r5id=val("SELECT gen_random_uuid()")
        doe("sup",rq,(r5id,ba,"material_quantity","M2",None,3,Json({"quantity":"610"}),"Fictieve hoeveelheid",None,"fictief-f1206"))
        d1206("sup2","F6-120-G17 alleen de aanvrager trekt in","SELECT control_recipe_change_withdraw(%s,%s)",(r5id,"Fictief"),"aanvrager","42501")
        check("F6-120-G17 intrekken met reden",doe("sup","SELECT control_recipe_change_withdraw(%s,%s)",(r5id,"Fictief: niet meer nodig"))=={"status":"withdrawn"})
        # Hercontrole bij activering: onderdeel intussen in uitvoering genomen.
        r6id=val("SELECT gen_random_uuid()")
        r6=doe("sup",rq,(r6id,ba,"material_substitution","M2",None,4,Json({"material_version_id":str(mvs["F1206-G2"])}),"Fictieve vervanging",None,"fictief-f1206"))
        doe("eng",ap,(r6id,"engineering",r6["fingerprint"],"fictief-f1206"))
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(opid,reg1))
        reg2=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(stap2,ba,pc,opid))
        out=doe("qa",ap,(r6id,"quality",r6["fingerprint"],"fictief-f1206"))
        check("F6-120-G18 hercontrole bij activering: onderdeel intussen in uitvoering, aanvraag vervalt",out["status"]=="expired" and "uitvoering" in out["reason"]
              and val("SELECT count(*) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.batch_id=%s",(ba,))==4,str(out))
        check("F6-120-G19 registratie na activering gekoppeld aan de actuele (gewijzigde) revisie",
              val("SELECT r.revision FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(reg2,))==4
              and val("SELECT r.baseline FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(reg1,))=="start")
        # Afwijking registreren is geen receptwijziging.
        con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,95,95,%s)",(reg2,v_druk,opid))
        check("F6-120-G20 afwijkende meetwaarde registreerbaar zonder receptwijziging",
              val("SELECT count(*) FROM waarde WHERE stapregistratie_id=%s",(reg2,))==1 and val("SELECT count(*) FROM control_recipe_revision r JOIN control_recipe c ON c.id=r.control_recipe_id WHERE c.batch_id=%s",(ba,))==4
              and val("SELECT count(*) FROM control_recipe_change WHERE status='requested'")==0)
        d1206("sup","F6-120-G05 na uitvoering geen wijziging van die stap",rq,args("parameter_limit","DRUK","target",3,{"target_value":"79","lower_value":None,"upper_value":None}),"al in uitvoering","55000")
        mbr_na=con.execute("SELECT parameter_id,category,target_value,lower_value,upper_value FROM recipe_parameter_limit WHERE recipe_version_id=%s ORDER BY 1,2",(ver,)).fetchall()+\
               con.execute("SELECT code,material_version_id,quantity FROM recipe_material_requirement WHERE recipe_version_id=%s",(ver,)).fetchall()
        check("F6-120-G21 Master Recipe nooit automatisch gewijzigd",mbr_na==mbr_voor)
        # #120.7 (0180): receptwaarden van de geldende revisie bij iedere meting (D124/C2).
        w_druk=val("SELECT id FROM waarde WHERE stapregistratie_id=%s AND veld_id=%s",(reg2,v_druk))
        check("F6-120-M01 grens uit de Control Recipe (procesgrens), geen veld- of producttolerantie, geen productspecificatie",
              one("SELECT grens_min,grens_max,tolerantie,specificatie_id,markering FROM waarde WHERE id=%s",(w_druk,))==(72,88,None,None,"buiten_grens"))
        check("F6-120-M02 receptwaarden apart vastgelegd bij de meting (revisie, doel, alle grenssoorten)",
              one("""SELECT r.revision,m.parameter_code,m.unit,m.target_value,m.process_lower,m.process_upper,m.specification_lower,m.specification_upper
                     FROM control_recipe_measurement m JOIN control_recipe_revision r ON r.id=m.revision_id WHERE m.waarde_id=%s""",(w_druk,))==(4,"DRUK","bar",80,72,88,60,100))
        check("F6-120-M02 geregistreerde instelling blijft de invoer van de operator, niet de doelwaarde",val("SELECT setting FROM waarde WHERE id=%s",(w_druk,))==95)
        def meet1207(veld,gemeten,label=None,correctie=None):
            sql=("INSERT INTO waarde (stapregistratie_id,veld_id,setting,gemeten,ingevoerd_door) VALUES (%s,%s,%s,%s,%s) RETURNING id",(reg2,veld,gemeten,gemeten,opid)) if correctie is None else \
                ("INSERT INTO waarde (stapregistratie_id,veld_id,setting,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door) VALUES (%s,%s,%s,%s,%s,'Fictieve correctie',%s) RETURNING id",(reg2,veld,gemeten,gemeten,correctie,u["sup"]))
            return val(*sql)
        w_visc=meet1207(v_visc,"12.5")
        check("F6-120-M03 binnen procesgrens maar buiten bedieningstolerantie: buiten tolerantie",
              one("SELECT markering,grens_min,grens_max FROM waarde WHERE id=%s",(w_visc,))==("buiten_tolerantie",12,19))
        w_visc2=meet1207(v_visc,"15",correctie=w_visc)
        check("F6-120-M04 correctie houdt de receptwaarden van de oorspronkelijke meting",
              val("SELECT markering FROM waarde WHERE id=%s",(w_visc2,))=="ok"
              and one("SELECT revision_id,operating_lower,operating_upper,process_lower FROM control_recipe_measurement WHERE waarde_id=%s",(w_visc2,))
                 ==one("SELECT revision_id,operating_lower,operating_upper,process_lower FROM control_recipe_measurement WHERE waarde_id=%s",(w_visc,)))
        los=one("SELECT v.id,v.soort FROM veld v WHERE v.processtap_id=%s AND v.actief AND v.gemeten_door='productie' AND v.id NOT IN (%s,%s) ORDER BY v.volgnummer LIMIT 1",(stap2,v_druk,v_visc))
        # D185 (0292): de algemene stapgrens geldt niet vanzelf bij werk volgens een recept.
        con.execute("UPDATE veld SET grens_min=380,grens_max=440,tolerantie=1 WHERE id=%s",(los[0],))
        los_sql="INSERT INTO waarde (stapregistratie_id,veld_id,setting,gemeten,ingevoerd_door) VALUES (%s,%s,%s,%s,%s) RETURNING id"
        los_row="SELECT grens_min,grens_max,tolerantie,specificatie_id,markering FROM waarde WHERE id=%s"
        con.execute("SAVEPOINT f185")
        w_los=val(los_sql,(reg2,los[0],800 if los[1]=="procesparameter" else None,800,opid))
        check("D185 veld buiten het recept: geen stille stapgrens (800 bij stapgrens 380-440), geen receptwaarden",
              one(los_row,(w_los,))==(None,None,None,None,"ok") and val("SELECT count(*) FROM control_recipe_measurement WHERE waarde_id=%s",(w_los,))==0)
        w_los2=val("INSERT INTO waarde (stapregistratie_id,veld_id,setting,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door) VALUES (%s,%s,%s,%s,%s,'Fictieve correctie',%s) RETURNING id",
                   (reg2,los[0],801 if los[1]=="procesparameter" else None,801,w_los,u["sup"]))
        check("D185 correctie krijgt evenmin alsnog de stapgrens",one(los_row,(w_los2,))==(None,None,None,None,"ok"))
        con.execute("ROLLBACK TO SAVEPOINT f185")
        con.execute("SET LOCAL session_replication_role = replica")
        spec185=val("INSERT INTO specificatie(product_id,processtap_id,versie,status,vastgesteld_op) VALUES (%s,%s,1,'vastgesteld',now()) RETURNING id",(w_prod,stap2))
        con.execute("INSERT INTO specificatie_regel(specificatie_id,veld_id,grens_min,grens_max) VALUES (%s,%s,700,750)",(spec185,los[0]))
        con.execute("SET LOCAL session_replication_role = origin")
        w_los=val(los_sql,(reg2,los[0],800 if los[1]=="procesparameter" else None,800,opid))
        check("D185 vastgestelde productspecificatie blijft gelden buiten het recept",one(los_row,(w_los,))==(700,750,None,spec185,"buiten_grens"),str(one(los_row,(w_los,))))
        con.execute("ROLLBACK TO SAVEPOINT f185"); con.execute("RELEASE SAVEPOINT f185")
        oud185=val("SELECT s.id FROM stapregistratie s WHERE NOT registration_by_recipe(s.id) AND s.product_id IS NOT NULL LIMIT 1")
        check("D185 registratie zonder recept houdt haar bestaande grenzen",oud185 is not None and all(
              one("SELECT * FROM registration_field_limits(%s,%s)",(oud185,f_))==one("SELECT * FROM grenzen_van(%s,(SELECT product_id FROM stapregistratie WHERE id=%s))",(f_,oud185))
              for (f_,) in con.execute("SELECT v.id FROM veld v JOIN stapregistratie s ON s.processtap_id=v.processtap_id WHERE s.id=%s",(oud185,)).fetchall()))
        proj=doe("sup","SELECT control_recipe_registration(%s)",(reg2,))
        check("F6-120-M06 invoerscherm: geldende revisie en receptwaarden per gekoppeld veld",
              (proj["code"],proj["revision"],proj["baseline"],proj["current_revision"])==("CR-"+val("SELECT batchnummer FROM batch WHERE id=%s",(ba,)),4,"change",4)
              and [(f["veld_code"],f["process_lower"],f["target_value"]) for f in proj["fields"]]==[("F1206-DRUK",72,80),("F1206-VISC",12,None)],str(proj))
        oud=val("SELECT s.id FROM stapregistratie s WHERE NOT EXISTS (SELECT 1 FROM control_recipe_execution_link l WHERE l.stapregistratie_id=s.id) ORDER BY s.gestart_op LIMIT 1")
        check("F6-120-M06 registratie zonder Control Recipe: geen receptprojectie",oud is not None and doe("sup","SELECT control_recipe_registration(%s)",(oud,)) is None)
        con.execute("SAVEPOINT f1207")
        try: faalt("F6-120-M07 receptwaarden bij een meting onveranderlijk","UPDATE control_recipe_measurement SET target_value=1 WHERE waarde_id=%s",(w_druk,),"onveranderlijk","55000")
        finally: con.execute("ROLLBACK TO SAVEPOINT f1207"); con.execute("RELEASE SAVEPOINT f1207")
        d1206("sup","F6-120-M07 geen directe leestoegang receptwaarden","SELECT * FROM control_recipe_measurement",(),"permission denied")
        hist=doe("sup","SELECT control_recipe_change_list(false)")
        check("F6-120-G22 volledige historie: status, beslissingen met persoon en tijd",
              sorted(x["status"] for x in hist)==["activated","activated","expired","rejected","superseded","withdrawn"]
              and next(x for x in hist if x["id"]==str(r3id))["decisions"][0]["by"]=="f1206.qa")
        check("F6-120-G22 aanvragen en beslissingen persoonlijk geaudit",
              val("SELECT count(*) FROM config_log WHERE tabel='control_recipe_change' AND actor_origin='personal'")>=12
              and val("SELECT count(*) FROM config_log WHERE tabel='control_recipe_change_approval' AND actor_origin='personal'")==val("SELECT count(*) FROM control_recipe_change_approval"))
        for label,sql in (("F6-120-G23 aanvraag onveranderlijk","UPDATE control_recipe_change SET reason='x' WHERE id=%s"),
                          ("F6-120-G23 gesloten aanvraag niet heropenen","UPDATE control_recipe_change SET status='requested',closed_by=NULL,closed_at=NULL WHERE id=%s"),
                          ("F6-120-G23 aanvraag niet verwijderen","DELETE FROM control_recipe_change WHERE id=%s"),
                          ("F6-120-G23 goedkeuring onveranderlijk","DELETE FROM control_recipe_change_approval WHERE change_id=%s")):
            con.execute("SAVEPOINT f1206b")
            try: faalt(label,sql,(r3id,),"",'55000')
            finally: con.execute("ROLLBACK TO SAVEPOINT f1206b"); con.execute("RELEASE SAVEPOINT f1206b")
        d1206("sup","F6-120-G00 geen directe leestoegang wijzigingen","SELECT * FROM control_recipe_change",(),"permission denied")
        lijst_b=[x for x in doe("sup","SELECT control_recipe_change_batches()") if x["batch_id"] in (str(ba),str(bb))]
        check("F6-120-G24 aanvraagbare batches: alleen gestart, met actuele revisie",
              [(x["batch_id"],x["current_revision"],x["open_change_id"]) for x in lijst_b]==[(str(ba),4,None)],str(lijst_b))
        check("F6-120-G24 goedkeurder ziet geen aanvraagbare batches",doe("eng","SELECT control_recipe_change_batches()")==[])
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#142 (0182): gecontroleerde receptberekeningen bij de werkvrijgave (D106/D127)")
    for signature in ("unit_catalog_set_coherent_factor(uuid,integer,numeric,numeric,text)","unit_catalog_coherent_factors()",
                      "material_property_append(uuid,text,integer,numeric,uuid,text,text)","material_property_list()",
                      "recipe_save_scaling_input_material(uuid,integer,uuid,uuid,text,uuid,text,uuid)","control_recipe_calculations_read(uuid)"):
        check("F6-142-00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("control_recipe_rule_evaluate(uuid,uuid,uuid,numeric,numeric,uuid,jsonb)","control_recipe_rule_results(uuid,numeric)","recipe_scaling_rule_problem(uuid,uuid)"):
        check("F6-142-00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("measurement_unit_coherent_factor","material_property_value","control_recipe_calculation"):
        check("F6-142-00 geen directe tabeltoegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,pr)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        u={}
        for naam,rol in (("pe","process_engineer"),("op","operator")):
            u[naam]=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f142')) RETURNING id",("f142."+naam,))
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(u[naam],rol))
        proof={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f142',NULL)",("f142."+n,)) for n in u}
        def als(n):
            con.execute("SET LOCAL ROLE mes_app")
            if n in u: con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
            else: bind1174(n)
        def doe(n,sql,p=()):
            als(n)
            try: return val(sql,p)
            finally: con.execute("RESET ROLE")
        def d142(n,label,sql,p,bevat,state=None):
            con.execute("SAVEPOINT f142")
            try:
                als(n); faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f142"); con.execute("RELEASE SAVEPOINT f142"); con.execute("RESET ROLE")
        def dim(*e):
            return (one("SELECT id FROM quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(%s,%s,%s,%s,%s,%s,%s)",e) or [None])[0] or \
                val("INSERT INTO quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id",e)
        def eigen(label,sql,p,bevat,state):
            con.execute("SAVEPOINT f142b")
            try: faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally: con.execute("ROLLBACK TO SAVEPOINT f142b"); con.execute("RELEASE SAVEPOINT f142b")
        def kind(code,d): return val("INSERT INTO quantity_kind(dimension_id,code,name,value_semantics) VALUES (%s,%s,%s,'ratio') RETURNING id",(d,code,code))
        def unit(k,code,sym): return val("INSERT INTO measurement_unit(quantity_kind_id,code,symbol,name) VALUES (%s,%s,%s,%s) RETURNING id",(k,code,sym,code))
        k_vol=kind("F142-VOL",dim(3,0,0,0,0,0,0)); k_den=kind("F142-DEN",dim(-3,1,0,0,0,0,0)); k_one=kind("F142-ONE",dim(0,0,0,0,0,0,0))
        u_l=unit(k_vol,"F142-L","L"); u_kgl=unit(k_den,"F142-KGL","kg/L"); u_1=unit(k_one,"F142-1","1")
        u_kgm=unit(k_vol,"F142-M3","m³")
        sf="SELECT unit_catalog_set_coherent_factor(%s,%s,%s,%s,%s)"
        d142("op","F6-142-A01 SI-factor alleen met materiaal- en catalogusbevoegdheid",sf,(u_l,0,1,1000,"Fictief"),"","42501")
        r=doe("pe",sf,(u_l,0,1,1000,"Fictief: 1 L = 0,001 m³"))
        check("F6-142-A01 SI-factor vastgelegd als revisie 1",r["revision"]==1)
        d142("pe","F6-142-A01 verouderde revisie geweigerd",sf,(u_l,0,1,1000,"Fictief"),"gewijzigd","40001")
        d142("pe","F6-142-A01 factor moet positief zijn",sf,(u_kgl,0,0,1,"Fictief"),"","23514")
        for un,num,den in ((u_kgl,1000,1),(u_1,1,1),(w_kg,1,1)):
            doe("pe",sf,(un,0,num,den,"Fictief"))
        eigen("F6-142-A01 SI-factor onveranderlijk","UPDATE measurement_unit_coherent_factor SET factor_numerator=2 WHERE unit_id=%s",(u_l,),"","55000")
        mid=val("INSERT INTO material_definition(code) VALUES ('F142-WATER') RETURNING id")
        mv=val("INSERT INTO material_definition_version(material_definition_id,revision,name,created_by,unit,measurement_unit_id) VALUES (%s,1,'Fictief water',%s,'L',%s) RETURNING id",(mid,owner,u_l))
        mp="SELECT material_property_append(%s,%s,%s,%s,%s,%s,%s)"
        d142("pe","F6-142-A02 dichtheid vereist massa per volume",mp,(mv,"density",0,"0.998",u_l,"20 °C","Fictief"),"dichtheid","23514")
        d142("op","F6-142-A02 materiaaleigenschap alleen met bevoegdheid",mp,(mv,"density",0,"0.998",u_kgl,"20 °C","Fictief"),"","42501")
        r=doe("pe",mp,(mv,"density",0,"0.998",u_kgl,"20 °C","Fictief: tabelwaarde"))
        check("F6-142-A02 dichtheid vastgelegd met condities",r["revision"]==1 and doe("pe","SELECT material_property_list()")[0]["conditions"]=="20 °C")
        # Masterrecept: water (L) = batch (kg) × 0,4 ÷ dichtheid; DOSIS (kg) = middelcapaciteit × 0,5; SOLV (kg) = DOSIS × 2.
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F142-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rec,owner))
        pe_=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        mat={}
        mid2=val("INSERT INTO material_definition(code) VALUES ('F142-SOLV') RETURNING id")
        kgsym=val("SELECT symbol FROM measurement_unit WHERE id=%s",(w_kg,))
        mv2=val("INSERT INTO material_definition_version(material_definition_id,revision,name,created_by,unit,measurement_unit_id) VALUES (%s,1,'Fictief oplosmiddel',%s,%s,%s) RETURNING id",(mid2,owner,kgsym,w_kg))
        for code,versie,munit,eh,q in (("WATER",mv,u_l,"L",400),("SOLV",mv2,w_kg,kgsym,100)):
            mat[code]=val("INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id) VALUES (%s,%s,%s,%s,'input',%s,%s,'linear',%s) RETURNING id",(ver,form,versie,code,q,eh,munit))
        dos=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id) VALUES (%s,%s,'DOSIS','Dosis','decimal',%s,'per batch',false,'productie',false,%s) RETURNING id",(ver,pe_,kgsym,w_kg))
        lim={}
        for cat,t,lo,hi in (("target",500,None,None),("process_limit",None,0,900)):
            lim[cat]=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal',%s,%s,%s,%s,'fixed') RETURNING id",(ver,dos,cat,t,lo,hi))
        cls=val("INSERT INTO equipment_class(code,name) VALUES ('F142-PERS','Fictief') RETURNING id")
        kk=val("SELECT quantity_kind_id FROM measurement_unit WHERE id=%s",(w_kg,))
        capdef=val("INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('F142-CAP','Capaciteit',%s,%s) RETURNING id",(kk,w_kg))
        eqs={}
        for code,cap in (("E1","1600"),("E2","2000")):
            eqs[code]=val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictief',%s) RETURNING id",("F142-"+code,w_hal))
            con.execute("INSERT INTO equipment_class_assignment(equipment_id,equipment_class_id) VALUES (%s,%s)",(eqs[code],cls))
            con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,1,'available','Fictief: gecontroleerd',%s)",(eqs[code],owner))
            c=val("INSERT INTO equipment_capability(equipment_id,property_definition_id) VALUES (%s,%s) RETURNING id",(eqs[code],capdef))
            con.execute("INSERT INTO equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES (%s,1,%s,%s,'Fictief')",(c,cap,owner))
        eqreq=val("""INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count,equipment_class_id)
                     VALUES (%s,%s,'R1','F142-PERS','Pers',1,%s) RETURNING id""",(ver,pe_,cls))
        def rule(code,kind_,outu):
            return val("INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES (%s,%s,'Fictief',%s,%s,'Fictief','Fictief') RETURNING id",(ver,code,kind_,outu))
        def inp(rl,code,kindsrc,unitid,**kw):
            cols=["recipe_version_id","rule_id","code","source_kind","unit_id"]+list(kw); vals=[ver,rl,code,kindsrc,unitid]+list(kw.values())
            return val("INSERT INTO recipe_scaling_input(%s) VALUES (%s) RETURNING id"%(",".join(cols),",".join(["%s"]*len(vals))),vals)
        expr=lambda rl,toks: con.execute("INSERT INTO recipe_scaling_expression(recipe_version_id,rule_id,tokens) VALUES (%s,%s,%s)",(ver,rl,Json(toks)))
        I=lambda i: {"op":"input","id":str(i)}; O=lambda o: {"op":o}
        r1=rule("R1-WATER","nonlinear",u_l)
        a=inp(r1,"BATCH","batch_quantity",w_kg); b=inp(r1,"AANDEEL","constant",u_1,constant_value=0.4)
        c_=val("SELECT recipe_save_scaling_input_material(%s,%s,NULL,%s,'DICHT',%s,'density',%s)",(ver,val("SELECT change_no FROM master_recipe_version WHERE id=%s",(ver,)),r1,mat["WATER"],u_kgl))["id"]
        expr(r1,[I(a),I(b),O("multiply"),I(c_),O("divide")])
        con.execute("INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,material_requirement_id) VALUES (%s,%s,%s)",(ver,r1,mat["WATER"]))
        eigen("F6-142-A03 invoer materiaaleigenschap vereist passende eenheid","INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,unit_id,material_requirement_id,material_property_kind) VALUES (%s,%s,'X','material_property',%s,%s,'density')",(ver,r1,u_l,mat["WATER"]),"materiaaleigenschap","23514")
        r2=rule("R2-DOSIS","equipment_dependent",w_kg)
        a2=inp(r2,"CAP","equipment_property",w_kg,equipment_property="F142-CAP",equipment_property_definition_id=capdef); b2=inp(r2,"HELFT","constant",u_1,constant_value=0.5)
        expr(r2,[I(a2),I(b2),O("multiply")])
        con.execute("INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,parameter_limit_id) VALUES (%s,%s,%s)",(ver,r2,lim["target"]))
        r3=rule("R3-SOLV","parameter_dependent",w_kg)
        a3=inp(r3,"DOS","parameter",w_kg,parameter_id=dos); b3=inp(r3,"TWEE","constant",u_1,constant_value=2)
        expr(r3,[I(a3),I(b3),O("multiply")])
        con.execute("INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,material_requirement_id) VALUES (%s,%s,%s)",(ver,r3,mat["SOLV"]))
        prob=lambda rl: val("SELECT recipe_scaling_rule_problem(%s,%s)",(ver,rl))
        check("F6-142-B01 volledige regels blokkeren de receptvrijgave niet",[prob(x) for x in (r1,r2,r3)]==[None,None,None] and
              val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='complex_scaling_unproven'",(ver,))==0)
        r9=rule("R9-MACHT","nonlinear",u_1)
        a9=inp(r9,"X","constant",u_1,constant_value=2); b9=inp(r9,"E","constant",u_1,constant_value=12)
        expr(r9,[I(a9),I(b9),O("power")])
        check("F6-142-B02 regel zonder koppeling en macht buiten -10..10 blokkeren",prob(r9)=="uitvoerkoppeling ontbreekt")
        # W46-02-H / 0244: proefberekening met dezelfde rekenregels als de werkvrijgave; alleen lezen.
        trial="SELECT recipe_scaling_trial(%s,%s,%s)"
        t1=doe("pe",trial,(ver,r1,1000))
        check("W46-02-H proefberekening: water = 1000 kg × 0,4 ÷ 0,998 kg/L",
              t1["status"]=="ok" and t1["results"][0]["value"]=="400.801603" and t1["results"][0]["output_unit"]=="L", t1)
        check("W46-02-H proefberekening toont de SI-invoer van de rekenregel",
              [i["code"] for i in t1["results"][0]["inputs"]]==["BATCH","AANDEEL","DICHT"])
        t9=doe("pe",trial,(ver,r9,1000))
        check("W46-02-H proefberekening geeft dezelfde reden als de werkvrijgave",
              t9["status"]=="not_executable" and "uitvoerkoppeling ontbreekt" in t9["message"], t9)
        t2=doe("pe",trial,(ver,r2,1000))
        check("W46-02-H middeleigenschap vraagt een batch met toegewezen middel",
              t2["status"]=="not_executable" and "middelen" in t2["message"], t2)
        d142("op","W46-02-H proefberekening alleen met receptbevoegdheid",trial,(ver,r1,1000),"","42501")
        d142("pe","W46-02-H proefberekening vraagt een positieve hoeveelheid",trial,(ver,r1,0),"groter dan nul","22023")
        d142("pe","W46-02-H regel van een andere versie geweigerd",trial,(val("SELECT gen_random_uuid()"),r1,1000),"Onbekende receptversie","22023")
        check("W46-02-H proefberekening schrijft niets",val("SELECT count(*) FROM control_recipe_calculation WHERE rule_id=%s",(r1,))==0)
        con.execute("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id) VALUES (%s,%s,'FACTOR','Factor','decimal','1','per batch',false,'productie',false,%s)",(ver,pe_,u_1))
        fl=val("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) SELECT %s,id,'decimal','target',1,'fixed' FROM recipe_parameter WHERE recipe_version_id=%s AND code='FACTOR' RETURNING id",(ver,ver))
        con.execute("INSERT INTO recipe_scaling_binding(recipe_version_id,rule_id,parameter_limit_id) VALUES (%s,%s,%s)",(ver,r9,fl))
        check("F6-142-B02 macht met exponent 12 blokkeert",prob(r9).startswith("macht"),str(prob(r9)))
        check("F6-142-B02 receptvrijgave noemt de reden",val("SELECT detail FROM recipe_release_blockers(%s) WHERE code='complex_scaling_unproven'",(ver,)).startswith("Schaalregel R9-MACHT niet uitvoerbaar: macht"))
        con.execute("DELETE FROM recipe_scaling_binding WHERE rule_id=%s",(r9,)); con.execute("DELETE FROM recipe_scaling_expression WHERE rule_id=%s",(r9,))
        con.execute("DELETE FROM recipe_scaling_input WHERE rule_id=%s",(r9,)); con.execute("DELETE FROM recipe_scaling_rule WHERE id=%s",(r9,))
        con.execute("DELETE FROM recipe_parameter_limit WHERE id=%s",(fl,)); con.execute("DELETE FROM recipe_parameter WHERE recipe_version_id=%s AND code='FACTOR'",(ver,))
        snap=val("SELECT recipe_review_snapshot(%s)",(ver,))
        check("F6-142-B03 materiaalinvoer in momentopname; overige invoer zonder nieuwe velden",
              [x.get("material_property_kind") for x in snap["recipe_scaling_input"] if x["source_kind"]=="material_property"]==["density"]
              and all("material_requirement_id" not in x for x in snap["recipe_scaling_input"] if x["source_kind"]!="material_property"))
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=%s",(ver,))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        als("planner")
        o=val("SELECT planning_order_create(%s,4500,%s,'2027-10-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel))["id"]
        jg=[val("SELECT planning_job_create(%s,%s,1500,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(3)]
        con.execute("RESET ROLE")
        bl=lambda j: val("SELECT control_recipe_blockers(%s)",(j,))
        check("F6-142-C01 zonder toegewezen middel: berekening blokkeert de werkvrijgave",bl(jg[0])==["control_recipe_calculation_failed"],str(bl(jg[0])))
        check("F6-142-C01 reden zichtbaar in de proefberekening",
              "precies één" in doe("planner","SELECT control_recipe_calculations_read(%s)",(jg[0],))["preview"]["error"])
        als("planner")
        con.execute("SELECT planning_job_assign_equipment(%s,0,%s,%s)",(jg[0],eqreq,eqs["E1"]))
        con.execute("SELECT planning_job_assign_equipment(%s,0,%s,%s)",(jg[1],eqreq,eqs["E2"]))
        con.execute("RESET ROLE")
        check("F6-142-C02 berekende doelwaarde buiten de procesgrens blokkeert",bl(jg[1])==["control_recipe_calculation_failed"]
              and "buiten de procesgrens" in doe("planner","SELECT control_recipe_calculations_read(%s)",(jg[1],))["preview"]["error"])
        check("F6-142-C03 met één middel uitvoerbaar",bl(jg[0])==[],str(bl(jg[0])))
        als("supervisor")
        val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([jg[0]],[jg[0]]))
        con.execute("RESET ROLE")
        ba=val("SELECT batch_id FROM job_order WHERE id=%s",(jg[0],))
        rev=val("SELECT control_recipe_current_revision(%s)",(ba,))
        mats={r_[0]:(r_[1],str(r_[2]),str(r_[3])) for r_ in con.execute("SELECT code,scaling,source_quantity,quantity FROM control_recipe_material WHERE revision_id=%s",(rev,)).fetchall()}
        check("F6-142-D01 water: 1500 kg × 0,4 ÷ 0,998 kg/L, half weg van nul op 6 decimalen",mats["WATER"]==("rule","400","601.202405"),str(mats))
        check("F6-142-D02 parameterafhankelijk: SOLV = berekende DOSIS × 2",mats["SOLV"]==("rule","100","1600.000000"),str(mats))
        dl=con.execute("SELECT l.scaling,l.source_target::text,l.target_value::text FROM control_recipe_parameter_limit l JOIN control_recipe_parameter p ON p.id=l.parameter_id WHERE p.revision_id=%s AND p.code='DOSIS' AND l.category='target'",(rev,)).fetchone()
        check("F6-142-D03 middelafhankelijke doelwaarde uit het toegewezen middel (1600 kg × 0,5)",dl==("rule","500","800.000000"),str(dl))
        calc={r_[0]:r_[1:] for r_ in con.execute("SELECT rule_code,inputs,si_result,unrounded,result,output_unit FROM control_recipe_calculation WHERE revision_id=%s",(rev,)).fetchall()}
        w=calc.get("R1-WATER")
        check("F6-142-D04 herleiding vastgelegd: invoer, SI-tussenresultaat, onafgerond en afgerond",
              w is not None and w[3]=="601.202405" and w[4]=="L" and w[2].startswith("601.2024048096192384")
              and [x["code"] for x in w[0]]==["BATCH","AANDEEL","DICHT"] and w[0][2]["property_revision"]==1 and w[0][2]["conditions"]=="20 °C" and w[0][2]["si_value"]=="998.00000000000000000000",str(w))
        check("F6-142-D04 middel en revisie in de herleiding",calc["R2-DOSIS"][0][0]["equipment_code"]=="F142-E1" and calc["R2-DOSIS"][0][0]["capability_revision"]==1)
        doe("pe",mp,(mv,"density",1,"1.200",u_kgl,"20 °C","Fictief: herzien"))
        check("F6-142-E01 nieuwe eigenschapsrevisie herberekent bestaande Control Recipe niet",
              val("SELECT quantity::text FROM control_recipe_material WHERE revision_id=%s AND code='WATER'",(rev,))=="601.202405")
        reg=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) SELECT r.processtap_id,%s,1,(SELECT id FROM pc ORDER BY naam LIMIT 1),(SELECT id FROM operator ORDER BY naam LIMIT 1),now() FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1 RETURNING id",(ba,w_prod))
        check("F6-142-E02 legacy revisie zonder veldkoppeling krijgt geen fictieve staptoepassing",val("SELECT count(*) FROM control_recipe_execution_step e JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=%s",(reg,))==0)
        rs=val("SELECT control_recipe_current_revision(%s)",(ba,))
        check("F6-142-E02 startbaseline neemt waarden en herleiding over zonder herberekening",rs!=rev
              and val("SELECT quantity::text FROM control_recipe_material WHERE revision_id=%s AND code='WATER'",(rs,))=="601.202405"
              and val("SELECT count(*) FROM control_recipe_calculation WHERE revision_id=%s",(rs,))==3)
        lees=doe("planner","SELECT control_recipe_calculations_read(%s)",(jg[0],))
        check("F6-142-E03 planning leest de herleiding per revisie",[(x["revision"],x["rule_code"]) for x in lees["calculations"]][:3]==[(1,"R1-WATER"),(1,"R2-DOSIS"),(1,"R3-SOLV")] and lees["preview"] is None,str(lees)[:300])
        d142("op","F6-142-E03 herleiding alleen met planningsinzage","SELECT control_recipe_calculations_read(%s)",(jg[0],),"planningsinzage","42501")
        eigen("F6-142-E04 herleiding onveranderlijk","UPDATE control_recipe_calculation SET result='1' WHERE revision_id=%s",(rev,),"onveranderlijk","55000")
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#149 (0181): vooraf goedgekeurde uitvoeringskeuzes en aanpasbare instructies (C7 klasse 1 en 2, D125)")
    for signature in ("recipe_execution_options_list(uuid)","recipe_set_instruction_adjustable(uuid,integer,uuid,boolean)",
                      "recipe_save_execution_option(uuid,integer,uuid,uuid,text,text,jsonb)","recipe_delete_execution_option(uuid,integer,uuid)",
                      "control_recipe_option_select(uuid,uuid,text,text,text)","control_recipe_options_for_step(text)"):
        check("F6-149-00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("recipe_execution_option_problem(uuid,uuid,numeric,numeric,numeric,numeric,numeric)","control_recipe_option_qualification(uuid,text,uuid)",
                      "control_recipe_option_capture()","control_recipe_instruction_capture()"):
        check("F6-149-00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("recipe_execution_option","recipe_instruction_adjustment","control_recipe_execution_option"):
        check("F6-149-00 geen directe tabeltoegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,pr)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    check("F6-149-00 geen nieuwe permissions of rollen",val("SELECT count(*) FROM authorization_permission WHERE code ILIKE '%%option%%' OR code ILIKE '%%instruction%%'")==0)
    con.execute("BEGIN")
    committed=False
    try:
        owner=u1174["planner"]
        route3=con.execute("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 3",(w_prod,)).fetchall()
        (st1,_),(st2,st2code),(st3,st3code)=route3
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        velden={}
        for code,stap,eenheid in (("TEMP",st1,"°C"),("DRUK",st2,"bar"),("VISC",st2,"mPa"),("DIKTE",st3,"mm")):
            velden[code]=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES (%s,%s,%s,'procesparameter',%s,(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1) RETURNING id",(stap,"F149-"+code,code,eenheid,stap))
        u={}
        for naam,rollen in (("op1",["operator"]),("op2",["operator"]),("sup",["shift_supervisor"]),("eng",["engineering_approver"]),("pe",["process_engineer"])):
            gid=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f149')) RETURNING id",("f149."+naam,))
            for r_ in rollen: con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(gid,r_))
            u[naam]=gid
        ops={n:val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES (%s,true,%s) RETURNING id",("F149 "+n,u[n])) for n in ("op1","op2","sup")}
        con.execute("INSERT INTO qualification VALUES ('F149-PERS','Fictieve kwalificatie persen')")
        con.execute("INSERT INTO personnel_qualification(user_id,qualification_code,valid_from) VALUES (%s,'F149-PERS','2026-01-01')",(u["op1"],))
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F149-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rec,owner))
        el={}
        el["P"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        el["UP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,el["P"]))
        el["OP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,el["UP"]))
        for i,(code,naam) in enumerate((("PH1","Mengen"),("PH2","Persen"),("PH3","Walsen"))):
            el[code]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'operation','phase',%s,%s,%s) RETURNING id",(ver,el["OP"],code,naam,i+1))
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        par={}
        for code,ph,eenheid,kritisch in (("TEMP","PH1","°C",False),("DRUK","PH2","bar",False),("VISC","PH2","mPa",True),("DIKTE","PH3","mm",False)):
            par[code]=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,%s,%s,'decimal',%s,'per batch',true,'productie',%s) RETURNING id",(ver,el[ph],code,code,eenheid,kritisch))
        for code,cat,t,lo,hi,sc in (("TEMP","target",80,None,None,"fixed"),("DRUK","target",80,None,None,"linear"),("DRUK","process_limit",None,70,90,"fixed"),
                                    ("DRUK","specification_limit",None,60,100,"fixed"),("VISC","process_limit",None,10,20,"fixed"),("VISC","operating_tolerance",None,13,18,"fixed"),
                                    ("DIKTE","target",5,None,None,"fixed")):
            con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal',%s,%s,%s,%s,%s)",(ver,par[code],cat,t,lo,hi,sc))
        ins={}
        for code,ph,pos in (("I1","PH1",1),("I2","PH2",1),("I3","OP",1)):
            ins[code]=val("INSERT INTO recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES (%s,%s,%s,%s,%s,false) RETURNING id",(ver,el[ph],code,pos,"Fictieve instructie "+code))
        preq=val("INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,required_count,qualification_description) VALUES (%s,%s,'Q-PERS','F149-PERS',1,'Fictieve kwalificatie persen') RETURNING id",(ver,el["PH2"]))
        for ph,stap in (("PH1",st1),("PH2",st2),("PH3",st3)):
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) SELECT %s,%s,s.id,s.code,s.naam,s.niveau FROM processtap s WHERE s.id=%s",(ver,el[ph],stap))
        for code in par:
            con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                           SELECT %s,%s,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM veld f WHERE f.id=%s""",(ver,par[code],velden[code]))
        snap_voor=val("SELECT recipe_review_snapshot(%s)",(ver,))
        check("F6-149-A01 revisie zonder keuzes of markeringen: momentopname zonder nieuwe onderdelen",
              "recipe_execution_option" not in snap_voor and "recipe_instruction_adjustment" not in snap_voor)
        proof={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f149',NULL)",("f149."+n,)) for n in u}
        def als(n):
            con.execute("SET LOCAL ROLE mes_app")
            if n in u: con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
            else: bind1174(n)
        def d149(n,label,sql,p,bevat,state=None):
            con.execute("SAVEPOINT f149")
            try:
                als(n); faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f149"); con.execute("RELEASE SAVEPOINT f149"); con.execute("RESET ROLE")
        def doe(n,sql,p=()):
            als(n)
            try: return val(sql,p)
            finally: con.execute("RESET ROLE")
        cno=lambda: val("SELECT change_no FROM master_recipe_version WHERE id=%s",(ver,))
        so="SELECT recipe_save_execution_option(%s,%s,NULL,%s,%s,%s,%s::jsonb)"
        druk=lambda t,lo,hi: Json({"target_value":t,"process_lower":lo,"process_upper":hi})
        n0=cno()
        check("F6-149-A02 Process Engineer markeert een instructie als aanpasbaar (wijzigingsteller)",
              doe("pe","SELECT recipe_set_instruction_adjustable(%s,%s,%s,true)",(ver,n0,ins["I2"]))==n0+1)
        d149("pe","F6-149-A02 alleen een instructie bij een receptfase is aanpasbaar","SELECT recipe_set_instruction_adjustable(%s,%s,%s,true)",(ver,cno(),ins["I3"]),"receptfase","23514")
        d149("pe","F6-149-A02 verouderde wijzigingsteller geweigerd","SELECT recipe_set_instruction_adjustable(%s,%s,%s,true)",(ver,n0,ins["I1"]),"gewijzigd","40001")
        d149("op1","F6-149-A02 operator beheert geen receptinhoud","SELECT recipe_set_instruction_adjustable(%s,%s,%s,true)",(ver,cno(),ins["I1"]),"","42501")
        r_ok=doe("pe",so,(ver,cno(),par["DRUK"],"HOOG","Hoge druk",druk("85","75","95")))
        check("F6-149-A03 uitvoeringskeuze opgeslagen",r_ok["change_no"]==cno())
        for label,code,vals,bevat in (("F6-149-A04 keuze zonder procesgrens (recept kent er een)","X1",{"target_value":"85"},"niet dezelfde grenzen"),
                                      ("F6-149-A04 keuze met grenssoort die het recept niet kent","X2",{"target_value":"85","process_lower":"75","process_upper":"95","tolerance_lower":"80","tolerance_upper":"90"},"geen bedieningstolerantie"),
                                      ("F6-149-A04 doelwaarde buiten de procesgrens van de keuze","X3",{"target_value":"96","process_lower":"75","process_upper":"95"},"buiten de procesgrens"),
                                      ("F6-149-A04 keuze buiten de specificatiegrens","X4",{"target_value":"85","process_lower":"55","process_upper":"95"},"specificatiegrens"),
                                      ("F6-149-A04 ondergrens boven bovengrens","X5",{"target_value":"85","process_lower":"95","process_upper":"75"},"ondergrens")):
            d149("pe",label,so,(ver,cno(),par["DRUK"],code,"Fictief",Json(vals)),bevat,"23514")
        d149("pe","F6-149-A04 ongeldig getal geweigerd",so,(ver,cno(),par["DRUK"],"X6","Fictief",druk("8e1","75","95")),"Ongeldige","22023")
        d149("pe","F6-149-A04 onbekende waarde geweigerd",so,(ver,cno(),par["DRUK"],"X7","Fictief",Json({"veiligheidsgrens":"1"})),"Onbekende","22023")
        doe("pe",so,(ver,cno(),par["VISC"],"SMAL","Smal venster",Json({"process_lower":"12","process_upper":"18","tolerance_lower":"13","tolerance_upper":"17"})))
        doe("pe",so,(ver,cno(),par["DIKTE"],"DUN","Dunne plaat",Json({"target_value":"4"})))
        tmp=doe("pe",so,(ver,cno(),par["TEMP"],"TIJDELIJK","Fictief",Json({"target_value":"82"})))
        check("F6-149-A05 keuze verwijderen in concept",doe("pe","SELECT recipe_delete_execution_option(%s,%s,%s)",(ver,cno(),tmp["id"]))==cno())
        lijst=doe("pe","SELECT recipe_execution_options_list(%s)",(ver,))
        check("F6-149-A05 lijst met keuzes en aanpasbare instructies (exacte decimalen)",
              lijst["adjustable_instruction_ids"]==[str(ins["I2"])] and [(o["parameter_code"],o["code"],o["target_value"]) for o in lijst["options"]]==[("DIKTE","DUN","4"),("DRUK","HOOG","85"),("VISC","SMAL",None)],str(lijst))
        rows=con.execute("SELECT area,entity,item_key FROM recipe_comparison_rows(%s) WHERE entity IN ('recipe_execution_option','recipe_instruction_adjustment') ORDER BY 2,3",(ver,)).fetchall()
        check("F6-149-A06 keuzes en markering in de MOC-vergelijking",
              rows==[("parameters","recipe_execution_option",'["DIKTE", "DUN"]'),("parameters","recipe_execution_option",'["DRUK", "HOOG"]'),("parameters","recipe_execution_option",'["VISC", "SMAL"]'),
                     ("instructions","recipe_instruction_adjustment","I2")],str(rows))
        snap=val("SELECT recipe_review_snapshot(%s)",(ver,))
        check("F6-149-A06 keuzes en markering in de beoordelingsmomentopname",len(snap["recipe_execution_option"])==3 and len(snap["recipe_instruction_adjustment"])==1)
        blk=lambda: [r[0] for r in con.execute("SELECT code FROM recipe_release_blockers(%s) WHERE code LIKE 'execution_option%%'",(ver,)).fetchall()]
        check("F6-149-A07 geldige keuzes blokkeren de vrijgave niet",blk()==[])
        con.execute("UPDATE recipe_parameter_limit SET lower_value=80 WHERE recipe_version_id=%s AND parameter_id=%s AND category='specification_limit'",(ver,par["DRUK"]))
        check("F6-149-A07 latere wijziging van de receptgrenzen: keuze blokkeert de vrijgave",blk()==["execution_option_invalid"],str(blk()))
        con.execute("UPDATE recipe_parameter_limit SET lower_value=60 WHERE recipe_version_id=%s AND parameter_id=%s AND category='specification_limit'",(ver,par["DRUK"]))
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=%s",(ver,))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        d149("pe","F6-149-A08 na vrijgave geen nieuwe keuze",so,(ver,cno(),par["TEMP"],"LAAT","Fictief",Json({"target_value":"81"})),"conceptstatus","55000")
        d149("pe","F6-149-A08 na vrijgave geen markering","SELECT recipe_set_instruction_adjustable(%s,%s,%s,true)",(ver,cno(),ins["I1"]),"conceptstatus","55000")
        mbr_voor=con.execute("SELECT parameter_id,category,target_value,lower_value,upper_value FROM recipe_parameter_limit WHERE recipe_version_id=%s ORDER BY 1,2",(ver,)).fetchall()+\
                 con.execute("SELECT code,instruction_text FROM recipe_instruction WHERE recipe_version_id=%s ORDER BY 1",(ver,)).fetchall()
        als("planner")
        o=val("SELECT planning_order_create(%s,3000,%s,'2027-10-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel))["id"]
        jg=[val("SELECT planning_job_create(%s,%s,1500,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(2)]
        for j_ in jg:  # geplande persoon (personeelsplanning is vrijgavevoorwaarde)
            con.execute("SELECT planning_job_assign_personnel(%s,0,%s,%s)",(j_,preq,u["op1"]))
        bind1174("supervisor")
        val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jg,jg))
        con.execute("RESET ROLE")
        ba,bb=(val("SELECT batch_id FROM job_order WHERE id=%s",(j,)) for j in jg)
        cur=lambda b: val("SELECT control_recipe_current_revision(%s)",(b,))
        def limits(b,code,rev=None):
            return {r[0]:tuple(None if x is None else str(x) for x in r[1:]) for r in con.execute("""SELECT l.category,l.source_target,l.target_value,l.lower_value,l.upper_value
                FROM control_recipe_parameter_limit l JOIN control_recipe_parameter p ON p.id=l.parameter_id WHERE p.revision_id=%s AND p.code=%s""",(rev or cur(b),code)).fetchall()}
        instr=lambda rev: {i["code"]:(i["text"],i.get("adjustable")) for i in val("SELECT instructions FROM control_recipe_revision WHERE id=%s",(rev,))}
        r1=cur(ba)
        check("F6-149-B01 Control Recipe legt aanpasbaarheid per instructie vast",
              instr(r1)=={"I1":("Fictieve instructie I1",False),"I2":("Fictieve instructie I2",True),"I3":("Fictieve instructie I3",False)},str(instr(r1)))
        opt=con.execute("SELECT parameter_code,code,limits FROM control_recipe_execution_option WHERE revision_id=%s ORDER BY 1,2",(r1,)).fetchall()
        hoog=[x for x in opt if x[1]=="HOOG"][0][2]
        check("F6-149-B02 Control Recipe legt de keuzes vast, lineair omgerekend als de grens van het recept",
              [(x[0],x[1]) for x in opt]==[("DIKTE","DUN"),("DRUK","HOOG"),("VISC","SMAL")]
              and {x["category"]:(x["scaling"],x["source_target"],x["target_value"],x["lower_value"],x["upper_value"]) for x in hoog}=={
                  "target":("linear","85","127.500000",None,None),"process_limit":("fixed",None,None,"75","95")},str(hoog))
        sel="SELECT control_recipe_option_select(%s,%s,%s,%s,%s)"
        d149("eng","F6-149-C01 zonder uitvoeringsbevoegdheid geen keuze",sel,(val("SELECT gen_random_uuid()"),ba,"DRUK","HOOG",None),"bevoegdheid","42501")
        d149("op2","F6-149-C01 zonder vereiste kwalificatie geen keuze",sel,(val("SELECT gen_random_uuid()"),ba,"DRUK","HOOG",None),"kwalificatie","42501")
        d149("op1","F6-149-C02 onbekende keuze",sel,(val("SELECT gen_random_uuid()"),ba,"DRUK","LAAG",None),"Onbekende uitvoeringskeuze","23503")
        d149("op1","F6-149-C02 parameter zonder vooraf goedgekeurde keuzes",sel,(val("SELECT gen_random_uuid()"),ba,"TEMP","HOOG",None),"Klasse 1","23514")
        d149("sup","F6-149-C02 klasse 1 niet via een aanvraag","SELECT control_recipe_change_request_confirmed(%s,%s,'execution_option','DRUK',NULL,1,%s::jsonb,'Fictief',NULL,'fictief-f149')",
             (val("SELECT gen_random_uuid()"),ba,Json({"option_code":"HOOG"})),"Klasse 1","23514")
        kid=val("SELECT gen_random_uuid()")
        k1=doe("op1",sel,(kid,ba,"DRUK","HOOG","Fictief: zwaardere grondstof"))
        r2=cur(ba)
        check("F6-149-C03 gekwalificeerde uitvoerder kiest vóór de batchstart; direct actief, nieuwe revisie",
              k1["status"]=="activated" and k1["revision"]==2 and val("SELECT baseline FROM control_recipe_revision WHERE id=%s",(r2,))=="change"
              and val("SELECT status FROM job_order WHERE id=%s",(jg[0],))=="dispatched",str(k1))
        check("F6-149-C03 grenzen volgen de keuze (bron en omgerekend); specificatiegrens ongewijzigd",
              limits(ba,"DRUK")=={"target":("85","127.500000",None,None),"process_limit":(None,None,"75","95"),"specification_limit":(None,None,"60","100")},str(limits(ba,"DRUK")))
        ch=con.execute("SELECT change_class,item_kind,required_approvals,requested_by,status,reason,new_value->>'option_code',old_value->'target'->>'target_value' FROM control_recipe_change WHERE id=%s",(kid,)).fetchone()
        check("F6-149-C03 keuze traceerbaar: klasse 1, geen goedkeuring, uitvoerder, oude waarde",
              ch==(1,"execution_option",[],u["op1"],"activated","Uitvoeringskeuze Hoge druk: Fictief: zwaardere grondstof","HOOG","120.000000"),str(ch))
        check("F6-149-C04 herhaald verzoek-ID: geen tweede keuze",doe("op1",sel,(kid,ba,"DRUK","HOOG",None))["status"]=="replayed" and cur(ba)==r2)
        d149("op1","F6-149-C04 dezelfde keuze nogmaals is geen wijziging",sel,(val("SELECT gen_random_uuid()"),ba,"DRUK","HOOG",None),"gelijk","22023")
        stap2=doe("op1","SELECT control_recipe_options_for_step(%s)",(st2code,))
        mijn=[x for x in stap2 if x["batch_id"]==str(ba)]
        check("F6-149-C05 keuzelijst voor het invoerscherm: parameters van deze stap met gemaakte keuze",
              len(mijn)==1 and [(p["code"],p["chosen"],[o["code"] for o in p["options"]]) for p in mijn[0]["parameters"]]==[("DRUK","HOOG",["HOOG"]),("VISC",None,["SMAL"])],str(mijn))
        check("F6-149-C05 keuzelijst alleen voor wie mag uitvoeren",doe("eng","SELECT control_recipe_options_for_step(%s)",(st2code,))==[])
        reg1=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(st1,ba,pc,ops["op1"]))
        r3=cur(ba)
        check("F6-149-C06 startbaseline neemt de vooraf gemaakte keuze over",
              val("SELECT baseline FROM control_recipe_revision WHERE id=%s",(r3,))=="start" and limits(ba,"DRUK",r3)["target"]==("85","127.500000",None,None)
              and val("SELECT count(*) FROM control_recipe_execution_option WHERE revision_id=%s",(r3,))==3)
        rq="SELECT control_recipe_change_request_confirmed(%s,%s,%s,%s,%s,%s,%s::jsonb,%s,%s,%s)"
        txt=lambda code,cls,t,pw="fictief-f149": (val("SELECT gen_random_uuid()"),ba,"instruction",code,None,cls,Json({"text":t}),"Fictief: verduidelijking",None,pw)
        d149("op1","F6-149-D01 operator past geen instructie aan",rq,txt("I2",2,"Nieuwe tekst"),"bevoegdheid","42501")
        d149("sup","F6-149-D02 niet-aanpasbare instructie geweigerd",rq,txt("I3",2,"Nieuwe tekst"),"Klasse 2","23514")
        d149("sup","F6-149-D02 verkeerde klasse geweigerd",rq,txt("I2",3,"Nieuwe tekst"),"klasse 2","23514")
        d149("sup","F6-149-D02 lege tekst geweigerd",rq,txt("I2",2,"   "),"instructietekst","22023")
        d149("sup","F6-149-D02 gelijke tekst is geen wijziging",rq,txt("I2",2,"Fictieve instructie I2"),"gelijk","22023")
        check("F6-149-D03 verkeerd wachtwoord: geen aanpassing",doe("sup",rq,txt("I2",2,"Nieuwe tekst","fout"))=={"status":"denied"} and cur(ba)==r3)
        tid=val("SELECT gen_random_uuid()")
        k2=doe("sup",rq,(tid,ba,"instruction","I2",None,2,Json({"text":"  Fictief: pers 10 s langer voorspannen  "}),"Fictief: verduidelijking",None,"fictief-f149"))
        r4=cur(ba)
        check("F6-149-D04 Shift Supervisor past aanpasbare instructie aan: direct actief, nieuwe revisie, geen goedkeuring",
              k2["status"]=="activated" and k2["revision"]==4 and val("SELECT required_approvals FROM control_recipe_change WHERE id=%s",(tid,))==[],str(k2))
        check("F6-149-D04 alleen de tekst van die instructie gewijzigd; oude tekst traceerbaar",
              instr(r4)=={"I1":("Fictieve instructie I1",False),"I2":("Fictief: pers 10 s langer voorspannen",True),"I3":("Fictieve instructie I3",False)}
              and val("SELECT old_value->>'text' FROM control_recipe_change WHERE id=%s",(tid,))=="Fictieve instructie I2" and limits(ba,"DRUK",r4)==limits(ba,"DRUK",r3))
        d149("sup","F6-149-D05 klasse 2 alleen bij een gestarte batch",rq,(val("SELECT gen_random_uuid()"),bb,"instruction","I2",None,2,Json({"text":"x y"}),"Fictief: verduidelijking",None,"fictief-f149"),"gestarte batch","55000")
        open_id=val("SELECT gen_random_uuid()")
        doe("sup",rq,(open_id,ba,"parameter_limit","DRUK","process_limit",3,Json({"target_value":None,"lower_value":"76","upper_value":"94"}),"Fictief",None,"fictief-f149"))
        d149("op1","F6-149-D06 geen keuze zolang een aanvraag loopt",sel,(val("SELECT gen_random_uuid()"),ba,"VISC","SMAL",None),"loopt een wijzigingsaanvraag","55000")
        d149("sup","F6-149-D06 geen instructieaanpassing zolang een aanvraag loopt",rq,txt("I2",2,"Andere tekst"),"loopt al","55000")
        doe("sup","SELECT control_recipe_change_withdraw(%s,%s)",(open_id,"Fictief: niet nodig"))
        k3=doe("op1",sel,(val("SELECT gen_random_uuid()"),ba,"VISC","SMAL",None))
        check("F6-149-C07 keuze ook na de batchstart, zolang de stap niet gestart is",k3["status"]=="activated" and k3["revision"]==5
              and limits(ba,"VISC")=={"process_limit":(None,None,"12","18"),"operating_tolerance":(None,None,"13","17")},str(limits(ba,"VISC")))
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg1))
        reg2=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(st2,ba,pc,ops["op1"]))
        check("F6-149-C08 stap gekoppeld aan de revisie met de keuzes en de aangepaste instructie",
              val("SELECT r.revision FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(reg2,))==5
              and instr(cur(ba))["I2"][0]=="Fictief: pers 10 s langer voorspannen")
        con.execute("INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door) VALUES (%s,%s,128,128,%s)",(reg2,velden["DRUK"],ops["op1"]))
        m=con.execute("SELECT target_value,process_lower,process_upper FROM control_recipe_measurement m JOIN waarde w ON w.id=m.waarde_id WHERE w.stapregistratie_id=%s",(reg2,)).fetchone()
        check("F6-149-C08 meting gebruikt de gekozen grenzen",tuple(str(x) for x in m)==("127.500000","75","95"),str(m))
        d149("op1","F6-149-C09 na de start van de stap geen keuze meer",sel,(val("SELECT gen_random_uuid()"),ba,"DRUK","HOOG",None),"al gestart","55000")
        d149("sup","F6-149-D07 na de start van de stap geen instructieaanpassing",rq,txt("I2",2,"Te laat"),"al in uitvoering","55000")
        mbr_na=con.execute("SELECT parameter_id,category,target_value,lower_value,upper_value FROM recipe_parameter_limit WHERE recipe_version_id=%s ORDER BY 1,2",(ver,)).fetchall()+\
               con.execute("SELECT code,instruction_text FROM recipe_instruction WHERE recipe_version_id=%s ORDER BY 1",(ver,)).fetchall()
        check("F6-149-E01 Master Recipe nooit gewijzigd door keuze of aanpassing",mbr_na==mbr_voor)
        hist=[x for x in doe("sup","SELECT control_recipe_change_list(false)") if x["batch_id"]==str(ba)]
        check("F6-149-E02 keuzes en aanpassingen in de wijzigingshistorie",sorted((x["change_class"],x["status"]) for x in hist)==[(1,"activated"),(1,"activated"),(2,"activated"),(3,"withdrawn")],str([(x["change_class"],x["status"]) for x in hist]))
        ctx=doe("sup","SELECT control_recipe_change_context(%s)",(ba,))
        check("F6-149-E03 aanvraagscherm toont aanpasbare instructies als klasse 2",[(x["item_code"],x["change_class"],x["executed"]) for x in ctx["items"] if x["item_kind"]=="instruction"]==[("I2",2,True)])
        d149("op1","F6-149-E04 keuze onveranderlijk","UPDATE control_recipe_execution_option SET name='x'",(),"permission denied")
        con.execute("SAVEPOINT f149b")
        faalt("F6-149-E04 vastgelegde keuze in de Control Recipe onveranderlijk","UPDATE control_recipe_execution_option SET name='x' WHERE revision_id=%s",(r1,),"onveranderlijk","55000")
        con.execute("ROLLBACK TO SAVEPOINT f149b"); con.execute("RELEASE SAVEPOINT f149b")
        # Slot tussen keuze en stapstart (isolatie): de fictieve fixture wordt vastgelegd in de wegwerp-testdatabase.
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg2))
        # 0207: actual eenduidig rework on a released CR; rollback the
        # test branch to preserve the committed F149 isolation fixture.
        con.execute("SAVEPOINT wp5_rework207")
        try:
            progress207="SELECT occurrence_id,last_registration_id,state FROM control_recipe_occurrence_progress(%s,%s) ORDER BY route_position"
            def states207():
                return {row[0]:(row[1],row[2]) for row in con.execute(progress207,(ba,cur(ba))).fetchall()}
            check("WP5.2b 0207 oorspronkelijke fasen afgerond",
                  states207().get(el["PH1"])==(reg1,"done") and states207().get(el["PH2"])==(reg2,"done"))
            manager207=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.manager'")
            nr207=val("SELECT batchnummer FROM batch WHERE id=%s",(ba,))
            code207=val("SELECT code FROM processtap WHERE id=%s",(st1,))
            order207=val("SELECT maak_herbewerking(%s,%s,'Fictief WP5.2b 0207',%s)",(nr207,code207,manager207))
            # The explicit start interface must still consume the same authorized
            # rework order and invalidate only later proof on this batch.
            con.execute("SAVEPOINT wp5_explicit_rework208")
            try:
                revision208=cur(ba)
                snapshot208=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND procedural_element_id=%s",(revision208,el["PH1"]))
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
                explicit208=val("SELECT control_recipe_occurrence_start(%s,%s,%s,%s,%s,gen_random_uuid())",
                                (ba,revision208,snapshot208,pc,ops["op1"]))
                state208=val("SELECT control_recipe_execution_state_json(%s)",(ba,))
                phases208={p["occurrence_id"]:p for p in state208["phases"]}
                check("WP5.2b 0208 expliciete herwerkstart gebruikt bestaande opdracht",
                      one("SELECT herbewerking_start,poging FROM stapregistratie WHERE id=%s",(explicit208,))==(True,2)
                      and val("SELECT stapregistratie_id FROM herbewerking WHERE id=%s",(order207,))==explicit208)
                check("WP5.2b 0208 jobprojectie toont alleen eigen fase en downstream-invalidatie",
                      phases208[str(el["PH1"])]["last_registration_id"]==str(explicit208)
                      and phases208[str(el["PH1"])]["progress_state"]=="running"
                      and phases208[str(el["PH2"])]["last_registration_id"]==str(reg2)
                      and phases208[str(el["PH2"])]["progress_state"]=="rework_invalidated")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_explicit_rework208")
                con.execute("RELEASE SAVEPOINT wp5_explicit_rework208")
            rw207=val("SELECT start_stap(%s,%s,NULL,%s,%s)",(code207,ba,pc,ops["op1"]))
            check("WP5.2b 0207 echte herwerkstart op dezelfde toepassing",
                  one("SELECT herbewerking_start,poging FROM stapregistratie WHERE id=%s",(rw207,))==(True,2)
                  and val("SELECT stapregistratie_id FROM herbewerking WHERE id=%s",(order207,))==rw207)
            check("WP5.2b 0207 downstream afronding vervalt bij herwerkstart",
                  states207().get(el["PH1"])==(rw207,"running") and states207().get(el["PH2"])==(reg2,"rework_invalidated"))
            con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],rw207))
            check("WP5.2b 0207 herwerk afgerond maakt downstream niet vanzelf geldig",
                  states207().get(el["PH1"])==(rw207,"done") and states207().get(el["PH2"])==(reg2,"rework_invalidated"))
            next207=val("SELECT start_stap(%s,%s,NULL,%s,%s)",(st2code,ba,pc,ops["op1"]))
            con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],next207))
            check("WP5.2b 0207 nieuwe downstream poging herstelt voortgang",
                  states207().get(el["PH2"])==(next207,"done"))
            # Owner-only fault injection, strictly within a rolled-back savepoint.
            # Equal receipt times must not be interpreted as a proven order.
            con.execute("SAVEPOINT wp5_rework207_equal")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""UPDATE stapregistratie SET gestart_ontvangen_op=
                    (SELECT gestart_ontvangen_op FROM stapregistratie WHERE id=%s)
                    WHERE id=%s""",(rw207,next207))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.2b 0207 gelijke ontvangsttijd blokkeert downstream",
                      states207().get(el["PH2"])==(next207,"rework_invalidated"))
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_rework207_equal")
                con.execute("RELEASE SAVEPOINT wp5_rework207_equal")
            con.execute("SAVEPOINT wp5_rework207_unknown")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""DELETE FROM control_recipe_execution_step
                    WHERE execution_link_id=(SELECT id FROM control_recipe_execution_link
                    WHERE stapregistratie_id=%s)""",(rw207,))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.2b 0207 ontbrekende herwerkidentiteit blokkeert eigen fase",
                      states207().get(el["PH1"])[1]=="unresolved")
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""UPDATE stapregistratie SET gestart_ontvangen_op=
                    (SELECT gestart_ontvangen_op FROM stapregistratie WHERE id=%s)
                    WHERE id=%s""",(rw207,next207))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.2b 0207 onbekende herwerkroute blokkeert downstream",
                      states207().get(el["PH2"])==(next207,"rework_invalidated"))
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_rework207_unknown")
                con.execute("RELEASE SAVEPOINT wp5_rework207_unknown")
            check("WP5.2b 0207 herstel na foutinjectie behoudt geldige downstream",
                  states207().get(el["PH1"])==(rw207,"done") and states207().get(el["PH2"])==(next207,"done"))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT wp5_rework207")
            con.execute("RELEASE SAVEPOINT wp5_rework207")
        check("WP5.2b 0207 rollback behoudt oorspronkelijke voortgang",
              states207().get(el["PH1"])==(reg1,"done") and states207().get(el["PH2"])==(reg2,"done"))
        con.execute("COMMIT"); committed=True
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            for c in (first,second): c.execute("SET search_path = fabriek")
            first.execute("SET ROLE mes_app")
            first.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
            k4=first.execute(sel,(val("SELECT gen_random_uuid()"),ba,"DIKTE","DUN",None)).fetchone()[0]
            second.execute("SET lock_timeout = '500ms'")
            try:
                second.execute("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now())",(st3,ba,pc,ops["op1"]))
                check("F6-149-E05 stapstart wacht op een lopende keuze (gedeeld slot)",False,"niet geblokkeerd")
            except psycopg.errors.LockNotAvailable:
                check("F6-149-E05 stapstart wacht op een lopende keuze (gedeeld slot)",k4["status"]=="activated")
            second.rollback()
            first.commit()
            second.execute("SET search_path = fabriek")
            second.execute("SET lock_timeout = '5s'")
            r3reg=second.execute("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(st3,ba,pc,ops["op1"])).fetchone()[0]
            second.commit()
            check("F6-149-E05 na de keuze start de stap op de revisie met de keuze",
                  val("SELECT r.revision FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id WHERE l.stapregistratie_id=%s",(r3reg,))==6)
        # 0197: real concurrent starts of the second, still dispatched F149 batch.
        rev197=val("SELECT control_recipe_current_revision(%s)",(bb,))
        step197=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH1'",(rev197,))
        start197="SELECT control_recipe_occurrence_start(%s,%s,%s,%s,%s,%s)"
        id197a,id197b=(val("SELECT gen_random_uuid()") for _ in range(2))
        args197a=(bb,rev197,step197,pc,ops["op1"],id197a)
        args197b=(bb,rev197,step197,pc,ops["op2"],id197b)
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            def bind197(c,actor):
                c.execute("SET search_path = fabriek")
                c.execute("SET statement_timeout = '10s'")
                c.execute("SELECT execution_bind_transaction(%s,%s)",(proof[actor],u[actor]))
            bind197(first,"op1")
            bind197(second,"op2")
            check("WP5.2b 0203 rollbackfixture doet werkelijke persoonlijke insert",
                  first.execute(start197,args197a).fetchone()[0]==id197a)
            second.execute("SET lock_timeout = '500ms'")
            try:
                second.execute(start197,args197b)
                check("WP5.2b 0203 tweede sessie wacht vóór rollback",False,"niet geblokkeerd")
            except psycopg.errors.LockNotAvailable:
                check("WP5.2b 0203 tweede sessie wacht vóór rollback",True)
            second.rollback()
            first.rollback()
            bind197(second,"op2")
            check("WP5.2b 0203 tweede operator kan werkelijk invoegen na rollback",
                  second.execute(start197,args197b).fetchone()[0]==id197b
                  and second.execute("SELECT poging,procedural_element_id FROM stapregistratie WHERE id=%s",(id197b,)).fetchone()
                  ==(1,val("SELECT procedural_element_id FROM control_recipe_step WHERE id=%s",(step197,))))
            second.rollback()
            check("WP5.2b 0203 rollback laat vrijgavebaseline, registratie en CR-link ongemoeid",
                  val("SELECT control_recipe_current_revision(%s)",(bb,))==rev197 and
                  one("""SELECT (SELECT count(*) FROM stapregistratie WHERE id IN (%s,%s)),
                                (SELECT count(*) FROM control_recipe_execution_link WHERE stapregistratie_id IN (%s,%s))""",
                      (id197a,id197b,id197a,id197b))==(0,0))
            bind197(first,"op1")
            bind197(second,"op2")
            check("WP5.2b 0197 eerste sessie start echte registratie",first.execute(start197,args197a).fetchone()[0]==id197a)
            second.execute("SET lock_timeout = '500ms'")
            try:
                second.execute(start197,args197b)
                check("WP5.2b 0197 tweede daadwerkelijke start wacht",False,"niet geblokkeerd")
            except psycopg.errors.LockNotAvailable:
                check("WP5.2b 0197 tweede daadwerkelijke start wacht",True)
            second.rollback()
            first.commit()
            bind197(second,"op2")
            second.execute("SET lock_timeout = '5s'")
            try:
                second.execute(start197,args197b)
                check("WP5.2b 0197 dubbele start na commit geweigerd",False,"geen fout")
            except psycopg.Error as exc:
                check("WP5.2b 0197 dubbele start na commit geweigerd",exc.sqlstate=="40001",str(exc))
            second.rollback()
        check("WP5.2b 0197 precies een registratie bij concurrerende starts",val("SELECT count(*) FROM stapregistratie WHERE batch_id=%s AND processtap_id=%s",(bb,st1))==1)
        check("WP5.2b 0197 verliezende start laat geen registratie achter",val("SELECT count(*) FROM stapregistratie WHERE id=%s",(id197b,))==0)
        check("WP5.2b 0197 winnende start heeft exacte snapshot",val("""SELECT count(*) FROM control_recipe_execution_link l
            JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
            JOIN control_recipe_step x ON x.id=e.control_recipe_step_id AND x.revision_id=l.revision_id
            JOIN stapregistratie a ON a.id=l.stapregistratie_id
            WHERE a.id=%s AND a.poging=1 AND x.procedural_element_id=(SELECT procedural_element_id FROM control_recipe_step WHERE id=%s)""",(id197a,step197))==1)
        # 0196: two independent transactions against the committed fictitious F149 batch.
        rev196=val("SELECT control_recipe_current_revision(%s)",(ba,))
        step196=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH3'",(rev196,))
        select196="SELECT control_recipe_occurrence_start_selection(%s,%s,%s)"
        args196=(ba,rev196,step196)
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            for c in (first,second):
                c.execute("SET search_path = fabriek")
                c.execute("SET statement_timeout = '10s'")
            check("WP5.2b 0196 eerste sessie selecteert poging 2",first.execute(select196,args196).fetchone()[0]==2)
            second.execute("SET lock_timeout = '500ms'")
            try:
                second.execute(select196,args196)
                check("WP5.2b 0196 tweede selectie wacht op transactieslot",False,"niet geblokkeerd")
            except psycopg.errors.LockNotAvailable:
                check("WP5.2b 0196 tweede selectie wacht op transactieslot",True)
            second.rollback()
            first.commit()
            second.execute("SET search_path = fabriek")
            second.execute("SET statement_timeout = '10s'")
            second.execute("SET lock_timeout = '5s'")
            check("WP5.2b 0196 selectie na vrijgave slot geeft zelfde poging zonder insert",second.execute(select196,args196).fetchone()[0]==2)
            second.rollback()
            first.execute("SET search_path = fabriek")
            first.execute(select196,args196)
            first.rollback()
            second.execute("SET search_path = fabriek")
            second.execute("SET statement_timeout = '10s'")
            check("WP5.2b 0196 rollback geeft transactieslot vrij",second.execute(select196,args196).fetchone()[0]==2)
            second.rollback()
        # Nieuwe fictieve snapshot in de wegwerpdatabase. Twee facultatieve posities van
        # dezelfde definitie zijn onafhankelijk, zonder bedrijfsmatige paralleliteit vrij te geven.
        with psycopg.connect(DSN) as fixture:
            fixture.execute("SET search_path = fabriek")
            independent_rev=fixture.execute("SELECT control_recipe_start_baseline(%s,%s)",(jg[1],u["op1"])).fetchone()[0]
            fixture.execute("SET LOCAL session_replication_role = replica")
            fixture.execute("""UPDATE control_recipe_step x SET required=false,processtap_id=s.id,processtap_code=s.code,
                                  processtap_naam=s.naam,execution_level=s.niveau FROM processtap s
                                 WHERE x.revision_id=%s AND x.element_code IN ('PH2','PH3') AND s.id=%s""",
                            (independent_rev,st2))
            fixture.execute("""UPDATE control_recipe_step SET required=false
                                WHERE revision_id=%s AND element_code='PH1'""",(independent_rev,))
        independent_steps=[row[0] for row in con.execute("""
            SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code IN ('PH2','PH3') ORDER BY element_code""",
            (independent_rev,))]
        left_id,right_id=(val("SELECT gen_random_uuid()") for _ in range(2))
        left=(bb,independent_rev,independent_steps[0],pc,ops["op1"],left_id)
        right=(bb,independent_rev,independent_steps[1],pc,ops["op2"],right_id)
        with psycopg.connect(DSN) as first, psycopg.connect(DSN) as second:
            bind197(first,"op1")
            bind197(second,"op2")
            check("WP5.2b 0203 onafhankelijke toepassing A schrijft onder persoonlijk slot",
                  first.execute(start197,left).fetchone()[0]==left_id)
            second.execute("SET lock_timeout = '500ms'")
            try:
                second.execute(start197,right)
                check("WP5.2b 0203 onafhankelijke toepassing B wacht op batchslot",False,"niet geblokkeerd")
            except psycopg.errors.LockNotAvailable:
                check("WP5.2b 0203 onafhankelijke toepassing B wacht op batchslot",True)
            second.rollback()
            first.commit()
            bind197(second,"op2")
            check("WP5.2b 0203 onafhankelijke toepassing B schrijft na commit van A",
                  second.execute(start197,right).fetchone()[0]==right_id)
            pair=second.execute("""SELECT poging,operator_id,control_recipe_step_id,herbewerking_start
                                    FROM stapregistratie WHERE id IN (%s,%s) ORDER BY gestart_op""",
                                (left_id,right_id)).fetchall()
            check("WP5.2b 0203 beide persoonlijke toepassingen houden afzonderlijke poging 1",
                  pair==[(1,ops["op1"],independent_steps[0],False),(1,ops["op2"],independent_steps[1],False)])
            second.rollback()
        check("WP5.2b 0203 onafhankelijke rollback wist alleen de tweede registratie en koppeling",
              one("""SELECT (SELECT count(*) FROM stapregistratie WHERE id IN (%s,%s)),
                            (SELECT count(*) FROM control_recipe_execution_link WHERE stapregistratie_id IN (%s,%s))""",
                  (left_id,right_id,left_id,right_id))==(1,1))
        # 0206: READ COMMITTED reader must never see another transaction's
        # uncommitted completion, and must refresh after commit/rollback.
        # F149 has a committed registration on the exact optional occurrence PH2.
        progress206="SELECT last_registration_id,state FROM control_recipe_occurrence_progress(%s,%s) WHERE snapshot_id=%s"
        args206=(bb,independent_rev,independent_steps[0])
        with psycopg.connect(DSN) as writer, psycopg.connect(DSN) as reader:
            def read206():
                return reader.execute(progress206,args206).fetchone()
            for c in (writer,reader):
                c.execute("SET search_path = fabriek")
                c.execute("SET statement_timeout = '10s'")
            check("WP5.2b 0206 lezer gebruikt READ COMMITTED",
                  reader.execute("SHOW transaction_isolation").fetchone()[0]=="read committed")
            check("WP5.2b 0206 vastgelegde poging is in uitvoering",read206()==(left_id,"running"))
            def finish206():
                bind197(writer,"op1")
                writer.execute("UPDATE stapregistratie SET afgerond_op=clock_timestamp(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],left_id))
            finish206()
            check("WP5.2b 0206 eigen transactie ziet afronding",
                  writer.execute(progress206,args206).fetchone()==(left_id,"done"))
            check("WP5.2b 0206 andere transactie ziet geen onbesliste afronding",
                  read206()==(left_id,"running"))
            writer.rollback()
            check("WP5.2b 0206 rollback houdt voortgang in uitvoering",read206()==(left_id,"running"))
            finish206()
            writer.commit()
            check("WP5.2b 0206 volgende READ COMMITTED query ziet gecommitteerde afronding",
                  read206()==(left_id,"done"))
            check("WP5.2b 0206 concurrerende voortgang activeert geen herhaalde route",
                  reader.execute("SELECT control_recipe_phases_complete(%s),batch_klaar_voor_lot(%s)",(bb,bb)).fetchone()==(False,False))
            reader.rollback()
    finally:
        if not committed: con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#121 (0183): procedure-uitvoering met instructies, middelen, vasthouden en ISA-88-status (D128)")
    for signature in ("control_recipe_instruction_confirm(uuid,uuid,text,text,timestamp with time zone,uuid,uuid)","batch_hold_set(uuid,uuid,text,text)",
                      "batch_hold_release(uuid,uuid,text,text)","control_recipe_execution_state(uuid)","control_recipe_execution_overview()"):
        check("F6-121-00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("control_recipe_step_scope(uuid,uuid)","control_recipe_step_instructions(uuid)","control_recipe_step_equipment(uuid,uuid)",
                      "control_recipe_completion_guard()","control_recipe_phases_complete(uuid)","control_recipe_job_end(uuid,text,uuid,text)",
                      "control_recipe_progress()","control_recipe_batch_rejected()","control_recipe_batch_end()","control_recipe_state(uuid)","control_recipe_execution_state_json(uuid)"):
        check("F6-121-00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("production_execution_package()","execution_input_case_mine()"):
        check("F6-122-00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("execution_offline_moment()","control_recipe_revision_field(uuid,uuid)","control_recipe_revision_instructions(uuid,uuid)",
                      "control_recipe_step_blocked_at(uuid,uuid,timestamp with time zone)"):
        check("F6-122-00 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for table in ("control_recipe_instruction_confirmation","batch_execution_hold"):
        check("F6-121-00 geen directe tabeltoegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,pr)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    check("F6-121-00 vasthouden gebruikt de bestaande permission execution.hold (geen nieuwe rol)",
          sorted(r[0] for r in con.execute("SELECT role_code FROM authorization_role_permission WHERE permission_code='execution.hold'").fetchall())==["manufacturing_manager","shift_supervisor"]
          and val("SELECT count(*) FROM authorization_permission WHERE code LIKE 'execution.hold%%'")==1)
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        route2=con.execute("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2",(w_prod,)).fetchall()
        (st1,st1code),(st2,st2code)=route2
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        u={}
        for naam,rollen in (("op1",["operator"]),("op2",["operator"]),("sup",["shift_supervisor"]),("eng",["engineering_approver"]),("kw",["quality_approver"])):
            gid=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f121')) RETURNING id",("f121."+naam,))
            for r_ in rollen: con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(gid,r_))
            u[naam]=gid
        ops={n:val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES (%s,true,%s) RETURNING id",("F121 "+n,u[n])) for n in ("op1","op2","sup")}
        for n in ("op1","op2"):  # eerder in deze suite vereist execution.record de fictieve training test_training
            con.execute("INSERT INTO personnel_qualification(user_id,qualification_code,valid_from) VALUES (%s,'test_training','2026-01-01')",(u[n],))
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F121-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rec,owner))
        el={}
        el["P"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        el["UP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,el["P"]))
        el["OP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,el["UP"]))
        for i,(code,naam,verplicht) in enumerate((("PH1","Mengen",True),("PH2","Persen",True),("PH9","Monster",False))):
            el[code]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required) VALUES (%s,%s,'operation','phase',%s,%s,%s,%s) RETURNING id",(ver,el["OP"],code,naam,i+1,verplicht))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,4,false)",(ver,))
        for code,ph,pos,bev in (("I0","OP",1,True),("I1","PH1",1,True),("I2","PH1",2,False),("I3","PH2",1,True)):
            con.execute("INSERT INTO recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES (%s,%s,%s,%s,%s,%s)",
                        (ver,el[ph],code,pos,"Fictieve instructie "+code,bev))
        v121=val("INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen,verplicht) VALUES (%s,'F121-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM veld WHERE processtap_id=%s),1,false) RETURNING id",(st1,st1))
        p121=val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,'TEMP','Temperatuur','decimal','°C','per batch',false,'productie',false) RETURNING id",(ver,el["PH1"]))
        con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES (%s,%s,'decimal','target',65,'fixed')",(ver,p121))
        con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES (%s,%s,'decimal','process_limit',60,70,'fixed')",(ver,p121))
        cls=val("INSERT INTO equipment_class(code,name) VALUES ('F121-PERS','Fictief') RETURNING id")
        eqs=[val("INSERT INTO equipment(code,name,hierarchy_id) VALUES (%s,'Fictieve pers',%s) RETURNING id",("F121-PERS"+str(i+1),w_hal)) for i in range(3)]
        for e_ in eqs:
            con.execute("INSERT INTO equipment_class_assignment VALUES (%s,%s)",(e_,cls))
            con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,1,'available','Fictief: gecontroleerd',%s)",(e_,owner))
        eq=eqs[0]
        ereq=val("INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count) VALUES (%s,%s,'E-PERS','F121-PERS','Fictieve pers',1) RETURNING id",(ver,el["PH2"]))
        con.execute("UPDATE recipe_equipment_requirement SET equipment_class_id=%s WHERE id=%s",(cls,ereq))
        for ph,stap in (("PH1",st1),("PH2",st2)):
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) SELECT %s,%s,s.id,s.code,s.naam FROM processtap s WHERE s.id=%s",(ver,el[ph],stap))
        con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                       SELECT %s,%s,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM veld f WHERE f.id=%s""",(ver,p121,v121))
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=%s",(ver,))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        proof={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f121',NULL)",("f121."+n,)) for n in u}
        def als(n):
            con.execute("SET LOCAL ROLE mes_app")
            if n in u: con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
            else: bind1174(n)
        def doe(n,sql,p=()):
            als(n)
            try: return val(sql,p)
            finally: con.execute("RESET ROLE")
        def d121(n,label,sql,p,bevat,state=None):
            con.execute("SAVEPOINT f121")
            try:
                if n: als(n)
                faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f121"); con.execute("RELEASE SAVEPOINT f121"); con.execute("RESET ROLE")
        als("planner")
        o=val("SELECT planning_order_create(%s,4000,%s,'2027-10-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,4,'')",(o,w_hal,rel))["id"]
        jg=[val("SELECT planning_job_create(%s,%s,1000,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(3)]
        for j_,e_ in zip(jg,eqs):  # eigen pers per batch: geen middelconflict in de planning
            con.execute("SELECT planning_job_assign_equipment(%s,0,%s,%s)",(j_,ereq,e_))
        bind1174("supervisor")
        vrij=val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jg,jg))
        con.execute("RESET ROLE")
        check("F6-121 fixture: drie batches vrijgegeven",all(val("SELECT batch_id IS NOT NULL FROM job_order WHERE id=%s",(j,)) for j in jg),str(vrij))
        ba,bb,bc=(val("SELECT batch_id FROM job_order WHERE id=%s",(j,)) for j in jg)
        jstat=lambda j: val("SELECT status FROM job_order WHERE id=%s",(j,))
        job_van={ba:jg[0],bb:jg[1],bc:jg[2]}
        state=lambda b,n="sup": doe(n,"SELECT control_recipe_execution_state(%s)",(job_van[b],))
        start=lambda stap,b,op="op1": val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now()) RETURNING id",(stap,b,pc,ops[op]))
        def klaar(reg,n="op1"):
            # afronden met persoonlijk bewijs van de uitvoerder (zoals execution_step_complete), zonder fixturevelden
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
            con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops[n],reg))
            con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        # #122 (0184, D129): offline werkpakket
        pak=doe("op1","SELECT production_execution_package()")
        mijn={b["batchnummer"]:b for b in pak["batches"] if b["batch_id"] in (str(ba),str(bb),str(bc))}
        pa=mijn.get(val("SELECT batchnummer FROM batch WHERE id=%s",(ba,)))
        check("F6-122-A01 werkpakket bevat de vrijgegeven batches met Control Recipe binnen scope",len(mijn)==3 and pa and pa["state"]=="ready" and pa["held"] is False,str(list(mijn)))
        s1=[x for x in pa["steps"] if x["processtap_code"]==st1code][0]
        check("F6-122-A02 werkpakket: receptwaarden per veld, instructies en middelen per stap",
              [(f["veld_code"],str(f["target_value"]),str(f["process_lower"]),str(f["process_upper"])) for f in s1["fields"]]==[("F121-TEMP","65","60","70")]
              and [i["code"] for i in s1["instructions"]]==["I0","I1","I2"]
              and [e["equipment_code"] for x in pa["steps"] if x["processtap_code"]==st2code for e in x["equipment"]]==["F121-PERS1"],str(s1))
        geldig=val("SELECT (%s::timestamptz - %s::timestamptz) <= interval '12 hours' AND %s::timestamptz <= %s::timestamptz",(pak["offline_valid_until"],pak["issued_at"],pa["valid_until"],pak["offline_valid_until"]))
        check("F6-122-A03 offline geldig hoogstens 12 uur en niet na de persoonlijke sessie",geldig)
        check("F6-122-A04 werkpakket alleen binnen eigen scope",[b for b in doe("eng","SELECT production_execution_package()")["batches"] if b["batch_id"] in (str(ba),str(bb),str(bc))]==[])
        con.execute("SAVEPOINT f122m")
        con.execute("SELECT set_config('fabriek.moment',(now()-interval '13 hours')::text,true)")
        check("F6-122-B01 apparaattijd ouder dan 12 uur telt als servertijd",val("SELECT execution_offline_moment() > now()-interval '1 minute'"))
        con.execute("SELECT set_config('fabriek.moment',(now()-interval '2 hours')::text,true)")
        check("F6-122-B01 apparaattijd binnen 12 uur telt",val("SELECT execution_offline_moment() < now()-interval '1 hour'"))
        con.execute("ROLLBACK TO SAVEPOINT f122m"); con.execute("RELEASE SAVEPOINT f122m")
        check("F6-121-D01 status vóór de start: klaar voor start",state(ba)["state"]=="ready" and jstat(jg[0])=="dispatched")
        reg1=start(st1,ba)
        check("F6-121-D01 na de batchstart: actief",state(ba)["state"]=="running" and jstat(jg[0])=="in_execution")
        cr=val("SELECT control_recipe_registration(%s)",(reg1,))
        snapshot1=val("SELECT e.control_recipe_step_id FROM control_recipe_execution_step e JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=%s",(reg1,))
        check("WP5.2b exacte fase en voorouders bij start",set(val("SELECT control_recipe_occurrence_scope(%s)",(snapshot1,)))=={"P","UP","OP","PH1"})
        check("WP5.2b andere fase niet in scope","PH2" not in val("SELECT control_recipe_occurrence_scope(%s)",(snapshot1,)))
        check("WP5.2b onbekende snapshot heeft lege scope",val("SELECT control_recipe_occurrence_scope(gen_random_uuid())")==[])
        check("WP5.2b geen middelen uit andere fase",val("SELECT count(*) FROM control_recipe_registration_equipment(%s)",(reg1,))==0)
        rev194=val("SELECT revision_id FROM control_recipe_step WHERE id=%s",(snapshot1,))
        check("WP5.2b onbekende historische binding blijft onbekend in CR",val("SELECT execution_level FROM control_recipe_step WHERE id=%s",(snapshot1,)) is None)

        check("WP5.2b route exact per revisie",con.execute("SELECT element_code,plek FROM control_recipe_occurrence_route(%s) ORDER BY plek",(rev194,)).fetchall()==[("PH1",1),("PH2",2)])
        check("WP5.2b onbekende revisie geen fallback",val("SELECT count(*) FROM control_recipe_occurrence_route(gen_random_uuid())")==0)
        check("WP5.2b poginghistorie eerste toepassing",one("SELECT * FROM control_recipe_occurrence_attempts(%s)",(snapshot1,))==(1,1,2,False))
        snapshot_pending=val("SELECT control_recipe_step_id FROM control_recipe_occurrence_route(%s) WHERE element_code='PH2'",(rev194,))
        check("WP5.2b nog niet gestarte toepassing eigen poging 1",one("SELECT * FROM control_recipe_occurrence_attempts(%s)",(snapshot_pending,))==(0,None,1,False))
        check("WP5.2b onbekende toepassing geen poging",val("SELECT count(*) FROM control_recipe_occurrence_attempts(gen_random_uuid())")==0)
        # Eigenaarsfixture binnen savepoint: simuleer een tweede toepassing van dezelfde definitie.
        # Geen productie-vrijgave omzeilen, geen nieuwe uitvoeringsroute of historische mutatie.
        con.execute("SAVEPOINT occurrence194")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE control_recipe_step SET processtap_id=%s,processtap_code=%s,processtap_naam=(SELECT naam FROM processtap WHERE id=%s) WHERE id=%s",(st1,st1code,st1,snapshot_pending))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.2b twee toepassingen zelfde processtap blijven afzonderlijke routeposities",con.execute("SELECT element_code,plek FROM control_recipe_occurrence_route(%s) WHERE processtap_id=%s ORDER BY plek",(rev194,st1)).fetchall()==[("PH1",1),("PH2",2)])
            check("WP5.2b herhaalde toepassing erft geen poging",one("SELECT * FROM control_recipe_occurrence_attempts(%s)",(snapshot_pending,))==(0,None,1,False))
            check("WP5.2b eerste toepassing houdt eigen poging",one("SELECT * FROM control_recipe_occurrence_attempts(%s)",(snapshot1,))==(1,1,2,False))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("DELETE FROM control_recipe_execution_step WHERE execution_link_id=(SELECT id FROM control_recipe_execution_link WHERE stapregistratie_id=%s)",(reg1,))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.2b ontbrekend historisch bewijs geeft geen volgende poging",one("SELECT * FROM control_recipe_occurrence_attempts(%s)",(snapshot_pending,))==(0,None,None,True))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT occurrence194"); con.execute("RELEASE SAVEPOINT occurrence194")

        check("F6-121-A01 instructies van de stap: hogere niveaus en de receptfase, met bevestigingsplicht",
              [(i["code"],i["phase"],i["confirmation_required"],i["text"]) for i in cr["instructions"]]==[
                  ("I0",False,True,"Fictieve instructie I0"),("I1",True,True,"Fictieve instructie I1"),("I2",True,False,"Fictieve instructie I2")],str(cr["instructions"]))
        check("F6-121-A01 geen middel voor de eerste receptfase; niet vastgehouden",cr["equipment"]==[] and cr["held"] is False)
        bev="SELECT control_recipe_instruction_confirm(%s,%s,%s,%s,%s,%s,%s)"
        gid=lambda: val("SELECT gen_random_uuid()")
        d121(None,"F6-121-A02 afronden zonder bevestiging geweigerd","UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg1),"Nog niet bevestigd: instructie I0, I1","55000")
        d121("eng","F6-121-A03 zonder uitvoeringsbevoegdheid geen bevestiging",bev,(gid(),reg1,"I1","Fictieve instructie I1",None,None,pc),"bevoegdheid","42501")
        d121("op1","F6-121-A03 instructie zonder bevestigingsplicht",bev,(gid(),reg1,"I2","Fictieve instructie I2",None,ops["op1"],pc),"hoeft niet","23514")
        d121("op1","F6-121-A03 instructie van een andere stap",bev,(gid(),reg1,"I3","Fictieve instructie I3",None,ops["op1"],pc),"hoort niet bij deze stap","23503")
        d121("op1","F6-121-A03 andere tekst dan getoond",bev,(gid(),reg1,"I1","Oude tekst",None,ops["op1"],pc),"anders dan getoond","40001")
        d121("op1","F6-121-A03 andere operator dan de bewezen identiteit",bev,(gid(),reg1,"I1","Fictieve instructie I1",None,ops["op2"],pc),"identiteit","42501")
        k1=gid()
        r_=doe("op1",bev,(k1,reg1,"I1","Fictieve instructie I1","2026-11-29 10:00+01",ops["op1"],pc))
        rij=con.execute("SELECT instruction_code,element_code,shown_text,confirmed_by,operator_id,pc_id,device_at IS NOT NULL,revision_id=(SELECT revision_id FROM control_recipe_execution_link WHERE stapregistratie_id=%s) FROM control_recipe_instruction_confirmation WHERE id=%s",(reg1,k1)).fetchone()
        check("F6-121-A04 bevestiging vastgelegd met getoonde tekst, wie, pc, apparaattijd en revisie",
              r_["status"]=="confirmed" and rij==("I1","PH1","Fictieve instructie I1",u["op1"],ops["op1"],pc,True,True),str(rij))
        check("F6-121-A05 herhaald verzoek-ID (offline wachtrij): geen tweede bevestiging",doe("op1",bev,(k1,reg1,"I1","Fictieve instructie I1",None,ops["op1"],pc))["status"]=="replayed")
        check("F6-121-A05 dubbele bevestiging met ander verzoek-ID: al bevestigd",doe("op2",bev,(gid(),reg1,"I1","Fictieve instructie I1",None,ops["op2"],pc))["status"]=="already_confirmed"
              and val("SELECT count(*) FROM control_recipe_instruction_confirmation WHERE stapregistratie_id=%s",(reg1,))==1)
        d121(None,"F6-121-A06 bevestiging onveranderlijk","UPDATE control_recipe_instruction_confirmation SET shown_text='x' WHERE id=%s",(k1,),"onveranderlijk","55000")
        d121(None,"F6-121-A02 één bevestiging ontbreekt nog","UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg1),"instructie I0","55000")
        doe("op1",bev,(gid(),reg1,"I0","Fictieve instructie I0",None,ops["op1"],pc))
        check("F6-121-A07 scherm toont wie bevestigde",[(i["code"],i["confirmed_by_name"]) for i in val("SELECT control_recipe_registration(%s)",(reg1,))["instructions"] if i["confirmation_required"]]==[("I0","F121 op1"),("I1","F121 op1")])
        klaar(reg1)
        check("F6-121-A02 met alle bevestigingen wordt de stap afgerond; job order blijft actief",val("SELECT status FROM stapregistratie WHERE id=%s",(reg1,))=="afgerond" and jstat(jg[0])=="in_execution")
        d121("op1","F6-121-A08 bevestigen na afronden geweigerd",bev,(gid(),reg1,"I2","Fictieve instructie I2",None,ops["op1"],pc),"hoeft niet","23514")
        # U2: geblokkeerd middel bij een latere stap
        con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,(SELECT coalesce(max(revision),0)+1 FROM equipment_status_history WHERE equipment_id=%s),'blocked','Fictief: storing',%s)",(eq,eq,owner))
        st=state(ba)
        check("F6-121-B01 status toont het geblokkeerde middel bij de receptfase",[(p["element_code"],p["status"],p["blocked_equipment"]) for p in st["phases"]]==[
            ("PH1","done",None),("PH2","open",["F121-PERS1"]),("PH9","not_bound",None)],str(st["phases"]))
        d121(None,"F6-121-B02 stap met geblokkeerd middel start niet",
             "INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now())",(st2,ba,pc,ops["op1"]),"F121-PERS1 is geblokkeerd","55000")
        con.execute("SAVEPOINT f122e")
        con.execute("SELECT set_config('fabriek.moment',(clock_timestamp()-interval '30 minutes')::text,true)")
        r_=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id) VALUES (%s,%s,1,%s,%s) RETURNING id",(st2,ba,pc,ops["op1"]))
        check("F6-122-B02 offline start van vóór de middelblokkade wordt verwerkt (tijdstip beslist)",r_ is not None)
        con.execute("ROLLBACK TO SAVEPOINT f122e"); con.execute("RELEASE SAVEPOINT f122e")
        con.execute("INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by) VALUES (%s,(SELECT coalesce(max(revision),0)+1 FROM equipment_status_history WHERE equipment_id=%s),'available','Fictief: hersteld',%s)",(eq,eq,owner))
        # U3: vasthouden
        hs="SELECT batch_hold_set(%s,%s,%s,%s)"; hr="SELECT batch_hold_release(%s,%s,%s,%s)"
        d121("op1","F6-121-C01 operator houdt geen batch vast",hs,(gid(),ba,"Fictief: controle","fictief-f121"),"bevoegdheid","42501")
        d121("sup","F6-121-C01 zonder reden geen vasthouden",hs,(gid(),ba," x ","fictief-f121"),"reden","22023")
        d121("sup","F6-121-C01 niet-gestarte batch kan niet worden vastgehouden",hs,(gid(),bb,"Fictief: controle","fictief-f121"),"gestarte","55000")
        check("F6-121-C02 verkeerd wachtwoord: niet vastgehouden",doe("sup",hs,(gid(),ba,"Fictief: controle","fout"))=={"status":"denied"} and state(ba)["state"]=="running")
        h1=gid()
        check("F6-121-C03 ploegleider houdt de batch vast met reden en wachtwoord",doe("sup",hs,(h1,ba,"Fictief: lekkage onderzoeken","fictief-f121"))=={"status":"held","id":str(h1)}
              and state(ba)["state"]=="held" and state(ba)["hold"]["reason"]=="Fictief: lekkage onderzoeken")
        check("F6-121-C03 herhaald verzoek-ID: geen tweede vasthouden",doe("sup",hs,(h1,ba,"Fictief: lekkage onderzoeken","fictief-f121"))["status"]=="replayed")
        d121("sup","F6-121-C03 al vastgehouden",hs,(gid(),ba,"Fictief: nogmaals","fictief-f121"),"al vastgehouden","55000")
        d121(None,"F6-121-C04 tijdens vasthouden start geen nieuwe stap",
             "INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,gestart_op) VALUES (%s,%s,1,%s,%s,now())",(st2,ba,pc,ops["op1"]),"vastgehouden","55000")
        con.execute("SAVEPOINT f122h")
        con.execute("SELECT set_config('fabriek.moment',(clock_timestamp()-interval '10 minutes')::text,true)")
        r_=val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id) VALUES (%s,%s,1,%s,%s) RETURNING id",(st2,ba,pc,ops["op1"]))
        check("F6-122-B03 offline start van vóór het vasthouden wordt verwerkt",r_ is not None)
        con.execute("ROLLBACK TO SAVEPOINT f122h"); con.execute("RELEASE SAVEPOINT f122h")
        con.execute("SAVEPOINT f122h2")
        con.execute("SELECT set_config('fabriek.moment',(clock_timestamp()-interval '13 hours')::text,true)")
        con.execute("RELEASE SAVEPOINT f122h2")
        d121(None,"F6-122-B03 apparaattijd buiten het offline venster telt als nu: geweigerd",
             "INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id) VALUES (%s,%s,1,%s,%s)",(st2,ba,pc,ops["op1"]),"vastgehouden","55000")
        con.execute("SELECT set_config('fabriek.moment','',true)")
        check("F6-121-C05 vasthouden staat los van de kwaliteitsbeoordeling",val("SELECT status FROM batch WHERE id=%s",(ba,))=="in_productie")
        check("F6-121-C05 invoerscherm ziet dat de batch is vastgehouden",val("SELECT control_recipe_registration(%s)",(reg1,))["held"] is True)
        d121(None,"F6-121-C06 vasthouden onveranderlijk","UPDATE batch_execution_hold SET reason='x' WHERE id=%s",(h1,),"onveranderlijk","55000")
        d121("op1","F6-121-C07 operator geeft niet vrij",hr,(gid(),h1,"Fictief: opgelost","fictief-f121"),"bevoegdheid","42501")
        v1=gid()
        check("F6-121-C07 vrijgeven met reden en wachtwoord heft het vasthouden op",doe("sup",hr,(v1,h1,"Fictief: opgelost","fictief-f121"))["status"]=="released" and state(ba)["state"]=="running")
        check("F6-121-C07 herhaald vrijgeven met hetzelfde verzoek-ID",doe("sup",hr,(v1,h1,"Fictief: opgelost","fictief-f121"))["status"]=="replayed")
        d121("sup","F6-121-C07 nogmaals vrijgeven met ander verzoek geweigerd",hr,(gid(),h1,"Fictief: opgelost","fictief-f121"),"al vrijgegeven","55000")
        check("F6-121-C08 historie van vasthouden en vrijgeven",[(h["reason"],h["release_reason"]) for h in state(ba)["holds"]]==[("Fictief: lekkage onderzoeken","Fictief: opgelost")])
        reg2=start(st2,ba)
        cr2=val("SELECT control_recipe_registration(%s)",(reg2,))
        snapshot2=val("SELECT e.control_recipe_step_id FROM control_recipe_execution_step e JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=%s",(reg2,))
        check("WP5.2b tweede fase eigen scope",snapshot2!=snapshot1 and set(val("SELECT control_recipe_occurrence_scope(%s)",(snapshot2,)))=={"P","UP","OP","PH2"})
        check("WP5.2b tweede fase eigen middel",val("SELECT count(*) FROM control_recipe_registration_equipment(%s) WHERE equipment_code='F121-PERS1'",(reg2,))==1)
        check("F6-121-B03 middel van de receptfase zichtbaar bij de stap",cr2["equipment"]==[{"requirement_code":"E-PERS","equipment_code":"F121-PERS1","status":"available"}],str(cr2["equipment"]))
        check("F6-121-A01 instructies van de tweede stap (hogere niveaus opnieuw per stap)",[i["code"] for i in cr2["instructions"]]==["I0","I3"])
        doe("sup",hs,(gid(),ba,"Fictief: tweede controle","fictief-f121"))
        for c_ in ("I0","I3"): doe("op1",bev,(gid(),reg2,c_,"Fictieve instructie "+c_,None,ops["op1"],pc))
        klaar(reg2)
        check("F6-121-C09 lopende stap mag tijdens vasthouden worden afgerond",val("SELECT status FROM stapregistratie WHERE id=%s",(reg2,))=="afgerond")
        # U4: na de laatste verplichte gekoppelde receptfase (PH9 is facultatief en niet gekoppeld)
        check("F6-121-D02 na de laatste verplichte receptfase: job order completed, status voltooid",
              jstat(jg[0])=="completed" and state(ba)["state"]=="complete",(jstat(jg[0]),state(ba)["state"]))
        hist=con.execute("SELECT from_status,to_status,changed_by FROM job_order_status_history WHERE job_order_id=%s ORDER BY change_no DESC LIMIT 1",(jg[0],)).fetchone()
        check("F6-121-D02 overgang in de historie op naam van wie afrondde",hist==("in_execution","completed",u["op1"]),str(hist))
        d121("op1","F6-121-D03 na voltooiing geen uitvoeringskeuze of wijziging meer","SELECT control_recipe_option_select(%s,%s,'X','Y',NULL)",(gid(),ba),"uitgegeven of gestarte","55000")
        reg_b=start(st1,bb)
        d121(None,"F6-121-D04 gestarte job order eindigt alleen via de uitvoering","UPDATE job_order SET status='completed',change_no=change_no+1 WHERE id=%s",(jg[1],),"alleen via de uitvoering","55000")
        # Afgebroken: afkeur door Kwaliteit annuleert de job order met reden
        kw=u["kw"]
        con.execute("INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door) VALUES (%s,'in_beoordeling','Fictief: afwijkende kleur',%s)",(bb,u["sup"]))
        check("F6-121-D05 kwaliteitsbeoordeling laat de job order lopen",jstat(jg[1])=="in_execution")
        con.execute("INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door) VALUES (%s,'afgekeurd','Fictief: verontreinigd',%s)",(bb,kw))
        hist=con.execute("SELECT from_status,to_status,changed_by,reason FROM job_order_status_history WHERE job_order_id=%s ORDER BY change_no DESC LIMIT 1",(jg[1],)).fetchone()
        check("F6-121-D05 afkeur: job order geannuleerd met reden, status afgebroken",
              jstat(jg[1])=="cancelled" and state(bb)["state"]=="aborted" and hist==("in_execution","cancelled",kw,"Batch afgekeurd: Fictief: verontreinigd"),str(hist))
        check("F6-121-D05 open stap van de afgekeurde batch afgebroken",val("SELECT status FROM stapregistratie WHERE id=%s",(reg_b,))=="afgebroken")
        # Zonder persoonlijk bewijs blijft de job order staan; de projectie toont wel voltooid
        reg_c=start(st1,bc)
        for c_ in ("I0","I1"): doe("op1",bev,(gid(),reg_c,c_,"Fictieve instructie "+c_,None,ops["op1"],pc))
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg_c))
        reg_c2=start(st2,bc)
        lijst=doe("sup","SELECT control_recipe_execution_overview()")
        mijn={x["batchnummer"]:(x["state"],x["may_hold"]) for x in lijst if x["batch_id"] in (str(ba),str(bb),str(bc))}
        check("F6-121-D06 overzicht voor de ploegleider: alleen lopend werk, met vasthoudrecht",
              list(mijn.values())==[("running",True)],str(mijn))
        check("F6-121-D06 overzicht alleen voor wie mag uitvoeren of vasthouden",doe("eng","SELECT control_recipe_execution_overview()")==[])
        d121("eng","F6-121-D06 status alleen voor bevoegden","SELECT control_recipe_execution_state(%s)",(jg[2],),"bevoegdheid","42501")
        for c_ in ("I0","I3"): doe("op1",bev,(gid(),reg_c2,c_,"Fictieve instructie "+c_,None,ops["op1"],pc))
        con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        con.execute("UPDATE stapregistratie SET afgerond_op=now(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg_c2))
        check("F6-121-D07 zonder persoonlijk bewijs blijft de job order staan; projectie toont voltooid",
              jstat(jg[2])=="in_execution" and state(bc)["state"]=="complete")
        rec_="SELECT execution_input_case_record(%s,%s,%s,'/registraties',409,'Fictief: geweigerd',%s::jsonb,now()::text,%s,'B-2026-9999',%s)"
        con.execute(rec_,(pc,u["op1"],ops["op1"],Json({"stapcode":st2code}),"f122-a",st2code))
        con.execute(rec_,(pc,u["op2"],ops["op2"],Json({"stapcode":st2code}),"f122-b",st2code))
        eigen=doe("op1","SELECT execution_input_case_mine()")
        check("F6-122-C01 uitvoerder ziet alleen eigen zaken met reden, zonder inhoud",
              [(x["batchnummer"],x["reason"],x["status"]) for x in eigen]==[("B-2026-9999","Fictief: geweigerd","open")] and "payload" not in eigen[0],str(eigen))
        # #160 H1 (0287, D175): waar een zaak over gaat, receptfasen in de geschiedenis en herbewerking in het werkpakket.
        rec287="SELECT execution_input_case_record(%s,%s,%s,%s,409,'Fictief: geweigerd',%s::jsonb,now()::text,%s,%s,%s)"
        ba_nr=val("SELECT batchnummer FROM batch WHERE id=%s",(ba,))
        refused287=str(gid())
        con.execute(rec287,(pc,u["op1"],ops["op1"],f"/registraties/{reg1}/waarden",Json({"waarden":[]}),"d175-a",None,None))
        con.execute(rec287,(pc,u["op1"],ops["op1"],"/registraties",Json({"id":refused287}),refused287,ba_nr,st2code))
        con.execute(rec287,(pc,u["op1"],ops["op1"],f"/registraties/{refused287}/afronden",Json({}),"d175-b",None,None))
        con.execute(rec287,(pc,u["op1"],ops["op1"],"/lots",Json({"lotnummer":"L-2026-9999"}),"d175-c","B-2026-9999",None))
        con.execute(rec287,(pc,u["op1"],ops["op1"],"/overdracht",Json({}),"d175-d",None,None))
        con.execute(rec287,(pc,u["op1"],ops["op1"],"/registraties/geen-id/waarden",Json({}),"d175-e",None,None))
        con.execute(rec287,(pc,u["op2"],ops["op2"],f"/registraties/{refused287}/waarden",Json({}),"d175-f",None,None))
        ctx={x["request_key"]:x["context"] for x in doe("op1","SELECT execution_input_case_mine()")}
        kort=lambda c:(c["kind"],c["number"],c["step_code"],(c["recipe_phase"] or {}).get("element_code"))
        check("D175 0287 zaak bij een registratie noemt batch, stap en receptfase",kort(ctx["d175-a"])==("batch",ba_nr,st1code,"PH1") and ctx["d175-a"]["step_name"],str(ctx["d175-a"]))
        check("D175 0287 vervolginvoer na een geweigerde start neemt batch en stap uit de eigen startzaak",kort(ctx["d175-b"])==("batch",ba_nr,st2code,None),str(ctx["d175-b"]))
        check("D175 0287 lotvorming noemt het lot, niet de eerste batch",kort(ctx["d175-c"])[:2]==("lot","L-2026-9999") and ctx["d175-c"]["step_code"]==val("SELECT code FROM processtap WHERE is_lot_stap ORDER BY volgorde LIMIT 1"),str(ctx["d175-c"]))
        check("D175 0287 zonder context blijft onbekend onbekend",kort(ctx["d175-d"])==(None,None,None,None) and kort(ctx["d175-e"])==(None,None,None,None))
        case287=lambda k: val("SELECT id FROM execution_input_case WHERE request_key=%s",(k,))
        check("D175 0287 de startzaak van een ander telt niet",kort(val("SELECT execution_input_case_context(%s,%s)",(case287("d175-f"),u["op2"])))==(None,None,None,None))
        check("D175 0287 buiten het leesbereik geen batch of stap uit het pad",kort(val("SELECT execution_input_case_context(%s,gen_random_uuid())",(case287("d175-a"),)))==(None,None,None,None))
        check("D175 0287 de beoordelaar ziet dezelfde context",[kort(x["context"]) for x in doe("sup","SELECT execution_input_case_list(true)") if x["id"]==str(case287("d175-a"))]==[("batch",ba_nr,st1code,"PH1")])
        check("D175 0287 contextfunctie niet rechtstreeks voor de applicatie",not val("SELECT has_function_privilege('mes_app','fabriek.execution_input_case_context(uuid,uuid)','EXECUTE')"))
        phases287={str(r):p for r,p in con.execute("SELECT registration_id,recipe_phase FROM registration_recipe_phases(ARRAY[%s,%s,gen_random_uuid()]::uuid[])",(reg1,reg_c2)).fetchall()}
        check("D175 0287 receptfase en poging per registratie; onbekend geeft geen regel",set(phases287)=={str(reg1),str(reg_c2)} and (phases287[str(reg1)]["element_code"],phases287[str(reg1)]["attempt_no"])==("PH1",1)
              and phases287[str(reg_c2)]["element_code"]=="PH2",str(phases287))
        con.execute("SAVEPOINT d175_rework")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO herbewerking(batch_id,processtap_id,reden) VALUES (%s,%s,'Fictief: opnieuw')",(bc,st1))
        con.execute("SET LOCAL session_replication_role = origin")
        pakket287={b["batchnummer"]:b.get("rework","ontbreekt") for b in doe("op1","SELECT production_execution_package()")["batches"]}
        bc_nr=val("SELECT batchnummer FROM batch WHERE id=%s",(bc,))
        check("D175 0287 werkpakket noemt een open herbewerking met stap en reden",{k:v for k,v in (pakket287.get(bc_nr) or {}).items() if k!="id"}=={"processtap_code":st1code,"reason":"Fictief: opnieuw"},str(pakket287))
        con.execute("ROLLBACK TO SAVEPOINT d175_rework"); con.execute("RELEASE SAVEPOINT d175_rework")
        # #181 (0288, D176): herbewerking na voltooiing: niet meer "voltooid", zichtbaar in uitvoering en werkpakket; daarna weer voltooid.
        zicht288=lambda: ([x["state"] for x in doe("sup","SELECT control_recipe_execution_overview()") if x["batch_id"]==str(ba)],
                          [x["state"] for x in doe("op1","SELECT production_execution_package()")["batches"] if x["batch_id"]==str(ba)])
        check("D176 0288 voltooide batch zonder herbewerking blijft voltooid en uit de lijsten",state(ba)["state"]=="complete" and state(ba)["rework"] is None and zicht288()==([],[]))
        con.execute("SAVEPOINT d176_rework")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO herbewerking(batch_id,processtap_id,reden) VALUES (%s,%s,'Fictief: nogmaals')",(ba,st2))
        con.execute("SET LOCAL session_replication_role = origin")
        # De fixturebatch werd vastgehouden toen de laatste stap werd afgerond (C09); dat vasthouden staat nog open.
        check("D176 0288 vasthouden gaat voor herbewerking",state(ba)["state"]=="held" and state(ba)["rework"]["status"]=="open",str(state(ba)["state"]))
        hold288=val("SELECT id FROM batch_execution_hold WHERE batch_id=%s AND released_at IS NULL",(ba,))
        check("D176 0288 vasthouden is ook na voltooiing op te heffen",doe("sup",hr,(gid(),hold288,"Fictief: opgelost","fictief-f121"))["status"]=="released")
        check("D176 0288 open herbewerking na voltooiing: status, stap en reden",state(ba)["state"]=="rework" and (state(ba)["rework"]["status"],state(ba)["rework"]["processtap_code"],state(ba)["rework"]["reason"])==("open",st2code,"Fictief: nogmaals"),str(state(ba)["rework"]))
        check("D176 0288 open herbewerking staat in de uitvoering en het werkpakket",zicht288()==(["rework"],["rework"]),str(zicht288()))
        con.execute("ROLLBACK TO SAVEPOINT d176_rework"); con.execute("RELEASE SAVEPOINT d176_rework")
        con.execute("SAVEPOINT d176_rework")
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("INSERT INTO herbewerking(batch_id,processtap_id,reden,status,ingetrokken_door,ingetrokken_op,ingetrokken_reden) VALUES (%s,%s,'Fictief: ingetrokken','ingetrokken',%s,now(),'Fictief')",(ba,st2,u["sup"]))
        con.execute("SET LOCAL session_replication_role = origin")
        check("D176 0288 een ingetrokken herbewerking telt niet",state(ba)["state"]=="complete" and state(ba)["rework"] is None)
        con.execute("ROLLBACK TO SAVEPOINT d176_rework"); con.execute("RELEASE SAVEPOINT d176_rework")
        # G-H1-B1-05 en 07 (0289, D177): de overige toestanden van een herbewerking, en vasthouden na voltooiing.
        def trial289(fn):
            con.execute("SAVEPOINT d177"); con.execute("SET LOCAL session_replication_role = replica")
            try: return fn()
            finally: con.execute("ROLLBACK TO SAVEPOINT d177"); con.execute("RELEASE SAVEPOINT d177")
        def order289(status="open",reg=None):
            con.execute("INSERT INTO herbewerking(batch_id,processtap_id,reden,status,stapregistratie_id) VALUES (%s,%s,'Fictief: 0289',%s,%s)",(ba,st2,status,reg))
        origin289=lambda: con.execute("SET LOCAL session_replication_role = origin")
        def release289():
            # Het vasthouden van C09 (van vóór de voltooiing) eerst opheffen.
            con.execute("UPDATE batch_execution_hold SET release_request_id=%s,release_reason='Fictief: klaar',released_by=held_by,released_at=now() WHERE batch_id=%s AND released_at IS NULL",(gid(),ba))
        reg289=val("SELECT id FROM stapregistratie WHERE batch_id=%s AND processtap_id=%s ORDER BY poging DESC LIMIT 1",(ba,st2))
        def rejected289():
            release289(); order289(); con.execute("UPDATE batch SET status='afgekeurd' WHERE id=%s",(ba,)); origin289()
            return state(ba)["state"],state(ba)["rework"],zicht288()
        check("D177 0289 afgekeurde batch met open herbewerking: afgekeurd, geen herbewerking meer",trial289(rejected289)==("aborted",None,([],[])))
        def quality289(inspection):
            release289(); order289("gestart",reg289)
            con.execute("DELETE FROM keuring WHERE stapregistratie_id=%s",(reg289,))
            if inspection: con.execute("INSERT INTO keuring(stapregistratie_id) VALUES (%s)",(reg289,))
            origin289(); return state(ba)["state"],(state(ba)["rework"] or {}).get("status")
        check("D177 0289 opnieuw gedaan en wacht op Kwaliteit: nog herbewerking",trial289(lambda:quality289(True))==("rework","quality"),str(trial289(lambda:quality289(True))))
        check("D177 0289 opnieuw gedaan zonder open keuring: voltooid",trial289(lambda:quality289(False))==("complete",None),str(trial289(lambda:quality289(False))))
        def validity289():
            release289(); order289(); con.execute("UPDATE job_dispatch SET released_at=now()-interval '2 hours',valid_until=now()-interval '1 hour'"); origin289()
            pak=doe("op1","SELECT production_execution_package()")
            return [(b["valid_until"]==pak["offline_valid_until"]) for b in pak["batches"] if b["batch_id"]==str(ba)],[b["valid_until"]<pak["offline_valid_until"] for b in pak["batches"] if b["job_status"]!="completed"]
        g289=trial289(validity289)
        check("D177 0289 einde werkvrijgave geldt niet voor een herbewerking na voltooiing, wel voor lopend werk",g289[0]==[True] and g289[1] and all(g289[1]),str(g289))
        def package289():
            release289(); order289(); origin289()
            b=next(b for b in doe("op1","SELECT production_execution_package()")["batches"] if b["batch_id"]==str(ba))
            return b["attempts"].get(st2code),b["rework"]["id"],str(val("SELECT id FROM herbewerking WHERE batch_id=%s AND status='open'",(ba,))),val("SELECT execution_start_expectation(%s,NULL,%s)",(ba,st2code)),val("SELECT count(*) FROM stapregistratie WHERE batch_id=%s AND processtap_id=%s",(ba,st2))
        p289=trial289(package289)
        check("D177 0289 pakket noemt aantal starts en herbewerkingsopdracht, gelijk aan de verwachting",p289[0]==p289[4]>0 and p289[1]==p289[2] and p289[3]=={"attempt":p289[4]+1,"rework_id":p289[2]},str(p289))
        def holding289():
            uit=[]; release289(); origin289()
            con.execute("SAVEPOINT h"); als("sup")
            try: con.execute(hs,(gid(),ba,"Fictief: 0289","fictief-f121")); uit.append("wel")
            except psycopg.Error as e: uit.append("open herbewerking" in str(e))
            con.execute("ROLLBACK TO SAVEPOINT h"); con.execute("RESET ROLE")
            con.execute("SET LOCAL session_replication_role = replica"); order289(); origin289()
            hid=gid(); uit.append(doe("sup",hs,(hid,ba,"Fictief: 0289","fictief-f121"))["status"]); uit.append((state(ba)["state"],zicht288()))
            uit.append([b["held"] for b in doe("op1","SELECT production_execution_package()")["batches"] if b["batch_id"]==str(ba)])
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE herbewerking SET status='gestart',stapregistratie_id=%s WHERE batch_id=%s AND status='open'",(reg289,ba)); con.execute("DELETE FROM keuring WHERE stapregistratie_id=%s",(reg289,)); origin289()
            uit.append((state(ba)["state"],zicht288()[0],val("SELECT batch_klaar_voor_lot(%s)",(ba,))))
            uit.append(doe("sup",hr,(gid(),hid,"Fictief: klaar","fictief-f121"))["status"]); uit.append((state(ba)["state"],zicht288()[0],val("SELECT batch_klaar_voor_lot(%s)",(ba,))))
            return uit
        v289=trial289(holding289)
        check("D177 0289 voltooide batch zonder herbewerking niet vast te houden",v289[0] is True,str(v289[0]))
        check("D177 0289 open herbewerking na voltooiing wel vast te houden, zichtbaar in uitvoering en werkpakket",v289[1]=="held" and v289[2]==("held",(["held"],["held"])) and v289[3]==[True],str(v289))
        check("D177 0289 blijft vastgehouden als de herbewerking klaar is: nog niet in een lot",v289[4]==("held",["held"],False),str(v289[4]))
        check("D177 0289 na vrijgeven voltooid en weer beschikbaar voor een lot",v289[5]=="released" and v289[6]==("complete",[],True),str(v289[5:]))
        # G-H1-B2-03 (0290, D178): intrekken heft het vasthouden niet op; vasthouden van vóór de voltooiing blijft zoals het was.
        def holdstate290(): return state(ba)["state"],zicht288()[0],val("SELECT batch_klaar_voor_lot(%s)",(ba,)),val("SELECT count(*) FROM batch_execution_hold WHERE batch_id=%s AND released_at IS NULL",(ba,))
        def withdraw290():
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE herbewerking SET status='ingetrokken',ingetrokken_reden='Fictief: niet nodig',ingetrokken_op=now(),ingetrokken_door=(SELECT id FROM gebruiker LIMIT 1) WHERE batch_id=%s AND status='open'",(ba,)); origin289()
        def withdrawn290():
            uit=[]; release289(); order289(); origin289(); hid=gid(); doe("sup",hs,(hid,ba,"Fictief: 0290","fictief-f121")); uit.append(holdstate290())
            withdraw290(); uit.append(holdstate290())
            uit.append([b["held"] for b in doe("op1","SELECT production_execution_package()")["batches"] if b["batch_id"]==str(ba)])
            uit.append([b["may_hold"] for b in doe("sup","SELECT control_recipe_execution_overview()") if b["batch_id"]==str(ba)])
            uit.append(doe("sup",hr,(gid(),hid,"Fictief: klaar","fictief-f121"))["status"]); uit.append(holdstate290())
            return uit
        w290=trial289(withdrawn290)
        check("D178 0290 ingetrokken herbewerking: blijft vastgehouden, zichtbaar en niet klaar voor een lot",w290[0]==("held",["held"],False,1) and w290[1]==("held",["held"],False,1) and w290[2]==[True] and w290[3]==[True],str(w290))
        check("D178 0290 daarna vrij te geven; dan voltooid en klaar voor een lot",w290[4]=="released" and w290[5]==("complete",[],True,0),str(w290[4:]))
        def before290():
            # C09: vastgehouden vóór de voltooiing. Een herbewerking van vóór dat vasthouden, later ingetrokken, verandert daar niets aan.
            uit=[holdstate290()]; order289(); con.execute("UPDATE herbewerking SET aangemaakt_op=(SELECT held_at-interval '1 minute' FROM batch_execution_hold WHERE batch_id=%s AND released_at IS NULL) WHERE batch_id=%s AND status='open'",(ba,ba))
            withdraw290(); uit.append(holdstate290()); return uit
        b290=trial289(before290)
        check("D178 0290 vasthouden van vóór de voltooiing: werking ongewijzigd",b290[0]==b290[1] and b290[0][0]=="complete" and b290[0][3]==1,str(b290))
        check("D177 0289 alleen de smalle functies voor de applicatie",[val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+x,)) for x in
              ("execution_start_expectation(uuid,uuid,text)","execution_start_expectation_check(uuid,integer,uuid)","lot_start_context_compare(uuid,uuid[])","lot_start_context_open(uuid)","lot_start_context_notices(text)","lot_start_context_acknowledge(uuid)",
               "lot_contract_context_on(uuid,uuid[])","batch_held_after_completion(uuid)")]==[True]*6+[False]*2 and not val("SELECT has_table_privilege('mes_app','fabriek.lot_start_context_notice','SELECT,INSERT,UPDATE,DELETE')"))
        d121(None,"D177 0289 melding is niet te wijzigen of te verwijderen","DO $$ BEGIN INSERT INTO fabriek.lot_start_context_notice(registration_id,shown_basis,changes) SELECT id,ARRAY[gen_random_uuid()],'[{}]' FROM fabriek.stapregistratie LIMIT 1; UPDATE fabriek.lot_start_context_notice SET changes='[1]'; END $$",(),"onveranderlijk","55000")
        check("D176 0288 alleen de smalle functies voor de applicatie",[val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+x,)) for x in
              ("batch_rework(uuid)","lot_contract_start_check(uuid,uuid)","lot_contract_application_context(uuid)","lot_equipment_problem_before_start(uuid,uuid,jsonb)")]==[True,True,False,False])
        check("D176 0288 onbekende lottoepassing heeft geen receptgegevens",val("SELECT lot_contract_application_context(gen_random_uuid())") is None)
        d121(None,"D176 0288 start voor een andere receptfase geweigerd","SELECT lot_contract_start_check(%s,gen_random_uuid())",(reg1,),"andere receptfase","55000")
        check("D175 0287 zonder open herbewerking is het veld leeg",[b.get("rework","ontbreekt") for b in doe("op1","SELECT production_execution_package()")["batches"] if b["batchnummer"]==bc_nr]==[None])
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\n#104/#105 (0185): route volgens de Control Recipe en lotvorming uit een work request (D130)")
    for signature in ("work_request_lot_candidates()","work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)","lot_control_recipe_read(text)"):
        check("F6-104-00 smalle app-interface "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    for signature in ("batch_route(uuid)","batch_has_control_recipe(uuid)","batch_in_route(uuid,uuid)","batch_route_vorige(uuid,uuid)","batch_route_eerste(uuid)"):
        check("F6-104-00 routehulp leesbaar zoals route() "+signature.split("(")[0],val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("F6-104-00 interne functie afgesloten work_request_lot_preview",not val("SELECT has_function_privilege('mes_app','fabriek.work_request_lot_preview(uuid)','EXECUTE')"))
    check("WP5.3 lot source evidence remains internal",
          not val("SELECT has_function_privilege('mes_app','fabriek.work_request_lot_batch_evidence(uuid)','EXECUTE')"))
    check("F6-104-00 geen directe tabeltoegang lot_control_recipe",not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_control_recipe',%s)",(pr,)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
    con.execute("BEGIN")
    try:
        owner=u1174["planner"]
        route3=con.execute("SELECT s.id,s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 3",(w_prod,)).fetchall()
        (st1,st1code),(st2,st2code),(st3,st3code)=route3
        pc=val("SELECT id FROM pc ORDER BY naam LIMIT 1")
        u={}
        for naam,rollen in (("op1",["operator"]),("sup",["shift_supervisor"]),("qa",["quality_approver"])):
            gid=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES (%s,'pending',wachtwoord_hash('fictief-f104')) RETURNING id",("f104."+naam,))
            for r_ in rollen: con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,%s)",(gid,r_))
            con.execute("INSERT INTO personnel_qualification(user_id,qualification_code,valid_from) VALUES (%s,'test_training','2026-01-01')",(gid,))
            u[naam]=gid
        ops={n:val("INSERT INTO operator(naam,actief,gebruiker_id) VALUES (%s,true,%s) RETURNING id",("F104 "+n,u[n])) for n in u}
        rec=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'F104-MBR',%s) RETURNING id",(w_prod,owner))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Fictief',%s) RETURNING id",(rec,owner))
        el={}
        el["P"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,kind,code,name,position) VALUES (%s,'procedure','P','Procedure',1) RETURNING id",(ver,))
        el["UP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'procedure','unit_procedure','UP','Eenheid',1) RETURNING id",(ver,el["P"]))
        el["OP"]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,'unit_procedure','operation','OP','Operatie',1) RETURNING id",(ver,el["UP"]))
        # Receptvolgorde wijkt af van de productroute: PH1 in de tweede stap, PH2 in de eerste; PH3 facultatief.
        for i,(code,stap,verplicht) in enumerate((("PH1",st2,True),("PH2",st1,True),("PH3",st3,False))):
            el[code]=val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required) VALUES (%s,%s,'operation','phase',%s,%s,%s,%s) RETURNING id",(ver,el["OP"],code,code,i+1,verplicht))
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) SELECT %s,%s,s.id,s.code,s.naam,s.niveau FROM processtap s WHERE s.id=%s",(ver,el[code],stap))
        con.execute("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s)",(ver,w_kg))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,3,true)",(ver,))
        con.execute("SET LOCAL session_replication_role = replica")
        con.execute("UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=%s",(ver,))
        review_id=val("""INSERT INTO recipe_review_round(recipe_version_id,round_no,change_no,matrix_version,snapshot,
                    required_reviews,contributors,created_by)
                VALUES (%s,1,0,1,jsonb_build_object('current',recipe_review_snapshot(%s)),ARRAY['engineering'],ARRAY[%s]::uuid[],%s)
                RETURNING id""",(ver,ver,owner,owner))
        rel=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,%s,'2026-01-01 00:00+01','2026-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver,review_id,owner))
        con.execute("SET LOCAL session_replication_role = origin")
        proof={n:val("SELECT session_proof FROM execution_session_login(%s,'fictief-f104',NULL)",("f104."+n,)) for n in u}
        def als(n):
            con.execute("SET LOCAL ROLE mes_app")
            if n in u: con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
            else: bind1174(n)
        def doe(n,sql,p=()):
            als(n)
            try: return val(sql,p)
            finally: con.execute("RESET ROLE")
        def d104(n,label,sql,p,bevat,state=None):
            con.execute("SAVEPOINT f104")
            try:
                if n: als(n)
                faalt(label,sql,p,bevat=bevat,sqlstate=state)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT f104"); con.execute("RELEASE SAVEPOINT f104"); con.execute("RESET ROLE")
        als("planner")
        o=val("SELECT planning_order_create(%s,3000,%s,'2027-11-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
        con.execute("SELECT planning_order_release(%s,0)",(o,))
        wr=val("SELECT planning_request_create(%s,%s,%s,3,'')",(o,w_hal,rel))["id"]
        jg=[val("SELECT planning_job_create(%s,%s,1000,%s,now()-interval '1 hour',now()+interval '7 hours',%s)",(wr,rel,w_kg,i+1))["id"] for i in range(3)]
        bind1174("supervisor")
        val("SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",(jg,jg))
        con.execute("RESET ROLE")
        ba,bb,bc=(val("SELECT batch_id FROM job_order WHERE id=%s",(j,)) for j in jg)
        # #157 / 0243: blokkade melden en doorgaan op papier, alleen bij een blokkade door de receptinstellingen.
        nr157=val("SELECT batchnummer FROM batch WHERE id=%s",(ba,))
        st4code=val("SELECT s.code FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' AND s.id<>ALL(%s) ORDER BY r.plek LIMIT 1",(w_prod,[st1,st2,st3]))
        report157="SELECT start_block_report_create(%s,%s,%s,%s,NULL)"
        r_bound=doe("op1",report157,(nr157,st1code,"application_ambiguous",None))
        check("#157 eenduidig gekoppelde stap is geen blokkade door instellingen",
              r_bound["configuration_block"] is False and r_bound["paper_fallback_allowed"] is False)
        r_op=doe("op1",report157,(nr157,st4code,"application_ambiguous",None))
        check("#157 stap zonder receptfase per batch is een blokkade door instellingen; operator mag melden, niet uitwijken",
              r_op["configuration_block"] is True and r_op["paper_fallback_allowed"] is False)
        r_sup=doe("sup",report157,(nr157,st4code,"application_ambiguous","Fictief: geen receptfase"))
        check("#157 ploegleider krijgt de uitwijk aangeboden",r_sup["paper_fallback_allowed"] is True)
        d104("op1","#157 operator kan geen uitwijk vastleggen","SELECT paper_fallback_create(%s,'fictief')",(r_op["id"],),"ploegleider","42501")
        d104("sup","#157 geen uitwijk bij een eenduidig gekoppelde stap","SELECT paper_fallback_create(%s,'fictief')",(r_bound["id"],),"instellingen","55000")
        d104("sup","#157 uitwijk vraagt een reden","SELECT paper_fallback_create(%s,'  ')",(r_sup["id"],),"reden","22023")
        fb157=doe("sup","SELECT paper_fallback_create(%s,'Fictief: verder op papier')",(r_sup["id"],))
        check("#157 ploegleider legt doorgaan op papier vast",fb157 is not None)
        d104("sup","#157 één uitwijk per melding","SELECT paper_fallback_create(%s,'nogmaals')",(r_sup["id"],),"al doorgaan op papier","23505")
        r_other=doe("sup",report157,(nr157,st1code,"other","Fictief: scanner werkt niet"))
        check("#157 andere blokkade nooit een uitwijk",r_other["configuration_block"] is False)
        d104("op1","#157 andere blokkade vraagt een beschrijving",report157,(nr157,st1code,"other",None),"Beschrijf","22023")
        con.execute("SAVEPOINT p157")
        try:
            con.execute("SET LOCAL ROLE mes_app")
            con.execute("SELECT set_config('fabriek.execution_proof','',true)")
            faalt("#157 melden vraagt een persoonlijk bewijs",report157,(nr157,st1code,"application_ambiguous",None))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT p157"); con.execute("RELEASE SAVEPOINT p157"); con.execute("RESET ROLE")
        con.execute("SAVEPOINT r157")
        try:
            con.execute("SET LOCAL session_replication_role = origin")
            faalt("#157 meldingen zijn niet te wijzigen","UPDATE start_block_report SET detail='x' WHERE id=%s",(r_op["id"],))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT r157"); con.execute("RELEASE SAVEPOINT r157")
        con.execute("SET LOCAL ROLE mes_app")
        rows157=con.execute("SELECT reason_code,configuration_block,step_code,reports,paper_fallbacks FROM start_block_overview(30) WHERE product_code=(SELECT code FROM product WHERE id=%s) ORDER BY 1,2,3",(w_prod,)).fetchall()
        con.execute("RESET ROLE")
        check("#157 overzicht telt meldingen en uitwijken per reden en stap",
              ("application_ambiguous",True,st4code,2,1) in rows157 and ("application_ambiguous",False,st1code,1,0) in rows157
              and ("other",False,st1code,1,0) in rows157, rows157)
        for t157 in ("start_block_report","paper_fallback"):
            check("#157 geen directe schrijftoegang "+t157,not val("SELECT has_table_privilege('mes_app',%s,'INSERT') OR has_table_privilege('mes_app',%s,'UPDATE')",("fabriek."+t157,"fabriek."+t157)))
        check("#157 interne controle afgeschermd",not val("SELECT has_function_privilege('mes_app','fabriek.start_block_is_configuration(uuid,uuid)','EXECUTE')"))
        # 0214: read-only structural evidence. Owner fixture; no runtime activation or MOC proof.
        structure214="SELECT lot_procedure_structure(%s,%s)"
        rev214=val("SELECT control_recipe_current_revision(%s)",(ba,))
        check("WP5.3 0214 internal structure has no app grant",
              not val("SELECT has_function_privilege('mes_app','fabriek.lot_procedure_structure(uuid,uuid)','EXECUTE')"))
        check("WP5.3 0214 no explicit lot phase is not structural evidence",
              val(structure214,(rel,None))["blockers"]==["no_explicit_lot_phase"]
              and val(structure214,(rel,rev214))["blockers"]==["no_explicit_lot_phase"])
        check("WP5.3 0214 invalid release or revision never falls back",
              val(structure214,(val("SELECT gen_random_uuid()"),None))["blockers"]==["invalid_source"]
              and val(structure214,(rel,val("SELECT gen_random_uuid()")))["blockers"]==["invalid_source"])
        con.execute("SAVEPOINT lot_structure214")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            lot_occurrences214=[]
            for pos,code,stepcode in ((4,"LOT_FORM_214","PS16"),(5,"LOT_FINISH_214","PS18")):
                occurrence214=val("""INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position)
                       VALUES (%s,%s,'operation','phase',%s,%s,%s) RETURNING id""",(ver,el["OP"],code,code,pos))
                binding214=val("""INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level)
                       SELECT %s,%s,s.id,s.code,s.naam,'lot' FROM processtap s WHERE s.code=%s RETURNING id""",(ver,occurrence214,stepcode))
                snapshot214=val("""INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
                       SELECT %s,%s,%s,%s,true,s.id,s.code,s.naam,'lot' FROM processtap s WHERE s.code=%s RETURNING id""",
                       (rev214,occurrence214,code,code,stepcode))
                lot_occurrences214.append((occurrence214,binding214,snapshot214))
            con.execute("SET LOCAL session_replication_role = origin")
            mbr214=val(structure214,(rel,None))
            cr214=val(structure214,(rel,rev214))
            check("WP5.3 0214 structural lot order comes from the released procedure",
                  mbr214["scope"]=="structure_only" and cr214["scope"]=="structure_only"
                  and mbr214["blockers"]==cr214["blockers"]==[]
                  and [p["step_code"] for p in mbr214["lot_steps"]]==["PS16","PS18"]
                  and mbr214["structure"]==cr214["structure"])
            check("WP5.3 0214 release binding and CR snapshot keep separate exact provenance",
                  [(p["occurrence_id"],p["source_step_id"]) for p in mbr214["lot_steps"]]
                  ==[(str(o),str(b)) for o,b,s in lot_occurrences214]
                  and [(p["occurrence_id"],p["source_step_id"]) for p in cr214["lot_steps"]]
                  ==[(str(o),str(s)) for o,b,s in lot_occurrences214])
            # 0217: isolated partial semantic proof, not a released operational lot.
            requirements217="SELECT lot_procedure_requirements(%s::uuid,%s::uuid)"
            compare217="SELECT lot_procedure_requirements_compare(%s::uuid,%s::uuid,%s::uuid)"
            check("WP5.3 0217 internal requirements have no app grant",
                  not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,))
                          for sig in ("lot_procedure_requirements(uuid,uuid)","lot_procedure_requirements_compare(uuid,uuid,uuid)")))
            check("WP5.3 0217 missing revision never matches",
                  val(compare217,(rel,rel,None))["status"]=="unproven_source")
            con.execute("SAVEPOINT requirements217")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""INSERT INTO recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required)
                               VALUES (%s,%s,'LOT-I217',1,'Fictieve lotinstructie',true)""",(ver,lot_occurrences214[0][0]))
                con.execute("""UPDATE control_recipe_revision SET instructions=instructions||jsonb_build_array(
                               jsonb_build_object('code','LOT-I217','element_code','LOT_FORM_214','position',1,'text','Fictieve lotinstructie','confirmation_required',true))
                               WHERE id=%s""",(rev214,))
                con.execute("INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",
                            (ver,lot_occurrences214[0][0],lot_occurrences214[1][0]))
                con.execute("SET LOCAL session_replication_role = origin")
                matched217=val(compare217,(rel,rel,rev214))
                check("WP5.3 0217 matching partial requirements never authorize formation",
                      matched217["status"]=="requirements_match" and matched217["formation_authorized"] is False
                      and matched217["norm"]["requirements"]==matched217["batch"]["requirements"])
                apps217=matched217["norm"]["requirements"]["applications"]
                check("WP5.3 0217 lot-specific instruction not copied to other application",
                      any(i["code"]=="LOT-I217" and i["confirmation_required"] for i in apps217[0]["instructions"])
                      and not any(i["code"]=="LOT-I217" for i in apps217[1]["instructions"]))
                check("WP5.3 0217 explicit lot dependency captured",
                      {"predecessor":"LOT_FORM_214","successor":"LOT_FINISH_214"} in matched217["norm"]["requirements"]["dependencies"])
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""UPDATE control_recipe_revision SET instructions=(SELECT jsonb_agg(
                    CASE WHEN i->>'code'='LOT-I217' THEN i||'{"text":"Afwijkend"}'::jsonb ELSE i END)
                    FROM jsonb_array_elements(instructions) i) WHERE id=%s""",(rev214,))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.3 0217 changed snapshot instruction differs",
                      val(compare217,(rel,rel,rev214))["status"]=="requirements_differ")
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""UPDATE control_recipe_revision SET instructions=(SELECT coalesce(jsonb_agg(i),'[]'::jsonb)
                    FROM jsonb_array_elements(instructions) i WHERE i->>'code'<>'LOT-I217') WHERE id=%s""",(rev214,))
                con.execute("SET LOCAL session_replication_role = origin")
                missing217=val(compare217,(rel,rel,rev214))
                check("WP5.3 0217 missing snapshot instruction blocks partial comparison",
                      missing217["status"]=="unproven_source" and "instruction_identity_mismatch" in missing217["batch"]["blockers"])
            finally:
                con.execute("ROLLBACK TO SAVEPOINT requirements217")
                con.execute("RELEASE SAVEPOINT requirements217")
            check("WP5.3 0217 fixture rollback preserves structural evidence",
                  val(structure214,(rel,rev214))==cr214)
            # 0218: fixed/linear parameter source comparison; all injected evidence rolls back.
            compare218="SELECT lot_procedure_parameters_compare(%s::uuid,%s::uuid,%s::uuid)"
            check("WP5.3 0218 parameter functions have no app grant",
                  not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,))
                          for sig in ("lot_procedure_parameters(uuid,uuid)","lot_procedure_parameters_compare(uuid,uuid,uuid)")))
            check("WP5.3 0218 missing revision is unproven",
                  val(compare218,(rel,rel,None))["status"]=="unproven_source")
            con.execute("SAVEPOINT parameters218")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                field218=val("""INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer)
                      SELECT s.id,'F104-LOT-218','Fictief gewicht','gewicht','kg',
                        coalesce((SELECT max(v.volgnummer) FROM veld v WHERE v.processtap_id=s.id),0)+1
                      FROM processtap s WHERE s.code='PS16' RETURNING id""")
                par218=val("""INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,
                     measurement_unit_id,frequency,required,responsible_activity,critical)
                     VALUES (%s,%s,'LOT-P218','Fictief gewicht','decimal','kg',%s,'per lot',true,'productie',true) RETURNING id""",
                     (ver,lot_occurrences214[0][0],w_kg))
                bind218=val("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,
                    veld_naam,veld_soort,veld_eenheid,veld_decimalen)
                    SELECT %s,%s,v.id,v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen FROM veld v WHERE v.id=%s RETURNING id""",
                    (ver,par218,field218))
                target218=val("""INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling)
                    VALUES (%s,%s,'decimal','target',10,'linear') RETURNING id""",(ver,par218))
                limit218=val("""INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling)
                    VALUES (%s,%s,'decimal','process_limit',2,20,'fixed') RETURNING id""",(ver,par218))
                cp218=val("""INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,
                    measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
                    SELECT %s,p.id,p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,e.code,
                        b.veld_id,b.veld_code,b.veld_processtap_id FROM recipe_parameter p
                        JOIN recipe_parameter_binding b ON b.parameter_id=p.id
                        JOIN recipe_procedural_element e ON e.id=p.procedural_element_id WHERE p.id=%s RETURNING id""",(rev214,par218))
                con.execute("""UPDATE control_recipe_revision SET planned_quantity=2000 WHERE id=%s""",(rev214,))
                con.execute("""INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,
                    source_target,source_lower,source_upper,target_value,lower_value,upper_value)
                    SELECT %s,l.id,l.category,l.scaling,l.target_value,l.lower_value,l.upper_value,
                        control_recipe_scale(l.target_value,l.scaling,r.planned_quantity,r.reference_quantity),
                        control_recipe_scale(l.lower_value,l.scaling,r.planned_quantity,r.reference_quantity),
                        control_recipe_scale(l.upper_value,l.scaling,r.planned_quantity,r.reference_quantity)
                    FROM recipe_parameter_limit l CROSS JOIN control_recipe_revision r
                    WHERE l.parameter_id=%s AND r.id=%s""",(cp218,par218,rev214))
                con.execute("SET LOCAL session_replication_role = origin")
                matched218=val(compare218,(rel,rel,rev214))
                check("WP5.3 0218 fixed and linear source match never authorizes formation",
                      matched218["status"]=="parameters_match" and matched218["formation_authorized"] is False
                      and matched218["norm"]["parameters"]==matched218["batch"]["parameters"])
                p218=matched218["norm"]["parameters"]["applications"][0]["parameters"][0]
                check("WP5.3 0218 source value distinct from applied batch value",
                      p218["binding"]["field_id"]==str(field218) and p218["limits"][1]["source_target"]==10
                      and p218["limits"][1]["linear_reference"]["quantity"]==1000
                      and val("SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=%s AND recipe_parameter_limit_id=%s",(cp218,target218))==20)
                check("WP5.3 0218 lot parameter scoped to exact application",
                      not matched218["norm"]["parameters"]["applications"][1]["parameters"])
                identity237="SELECT lot_procedure_parameter_identities(%s)"
                identities237=val(identity237,(rel,))
                first237=identities237[0]
                parameter237=first237["parameters"][0]
                check("WP5.3 0237 exact released occurrence parameter and binding identities",
                      first237["occurrence_id"]==str(lot_occurrences214[0][0])
                      and parameter237["recipe_parameter_id"]==str(par218)
                      and parameter237["recipe_parameter_binding_id"]==str(bind218)
                      and parameter237["field_id"]==str(field218)
                      and parameter237["definition"]==p218)
                check("WP5.3 0237 limit IDs retain categories and source values, not applied batch values",
                      {x["category"]:x["recipe_parameter_limit_id"] for x in parameter237["limit_identities"]}
                      =={"target":str(target218),"process_limit":str(limit218)}
                      and parameter237["definition"]["limits"][1]["source_target"]==10)
                check("WP5.3 0237 another exact lot application has explicit empty parameters",
                      len(identities237)==2 and identities237[1]["occurrence_id"]!=first237["occurrence_id"]
                      and identities237[1]["parameters"]==[])
                check("WP5.3 0237 unknown release cannot infer parameter identities",
                      val(identity237,(val("SELECT gen_random_uuid()"),)) is None)
                check("WP5.3 0237 no runtime execute privilege",
                      not val("SELECT has_function_privilege('mes_app','fabriek.lot_procedure_parameter_identities(uuid)','EXECUTE')"))
                # The non-empty frozen projection is tested independently of formation.
                steps238=val("SELECT lot_procedure_structure(%s,NULL)->'lot_steps'",(rel,))
                contract238={"lot_applications":steps238,"parameter_identities":identities237,
                             "parameters":matched218["norm"]}
                project238="SELECT lot_contract_frozen_application_parameters(%s::jsonb,%s::integer,%s::jsonb)"
                check("WP5.3 0238 frozen nonempty application returns exact source parameter definitions",
                      val(project238,(Json(contract238),1,Json(steps238[0])))==first237["parameters"])
                check("WP5.3 0238 wrong application position never resolves parameters",
                      val(project238,(Json(contract238),2,Json(steps238[0]))) is None)
                bad238=dict(contract238,parameter_identities=[])
                check("WP5.3 0238 missing frozen parameter identity never returns empty proof",
                      val(project238,(Json(bad238),1,Json(steps238[0]))) is None)
                bad_first238=dict(first237,parameters=[dict(parameter237,definition=dict(p218,unit="FICTIVE"))])
                bad238=dict(contract238,parameter_identities=[bad_first238,*identities237[1:]])
                check("WP5.3 0238 conflicting frozen parameter definition is unproven",
                      val(project238,(Json(bad238),1,Json(steps238[0]))) is None)
                # D140 internal numerical fixture, not an operational release or measurement.
                rules239=[{"id":str(val("SELECT gen_random_uuid()")),"recipe_version_id":str(ver),
                           "occurrence_id":first237["occurrence_id"],"parameter_id":str(par218),
                           "category":category,"basis":basis}
                          for category,basis in (("target","batch_count"),("process_limit","fixed"))]
                count_contract239=dict(contract238,recipe_version_id=str(ver),scale_rules=rules239)
                count_sql239="SELECT lot_contract_count_limits(%s::jsonb,%s::integer,%s::jsonb,%s::integer,%s::integer)"
                def limits239(contract,actual=3,nominal=4):
                    return val(count_sql239,(Json(contract),1,Json(steps238[0]),actual,nominal))
                result239=limits239(count_contract239)
                by_category239={x["category"]:x for x in result239} if result239 is not None else {}
                check("WP5.3 0239 count-based target uses actual three of nominal four",
                      by_category239.get("target",{}).get("target")==7.5
                      and by_category239.get("target",{}).get("recipe_parameter_limit_id")==str(target218))
                check("WP5.3 0239 fixed process bounds remain unchanged",
                      by_category239.get("process_limit",{}).get("lower")==2
                      and by_category239.get("process_limit",{}).get("upper")==20
                      and by_category239.get("process_limit",{}).get("rule_id")==rules239[1]["id"])
                check("WP5.3 0239 zero actual or nominal count blocked",
                      limits239(count_contract239,0,4) is None and limits239(count_contract239,3,0) is None)
                check("WP5.3 0239 missing explicit scale rule blocked",
                      limits239(dict(count_contract239,scale_rules=rules239[:1])) is None)
                check("WP5.3 0239 duplicate scale rule blocked",
                      limits239(dict(count_contract239,scale_rules=rules239+[rules239[0]])) is None)
                check("WP5.3 0239 measured mass never substitutes batch count",
                      limits239(dict(count_contract239,scale_rules=[dict(rules239[0],basis="measured_mass"),rules239[1]])) is None)
                check("WP5.3 0239 foreign recipe scale rule blocked",
                      limits239(dict(count_contract239,scale_rules=[dict(rules239[0],recipe_version_id=str(val("SELECT gen_random_uuid()"))),rules239[1]])) is None)
                check("WP5.3 0239 fractional integer limit blocked",
                      limits239(dict(count_contract239,parameter_identities=[dict(first237,parameters=[dict(parameter237,definition=dict(p218,data_type="integer"))]),*identities237[1:]],
                                     parameters=dict(matched218["norm"],parameters=dict(matched218["norm"]["parameters"],applications=[dict(matched218["norm"]["parameters"]["applications"][0],parameters=[dict(p218,data_type="integer")]),*matched218["norm"]["parameters"]["applications"][1:]])))) is None)
                for label218,sql218,params218,blocker218 in (
                    ("changed applied target","UPDATE control_recipe_parameter_limit SET target_value=21 WHERE parameter_id=%s AND recipe_parameter_limit_id=%s",(cp218,target218),"limit_snapshot_value_mismatch"),
                    ("changed source bound","UPDATE control_recipe_parameter_limit SET source_lower=3 WHERE parameter_id=%s AND recipe_parameter_limit_id=%s",(cp218,limit218),"limit_snapshot_source_mismatch"),
                    ("missing category","DELETE FROM control_recipe_parameter_limit WHERE parameter_id=%s AND recipe_parameter_limit_id=%s",(cp218,limit218),"limit_snapshot_identity_mismatch"),
                    ("changed field identity","UPDATE control_recipe_parameter SET veld_code='OTHER' WHERE id=%s",(cp218,),"parameter_snapshot_content_mismatch"),
                    ("complex rule unproven","UPDATE control_recipe_parameter_limit SET scaling='rule' WHERE parameter_id=%s AND recipe_parameter_limit_id=%s",(cp218,target218),"unsupported_scaling_rule"),
                    ("missing binding","DELETE FROM recipe_parameter_binding WHERE id=%s",(bind218,),"missing_parameter_binding"),
                    ("changed reference","UPDATE control_recipe_revision SET reference_quantity=500 WHERE id=%s",(rev214,),"unproven_linear_reference"),
                ):
                    con.execute("SAVEPOINT parameter_variant218")
                    try:
                        con.execute("SET LOCAL session_replication_role = replica")
                        con.execute(sql218,params218)
                        con.execute("SET LOCAL session_replication_role = origin")
                        problem218=val(compare218,(rel,rel,rev214))
                        check("WP5.3 0218 "+label218,problem218["status"]=="unproven_source"
                              and blocker218 in (problem218["norm"]["blockers"]+problem218["batch"]["blockers"]))
                    finally:
                        con.execute("ROLLBACK TO SAVEPOINT parameter_variant218")
                        con.execute("RELEASE SAVEPOINT parameter_variant218")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT parameters218")
                con.execute("RELEASE SAVEPOINT parameters218")
            check("WP5.3 0218 fixture rollback preserves structural evidence",
                  val(structure214,(rel,rev214))==cr214)
            compare220="SELECT lot_procedure_compare(%s::uuid,%s::uuid,%s::uuid)"
            check("WP5.3 0220 combined comparison and request check have no app grant",
                  not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,))
                          for sig in ("lot_procedure_compare(uuid,uuid,uuid)",
                                      "work_request_lot_procedure_check(uuid)")))
            check("WP5.3 0220 exact revision required and unknown release blocked",
                  "missing_control_recipe_revision" in val(compare220,(rel,rel,None))["blockers"]
                  and "unproven_structure" in val(compare220,(rel,None,rev214))["blockers"])
            # 0219: explicit material requirement comparison, never actual material consumption.
            compare219="SELECT lot_procedure_materials_compare(%s::uuid,%s::uuid,%s::uuid)"
            check("WP5.3 0219 material functions have no app grant",
                  not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+sig,))
                          for sig in ("lot_procedure_materials(uuid,uuid)","lot_procedure_materials_compare(uuid,uuid,uuid)")))
            check("WP5.3 0219 missing revision is unproven",
                  val(compare219,(rel,rel,None))["status"]=="unproven_source")
            con.execute("SAVEPOINT materials219")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                md219=val("INSERT INTO material_definition(code) VALUES ('F104-MAT-219') RETURNING id")
                mv219=val("""INSERT INTO material_definition_version(material_definition_id,revision,name,unit,measurement_unit_id,created_by)
                            VALUES (%s,1,'Fictief materiaal','kg',%s,%s) RETURNING id""",(md219,w_kg,owner))
                mv2_219=val("""INSERT INTO material_definition_version(material_definition_id,revision,name,unit,measurement_unit_id,created_by)
                            VALUES (%s,2,'Fictief materiaal revisie 2','kg',%s,%s) RETURNING id""",(md219,w_kg,owner))
                form219=val("SELECT id FROM recipe_formula WHERE recipe_version_id=%s",(ver,))
                req219=val("""INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,
                      code,direction,quantity,unit,scaling,measurement_unit_id)
                      VALUES (%s,%s,%s,%s,'LOT-M219','input',10,'kg','linear',%s) RETURNING id""",
                      (ver,form219,lot_occurrences214[0][0],mv219,w_kg))
                fixed219=val("""INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,
                      code,direction,quantity,unit,scaling,measurement_unit_id)
                      VALUES (%s,%s,%s,%s,'LOT-F219','output',2,'kg','fixed',%s) RETURNING id""",
                      (ver,form219,el["OP"],mv219,w_kg))
                con.execute("UPDATE control_recipe_revision SET planned_quantity=2000 WHERE id=%s",(rev214,))
                con.execute("""INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,
                    direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
                    SELECT r.id,m.id,m.code,m.material_version_id,m.direction,m.scaling,m.quantity,
                        control_recipe_scale(m.quantity,m.scaling,r.planned_quantity,r.reference_quantity),
                        m.unit,m.measurement_unit_id,e.code
                    FROM recipe_material_requirement m JOIN recipe_procedural_element e ON e.id=m.procedural_element_id
                    CROSS JOIN control_recipe_revision r WHERE m.id IN (%s,%s) AND r.id=%s""",(req219,fixed219,rev214))
                con.execute("SET LOCAL session_replication_role = origin")
                matched219=val(compare219,(rel,rel,rev214))
                check("WP5.3 0219 fixed and linear source match never authorizes formation",
                      matched219["status"]=="materials_match" and matched219["formation_authorized"] is False
                      and matched219["norm"]["materials"]==matched219["batch"]["materials"])
                apps219=matched219["norm"]["materials"]["applications"]
                rows219={m["code"]:m for m in apps219[0]["materials"]}
                check("WP5.3 0219 exact material version and source separate from applied amount",
                      rows219["LOT-M219"]["material_version_id"]==str(mv219)
                      and rows219["LOT-M219"]["source_quantity"]==10
                      and rows219["LOT-M219"]["linear_reference"]["quantity"]==1000
                      and val("SELECT quantity FROM control_recipe_material WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,req219))==20
                      and val("SELECT quantity FROM control_recipe_material WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,fixed219))==2)
                check("WP5.3 0219 phase material isolated and ancestor requirement inherited",
                      [m["code"] for m in apps219[1]["materials"]]==["LOT-F219"])
                for label219,sql219,params219,blocker219 in (
                    ("changed applied quantity","UPDATE control_recipe_material SET quantity=21 WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,req219),"material_snapshot_value_mismatch"),
                    ("changed source quantity","UPDATE control_recipe_material SET source_quantity=11 WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,req219),"material_snapshot_source_mismatch"),
                    ("changed material version","UPDATE control_recipe_material SET material_version_id=%s WHERE revision_id=%s AND recipe_material_requirement_id=%s",(mv2_219,rev214,req219),"material_snapshot_source_mismatch"),
                    ("missing snapshot","DELETE FROM control_recipe_material WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,req219),"material_snapshot_identity_mismatch"),
                    ("missing unit","UPDATE recipe_material_requirement SET measurement_unit_id=NULL WHERE id=%s",(req219,),"unproven_material_unit"),
                    ("unallocated material","UPDATE recipe_material_requirement SET procedural_element_id=NULL WHERE id=%s",(req219,),"unallocated_material_scope"),
                    ("complex rule unproven","UPDATE control_recipe_material SET scaling='rule' WHERE revision_id=%s AND recipe_material_requirement_id=%s",(rev214,req219),"unsupported_material_scaling"),
                    ("changed reference","UPDATE control_recipe_revision SET reference_quantity=500 WHERE id=%s",(rev214,),"unproven_material_reference"),
                ):
                    con.execute("SAVEPOINT material_variant219")
                    try:
                        con.execute("SET LOCAL session_replication_role = replica")
                        con.execute(sql219,params219)
                        con.execute("SET LOCAL session_replication_role = origin")
                        problem219=val(compare219,(rel,rel,rev214))
                        check("WP5.3 0219 "+label219,problem219["status"]=="unproven_source"
                              and blocker219 in (problem219["norm"]["blockers"]+problem219["batch"]["blockers"]))
                    finally:
                        con.execute("ROLLBACK TO SAVEPOINT material_variant219")
                        con.execute("RELEASE SAVEPOINT material_variant219")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT materials219")
                con.execute("RELEASE SAVEPOINT materials219")
            check("WP5.3 0219 fixture rollback preserves structural evidence",
                  val(structure214,(rel,rev214))==cr214)
            combined220=val(compare220,(rel,rel,rev214))
            check("WP5.3 0220 all partial projections participate without formation authorization",
                  combined220["status"]=="projections_match" and combined220["blockers"]==[]
                  and combined220["formation_authorized"] is False,str(combined220["blockers"]))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE control_recipe_step SET execution_level=NULL WHERE id=%s",(lot_occurrences214[0][2],))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.3 0220 changed structural snapshot blocks combined comparison",
                  "unproven_structure" in val(compare220,(rel,rel,rev214))["blockers"])
            check("WP5.3 0214 unknown level and changed snapshot block structural proof",
                  {"unknown_execution_level","snapshot_structure_mismatch"}.issubset(val(structure214,(rel,rev214))["blockers"]))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("DELETE FROM control_recipe_step WHERE id=%s",(lot_occurrences214[1][2],))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.3 0214 missing snapshot remains explicit",
                  {"unbound_phase","snapshot_structure_mismatch"}.issubset(val(structure214,(rel,rev214))["blockers"]))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT lot_structure214")
            con.execute("RELEASE SAVEPOINT lot_structure214")
        check("WP5.3 0214 structural fixture rollback preserves original release and revision",
              val(structure214,(rel,None))["blockers"]==["no_explicit_lot_phase"]
              and val(structure214,(rel,rev214))["blockers"]==["no_explicit_lot_phase"])
        # 0220 (D150): the procedure check uses only the request's own norm release.
        request220="SELECT work_request_lot_procedure_check(%s::uuid)"
        open220=val(request220,(wr,))
        check("WP5.3 0220 open batches block and nothing is authorized",
              open220["norm_release_id"]==str(rel) and "batch_not_ready" in open220["blockers"]
              and open220["formation_authorized"] is False and "transition_status" not in open220)
        check("WP5.3 0220 unknown request fails closed",
              "request_not_open" in val(request220,(val("SELECT gen_random_uuid()"),))["blockers"])
        check("D150 transition interfaces and evidence are gone",
              val("SELECT to_regclass('fabriek.work_request_lot_transition_evidence')") is None
              and val("SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='fabriek' AND p.proname ~ '(^|_)lot_transition|_lot_transition_|transition_batch'")==0
              and not val("SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='fabriek' AND column_name='transition_evidence_id')"))
        # 0221: participant compatibility, isolated from missing CR snapshots of the simulated releases.
        con.execute("SAVEPOINT participant_compatibility221")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            versions221=[val("""INSERT INTO master_recipe_version
                (master_recipe_id,revision,name,created_by,lifecycle_status)
                VALUES (%s,%s,%s,%s,'released') RETURNING id""",(rec,n,"Fictieve deelnemer 0221-"+str(n),owner)) for n in (2,3)]
            releases221=[val("""INSERT INTO recipe_release
                (master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason)
                VALUES (%s,%s,gen_random_uuid(),clock_timestamp(),clock_timestamp()-interval '1 second',%s,
                        'Fictieve deelnemer 0221') RETURNING id""",(rec,v,owner)) for v in versions221]
            con.execute("SET LOCAL session_replication_role = origin")
            con.execute("CREATE TEMP TABLE participant_evidence221(batch_id uuid, release_id uuid, ready boolean)")
            con.execute("""INSERT INTO participant_evidence221 VALUES
                (gen_random_uuid(),%s,true),(gen_random_uuid(),%s,true)""",tuple(releases221))
            con.execute("""CREATE OR REPLACE FUNCTION work_request_lot_batch_evidence(request_id uuid)
                RETURNS TABLE(batch_id uuid,batch_number text,batch_status text,job_code text,job_status text,
                              sequence_no integer,control_code text,revision integer,revision_id uuid,
                              recipe_version_id uuid,recipe_release_id uuid,ready boolean)
                LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
                    SELECT f.batch_id,NULL::text,NULL::text,NULL::text,NULL::text,NULL::integer,
                           NULL::text,NULL::integer,NULL::uuid,r.recipe_version_id,f.release_id,f.ready
                    FROM pg_temp.participant_evidence221 f JOIN recipe_release r ON r.id=f.release_id
                $$""")
            participant_blocker221="participating_revision_incompatibility"
            check("WP5.3 0221 participants without a rule are not incompatible",
                  participant_blocker221 not in val(request220,(wr,))["blockers"])
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("""INSERT INTO recipe_compatibility_rule(recipe_version_id,other_recipe_version_id,reason)
                           VALUES (%s,%s,'Fictieve wederzijdse incompatibiliteit')""",tuple(versions221))
            con.execute("SET LOCAL session_replication_role = origin")
            blocked221=val(request220,(wr,))
            check("WP5.3 0221 a rule between ready participants blocks",
                  blocked221["norm_release_id"]==str(rel)
                  and participant_blocker221 in blocked221["blockers"]
                  and blocked221["formation_authorized"] is False)
            con.execute("UPDATE participant_evidence221 SET ready=false WHERE release_id=%s",(releases221[1],))
            not_ready221=val(request220,(wr,))
            check("WP5.3 0221 a non-ready source blocks separately",
                  participant_blocker221 not in not_ready221["blockers"]
                  and "batch_not_ready" in not_ready221["blockers"])
        finally:
            con.execute("ROLLBACK TO SAVEPOINT participant_compatibility221")
            con.execute("RELEASE SAVEPOINT participant_compatibility221")
        # 0196: use this explicit, freshly released fixture; never silently skip.
        revision196=val("SELECT control_recipe_current_revision(%s)",(ba,))
        step196=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH1'",(revision196,))
        foreign196=val("SELECT id FROM control_recipe_step WHERE revision_id=control_recipe_current_revision(%s) AND element_code='PH1'",(bb,))
        check("WP5.2b 0196 niveau bevroren bij werkvrijgave",val("SELECT execution_level FROM control_recipe_step WHERE id=%s",(step196,))=="batch")
        before196=val("SELECT count(*) FROM stapregistratie")
        check("WP5.2b selectie geeft uitsluitend volgende poging",val("SELECT control_recipe_occurrence_start_selection(%s,%s,%s)",(ba,revision196,step196))==1)
        check("WP5.2b selectie maakt geen registratie",val("SELECT count(*) FROM stapregistratie")==before196)
        select196="SELECT control_recipe_occurrence_start_selection(%s,%s,%s)"
        d104(None,"WP5.2b startselectie verouderde revisie",select196,(ba,val("SELECT control_recipe_current_revision(%s)",(bb,)),step196),"ondertussen gewijzigd","40001")
        d104(None,"WP5.2b startselectie vreemde stap",select196,(ba,revision196,foreign196),"Geen geldige batchtoepassing","23514")
        d104("op1","WP5.2b startselectie directe operatoraanroep geweigerd",select196,(ba,revision196,step196),"permission denied","42501")
        nr=lambda b: val("SELECT batchnummer FROM batch WHERE id=%s",(b,))
        rt=con.execute("SELECT s.code,r.plek,r.required FROM batch_route(%s) r JOIN processtap s ON s.id=r.processtap_id ORDER BY r.plek",(ba,)).fetchall()
        check("F6-104-A01 batch met Control Recipe volgt de receptvolgorde, facultatieve fase zichtbaar",rt==[(st2code,1,True),(st1code,2,True),(st3code,3,False)],str(rt))
        wv=lambda code: [x[0] for x in con.execute("SELECT nummer FROM werkvoorraad(%s)",(code,)).fetchall()]
        check("F6-104-A02 werkvoorraad: de eerste receptstap staat klaar, de eerste productstap niet",nr(ba) in wv(st2code) and nr(ba) not in wv(st1code))
        def start(stap,b):  # batchstart vraagt een persoonlijk bewijs (job order naar in_execution)
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
            return val("INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id) VALUES (%s,%s,1,%s,%s) RETURNING id",(stap,b,pc,ops["op1"]))
        d104(None,"F6-104-A03 start in de eerste productstap geweigerd (niet de eerste receptstap)",
             "INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id) VALUES (%s,%s,1,%s,%s)",(st1,ba,pc,ops["op1"]),"begin met "+st2code)
        def klaar(reg):
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
            con.execute("UPDATE stapregistratie SET afgerond_op=clock_timestamp(),afgerond_door=%s,status='afgerond' WHERE id=%s",(ops["op1"],reg))
            con.execute("SELECT set_config('fabriek.execution_proof','',true)")
        def doorloop(b):
            klaar(start(st2,b)); klaar(start(st1,b))
        # 0196: real execution captures the start baseline; the earlier selection is stale.
        # 0197: the private start uses the selected occurrence through the release/start transition.
        start197="SELECT control_recipe_occurrence_start(%s,%s,%s,%s,%s,%s)"
        id197=val("SELECT gen_random_uuid()")
        args197=(ba,revision196,step196,pc,ops["op1"],id197)
        d104("op1","WP5.2b 0197 operator heeft geen directe runtimegrant",start197,args197,"permission denied","42501")
        con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
        d104(None,"WP5.2b 0197 vreemde toepassing geweigerd",start197,(ba,revision196,foreign196,pc,ops["op1"],id197),"Geen geldige batchtoepassing","23514")
        check("WP5.2b 0197 geweigerde start laat geen registratie achter",val("SELECT count(*) FROM stapregistratie WHERE id=%s",(id197,))==0)
        first196=val(start197,args197)
        check("WP5.2b 0197 atomaire start retourneert gevraagd registratie-ID",first196==id197)
        started_revision196=val("SELECT control_recipe_current_revision(%s)",(ba,))
        started_step196=val("SELECT e.control_recipe_step_id FROM control_recipe_execution_step e JOIN control_recipe_execution_link l ON l.id=e.execution_link_id WHERE l.stapregistratie_id=%s",(first196,))
        check("WP5.2b 0197 exacte toepassing behouden over startrevisie",val("SELECT procedural_element_id FROM control_recipe_step WHERE id=%s",(started_step196,))==val("SELECT procedural_element_id FROM control_recipe_step WHERE id=%s",(step196,)))
        check("WP5.2b 0197 eerste poging atomair vastgelegd",val("SELECT poging FROM stapregistratie WHERE id=%s",(first196,))==1)
        d104(None,"WP5.2b 0197 oude selectie kan niet opnieuw starten",start197,args197,"ondertussen gewijzigd","40001")

        check("WP5.2b 0196 niveau bevroren bij batchstart",val("SELECT execution_level FROM control_recipe_step WHERE id=%s",(started_step196,))=="batch")
        check("WP5.2b 0196 selectie na echte start geeft poging 2",val(select196,(ba,started_revision196,started_step196))==2)
        other196=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH2'",(started_revision196,))
        check("WP5.2b 0196 andere toepassing behoudt poging 1",val(select196,(ba,started_revision196,other196))==1)
        d104(None,"WP5.2b 0196 vrijgavebaseline na start verouderd",select196,(ba,revision196,step196),"ondertussen gewijzigd","40001")
        # Simulate incomplete historical evidence in an owner-only rollback fixture.
        con.execute("SAVEPOINT missing196")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("DELETE FROM control_recipe_execution_step WHERE execution_link_id=(SELECT id FROM control_recipe_execution_link WHERE stapregistratie_id=%s)",(first196,))
            con.execute("SET LOCAL session_replication_role = origin")
            d104(None,"WP5.2b 0196 onzekere historie blokkeert selectie",select196,(ba,started_revision196,started_step196),"Poginghistorie van deze toepassing is niet eenduidig","55000")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT missing196")
            con.execute("RELEASE SAVEPOINT missing196")
        check("WP5.2b 0196 herstel fixture behoudt poging 2",val(select196,(ba,started_revision196,started_step196))==2)
        klaar(first196)
        klaar(start(st1,ba))
        # 0198/0199: real runtime entry point and replay through the original release revision.
        rb199=val("SELECT control_recipe_current_revision(%s)",(bb,))
        sb199=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH1'",(rb199,))
        id199=val("SELECT gen_random_uuid()")
        start199="SELECT execution_occurrence_start(%s,%s,%s,%s,%s,%s,%s)"
        args199=(st2code,bb,rb199,sb199,pc,ops["op1"],id199)
        check("WP5.2b 0198 smalle runtime-interface",val("SELECT has_function_privilege('mes_app','fabriek.execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)','EXECUTE')"))
        check("WP5.2b 0199 geen directe toegang verzoekbewijs",not any(val("SELECT has_table_privilege('mes_app','fabriek.execution_occurrence_request',%s)",(pr,)) for pr in ("SELECT","INSERT","UPDATE","DELETE")))
        d104("op1","WP5.2b 0198 afwijkende processtapcode geweigerd",start199,(st1code,*args199[1:]),"Processtapcode past niet","23514")
        pkg201=doe("op1","SELECT production_execution_package()")
        batch201=next(x for x in pkg201["batches"] if x["batch_id"]==str(bb))
        phase201=next(x for x in batch201["steps"] if x["control_recipe_stap_id"]==str(sb199))
        check("WP5.2b 0201 werkpakket bevat exacte revisie en fase",batch201["control_recipe"]["revision_id"]==str(rb199) and phase201["element_code"]=="PH1" and phase201["element_name"]==val("SELECT element_name FROM control_recipe_step WHERE id=%s",(sb199,)))
        check("WP5.2b 0199 start via runtime",doe("op1",start199,args199)==id199)
        snap202=val("SELECT control_recipe_registration(%s)",(id199,))
        check("WP5.2b 0202 registratie toont vastgelegde fase",snap202["occurrence"]=={"element_code":"PH1","element_name":phase201["element_name"]})

        check("WP5.2b 0199 oorspronkelijke selectie blijft vastgelegd",one("SELECT requested_revision_id,requested_step_id,actor_id,workstation_id FROM execution_occurrence_request WHERE registration_id=%s",(id199,))==(rb199,sb199,u["op1"],pc))
        check("WP5.2b 0199 identiek verzoek retourneert bestaande registratie",doe("op1",start199,args199)==id199)
        current199=val("SELECT control_recipe_current_revision(%s)",(bb,))
        currentstep199=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH1'",(current199,))
        d104("op1","WP5.2b 0199 gewijzigde verzoekrevisie geweigerd",start199,(st2code,bb,current199,currentstep199,pc,ops["op1"],id199),"ander startverzoek","23514")
        check("WP5.2b 0199 replay maakt geen tweede registratie",val("SELECT count(*) FROM stapregistratie WHERE batch_id=%s AND processtap_id=%s",(bb,st2))==1)
        direct_compat="""INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id)
                          VALUES (%s,%s,1,%s,%s)"""
        d104(None,"WP5.2b 0203 compatibiliteitsstart dubbelt expliciete poging niet",
             direct_compat,(st2,bb,pc,ops["op1"]),"Poging moet 2","P0001")
        klaar(id199)
        compat=start(st1,bb)
        compat_snapshot=val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code='PH2'",(current199,))
        check("WP5.2b 0203 codegebaseerde start behoudt categorie en bewezen historie",
              one("SELECT control_recipe_step_id,procedural_element_id FROM stapregistratie WHERE id=%s",(compat,))==(None,None)
              and val(select196,(bb,current199,compat_snapshot))==2)
        d104(None,"WP5.2b 0203 expliciete poging dubbelt bestaande compatibiliteitspoging niet",
             """INSERT INTO stapregistratie(processtap_id,batch_id,poging,pc_id,operator_id,
                  control_recipe_step_id,procedural_element_id) VALUES (%s,%s,1,%s,%s,%s,%s)""",
             (st1,bb,pc,ops["op1"],compat_snapshot,el["PH2"]),"Poging moet 2","P0001")
        klaar(compat)
        check("F6-104-A04 na de verplichte receptstappen: voltooid en klaar voor een lot, zonder facultatieve fase",
              val("SELECT status FROM job_order WHERE id=%s",(jg[0],))=="completed" and val("SELECT batch_klaar_voor_lot(%s)",(ba,)))
        check("F6-104-A05 batch met Control Recipe staat niet in de PoC-lijst van de lotstap",
              nr(ba) not in wv(val("SELECT code FROM processtap WHERE is_lot_stap AND actief")))
        # Isoleer fictieve PS3–PS9–PS3 in de derde batch; de rest van de lotfixture blijft intact.
        con.execute("SAVEPOINT wp5_attempts")
        try:
            repeat_release=val("SELECT control_recipe_current_revision(%s)",(bc,))
            repeat_route=(("PH1","PS3"),("PH2","PS9"),("PH3","PS3"))
            con.execute("SET LOCAL session_replication_role = replica")
            for phase,code in repeat_route:
                con.execute("""UPDATE control_recipe_step x SET processtap_id=s.id,processtap_code=s.code,
                                  processtap_naam=s.naam,execution_level=s.niveau,required=true
                                FROM processtap s WHERE x.revision_id=%s AND x.element_code=%s AND s.code=%s""",
                            (repeat_release,phase,code))
                con.execute("""UPDATE recipe_step_binding x SET processtap_id=s.id,processtap_code=s.code,
                                  processtap_naam=s.naam,execution_level=s.niveau
                                FROM processtap s WHERE x.procedural_element_id=%s AND s.code=%s""",(el[phase],code))
            con.execute("SET LOCAL session_replication_role = origin")

            def snap(revision,phase):
                return val("SELECT id FROM control_recipe_step WHERE revision_id=%s AND element_code=%s",(revision,phase))
            def nieuw_id():
                return val("SELECT gen_random_uuid()")
            def intern_start(revision,phase,registration):
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
                return val(start197,(bc,revision,snap(revision,phase),pc,ops["op1"],registration))

            a_request=snap(repeat_release,"PH1")
            a_id,mid_id,b_id=(nieuw_id() for _ in range(3))
            start_compat="SELECT execution_step_start(%s,%s,%s,%s,%s,%s)"
            d104("op1","WP5.2b 0203 runtime oude start weigert PS3–PS9–PS3",
                 start_compat,("PS3",bc,None,pc,ops["op1"],a_id),"nog niet vrijgegeven","55000")
            d104("op1","WP5.2b 0203 runtime expliciete start weigert PS3–PS9–PS3",
                 start199,("PS3",bc,repeat_release,a_request,pc,ops["op1"],a_id),"nog niet vrijgegeven","55000")
            repeat_pkg=next(x for x in doe("op1","SELECT production_execution_package()")["batches"] if x["batch_id"]==str(bc))
            check("WP5.2b 0203 werkpakket biedt geen PS3-snapshot bij twee toepassingen",
                  {s["processtap_code"] for s in repeat_pkg["steps"]}=={"PS9"})

            als("planner")
            gate_order=val("SELECT planning_order_create(%s,1000,%s,'2027-12-01 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
            con.execute("SELECT planning_order_release(%s,0)",(gate_order,))
            gate_request=val("SELECT planning_request_create(%s,%s,%s,3,'')",(gate_order,w_hal,rel))["id"]
            candidate=val("""SELECT planning_job_create(%s,%s,1000,%s,now()-interval '1 hour',
                                                            now()+interval '7 hours',1)""",(gate_request,rel,w_kg))["id"]
            als("supervisor")
            werkvrijgave_rol=val("SELECT current_user")
            preview=val("SELECT work_release_preview(%s::uuid[])",([candidate],))["items"][0]
            denied=val("""SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],ARRAY[]::uuid[],
                                                     false,NULL,NULL,'fictief-f119')""",([candidate],))["items"][0]
            con.execute("RESET ROLE")
            check("WP5.2b 0203 beperkte werkvrijgave weigert herhaalde MBR-binding",
                  werkvrijgave_rol=="mes_app" and not preview["releasable"]
                  and "control_recipe_binding_invalid" in preview["blockers"]
                  and denied["outcome"]=="blocked" and "control_recipe_binding_invalid" in denied["blockers"]
                  and val("SELECT batch_id FROM job_order WHERE id=%s",(candidate,)) is None)
            check("WP5.2b 0203 beide PS3-toepassingen blijven MBR-vrijgaveblokkades",
                  val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='binding_step_repeated_unsupported'",(ver,))==2)

            ps3,ps9=(val("SELECT id FROM processtap WHERE code=%s",(code,)) for code in ("PS3","PS9"))
            con.execute("SAVEPOINT wp5_historie")
            try:
                unknown=nieuw_id()
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("""INSERT INTO stapregistratie(id,processtap_id,batch_id,poging,pc_id,operator_id)
                                VALUES (%s,%s,%s,1,%s,%s)""",(unknown,ps3,bc,pc,ops["op1"]))
                con.execute("SET LOCAL session_replication_role = origin")
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
                d104(None,"WP5.2b 0203 expliciete start weigert historische rij zonder koppeling",
                     start197,(bc,repeat_release,a_request,pc,ops["op1"],a_id),"Poginghistorie","55000")
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id) VALUES (%s,%s)",
                            (unknown,repeat_release))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.2b 0203 historische CR-link levert twee kandidaten zonder exact bewijs",
                      one("""SELECT resolution,candidate_count FROM control_recipe_execution_occurrence
                              WHERE stapregistratie_id=%s""",(unknown,))==("ambiguous",2))
                d104(None,"WP5.2b 0203 expliciete start weigert ambigue historische koppeling",
                     start197,(bc,repeat_release,a_request,pc,ops["op1"],a_id),"Poginghistorie","55000")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_historie")
                con.execute("RELEASE SAVEPOINT wp5_historie")

            check("WP5.2b 0203 interne eerste PS3 schrijft registratie",intern_start(repeat_release,"PH1",a_id)==a_id)
            r_start=val("SELECT control_recipe_current_revision(%s)",(bc,))
            a_start=snap(r_start,"PH1")
            check("WP5.2b 0203 identiteit staat op de rij uit de startbaseline",
                  r_start!=repeat_release and a_start!=a_request and
                  one("SELECT control_recipe_step_id,procedural_element_id,poging FROM stapregistratie WHERE id=%s",(a_id,))
                  ==(a_start,el["PH1"],1))
            insert_exact="""INSERT INTO stapregistratie(id,processtap_id,batch_id,lot_id,poging,pc_id,operator_id,
                                   control_recipe_step_id,procedural_element_id) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)"""
            def reject_exact(label,err,sqlstate,snapshot,phase,step=ps3,lot=None,batch_id=bc):
                failed=nieuw_id()
                d104(None,label,insert_exact,(failed,step,batch_id,lot,1,pc,ops["op1"],snapshot,phase),err,sqlstate)
                check(label+" laat geen rij of link achter",
                      one("""SELECT (SELECT count(*) FROM stapregistratie WHERE id=%s),
                                    (SELECT count(*) FROM control_recipe_execution_link WHERE stapregistratie_id=%s)""",
                          (failed,failed))==(0,0))
            reject_exact("WP5.2b 0203 dubbele poging vóór revisiewissel geweigerd","Poging moet 2","P0001",
                         a_start,el["PH1"])
            reject_exact("WP5.2b 0203 verouderde snapshot geweigerd","ondertussen gewijzigd","40001",a_request,el["PH1"])
            reject_exact("WP5.2b 0203 verkeerde processtap geweigerd","Ongeldige batchtoepassingsidentiteit","23514",
                         a_start,el["PH1"],step=ps9)
            reject_exact("WP5.2b 0203 vreemde batch geweigerd","Ongeldige batchtoepassingsidentiteit","23514",
                         a_start,el["PH1"],batch_id=bb)
            reject_exact("WP5.2b 0203 gemengde toepassing geweigerd","Ongeldige batchtoepassingsidentiteit","23514",
                         a_start,el["PH3"])
            reject_exact("WP5.2b 0203 snapshot zonder logische toepassing geweigerd","Ongeldige batchtoepassingsidentiteit","23514",
                         a_start,None)
            reject_exact("WP5.2b 0203 batch- en lotidentiteit gemengd geweigerd","Ongeldige batchtoepassingsidentiteit","23514",
                         a_start,el["PH1"],lot=nieuw_id())
            d104(None,"WP5.2b 0203 registratie-identiteit onveranderlijk",
                 "UPDATE stapregistratie SET procedural_element_id=%s WHERE id=%s",
                 (el["PH3"],a_id),"Alleen afronden","P0001")
            d104(None,"WP5.2b 0203 tweede PS3 wacht op PS9",start197,
                 (bc,r_start,snap(r_start,"PH3"),pc,ops["op1"],b_id),"Vorige verplichte batchtoepassing","55000")
            klaar(a_id)
            check("WP5.2b 0203 tussenstap PS9 kan starten na eerste toepassing",intern_start(r_start,"PH2",mid_id)==mid_id)
            klaar(mid_id)
            check("WP5.2b 0203 onvolledige verticale keten sluit job order niet af",
                  val("SELECT status FROM job_order WHERE id=%s",(jg[2],))=="in_execution")

            # Oefen de echte MOC-kopiefunctie met een fictieve eigenaar-aanvraag in deze savepoint.
            change_id=val("""INSERT INTO control_recipe_change(id,control_recipe_id,batch_id,job_order_id,base_revision_id,
                              recipe_version_id,change_class,item_kind,item_code,old_value,new_value,reason,required_approvals,
                              fingerprint,requested_by)
                            SELECT gen_random_uuid(),c.id,c.batch_id,c.job_order_id,%s,%s,3,'material_quantity','FIXTURE',
                                   '{"quantity":"1"}','{"quantity":"2"}','Fictieve toets revisiekopie',ARRAY['engineering'],
                                   repeat('a',64),%s FROM control_recipe c WHERE c.batch_id=%s RETURNING id""",
                          (r_start,ver,u["sup"],bc))
            r_change=val("SELECT control_recipe_change_apply(%s,%s)",(change_id,u["sup"]))
            a_change,b_change=(snap(r_change,phase) for phase in ("PH1","PH3"))
            check("WP5.2b 0203 MOC-kopie behoudt logische toepassing en maakt nieuwe snapshots",
                  r_change!=r_start and a_change!=a_start and
                  one("""SELECT a.procedural_element_id,b.procedural_element_id,b.execution_level
                           FROM control_recipe_step a CROSS JOIN control_recipe_step b WHERE a.id=%s AND b.id=%s""",
                      (a_change,b_change))==(el["PH1"],el["PH3"],"batch"))
            reject_exact("WP5.2b 0203 dubbele poging over revisies geweigerd","Poging moet 2","P0001",a_change,el["PH1"])
            con.execute("SAVEPOINT wp5_index")
            try:
                # Alleen de pogingcontrole uitschakelen om de onafhankelijke indexfout te bewijzen.
                con.execute("ALTER TABLE stapregistratie DISABLE TRIGGER stapregistratie_controle")
                duplicate=nieuw_id()
                d104(None,"WP5.2b 0203 toepassingsindex weigert dubbele poging over revisies",insert_exact,
                     (duplicate,ps3,bc,None,1,pc,ops["op1"],a_change,el["PH1"]),"stapreg_uniek_batchtoepassing","23505")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_index")
                con.execute("RELEASE SAVEPOINT wp5_index")
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
            d104(None,"WP5.2b 0203 rework voor herhaalde route blijft geblokkeerd",start197,
                 (bc,r_change,a_change,pc,ops["op1"],nieuw_id()),"Herbewerking van herhaalde","55000")
            check("WP5.2b 0203 tweede PS3 is eigen toepassing en schrijft poging 1",
                  intern_start(r_change,"PH3",b_id)==b_id and
                  con.execute("""SELECT a.id,a.poging,a.herbewerking_start,a.procedural_element_id,
                                        a.control_recipe_step_id,l.revision_id,e.control_recipe_step_id
                                   FROM stapregistratie a JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
                                   JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
                                  WHERE a.batch_id=%s AND a.processtap_id=%s ORDER BY a.gestart_op""",
                              (bc,ps3)).fetchall()==[(a_id,1,False,el["PH1"],a_start,r_start,a_start),
                                                    (b_id,1,False,el["PH3"],b_change,r_change,b_change)])
            check("WP5.2b 0203 0202-projectie houdt beide exacte fasen",
                  tuple(val("SELECT control_recipe_registration(%s)",(rid,))["occurrence"]["element_code"] for rid in (a_id,b_id))
                  ==("PH1","PH3"))
            # 0206: actual registration completion, exact evidence across MOC.
            progress206="SELECT occurrence_id,last_registration_id,last_attempt,state FROM control_recipe_occurrence_progress(%s,%s) ORDER BY route_position"
            complete206="SELECT control_recipe_occurrences_complete(%s,%s)"
            def voortgang206(rev):
                return con.execute(progress206,(bc,rev)).fetchall()
            check("WP5.2b 0206 eerste PS3 voltooit tweede PS3 niet",
                  voortgang206(r_change)==[(el["PH1"],a_id,1,"done"),(el["PH2"],mid_id,1,"done"),(el["PH3"],b_id,1,"running")])
            check("WP5.2b 0206 oude revisie geeft geen voortgang",
                  voortgang206(r_start)==[] and val(complete206,(bc,r_start)) is False)
            check("WP5.2b 0206 onvolledige batchprocedure niet voltooid",val(complete206,(bc,r_change)) is False)
            check("WP5.2b 0206 vreemde batch geeft geen voortgang",con.execute(progress206,(bb,r_change)).fetchall()==[] and val(complete206,(bb,r_change)) is False)
            d104("op1","WP5.2b 0206 geen runtimegrant voor interne voortgang",
                 progress206,(bc,r_change),"permission denied","42501")
            d104("op1","WP5.2b 0206 geen runtimegrant voor interne voltooiing",
                 complete206,(bc,r_change),"permission denied","42501")
            klaar(b_id)
            check("WP5.2b 0206 alle afzonderlijke toepassingen voltooid",
                  [row[3] for row in voortgang206(r_change)]==["done","done","done"]
                  and val(complete206,(bc,r_change)) is True)
            check("WP5.2b 0206 interne voltooiing sluit job order niet",
                  val("SELECT status FROM job_order WHERE id=%s",(jg[2],))=="in_execution"
                  and val("SELECT control_recipe_phases_complete(%s)",(bc,)) is False)
            check("WP5.2b 0206 lotgereedheid blijft gesloten via mes_app",
                  doe("op1","SELECT batch_klaar_voor_lot(%s)",(bc,)) is False)
            d104(None,"WP5.2b 0206 herwerkopdracht op herhaalde route geweigerd",
                 "SELECT maak_herbewerking(%s,'PS3','Fictief',%s)",(nr(bc),u["qa"]),
                 "Herbewerking van herhaalde","55000")
            con.execute("SAVEPOINT wp5_quality206")
            try:
                # Fictieve keuringen, maar persoonlijke besluiten via echte mes_app-interface.
                qa206=val("INSERT INTO keuring(stapregistratie_id) VALUES (%s) RETURNING id",(a_id,))
                qb206=val("INSERT INTO keuring(stapregistratie_id) VALUES (%s) RETURNING id",(b_id,))
                quality206="SELECT quality_decision_confirmed(%s,%s,'inspection',%s,%s,%s,NULL,'fictief-f104')"
                sv206={n:val("SELECT session_version FROM gebruiker WHERE id=%s",(u[n],)) for n in ("op1","qa")}
                check("WP5.2b 0206 operator mag keuring niet vrijgeven",
                      doe("op1",quality206,(u["op1"],sv206["op1"],qb206,"vrijgegeven",None))=="denied")
                check("WP5.2b 0206 persoonlijke vrijgave A telt niet voor B",
                      doe("qa",quality206,(u["qa"],sv206["qa"],qa206,"vrijgegeven",None))=="decided"
                      and [row[3] for row in voortgang206(r_change)]==["done","done","quality_blocked"]
                      and val(complete206,(bc,r_change)) is False)
                job208=val("SELECT control_recipe_execution_state_json(%s)",(bc,))
                ps3_phases=[phase for phase in job208["phases"] if phase["processtap_code"]=="PS3"]
                check("WP5.2b 0208 herhaalde PS3 heeft afzonderlijke joborderstatus per registratie",
                      [(phase["last_registration_id"],phase["last_attempt"],phase["progress_state"])
                       for phase in ps3_phases]==[(str(a_id),1,"done"),(str(b_id),1,"quality_blocked")])
                con.execute("SAVEPOINT wp5_quality_decision206")
                try:
                    check("WP5.2b 0206 persoonlijke afkeur B blokkeert batch",
                          doe("qa",quality206,(u["qa"],sv206["qa"],qb206,"afgekeurd","Fictieve afkeur"))=="decided"
                          and voortgang206(r_change)[2][3]=="quality_blocked"
                          and val(complete206,(bc,r_change)) is False
                          and val("SELECT status FROM batch WHERE id=%s",(bc,))=="afgekeurd")
                finally:
                    con.execute("ROLLBACK TO SAVEPOINT wp5_quality_decision206")
                    con.execute("RELEASE SAVEPOINT wp5_quality_decision206")
                check("WP5.2b 0206 persoonlijke vrijgave B voltooit exacte toepassing",
                      doe("qa",quality206,(u["qa"],sv206["qa"],qb206,"vrijgegeven",None))=="decided"
                      and val(complete206,(bc,r_change)) is True
                      and one("SELECT status,besloten_door FROM keuring WHERE id=%s",(qb206,))==("vrijgegeven",u["qa"]))
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_quality206")
                con.execute("RELEASE SAVEPOINT wp5_quality206")
            con.execute("SAVEPOINT wp5_rework210")
            try:
                order210="SELECT control_recipe_occurrence_rework_order(%s,%s,%s,%s,%s)"
                args210=(bc,r_change,a_change,a_id,"Fictieve herbewerking van de eerste PS3")
                d104("op1","WP5.2b 0210 geen runtimegrant voor toepassingsgebonden opdracht",
                     order210,args210,"permission denied","42501")
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["qa"],u["qa"]))
                d104(None,"WP5.2b 0210 opdracht op verkeerde PS3-poging geweigerd",order210,
                     (bc,r_change,a_change,b_id,"Fictieve verkeerde registratie"),"laatst geldig afgeronde","23514")
                # G-H3a-B9 F02: a legitimate writer state. The source completion is received after the order
                # transaction began (herbewerking.aangemaakt_op = now()) but before the writer checks it; the
                # recorded check moment (0272) is the boundary, so the genealogy reads this order as recorded.
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("UPDATE stapregistratie SET afgerond_ontvangen_op=clock_timestamp() WHERE id=%s",(a_id,))
                con.execute("SET LOCAL session_replication_role = origin")
                exact_order=val(order210,args210)
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
                d104(None,"WP5.2b 0210 tweede PS3 kan opdracht van eerste PS3 niet verbruiken",start197,
                     (bc,r_change,b_change,pc,ops["op1"],nieuw_id()),"past niet bij","55000")
                rework_id=nieuw_id()
                # G-H3a-B11: the follow-up comes from a PC whose clock is an hour behind; 0011 clamps the start to the
                # last completion of the batch (apparaat_moment lower bound), still before the server receipt.
                con.execute("SELECT set_config('fabriek.moment',(clock_timestamp()-interval '1 hour')::text,true)")
                intern_start(r_change,"PH1",rework_id)
                con.execute("SELECT set_config('fabriek.moment','',true)")
                check("G-H3a-B11 real start from a PC clock behind the server is clamped by 0011 and received later",
                      one("""SELECT f.gestart_op=(SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id=f.batch_id AND r.id<>f.id)
                               AND f.gestart_op<f.gestart_ontvangen_op FROM stapregistratie f WHERE f.id=%s""",(rework_id,))==(True,))
                check("WP5.2b 0210 exacte opdracht start tweede poging van alleen eerste PS3",
                      one("SELECT stapregistratie_id,status FROM herbewerking WHERE id=%s",(exact_order,))==(rework_id,"gestart")
                      and [row[2:] for row in voortgang206(r_change)]==[(2,"running"),(1,"rework_invalidated"),(1,"rework_invalidated")])
                check("G-H3a-B9 F02 real 0210 writer records order and start check moments after the order and its source receipt",
                      one("""SELECT h.aangemaakt_op<r.afgerond_ontvangen_op AND r.afgerond_ontvangen_op<=oc.checked_at
                               AND oc.checked_at<=sc.checked_at AND sc.registration_id=%s AND f.gestart_ontvangen_op<=sc.checked_at
                             FROM herbewerking h JOIN stapregistratie r ON r.id=%s JOIN stapregistratie f ON f.id=h.stapregistratie_id
                             JOIN rework_order_check oc ON oc.order_id=h.id AND oc.boundary='order'
                             JOIN rework_order_check sc ON sc.order_id=h.id AND sc.boundary='start' WHERE h.id=%s""",(rework_id,a_id,exact_order))==(True,))
                history210=val("SELECT genealogy_history(NULL,ARRAY[%s]::uuid[],true,'recorded')",(bc,))
                check("G-H3a-B9 F02 real 0210 writer: source received after the order transaction began reads as recorded",
                      history210["rework_orders"]["status"]=="recorded",
                      str({k:v.get("status") for k,v in history210.items()}))
                klaar(rework_id)
                # klaar clears personal proof; bind again to reach the dependency guard as the operator.
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["op1"],u["op1"]))
                d104(None,"WP5.2b 0210 herhaalde PS3 wacht op opnieuw gevalideerde PS9",start197,
                     (bc,r_change,b_change,pc,ops["op1"],nieuw_id()),"Vorige verplichte","55000")
                new_mid=nieuw_id()
                klaar(intern_start(r_change,"PH2",new_mid))
                new_last=nieuw_id()
                klaar(intern_start(r_change,"PH3",new_last))
                check("WP5.2b 0210 downstream-herhaling herstelt voortgang zonder tweede herwerkopdracht",
                      voortgang206(r_change)==[(el["PH1"],rework_id,2,"done"),(el["PH2"],new_mid,2,"done"),(el["PH3"],new_last,2,"done")])
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_rework210")
                con.execute("RELEASE SAVEPOINT wp5_rework210")
            con.execute("SAVEPOINT wp5_missing206")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("DELETE FROM control_recipe_execution_step WHERE execution_link_id=(SELECT id FROM control_recipe_execution_link WHERE stapregistratie_id=%s)",(b_id,))
                con.execute("SET LOCAL session_replication_role = origin")
                check("WP5.2b 0206 onzekere historie blokkeert voltooiing",val(complete206,(bc,r_change)) is False)
            finally:
                con.execute("ROLLBACK TO SAVEPOINT wp5_missing206")
                con.execute("RELEASE SAVEPOINT wp5_missing206")

        finally:
            con.execute("ROLLBACK TO SAVEPOINT wp5_attempts")
            con.execute("RELEASE SAVEPOINT wp5_attempts")
        check("WP5.2b 0203 rollback verwijdert fictieve pogingen en revisies",
              val("SELECT control_recipe_current_revision(%s)",(bc,))==repeat_release and
              one("""SELECT (SELECT count(*) FROM stapregistratie WHERE id IN (%s,%s,%s)),
                            (SELECT count(*) FROM control_recipe_execution_link WHERE stapregistratie_id IN (%s,%s,%s))""",
                  (a_id,mid_id,b_id,a_id,mid_id,b_id))==(0,0))

        pv=val("SELECT work_request_lot_preview(%s)",(wr,))
        check("F6-104-B01 work request met een lopende job order kan nog geen lot vormen",pv["blockers"]==["job_orders_open"] and pv["approval_required"] is True,str(pv))
        cand=[x for x in doe("op1","SELECT work_request_lot_candidates()") if x["work_request_id"]==str(wr)]
        check("F6-104-B01 lotstap toont het work request met de voltooide batches",len(cand)==1 and [b["ready"] for b in cand[0]["batches"]]==[True,True,False])
        fl="SELECT work_request_form_lot(%s,%s,%s,%s,%s,%s,%s,%s)"
        gid=lambda: val("SELECT gen_random_uuid()")
        d104("op1","F6-104-B02 lotvorming geweigerd zolang een job order loopt",fl,(gid(),wr,"L-2026-8101",None,None,pc,ops["op1"],gid()),"lopen nog job orders","55000")
        bind1174("supervisor")
        jc=val("SELECT change_no FROM job_order WHERE id=%s",(jg[2],))
        con.execute("SELECT work_release_cancel_confirmed(%s,%s,'Fictief: niet meer nodig','fictief-f119')",(jg[2],jc))
        con.execute("RESET ROLE")
        # Validate the shared preview and the locked recheck without activating the new path.
        cutoff225=val("SELECT statement_timestamp()")
        preview225="SELECT work_request_lot_contract_preview(%s,%s)"
        locked225="SELECT work_request_lot_contract_check_locked(%s,%s)"
        con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["sup"],u["sup"]))
        check("WP5.3 0225 unchanged preview and private 0213 lock recheck agree",
              val(preview225,(wr,cutoff225))==val(locked225,(wr,cutoff225)))
        check("WP5.3 0225 locked check is internal and does not authorize formation",
              val(locked225,(wr,cutoff225))["formation_authorized"] is False
              and not val("""SELECT has_function_privilege(
                  'mes_app','fabriek.work_request_lot_contract_check_locked(uuid,timestamptz)','EXECUTE')"""))

        con.execute("SAVEPOINT lot_contract_fixture226")
        try:
            con.execute("INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES ('F104-LOT-226',%s)",(w_hal,))
            # D150: the request's own norm release gets a lot formation phase, with the same phase in the frozen
            # Control Recipe of every completed batch and an exact review round (owner fixture, rolled back).
            con.execute("SET LOCAL session_replication_role = replica")
            candidate_version,candidate_release=ver,rel
            candidate_round=val("SELECT round_id FROM recipe_release WHERE id=%s",(rel,))
            phase226=val("""INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position)
                            VALUES (%s,%s,'operation','phase','FICTIVE-LOT226','Fictief lot',4) RETURNING id""",(ver,el["OP"]))
            candidate_formation=val("""INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,
                    processtap_code,processtap_naam,execution_level)
                SELECT %s,%s,p.id,p.code,p.naam,'lot' FROM processtap p WHERE p.code='PS16' RETURNING id""",(ver,phase226))
            con.execute("INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (%s,%s)",(ver,candidate_formation))
            con.execute("""UPDATE recipe_review_round SET snapshot=jsonb_build_object('current',recipe_review_snapshot(%s))
                           WHERE id=%s AND recipe_version_id=%s""",(ver,candidate_round,ver))
            for revision226 in [x[0] for x in con.execute("""SELECT revision_id FROM work_request_lot_batch_evidence(%s)
                                                            WHERE ready ORDER BY sequence_no""",(wr,)).fetchall()]:
                con.execute("""INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,
                        processtap_id,processtap_code,processtap_naam,execution_level)
                    SELECT %s,%s,'FICTIVE-LOT226','Fictief lot',true,s.id,s.code,s.naam,'lot' FROM processtap s WHERE s.code='PS16'""",
                    (revision226,phase226))
            con.execute("SET LOCAL session_replication_role = origin")
            def owner215(n,sql,params):
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof[n],u[n]))
                return val(sql,params)
            candidate_sources=val("SELECT work_request_lot_contract_sources(%s)",(wr,))
            cutoff=val("SELECT statement_timestamp()")
            preview=val("SELECT work_request_lot_contract_preview(%s,%s)",(wr,cutoff))
            check("D150 own norm with a lot formation phase matches the completed batches",
                  preview["procedure"]["blockers"]==[] and preview["procedure"]["norm_release_id"]==str(rel)
                  and len([b for b in preview["procedure"]["batches"] if b["ready"]])==2
                  and all(b["comparison"]["status"]=="projections_match" for b in preview["procedure"]["batches"] if b["ready"])
                  and preview["formation_authorized"] is False,str(preview))
            check("D150 same evidence under scoped locks",
                  owner215("sup","SELECT work_request_lot_contract_check_locked(%s,%s)",(wr,cutoff))==preview)
            # 0227: project exact formation and participant identities, without creating any lot.
            candidate_sql227="SELECT work_request_lot_contract_candidate_locked(%s,%s)"
            result227=owner215("sup",candidate_sql227,(wr,cutoff))
            contract227=result227["candidate"] or {}
            check("WP5.3 0227 exact released formation and review identities",
                  contract227.get("selected_release_id")==str(rel)
                  and contract227.get("original_release_id")==str(rel)
                  and contract227.get("recipe_version_id")==str(ver)
                  and contract227.get("review_round_id")==str(candidate_round)
                  and "transition_evidence_id" not in contract227
                  and contract227.get("formation",{}).get("step_binding_id")==str(candidate_formation)
                  and any(app["source_step_id"]==str(candidate_formation)
                          for app in contract227.get("lot_applications",[])),str(result227))
            check("WP5.3 0227 exact participant and original request source evidence",
                  contract227.get("source_evidence")==candidate_sources
                  and len(contract227.get("source_evidence",{}).get("jobs",[]))==2
                  and contract227.get("procedure_evidence")==preview["procedure"])
            check("WP5.3 0227 no formation limits is explicit, never a formation approval",
                  contract227.get("formation_limits")==[] and contract227.get("scale_rules")==[]
                  and result227["formation_authorized"] is False
                  and val("SELECT status FROM work_request WHERE id=%s",(wr,))=="planned"
                  and not val("SELECT EXISTS (SELECT 1 FROM lot_control_recipe WHERE work_request_id=%s)",(wr,)))
            con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["sup"],u["sup"]))
            d104(None,"WP5.3 0227 unknown request never returns a contract candidate",candidate_sql227,
                 (gid(),cutoff),"Onbekend work request","23503")
            future227=owner215("sup",candidate_sql227,(wr,val("SELECT statement_timestamp()+interval '1 day'")))
            check("WP5.3 0227 future cutoff fails closed",
                  future227["status"]=="blocked" and future227["candidate"] is None
                  and "invalid_measurement_cutoff" in future227["blockers"])
            check("WP5.3 0227 no runtime execute privilege",
                  not val("SELECT has_function_privilege('mes_app','fabriek.work_request_lot_contract_candidate_locked(uuid,timestamptz)','EXECUTE')"))
            # D142/D150: the server routes an activated request to the contract. Keep the
            # activation separate from the existing 0228 legacy-storage regressions.
            gateway235="SELECT execution_work_request_form_lot_contract(%s,%s,%s,%s,%s,%s,%s,%s)"
            args235=(gid(),wr,"L-2026-8101","Fictieve D142-vorming","fictief-f104",pc,ops["sup"],gid())
            con.execute("SAVEPOINT activation233")
            try:
                check("WP5.3 0233 nobody can write an activation via the runtime role",
                      not val("SELECT has_table_privilege('mes_app','fabriek.work_request_lot_activation','INSERT')"))
                d104("sup","WP5.3 0235 privileged gateway has no runtime grant",gateway235,
                     args235,"permission denied","42501")
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["sup"],u["sup"]))
                d104(None,"WP5.3 0235 unbound workstation refused",gateway235,
                     args235,"Werkstation komt niet overeen","42501")
                station_proof=val("SELECT execution_session_workstation(%s,%s)",(proof["sup"],pc))
                con.execute("SELECT execution_bind_transaction(%s,%s)",(station_proof,u["sup"]))
                d104(None,"WP5.3 0235 no inferred activation",gateway235,args235,"Duurzame lotactivering","55000")
                # The request existed before its norm got a formation phase: activate it as the owner,
                # exactly as the trigger does for a new request (D142).
                con.execute("""INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
                               VALUES (%s,%s,%s,%s)""",(wr,rel,rel,u["sup"]))
                d104(None,"D150 activation can only select the norm release",
                     """INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
                        VALUES (%s,%s,%s,%s)""",(gid(),rel,gid(),u["sup"]),"norm_release","23514")
                d104(None,"WP5.3 0233 activation cannot be modified",
                     "UPDATE work_request_lot_activation SET activated_at=clock_timestamp() WHERE work_request_id=%s",
                     (wr,),"onveranderlijk","55000")
                # D148: de bestaande vormingsingang stuurt een geactiveerd work request naar het contract;
                # zonder gebonden werkstation weigert de contractingang.
                d104("sup","D148 activated request: existing entry routes to the contract gateway",fl,args235,
                     "Werkstation komt niet overeen","42501")
                check("WP5.3 0235 refused execution leaves activation and source work intact",
                      val("SELECT work_request_lot_contract_sources(%s)",(wr,))==candidate_sources
                      and not val("SELECT EXISTS(SELECT 1 FROM lot WHERE id=%s)",(args235[0],)))
                # This fictive phase has no live fields in the positive subcase.
                con.execute("UPDATE veld SET actief=false WHERE processtap_id=(SELECT id FROM processtap WHERE code='PS16')")
                formed235=val(gateway235,args235)
                check("WP5.3 0235 scoped gateway uses the norm release and a server cutoff",
                      formed235["status"]=="formed" and val("""SELECT selected_release_id=%s AND measurement_cutoff IS NOT NULL
                          FROM lot_contract_snapshot WHERE lot_id=%s""",(rel,args235[0])))
                projection=doe("sup","SELECT lot_genealogy_read('L-2026-8101')")
                sections=projection["sections"] if projection else {}
                check("H3-T03 b D150 exact norm release and formation attempt",
                      sections and sections["contract"]["status"]=="recorded"
                      and sections["contract"]["data"]["selected_release"]["release_id"]==str(rel)
                      and sections["contract"]["data"]["transition"]=={"status":"not_applicable","data":None}
                      and sections["contract"]["data"]["formation_registration_id"]==str(args235[7]),
                      str({key:item["status"] for key,item in sections.items()}))
                for label,mutation in (
                    ("wrong frozen change", "UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs,0,job_change_no}','999')"),
                    ("missing frozen status", "UPDATE lot_contract_snapshot SET evidence=evidence #- '{candidate,source_evidence,jobs,0,job_status}'"),
                    ("wrong frozen batch status", """UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs,0,batch_status}','"in_lot"')"""),
                    ("duplicate source job", "UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs,1}',evidence#>'{candidate,source_evidence,jobs,0}')"),
                    ("missing composition entry", "UPDATE lot_control_recipe SET composition=composition-0"),
                    ("wrong route", """UPDATE lot_control_recipe SET lot_route='["FICTIVE"]'"""),
                    ("missing application", "DELETE FROM lot_contract_application"),
                    ("missing formation attempt", "DELETE FROM lot_contract_attempt"),
                    ("missing snapshot", "DELETE FROM lot_contract_snapshot"),
                ):
                    con.execute("SAVEPOINT negative_genealogy")
                    try:
                        con.execute("SET LOCAL session_replication_role=replica")
                        con.execute(mutation)
                        con.execute("SET LOCAL session_replication_role=origin")
                        invalid=doe("sup","SELECT lot_genealogy_read('L-2026-8101')")
                        if label=="missing application":
                            # G-H3a-B2 N03: attempts now point to applications that do not resolve: identical 404.
                            check("H3-T03 a/b "+label+" (dangling attempt application) gives 404 on both readers",
                                  invalid is None and doe("sup","SELECT lot_control_recipe_read('L-2026-8101')") is None)
                            continue
                        if label=="missing snapshot":
                            # G-H3a-B3 F02: the applications reference the vanished snapshot (0229 FK): identical 404.
                            check("H3-T03 a/b "+label+" (applications without their snapshot) gives 404 on both readers",
                                  invalid is None and doe("sup","SELECT lot_control_recipe_read('L-2026-8101')") is None)
                            continue
                        check("H3-T03 a/b "+label,invalid is not None
                              and invalid["sections"]["formation"]=={"status":"inconsistent","data":None}
                              and invalid["sections"]["contract"]["data"] is None
                              and doe("sup","SELECT lot_control_recipe_read('L-2026-8101')") is None)
                    finally:
                        con.execute("ROLLBACK TO negative_genealogy")
                        con.execute("RELEASE SAVEPOINT negative_genealogy")
                # H3a-B2 / B1-F03 (P0): every actual and claimed endpoint is resolved and authorized before
                # projection. Isolated owner fixtures under savepoint only; the positive formation stays intact.
                lot264=args235[0]
                foreign264=val("SELECT id FROM product WHERE id<>%s ORDER BY code LIMIT 1",(w_prod,))
                def copy264(table,key,over):
                    return val(f"""INSERT INTO {table} SELECT (jsonb_populate_record(NULL::{table},to_jsonb(x)||%s::jsonb)).*
                                   FROM {table} x WHERE id=%s RETURNING id""",(Json({k:(None if v is None else str(v)) for k,v in over.items()}),key))
                state264=("frozen_members","formation","contract","registrations","rework_orders","batch_decisions")
                # G-H3a-B5 R06: the complete expected section vector, not only the suppressed sections.
                positive264={"current_members":"recorded","formation":"recorded","frozen_members":"recorded","original_norm_release":"recorded",
                             "contract":"recorded","legacy_membership_reconciliation":"not_applicable","registrations":"recorded",
                             "rework_orders":"recorded","batch_decisions":"recorded"}
                contradiction264=dict(positive264,**{k:"inconsistent" for k in state264})
                # Registrations and rework orders share one history state; batch decisions are projected separately.
                history264=dict(positive264,registrations="inconsistent",rework_orders="inconsistent")
                def vector264(x):
                    return None if x is None else {k:v["status"] for k,v in x["sections"].items()}
                def normalized264(pair):
                    return json.dumps([{k:v for k,v in (x or {}).items() if k!="read_at"} if isinstance(x,dict) else x for x in pair],sort_keys=True)
                def both264():
                    return (doe("sup","SELECT lot_genealogy_read('L-2026-8101')"),
                            doe("sup","SELECT lot_control_recipe_read('L-2026-8101')"))
                con.execute("SAVEPOINT closure264")
                try:
                    con.execute("SET LOCAL session_replication_role=replica")
                    job264,batch264,cr264,rev264=con.execute("""SELECT j.id,j.batch_id,c.id,rv.id FROM job_order j
                        JOIN control_recipe c ON c.job_order_id=j.id JOIN control_recipe_revision rv ON rv.control_recipe_id=c.id
                        JOIN batch b ON b.id=j.batch_id WHERE j.work_request_id=%s AND b.lot_id=%s
                        ORDER BY j.sequence,rv.revision LIMIT 1""",(wr,lot264)).fetchone()
                    reg264=val("SELECT id FROM stapregistratie WHERE batch_id=%s ORDER BY gestart_op,id LIMIT 1",(batch264,))
                    fmr=copy264("master_recipe",rec,{"id":gid(),"product_id":str(foreign264),"code":"F264-MBR"})
                    fver=copy264("master_recipe_version",ver,{"id":gid(),"master_recipe_id":str(fmr)})
                    round264=val("SELECT round_id FROM recipe_release WHERE id=%s",(rel,))
                    fround=copy264("recipe_review_round",round264,{"id":gid(),"recipe_version_id":str(fver)})
                    frel=copy264("recipe_release",rel,{"id":gid(),"master_recipe_id":str(fmr),"recipe_version_id":str(fver),"round_id":str(fround)})
                    focc=copy264("recipe_procedural_element",val("SELECT recipe_occurrence_id FROM lot_contract_application WHERE lot_id=%s ORDER BY position LIMIT 1",(lot264,)),
                                 {"id":gid(),"recipe_version_id":str(fver),"parent_id":None,"parent_kind":None,"kind":"procedure","code":"F264-P"})
                    # Second lot reached through a cancelled job of the same work request (N02 connected lot).
                    lot2=copy264("lot",lot264,{"id":gid(),"lotnummer":"L-2099-0901"})
                    wr2=copy264("work_request",wr,{"id":gid(),"code":"WR-2099-0902","lot_id":None,"status":"planned"})
                    batch2=copy264("batch",batch264,{"id":gid(),"batchnummer":"B-2099-0903","lot_id":str(lot2),"status":"in_lot"})
                    copy264("job_order",job264,{"id":gid(),"code":"JO-2099-0902","batch_id":str(batch2),"status":"cancelled","sequence":98})
                    con.execute("""INSERT INTO lot_control_recipe SELECT (jsonb_populate_record(NULL::lot_control_recipe,to_jsonb(f)||%s::jsonb)).*
                        FROM lot_control_recipe f WHERE lot_id=%s""",(Json({"lot_id":str(lot2),"work_request_id":str(wr2)}),lot264))
                    fbatch=copy264("batch",batch264,{"id":gid(),"product_id":str(foreign264),"batchnummer":"B-2099-0901","lot_id":None,"status":"in_productie"})
                    fbatch2=copy264("batch",batch264,{"id":gid(),"product_id":str(foreign264),"batchnummer":"B-2099-0902","lot_id":None,"status":"in_productie"})
                    fpo=copy264("production_order",o,{"id":gid(),"product_id":str(foreign264),"code":"PO-2099-0901"})
                    fwr=copy264("work_request",wr,{"id":gid(),"production_order_id":str(fpo),"code":"WR-2099-0901","lot_id":None,"status":"planned"})
                    fjob=copy264("job_order",job264,{"id":gid(),"code":"JO-2099-0901","work_request_id":str(fwr),"sequence":99,
                                                     "batch_id":str(fbatch),"recipe_release_id":str(frel)})
                    fcr=copy264("control_recipe",cr264,{"id":gid(),"code":"CR-B-2099-0901","batch_id":str(fbatch),"job_order_id":str(fjob)})
                    frev=copy264("control_recipe_revision",rev264,{"id":gid(),"control_recipe_id":str(fcr),
                                                                  "recipe_release_id":str(frel),"recipe_version_id":str(fver),"job_dispatch_id":None,"change_id":None,"baseline":"start"})
                    fstep=copy264("control_recipe_step",val("SELECT id FROM control_recipe_step WHERE revision_id=%s LIMIT 1",(rev264,)),
                                  {"id":gid(),"revision_id":str(frev)})
                    fbinding=copy264("recipe_step_binding",val("SELECT recipe_binding_id FROM lot_contract_application WHERE lot_id=%s ORDER BY position LIMIT 1",(lot264,)),
                                     {"id":gid(),"recipe_version_id":str(fver)})
                    freg=copy264("stapregistratie",reg264,{"id":gid(),"product_id":str(foreign264),"batch_id":str(fbatch)})
                    rework264=gid()
                    con.execute("""INSERT INTO herbewerking(id,batch_id,processtap_id,reden,status,aangemaakt_door,aangemaakt_op)
                        SELECT %s,batch_id,processtap_id,'Fictieve F03-proef','open',%s,now() FROM stapregistratie WHERE id=%s""",
                        (rework264,u["sup"],reg264))
                    member_step=val("SELECT id FROM control_recipe_step WHERE revision_id=%s LIMIT 1",(rev264,))
                    # G-H3a-B3 F01-F03: lot2 becomes a complete modern connected lot (snapshot, applications, own
                    # formation registration), so its required claims can be removed one by one.
                    formreg264=val("SELECT formation_registration_id FROM lot_contract_snapshot WHERE lot_id=%s",(lot264,))
                    reg2=copy264("stapregistratie",formreg264,{"id":gid(),"lot_id":str(lot2)})
                    con.execute("""INSERT INTO lot_contract_snapshot SELECT (jsonb_populate_record(NULL::lot_contract_snapshot,to_jsonb(s)||%s::jsonb)).*
                        FROM lot_contract_snapshot s WHERE lot_id=%s""",(Json({"lot_id":str(lot2),"work_request_id":str(wr2),
                        "formation_registration_id":str(reg2)}),lot264))
                    con.execute("""INSERT INTO lot_contract_application SELECT (jsonb_populate_record(NULL::lot_contract_application,
                        to_jsonb(a)||jsonb_build_object('id',gen_random_uuid(),'lot_id',%s::text))).* FROM lot_contract_application a WHERE lot_id=%s""",
                        (str(lot2),lot264))
                    njobs264=val("SELECT jsonb_array_length(evidence#>'{candidate,source_evidence,jobs}') FROM lot_contract_snapshot WHERE lot_id=%s",(lot264,))
                    fvalue=copy264("waarde",val("SELECT id FROM waarde WHERE vervangt_waarde_id IS NULL ORDER BY id LIMIT 1"),{"id":gid(),"stapregistratie_id":str(freg),"vervangt_waarde_id":None})
                    own_value=copy264("waarde",val("SELECT id FROM waarde WHERE vervangt_waarde_id IS NULL ORDER BY id LIMIT 1"),{"id":gid(),"stapregistratie_id":str(reg264),"vervangt_waarde_id":None})
                    # G-H3a-B4 N02: a real positive source set, as work_request_lot_formation_limits freezes it: per frozen
                    # participant its own completed batch attempt and its own value, received before the cutoff.
                    cutoff264=val("SELECT (evidence#>>'{candidate,measurement_cutoff}')::timestamptz FROM lot_contract_snapshot WHERE lot_id=%s",(lot264,))
                    job_batches264=[r[0] for r in con.execute("""SELECT x->>'batch_id' FROM lot_contract_snapshot s
                        CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,source_evidence,jobs}') x WHERE s.lot_id=%s""",(lot264,))]
                    assert cutoff264 is not None and len(job_batches264)==njobs264>=2
                    source_values=[]
                    for b in job_batches264:
                        attempt=val("""SELECT id FROM stapregistratie WHERE batch_id=%s AND lot_id IS NULL AND status='afgerond'
                            AND afgerond_ontvangen_op<%s ORDER BY gestart_op DESC,id LIMIT 1""",(b,cutoff264))
                        assert attempt is not None,b
                        source_values.append(copy264("waarde",val("SELECT id FROM waarde WHERE vervangt_waarde_id IS NULL ORDER BY id LIMIT 1"),{"id":gid(),"stapregistratie_id":attempt,
                            "vervangt_waarde_id":None,"gemeten":"12.5","ontvangen_op":val("SELECT %s::timestamptz-interval '1 minute'",(cutoff264,))}))
                    own_text=val("""SELECT jsonb_agg(jsonb_build_object('batch_id',r.batch_id,'attempt_id',r.id,'value_id',v.id,
                        'measured',v.gemeten,'received_at',v.ontvangen_op) ORDER BY r.batch_id)::text
                        FROM waarde v JOIN stapregistratie r ON r.id=v.stapregistratie_id WHERE v.id=ANY(%s::uuid[])""",([str(x) for x in source_values],))
                    own_sources=json.loads(own_text,parse_float=str)
                    assert len({x["attempt_id"] for x in own_sources})==len({x["value_id"] for x in own_sources})==njobs264
                    def lim(basis,deferred,sources,**extra):
                        return [dict({"rule_id":str(gid()),"basis":basis,"deferred":deferred,"sources":sources},**extra)]
                    limits_sql="""UPDATE lot_contract_snapshot SET evidence=jsonb_set(jsonb_set(jsonb_set(evidence,'{candidate,formation_limits}',%s::jsonb),
                        '{candidate,scale_evidence,limits}',%s::jsonb),'{candidate,scale_rules}',%s::jsonb) WHERE lot_id=%s"""
                    def frozen(limits,copy=None,rules=None):
                        return (limits_sql,(json.dumps(limits),json.dumps(limits if copy is None else copy),
                                            json.dumps([{}]*(len(limits) if rules is None else rules)),lot264))
                    def with_source(i,**change):
                        out=[dict(x) for x in own_sources]; out[i].update(change); return out
                    con.execute("SET LOCAL session_replication_role=origin")
                    con.execute("SAVEPOINT closure264_grant")
                    con.execute("SET LOCAL session_replication_role=replica")
                    con.execute("UPDATE authorization_grant SET product_id=%s WHERE user_id=%s",(w_prod,u["sup"]))
                    con.execute("SET LOCAL session_replication_role=origin")
                    own=both264()[0]
                    # G-H3a-B4 N05: the real modern projection, for the browser gate (tests/h3a/projection_check.mjs).
                    if os.environ.get("H3A_PROJECTION_OUT") and own is not None:
                        pathlib.Path(os.environ["H3A_PROJECTION_OUT"]).write_text(json.dumps(own,default=str))
                    check("B1-F03 own-product grant still reads the complete positive genealogy",
                          own is not None and own["sections"]["contract"]["status"]=="recorded"
                          and own["sections"]["frozen_members"]["status"]=="recorded")
                    con.execute("ROLLBACK TO closure264_grant"); con.execute("RELEASE SAVEPOINT closure264_grant")
                    # (label, mutation, foreign_authorized_is_readable): readable means proven, unscoped context -> 200 inconsistent.
                    cases264=(
                        ("deviating work request of a frozen job","UPDATE job_order SET work_request_id=%s WHERE id=%s",(fwr,job264),True),
                        ("work request of the lot in another production order","UPDATE work_request SET production_order_id=%s WHERE id=%s",(fpo,wr),True),
                        ("deviating control recipe batch","UPDATE control_recipe SET batch_id=%s WHERE id=%s",(fbatch2,cr264),True),
                        ("actual application binding of another recipe","UPDATE lot_contract_application SET recipe_binding_id=%s WHERE lot_id=%s AND position=1",(fbinding,lot264),True),
                        ("activation on another product's release","UPDATE work_request_lot_activation SET original_release_id=%s,selected_release_id=%s WHERE work_request_id=%s",(frel,frel,wr),True),
                        ("rework requested snapshot of another revision","INSERT INTO rework_order_application(order_id,requested_snapshot_id,source_registration_id) VALUES (%s,%s,%s)",(rework264,fstep,reg264),True),
                        ("rework source registration of another product","INSERT INTO rework_order_application(order_id,requested_snapshot_id,source_registration_id) VALUES (%s,%s,%s)",(rework264,member_step,freg),True),
                        # A registration keeps its product at start (F02): authorized, it is a fact, not a contradiction.
                        ("stored registration product of a member","UPDATE stapregistratie SET product_id=%s WHERE id=%s",(foreign264,reg264),"recorded"),
                        ("unknown claimed job release","UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs,0,job_release_id}',to_jsonb(%s::text)) WHERE lot_id=%s",(gid(),lot264),False),
                        ("unknown actual application occurrence","UPDATE lot_contract_application SET recipe_occurrence_id=%s WHERE lot_id=%s AND position=1",(gid(),lot264),False),
                        ("unknown rework requested snapshot","INSERT INTO rework_order_application(order_id,requested_snapshot_id,source_registration_id) VALUES (%s,%s,%s)",(rework264,gid(),reg264),False),
                        # G-H3a-B2 N01-N03: round of a release, stored occurrence, JSON claims, dangling attempt, connected lot.
                        ("release with a missing review round","UPDATE recipe_release SET round_id=%s WHERE id=%s",(gid(),rel),False),
                        ("registration with a foreign stored occurrence","UPDATE stapregistratie SET procedural_element_id=%s WHERE id=%s AND procedural_element_id IS NOT NULL",(focc,reg264),True),
                        ("application JSON claims a foreign occurrence","UPDATE lot_contract_application SET application=jsonb_set(application,'{occurrence_id}',to_jsonb(%s::text)) WHERE lot_id=%s AND position=1",(focc,lot264),True),
                        ("attempt with a dangling application","UPDATE lot_contract_attempt SET application_id=%s WHERE registration_id=(SELECT formation_registration_id FROM lot_contract_snapshot WHERE lot_id=%s)",(gid(),lot264),False),
                        ("historical execution link to a foreign revision","UPDATE control_recipe_execution_link SET revision_id=%s WHERE stapregistratie_id=%s",(frev,reg264),True),
                        ("connected lot whose composition claims a foreign batch","UPDATE lot_control_recipe SET composition=jsonb_set(composition,'{0,batchnummer}','\"B-2099-0901\"') WHERE lot_id=%s",(lot2,),True),
                        ("connected lot whose composition claims an unknown batch","UPDATE lot_control_recipe SET composition=jsonb_set(composition,'{0,batchnummer}','\"B-0000-0000\"') WHERE lot_id=%s",(lot2,),False),
                        # G-H3a-B3 F01: required claims of a reached modern lot never vanish.
                        ("connected modern lot without a composition revision id","UPDATE lot_control_recipe SET composition=jsonb_set(composition,'{0}',(composition->0)-'control_recipe_revision_id') WHERE lot_id=%s",(lot2,),False),
                        ("connected modern lot without a composition release id","UPDATE lot_control_recipe SET composition=jsonb_set(composition,'{0}',(composition->0)-'recipe_release_id') WHERE lot_id=%s",(lot2,),False),
                        ("connected modern lot with a JSON-null composition version","UPDATE lot_control_recipe SET composition=jsonb_set(composition,'{0,master_recipe_version_id}','null') WHERE lot_id=%s",(lot2,),False),
                        # An empty composition is refused by lot_control_recipe_composition_check itself (not representable).
                        ("connected modern lot with an empty frozen job set","UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs}','[]') WHERE lot_id=%s",(lot2,),False),
                        ("connected modern lot with a missing application position","DELETE FROM lot_contract_application WHERE lot_id=%s AND position=1",(lot2,),False),
                        ("connected modern lot without its parent formation","DELETE FROM lot_control_recipe WHERE lot_id=%s",(lot2,),False),
                        # G-H3a-B3 F02: an application of a reached lot needs the snapshot it references.
                        ("connected application without its snapshot","DELETE FROM lot_contract_snapshot WHERE lot_id=%s",(lot2,),False),
                        # G-H3a-B3 F03: frozen measurement sources are part of the graph, with their cardinality.
                        ("frozen mass source of another product",*frozen(lim("measured_mass",False,with_source(0,batch_id=str(fbatch),attempt_id=str(freg),value_id=str(fvalue)))),True),
                        ("frozen mass source with an unknown value",*frozen(lim("measured_mass",False,with_source(0,value_id=str(gid())))),False),
                        ("frozen mass sources fewer than frozen jobs",*frozen(lim("measured_mass",False,own_sources[:-1])),False),
                        ("scale evidence source of an unknown registration",*frozen(lim("measured_mass",False,own_sources),
                            copy=lim("measured_mass",False,with_source(0,attempt_id=str(gid())))),False),
                        ("frozen limits that are not an array","UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,formation_limits}','{}') WHERE lot_id=%s",(lot264,),False),
                        # G-H3a-B3 F04: a nil key is 'missing' even when a row with the nil id exists.
                        ("claimed batch is the nil id while a nil batch row exists","""WITH nil AS (INSERT INTO batch SELECT (jsonb_populate_record(NULL::batch,to_jsonb(b)||
                            '{"id":"00000000-0000-0000-0000-000000000000","batchnummer":"B-2099-0000","lot_id":null,"status":"in_productie"}'::jsonb)).* FROM batch b WHERE b.id=%s RETURNING id)
                          UPDATE lot_contract_snapshot SET evidence=jsonb_set(evidence,'{candidate,source_evidence,jobs,0,batch_id}',(SELECT to_jsonb(id::text) FROM nil)) WHERE lot_id=%s""",(batch264,lot264),False),
                        # G-H3a-B3 F05: a reached completed job must have its batch.
                        ("connected completed job without batch","""INSERT INTO job_order SELECT (jsonb_populate_record(NULL::job_order,to_jsonb(j)||jsonb_build_object('id',gen_random_uuid(),'code','JO-2099-0904','batch_id',NULL,'status','completed','work_request_id',%s::text))).* FROM job_order j WHERE j.code='JO-2099-0902'""",(str(wr2),),False),
                        ("connected running job without batch","""INSERT INTO job_order SELECT (jsonb_populate_record(NULL::job_order,to_jsonb(j)||jsonb_build_object('id',gen_random_uuid(),'code','JO-2099-0904','batch_id',NULL,'status','in_execution','work_request_id',%s::text))).* FROM job_order j WHERE j.code='JO-2099-0902'""",(str(wr2),),False),
                        # Optional relations stay optional: these keep the own-product read (200).
                        ("connected cancelled job without batch","""INSERT INTO job_order SELECT (jsonb_populate_record(NULL::job_order,to_jsonb(j)||jsonb_build_object('id',gen_random_uuid(),'code','JO-2099-0904','batch_id',NULL,'status','cancelled','work_request_id',%s::text))).* FROM job_order j WHERE j.code='JO-2099-0902'""",(str(wr2),),"own"),
                        ("connected planned job without batch","""INSERT INTO job_order SELECT (jsonb_populate_record(NULL::job_order,to_jsonb(j)||jsonb_build_object('id',gen_random_uuid(),'code','JO-2099-0904','batch_id',NULL,'status','planned','work_request_id',%s::text))).* FROM job_order j WHERE j.code='JO-2099-0902'""",(str(wr2),),"own"),
                        # G-H3a-B5 R02: this fixture's recipe version has no scale rules, so every frozen limit is a
                        # rule the writer never froze: a contradiction. Real positive limits and sources (real rules,
                        # writer output): tests/h3a/dataset.py on the official dataset.
                        ("deferred mass limit without sources",*frozen(lim("measured_mass",True,[])),"contradiction"),
                        ("fixed limit without sources",*frozen(lim("fixed",False,[])),"contradiction"),
                        ("own unique measured mass sources",*frozen(lim("measured_mass",False,own_sources)),"contradiction"),
                        ("own sources whose value was replaced after the cutoff","""WITH r AS (INSERT INTO waarde SELECT (jsonb_populate_record(NULL::waarde,to_jsonb(v)||
                            jsonb_build_object('id',gen_random_uuid(),'vervangt_waarde_id',v.id,'gecorrigeerd_door',v.ingevoerd_door,
                            'correctie_reden','Fictieve correctie','ontvangen_op',%s::timestamptz+interval '1 minute'))).*
                            FROM waarde v WHERE v.id=%s RETURNING 1) """+frozen(lim("measured_mass",False,own_sources))[0],
                         (cutoff264,source_values[0])+frozen(lim("measured_mass",False,own_sources))[1],"contradiction"),
                        # G-H3a-B4 N02: resolved, authorized, but not the writer's source set -> contradiction (200, inconsistent).
                        ("duplicate measured source for every job",*frozen(lim("measured_mass",False,[own_sources[0]]*njobs264)),"contradiction"),
                        ("measured source value of another participant",*frozen(lim("measured_mass",False,
                            with_source(0,value_id=own_sources[1]["value_id"]))),"contradiction"),
                        ("measured source attempt of another batch",*frozen(lim("measured_mass",False,
                            with_source(0,attempt_id=own_sources[1]["attempt_id"]))),"contradiction"),
                        ("measured source with another measurement",*frozen(lim("measured_mass",False,with_source(0,measured="999"))),"contradiction"),
                        ("measured source with another receipt time",*frozen(lim("measured_mass",False,
                            with_source(0,received_at="2001-01-01T00:00:00+00:00"))),"contradiction"),
                        ("frozen limit copies that differ",*frozen(lim("measured_mass",False,own_sources),
                            copy=lim("measured_mass",False,with_source(0,measured="999"))),"contradiction"),
                        ("more frozen limits than frozen rules",*frozen(lim("fixed",False,[]),rules=2),"contradiction"),
                        ("unknown limit basis",*frozen(lim("volume",False,[])),"contradiction"),
                        ("deferred fixed limit",*frozen(lim("fixed",True,[])),"contradiction"),
                        ("fixed limit with measured sources",*frozen(lim("fixed",False,own_sources)),"contradiction"),
                        ("own source value replaced before the cutoff","""WITH r AS (INSERT INTO waarde SELECT (jsonb_populate_record(NULL::waarde,to_jsonb(v)||
                            jsonb_build_object('id',gen_random_uuid(),'vervangt_waarde_id',v.id,'gecorrigeerd_door',v.ingevoerd_door,
                            'correctie_reden','Fictieve correctie','ontvangen_op',%s::timestamptz-interval '1 second'))).*
                            FROM waarde v WHERE v.id=%s RETURNING 1) """+frozen(lim("measured_mass",False,own_sources))[0],
                         (cutoff264,source_values[0])+frozen(lim("measured_mass",False,own_sources))[1],"contradiction"),
                        # Absent frozen arrays: every writer since 0228/0247 freezes them -> identity lost, identical 404.
                        ("frozen formation limits absent","UPDATE lot_contract_snapshot SET evidence=evidence #- '{candidate,formation_limits}' WHERE lot_id=%s",(lot264,),False),
                        ("frozen scale evidence absent","UPDATE lot_contract_snapshot SET evidence=evidence #- '{candidate,scale_evidence}' WHERE lot_id=%s",(lot264,),False),
                        ("measured limit without sources key",*frozen([{k:v for k,v in lim("measured_mass",False,[])[0].items() if k!="sources"}]),False),
                        ("fixed limit without sources key",*frozen([{k:v for k,v in lim("fixed",False,[])[0].items() if k!="sources"}]),False),
                        # G-H3a-B4 N01: a connected lot whose norm requires the contract, with snapshot, applications and
                        # attempts all gone: the required snapshot node does not resolve -> identical 404.
                        ("connected contract lot without snapshot, applications and parent (members' job release remains)","""WITH a AS (DELETE FROM lot_contract_application
                            WHERE lot_id=%s RETURNING 1),sn AS (DELETE FROM lot_contract_snapshot WHERE lot_id=%s RETURNING 1)
                            DELETE FROM lot_control_recipe WHERE lot_id=%s""",(lot2,lot2,lot2),False),
                        ("connected contract lot without snapshot, applications and attempts","""WITH gone AS (DELETE FROM lot_contract_application
                            WHERE lot_id=%s RETURNING 1) DELETE FROM lot_contract_snapshot WHERE lot_id=%s""",(lot2,lot2),False),
                    )
                    for label,mutation,params,readable in cases264:
                        con.execute("SAVEPOINT closure264_case")
                        try:
                            con.execute("SET LOCAL session_replication_role=replica")
                            assert con.execute(mutation,params).rowcount>0,label
                            con.execute("UPDATE authorization_grant SET product_id=%s WHERE user_id=%s",(w_prod,u["sup"]))
                            con.execute("SET LOCAL session_replication_role=origin")
                            scoped=both264()
                            def full_read():
                                con.execute("SET LOCAL session_replication_role=replica")
                                con.execute("UPDATE authorization_grant SET product_id=NULL WHERE user_id=%s",(u["sup"],))
                                con.execute("SET LOCAL session_replication_role=origin")
                                return both264()
                            if readable=="own":
                                # G-H3a-B4 N06: an optional relation: the complete positive reading under both rights,
                                # identical apart from the reading moment, the legacy GET included.
                                full,old=full_read()
                                check("G-H3a-B4 "+label+": complete positive reading (200) under own and full rights, legacy GET included",
                                      scoped[0] is not None and scoped[1] is not None and old is not None
                                      and vector264(scoped[0])==positive264
                                      and normalized264(scoped)==normalized264((full,old)),
                                      str(scoped[0] and {k:v["status"] for k,v in scoped[0]["sections"].items()}))
                                continue
                            if readable=="contradiction":
                                # G-H3a-B4 N02/N06: proven own scope, contradicting source set: the formation sections are
                                # inconsistent without data, the legacy GET is 404, identically under both rights.
                                full,old=full_read()
                                check("G-H3a-B4 "+label+": 200 with exactly the formation sections inconsistent, legacy GET 404, both rights",
                                      scoped[0] is not None and scoped[1] is None and old is None
                                      and vector264(scoped[0])==contradiction264
                                      and all(scoped[0]["sections"][k]["data"] is None for k in state264)
                                      and normalized264(scoped)==normalized264((full,old)),
                                      str(scoped[0] and {k:v["status"] for k,v in scoped[0]["sections"].items()}))
                                continue
                            check("B1-F03 own-product grant: "+label+" gives identical 404 on both readers",scoped==(None,None),str(scoped)[:200])
                            full,old=full_read()
                            if readable=="any":
                                # G-H3a-B3 F13: readable, the legacy GET as well, and no foreign identity is projected.
                                check("B1-F03 fully authorized: "+label+" is 200 on both readers without any foreign identity",
                                      full is not None and old is not None
                                      and not any(str(x) in json.dumps([full,old]) for x in (foreign264,fbatch,fbatch2,fwr,frel,fver,freg,fvalue)))
                            elif readable=="recorded":
                                check("B1-F03 fully authorized: "+label+" is 200 and the registration keeps its stored product",
                                      full is not None and full["sections"]["registrations"]["status"]=="recorded"
                                      and any(r["registration_id"]==str(reg264) and r["product_id"]==str(foreign264)
                                              for r in full["sections"]["registrations"]["data"]))
                            elif readable:
                                # G-H3a-B4 N06: exactly which sections are suppressed, and the legacy GET with them.
                                statuses={k:item["status"] for k,item in full["sections"].items()} if full else {}
                                check("B1-F03 fully authorized: "+label+" is 200 with the formation sections inconsistent, legacy GET 404, no foreign identity",
                                      full is not None and old is None
                                      # a work request of another order also makes the original norm release unprovable
                                      and vector264(full)==(dict(contradiction264,original_norm_release="inconsistent")
                                                             if "another production order" in label else contradiction264)
                                      and all(full["sections"][k]["data"] is None for k in state264)
                                      and not any(str(x) in json.dumps(full) for x in (foreign264,fbatch,fbatch2,fwr,frel,fver,freg,fvalue)),
                                      str(statuses))
                            else:
                                check("B1-F03 fully authorized: "+label+" stays an identical 404",(full,old)==(None,None))
                        finally:
                            con.execute("ROLLBACK TO closure264_case"); con.execute("RELEASE SAVEPOINT closure264_case")
                    # G-H3a-B3 F09/F10: writer semantics of lot attempts and of the 0210 rework source, fully authorized.
                    # A valid 0210 source: a completed registration that is the last attempt of its logical occurrence,
                    # with a snapshot of that occurrence in the member's control recipe.
                    src264,occ264,src_step=con.execute("""SELECT ra.registration_id,ra.procedural_element_id,st.id
                        FROM control_recipe_registration_attempt ra JOIN stapregistratie r ON r.id=ra.registration_id
                        JOIN control_recipe_step st ON st.revision_id=%s AND st.procedural_element_id=ra.procedural_element_id AND st.execution_level='batch'
                        WHERE ra.batch_id=%s AND r.status='afgerond' AND NOT r.herbewerking_start
                          AND NOT EXISTS (SELECT FROM control_recipe_registration_attempt x WHERE x.batch_id=ra.batch_id
                            AND (x.procedural_element_id=ra.procedural_element_id AND x.poging>ra.poging
                              OR x.processtap_id=ra.processtap_id AND x.procedural_element_id IS NULL))
                        ORDER BY r.gestart_op,r.id LIMIT 1""",(rev264,batch264)).fetchone()
                    reg264_saved=reg264; reg264=src264
                    moc_rev,moc_step,other_occ,other_step=gid(),gid(),gid(),gid()
                    def copy_sql(table,key,over):
                        return (f"""INSERT INTO {table} SELECT (jsonb_populate_record(NULL::{table},to_jsonb(x)||%s::jsonb)).* FROM {table} x WHERE id=%s""",
                                (Json({k:(None if v is None else str(v)) for k,v in over.items()}),key))
                    # A valid MOC revision of the same control recipe: the same logical occurrence in a newer snapshot.
                    moc=[copy_sql("control_recipe_revision",rev264,{"id":moc_rev,"job_dispatch_id":None,"baseline":"change","change_id":gid(),
                            "revision":val("SELECT max(revision)+1 FROM control_recipe_revision WHERE control_recipe_id=%s",(cr264,))}),
                         copy_sql("control_recipe_step",src_step,{"id":moc_step,"revision_id":moc_rev})]
                    other=[copy_sql("recipe_procedural_element",occ264,{"id":other_occ,"code":"F266-OTHER","position":99}),
                           copy_sql("control_recipe_step",src_step,{"id":other_step,"procedural_element_id":other_occ})]
                    # Replica fixtures write what the 0210 writer writes, including the check moment its trigger records (0272).
                    rework_sql="""WITH a AS (INSERT INTO rework_order_application(order_id,requested_snapshot_id,source_registration_id) VALUES (%s,%s,%s) RETURNING order_id)
                        INSERT INTO rework_order_check(order_id,boundary,checked_at) SELECT order_id,'order',clock_timestamp() FROM a"""
                    noroute_step,noroute_ver=gid(),gid()
                    second_attempt=("""WITH r AS (INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(x)||
                            jsonb_build_object('id',gen_random_uuid(),'poging',2,'status','afgerond','gestart_op',clock_timestamp(),'afgerond_op',clock_timestamp()))).* FROM stapregistratie x WHERE x.id=%s RETURNING id)
                        INSERT INTO lot_contract_attempt(application_id,registration_id,attempt_no)
                        SELECT t.application_id,r.id,2 FROM lot_contract_attempt t CROSS JOIN r WHERE t.registration_id=%s""",(formreg264,formreg264))
                    # The fixture order was created at transaction start; place it after the completed source first,
                    # so each case differs from the valid writer state only in its own defect.
                    order_now=("""UPDATE herbewerking SET aangemaakt_op=clock_timestamp(),
                        processtap_id=(SELECT processtap_id FROM stapregistratie WHERE id=%s) WHERE id=%s""",(src264,rework264))
                    close_formation=("UPDATE stapregistratie SET status='afgerond',afgerond_op=clock_timestamp() WHERE id=%s",(formreg264,))
                    inspection_sql="""INSERT INTO keuring(stapregistratie_id,status,aangemaakt_op,besloten_door,besloten_op)
                        SELECT r.id,'vrijgegeven',r.afgerond_op,%s,clock_timestamp()+%s::interval FROM stapregistratie r WHERE r.id=%s
                        ON CONFLICT (stapregistratie_id) DO UPDATE SET status='vrijgegeven',aangemaakt_op=excluded.aangemaakt_op,
                          besloten_door=excluded.besloten_door,besloten_op=excluded.besloten_op"""
                    # A rework start on another step of the same batch, timed relative to the source start.
                    rework_start_sql="""INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object(
                          'id',gen_random_uuid(),'herbewerking_start',true,'reden','Fictieve herbewerking','poging',r.poging+50,'control_recipe_step_id',NULL,'procedural_element_id',NULL,
                          'gestart_op',s.gestart_op+%s::interval,'gestart_ontvangen_op',coalesce(s.gestart_ontvangen_op,s.gestart_op)+%s::interval))).*
                        FROM stapregistratie s JOIN stapregistratie r ON r.id=(SELECT x.id FROM stapregistratie x WHERE x.batch_id=%s
                          AND x.processtap_id<>s.processtap_id AND x.lot_id IS NULL ORDER BY x.id LIMIT 1) WHERE s.id=%s"""
                    followup_sql="""WITH f AS (INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object(
                          'id',gen_random_uuid(),'poging',r.poging+%s,'herbewerking_start',true,'reden','Fictieve herbewerking','status','open','afgerond_op',NULL,'afgerond_ontvangen_op',NULL,
                          'gestart_op',clock_timestamp(),'gestart_ontvangen_op',clock_timestamp(),'control_recipe_step_id',%s::uuid,'procedural_element_id',%s::uuid))).*
                          FROM stapregistratie r WHERE r.id=%s RETURNING id),
                        l AS (INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id)
                          SELECT f.id,st.revision_id FROM f CROSS JOIN control_recipe_step st WHERE st.id=%s RETURNING id),
                        e AS (INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id) SELECT l.id,%s FROM l RETURNING 1),
                        u AS (UPDATE herbewerking SET status='gestart',stapregistratie_id=(SELECT id FROM f) WHERE id=%s RETURNING id,stapregistratie_id)
                        INSERT INTO rework_order_check(order_id,boundary,registration_id,checked_at) SELECT id,'start',stapregistratie_id,clock_timestamp() FROM u"""
                    # A completed copy of the source, with the source's own execution link and step, as its earlier attempt (poging-1):
                    # just before the source, or only after the order; G-H3a-B8: or started on the PC before the source but
                    # received by the server only after the order ('late receipt'), or without a receipt time ('no receipt').
                    earlier_attempt_sql="""WITH n AS (INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object(
                          'id',gen_random_uuid(),'poging',r.poging-1,'status','afgerond',
                          'gestart_op',t.at,'gestart_ontvangen_op',t.received,'afgerond_op',t.at,'afgerond_ontvangen_op',coalesce(t.received,t.at)))).*
                          FROM herbewerking h, stapregistratie r,
                            LATERAL (SELECT m.at,CASE m.mode WHEN 'late receipt' THEN h.aangemaakt_op+interval '1 second'
                                                             WHEN 'no receipt' THEN NULL ELSE m.at END AS received
                              FROM (SELECT %s::text AS mode) x, LATERAL (SELECT x.mode,CASE WHEN x.mode='order' THEN h.aangemaakt_op+interval '1 second'
                                ELSE r.gestart_op-interval '1 second' END AS at) m) t
                          WHERE h.id=%s AND r.id=%s RETURNING id),
                        l AS (INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id)
                          SELECT n.id,sl.revision_id FROM n CROSS JOIN control_recipe_execution_link sl WHERE sl.stapregistratie_id=%s RETURNING id)
                        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id)
                          SELECT l.id,se.control_recipe_step_id FROM l CROSS JOIN control_recipe_execution_link sl
                          JOIN control_recipe_execution_step se ON se.execution_link_id=sl.id WHERE sl.stapregistratie_id=%s"""
                    semantic=(
                        ("rework source on its own snapshot","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264))],"recorded"),
                        ("rework source after a valid MOC revision (same occurrence, newer snapshot)","rework_orders",
                         moc+[order_now,(rework_sql,(rework264,moc_step,reg264))],"recorded"),
                        ("rework source on another occurrence of the same step","rework_orders",
                         other+[order_now,(rework_sql,(rework264,other_step,reg264))],"inconsistent"),
                        # G-H3a-B9 F02: the writer checks server state; a PC completion after the order transaction began,
                        # received before the writer's check, is valid (was "inconsistent" up to 0271). A completion
                        # received after the check stays inconsistent (case "source completion received only after the order").
                        ("rework source completed on the PC after the order began, received before the check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE herbewerking SET aangemaakt_op=(SELECT afgerond_op-interval '1 second' FROM stapregistratie WHERE id=%s) WHERE id=%s",(reg264,rework264))],"recorded"),
                        ("rework source with an attempt of unknown occurrence before the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("""INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object('id',gen_random_uuid(),
                             'poging',r.poging+1,'control_recipe_step_id',NULL,'procedural_element_id',NULL,'gestart_op',r.afgerond_op))).* FROM stapregistratie r WHERE r.id=%s""",(reg264,))],"inconsistent"),
                        # G-H3a-B4 N04: the 0210 source state at order time and the follow-up at start.
                        ("rework source without its earlier attempts","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET poging=poging+50 WHERE id=%s",(src264,))],"inconsistent"),
                        ("rework source inspection released before the order","rework_orders",[(inspection_sql,(u["sup"],"-1 day",src264)),
                         order_now,(rework_sql,(rework264,src_step,reg264))],"recorded"),
                        ("rework source inspection still open at the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (inspection_sql,(u["sup"],"1 day",src264))],"inconsistent"),
                        ("rework start before the source (no invalidation)","rework_orders",[(rework_start_sql,("-1 day","-1 day",batch264,src264)),
                         order_now,(rework_sql,(rework264,src_step,reg264))],"recorded"),
                        ("rework start after the source invalidates it before the order","rework_orders",[(rework_start_sql,("1 second","1 second",batch264,src264)),
                         order_now,(rework_sql,(rework264,src_step,reg264))],"inconsistent"),
                        ("follow-up as next attempt on the requested snapshot","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264))],"recorded"),
                        # G-H3a-B5 R04: the start trigger re-checks the source; between order and start nothing may invalidate it.
                        ("rework start between order and follow-up start","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (rework_start_sql,("2 seconds","2 seconds",batch264,src264)),
                         ("UPDATE stapregistratie SET gestart_op=clock_timestamp(),gestart_ontvangen_op=clock_timestamp() WHERE batch_id=%s AND herbewerking_start AND poging>=50",(batch264,)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264))],"inconsistent"),
                        ("inspection opened after the order, still open at the follow-up start","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("""INSERT INTO keuring(stapregistratie_id,status,aangemaakt_op) VALUES (%s,'open',clock_timestamp())
                             ON CONFLICT (stapregistratie_id) DO UPDATE SET status='open',aangemaakt_op=excluded.aangemaakt_op,besloten_door=NULL,besloten_op=NULL""",(src264,)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264))],"inconsistent"),
                        ("follow-up skipping an attempt","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(2,src_step,occ264,src264,src_step,src_step,rework264))],"inconsistent"),
                        # G-H3a-B7 F02: the attempt history is proven at the order and at the start separately. The source
                        # becomes attempt n+1; its attempt n is completed either before the order (valid) or only between
                        # order and start (at the order the history had a gap: 0210 required done at both boundaries).
                        ("earlier attempt in the history before the order, follow-up started","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET poging=poging+1 WHERE id=%s",(src264,)),
                         (earlier_attempt_sql,("source",rework264,src264,src264,src264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264))],"recorded"),
                        ("earlier attempt only between order and start fills the gap at the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET poging=poging+1 WHERE id=%s",(src264,)),
                         (earlier_attempt_sql,("order",rework264,src264,src264,src264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("""WITH s AS (UPDATE stapregistratie SET gestart_op=h.aangemaakt_op+interval '3 seconds',gestart_ontvangen_op=h.aangemaakt_op+interval '3 seconds'
                             FROM herbewerking h WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id RETURNING h.id,h.aangemaakt_op)
                           UPDATE rework_order_check c SET checked_at=s.aangemaakt_op+interval '3 seconds' FROM s WHERE c.order_id=s.id AND c.boundary='start'""",(rework264,))],"inconsistent"),
                        # G-H3a-B8 F02: what the server had received decides, not the PC time; missing receipt fails closed.
                        ("earlier attempt started on the PC before the order but received only between order and start","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET poging=poging+1 WHERE id=%s",(src264,)),
                         (earlier_attempt_sql,("late receipt",rework264,src264,src264,src264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("""WITH s AS (UPDATE stapregistratie SET gestart_op=h.aangemaakt_op+interval '3 seconds',gestart_ontvangen_op=h.aangemaakt_op+interval '3 seconds'
                             FROM herbewerking h WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id RETURNING h.id,h.aangemaakt_op)
                           UPDATE rework_order_check c SET checked_at=s.aangemaakt_op+interval '3 seconds' FROM s WHERE c.order_id=s.id AND c.boundary='start'""",(rework264,))],"inconsistent"),
                        ("earlier attempt without a receipt time","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET poging=poging+1 WHERE id=%s",(src264,)),
                         (earlier_attempt_sql,("no receipt",rework264,src264,src264,src264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264))],"inconsistent"),
                        # G-H3a-B10: exactly one second after the recorded order check (isolated boundary test).
                        ("source completion received only after the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("""UPDATE stapregistratie SET afgerond_ontvangen_op=c.checked_at+interval '1 second' FROM rework_order_check c
                             WHERE c.order_id=%s AND c.boundary='order' AND stapregistratie.id=%s""",(rework264,src264))],"inconsistent"),
                        # G-H3a-B9 F02: the source itself has no exception: its start was received by the order check too.
                        ("source start received only after the order check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("""UPDATE stapregistratie SET gestart_ontvangen_op=c.checked_at+interval '1 second' FROM rework_order_check c
                             WHERE c.order_id=%s AND c.boundary='order' AND stapregistratie.id=%s""",(rework264,src264))],"inconsistent"),
                        ("order without a recorded check moment (e.g. from before 0272)","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         # replica role: ordinary triggers (immutability) do not fire, as in the other fixtures
                         ("DELETE FROM rework_order_check WHERE order_id=%s",(rework264,))],"inconsistent"),
                        # G-H3a-B10 (matrix "H3a-B11"): every element of 'done' is proven at the recorded check moment.
                        # (a) a compatibility registration with the source's attempt number is visible at the check, the
                        # explicit source is not: the count alone would stay 1..n.
                        ("source not yet received while another registration with its attempt number is","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("""WITH n AS (INSERT INTO stapregistratie SELECT (jsonb_populate_record(NULL::stapregistratie,to_jsonb(r)||jsonb_build_object(
                               'id',gen_random_uuid(),'control_recipe_step_id',NULL,'procedural_element_id',NULL,
                               'gestart_op',r.gestart_op-interval '1 second','gestart_ontvangen_op',r.gestart_op-interval '1 second'))).*
                               FROM stapregistratie r WHERE r.id=%s RETURNING id),
                             l AS (INSERT INTO control_recipe_execution_link(stapregistratie_id,revision_id)
                               SELECT n.id,sl.revision_id FROM n CROSS JOIN control_recipe_execution_link sl WHERE sl.stapregistratie_id=%s RETURNING id)
                           INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id)
                             SELECT l.id,se.control_recipe_step_id FROM l CROSS JOIN control_recipe_execution_link sl
                             JOIN control_recipe_execution_step se ON se.execution_link_id=sl.id WHERE sl.stapregistratie_id=%s""",(src264,src264,src264)),
                         ("""UPDATE stapregistratie SET gestart_ontvangen_op=c.checked_at+interval '1 second' FROM rework_order_check c
                             WHERE c.order_id=%s AND c.boundary='order' AND stapregistratie.id=%s""",(rework264,src264))],"inconsistent"),
                        # (c) a release decided after the order transaction began but before the writer's check is valid.
                        ("inspection released after the order transaction began, before the check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (inspection_sql,(u["sup"],"0 seconds",src264)),
                         ("UPDATE herbewerking h SET aangemaakt_op=c.checked_at-interval '2 seconds' FROM rework_order_check c WHERE c.order_id=h.id AND c.boundary='order' AND h.id=%s",(rework264,)),
                         ("UPDATE keuring k SET besloten_op=c.checked_at-interval '1 second' FROM rework_order_check c WHERE c.order_id=%s AND c.boundary='order' AND k.stapregistratie_id=%s",(rework264,src264))],"recorded"),
                        ("inspection released only after the check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (inspection_sql,(u["sup"],"0 seconds",src264)),
                         ("UPDATE keuring k SET besloten_op=c.checked_at+interval '1 second' FROM rework_order_check c WHERE c.order_id=%s AND c.boundary='order' AND k.stapregistratie_id=%s",(rework264,src264))],"inconsistent"),
                        # (d) a rework start received after the order transaction began but before the check invalidated the source.
                        ("rework start received after the order transaction began, before the check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (rework_start_sql,("1 second","1 second",batch264,src264)),
                         ("UPDATE herbewerking h SET aangemaakt_op=c.checked_at-interval '2 seconds' FROM rework_order_check c WHERE c.order_id=h.id AND c.boundary='order' AND h.id=%s",(rework264,)),
                         ("""UPDATE stapregistratie SET gestart_op=c.checked_at-interval '1 second',gestart_ontvangen_op=c.checked_at-interval '1 second'
                             FROM rework_order_check c WHERE c.order_id=%s AND c.boundary='order' AND stapregistratie.batch_id=%s
                               AND stapregistratie.herbewerking_start AND stapregistratie.poging>=50""",(rework264,batch264))],"inconsistent"),
                        # Follow-up PC clock behind the server: only the receipt order counts.
                        ("follow-up started on a PC clock behind the server","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("UPDATE stapregistratie SET gestart_op=h.aangemaakt_op-interval '1 hour' FROM herbewerking h WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id",(rework264,))],"recorded"),
                        # G-H3a-B11: S1 isolated: the follow-up receipt lies after the order transaction began but before the
                        # recorded order check (the old lower bound h.aangemaakt_op would accept it).
                        ("follow-up start received after the order transaction began, before the order check","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("UPDATE herbewerking h SET aangemaakt_op=c.checked_at-interval '2 seconds' FROM rework_order_check c WHERE c.order_id=h.id AND c.boundary='order' AND h.id=%s",(rework264,)),
                         ("""UPDATE stapregistratie SET gestart_op=c.checked_at-interval '1 second',gestart_ontvangen_op=c.checked_at-interval '1 second'
                             FROM herbewerking h JOIN rework_order_check c ON c.order_id=h.id AND c.boundary='order'
                             WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id""",(rework264,))],"inconsistent"),
                        # G-H3a-B12 F01: causal server order of the source (start INSERT before completion UPDATE, 0011).
                        ("source start and completion received at the same moment","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET gestart_ontvangen_op=afgerond_ontvangen_op WHERE id=%s",(src264,))],"recorded"),
                        ("source start received after its completion","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET gestart_ontvangen_op=afgerond_ontvangen_op+interval '1 second' WHERE id=%s",(src264,))],"inconsistent"),
                        # G-H3a-B12 F02: contradictory non-finite times inside the proven chain.
                        ("source PC start time not finite","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         ("UPDATE stapregistratie SET gestart_op='-infinity' WHERE id=%s",(src264,))],"inconsistent"),
                        ("released source inspection created at a non-finite time","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (inspection_sql,(u["sup"],"0 seconds",src264)),
                         # released before the order check, so only the non-finite creation time is wrong (isolated)
                         ("""UPDATE keuring k SET aangemaakt_op='-infinity',besloten_op=c.checked_at-interval '1 second'
                             FROM rework_order_check c WHERE c.order_id=%s AND c.boundary='order' AND k.stapregistratie_id=%s""",(rework264,src264))],"inconsistent"),
                        # (also rejected by clause (c) since 0273; the general finiteness check adds the same for every inspection)
                        ("source inspection released at a non-finite time","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (inspection_sql,(u["sup"],"0 seconds",src264)),
                         ("UPDATE keuring SET besloten_op='-infinity' WHERE stapregistratie_id=%s",(src264,))],"inconsistent"),
                        ("follow-up start received before the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("""UPDATE stapregistratie SET gestart_ontvangen_op=h.aangemaakt_op-interval '1 second'
                             FROM herbewerking h WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id""",(rework264,))],"inconsistent"),
                        # G-H3a-B6 F02: the 0210 source needs its own route position, without any further rework,
                        # and the follow-up starts only after the order (finite, causal order).
                        ("rework source MOC snapshot without a route position (no further rework)","rework_orders",
                         # Same as the valid MOC case (same occurrence, same process step), except that the newer snapshot
                         # belongs to a recipe version whose procedure does not contain the occurrence: no route position.
                         # The candidate graph already refuses that revision for the whole lot (complete contradiction).
                         [copy_sql("master_recipe_version",ver,{"id":noroute_ver,"revision":val("SELECT max(revision)+1 FROM master_recipe_version WHERE master_recipe_id=%s",(rec,))}),
                          copy_sql("control_recipe_revision",rev264,{"id":moc_rev,"job_dispatch_id":None,"baseline":"change","change_id":gid(),"recipe_version_id":noroute_ver,
                            "revision":val("SELECT max(revision)+1 FROM control_recipe_revision WHERE control_recipe_id=%s",(cr264,))}),
                          copy_sql("control_recipe_step",src_step,{"id":noroute_step,"revision_id":moc_rev}),
                          order_now,(rework_sql,(rework264,noroute_step,reg264))],"contradiction"),
                        ("follow-up started before the order","rework_orders",[order_now,(rework_sql,(rework264,src_step,reg264)),
                         (followup_sql,(1,src_step,occ264,src264,src_step,src_step,rework264)),
                         ("""UPDATE stapregistratie SET gestart_op=h.aangemaakt_op-interval '1 second',gestart_ontvangen_op=h.aangemaakt_op-interval '1 second'
                             FROM herbewerking h WHERE h.id=%s AND stapregistratie.id=h.stapregistratie_id""",(rework264,))],"inconsistent"),
                        ("closed earlier lot attempt beside a later one","registrations",[close_formation,second_attempt],"recorded"),
                        ("open earlier lot attempt beside a later one","registrations",[second_attempt,
                         ("UPDATE stapregistratie SET status='open',afgerond_op=NULL WHERE id=%s",(formreg264,))],"inconsistent"),
                        ("lot attempt registered in another product context","registrations",[close_formation,second_attempt,
                         ("UPDATE stapregistratie SET product_id=%s WHERE lot_id=%s AND poging=2",(foreign264,lot264))],"inconsistent"),
                    )
                    for label,section,statements,expected in semantic:
                        con.execute("SAVEPOINT semantic266")
                        try:
                            con.execute("SET LOCAL session_replication_role=replica")
                            for statement in statements:
                                assert con.execute(*statement).rowcount>0,label
                            con.execute("UPDATE authorization_grant SET product_id=%s WHERE user_id=%s",(w_prod,u["sup"]))
                            con.execute("SET LOCAL session_replication_role=origin")
                            scoped=both264()
                            con.execute("SET LOCAL session_replication_role=replica")
                            con.execute("UPDATE authorization_grant SET product_id=NULL WHERE user_id=%s",(u["sup"],))
                            con.execute("SET LOCAL session_replication_role=origin")
                            full_pair=both264(); full=full_pair[0]
                            # G-H3a-B4 N06: the exact section, under both rights, and the legacy GET: an attempt in
                            # another product context is outside the own scope (identical 404), all else identical.
                            foreign_case="another product" in label
                            check("G-H3a-B3 "+label+": "+section+" is "+expected+" (full right); own right "+("404" if foreign_case else "identical"),
                                  full is not None and vector264(full)==(positive264 if expected=="recorded" else contradiction264 if expected=="contradiction" else history264)
                                  and (full["sections"][section]["data"] is None)==(expected!="recorded")
                                  and (full_pair[1] is None)==(expected=="contradiction")
                                  and (scoped==(None,None) if foreign_case else normalized264(scoped)==normalized264(full_pair)),
                                  str(full and {k:v["status"] for k,v in full["sections"].items()}))
                        finally:
                            con.execute("ROLLBACK TO semantic266"); con.execute("RELEASE SAVEPOINT semantic266")
                    reg264=reg264_saved
                    # B1-F01: modern regime needs the durable activation on exactly the norm release (same product, readable).
                    con.execute("SET LOCAL session_replication_role=replica")
                    sver=copy264("master_recipe_version",ver,{"id":gid(),"revision":99})
                    sround=copy264("recipe_review_round",round264,{"id":gid(),"recipe_version_id":str(sver)})
                    srel=copy264("recipe_release",rel,{"id":gid(),"recipe_version_id":str(sver),"round_id":str(sround),
                                                       "effective_from":"2099-01-01T00:00:00Z","released_at":"2098-12-31T00:00:00Z"})
                    con.execute("SET LOCAL session_replication_role=origin")
                    for label,mutation,params in (
                        ("missing activation","DELETE FROM work_request_lot_activation WHERE work_request_id=%s",(wr,)),
                        ("activation on another release of the same recipe",
                         "UPDATE work_request_lot_activation SET original_release_id=%s,selected_release_id=%s WHERE work_request_id=%s",(srel,srel,wr)),
                    ):
                        con.execute("SAVEPOINT activation264")
                        try:
                            con.execute("SET LOCAL session_replication_role=replica")
                            con.execute(mutation,params)
                            con.execute("SET LOCAL session_replication_role=origin")
                            full,old=both264()
                            check("B1-F01 "+label+": 200 with formation and contract inconsistent, no contract data",
                                  full is not None and full["sections"]["formation"]=={"status":"inconsistent","data":None}
                                  and full["sections"]["contract"]["data"] is None and old is None)
                        finally:
                            con.execute("ROLLBACK TO activation264"); con.execute("RELEASE SAVEPOINT activation264")
                finally:
                    con.execute("ROLLBACK TO closure264"); con.execute("RELEASE SAVEPOINT closure264")
                con.execute("SELECT execution_bind_transaction(%s,%s)",(station_proof,u["sup"]))
                frozen237=val("SELECT evidence->'candidate'->'parameter_identities' FROM lot_contract_snapshot WHERE lot_id=%s",
                              (args235[0],))
                check("WP5.3 0237 atomic formation freezes the selected application identities",
                      frozen237==val("SELECT lot_procedure_parameter_identities(%s)",(candidate_release,))
                      and len(frozen237)==1 and frozen237[0]["step_binding_id"]==str(candidate_formation)
                      and frozen237[0]["parameters"]==[])
                read238="SELECT lot_contract_registration_parameters(%s)"
                field238="SELECT lot_contract_registration_field(%s,%s)"
                evidence238=val(read238,(args235[7],))
                check("WP5.3 0238 exact formation registration resolves only its frozen application",
                      evidence238 is not None and evidence238["registration_id"]==str(args235[7])
                      and evidence238["lot_id"]==str(args235[0]) and evidence238["attempt_no"]==1
                      and evidence238["selected_release_id"]==str(candidate_release)
                      and evidence238["parameters"]==[]
                      and evidence238["application_id"]==str(val("SELECT application_id FROM lot_contract_attempt WHERE registration_id=%s",(args235[7],))))
                check("WP5.3 0238 unknown registration has no inferred parameter proof",
                      val(read238,(val("SELECT gen_random_uuid()"),)) is None)
                global238=val("SELECT id FROM veld WHERE code='S16.2'")
                check("WP5.3 0238 global field never replaces absent frozen parameter",
                      global238 is not None and val(field238,(args235[7],global238)) is None)
                check("WP5.3 0238 no runtime grants on internal parameter reader or guard",
                      not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",(sig,))
                          for sig in ("fabriek.lot_contract_snapshot_parameter_guard()",
                                      "fabriek.lot_contract_frozen_application_parameters(jsonb,integer,jsonb)",
                                      "fabriek.lot_contract_registration_parameters(uuid)",
                                      "fabriek.lot_contract_registration_field(uuid,uuid)")))
                preview239=val("SELECT lot_contract_registration_count_limits(%s)",(args235[7],))
                check("WP5.3 0239 exact empty formation has no applied limits or authorization",
                      preview239 is not None and preview239["registration_id"]==str(args235[7])
                      and preview239["limits"]==[] and preview239["formation_authorized"] is False)
                check("WP5.3 0239 unknown registration cannot calculate limits",
                      val("SELECT lot_contract_registration_count_limits(%s)",(val("SELECT gen_random_uuid()"),)) is None)
                check("WP5.3 0239 no runtime grant on count limit functions",
                      not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",(sig,))
                          for sig in ("fabriek.lot_contract_count_limits(jsonb,integer,jsonb,integer,integer)",
                                      "fabriek.lot_contract_registration_count_limits(uuid)")))
                check("WP5.3 0235 replay reuses the saved server cutoff",
                      val(gateway235,args235)["status"]=="replayed")
                # D148: de vormingsregistratie heeft haar exacte poging; een stap buiten het lotcontract niet.
                check("D148 formation registration carries its exact application attempt",
                      val("SELECT attempt_no FROM lot_contract_attempt WHERE registration_id=%s",(args235[7],))==1)
                d104(None,"D148 a step outside the frozen lot contract is refused",
                     """INSERT INTO stapregistratie(processtap_id,lot_id,poging,pc_id,operator_id)
                        SELECT id,%s,1,%s,%s FROM processtap WHERE code='PS17'""",
                     (args235[0],pc,ops["sup"]),"hoort niet")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT activation233")
                con.execute("RELEASE SAVEPOINT activation233")
            # Real atomic writer under the existing personal proof, in a rollback fixture.
            form231="SELECT work_request_form_lot_contract(%s,%s,%s,%s,%s,%s,%s,%s,%s)"
            args231=(gid(),wr,"L-2026-8101","Fictieve contractvorming","fictief-f104",pc,ops["sup"],
                     gid(),cutoff)
            d104("sup","WP5.3 0231 no direct runtime grant",form231,args231,"permission denied","42501")
            con.execute("SAVEPOINT atomic_formation231")
            try:
                con.execute("SELECT execution_bind_transaction(%s,%s)",(proof["sup"],u["sup"]))
                d104(None,"WP5.3 0231 invalid cutoff never falls back",form231,
                     (*args231[:8],val("SELECT statement_timestamp()+interval '1 day'")),"geldig meetvenster","22023")
                d104(None,"WP5.3 0231 foreign operator cannot form a lot",form231,
                     (*args231[:6],ops["op1"],*args231[7:]),"persoonlijke bevoegdheid","42501")
                occupied231=val("SELECT id FROM stapregistratie ORDER BY id LIMIT 1")
                d104(None,"WP5.3 0231 registration fault rolls back earlier writes",form231,
                     (*args231[:7],occupied231,*args231[8:]),"", "23505")
                check("WP5.3 0231 registration fault leaves source batches and request intact",
                      val("SELECT work_request_lot_contract_sources(%s)",(wr,))==candidate_sources
                      and not val("SELECT EXISTS (SELECT 1 FROM lot WHERE id=%s)",(args231[0],)))
                formed231=val(form231,args231)
                check("WP5.3 0231 commits formation snapshot application and exact first attempt together",
                      formed231["status"]=="formed" and val("""SELECT count(*) FROM lot_contract_snapshot s
                          JOIN lot_contract_application f ON f.lot_id=s.lot_id AND f.recipe_binding_id=s.formation_binding_id
                          JOIN lot_contract_attempt t ON t.application_id=f.id AND t.registration_id=s.formation_registration_id
                          WHERE s.lot_id=%s AND s.selected_release_id=%s AND s.original_release_id=%s AND t.attempt_no=1""",
                          (args231[0],rel,rel))==1)
                d104("sup","WP5.3 0232 contracted replay requires the exact entry point",fl,
                     args231[:8],"Bevroren lotcontract vereist","55000")
                check("WP5.3 0231 identical replay returns existing lot",val(form231,args231)["status"]=="replayed")
                d104(None,"WP5.3 0231 mismatched replay refused",form231,
                     (*args231[:3],"Andere fictieve reden",*args231[4:]),"andere lotvorming","23505")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT atomic_formation231")
                con.execute("RELEASE SAVEPOINT atomic_formation231")
            check("WP5.3 0231 rollback restores work request and removes all formation evidence",
                  val("SELECT work_request_lot_contract_sources(%s)",(wr,))==candidate_sources
                  and not val("SELECT EXISTS (SELECT 1 FROM lot WHERE id=%s)",(args231[0],)))
            # Owner-only storage fixture. The legacy formation route deliberately has no snapshot writer.
            # All lot, release and snapshot facts below disappear with the surrounding savepoint.
            check("WP5.3 0228 storage fixture uses a projected contract",
                  result227["status"]=="projected" and result227["blockers"]==[],str(result227))
            lot228,registration228=gid(),gid()
            # Legacy formation is only open for a norm without a formation phase: lift it for this one formation.
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("DELETE FROM recipe_lot_formation WHERE recipe_version_id=%s",(ver,))
            con.execute("SET LOCAL session_replication_role = origin")
            formed228=doe("sup",fl,(lot228,wr,"L-2026-8101","Fictief opslagbewijs","fictief-f104",pc,ops["sup"],registration228))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (%s,%s)",(ver,candidate_formation))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.3 0228 legacy formation does not synthesize a snapshot",
                  formed228["status"]=="formed"
                  and not val("SELECT EXISTS (SELECT 1 FROM lot_contract_snapshot WHERE lot_id=%s)",(lot228,)))
            insert228="""INSERT INTO lot_contract_snapshot(lot_id,work_request_id,original_release_id,
                    selected_release_id,recipe_version_id,review_round_id,
                    formation_binding_id,formation_registration_id,measurement_cutoff,evidence)
                    VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)"""
            args228=(lot228,wr,rel,candidate_release,candidate_version,candidate_round,
                     candidate_formation,registration228,cutoff,Json(result227))
            d104(None,"WP5.3 0228 wrong formation registration rejected",insert228,
                 (*args228[:7],gid(),*args228[8:]),"geen exacte vormingsregistratie","23514")
            damaged228=dict(result227,candidate=dict(contract227,recipe_version_id=str(gid())))
            d104(None,"WP5.3 0228 mismatched candidate identity rejected",insert228,
                 (*args228[:-1],Json(damaged228)),"Lotcontractidentiteit wijkt af","23514")
            blocked228=dict(result227,status="blocked",blockers=["fictive_blocker"])
            d104(None,"WP5.3 0228 blocked projection cannot be stored",insert228,
                 (*args228[:-1],Json(blocked228)),"Onbewezen lotcontract","23514")
            missing238=dict(result227,candidate={k:v for k,v in contract227.items() if k!="parameter_identities"})
            d104(None,"WP5.3 0238 new snapshot without parameter identities refused",insert228,
                 (*args228[:-1],Json(missing238)),"bevroren lotparameterbewijs","23514")
            altered238=dict(result227,candidate=dict(contract227,parameter_identities=[]))
            d104(None,"WP5.3 0238 new snapshot with conflicting parameter identities refused",insert228,
                 (*args228[:-1],Json(altered238)),"bevroren lotparameterbewijs","23514")
            con.execute(insert228,args228)
            check("WP5.3 0228 owner fixture preserves exact evidence and registration",
                  val("SELECT evidence FROM lot_contract_snapshot WHERE lot_id=%s AND formation_registration_id=%s",
                      (lot228,registration228))==result227)
            # 0229: internal capture from a frozen contract, never from the current product route.
            capture229="SELECT lot_contract_application_capture(%s)"
            d104(None,"WP5.3 0229 unknown lot has no inferred applications",capture229,
                 (gid(),),"Geen bewezen lotprocedure","23514")
            frozen229=contract227["lot_applications"]
            first229=frozen229[0]
            direct229="""INSERT INTO lot_contract_application(lot_id,recipe_occurrence_id,recipe_binding_id,position,application)
                          VALUES (%s,%s,%s,%s,%s)"""
            d104(None,"WP5.3 0229 wrong application position rejected",direct229,
                 (lot228,first229["occurrence_id"],first229["source_step_id"],len(frozen229)+1,Json(first229)),
                 "wijkt af van het bevroren lotcontract","23514")
            d104(None,"WP5.3 0229 foreign binding rejected",direct229,
                 (lot228,first229["occurrence_id"],gid(),1,Json(first229)),
                 "wijkt af van het bevroren lotcontract","23514")
            check("WP5.3 0229 capture creates all exact lot application identities",
                  val(capture229,(lot228,))==len(frozen229)
                  and val("SELECT jsonb_agg(application ORDER BY position) FROM lot_contract_application WHERE lot_id=%s",
                          (lot228,))==frozen229)
            ids229=val("SELECT array_agg(id ORDER BY position) FROM lot_contract_application WHERE lot_id=%s",(lot228,))
            check("WP5.3 0229 replay retains exact application IDs",
                  val(capture229,(lot228,))==len(frozen229)
                  and val("SELECT array_agg(id ORDER BY position) FROM lot_contract_application WHERE lot_id=%s",(lot228,))==ids229)
            d104(None,"WP5.3 0229 duplicate application rejected",direct229,
                 (lot228,first229["occurrence_id"],first229["source_step_id"],1,Json(first229)),
                 "duplicate key","23505")
            d104(None,"WP5.3 0229 immutable application update rejected",
                 "UPDATE lot_contract_application SET position=position WHERE id=%s",(ids229[0],),
                 "onveranderlijk","55000")
            d104(None,"WP5.3 0229 immutable application delete rejected",
                 "DELETE FROM lot_contract_application WHERE id=%s",(ids229[0],),
                 "onveranderlijk","55000")
            check("WP5.3 0229 no direct runtime table or capture privilege",
                  not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_contract_application',%s)",(p,))
                          for p in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"))
                  and not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",(signature,))
                          for signature in ("fabriek.lot_contract_application_capture(uuid)",
                                            "fabriek.lot_contract_application_insert_guard()")))

            # 0230: owner-only proof of the exact formation link, not a new operational writer.
            formation230=val("SELECT id FROM lot_contract_application WHERE lot_id=%s AND recipe_binding_id=%s",
                             (lot228,candidate_formation))
            history230="SELECT registration_count,max_attempt,next_attempt,unresolved_history,open_attempt FROM lot_contract_attempts(%s)"
            capture230="SELECT lot_contract_formation_attempt_capture(%s)"
            insert230="INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no) VALUES (%s,%s,%s)"
            check("WP5.3 0230 unknown application has no attempt history",
                  con.execute(history230,(gid(),)).fetchone() is None)
            check("WP5.3 0230 unlinked same-step history blocks next attempt",
                  con.execute(history230,(formation230,)).fetchone()==(0,None,None,True,False))
            d104(None,"WP5.3 0230 unknown lot cannot infer formation attempt",capture230,
                 (gid(),),"Geen bewezen lotcontract","23514")
            d104(None,"WP5.3 0230 unknown application rejected",insert230,
                 (registration228,gid(),1),"past niet bij exacte toepassing","23514")
            d104(None,"WP5.3 0230 wrong attempt number rejected",insert230,
                 (registration228,formation230,2),"past niet bij exacte toepassing","23514")
            d104(None,"WP5.3 0230 unknown registration rejected",insert230,
                 (gid(),formation230,1),"past niet bij exacte toepassing","23514")
            check("WP5.3 0230 capture links exact formation registration and application",
                  str(val(capture230,(lot228,)))==str(registration228)
                  and con.execute("SELECT application_id,attempt_no FROM lot_contract_attempt WHERE registration_id=%s",
                                  (registration228,)).fetchone()==(formation230,1))
            check("WP5.3 0230 exact open attempt has no next number",
                  con.execute(history230,(formation230,)).fetchone()==(1,1,None,False,True))
            check("WP5.3 0230 identical formation replay preserves one link",
                  str(val(capture230,(lot228,)))==str(registration228)
                  and val("SELECT count(*) FROM lot_contract_attempt WHERE application_id=%s",(formation230,))==1)
            d104(None,"WP5.3 0230 duplicate attempt rejected",insert230,
                 (registration228,formation230,1),"Dubbele lotpoging","23505")
            d104(None,"WP5.3 0230 attempt update rejected",
                 "UPDATE lot_contract_attempt SET attempt_no=attempt_no WHERE registration_id=%s",(registration228,),
                 "onveranderlijk","55000")
            d104(None,"WP5.3 0230 attempt delete rejected",
                 "DELETE FROM lot_contract_attempt WHERE registration_id=%s",(registration228,),
                 "onveranderlijk","55000")
            check("WP5.3 0230 no direct runtime table or function privileges",
                  not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_contract_attempt',%s)",(p,))
                          for p in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"))
                  and not any(val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",(signature,))
                          for signature in ("fabriek.lot_contract_attempts(uuid)",
                                            "fabriek.lot_contract_attempt_insert_guard()",
                                            "fabriek.lot_contract_formation_attempt_capture(uuid)")))

            d104(None,"WP5.3 0228 duplicate snapshot rejected",insert228,args228,"duplicate key","23505")
            d104(None,"WP5.3 0228 immutable update rejected",
                 "UPDATE lot_contract_snapshot SET evidence=evidence WHERE lot_id=%s",(lot228,),"onveranderlijk","55000")
            d104(None,"WP5.3 0228 immutable delete rejected",
                 "DELETE FROM lot_contract_snapshot WHERE lot_id=%s",(lot228,),"onveranderlijk","55000")
            check("WP5.3 0228 no direct runtime table or guard privilege",
                  not any(val("SELECT has_table_privilege('mes_app','fabriek.lot_contract_snapshot',%s)",(p,))
                          for p in ("SELECT","INSERT","UPDATE","DELETE","TRUNCATE"))
                  and not val("SELECT has_function_privilege('mes_app','fabriek.lot_contract_snapshot_insert_guard()','EXECUTE')"))


        finally:
            con.execute("ROLLBACK TO SAVEPOINT lot_contract_fixture226")
            con.execute("RELEASE SAVEPOINT lot_contract_fixture226")
            con.execute("RESET ROLE")

        check("WP5.3 0228 rollback removes fixture lot and contract without changing original request",
              not val("SELECT EXISTS (SELECT 1 FROM lot_contract_snapshot WHERE lot_id=%s)",(lot228,))
              and not val("SELECT EXISTS (SELECT 1 FROM lot WHERE id=%s)",(lot228,))
              and val("SELECT status FROM work_request WHERE id=%s",(wr,))=="planned")

        check("WP5.3 0229 rollback removes exact application identities",
              not val("SELECT EXISTS (SELECT 1 FROM lot_contract_application WHERE lot_id=%s)",(lot228,)))

        check("WP5.3 0230 rollback removes formation attempt evidence",
              not val("SELECT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=%s)",(registration228,)))

        con.execute("SAVEPOINT lot_scale_fixture224")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            phase224=val("""INSERT INTO recipe_procedural_element
                             (recipe_version_id,parent_id,parent_kind,kind,code,name,position)
                             VALUES (%s,%s,'operation','phase','FICTIVE-FORM','Fictief',4) RETURNING id""",(ver,el["OP"]))
            binding224=val("""INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,
                               processtap_code,processtap_naam,execution_level)
                               SELECT %s,%s,id,code,naam,'lot' FROM processtap WHERE code='PS16' RETURNING id""",(ver,phase224))
            con.execute("INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (%s,%s)",(ver,binding224))
            parameter224=val("""INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,
                                unit,measurement_unit_id,frequency,required,responsible_activity,critical)
                                VALUES (%s,%s,'FICTIVE-LIMIT','Fictief','decimal','kg',%s,'per lot',true,'productie',false)
                                RETURNING id""",(ver,phase224,w_kg))
            con.execute("""INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value)
                           VALUES (%s,%s,'decimal','target',10,NULL,NULL),(%s,%s,'decimal','process_limit',NULL,6,12)""",
                        (ver,parameter224)*2)
            con.execute("""INSERT INTO recipe_lot_parameter_scale(recipe_version_id,parameter_id,category,basis)
                           VALUES (%s,%s,'target','fixed'),(%s,%s,'process_limit','batch_count')""",(ver,parameter224)*2)
            con.execute("SET LOCAL session_replication_role = origin")
            d104("sup","WP5.3 0232 configured norm cannot fall back to legacy formation",fl,
                 (gid(),wr,"L-2026-8101","Fictief","fictief-f104",pc,ops["sup"],gid()),
                 "Vrijgegeven lotcontract vereist","55000")
            con.execute("SAVEPOINT new_activation233")
            try:
                order233=val("SELECT production_order_id FROM work_request WHERE id=%s",(wr,))
                als("planner")
                new233=val("SELECT planning_request_create(%s,%s,%s,3,'Fictief D142')->>'id'",
                           (order233,w_hal,rel))
                con.execute("RESET ROLE")
                check("WP5.3 0233 configured new request captures its norm automatically",
                      one("""SELECT original_release_id,selected_release_id FROM work_request_lot_activation
                          WHERE work_request_id=%s""",(new233,))==(rel,rel))
            finally:
                con.execute("ROLLBACK TO SAVEPOINT new_activation233")
                con.execute("RELEASE SAVEPOINT new_activation233")
                con.execute("RESET ROLE")
            scale224="SELECT work_request_lot_formation_limits(%s,%s,%s)"
            result224=val(scale224,(wr,rel,cutoff225))
            limits224={x["basis"]:x for x in result224["limits"] or []}
            check("D140 werkelijke 2 van 3 deelnemende batches schalen alleen de lineaire grens",
                  result224["blockers"]==[] and limits224.get("fixed",{}).get("target")==10
                  and limits224.get("batch_count",{}).get("lower")==4 and limits224.get("batch_count",{}).get("upper")==8,
                  str(result224))
            check("D140 toekomstig meetvenster levert geen grenswaarden",
                  val("SELECT work_request_lot_formation_limits(%s,%s,statement_timestamp()+interval '1 second')",
                      (wr,rel))["limits"] is None)
            con.execute("SET LOCAL session_replication_role = replica")
            source224=val("""INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,
                             unit,measurement_unit_id,frequency,required,responsible_activity,critical)
                             VALUES (%s,%s,'FICTIVE-MASS','Fictief','decimal','kg',%s,'per batch',true,'productie',false)
                             RETURNING id""",(ver,el["PH1"],w_kg))
            field224=val("""INSERT INTO veld(processtap_id,code,naam,soort,eenheid,volgnummer)
                            VALUES (%s,'FICTIVE-MASS','Fictief','gewicht','kg',991) RETURNING id""",(st2,))
            con.execute("""INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,
                               veld_code,veld_naam,veld_soort,veld_eenheid)
                           VALUES (%s,%s,%s,%s,'FICTIVE-MASS','Fictief','gewicht','kg')""",(ver,source224,field224,st2))
            con.execute("""UPDATE recipe_lot_parameter_scale SET basis='measured_mass',mass_parameter_id=%s,
                               mass_unit_id=%s,reference_mass=100,aggregation='sum_participating_batches'
                           WHERE parameter_id=%s AND category='process_limit'""",(source224,w_kg,parameter224))
            con.execute("SET LOCAL session_replication_role = origin")
            check("D140 ontbrekende meetwaarde blokkeert de hele grensset",
                  "missing_or_duplicate_mass_evidence" in val(scale224,(wr,rel,cutoff225))["blockers"])
            rule240=val("SELECT id FROM recipe_lot_parameter_scale WHERE parameter_id=%s AND category='process_limit'",(parameter224,))
            mass_sql240="SELECT work_request_lot_batch_mass_evidence(%s::uuid,%s::uuid,%s::uuid,%s::timestamptz)"
            check("WP5.3 0240 missing exact batch mass evidence blocks preview",
                  val(mass_sql240,(wr,rel,rule240,cutoff225)) is None)
            con.execute("SET LOCAL session_replication_role = replica")
            measurements224=[]
            for batch224,measured224 in ((ba,40),(bb,35)):
                revision224=val("SELECT control_recipe_current_revision(%s)",(batch224,))
                attempt224=val("""SELECT last_registration_id FROM control_recipe_occurrence_progress(%s,%s)
                                  WHERE occurrence_id=%s""",(batch224,revision224,el["PH1"]))
                con.execute("""INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,
                                   unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
                               VALUES (%s,%s,'FICTIVE-MASS','Fictief','decimal','kg',%s,true,false,'PH1',%s,'FICTIVE-MASS',%s)""",
                            (revision224,source224,w_kg,field224,st2))
                measurement224=val("""INSERT INTO waarde(stapregistratie_id,veld_id,gemeten,markering,ingevoerd_door)
                                       VALUES (%s,%s,%s,'ok',%s) RETURNING id""",(attempt224,field224,measured224,ops["op1"]))
                measurements224.append((attempt224,measurement224))
            con.execute("SET LOCAL session_replication_role = origin")
            mass_cutoff224=val("SELECT statement_timestamp()")
            mass224=val(scale224,(wr,rel,mass_cutoff224))
            scaled224={x["basis"]:x for x in mass224["limits"] or []}.get("measured_mass",{})
            check("D140 75 kg uit twee exacte voltooide pogingen schaalt op 100 kg referentie",
                  mass224["blockers"]==[] and scaled224.get("actual")==75 and scaled224.get("lower")==4.5
                  and scaled224.get("upper")==9 and len(scaled224.get("sources",[]))==2,str(mass224))
            proof240=val(mass_sql240,(wr,rel,rule240,mass_cutoff224)) or {}
            check("WP5.3 0240 exact mass source retains rule, unit and selected source identities",
                  proof240.get("mass")==75 and proof240.get("reference_mass")==100
                  and proof240.get("rule_id")==str(rule240) and proof240.get("source_parameter_id")==str(source224)
                  and proof240.get("source_occurrence_id")==str(el["PH1"]) and proof240.get("field_id")==str(field224)
                  and proof240.get("unit_id")==str(w_kg) and proof240.get("formation_authorized") is False,
                  str(proof240))
            check("WP5.3 0240 every participant has exact revision, registration and value evidence",
                  len(proof240.get("sources",[]))==2
                  and {x["batch_id"] for x in proof240.get("sources",[])}=={str(ba),str(bb)}
                  and {(x["registration_id"],x["value_id"]) for x in proof240.get("sources",[])}
                      =={(str(a),str(v)) for a,v in measurements224}
                  and all(x["revision_id"] and x["parameter_snapshot_id"] and x["recipe_release_id"]==str(rel)
                          for x in proof240.get("sources",[])))
            check("WP5.3 0240 unknown rule or release and future cutoff fail closed",
                  val(mass_sql240,(wr,rel,val("SELECT gen_random_uuid()"),mass_cutoff224)) is None
                  and val(mass_sql240,(wr,val("SELECT gen_random_uuid()"),rule240,mass_cutoff224)) is None
                  and val(mass_sql240,(wr,rel,rule240,val("SELECT statement_timestamp()+interval '1 second'"))) is None)
            check("WP5.3 0240 mass evidence helper has no runtime grant",
                  not val("SELECT has_function_privilege('mes_app','fabriek.work_request_lot_batch_mass_evidence(uuid,uuid,uuid,timestamptz)','EXECUTE')"))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("""INSERT INTO waarde(stapregistratie_id,veld_id,gemeten,markering,vervangt_waarde_id,
                               gecorrigeerd_door,correctie_reden)
                           VALUES (%s,%s,45,'ok',%s,%s,'Fictieve correctie na meetvenster')""",
                        (measurements224[0][0],field224,measurements224[0][1],u["sup"]))
            con.execute("SET LOCAL session_replication_role = origin")
            check("D140 gewijzigde meetbron maakt het eerdere meetvenster ongeldig",
                  "missing_or_duplicate_mass_evidence" in val(scale224,(wr,rel,mass_cutoff224))["blockers"])
            check("WP5.3 0240 current correction invalidates earlier mass cutoff",
                  val(mass_sql240,(wr,rel,rule240,mass_cutoff224)) is None)
        finally:
            con.execute("ROLLBACK TO SAVEPOINT lot_scale_fixture224")
            con.execute("RELEASE SAVEPOINT lot_scale_fixture224")
        con.execute("SAVEPOINT lot_source_evidence")
        try:
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("DELETE FROM control_recipe WHERE batch_id=%s",(bb,))
            con.execute("SET LOCAL session_replication_role = origin")
            damaged_preview=val("SELECT work_request_lot_preview(%s)",(wr,))
            check("WP5.3 lot preview refuses an incomplete set of recipe sources",
                  damaged_preview["blockers"]==["batch_not_ready"] and [b["ready"] for b in damaged_preview["batches"]]==[True,False])
            rejected_lot=gid()
            d104("sup","WP5.3 lot formation refuses the same incomplete set",fl,
                 (rejected_lot,wr,"L-2026-8101","Fictief: bron ontbreekt","fictief-f104",pc,ops["sup"],gid()),
                 "nog niet klaar voor een lot","55000")
            check("WP5.3 refused formation preserves both completed batches and the work request",
                  val("SELECT count(*) FROM batch WHERE id IN (%s,%s) AND status='in_productie' AND lot_id IS NULL",(ba,bb))==2
                  and val("SELECT status FROM work_request WHERE id=%s",(wr,))=="planned"
                  and not val("SELECT EXISTS (SELECT 1 FROM lot WHERE id=%s)",(rejected_lot,)))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT lot_source_evidence")
            con.execute("RELEASE SAVEPOINT lot_source_evidence")
        # D188 (0295): een batch hoort bij een order; het lot mag later komen en wisselen tot het gevormd is.
        con.execute("SAVEPOINT lot188")
        try:
            assign188="SELECT job_order_assign_lot(%s,%s,%s,%s)"
            create188="SELECT planning_order_job_create(%s,%s,%s,%s,1000,%s,now()-interval '1 hour',now()+interval '7 hours',%s)"
            for table,signature in (("job_order_lot_assignment",None),(None,"job_order_lot_permits(uuid,uuid,uuid)"),(None,"job_order_lot_match(uuid,uuid,uuid,uuid)")):
                check("D188 afgeschermd "+(table or signature.split("(")[0]),
                      not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,p)) for p in ("SELECT","INSERT","UPDATE","DELETE")) if table
                      else not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
            als("planner")
            order188=val("SELECT planning_order_create(%s,2000,%s,'2027-12-30 06:00+01',5,NULL,'')",(w_prod,w_kg))["id"]
            con.execute("SELECT planning_order_release(%s,0)",(order188,))
            loose=val(create188,(order188,w_hal,None,rel,w_kg,1))["id"]
            con.execute("RESET ROLE")
            check("D188 batch plannen zonder lot",
                  con.execute("SELECT production_order_id::text,hierarchy_id::text,work_request_id FROM job_order WHERE id=%s",(loose,)).fetchone()==(str(order188),str(w_hal),None))
            d104("planner","D188 zonder lot is een gebied nodig",create188,(order188,None,None,rel,w_kg,2),"gebied","22023")
            d104("sup","D188 de ploegleider plant geen batch",create188,(order188,w_hal,None,rel,w_kg,2),"bevoegdheid","42501")
            als("planner")
            view=[x for x in val("SELECT planning_overview(false)")["orders"] if x["id"]==str(order188)][0]
            con.execute("RESET ROLE")
            check("D188 overzicht toont de batch zonder lot bij zijn order",[x["id"] for x in view["jobs"]]==[str(loose)] and view["requests"]==[])
            doe("supervisor","SELECT work_release_confirmed(gen_random_uuid(),%s::uuid[],%s::uuid[],false,NULL,NULL,'fictief-f119')",([loose],[loose]))
            check("D188 batch zonder lot is gewoon uit te geven",
                  one("SELECT j.status,b.batchnummer IS NOT NULL FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.id=%s",(loose,))==("dispatched",True))
            lot188=doe("planner","SELECT planning_request_create(%s,%s,%s,3,'')",(order188,w_hal,rel))["id"]
            d104("op1","D188 de operator deelt niet in",assign188,(jg[0],wr,lot188,"Fictief"),"planner of de ploegleider","42501")
            d104("op1","D188 de operator ziet de keuzelijst niet","SELECT planning_job_lot_options(%s)",(jg[0],),"planner of de ploegleider","42501")
            d104("sup","D188 wisselen vraagt een reden",assign188,(jg[0],wr,lot188," "),"reden","23514")
            d104("sup","D188 verouderd scherm: lot is intussen anders",assign188,(jg[0],None,lot188,"Fictief"),"intussen anders","40001")
            options=doe("sup","SELECT planning_job_lot_options(%s)",(jg[0],))
            check("D188 keuzelijst toont open lots van andere orders, zonder het eigen lot",
                  str(lot188) in [x["id"] for x in options["lots"]] and str(wr) not in [x["id"] for x in options["lots"]] and options["current_work_request_id"]==str(wr))
            before=con.execute("SELECT change_no,status,planned_start,batch_id FROM job_order WHERE id=%s",(jg[0],)).fetchone()
            doe("sup",assign188,(jg[0],wr,lot188,"Fictief: vervangt een andere batch"))
            check("D188 voltooide batch naar een lot van een andere order; uitvoering en teller blijven gelijk",
                  con.execute("SELECT change_no,status,planned_start,batch_id FROM job_order WHERE id=%s",(jg[0],)).fetchone()==before
                  and str(val("SELECT work_request_id FROM job_order WHERE id=%s",(jg[0],)))==str(lot188))
            check("D188 historie: van, naar, wie en waarom",
                  con.execute("SELECT assignment_no,from_work_request_id::text,to_work_request_id::text,assigned_by,reason FROM job_order_lot_assignment WHERE job_order_id=%s",(jg[0],)).fetchall()
                  ==[(1,str(wr),str(lot188),u["sup"],"Fictief: vervangt een andere batch")])
            d104(None,"D188 historie is niet te wijzigen","UPDATE job_order_lot_assignment SET reason='x' WHERE job_order_id=%s",(jg[0],),"onveranderlijk","55000")
            d104(None,"D188 niet buiten het indelen om van lot wisselen","UPDATE job_order SET work_request_id=NULL WHERE id=%s",(jg[0],),"alleen van lot via het indelen","55000")
            d104(None,"D188 order van een batch ligt vast","UPDATE job_order SET production_order_id=%s,change_no=change_no+1 WHERE id=%s",(order188,jg[0]),"onveranderlijk","55000")
            d104(None,"D188 indelen wijzigt niets anders","WITH s AS (SELECT set_config('fabriek.job_lot_assignment','on',true)) UPDATE job_order SET work_request_id=NULL,planned_quantity=1 FROM s WHERE id=%s",(jg[0],),"alleen het lot","55000")
            con.execute("SAVEPOINT history188")
            try:
                con.execute("SELECT set_config('fabriek.job_lot_assignment','on',true)")
                con.execute("UPDATE job_order SET work_request_id=NULL WHERE id=%s",(jg[0],))
                faalt("D188 wissel zonder historie wordt geweigerd","SET CONSTRAINTS job_order_lot_assignment_required IMMEDIATE",bevat="zonder historie",sqlstate="23514")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT history188"); con.execute("RELEASE SAVEPOINT history188")
            d104("planner","D188 lot met batches van een andere order: order niet annuleren",
                 "SELECT planning_order_cancel(%s,1,'Fictief')",(order188,),"open job orders","55000")
            doe("planner",assign188,(loose,None,lot188,None))
            check("D188 eerste indeling vraagt geen reden; dubbele volgorde krijgt het volgende nummer",
                  [r[0] for r in con.execute("SELECT sequence FROM job_order WHERE work_request_id=%s ORDER BY sequence",(lot188,)).fetchall()]==[1,2])
            doe("sup",assign188,(loose,lot188,None,"Fictief: toch later"))
            doe("sup",assign188,(jg[0],lot188,None,"Fictief: weer los"))
            free=doe("op1","SELECT unassigned_lot_batches()")
            check("D188 lotstap toont voltooide batches zonder lot, niet de nog niet gemaakte",[x["batchnummer"] for x in free]==[val("SELECT batchnummer FROM batch WHERE id=%s",(ba,))])
            # Een recept dat met een batch in het lot is uitgesloten.
            con.execute("SAVEPOINT rule188")
            try:
                doe("sup",assign188,(jg[0],None,lot188,None))
                con.execute("SET LOCAL session_replication_role = replica")
                ver188=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES (%s,99,'Fictief',%s,'released') RETURNING id",(rec,owner))
                con.execute("INSERT INTO recipe_compatibility_rule SELECT (jsonb_populate_record(NULL::recipe_compatibility_rule,jsonb_build_object('id',gen_random_uuid(),'recipe_version_id',%s::text,'other_recipe_version_id',%s::text,'reason','Fictief'))).*",(str(ver188),str(ver)))
                rel188=val("INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES (%s,%s,gen_random_uuid(),'2020-01-01 00:00+01','2020-01-01 00:00+01',%s,'Fictief') RETURNING id",(rec,ver188,owner))
                con.execute("UPDATE job_order SET recipe_release_id=%s WHERE id=%s",(rel188,loose))
                con.execute("SET LOCAL session_replication_role = origin")
                d104("sup","D188 uitgesloten recepten komen niet in één lot",assign188,(loose,None,lot188,None),"incompatibel","23514")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT rule188"); con.execute("RELEASE SAVEPOINT rule188")
            con.execute("SAVEPOINT product188")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                other188=val("INSERT INTO product(code,naam) VALUES ('F188','Fictief ander product') RETURNING id")
                con.execute("UPDATE production_order SET product_id=%s WHERE id=%s",(other188,order188))
                con.execute("SET LOCAL session_replication_role = origin")
                d104("sup","D188 ander product komt niet in dit lot",assign188,(jg[0],None,lot188,None),"hetzelfde product","23514")
            finally:
                con.execute("ROLLBACK TO SAVEPOINT product188"); con.execute("RELEASE SAVEPOINT product188")
            con.execute("SAVEPOINT rejected188")
            try:
                con.execute("SET LOCAL session_replication_role = replica")
                con.execute("UPDATE batch SET status='afgekeurd' WHERE id IN (%s,%s)",(ba,bb))
                con.execute("INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by) VALUES (%s,%s,%s,%s)",(wr,rel,rel,owner))
                con.execute("SET LOCAL session_replication_role = origin")
                d104("sup","D188 afgekeurde batch komt niet in een lot",assign188,(jg[0],None,lot188,None),"afgekeurd","55000")
                check("D188 afgekeurde batch in een lot met lotcontract houdt het vormen tegen",
                      "rejected_batch" in val("SELECT work_request_lot_preview(%s)",(wr,))["blockers"])
                doe("sup",assign188,(jg[1],wr,None,"Fictief: afgekeurd"))
                check("D188 afgekeurde batch kan er wel uit","rejected_batch" not in val("SELECT work_request_lot_preview(%s)",(wr,))["blockers"])
            finally:
                con.execute("ROLLBACK TO SAVEPOINT rejected188"); con.execute("RELEASE SAVEPOINT rejected188")
            doe("sup",assign188,(jg[0],None,lot188,None))
            lid188=gid()
            formed=doe("sup",fl,(lid188,lot188,"L-2026-8188","Fictief: één batch","fictief-f104",pc,ops["sup"],gid()))
            check("D188 lot gevormd uit een batch van een andere order",formed["status"]=="formed" and formed["batch_count"]==1
                  and val("SELECT lot_id FROM batch WHERE id=%s",(ba,))==lid188,str(formed))
            members=doe("sup","SELECT lot_genealogy_read('L-2026-8188')")["sections"]["current_members"]["data"]
            check("D188 lotsamenstelling noemt per batch de productieorder",
                  [m["production_order_code"] for m in members]==[val("SELECT code FROM production_order WHERE id=%s",(o,))],str(members))
            d104("sup","D188 na het vormen ligt de samenstelling vast",assign188,(jg[0],lot188,None,"Fictief"),"ligt vast","55000")
            d104("sup","D188 geen batch erbij na het vormen",assign188,(jg[1],wr,lot188,"Fictief"),"ligt vast","55000")
            con.execute("SET CONSTRAINTS ALL IMMEDIATE"); con.execute("SET CONSTRAINTS ALL DEFERRED")
            check("D188 historie sluit aan op de indeling van elke batch",
                  val("""SELECT count(*) FROM job_order j WHERE j.work_request_id IS DISTINCT FROM coalesce((SELECT a.to_work_request_id FROM job_order_lot_assignment a
                         WHERE a.job_order_id=j.id ORDER BY a.assignment_no DESC LIMIT 1),j.work_request_id)""")==0)
        finally:
            con.execute("ROLLBACK TO SAVEPOINT lot188"); con.execute("RELEASE SAVEPOINT lot188")
        # D189 (0296): lotnummers per product; de vorm is een instelling en het nummer hoort bij het lot vanaf het plannen.
        con.execute("SAVEPOINT number189")
        try:
            set189="SELECT product_lot_numbering_set(%s,%s,%s,%s,%s)"
            for table in ("lot_number","product_lot_numbering"):
                check("D189 geen directe toegang "+table,not any(val("SELECT has_table_privilege('mes_app',%s,%s)",("fabriek."+table,p)) for p in ("SELECT","INSERT","UPDATE","DELETE")))
            check("D189 uitgifte is afgesloten voor de app",not val("SELECT has_function_privilege('mes_app','fabriek.lot_number_issue(uuid)','EXECUTE')"))
            eng189=val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f104.eng','pending',wachtwoord_hash('fictief-f104')) RETURNING id")
            con.execute("INSERT INTO authorization_grant(user_id,role_code) VALUES (%s,'process_engineer')",(eng189,))
            u["eng"]=eng189; proof["eng"]=val("SELECT session_proof FROM execution_session_login('f104.eng','fictief-f104',NULL)")
            number_of=lambda request: val("SELECT (SELECT number FROM lot_number WHERE work_request_id=%s)",(request,))
            check("D189 zonder instelling heeft het lot nog geen nummer",number_of(wr) is None)
            d104("planner","D189 de planner stelt de nummers niet in",set189,(w_prod,None,"XTZ",6,1),"bevoegdheid","42501")
            for prefix,digits,start,text in (("XT9",6,1,"eindig niet op een cijfer"),("9XT",6,1,"begin met een letter"),("L-",6,1,"al in gebruik"),("B-X",6,1,"al in gebruik"),("XTZ",2,1,"3 tot 10"),("XTZ",3,1000,"past"),("XTZ",6,0,"past")):
                d104("eng",f"D189 ongeldige vorm geweigerd {prefix}/{digits}/{start}",set189,(w_prod,None,prefix,digits,start),text,"22023")
            open189=val("SELECT count(*) FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE o.product_id=%s AND w.status='planned'",(w_prod,))
            saved=doe("eng",set189,(w_prod,None,"xtz",6,1))
            check("D189 open lots krijgen bij de eerste keer meteen een nummer",saved["assigned"]==open189 and number_of(wr).startswith("XTZ00000"),str(saved))
            d104("eng","D189 verouderd scherm",set189,(w_prod,None,"XTZ",6,50),"intussen gewijzigd","40001")
            d104("eng","D189 geen nummers opnieuw uitgeven",set189,(w_prod,0,"XTZ",6,1),"al lotnummers uitgegeven","22023")
            newlot=lambda: doe("planner","SELECT planning_request_create(%s,%s,%s,3,'')",(o,w_hal,rel))["id"]
            first,second=newlot(),newlot()
            check("D189 elk nieuw lot het volgende nummer",int(number_of(second)[3:])==int(number_of(first)[3:])+1==open189+2)
            doe("planner","SELECT planning_request_cancel(%s,0,'Fictief')",(second,))
            check("D189 nummer van een geannuleerd lot komt niet terug",int(number_of(newlot())[3:])==open189+3)
            other189=val("INSERT INTO product(code,naam) VALUES ('300010201','Fictief poeder') RETURNING id")
            d104("eng","D189 beginletters zijn van één product",set189,(other189,None,"XTZ",6,1),"ander product","23505")
            check("D189 productcode staat los van het lotnummer",doe("eng",set189,(other189,None,"QRS-",4,17))["prefix"]=="QRS-"
                  and [x["example"] for x in doe("eng","SELECT product_lot_numbering_list()") if x["product_id"]==str(other189)]==["QRS-0017"])
            doe("eng",set189,(w_prod,0,"NEW-",4,9999))
            last=newlot()
            check("D189 wijziging geldt voor nieuwe lots; bestaande nummers blijven",number_of(last)=="NEW-9999" and number_of(first).startswith("XTZ"))
            d104("planner","D189 op is op","SELECT planning_request_create(%s,%s,%s,3,'')",(o,w_hal,rel),"zijn op","55000")
            d104(None,"D189 uitgegeven nummer wijzigt niet","UPDATE lot_number SET number='XTZ999999' WHERE work_request_id=%s",(wr,),"onveranderlijk","55000")
            d104(None,"D189 uitgegeven nummer niet voor een ander lot","INSERT INTO lot(lotnummer) VALUES (%s)",(number_of(first),),"ander lot","23505")
            d104(None,"D189 zelfbedacht nummer geweigerd","INSERT INTO lot(lotnummer) VALUES ('XTZ777777')",(),"niet uitgegeven","23514")
            d104(None,"D189 lotnummer lijkt nooit op een batchnummer","INSERT INTO lot(lotnummer) VALUES ('B-2026-0001')",(),"","23514")
            d104("sup","D189 ander getypt nummer dan uitgegeven",fl,(gid(),wr,"L-2026-8189","Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],gid()),"heeft al lotnummer","22023")
            lid189,reg189=gid(),gid()
            formed=doe("sup",fl,(lid189,wr,None,"Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],reg189))
            check("D189 lot krijgt het uitgegeven nummer zonder typen",formed["status"]=="formed" and val("SELECT lotnummer FROM lot WHERE id=%s",(lid189,))==number_of(wr),str(formed))
            check("D189 herhaald verzoek geeft hetzelfde lot",doe("sup",fl,(lid189,wr,None,"Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],reg189))["status"]=="replayed")
            d104(None,"D189 gevormd lot houdt zijn nummer","UPDATE lot SET lotnummer='L-2026-8189' WHERE id=%s",(lid189,),"wijzigt niet","55000")
            check("D189 lotgegevens leesbaar op het nieuwe nummer",(doe("sup","SELECT lot_control_recipe_read(%s)",(number_of(wr),)) or {}).get("actual_batch_count")==2)
        finally:
            con.execute("ROLLBACK TO SAVEPOINT number189"); con.execute("RELEASE SAVEPOINT number189")
            u.pop("eng",None); proof.pop("eng",None)
        # D190 (0297): twee personen. De operator vormt, de ploegleider keurt goed met eigen naam en wachtwoord.
        con.execute("SAVEPOINT approve190")
        try:
            two190="SELECT work_request_form_lot_approved(%s,%s,%s,%s,%s,%s,%s,%s,%s)"
            for signature in ("lot_approver_authenticate(text,text,text,uuid)","work_request_form_lot_as(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid)",
                              "work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,timestamptz,uuid)"):
                check("D190 interne functie afgesloten "+signature.split("(")[0],not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
            failed=lambda name: val("SELECT count(*) FROM inlogpoging WHERE gebruikersnaam=%s AND uitkomst='mislukt'",(name,))
            before=failed("f104.sup")
            why="Fictief: één batch vervallen"
            attempt=lambda who,name,password: doe(who,two190,(gid(),wr,"L-2026-8190",why,name,password,pc,ops[who],gid()))["status"]
            check("D190 fout wachtwoord van de goedkeurder: geen lot, wel geteld",attempt("op1","f104.sup","fout")=="denied" and failed("f104.sup")==before+1)
            check("D190 onbekende naam geeft dezelfde uitkomst",attempt("op1","f104.niemand","fictief-f104")=="denied")
            check("D190 een operator keurt zichzelf niet goed",attempt("op1","f104.op1","fictief-f104")=="not_permitted")
            check("D190 Kwaliteit keurt dit niet goed",attempt("op1","f104.qa","fictief-f104")=="not_permitted")
            d104("op1","D190 naam en wachtwoord zijn verplicht",two190,(gid(),wr,"L-2026-8190",why," ","x",pc,ops["op1"],gid()),"Naam en wachtwoord","22023")
            d104("qa","D190 wie geen lot mag vormen, kan het ook niet met goedkeuring",two190,(gid(),wr,"L-2026-8190",why,"f104.sup","fictief-f104",pc,ops["qa"],gid()),"bevoegdheid","42501")
            d104("op1","D190 reden blijft verplicht",two190,(gid(),wr,"L-2026-8190",None,"f104.sup","fictief-f104",pc,ops["op1"],gid()),"geef een reden","22023")
            check("D190 na alle weigeringen is er geen lot",val("SELECT status FROM work_request WHERE id=%s",(wr,))=="planned")
            lid190,reg190=gid(),gid()
            formed=doe("op1",two190,(lid190,wr,"L-2026-8190",why,"F104.SUP","fictief-f104",pc,ops["op1"],reg190))
            check("D190 operator vormt, ploegleider keurt goed: beide personen vastgelegd",formed["status"]=="formed"
                  and one("SELECT formed_by,approved_by FROM lot_control_recipe WHERE lot_id=%s",(lid190,))==(u["op1"],u["sup"]),str(formed))
            check("D190 herhaald verzoek geeft hetzelfde lot",doe("op1",two190,(lid190,wr,"L-2026-8190",why,"f104.sup","fictief-f104",pc,ops["op1"],reg190))["status"]=="replayed")
            section=doe("sup","SELECT lot_genealogy_read('L-2026-8190')")["sections"]["formation"]
            check("D190 lotgenealogie noemt vormer en goedkeurder",section["status"]=="recorded" and section["data"]["formed_by"]["identifier"]=="f104.op1"
                  and section["data"]["approved_by"]["identifier"]=="f104.sup",str(section))
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE lot_control_recipe SET approved_by=NULL WHERE lot_id=%s",(lid190,))
            con.execute("SET LOCAL session_replication_role = origin")
            check("D190 ontbrekende goedkeurder blijft een tegenspraak",doe("sup","SELECT lot_genealogy_read('L-2026-8190')")["sections"]["formation"]["status"]=="inconsistent")
        finally:
            con.execute("ROLLBACK TO SAVEPOINT approve190"); con.execute("RELEASE SAVEPOINT approve190")
        d104("op1","F6-104-B03 afwijkend aantal zonder reden geweigerd",fl,(gid(),wr,"L-2026-8101",None,None,pc,ops["op1"],gid()),"2 batches in plaats van 3","22023")
        d104("op1","F6-104-B04 recept eist goedkeuring: operator vormt het afwijkende lot niet",fl,(gid(),wr,"L-2026-8101","Fictief: één batch vervallen",None,pc,ops["op1"],gid()),"ploegleider","42501")
        check("F6-104-B04 verkeerd wachtwoord: geen lot",doe("sup",fl,(gid(),wr,"L-2026-8101","Fictief: één batch vervallen","fout",pc,ops["sup"],gid()))=={"status":"denied"}
              and val("SELECT status FROM work_request WHERE id=%s",(wr,))=="planned")
        lid,reg=gid(),gid()
        r_=doe("sup",fl,(lid,wr,"L-2026-8101","Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],reg))
        check("F6-104-B05 ploegleider vormt het lot met reden en wachtwoord",r_=={"status":"formed","lot_id":str(lid),"batch_count":2,"deviation":True},str(r_))
        x=con.execute("SELECT nominal_batch_count,actual_batch_count,deviation_reason,approved_by,jsonb_array_length(composition),lot_route FROM lot_control_recipe WHERE lot_id=%s",(lid,)).fetchone()
        check("F6-104-B06 lot-Control Recipe: norm, werkelijk aantal, reden, goedkeuring, samenstelling en lotroute",
              x[:5]==(3,2,"Fictief: één batch vervallen",u["sup"],2) and len(x[5])>0,str(x))
        check("F6-104-B07 batches in het lot, work request gevormd met historie, lotstap geopend",
              val("SELECT count(*) FROM batch WHERE lot_id=%s AND status='in_lot'",(lid,))==2
              and con.execute("SELECT status,lot_id FROM work_request WHERE id=%s",(wr,)).fetchone()==("lot_formed",lid)
              and val("SELECT to_status FROM work_request_status_history WHERE work_request_id=%s ORDER BY change_no DESC LIMIT 1",(wr,))=="lot_formed"
              and val("SELECT status FROM stapregistratie WHERE id=%s",(reg,))=="open")
        check("F6-104-B08 herhaald verzoek: vastgelegde uitkomst",doe("sup",fl,(lid,wr,"L-2026-8101","Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],reg))["status"]=="replayed")
        sources=val("SELECT composition FROM lot_control_recipe WHERE lot_id=%s",(lid,))
        check("WP5.3 formed lot records the exact Control Recipe revisions and releases",
              [(s["control_recipe_revision_id"],s["recipe_release_id"]) for s in sources]
              ==[(str(val("SELECT control_recipe_current_revision(%s)",(batch,))),str(rel)) for batch in (ba,bb)])
        d104("sup","WP5.3 replay requires the original lot step registration",fl,
             (lid,wr,"L-2026-8101","Fictief: één batch vervallen","fictief-f104",pc,ops["sup"],gid()),
             "andere lotregistratie","23505")
        d104(None,"F6-104-B09 lot-Control Recipe onveranderlijk","UPDATE lot_control_recipe SET deviation_reason='x' WHERE lot_id=%s",(lid,),"onveranderlijk","55000")
        d104(None,"F6-104-B10 work request niet buiten de lotstap op gevormd","UPDATE work_request SET status='cancelled',change_no=change_no+1 WHERE id=%s",(wr,),"onveranderlijk","55000")
        d104(None,"F6-104-B11 PoC-lotvorming weigert batches met Control Recipe",
             "SELECT maak_lot('L-2026-8102',ARRAY[%s,%s,%s,%s]::uuid[],%s,%s)",(ba,bb,bc,ba,pc,ops["op1"]),"work request","55000")
        rd=doe("sup","SELECT lot_control_recipe_read('L-2026-8101')")
        check("F6-104-B12 lot-Control Recipe leesbaar voor wie het lot mag zien",rd and rd["actual_batch_count"]==2 and rd["approved_by"]=="f104.sup",str(rd))
        con.execute("SAVEPOINT frozen_lot212")
        try:
            # Fictieve routewijziging na lotvorming, zonder de opgeslagen snapshot aan te raken.
            remove_step=val("SELECT id FROM processtap WHERE code=%s",(x[5][1],))
            actual_route="SELECT s.code FROM lot_execution_route(%s) r JOIN processtap s ON s.id=r.processtap_id ORDER BY r.plek"
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("""INSERT INTO product_stap(product_id,processtap_id,plek)
                           SELECT %s,processtap_id,plek FROM route(%s) WHERE processtap_id<>%s ON CONFLICT DO NOTHING""",
                        (w_prod,w_prod,remove_step))
            con.execute("DELETE FROM product_stap WHERE product_id=%s AND processtap_id=%s",(w_prod,remove_step))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.3 0212 productroute wijzigen verandert opgeslagen lotroute niet",
                  val("SELECT in_route(%s,%s)",(w_prod,remove_step)) is False
                  and [code for (code,) in con.execute(actual_route,(lid,))]==x[5])
            con.execute("SET LOCAL session_replication_role = replica")
            con.execute("UPDATE stapregistratie SET status='afgerond',afgerond_op=clock_timestamp(),afgerond_door=operator_id WHERE id=%s",(reg,))
            con.execute("SET LOCAL session_replication_role = origin")
            check("WP5.3 0212 toegewezen lotstap blijft zichtbaar in werkvoorraad",
                  "L-2026-8101" in wv(x[5][1]))
            # Owner-only fault injection, rolled back before the real positive start.
            # An invalid frozen route must never fall back to the current product route.
            for route_kind, invalid_route in (
                ("duplicate", x[5]+[x[5][1]]),
                ("unknown", x[5]+["FICTIEF-ONBEKENDE-LOTSTAP-0212"]),
            ):
                con.execute("SAVEPOINT invalid_frozen_lot_route")
                try:
                    con.execute("SET LOCAL session_replication_role = replica")
                    con.execute("UPDATE lot_control_recipe SET lot_route=%s WHERE lot_id=%s",(Json(invalid_route),lid))
                    con.execute("SET LOCAL session_replication_role = origin")
                    check(f"WP5.3 0212 {route_kind} frozen route has no executable steps",
                          val("SELECT count(*) FROM lot_execution_route(%s)",(lid,))==0
                          and val("SELECT lot_execution_previous(%s,%s)",(lid,remove_step)) is None
                          and val("SELECT lot_execution_last(%s)",(lid,)) is None)
                    check(f"WP5.3 0212 {route_kind} frozen route excludes lot from work queue",
                          "L-2026-8101" not in wv(x[5][1]))
                    d104("op1",f"WP5.3 0212 {route_kind} frozen route rejects personal start",
                         "SELECT execution_step_start(%s,NULL,%s,%s,%s,%s)",
                         (x[5][1],lid,pc,ops["op1"],gid()),"hoort niet bij de route")
                finally:
                    con.execute("ROLLBACK TO SAVEPOINT invalid_frozen_lot_route")
                    con.execute("RELEASE SAVEPOINT invalid_frozen_lot_route")
            check("WP5.3 0212 rollback restores frozen route and work queue",
                  [code for (code,) in con.execute(actual_route,(lid,))]==x[5]
                  and "L-2026-8101" in wv(x[5][1]))
            started212=doe("op1","SELECT execution_step_start(%s,NULL,%s,%s,%s,%s)",(x[5][1],lid,pc,ops["op1"],gid()))
            check("WP5.3 0212 persoonlijke start volgt de bevroren lotroute",
                  one("SELECT lot_id,processtap_id FROM stapregistratie WHERE id=%s",(started212,))==(lid,remove_step))
        finally:
            con.execute("ROLLBACK TO SAVEPOINT frozen_lot212")
            con.execute("RELEASE SAVEPOINT frozen_lot212")

    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    check("D191 geen losse batches meer in de lotstap",val("SELECT count(*) FROM werkvoorraad((SELECT code FROM processtap WHERE is_lot_stap))")==0)
    print("\n#147 (0186): Batches plannen en lotvoorstellen maken geen nieuw werk meer (D130/L4)")
    check("F6-147-00 weigerfunctie niet uitvoerbaar voor de app",not val("SELECT has_function_privilege('mes_app','fabriek.legacy_planning_retired_guard(text)','EXECUTE')"))
    con.execute("BEGIN")
    try:
        prd_a=val("SELECT id FROM product WHERE code='PRD-A'")
        planner=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.planner'")
        # Eigenaar zonder SET ROLE: fixtures en testdata blijven werken.
        nrs=[r[0] for r in con.execute("SELECT plan_batches(5,current_date+3,%s,'Fictief F6-147',%s)",(prd_a,planner))]
        check("F6-147-A01 eigenaar maakt nog plannerbatches (fixture, testdata)",len(nrs)==5)
        ids=[val("SELECT id FROM batch WHERE batchnummer=%s",(n,)) for n in nrs]
        vid=val("SELECT bewaar_lot_voorstel(NULL,%s,'Fictief F6-147',%s)",(ids[:4],planner))
        vnr=val("SELECT nummer FROM lot_voorstel WHERE id=%s",(vid,))
        check("F6-147-A02 eigenaar maakt nog een lotvoorstel (fixture)",val("SELECT status FROM lot_voorstel WHERE id=%s",(vid,))=="open")
        aantal=lambda: (val("SELECT count(*) FROM batch"),val("SELECT count(*) FROM lot_voorstel"),val("SELECT count(*) FROM lot_voorstel_batch"))
        voor=aantal()
        def f147(label,sql,params=(),bevat="",sqlstate=None):
            con.execute("SAVEPOINT f147")
            faalt(label,sql,params,bevat,sqlstate)
            con.execute("ROLLBACK TO SAVEPOINT f147")
            con.execute("RELEASE SAVEPOINT f147")
        # De app (en een eigenaarsessie met SET ROLE mes_app) wordt geweigerd.
        con.execute("SET ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('mes.planner','demo',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,false)",(proof,))
        try:
            f147("F6-147-B01 planner plant geen nieuwe batches meer (alleen werkvrijgave)",
                  "SELECT execution_plan_legacy_batches(1,current_date+3,%s,NULL)",(prd_a,),bevat="alleen bij de werkuitgifte",sqlstate="55000")
            f147("F6-147-B05 basisfunctie blijft eigenaar-only","SELECT plan_batches(1,current_date,NULL,NULL,NULL)",bevat="permission denied")
            check("F6-147-B04 niets aangemaakt of gewijzigd",aantal()==voor
                  and val("SELECT array_agg(batch_id ORDER BY batch_id) FROM lot_voorstel_batch WHERE voorstel_id=%s",(vid,))==sorted(ids[:4]))
            con.execute("SELECT execution_cancel_planned_batch(%s,'Fictief: order vervallen')",(nrs[4],))
            check("F6-147-C01 bestaande plannerbatch kan nog vervallen",val("SELECT status FROM batch WHERE id=%s",(ids[4],))=="vervallen")
            con.execute("UPDATE batch SET geplande_dag=current_date+4 WHERE id=%s",(ids[3],))
            check("F6-147-C02 bestaande plannerbatch kan nog naar een andere dag",val("SELECT geplande_dag=current_date+4 FROM batch WHERE id=%s",(ids[3],)))
            f147("D191 4 losse batches samenstellen kan niet meer","SELECT execution_create_lot('L-2026-9191',%s,NULL,NULL,NULL,NULL,NULL)",(ids[:4],),
                 bevat="deelt batches in een lot in",sqlstate="55000")
            f147("D191 ook niet van papier","""SELECT execution_paper_entry('PS16','L-2026-9191',ARRAY['B-2026-0001'],(SELECT id FROM pc WHERE actief LIMIT 1),
                 (SELECT id FROM operator LIMIT 1),now()-interval '2 hours',now()-interval '1 hour','Fictief','[]','[]')""",(),bevat="deelt batches in een lot in",sqlstate="55000")
        finally:
            con.execute("RESET fabriek.execution_proof")
            con.execute("RESET ROLE")
        vrijgave=val("SELECT pg_get_functiondef('fabriek.work_release_confirmed(uuid,uuid[],uuid[],boolean,text,timestamptz,text)'::regprocedure)")
        check("F6-147-B06 werkvrijgave maakt haar eigen batches, buiten plan_batches om",
              "INSERT INTO batch(" in vrijgave and "plan_batches" not in vrijgave)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    if group == "db-control-execution":
        con.close()
        return report_results()

    run_db_stabilization(con, one, val, faalt, check)

    return report_results()


def report_results():
    fout = [r for r in resultaten if not r[1]]
    print(f"\n{len(resultaten) - len(fout)} van {len(resultaten)} controles geslaagd")
    return 1 if fout else 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Destructive regression tests on an isolated fictitious test database")
    parser.add_argument("dsn", nargs="?", default=DEFAULT_DSN)
    parser.add_argument("--group", choices=("full", "db-security", "db-authorization", "db-batch-lot", "db-master-recipe", "db-resources", "db-planning-release", "db-control-execution"), default="full")
    args = parser.parse_args()
    DSN = args.dsn
    sys.exit(main(args.group))
