"""Read-only record integrity profiles; no row identities or payloads leave the collector."""
from collections import Counter
from psycopg import sql

# Invariants derived from the active 0207 catalog and stored routines, not
# assumptions about older migration text. IDs are stable evidence identifiers.
CHECKS = {
    "CAT-CHAIN-01": ("measurement_correction_identity_and_limits", """
        SELECT count(*) AS examined, count(*) FILTER (WHERE
            c.stapregistratie_id IS DISTINCT FROM p.stapregistratie_id
            OR c.veld_id IS DISTINCT FROM p.veld_id
            OR ROW(c.grens_min,c.grens_max,c.tolerantie,c.tolerantie_soort,c.specificatie_id)
                IS DISTINCT FROM ROW(p.grens_min,p.grens_max,p.tolerantie,p.tolerantie_soort,p.specificatie_id)
            OR c.gecorrigeerd_door IS NULL OR btrim(coalesce(c.correctie_reden,''))='') AS violations
        FROM fabriek.waarde c JOIN fabriek.waarde p ON p.id=c.vervangt_waarde_id
    """),
    "CAT-CHAIN-02": ("material_correction_identity", """
        SELECT count(*) AS examined, count(*) FILTER (WHERE
            c.stapregistratie_id IS DISTINCT FROM p.stapregistratie_id
            OR c.grondstof_id IS DISTINCT FROM p.grondstof_id
            OR c.gecorrigeerd_door IS NULL OR btrim(coalesce(c.correctie_reden,''))='') AS violations
        FROM fabriek.grondstof_gebruik c JOIN fabriek.grondstof_gebruik p ON p.id=c.vervangt_id
    """),
    "CAT-CHAIN-03": ("measurement_correction_snapshot_preservation", """
        SELECT count(*) AS examined, count(*) FILTER (WHERE
            (m.waarde_id IS NULL) IS DISTINCT FROM (old.waarde_id IS NULL)
            OR (to_jsonb(m)-ARRAY['waarde_id','recorded_at'])
                IS DISTINCT FROM (to_jsonb(old)-ARRAY['waarde_id','recorded_at'])) AS violations
        FROM fabriek.waarde c
        JOIN fabriek.waarde p ON p.id=c.vervangt_waarde_id
        LEFT JOIN fabriek.control_recipe_measurement m ON m.waarde_id=c.id
        LEFT JOIN fabriek.control_recipe_measurement old ON old.waarde_id=p.id
    """),
    "CAT-CHAIN-04": ("measurement_correction_single_successor", """
        SELECT count(*) AS examined, count(*) FILTER (WHERE n>1) AS violations
        FROM (SELECT count(*) n FROM fabriek.waarde WHERE vervangt_waarde_id IS NOT NULL
              GROUP BY vervangt_waarde_id) g
    """),
    "CAT-CHAIN-05": ("material_correction_single_successor", """
        SELECT count(*) AS examined, count(*) FILTER (WHERE n>1) AS violations
        FROM (SELECT count(*) n FROM fabriek.grondstof_gebruik WHERE vervangt_id IS NOT NULL
              GROUP BY vervangt_id) g
    """),
    "CAT-CHAIN-06": ("measurement_current_projection", """
        WITH expected AS (
            SELECT id FROM fabriek.waarde p
            WHERE NOT EXISTS (SELECT 1 FROM fabriek.waarde c WHERE c.vervangt_waarde_id=p.id)
        ), diff AS (
            (SELECT id FROM expected EXCEPT ALL SELECT id FROM fabriek.waarde_actueel)
            UNION ALL
            (SELECT id FROM fabriek.waarde_actueel EXCEPT ALL SELECT id FROM expected)
        )
        SELECT (SELECT count(*) FROM expected) AS examined,
               (SELECT count(*) FROM diff) AS violations
    """),
    "CAT-CHAIN-07": ("material_current_projection", """
        WITH expected AS (
            SELECT id FROM fabriek.grondstof_gebruik p
            WHERE NOT EXISTS (SELECT 1 FROM fabriek.grondstof_gebruik c WHERE c.vervangt_id=p.id)
        ), diff AS (
            (SELECT id FROM expected EXCEPT ALL SELECT id FROM fabriek.grondstof_gebruik_actueel)
            UNION ALL
            (SELECT id FROM fabriek.grondstof_gebruik_actueel EXCEPT ALL SELECT id FROM expected)
        )
        SELECT (SELECT count(*) FROM expected) AS examined,
               (SELECT count(*) FROM diff) AS violations
    """),
    "CAT-RECIPE-01": ("control_revision_release_version_and_master", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            r.recipe_version_id IS DISTINCT FROM l.recipe_version_id
            OR v.master_recipe_id IS DISTINCT FROM l.master_recipe_id) AS violations
        FROM fabriek.control_recipe_revision r
        JOIN fabriek.recipe_release l ON l.id=r.recipe_release_id
        JOIN fabriek.master_recipe_version v ON v.id=r.recipe_version_id
    """),
    "CAT-RECIPE-02": ("control_recipe_step_master_version", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            p.recipe_version_id IS DISTINCT FROM r.recipe_version_id) AS violations
        FROM fabriek.control_recipe_step s
        JOIN fabriek.control_recipe_revision r ON r.id=s.revision_id
        JOIN fabriek.recipe_procedural_element p ON p.id=s.procedural_element_id
    """),
    "CAT-RECIPE-03": ("execution_step_snapshot_identity", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            x.revision_id IS DISTINCT FROM l.revision_id
            OR x.processtap_id IS DISTINCT FROM s.processtap_id
            OR s.batch_id IS DISTINCT FROM c.batch_id OR s.lot_id IS NOT NULL) AS violations
        FROM fabriek.control_recipe_execution_step e
        JOIN fabriek.control_recipe_execution_link l ON l.id=e.execution_link_id
        JOIN fabriek.stapregistratie s ON s.id=l.stapregistratie_id
        JOIN fabriek.control_recipe_revision r ON r.id=l.revision_id
        JOIN fabriek.control_recipe c ON c.id=r.control_recipe_id
        JOIN fabriek.control_recipe_step x ON x.id=e.control_recipe_step_id
    """),
    "CAT-RECIPE-04": ("measurement_snapshot_parameter_identity", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            m.revision_id IS DISTINCT FROM p.revision_id
            OR m.parameter_code IS DISTINCT FROM p.code
            OR m.unit IS DISTINCT FROM p.unit
            OR p.veld_id IS DISTINCT FROM w.veld_id) AS violations
        FROM fabriek.control_recipe_measurement m
        JOIN fabriek.control_recipe_parameter p ON p.id=m.parameter_id
        JOIN fabriek.waarde w ON w.id=m.waarde_id
    """),
    "CAT-RECIPE-05": ("measurement_snapshot_limits", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            ROW(m.target_value,m.operating_lower,m.operating_upper,m.process_lower,m.process_upper,
                m.specification_lower,m.specification_upper,m.statistical_lower,m.statistical_upper)
            IS DISTINCT FROM ROW(t.target_value,o.lower_value,o.upper_value,pr.lower_value,pr.upper_value,
                sp.lower_value,sp.upper_value,st.lower_value,st.upper_value)) AS violations
        FROM fabriek.control_recipe_measurement m
        LEFT JOIN fabriek.control_recipe_parameter_limit t ON t.parameter_id=m.parameter_id AND t.category='target'
        LEFT JOIN fabriek.control_recipe_parameter_limit o ON o.parameter_id=m.parameter_id AND o.category='operating_tolerance'
        LEFT JOIN fabriek.control_recipe_parameter_limit pr ON pr.parameter_id=m.parameter_id AND pr.category='process_limit'
        LEFT JOIN fabriek.control_recipe_parameter_limit sp ON sp.parameter_id=m.parameter_id AND sp.category='specification_limit'
        LEFT JOIN fabriek.control_recipe_parameter_limit st ON st.parameter_id=m.parameter_id AND st.category='statistical_control_limit'
    """),
    "CAT-ATTEMPT-01": ("explicit_occurrence_matches_recorded_snapshot", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            s.batch_id IS NULL OR s.lot_id IS NOT NULL
            OR e.control_recipe_step_id IS DISTINCT FROM s.control_recipe_step_id
            OR x.procedural_element_id IS DISTINCT FROM s.procedural_element_id
            OR x.processtap_id IS DISTINCT FROM s.processtap_id
            OR x.execution_level IS DISTINCT FROM 'batch'
            OR p.kind IS DISTINCT FROM 'phase'
            OR p.recipe_version_id IS DISTINCT FROM r.recipe_version_id
            OR c.batch_id IS DISTINCT FROM s.batch_id) AS violations
        FROM fabriek.stapregistratie s
        LEFT JOIN fabriek.control_recipe_execution_link l ON l.stapregistratie_id=s.id
        LEFT JOIN fabriek.control_recipe_execution_step e ON e.execution_link_id=l.id
        LEFT JOIN fabriek.control_recipe_step x ON x.id=s.control_recipe_step_id
        LEFT JOIN fabriek.control_recipe_revision r ON r.id=x.revision_id
        LEFT JOIN fabriek.control_recipe c ON c.id=r.control_recipe_id
        LEFT JOIN fabriek.recipe_procedural_element p ON p.id=s.procedural_element_id
        WHERE s.control_recipe_step_id IS NOT NULL OR s.procedural_element_id IS NOT NULL
    """),
    "CAT-ATTEMPT-02": ("resolved_attempt_uniqueness_across_paths", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE n>1) AS violations
        FROM (SELECT count(*) AS n FROM fabriek.control_recipe_registration_attempt
              WHERE procedural_element_id IS NOT NULL
              GROUP BY batch_id,procedural_element_id,poging) a
    """),
    "CAT-ATTEMPT-03": ("attempt_view_preserves_batch_registration_identity", """
        WITH expected AS (SELECT id AS registration_id,batch_id,processtap_id,poging,status
                         FROM fabriek.stapregistratie WHERE batch_id IS NOT NULL),
        actual AS (SELECT registration_id,batch_id,processtap_id,poging,status
                   FROM fabriek.control_recipe_registration_attempt),
        diff AS ((SELECT * FROM expected EXCEPT ALL SELECT * FROM actual)
                 UNION ALL (SELECT * FROM actual EXCEPT ALL SELECT * FROM expected))
        SELECT (SELECT count(*) FROM expected) AS examined,
               (SELECT count(*) FROM diff) AS violations
    """),
    "CAT-ATTEMPT-04": ("request_revision_step_and_batch_identity", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            x.revision_id IS DISTINCT FROM q.requested_revision_id
            OR x.processtap_id IS DISTINCT FROM a.processtap_id
            OR c.batch_id IS DISTINCT FROM a.batch_id OR a.lot_id IS NOT NULL) AS violations
        FROM fabriek.execution_occurrence_request q
        JOIN fabriek.stapregistratie a ON a.id=q.registration_id
        JOIN fabriek.control_recipe_step x ON x.id=q.requested_step_id
        JOIN fabriek.control_recipe_revision r ON r.id=q.requested_revision_id
        JOIN fabriek.control_recipe c ON c.id=r.control_recipe_id
    """),
    "CAT-AUDIT-01": ("personal_or_explicitly_unverified_audit_origin", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE NOT (
            (actor_origin='personal' AND actor_user_id IS NOT NULL) OR
            (actor_origin IN ('historical','unverified') AND actor_user_id IS NULL))) AS violations
        FROM fabriek.config_log
    """),
    "CAT-AUTH-01": ("authorization_decision_separation", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            d.decided_by=q.requested_by OR d.decided_by=q.user_id) AS violations
        FROM fabriek.authorization_decision d
        JOIN fabriek.authorization_request q ON q.id=d.request_id
    """),
    "CAT-AUTH-02": ("personnel_link_separation", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            requested_by=approved_by OR requested_by=user_id OR approved_by=user_id) AS violations
        FROM fabriek.authorization_personnel_link
    """),
    "CAT-OFFLINE-01": ("input_case_resolution_shape", """
        SELECT count(*) AS examined,count(*) FILTER (WHERE
            (status='open') IS DISTINCT FROM
                (resolved_by IS NULL AND resolved_at IS NULL AND resolution_note IS NULL)) AS violations
        FROM fabriek.execution_input_case
    """),
}
# Coverage observations, not invariants. Unknown history is never backfilled.
OBSERVATIONS = {
    "attempt_paths": """SELECT count(*) FILTER (WHERE s.batch_id IS NOT NULL) AS batch_registrations,
        count(*) FILTER (WHERE s.lot_id IS NOT NULL) AS lot_registrations,
        count(*) FILTER (WHERE s.control_recipe_step_id IS NOT NULL) AS explicit,
        count(*) FILTER (WHERE s.batch_id IS NOT NULL AND s.control_recipe_step_id IS NULL
            AND a.procedural_element_id IS NOT NULL) AS compatible_resolved,
        count(*) FILTER (WHERE s.batch_id IS NOT NULL AND a.procedural_element_id IS NULL) AS unresolved
        FROM fabriek.stapregistratie s
        LEFT JOIN fabriek.control_recipe_registration_attempt a ON a.registration_id=s.id""",
    "attempt_sequence": """SELECT count(*) AS resolved_groups,
        count(*) FILTER (WHERE n<>distinct_n OR n<>last_attempt OR first_attempt<>1) AS non_contiguous_groups
        FROM (SELECT count(*) n,count(DISTINCT poging) distinct_n,min(poging) first_attempt,max(poging) last_attempt
              FROM fabriek.control_recipe_registration_attempt WHERE procedural_element_id IS NOT NULL
              GROUP BY batch_id,procedural_element_id) a""",
    "measurement_time_order": """SELECT count(*) AS correction_edges,
        count(*) FILTER (WHERE c.ingevoerd_op<p.ingevoerd_op) AS earlier_registered_time,
        count(*) FILTER (WHERE c.ontvangen_op<p.ontvangen_op) AS earlier_received_time,
        count(*) FILTER (WHERE c.ontvangen_op IS NULL OR p.ontvangen_op IS NULL) AS missing_received_time
        FROM fabriek.waarde c JOIN fabriek.waarde p ON p.id=c.vervangt_waarde_id""",
    "material_time_order": """SELECT count(*) AS correction_edges,
        count(*) FILTER (WHERE c.ingevoerd_op<p.ingevoerd_op) AS earlier_registered_time,
        count(*) FILTER (WHERE c.ontvangen_op<p.ontvangen_op) AS earlier_received_time,
        count(*) FILTER (WHERE c.ontvangen_op IS NULL OR p.ontvangen_op IS NULL) AS missing_received_time
        FROM fabriek.grondstof_gebruik c JOIN fabriek.grondstof_gebruik p ON p.id=c.vervangt_id""",
    "audit_origins": """SELECT actor_origin AS origin,count(*) AS records
        FROM fabriek.config_log GROUP BY actor_origin ORDER BY actor_origin""",
    "input_case_states": """SELECT status,count(*) AS records
        FROM fabriek.execution_input_case GROUP BY status ORDER BY status""",
}


def check_result(examined, violations):
    if examined < 0 or violations < 0:
        raise ValueError("Invalid aggregate")
    # A diff can have more rows than the expected side, including when empty.
    return "violation" if violations else "checked" if examined else "not_exercised"


def graph_profile(edges):
    """Count all linked nodes reaching cycles; avoid recursion and quadratic walks."""
    parents = {}
    for child, parent in edges:
        if child in parents:
            raise ValueError("Ambiguous self-reference node")
        parents[child] = parent
    resolved = {}
    cycles = 0
    for start in parents:
        path = []
        positions = {}
        node = start
        while node is not None and node not in resolved and node not in positions:
            if node not in parents:
                raise ValueError("Unresolved parent in graph")
            positions[node] = len(path)
            path.append(node)
            node = parents[node]
        if node is None:
            depth = 0
        elif node in resolved:
            depth = resolved[node]
        else:
            cycles += 1
            depth = None
        for current in reversed(path):
            if depth is not None and parents[current] is not None:
                depth += 1
            resolved[current] = depth
    linked = sum(parent is not None for parent in parents.values())
    affected = sum(depth is None for depth in resolved.values())
    return {"nodes": len(parents), "examined": linked, "violations": affected,
            "cycles": cycles, "max_depth": max((d for d in resolved.values() if d is not None), default=0),
            "status": check_result(linked, affected)}


def self_reference_profiles(connection, fks):
    result = []
    for fk in fks:
        if (fk["child_schema"], fk["child"]) != (fk["parent_schema"], fk["parent"]):
            continue
        if "id" not in fk["parent_columns"] or fk["parent_columns"].count("id") != 1:
            raise ValueError("Unsupported self-reference identity: " + fk["name"])
        if any(operator != "=" for operator in fk["equality_operators"]):
            raise ValueError("Unsupported self-reference equality: " + fk["name"])
        table = sql.Identifier(fk["child_schema"], fk["child"])
        join = sql.SQL(" AND ").join(sql.SQL("{} = {}").format(sql.Identifier("c", child),
                    sql.Identifier("p", parent)) for child, parent in
                    zip(fk["child_columns"], fk["parent_columns"], strict=True))
        query = sql.SQL("SELECT c.id AS node,p.id AS parent FROM {} c LEFT JOIN {} p ON {}").format(table,table,join)
        # Exact composite FK join. Orphans are separately reported by FK checks;
        # never manufacture a replacement parent or export a UUID.
        rows = connection.execute(query).fetchall()
        profile = graph_profile((row["node"],row["parent"]) for row in rows)
        result.append({"relation":fk["child"],"constraint":fk["name"],**profile})
    return result


def collect_record_integrity(connection, fks):
    checks = []
    for check_id, (name, query) in CHECKS.items():
        row = dict(connection.execute(query).fetchone())
        checks.append({"id":check_id,"name":name,**row,
                       "status":check_result(row["examined"],row["violations"])})
    observations = {name:connection.execute(query).fetchall() for name,query in OBSERVATIONS.items()}
    return {"checks":checks,"self_references":self_reference_profiles(connection,fks),
            "observations":observations}


def empty_table_candidates(row_counts, source):
    """Lexical triage only; never credit an actual test from a token hit."""
    result = []
    for table, count in sorted(row_counts.items()):
        if count:
            continue
        hits = source["identifier_hits"].get(table,[])
        test_hits = [hit for hit in hits if hit["path"].startswith(("tests/","api/test/","invoer/e2e/","portaal/e2e/"))]
        generator_hits = [hit for hit in hits if hit["path"].startswith("tools/testdata/")]
        result.append({"table":table,"test_candidates":test_hits,"generator_candidates":generator_hits,
                       "classification":"unverified_candidates" if test_hits else "no_direct_test_token",
                       "proof":"not_established"})
    return result


def record_summary(report):
    checks = report["checks"] + report["self_references"]
    return dict(Counter(item["status"] for item in checks))
