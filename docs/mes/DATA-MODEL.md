# Conceptueel datamodel

D89 M01–M12. Eén modulaire PostgreSQL-database, UUID, stabiele codes, FK, timestamptz, numeric en expliciete eenheid; relationele kern, JSONB voor berichten/auditdetails. Kritische regels in database en API, transacties, idempotentie, historie behouden. Onderstaande namen zijn ontwerp, geen definitieve DDL.

Legenda: blauw = definities; oranje = uitvoering, historie en besluiten. Grijze relaties zijn conceptuele relaties, geen procesvolgorde. Dit is geen fysieke ERD.

![Conceptueel datamodel met recept, planning en uitvoering, middelen en materiaal](../diagrams/rendered/conceptual-erd.svg)

[Open de SVG op volledig formaat](../diagrams/rendered/conceptual-erd.svg).

<details>
<summary>Mermaid-bron</summary>

```mermaid
%%{init: {"theme":"base","themeVariables":{"lineColor":"#6B7785","primaryTextColor":"#1B2430","fontFamily":"Arial, sans-serif"}}}%%
erDiagram
 PRODUCT ||--o{ MASTER_RECIPE : defines
 MASTER_RECIPE ||--o{ MASTER_RECIPE_VERSION : versions
 MASTER_RECIPE_VERSION ||--o{ RECIPE_PROCEDURAL_ELEMENT : contains
 MASTER_RECIPE_VERSION ||--o{ RECIPE_APPROVAL : reviewed
 MASTER_RECIPE_VERSION ||--o{ CONTROL_RECIPE : derives
 PRODUCTION_ORDER ||--o{ WORK_REQUEST : requests
 WORK_SCHEDULE ||--o{ WORK_REQUEST : covers
 WORK_REQUEST ||--o{ JOB_ORDER : batches
 JOB_ORDER ||--o{ JOB_DISPATCH : releases
 JOB_ORDER ||--o| CONTROL_RECIPE : dispatches
 CONTROL_RECIPE ||--o{ CONTROL_RECIPE_REVISION : versions
 CONTROL_RECIPE ||--o| EXECUTION : governs
 EXECUTION ||--o{ STAPREGISTRATIE : records
 STAPREGISTRATIE ||--o{ WAARDE : measures
 EXECUTION ||--o{ EBR_REVISION : dossier
 EBR_REVISION ||--o{ QUALITY_RELEASE : assessed
 EQUIPMENT ||--o{ EQUIPMENT_ASSET_ASSIGNMENT : history
 PHYSICAL_ASSET ||--o{ EQUIPMENT_ASSET_ASSIGNMENT : assigned
 MATERIAL_DEFINITION ||--o{ MATERIAL_LOT : identifies
 EXECUTION ||--o{ MATERIAL_TRANSFORMATION : transforms
    classDef structuur fill:#E7EEF6,stroke:#0B2E59,color:#0B2E59
    classDef uitvoering fill:#FDEBD9,stroke:#B45309,color:#1B2430
    class PRODUCT,MASTER_RECIPE,MASTER_RECIPE_VERSION,RECIPE_PROCEDURAL_ELEMENT,EQUIPMENT,PHYSICAL_ASSET,MATERIAL_DEFINITION structuur
    class RECIPE_APPROVAL,CONTROL_RECIPE,PRODUCTION_ORDER,WORK_SCHEDULE,WORK_REQUEST,JOB_ORDER,JOB_DISPATCH,CONTROL_RECIPE_REVISION,EXECUTION,STAPREGISTRATIE,WAARDE,EBR_REVISION,QUALITY_RELEASE,EQUIPMENT_ASSET_ASSIGNMENT,MATERIAL_LOT,MATERIAL_TRANSFORMATION uitvoering
```

</details>

| Domein | Entiteiten (voorlopig) |
|---|---|
| Material master | material_class, material_definition, material_definition_version, material_lot, material_sublot, material_status_history |
| Recipe | master_recipe, master_recipe_version, recipe_procedural_element, recipe_dependency, recipe_parameter, recipe_parameter_limit, recipe_material_requirement, recipe_equipment_requirement, recipe_personnel_requirement, recipe_instruction, recipe_specification_link, recipe_lot_rule, recipe_compatibility_rule, recipe_approval, recipe_release, recipe_status_history |
| Resources | equipment_hierarchy, equipment_class, equipment, equipment_class_assignment, physical_asset, equipment_asset_assignment, equipment_capability, equipment_capacity, equipment_status_history, equipment_workstation; personnel_class, qualification, personnel_qualification, personnel_class_assignment |
| Planning | production_order, work_schedule, work_request (toekomstig lot), job_order (batch), job_order_equipment_plan, job_order_personnel_plan, work_release_request, job_dispatch, job_dispatch_revocation, statushistories; job response als projectie op batch en statushistorie (fase 5, zie PLANNING-DISPATCHING.md) |
| Control Recipe | control_recipe, control_recipe_revision, control_recipe_parameter, control_recipe_material, control_recipe_equipment, control_recipe_change, control_recipe_execution_link |
| Execution | execution, execution_event, execution_equipment_actual, execution_personnel_actual, execution_instruction_check, execution_status_history, ebr_revision, ebr_addendum |
| Quality | deviation, deviation_execution_link, deviation_action, quality_hold, quality_review, quality_review_check, quality_release, quality_release_revocation, quality_status_history, capa |
| Genealogy | material_movement, material_transformation, material_transformation_input/output, material_genealogy, material_loss |
| Cross-cutting | audit_event, sync_event, sync_conflict, integration_inbox/outbox, external_identifier |

Hergebruik product, grondstof, processtap, veld, veld_product, specificatie, batch, lot, stapregistratie, waarde, grondstof_gebruik, keuring, herbewerking, stilstand, lot_voorstel, config_log. Geen dubbele bron voor feitelijke metingen of verbruik. Parameter- en CR-revisie per relevante registratie; historisch fysieke asset toewijzing. EBR-stand reproduceerbaar met vastgelegde records, niet dynamisch uit actuele stamdata. Proceduregrafiek valide, versiegrenzen en productrelaties afdwingen. Analytics via views (order progress, OEE, FPY, SPC, capaciteit, recipe performance, mass balance, EBR completeness, traceability). Exacte cardinaliteiten en constraints vóór elke implementatie-PR ontwerpen; diagram is concept, actueel schema blijft DATABASE.md.

D106 (aanvullend concept, nog geen definitieve DDL): centraal model voor quantity kind/dimension, unit en immutable conversion definition/version; recipe scaling rule/version en getypeerde invoer-/afhankelijkheidsrelaties per receptversie. CR bewaart exacte rule/conversion-versies, bronwaarden, context, eenheden en berekeningsresultaten. Operationele massabalans gebruikt bestaande materiaaltransformaties en feitelijke records, met expliciete grens, voorraadverandering en volledigheid; geen dubbele meetbron. Historische analyse als afgeleide projectie. Fase 2 definities (#141), fase 6 berekening (#142), fase 9 balans (#143), fase 11 analyse (#144).
