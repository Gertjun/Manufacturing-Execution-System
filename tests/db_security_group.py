"""Technical database security regression group; shared by full and targeted runs."""


def run_db_security(con, one, val, faalt, check, ROOT):
    print("\nD100 technische rollidmaatschappen")
    rechten_sql = (ROOT / "db/rechten.sql").read_text()
    # Gebruik de bestaande voorgedefinieerde rol zonder objecten of gegevens te wijzigen.
    for login in ("mes_app", "mes_security_channel"):
        con.execute(f"GRANT pg_read_all_data TO {login}")
        try:
            faalt(f"D100 {login}: ongewenst rollidmaatschap geweigerd",
                  rechten_sql, bevat="Onveilige technische MES-databaserol")
            check(f"D100 {login}: afwijking niet stilzwijgend verwijderd",
                  val("SELECT pg_has_role(%s,'pg_read_all_data','MEMBER')", (login,)))
        finally:
            con.execute(f"REVOKE pg_read_all_data FROM {login}")
    con.execute("ALTER ROLE mes_security_channel LOGIN")
    try:
        faalt("D100 securitykanaal mag geen login zijn", rechten_sql,
              bevat="Onveilige technische MES-databaserol")
    finally:
        con.execute("ALTER ROLE mes_security_channel NOLOGIN")
    con.execute(rechten_sql)
    check("D100 beperkte technische rollen geaccepteerd", True)
    print("\nD100 vertrouwd public-schema")
    con.execute("GRANT CREATE ON SCHEMA public TO PUBLIC")
    try:
        faalt("D100 public CREATE voor iedereen geweigerd", rechten_sql,
              bevat="Onvertrouwd public-schema")
    finally:
        con.execute("REVOKE CREATE ON SCHEMA public FROM PUBLIC")
    con.execute(rechten_sql)
    check("D100 vertrouwd public-schema geaccepteerd", True)
    print("\nD100 effectieve SECURITY DEFINER-eigenschappen")
    check("D100 alle definerfuncties hebben vertrouwd zoekpad",
          val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                 WHERE n.nspname='fabriek' AND p.prosecdef AND NOT EXISTS
                 (SELECT 1 FROM unnest(coalesce(p.proconfig,ARRAY[]::text[])) c
                  WHERE replace(c,' ','') IN ('search_path=pg_catalog,fabriek,pg_temp',
                                              'search_path=pg_catalog,fabriek,public,pg_temp'))""")==0)
    check("D100 alle definerfuncties eigendom van schema-eigenaar",
          val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                 WHERE n.nspname='fabriek' AND p.prosecdef AND p.proowner<>n.nspowner""")==0)
    check("D100 geen PUBLIC-uitvoering van definerfuncties",
          val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                 CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
                 WHERE n.nspname='fabriek' AND p.prosecdef AND a.grantee=0 AND a.privilege_type='EXECUTE'""")==0)
    con.execute("ALTER FUNCTION fabriek.execution_session_actor(text) SET search_path=pg_temp,fabriek")
    try:
        faalt("D100 rechteninstallatie weigert onveilig definerzoekpad",
              (ROOT / "db/rechten.sql").read_text(),bevat="Onveilige SECURITY DEFINER-interface")
    finally:
        con.execute("ALTER FUNCTION fabriek.execution_session_actor(text) SET search_path=pg_catalog,fabriek,pg_temp")
    con.execute((ROOT / "db/rechten.sql").read_text())
    print("\nD100 historische functie- en schemarechten")
    con.execute("GRANT EXECUTE ON FUNCTION fabriek.maak_herbewerking(text,text,text,uuid,uuid) TO PUBLIC")
    con.execute("GRANT EXECUTE ON FUNCTION fabriek.authorization_channel_requests() TO mes_app WITH GRANT OPTION")
    con.execute("GRANT EXECUTE ON FUNCTION fabriek.execution_session_login(text,text,text) TO mes_security_channel")
    con.execute("GRANT CREATE ON SCHEMA fabriek TO PUBLIC")
    con.execute("GRANT USAGE,CREATE ON SCHEMA fabriek TO mes_app WITH GRANT OPTION")
    con.execute((ROOT / "db/rechten.sql").read_text())
    con.execute((ROOT / "db/rechten.sql").read_text())
    for login in ("mes_app","batchgui_app","mes_security_channel"):
        if val("SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=%s)",(login,)):
            check(f"D100 {login}: geen CREATE in fabriek",
                  not val("SELECT has_schema_privilege(%s,'fabriek','CREATE')",(login,)))
            check(f"D100 {login}: geen USAGE-delegatie",
                  not val("SELECT has_schema_privilege(%s,'fabriek','USAGE WITH GRANT OPTION')",(login,)))
            check(f"D100 {login}: geen functie-delegatie",
                  val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                         WHERE n.nspname='fabriek' AND has_function_privilege(%s,p.oid,'EXECUTE WITH GRANT OPTION')""",(login,))==0)
            check(f"D100 {login}: oude herbewerkingsfunctie niet uitvoerbaar",
                  not val("SELECT has_function_privilege(%s,'fabriek.maak_herbewerking(text,text,text,uuid,uuid)','EXECUTE')",(login,)))
    check("D100 gewone runtime kan securitykanaal niet uitvoeren",
          not val("SELECT has_function_privilege('mes_app','fabriek.authorization_channel_requests()','EXECUTE')"))
    check("D100 securitykanaal kan runtime-login niet uitvoeren",
          not val("SELECT has_function_privilege('mes_security_channel','fabriek.execution_session_login(text,text,text)','EXECUTE')"))
    check("D100 exact zeven uitvoerbare securitykanaalfuncties",
          val("""SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                 WHERE n.nspname='fabriek' AND has_function_privilege('mes_security_channel',p.oid,'EXECUTE')""")==7)
    check("D100 persoonlijk gebonden security-aanvragen blijven toegankelijk",
          val("SELECT has_function_privilege('mes_security_channel','fabriek.authorization_channel_requests()','EXECUTE')"))
    check("D100 runtime-login blijft toegankelijk",
          val("SELECT has_function_privilege('mes_app','fabriek.execution_session_login(text,text,text)','EXECUTE')"))
    print("\nD100 historische tabel- en kolomgrants")
    con.execute("GRANT UPDATE(gemeten), REFERENCES(id) ON waarde TO mes_app WITH GRANT OPTION")
    con.execute("GRANT SELECT(proof_hash) ON execution_session TO PUBLIC")
    con.execute("GRANT SELECT(wachtwoord_hash) ON gebruiker TO mes_security_channel")
    con.execute("GRANT TRIGGER ON waarde TO mes_app")
    con.execute("GRANT INSERT(role_code) ON authorization_grant TO PUBLIC")
    con.execute((ROOT / "db/rechten.sql").read_text())
    con.execute((ROOT / "db/rechten.sql").read_text())
    for login in ("mes_app","batchgui_app","mes_security_channel"):
        if val("SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=%s)",(login,)):
            for tabel,kolom,recht in (("waarde","gemeten","UPDATE"),("waarde","id","REFERENCES"),
                                       ("execution_session","proof_hash","SELECT"),
                                       ("gebruiker","wachtwoord_hash","SELECT"),
                                       ("authorization_grant","role_code","INSERT")):
                check(f"D100 {login}: oude {tabel}.{kolom} {recht} ingetrokken",
                      not val("SELECT has_column_privilege(%s,%s,%s,%s)",(login,"fabriek."+tabel,kolom,recht)))
            check(f"D100 {login}: geen TRIGGER-rechten",
                  val("""SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
                         WHERE n.nspname='fabriek' AND c.relkind IN ('r','p','v','m','f')
                           AND has_table_privilege(%s,c.oid,'TRIGGER')""",(login,))==0)
            check(f"D100 {login}: geen UPDATE-delegatie op waarde",
                  not val("SELECT has_column_privilege(%s,'fabriek.waarde','gemeten','UPDATE WITH GRANT OPTION')",(login,)))
    check("D100 toegestane meetinvoer blijft mogelijk",
          val("SELECT has_table_privilege('mes_app','fabriek.waarde','INSERT')"))
    check("D100 begrensde accountleesinterface behouden",
          val("SELECT has_column_privilege('mes_app','fabriek.gebruiker','gebruikersnaam','SELECT')"))
    print("\nD24/D100 effectieve sequencerechten")
    # Simuleer achtergebleven oude grants, inclusief PUBLIC en delegatie.
    con.execute("GRANT SELECT,USAGE,UPDATE ON ALL SEQUENCES IN SCHEMA fabriek TO PUBLIC")
    con.execute("GRANT SELECT,USAGE,UPDATE ON ALL SEQUENCES IN SCHEMA fabriek TO mes_app WITH GRANT OPTION")
    con.execute((ROOT / "db/rechten.sql").read_text())
    con.execute((ROOT / "db/rechten.sql").read_text())
    for login in ("mes_app","batchgui_app","mes_security_channel"):
        if val("SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=%s)",(login,)):
            for recht in ("SELECT","USAGE","UPDATE"):
                check(f"D100 {login}: geen effectief sequence-{recht}",
                      val("""SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
                             WHERE n.nspname='fabriek' AND c.relkind='S'
                               AND CASE WHEN c.relkind='S' THEN has_sequence_privilege(%s,c.oid,%s) ELSE false END""",(login,recht))==0)
    con.execute("SET ROLE mes_app")
    try:
        faalt("D100 auditsequence niet rechtstreeks te verhogen",
              "SELECT nextval('fabriek.config_log_id_seq')",bevat="permission denied")
        faalt("D100 auditsequence niet rechtstreeks te wijzigen",
              "SELECT setval('fabriek.config_log_id_seq',1)",bevat="permission denied")
        faalt("D100 auditsequence niet rechtstreeks leesbaar",
              "SELECT last_value FROM fabriek.config_log_id_seq",bevat="permission denied")
    finally:
        con.execute("RESET ROLE")
