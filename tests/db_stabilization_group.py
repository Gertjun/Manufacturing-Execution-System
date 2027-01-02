"""WP3/WP5 regression tail: requires the full preceding production history."""


def run_db_stabilization(con, one, val, faalt, check):
    print("\nWP3 (0187): persoonlijke atomaire receptduplicatie")
    con.execute("BEGIN")
    try:
        pa = val("SELECT id FROM product WHERE code='PRD-A'")
        pb = val("SELECT id FROM product WHERE code='PRD-B'")
        actor = val("INSERT INTO gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('dup.scoped','analist',wachtwoord_hash('test-dup')) RETURNING id")
        con.execute("INSERT INTO authorization_grant(user_id,role_code,product_id) VALUES (%s,'process_engineer',%s)",(actor,pa))
        rid = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'DUP-SOURCE',%s) RETURNING id",(pa,actor))
        src = val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Bron',%s) RETURNING id",(rid,actor))
        other = val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'DUP-OTHER',%s) RETURNING id",(pb,actor))
        other_v = val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'Andere scope',%s) RETURNING id",(other,actor))
        def dup_elem(parent,pk,kind,code,pos):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id",(src,parent,pk,kind,code,code,pos))
        root=dup_elem(None,None,'procedure','ROOT',1)
        unit=dup_elem(root,'procedure','unit_procedure','UNIT',1)
        op=dup_elem(unit,'unit_procedure','operation','OP',1)
        ph1=dup_elem(op,'operation','phase','P1',1)
        ph2=dup_elem(op,'operation','phase','P2',2)
        con.execute("INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id) VALUES (%s,%s,%s)",(src,ph1,ph2))
        con.execute("INSERT INTO recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES (%s,6,true)",(src,))
        # WP5.2b/0195: copy an explicit level and preserve unknown historical level.
        dup_step,dup_level=one("SELECT s.id,s.niveau FROM route(%s) r JOIN processtap s ON s.id=r.processtap_id ORDER BY r.plek LIMIT 1",(pa,))
        for phase,level in ((ph1,dup_level),(ph2,None)):
            con.execute("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES (%s,%s,%s,'-','-',%s)",(src,phase,dup_step,level))
        # W46-02-I (0255): lotvorming, lotgrenzen en lotmaterialen gaan mee met de kopie.
        kg=val("SELECT id FROM measurement_unit WHERE code='F119-KG'")
        con.execute("SET LOCAL session_replication_role = replica")
        mcls=val("INSERT INTO material_class(code,name) VALUES ('DUP-MC','Fictieve klasse') RETURNING id")
        mdef=val("INSERT INTO material_definition(code) VALUES ('DUP-GRONDSTOF') RETURNING id")
        mver=val("INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,created_by,measurement_unit_id) VALUES (%s,1,'Fictieve grondstof',%s,'kg',%s,%s) RETURNING id",(mdef,mcls,actor,kg))
        con.execute("SET LOCAL session_replication_role = origin")
        p1_binding=val("SELECT id FROM recipe_step_binding WHERE recipe_version_id=%s AND procedural_element_id=%s",(src,ph1))
        con.execute("INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (%s,%s)",(src,p1_binding))
        def dup_param(code):
            return val("""INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,
                measurement_unit_id,frequency,required,responsible_activity,critical)
                VALUES (%s,%s,%s,%s,'decimal','kg',%s,'per lot',false,'productie',false) RETURNING id""",(src,ph2,code,code,kg))
        mass=dup_param('LOTMASSA'); dose=dup_param('DOSIS')
        con.execute("INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value) VALUES (%s,%s,'decimal','target',10)",(src,dose))
        con.execute("""INSERT INTO recipe_lot_parameter_scale(recipe_version_id,parameter_id,category,basis,mass_parameter_id,mass_unit_id,reference_mass,aggregation)
            VALUES (%s,%s,'target','measured_mass',%s,%s,1000,'single_lot_attempt')""",(src,dose,mass,kg))
        form=val("INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES (%s,1000,'kg',%s) RETURNING id",(src,kg))
        req=val("""INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id)
            VALUES (%s,%s,%s,%s,'LM1','input',5,'kg','fixed',%s) RETURNING id""",(src,form,ph2,mver,kg))
        con.execute("""INSERT INTO recipe_lot_material_scale(recipe_version_id,material_requirement_id,basis,mass_parameter_id,mass_unit_id,reference_mass,aggregation)
            VALUES (%s,%s,'measured_mass',%s,%s,1000,'sum_participating_batches')""",(src,req,mass,kg))
        # 0256 (D153): leesbare namen voor onderdelen, personen en revisies.
        lot_scale=val("SELECT id FROM recipe_lot_material_scale WHERE recipe_version_id=%s",(src,))
        dose_limit=val("SELECT id FROM recipe_parameter_limit WHERE parameter_id=%s",(dose,))
        labels=[val("SELECT recipe_record_label(%s,%s)",(src,x)) for x in (ph1,req,dose_limit,lot_scale,p1_binding,src)]
        check("D153 leesbaar onderdeel per record",labels==["Receptfase P1 — P1","Materiaal LM1","Doelwaarde van parameter DOSIS",
              "Lotmateriaal LM1","Koppeling P1 → "+val("SELECT code FROM processtap WHERE id=%s",(dup_step,)),None],labels)
        check("D153 record van een andere revisie krijgt geen naam",val("SELECT recipe_record_label(%s,%s)",(other_v,ph1)) is None)
        check("D153 namen van personen en revisies",val("SELECT recipe_display_labels(ARRAY[%s::uuid],ARRAY[%s::uuid,NULL])",(actor,src))
              =={str(actor):"dup.scoped",str(src):"DUP-SOURCE revisie 1"})
        check("D153 labelfuncties niet direct voor de app",not val("SELECT has_function_privilege('mes_app','fabriek.recipe_record_label(uuid,uuid)','EXECUTE')")
              and not val("SELECT has_function_privilege('mes_app','fabriek.recipe_display_labels(uuid[],uuid[])','EXECUTE')"))
        before=val("SELECT recipe_review_snapshot(%s)",(src,))
        call="SELECT recipe_duplicate(%s,%s,%s,%s,%s,%s)"
        def dup_fail(label,args,msg,state):
            con.execute("SAVEPOINT dup_guard")
            faalt(label,call,args,msg,state)
            con.execute("ROLLBACK TO SAVEPOINT dup_guard")
            con.execute("RELEASE SAVEPOINT dup_guard")
        con.execute("SET LOCAL ROLE mes_app")
        proof=val("SELECT session_proof FROM execution_session_login('dup.scoped','test-dup',NULL)")
        con.execute("SELECT set_config('fabriek.execution_proof',%s,true)",(proof,))
        dup_fail("WP3 stale bron", (src,99,'DUP-STALE',None,'Kopie',''),"ondertussen gewijzigd","40001")
        dup_fail("WP3 verkeerde productscope",(other_v,0,'DUP-DENIED',None,'Kopie',''),"MES-receptbevoegdheid","42501")
        dup_fail("WP3 dubbele code",(src,0,'DUP-SOURCE',None,'Kopie',''),"duplicate","23505")
        dup_fail("WP3 stale laatste revisie",(src,0,None,2,'Kopie',''),"revisie is gewijzigd","40001")
        a=val(call,(src,0,'DUP-NEW',None,'Kopie',''))
        b=val(call,(src,0,None,1,'Revisie',''))
        origin=val("SELECT recipe_duplication_source(%s)",(a["id"],))
        check("WP3 persoonlijke herkomst",origin["source_version_id"]==str(src) and origin["source_change_no"]==0 and origin["copied_by"]==str(actor))
        listed={v["id"]:v for r in val("SELECT recipe_list(%s)",(pa,)) for v in r["versions"]}
        check("W46-02-I receptlijst toont herkomst van de kopie",
              listed[a["id"]].get("copied_from")=={"code":"DUP-SOURCE","revision":1,"change_no":0}
              and listed[b["id"]].get("copied_from")=={"code":"DUP-SOURCE","revision":1,"change_no":0}
              and "copied_from" not in listed[str(src)])
        con.execute("RESET ROLE")
        for target in (a["id"],b["id"]):
            check("WP3 uitsluitend nieuw concept",one("SELECT lifecycle_status,change_no FROM master_recipe_version WHERE id=%s",(target,))==('draft',1))
            check("WP3 nieuwe boomidentiteiten",val("SELECT count(*) FROM recipe_procedural_element WHERE recipe_version_id=%s AND id NOT IN (SELECT id FROM recipe_procedural_element WHERE recipe_version_id=%s)",(target,src))==5)
            check("WP3 interne edge correct",val("""SELECT count(*) FROM recipe_dependency d
                JOIN recipe_procedural_element a ON a.id=d.predecessor_id
                JOIN recipe_procedural_element b ON b.id=d.successor_id
                WHERE d.recipe_version_id=%s AND a.recipe_version_id=d.recipe_version_id
                AND b.recipe_version_id=d.recipe_version_id AND a.code='P1' AND b.code='P2'""",(target,))==1)
            check("WP3 lotnorm behouden",val("SELECT nominal_batch_count FROM recipe_lot_rule WHERE recipe_version_id=%s",(target,))==6)
            copied_bindings=con.execute("""SELECT e.code,b.processtap_id,b.execution_level,b.procedural_element_id FROM recipe_step_binding b
                JOIN recipe_procedural_element e ON e.id=b.procedural_element_id AND e.recipe_version_id=b.recipe_version_id
                WHERE b.recipe_version_id=%s ORDER BY e.code""",(target,)).fetchall()
            check("WP5.2b duplicatie behoudt expliciet en onbekend uitvoeringsniveau",len(copied_bindings)==2 and [x[:3] for x in copied_bindings]==[("P1",dup_step,dup_level),("P2",dup_step,None)] and all(x[3] not in (ph1,ph2) for x in copied_bindings))
            check("WP5.2b duplicatie omzeilt herhalingsblokkade niet",val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='binding_step_repeated_unsupported'",(target,))==2)
            check("W46-02-I lotvorming wijst naar gekopieerde stapkoppeling",val("""SELECT count(*) FROM recipe_lot_formation f
                JOIN recipe_step_binding b ON b.id=f.step_binding_id AND b.recipe_version_id=f.recipe_version_id
                JOIN recipe_procedural_element e ON e.id=b.procedural_element_id AND e.recipe_version_id=f.recipe_version_id
                WHERE f.recipe_version_id=%s AND e.code='P1' AND b.id<>%s""",(target,p1_binding))==1)
            check("W46-02-I lotgrens met eigen massaparameter",val("""SELECT count(*) FROM recipe_lot_parameter_scale s
                JOIN recipe_parameter p ON p.id=s.parameter_id AND p.recipe_version_id=s.recipe_version_id
                JOIN recipe_parameter m ON m.id=s.mass_parameter_id AND m.recipe_version_id=s.recipe_version_id
                WHERE s.recipe_version_id=%s AND p.code='DOSIS' AND m.code='LOTMASSA' AND s.basis='measured_mass'
                AND s.reference_mass=1000 AND s.aggregation='single_lot_attempt' AND m.id<>%s""",(target,mass))==1)
            check("W46-02-I lotmateriaal met eigen materiaalregel",val("""SELECT count(*) FROM recipe_lot_material_scale s
                JOIN recipe_material_requirement r ON r.id=s.material_requirement_id AND r.recipe_version_id=s.recipe_version_id
                JOIN recipe_parameter m ON m.id=s.mass_parameter_id AND m.recipe_version_id=s.recipe_version_id
                WHERE s.recipe_version_id=%s AND r.code='LM1' AND m.code='LOTMASSA'
                AND s.aggregation='sum_participating_batches' AND r.id<>%s""",(target,req))==1)
            check("WP3 geen MOC-dossier",val("SELECT count(*) FROM recipe_change_request WHERE recipe_version_id=%s",(target,))==0)
            check("WP3 persoonlijk auditspoor",val("SELECT count(*) FROM config_log WHERE tabel='master_recipe_version' AND record_id=%s AND actor_origin='personal' AND actor_user_id=%s",(target,actor))>=1)
        check("WP3 nieuwe identiteit en revisie",a["recipe_id"]!=str(rid) and b["recipe_id"]==str(rid) and val("SELECT revision FROM master_recipe_version WHERE id=%s",(b["id"],))==2)
        check("WP3 bron onveranderd",val("SELECT recipe_review_snapshot(%s)",(src,))==before)
        check("WP3 geweigerde kopieën niet aangemaakt",val("SELECT count(*) FROM master_recipe WHERE code IN ('DUP-STALE','DUP-DENIED')")==0)
        # D152: elke tabel met receptinhoud (recipe_version_id) staat in de kopieerlijst, of is bewust geen inhoud.
        not_content={'recipe_change_impact','recipe_change_request','recipe_duplication_origin','recipe_release','recipe_review_round'}
        dup_def=val("SELECT pg_get_functiondef('fabriek.recipe_duplicate(uuid,integer,text,integer,text,text)'::regprocedure)")
        content_tables={r[0] for r in con.execute("""SELECT c.table_name FROM information_schema.columns c
            JOIN information_schema.tables t ON t.table_schema=c.table_schema AND t.table_name=c.table_name AND t.table_type='BASE TABLE'
            WHERE c.table_schema='fabriek' AND c.column_name='recipe_version_id' AND c.table_name LIKE 'recipe\\_%'""")}-not_content
        missing=sorted(t for t in content_tables if "'"+t+"'" not in dup_def)
        check("D152 elke receptinhoudstabel wordt meegekopieerd",not missing,missing)
        check("WP3 geen directe app-schrijfbevoegdheid",not val("SELECT has_table_privilege('mes_app','fabriek.recipe_duplication_origin','INSERT')"))
        check("WP3 herkomst onveranderlijk",not val("SELECT has_table_privilege('mes_app','fabriek.recipe_duplication_origin','UPDATE')"))
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\nWP5.2a (0188): tijdelijke vrijgavepoort voor herhaalde staptoepassingen")
    con.execute("BEGIN")
    try:
        pa=val("SELECT id FROM product WHERE code='PRD-A'")
        actor=val("SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer'")
        stap=val("SELECT processtap_id FROM route(%s) ORDER BY plek LIMIT 1",(pa,))
        rid=val("INSERT INTO master_recipe(product_id,code,created_by) VALUES (%s,'WP5-REPEAT',%s) RETURNING id",(pa,actor))
        ver=val("INSERT INTO master_recipe_version(master_recipe_id,revision,name,created_by) VALUES (%s,1,'WP5',%s) RETURNING id",(rid,actor))
        def wp5_elem(parent,pk,kind,code,pos):
            return val("INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id",(ver,parent,pk,kind,code,code,pos))
        root=wp5_elem(None,None,'procedure','ROOT',1)
        unit=wp5_elem(root,'procedure','unit_procedure','UNIT',1)
        op=wp5_elem(unit,'unit_procedure','operation','OP',1)
        ph1=wp5_elem(op,'operation','phase','P1',1)
        ph2=wp5_elem(op,'operation','phase','P2',2)
        def bind(phase):
            return val("INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam) VALUES (%s,%s,%s,'placeholder','placeholder') RETURNING id",(ver,phase,stap))
        b1=bind(ph1)
        check("WP5.2b historische binding blijft onbekend",val("SELECT execution_level FROM recipe_step_binding WHERE id=%s",(b1,)) is None)
        before195=val("SELECT recipe_review_snapshot(%s)",(ver,))
        check("WP5.2b onbekend niveau wijzigt oude snapshotvorm niet","execution_level" not in before195["recipe_step_binding"][0])
        niveau195=val("SELECT niveau FROM processtap WHERE id=%s",(stap,))
        con.execute("UPDATE recipe_step_binding SET execution_level=%s WHERE id=%s",(niveau195,b1))
        check("WP5.2b expliciet niveau in MOC snapshot",val("SELECT recipe_review_snapshot(%s)",(ver,))["recipe_step_binding"][0]["execution_level"]==niveau195)
        ander195="lot" if niveau195=="batch" else "batch"
        con.execute("UPDATE recipe_step_binding SET execution_level=%s WHERE id=%s",(ander195,b1))
        check("WP5.2b afwijkend niveau is een keuze van de engineer (D200)",val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='binding_step_changed' AND record_id=%s",(ver,b1))==0)
        con.execute("UPDATE recipe_step_binding SET execution_level=%s WHERE id=%s",(niveau195,b1))

        check("WP5.2a enkelvoudige toepassing niet geblokkeerd",val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='binding_step_repeated_unsupported'",(ver,))==0)
        b2=bind(ph2)
        check("WP5.2a beide herhaalde toepassingen concreet geblokkeerd",set(r[0] for r in con.execute("SELECT record_id FROM recipe_release_blockers(%s) WHERE code='binding_step_repeated_unsupported'",(ver,)))=={b1,b2})
        check("WP5.2a werkvrijgave gebruikt dezelfde blokkade", "binding_step_repeated_unsupported" in val("SELECT pg_get_functiondef('fabriek.control_recipe_blockers(uuid)'::regprocedure)"))
        field,unit_name=one("SELECT id,eenheid FROM veld WHERE processtap_id=%s AND actief ORDER BY code LIMIT 1",(stap,))
        def occurrence_parameter(phase,code):
            return val("INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES (%s,%s,%s,%s,'decimal',%s,'per batch',false,'productie',false) RETURNING id",(ver,phase,code,code,unit_name))
        def occurrence_binding(parameter):
            return val("INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort) VALUES (%s,%s,%s,%s,'-','-','-') RETURNING id",(ver,parameter,field,stap))
        p1=occurrence_parameter(ph1,'FIELD1')
        p2=occurrence_parameter(ph2,'FIELD2')
        p3=occurrence_parameter(ph1,'FIELD3')
        pb1=occurrence_binding(p1)
        pb2=occurrence_binding(p2)
        check("WP5.2b veld herbruikbaar in twee fasen",pb1!=pb2)
        con.execute("SAVEPOINT occurrence_duplicate")
        faalt("WP5.2b dubbele veldbinding zelfde fase","INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort) VALUES (%s,%s,%s,%s,'-','-','-')",(ver,p3,field,stap),"al gekoppeld binnen deze receptfase","23505")
        con.execute("ROLLBACK TO SAVEPOINT occurrence_duplicate")
        con.execute("RELEASE SAVEPOINT occurrence_duplicate")
        con.execute("SAVEPOINT occurrence_move")
        faalt("WP5.2b gebonden parameter niet verplaatsen","UPDATE recipe_parameter SET procedural_element_id=%s WHERE id=%s",(ph2,p1),"Verwijder eerst de veldkoppeling","23514")
        con.execute("ROLLBACK TO SAVEPOINT occurrence_move")
        con.execute("RELEASE SAVEPOINT occurrence_move")
        con.execute("DELETE FROM recipe_parameter_binding WHERE id IN (%s,%s)",(pb1,pb2))
        con.execute("DELETE FROM recipe_step_binding WHERE id=%s",(b2,))
        check("WP5.2a herstel verwijdert blokkade",val("SELECT count(*) FROM recipe_release_blockers(%s) WHERE code='binding_step_repeated_unsupported'",(ver,))==0)
    finally:
        con.execute("ROLLBACK")
        con.execute("RESET ROLE")

    print("\nWP5.2b (0189): afgeleide toepassingsidentiteit")
    check("WP5.2b geen directe runtimelezing identiteit",not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_step_occurrence','SELECT')"))
    check("WP5.2b geen directe runtimelezing historische koppeling",not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_execution_occurrence','SELECT')"))
    check("WP5.2b alle bestaande uitvoeringslinks vertegenwoordigd",val("SELECT count(*) FROM control_recipe_execution_occurrence")==val("SELECT count(*) FROM control_recipe_execution_link"))
    check("WP5.2b geen identiteit bij onzekere koppeling",val("SELECT count(*) FROM control_recipe_execution_occurrence WHERE resolution<>'resolved' AND (occurrence_id IS NOT NULL OR control_recipe_step_id IS NOT NULL)")==0)
    check("WP5.2b resolved altijd exact één kandidaat",val("SELECT count(*) FROM control_recipe_execution_occurrence WHERE resolution='resolved' AND (candidate_count<>1 OR occurrence_id IS NULL OR control_recipe_step_id IS NULL)")==0)

    print("\nWP5.2b (0190): onveranderlijke uitvoeringssnapshot")
    check("WP5.2b snapshot geen directe runtime INSERT",not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_execution_step','INSERT')"))
    check("WP5.2b snapshot geen directe runtime UPDATE",not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_execution_step','UPDATE')"))
    check("WP5.2b snapshot geen directe runtime DELETE",not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_execution_step','DELETE')"))
    check("WP5.2b snapshot capture trigger actief",val("SELECT count(*) FROM pg_trigger WHERE tgrelid='fabriek.control_recipe_execution_link'::regclass AND tgname='control_recipe_execution_step_capture' AND tgenabled='O'")==1)
    check("WP5.2b snapshot hoort bij exacte revisie",val("SELECT count(*) FROM control_recipe_execution_step x JOIN control_recipe_execution_link l ON l.id=x.execution_link_id JOIN control_recipe_step s ON s.id=x.control_recipe_step_id WHERE s.revision_id<>l.revision_id")==0)

    print("\nWP5.2b (0191): parameters per staptoepassing")
    check("WP5.2b parameterselectie niet rechtstreeks uitvoerbaar door app",not val("SELECT has_function_privilege('mes_app','fabriek.control_recipe_registration_parameters(uuid)','EXECUTE')"))
    check("WP5.2b parameterselectie gebruikt vastgelegde toepassing", "p.element_code=s.element_code" in val("SELECT pg_get_functiondef('fabriek.control_recipe_registration_parameters(uuid)'::regprocedure)"))
    check("WP5.2b invoer en leesprojectie gebruiken dezelfde selectie", all("control_recipe_registration_parameters" in val("SELECT pg_get_functiondef(%s::regprocedure)",(name,)) for name in ('fabriek.control_recipe_field(uuid,uuid)','fabriek.control_recipe_registration(uuid)')))
    check("WP5.2b geen parameter uit andere fase bij snapshots",val("""SELECT count(*) FROM control_recipe_execution_step e
        JOIN control_recipe_execution_link l ON l.id=e.execution_link_id
        JOIN control_recipe_step s ON s.id=e.control_recipe_step_id
        CROSS JOIN LATERAL control_recipe_registration_parameters(l.stapregistratie_id) p
        WHERE p.element_code IS DISTINCT FROM s.element_code OR p.revision_id<>s.revision_id""")==0)

    print("\nWP5.2b (0193): toepassingsgebonden start- en uitvoeringsscope")
    for signature in ("control_recipe_occurrence_scope(uuid)","control_recipe_equipment_for_scope(uuid,text[])","control_recipe_registration_equipment(uuid)"):
        check("WP5.2b interne scope niet rechtstreeks uitvoerbaar "+signature,not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("WP5.2b registratieprojectie gebruikt exacte middelencontext","control_recipe_registration_equipment" in val("SELECT pg_get_functiondef('fabriek.control_recipe_registration(uuid)'::regprocedure)"))
    check("WP5.2b start en voltooiing gebruiken vastgelegde scope","control_recipe_occurrence_scope(occurrence)" in val("SELECT pg_get_functiondef('fabriek.control_recipe_execution_guard()'::regprocedure)"))

    print("\nWP5.2b (0194): afzonderlijke routeposities en poginghistorie")
    for signature in ("control_recipe_occurrence_route(uuid)","control_recipe_occurrence_attempts(uuid)"):
        check("WP5.2b route/poging niet rechtstreeks uitvoerbaar "+signature,not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+signature,)))
    check("WP5.2b oude unieke pogingindex blijft actief",val("SELECT indisunique AND indisvalid FROM pg_index WHERE indexrelid='fabriek.stapreg_uniek_batch'::regclass"))

    print("\nWP5.2b (0203): integriteit en toegangsgrenzen van batchpogingen")
    for name in ("control_recipe_repeats_step(uuid)","control_recipe_occurrence_done(uuid,uuid)",
                 "start_stap_registreer(uuid,uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid)"):
        check("WP5.2b 0203 geen directe runtimegrant "+name,
              not val("SELECT has_function_privilege('mes_app',%s,'EXECUTE')",("fabriek."+name,)))
    check("WP5.2b 0203 interne poginghistorie niet rechtstreeks leesbaar",
          not val("SELECT has_table_privilege('mes_app','fabriek.control_recipe_registration_attempt','SELECT')"))
    expected_indexes={
        "stapreg_uniek_batch":"(processtap_id, batch_id, poging) WHERE ((batch_id IS NOT NULL) AND (procedural_element_id IS NULL))",
        "stapreg_uniek_batchtoepassing":"(batch_id, procedural_element_id, poging) WHERE (procedural_element_id IS NOT NULL)",
        # D151 (0254): een lotregistratie met toepassing telt haar poging per toepassing.
        "stapreg_uniek_lot":"(processtap_id, lot_id, poging) WHERE ((lot_id IS NOT NULL) AND (procedural_element_id IS NULL))",
        "stapregistratie_lot_application_attempt_key":"(lot_id, procedural_element_id, poging) WHERE ((lot_id IS NOT NULL) AND (procedural_element_id IS NOT NULL))",
    }
    for name,contract in expected_indexes.items():
        unique,valid,definition=one("""SELECT indisunique,indisvalid,pg_get_indexdef(indexrelid)
                                      FROM pg_index WHERE indexrelid=%s::regclass""",("fabriek."+name,))
        check("WP5.2b 0203 indexcontract "+name,unique and valid and definition.endswith(contract))

    print("\nWP5.2b (0196): interne startselectie")
    check("WP5.2b startselectie geen runtimegrant",not val("SELECT has_function_privilege('mes_app','fabriek.control_recipe_occurrence_start_selection(uuid,uuid,uuid)','EXECUTE')"))
    con.execute("BEGIN")
    try:
        con.execute("SAVEPOINT wp5196")
        faalt("WP5.2b startselectie onbekende batch","SELECT control_recipe_occurrence_start_selection(gen_random_uuid(),gen_random_uuid(),gen_random_uuid())",(),"Geen Control Recipe","23514")
        con.execute("ROLLBACK TO SAVEPOINT wp5196")
        con.execute("RELEASE SAVEPOINT wp5196")
    finally:
        con.execute("ROLLBACK")
