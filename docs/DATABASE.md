# Database – tabellen en verbanden

> **Dit bestand:** een plaatje van de database, **automatisch gemaakt** uit `db/schema.sql` met
> `tools/schema_plaatje.py` (#100, D84). Niet met de hand wijzigen: `tests/test_schema_plaatje.sh` faalt als het niet bij is.
> Opnieuw maken: `python3 tools/schema_plaatje.py "host=localhost user=postgres"`.
> **Niet hier:** de regels in de database en waarom → `db/schema.sql` en [`DECISIONS.md`](../DECISIONS.md).
> **Momentopname schema 0312:** tijdens conceptontwikkeling kan het actuele SQL-schema voorlopen; bij faseacceptatie en release wordt dit overzicht geverifieerd.

Schema `fabriek`: 186 tabellen en 487 verbanden.

## Overzicht

Een lijn loopt van de tabel waarnaar verwezen wordt naar de tabel met de verwijzing, met de kolom erbij. `||` = altijd ingevuld, `|o` = mag leeg zijn, `o{` = nul of meer, `o|` = hoogstens één. De Mermaid-bron hieronder bevat alle foreign keys, inclusief verwijzingen naar `gebruiker`, `operator` en `pc`.

Legenda B+: structuur (blauw), uitvoering en besluiten (oranje), technische ondersteuning (grijs). Alle relaties zijn fysieke FK-verwijzingen, geen procespijlen. Kleur is aanvullend; de tabelnamen en relatiekolommen blijven bepalend.

[Open het fysieke overzicht met alle tabellen](diagrams/rendered/physical-erd.svg). Het overzicht laat de meeste verwijzingen naar gebruikers, operators en werkstations weg voor de leesbaarheid.

## Fysieke domeindiagrammen

De zes diagrammen tonen samen alle foreign keys. Elke relatie staat bij de tabel die de foreign key bevat. Gestippelde lijnen en blokken markeren een verwijzing naar een tabel in een ander domein. Open een SVG op volledig formaat om de labels te lezen.

- [Autorisaties en identiteit](diagrams/rendered/physical-identity.svg)
- [Master Data en Recipe Management](diagrams/rendered/physical-master-data.svg)
- [Productie-uitvoering](diagrams/rendered/physical-execution.svg)
- [Planning en lotvorming](diagrams/rendered/physical-planning.svg)
- [Kwaliteit en metingen](diagrams/rendered/physical-quality.svg)
- [Technische ondersteuning](diagrams/rendered/physical-support.svg)

<details>
<summary>Mermaid-bron met alle foreign keys</summary>

```mermaid
%%{init: {"theme":"base","themeVariables":{"lineColor":"#6B7785","primaryTextColor":"#1B2430","fontFamily":"Arial, sans-serif"}}}%%
erDiagram
    activity_qualification
    authorization_bootstrap
    authorization_channel_identity
    authorization_channel_identity_revocation
    authorization_decision
    authorization_grant
    authorization_legacy_snapshot
    authorization_permission
    authorization_personnel_link
    authorization_recovery
    authorization_request
    authorization_revocation
    authorization_role
    authorization_role_permission
    batch
    batch_besluit
    batch_execution_hold
    capaciteit_afwijking
    capaciteit_stap
    certificaat
    config_log
    control_recipe
    control_recipe_calculation
    control_recipe_change
    control_recipe_change_approval
    control_recipe_execution_link
    control_recipe_execution_option
    control_recipe_execution_step
    control_recipe_instruction_confirmation
    control_recipe_material
    control_recipe_measurement
    control_recipe_parameter
    control_recipe_parameter_limit
    control_recipe_personnel_requirement
    control_recipe_qualification_check
    control_recipe_revision
    control_recipe_step
    custom_role_command
    custom_role_family
    custom_role_grant_request
    custom_role_state
    custom_role_test_channel
    custom_role_version
    equipment
    equipment_asset_assignment
    equipment_capability
    equipment_capability_revision
    equipment_capacity
    equipment_class
    equipment_class_assignment
    equipment_hierarchy
    equipment_property_definition
    equipment_status_history
    equipment_workstation
    execution_input_case
    execution_occurrence_request
    execution_session
    gebruiker
    geweigerde_invoer
    grondstof
    grondstof_gebruik
    herbewerking
    inlogpoging
    inspection_wait_limit
    instelling
    invoerconflict
    job_dispatch
    job_dispatch_revocation
    job_order
    job_order_advance
    job_order_equipment_plan
    job_order_lot_assignment
    job_order_personnel_plan
    job_order_status_history
    keuring
    lot
    lot_contract_application
    lot_contract_applied_scale
    lot_contract_attempt
    lot_contract_equipment_refusal
    lot_contract_equipment_report
    lot_contract_equipment_use
    lot_contract_instruction_confirmation
    lot_contract_qualification_check
    lot_contract_snapshot
    lot_control_recipe
    lot_execution_hold
    lot_number
    lot_start_context_notice
    lot_voorstel
    lot_voorstel_batch
    master_recipe
    master_recipe_version
    material_class
    material_definition
    material_definition_version
    material_property_value
    measurement_correction_decision
    measurement_correction_request
    measurement_note
    measurement_unit
    measurement_unit_coherent_factor
    melding
    melding_gelezen
    onderhoud_log
    operator
    overdracht
    paper_fallback
    pc
    pc_stap
    personnel_qualification
    physical_asset
    planning_code_counter
    ploeg
    processtap
    product
    product_lot_numbering
    product_stap
    production_order
    production_order_status_history
    qualification
    qualification_issue
    qualification_revocation
    quantity_dimension
    quantity_kind
    recipe_change_impact
    recipe_change_request
    recipe_compatibility_rule
    recipe_dependency
    recipe_direct_lot
    recipe_duplication_origin
    recipe_equipment_requirement
    recipe_execution_option
    recipe_formula
    recipe_instruction
    recipe_instruction_adjustment
    recipe_lot_formation
    recipe_lot_material_scale
    recipe_lot_parameter_scale
    recipe_lot_rule
    recipe_material_requirement
    recipe_parameter
    recipe_parameter_binding
    recipe_parameter_limit
    recipe_personnel_requirement
    recipe_procedural_element
    recipe_release
    recipe_release_withdrawal
    recipe_review_decision
    recipe_review_round
    recipe_scaling_binding
    recipe_scaling_expression
    recipe_scaling_input
    recipe_scaling_rule
    recipe_specification_link
    recipe_step_binding
    resource_area_scope
    resource_equipment_scope
    rework_order_application
    rework_order_check
    rooster
    rooster_ploeg
    schema_versie
    specificatie
    specificatie_regel
    stap_grondstof
    stapplanning
    stapregistratie
    start_block_report
    start_request_outcome
    start_request_test_workstation
    stilstand
    stilstand_oorzaak
    terugmelding
    unit_conversion
    unit_conversion_version
    veld
    veld_product
    waarde
    work_release_request
    work_release_request_item
    work_request
    work_request_lot_activation
    work_request_status_history
    work_schedule
    work_schedule_status_history
    authorization_channel_identity ||--o| authorization_channel_identity_revocation : "database_role_oid"
    authorization_grant |o--o| authorization_decision : "grant_id"
    authorization_grant ||--o| authorization_revocation : "grant_id"
    authorization_grant |o--o{ custom_role_grant_request : "replaces"
    authorization_permission ||--o{ activity_qualification : "permission_code"
    authorization_permission ||--o{ authorization_role_permission : "permission_code"
    authorization_request ||--o| authorization_decision : "request_id"
    authorization_request ||--o| custom_role_grant_request : "request_id"
    authorization_role ||--o{ authorization_grant : "role_code"
    authorization_role ||--o{ authorization_request : "role_code"
    authorization_role ||--o{ authorization_role_permission : "role_code"
    batch ||--o{ batch_besluit : "batch_id"
    batch ||--o{ batch_execution_hold : "batch_id"
    batch ||--o| control_recipe : "batch_id"
    batch ||--o{ control_recipe_change : "batch_id"
    batch |o--o{ herbewerking : "batch_id"
    batch |o--o{ job_dispatch : "batch_id"
    batch |o--o| job_order : "batch_id"
    batch ||--o{ lot_voorstel_batch : "batch_id"
    batch |o--o{ stapplanning : "batch_id"
    batch |o--o{ stapregistratie : "batch_id"
    batch ||--o{ start_block_report : "batch_id"
    control_recipe ||--o{ control_recipe_change : "control_recipe_id"
    control_recipe ||--o{ control_recipe_revision : "control_recipe_id"
    control_recipe_change |o--o| control_recipe_change : "supersedes_id"
    control_recipe_change ||--o{ control_recipe_change_approval : "change_id"
    control_recipe_change |o--o| control_recipe_revision : "change_id"
    control_recipe_execution_link ||--o| control_recipe_execution_step : "execution_link_id"
    control_recipe_parameter ||--o{ control_recipe_measurement : "parameter_id"
    control_recipe_parameter ||--o{ control_recipe_parameter_limit : "parameter_id"
    control_recipe_personnel_requirement ||--o{ control_recipe_qualification_check : "personnel_requirement_id"
    control_recipe_revision ||--o{ control_recipe_calculation : "revision_id"
    control_recipe_revision ||--o{ control_recipe_change : "base_revision_id"
    control_recipe_revision ||--o{ control_recipe_execution_link : "revision_id"
    control_recipe_revision ||--o{ control_recipe_execution_option : "revision_id"
    control_recipe_revision ||--o{ control_recipe_instruction_confirmation : "revision_id"
    control_recipe_revision ||--o{ control_recipe_material : "revision_id"
    control_recipe_revision ||--o{ control_recipe_measurement : "revision_id"
    control_recipe_revision ||--o{ control_recipe_parameter : "revision_id"
    control_recipe_revision ||--o{ control_recipe_personnel_requirement : "revision_id"
    control_recipe_revision ||--o{ control_recipe_qualification_check : "revision_id"
    control_recipe_revision ||--o{ control_recipe_step : "revision_id"
    control_recipe_revision ||--o{ execution_occurrence_request : "requested_revision_id"
    control_recipe_step ||--o{ control_recipe_execution_step : "control_recipe_step_id"
    control_recipe_step ||--o{ execution_occurrence_request : "requested_step_id"
    control_recipe_step ||--o{ rework_order_application : "requested_snapshot_id"
    control_recipe_step |o--o{ stapregistratie : "control_recipe_step_id"
    custom_role_family ||--o{ custom_role_state : "family_id"
    custom_role_family ||--o{ custom_role_version : "family_id"
    custom_role_version ||--o{ custom_role_grant_request : "version_id"
    custom_role_version ||--o| custom_role_state : "version_id"
    custom_role_version |o--o{ custom_role_version : "previous_id"
    equipment ||--o{ equipment_asset_assignment : "equipment_id"
    equipment ||--o{ equipment_capability : "equipment_id"
    equipment ||--o{ equipment_class_assignment : "equipment_id"
    equipment ||--o{ equipment_status_history : "equipment_id"
    equipment ||--o{ equipment_workstation : "equipment_id"
    equipment ||--o{ job_order_equipment_plan : "equipment_id"
    equipment |o--o{ lot_contract_equipment_report : "equipment_id"
    equipment ||--o{ lot_contract_equipment_use : "equipment_id"
    equipment ||--o| resource_equipment_scope : "equipment_id"
    equipment |o--o{ stilstand : "equipment_id"
    equipment_capability ||--o{ equipment_capability_revision : "capability_id"
    equipment_capability ||--o| equipment_capacity : "capability_id"
    equipment_class ||--o{ equipment_class_assignment : "equipment_class_id"
    equipment_class |o--o{ recipe_equipment_requirement : "equipment_class_code, equipment_class_id"
    equipment_hierarchy ||--o{ equipment : "hierarchy_id"
    equipment_hierarchy |o--o{ equipment_hierarchy : "parent_id, parent_level"
    equipment_hierarchy ||--o{ job_order : "hierarchy_id, hierarchy_level"
    equipment_hierarchy |o--o{ resource_area_scope : "hierarchy_id, hierarchy_level"
    equipment_hierarchy ||--o{ work_request : "hierarchy_id, hierarchy_level"
    equipment_hierarchy ||--o{ work_schedule : "hierarchy_id, hierarchy_level"
    equipment_property_definition ||--o{ equipment_capability : "property_definition_id"
    equipment_property_definition |o--o{ recipe_equipment_requirement : "capacity_unit_id, capacity_property_definition_id"
    equipment_property_definition |o--o{ recipe_scaling_input : "equipment_property, unit_id, equipment_property_definition_id"
    execution_input_case |o--o| lot_contract_equipment_report : "case_id"
    execution_input_case |o--o| start_request_outcome : "case_id"
    gebruiker ||--o{ authorization_bootstrap : "security_user_a"
    gebruiker ||--o{ authorization_bootstrap : "security_user_b"
    gebruiker ||--o{ authorization_bootstrap : "system_user_id"
    gebruiker ||--o{ authorization_channel_identity : "user_id"
    gebruiker ||--o{ authorization_decision : "decided_by"
    gebruiker ||--o{ authorization_grant : "user_id"
    gebruiker ||--o| authorization_legacy_snapshot : "user_id"
    gebruiker ||--o{ authorization_personnel_link : "approved_by"
    gebruiker ||--o{ authorization_personnel_link : "requested_by"
    gebruiker ||--o| authorization_personnel_link : "user_id"
    gebruiker ||--o{ authorization_recovery : "approved_by"
    gebruiker ||--o{ authorization_recovery : "requested_by"
    gebruiker ||--o{ authorization_recovery : "user_id"
    gebruiker ||--o{ authorization_request : "requested_by"
    gebruiker ||--o{ authorization_request : "user_id"
    gebruiker ||--o{ authorization_revocation : "revoked_by"
    gebruiker |o--o{ batch : "gepland_door"
    gebruiker ||--o{ batch_besluit : "besloten_door"
    gebruiker ||--o{ batch_execution_hold : "held_by"
    gebruiker |o--o{ batch_execution_hold : "released_by"
    gebruiker ||--o{ certificaat : "uitgegeven_door"
    gebruiker |o--o{ config_log : "actor_user_id"
    gebruiker |o--o{ control_recipe_change : "closed_by"
    gebruiker ||--o{ control_recipe_change : "requested_by"
    gebruiker ||--o{ control_recipe_change_approval : "decided_by"
    gebruiker ||--o{ control_recipe_instruction_confirmation : "confirmed_by"
    gebruiker ||--o{ control_recipe_qualification_check : "performer_id"
    gebruiker ||--o{ control_recipe_revision : "created_by"
    gebruiker ||--o{ custom_role_command : "actor_id"
    gebruiker ||--o{ custom_role_version : "submitted_by"
    gebruiker ||--o{ equipment_capability_revision : "created_by"
    gebruiker ||--o{ equipment_status_history : "created_by"
    gebruiker |o--o{ equipment_workstation : "closed_by"
    gebruiker ||--o{ equipment_workstation : "opened_by"
    gebruiker |o--o{ execution_input_case : "resolved_by"
    gebruiker |o--o{ execution_input_case : "submitted_by"
    gebruiker |o--o{ execution_input_case : "user_id"
    gebruiker ||--o{ execution_occurrence_request : "actor_id"
    gebruiker ||--o{ execution_session : "user_id"
    gebruiker |o--o{ geweigerde_invoer : "gebruiker_id"
    gebruiker |o--o{ grondstof_gebruik : "gecorrigeerd_door"
    gebruiker |o--o{ herbewerking : "aangemaakt_door"
    gebruiker |o--o{ herbewerking : "ingetrokken_door"
    gebruiker |o--o{ invoerconflict : "opgelost_door"
    gebruiker ||--o{ job_dispatch : "released_by"
    gebruiker ||--o{ job_dispatch_revocation : "revoked_by"
    gebruiker ||--o{ job_order : "created_by"
    gebruiker ||--o{ job_order_advance : "advanced_by"
    gebruiker ||--o{ job_order_equipment_plan : "created_by"
    gebruiker |o--o{ job_order_equipment_plan : "removed_by"
    gebruiker ||--o{ job_order_lot_assignment : "assigned_by"
    gebruiker ||--o{ job_order_personnel_plan : "created_by"
    gebruiker |o--o{ job_order_personnel_plan : "removed_by"
    gebruiker |o--o{ job_order_personnel_plan : "user_id"
    gebruiker ||--o{ job_order_status_history : "changed_by"
    gebruiker |o--o{ keuring : "besloten_door"
    gebruiker ||--o{ lot_contract_equipment_refusal : "requested_by"
    gebruiker |o--o{ lot_contract_equipment_report : "decided_by"
    gebruiker ||--o{ lot_contract_equipment_report : "reported_by"
    gebruiker ||--o{ lot_contract_equipment_use : "selected_by"
    gebruiker ||--o{ lot_contract_instruction_confirmation : "confirmed_by"
    gebruiker ||--o{ lot_contract_qualification_check : "performer_id"
    gebruiker |o--o{ lot_control_recipe : "approved_by"
    gebruiker ||--o{ lot_control_recipe : "formed_by"
    gebruiker ||--o{ lot_execution_hold : "held_by"
    gebruiker |o--o{ lot_execution_hold : "released_by"
    gebruiker |o--o{ lot_start_context_notice : "acknowledged_by"
    gebruiker ||--o{ lot_voorstel : "aangemaakt_door"
    gebruiker ||--o{ master_recipe : "created_by"
    gebruiker ||--o{ master_recipe_version : "created_by"
    gebruiker ||--o{ material_definition_version : "created_by"
    gebruiker ||--o{ material_property_value : "created_by"
    gebruiker ||--o{ measurement_correction_decision : "decided_by"
    gebruiker ||--o{ measurement_correction_request : "requested_by"
    gebruiker ||--o{ measurement_note : "written_by"
    gebruiker ||--o{ measurement_unit_coherent_factor : "created_by"
    gebruiker |o--o{ melding : "actor_id"
    gebruiker ||--o{ melding_gelezen : "gebruiker_id"
    gebruiker |o--o| operator : "gebruiker_id"
    gebruiker ||--o{ overdracht : "gebruiker_id"
    gebruiker ||--o{ paper_fallback : "decided_by"
    gebruiker ||--o{ personnel_qualification : "user_id"
    gebruiker ||--o{ production_order : "created_by"
    gebruiker ||--o{ production_order_status_history : "changed_by"
    gebruiker ||--o{ qualification_issue : "approved_by"
    gebruiker ||--o{ qualification_issue : "requested_by"
    gebruiker ||--o{ qualification_revocation : "revoked_by"
    gebruiker ||--o{ recipe_change_request : "created_by"
    gebruiker ||--o{ recipe_duplication_origin : "copied_by"
    gebruiker ||--o{ recipe_release : "released_by"
    gebruiker ||--o{ recipe_release_withdrawal : "withdrawn_by"
    gebruiker ||--o{ recipe_review_decision : "reviewer_id"
    gebruiker ||--o{ recipe_review_round : "created_by"
    gebruiker |o--o{ specificatie : "aangemaakt_door"
    gebruiker |o--o{ specificatie : "vastgesteld_door"
    gebruiker ||--o{ stapplanning : "aangemaakt_door"
    gebruiker |o--o{ stapregistratie : "nageleverd_door"
    gebruiker ||--o{ start_block_report : "reported_by"
    gebruiker ||--o{ start_request_outcome : "actor_id"
    gebruiker ||--o{ stilstand : "gemeld_door"
    gebruiker |o--o{ terugmelding : "afgehandeld_door"
    gebruiker ||--o{ terugmelding : "gebruiker_id"
    gebruiker ||--o{ unit_conversion_version : "created_by"
    gebruiker |o--o{ waarde : "gecorrigeerd_door"
    gebruiker ||--o{ work_release_request : "requested_by"
    gebruiker ||--o{ work_request : "created_by"
    gebruiker ||--o{ work_request_lot_activation : "activated_by"
    gebruiker ||--o{ work_request_status_history : "changed_by"
    gebruiker ||--o{ work_schedule : "created_by"
    gebruiker ||--o{ work_schedule_status_history : "changed_by"
    grondstof ||--o{ grondstof_gebruik : "grondstof_id"
    grondstof |o--o{ invoerconflict : "grondstof_id"
    grondstof |o--o| material_definition : "raw_material_id"
    grondstof ||--o{ stap_grondstof : "grondstof_id"
    grondstof_gebruik |o--o| grondstof_gebruik : "vervangt_id"
    grondstof_gebruik |o--o{ invoerconflict : "bestaand_gebruik_id"
    herbewerking |o--o{ keuring : "herbewerking_id"
    herbewerking ||--o| rework_order_application : "order_id"
    job_dispatch |o--o| control_recipe_revision : "job_dispatch_id"
    job_dispatch ||--o| job_dispatch_revocation : "dispatch_id"
    job_dispatch ||--o{ job_order_advance : "dispatch_id"
    job_dispatch |o--o| work_release_request_item : "dispatch_id"
    job_order ||--o{ batch_execution_hold : "job_order_id"
    job_order ||--o| control_recipe : "job_order_id"
    job_order ||--o{ control_recipe_change : "job_order_id"
    job_order ||--o{ job_dispatch : "job_order_id"
    job_order ||--o{ job_order_advance : "job_order_id"
    job_order ||--o{ job_order_equipment_plan : "job_order_id"
    job_order ||--o{ job_order_lot_assignment : "job_order_id"
    job_order ||--o{ job_order_personnel_plan : "job_order_id"
    job_order ||--o{ job_order_status_history : "job_order_id"
    job_order ||--o{ lot_execution_hold : "job_order_id"
    job_order ||--o{ work_release_request_item : "job_order_id"
    lot |o--o{ batch : "lot_id"
    lot ||--o{ certificaat : "lot_id"
    lot |o--o{ herbewerking : "lot_id"
    lot |o--o{ job_dispatch : "lot_id"
    lot |o--o| job_order : "lot_id"
    lot ||--o| lot_control_recipe : "lot_id"
    lot ||--o{ lot_execution_hold : "lot_id"
    lot |o--o{ lot_voorstel : "lot_id"
    lot |o--o{ stapplanning : "lot_id"
    lot |o--o{ stapregistratie : "lot_id"
    lot |o--o| work_request : "lot_id"
    lot_contract_application ||--o{ lot_contract_attempt : "application_id"
    lot_contract_attempt ||--o{ lot_contract_applied_scale : "registration_id"
    lot_contract_attempt ||--o{ lot_contract_equipment_refusal : "registration_id"
    lot_contract_attempt ||--o{ lot_contract_equipment_report : "registration_id"
    lot_contract_attempt ||--o{ lot_contract_equipment_use : "registration_id"
    lot_contract_attempt ||--o{ lot_contract_instruction_confirmation : "registration_id"
    lot_contract_attempt ||--o{ lot_contract_qualification_check : "registration_id"
    lot_contract_equipment_use |o--o{ lot_contract_equipment_report : "use_id"
    lot_contract_snapshot ||--o{ lot_contract_application : "lot_id"
    lot_control_recipe ||--o| lot_contract_snapshot : "lot_id"
    lot_voorstel ||--o{ lot_voorstel_batch : "voorstel_id"
    lot_voorstel |o--o{ stapplanning : "voorstel_id"
    master_recipe ||--o{ master_recipe_version : "master_recipe_id"
    master_recipe ||--o{ recipe_release : "master_recipe_id"
    master_recipe_version ||--o{ control_recipe_change : "recipe_version_id"
    master_recipe_version ||--o{ control_recipe_revision : "recipe_version_id"
    master_recipe_version |o--o{ recipe_change_request : "baseline_version_id"
    master_recipe_version ||--o| recipe_change_request : "recipe_version_id"
    master_recipe_version ||--o{ recipe_compatibility_rule : "other_recipe_version_id"
    master_recipe_version ||--o{ recipe_compatibility_rule : "recipe_version_id"
    master_recipe_version ||--o{ recipe_dependency : "recipe_version_id"
    master_recipe_version ||--o| recipe_direct_lot : "recipe_version_id"
    master_recipe_version ||--o| recipe_duplication_origin : "recipe_version_id"
    master_recipe_version ||--o{ recipe_duplication_origin : "source_version_id"
    master_recipe_version ||--o{ recipe_equipment_requirement : "recipe_version_id"
    master_recipe_version ||--o{ recipe_execution_option : "recipe_version_id"
    master_recipe_version ||--o| recipe_formula : "recipe_version_id"
    master_recipe_version ||--o{ recipe_instruction : "recipe_version_id"
    master_recipe_version ||--o{ recipe_instruction_adjustment : "recipe_version_id"
    master_recipe_version ||--o| recipe_lot_formation : "recipe_version_id"
    master_recipe_version ||--o{ recipe_lot_material_scale : "recipe_version_id"
    master_recipe_version ||--o{ recipe_lot_parameter_scale : "recipe_version_id"
    master_recipe_version ||--o| recipe_lot_rule : "recipe_version_id"
    master_recipe_version ||--o{ recipe_parameter : "recipe_version_id"
    master_recipe_version ||--o{ recipe_parameter_binding : "recipe_version_id"
    master_recipe_version ||--o{ recipe_personnel_requirement : "recipe_version_id"
    master_recipe_version ||--o{ recipe_procedural_element : "recipe_version_id"
    master_recipe_version ||--o| recipe_release : "recipe_version_id"
    master_recipe_version |o--o{ recipe_review_round : "baseline_version_id"
    master_recipe_version ||--o{ recipe_review_round : "recipe_version_id"
    master_recipe_version ||--o{ recipe_scaling_rule : "recipe_version_id"
    master_recipe_version ||--o{ recipe_specification_link : "recipe_version_id"
    master_recipe_version ||--o{ recipe_step_binding : "recipe_version_id"
    material_class |o--o{ material_definition_version : "material_class_id"
    material_definition ||--o{ material_definition_version : "material_definition_id"
    material_definition_version ||--o{ control_recipe_material : "material_version_id"
    material_definition_version ||--o{ material_property_value : "material_version_id"
    material_definition_version ||--o{ recipe_material_requirement : "material_version_id"
    measurement_correction_request ||--o| measurement_correction_decision : "request_id"
    measurement_unit |o--o{ control_recipe_material : "measurement_unit_id"
    measurement_unit |o--o{ control_recipe_parameter : "measurement_unit_id"
    measurement_unit ||--o{ control_recipe_revision : "measurement_unit_id"
    measurement_unit ||--o{ control_recipe_revision : "reference_unit_id"
    measurement_unit ||--o{ equipment_property_definition : "quantity_kind_id, measurement_unit_id"
    measurement_unit ||--o{ job_dispatch : "measurement_unit_id"
    measurement_unit ||--o{ job_order : "measurement_unit_id"
    measurement_unit |o--o{ material_definition_version : "measurement_unit_id"
    measurement_unit ||--o{ material_property_value : "unit_id"
    measurement_unit ||--o{ measurement_unit_coherent_factor : "unit_id"
    measurement_unit ||--o{ production_order : "measurement_unit_id"
    measurement_unit |o--o{ recipe_equipment_requirement : "capacity_unit_id"
    measurement_unit |o--o{ recipe_formula : "reference_unit_id"
    measurement_unit |o--o{ recipe_lot_material_scale : "mass_unit_id"
    measurement_unit |o--o{ recipe_lot_parameter_scale : "mass_unit_id"
    measurement_unit |o--o{ recipe_material_requirement : "measurement_unit_id"
    measurement_unit |o--o{ recipe_parameter : "measurement_unit_id"
    measurement_unit ||--o{ recipe_scaling_input : "unit_id"
    measurement_unit ||--o{ recipe_scaling_rule : "output_unit_id"
    measurement_unit ||--o{ unit_conversion : "quantity_kind_id, from_unit_id"
    measurement_unit ||--o{ unit_conversion : "quantity_kind_id, to_unit_id"
    melding ||--o{ melding_gelezen : "melding_id"
    operator ||--o| authorization_personnel_link : "personnel_id"
    operator |o--o{ batch : "aangemaakt_door"
    operator |o--o{ control_recipe_instruction_confirmation : "operator_id"
    operator |o--o{ execution_input_case : "operator_id"
    operator |o--o{ geweigerde_invoer : "operator_id"
    operator |o--o{ grondstof_gebruik : "ingevoerd_door"
    operator ||--o{ invoerconflict : "ingevoerd_door"
    operator |o--o{ lot_contract_equipment_refusal : "operator_id"
    operator |o--o{ lot_contract_equipment_report : "operator_id"
    operator |o--o{ lot_contract_equipment_use : "operator_id"
    operator |o--o{ lot_contract_instruction_confirmation : "operator_id"
    operator |o--o{ overdracht : "operator_id"
    operator |o--o{ stapregistratie : "afgerond_door"
    operator ||--o{ stapregistratie : "operator_id"
    operator ||--o{ start_request_outcome : "operator_id"
    operator |o--o{ stilstand : "beeindigd_door"
    operator |o--o{ stilstand : "operator_id"
    operator |o--o{ terugmelding : "operator_id"
    operator |o--o{ waarde : "ingevoerd_door"
    pc |o--o{ control_recipe_instruction_confirmation : "pc_id"
    pc ||--o{ equipment_workstation : "pc_id"
    pc |o--o{ execution_input_case : "pc_id"
    pc ||--o{ execution_occurrence_request : "workstation_id"
    pc |o--o{ execution_session : "pc_id"
    pc |o--o{ geweigerde_invoer : "pc_id"
    pc |o--o{ invoerconflict : "pc_id"
    pc |o--o{ lot_contract_equipment_refusal : "pc_id"
    pc |o--o{ lot_contract_equipment_report : "pc_id"
    pc |o--o{ lot_contract_equipment_use : "pc_id"
    pc |o--o{ lot_contract_instruction_confirmation : "pc_id"
    pc |o--o{ measurement_correction_request : "pc_id"
    pc |o--o{ overdracht : "pc_id"
    pc ||--o{ pc_stap : "pc_id"
    pc |o--o{ stapregistratie : "afgerond_pc_id"
    pc ||--o{ stapregistratie : "pc_id"
    pc |o--o{ start_block_report : "pc_id"
    pc ||--o{ start_request_outcome : "pc_id"
    pc ||--o| start_request_test_workstation : "pc_id"
    pc |o--o{ stilstand : "pc_id"
    pc |o--o{ terugmelding : "pc_id"
    personnel_qualification ||--o{ control_recipe_qualification_check : "personnel_qualification_id"
    personnel_qualification ||--o{ lot_contract_qualification_check : "personnel_qualification_id"
    personnel_qualification ||--o| qualification_issue : "qualification_id"
    personnel_qualification ||--o| qualification_revocation : "qualification_id"
    physical_asset ||--o{ equipment_asset_assignment : "physical_asset_id"
    ploeg ||--o{ overdracht : "ploeg_id"
    processtap |o--o{ capaciteit_afwijking : "processtap_id"
    processtap ||--o{ capaciteit_stap : "processtap_id"
    processtap |o--o{ control_recipe_change : "processtap_id"
    processtap |o--o{ control_recipe_parameter : "veld_processtap_id"
    processtap |o--o{ control_recipe_step : "processtap_id"
    processtap ||--o{ herbewerking : "processtap_id"
    processtap ||--o{ inspection_wait_limit : "processtap_id"
    processtap ||--o{ pc_stap : "processtap_id"
    processtap ||--o{ product_stap : "processtap_id"
    processtap ||--o{ recipe_parameter_binding : "veld_processtap_id"
    processtap ||--o{ recipe_step_binding : "processtap_id"
    processtap ||--o{ specificatie : "processtap_id"
    processtap ||--o{ stap_grondstof : "processtap_id"
    processtap ||--o{ stapplanning : "processtap_id"
    processtap ||--o{ stapregistratie : "processtap_id"
    processtap ||--o{ start_block_report : "processtap_id"
    processtap ||--o{ stilstand : "processtap_id"
    processtap ||--o{ veld : "processtap_id"
    product |o--o{ authorization_grant : "product_id"
    product |o--o{ authorization_request : "product_id"
    product |o--o{ batch : "product_id"
    product |o--o{ capaciteit_afwijking : "product_id"
    product ||--o{ capaciteit_stap : "product_id"
    product ||--o{ inspection_wait_limit : "product_id"
    product |o--o{ lot : "direct_product_id"
    product ||--o{ lot_number : "product_id"
    product ||--o{ master_recipe : "product_id"
    product |o--o| material_definition : "product_id"
    product |o--o{ melding : "product_id"
    product ||--o| product_lot_numbering : "product_id"
    product ||--o{ product_stap : "product_id"
    product ||--o{ production_order : "product_id"
    product ||--o{ specificatie : "product_id"
    product |o--o{ stapregistratie : "product_id"
    product ||--o{ veld_product : "product_id"
    production_order ||--o{ job_order : "production_order_id"
    production_order ||--o{ production_order_status_history : "production_order_id"
    production_order ||--o{ work_request : "production_order_id"
    qualification ||--o{ activity_qualification : "qualification_code"
    qualification ||--o{ personnel_qualification : "qualification_code"
    qualification ||--o{ recipe_personnel_requirement : "qualification_code"
    quantity_dimension ||--o{ quantity_kind : "dimension_id"
    quantity_kind ||--o{ equipment_property_definition : "quantity_kind_id"
    quantity_kind ||--o{ measurement_unit : "quantity_kind_id"
    quantity_kind ||--o{ unit_conversion : "quantity_kind_id"
    quantity_kind ||--o{ unit_conversion_version : "quantity_kind_id, value_semantics"
    recipe_change_request ||--o{ recipe_change_impact : "recipe_version_id, request_id"
    recipe_equipment_requirement ||--o{ job_order_equipment_plan : "recipe_equipment_requirement_id"
    recipe_execution_option ||--o{ control_recipe_execution_option : "recipe_execution_option_id"
    recipe_formula ||--o{ recipe_material_requirement : "recipe_version_id, formula_id"
    recipe_instruction ||--o| recipe_instruction_adjustment : "recipe_version_id, instruction_id"
    recipe_material_requirement ||--o{ control_recipe_material : "recipe_material_requirement_id"
    recipe_material_requirement ||--o| recipe_lot_material_scale : "recipe_version_id, material_requirement_id"
    recipe_material_requirement |o--o| recipe_scaling_binding : "recipe_version_id, material_requirement_id"
    recipe_material_requirement |o--o{ recipe_scaling_input : "recipe_version_id, material_requirement_id"
    recipe_parameter ||--o{ control_recipe_parameter : "recipe_parameter_id"
    recipe_parameter ||--o{ recipe_execution_option : "recipe_version_id, parameter_id"
    recipe_parameter |o--o{ recipe_lot_material_scale : "recipe_version_id, mass_parameter_id"
    recipe_parameter |o--o{ recipe_lot_parameter_scale : "recipe_version_id, mass_parameter_id"
    recipe_parameter ||--o| recipe_parameter_binding : "recipe_version_id, parameter_id"
    recipe_parameter ||--o{ recipe_parameter_limit : "recipe_version_id, parameter_id, data_type"
    recipe_parameter |o--o{ recipe_scaling_input : "recipe_version_id, parameter_id"
    recipe_parameter_limit ||--o{ control_recipe_parameter_limit : "recipe_parameter_limit_id"
    recipe_parameter_limit ||--o| recipe_lot_parameter_scale : "recipe_version_id, parameter_id, category"
    recipe_parameter_limit |o--o| recipe_scaling_binding : "recipe_version_id, parameter_limit_id"
    recipe_parameter_limit ||--o| recipe_specification_link : "recipe_version_id, parameter_limit_id"
    recipe_personnel_requirement ||--o{ control_recipe_personnel_requirement : "recipe_personnel_requirement_id"
    recipe_personnel_requirement ||--o{ job_order_personnel_plan : "recipe_personnel_requirement_id"
    recipe_procedural_element ||--o{ control_recipe_step : "procedural_element_id"
    recipe_procedural_element ||--o{ lot_contract_application : "recipe_occurrence_id"
    recipe_procedural_element ||--o{ recipe_dependency : "recipe_version_id, predecessor_id"
    recipe_procedural_element ||--o{ recipe_dependency : "recipe_version_id, successor_id"
    recipe_procedural_element ||--o{ recipe_equipment_requirement : "recipe_version_id, procedural_element_id"
    recipe_procedural_element ||--o{ recipe_instruction : "recipe_version_id, procedural_element_id"
    recipe_procedural_element |o--o{ recipe_material_requirement : "recipe_version_id, procedural_element_id"
    recipe_procedural_element ||--o{ recipe_parameter : "recipe_version_id, procedural_element_id"
    recipe_procedural_element ||--o{ recipe_personnel_requirement : "recipe_version_id, procedural_element_id"
    recipe_procedural_element |o--o{ recipe_procedural_element : "recipe_version_id, parent_id, parent_kind"
    recipe_procedural_element ||--o{ recipe_step_binding : "recipe_version_id, procedural_element_id, element_kind"
    recipe_procedural_element |o--o{ stapregistratie : "procedural_element_id"
    recipe_release ||--o{ control_recipe_revision : "recipe_release_id"
    recipe_release ||--o{ job_dispatch : "recipe_release_id"
    recipe_release ||--o{ job_order : "recipe_release_id"
    recipe_release ||--o{ lot_contract_snapshot : "original_release_id"
    recipe_release ||--o{ lot_contract_snapshot : "selected_release_id"
    recipe_release ||--o| recipe_release_withdrawal : "release_id"
    recipe_release ||--o{ work_request : "norm_recipe_release_id"
    recipe_release ||--o{ work_request_lot_activation : "original_release_id"
    recipe_release ||--o{ work_request_lot_activation : "selected_release_id"
    recipe_review_round ||--o{ lot_contract_snapshot : "recipe_version_id, review_round_id"
    recipe_review_round ||--o{ recipe_release : "recipe_version_id, round_id"
    recipe_review_round ||--o{ recipe_review_decision : "round_id"
    recipe_scaling_rule ||--o{ control_recipe_calculation : "rule_id"
    recipe_scaling_rule ||--o{ recipe_scaling_binding : "recipe_version_id, rule_id"
    recipe_scaling_rule ||--o| recipe_scaling_expression : "recipe_version_id, rule_id"
    recipe_scaling_rule ||--o{ recipe_scaling_input : "recipe_version_id, rule_id"
    recipe_step_binding ||--o{ lot_contract_application : "recipe_binding_id"
    recipe_step_binding |o--o{ lot_contract_snapshot : "recipe_version_id, formation_binding_id"
    recipe_step_binding ||--o{ recipe_lot_formation : "recipe_version_id, step_binding_id"
    rework_order_application ||--o{ rework_order_check : "order_id"
    rooster_ploeg |o--o{ operator : "ploeg_id"
    specificatie ||--o{ specificatie_regel : "specificatie_id"
    specificatie |o--o{ waarde : "specificatie_id"
    stapregistratie ||--o| control_recipe_execution_link : "stapregistratie_id"
    stapregistratie ||--o{ control_recipe_instruction_confirmation : "stapregistratie_id"
    stapregistratie ||--o{ control_recipe_qualification_check : "stapregistratie_id"
    stapregistratie ||--o| execution_occurrence_request : "registration_id"
    stapregistratie ||--o{ grondstof_gebruik : "stapregistratie_id"
    stapregistratie |o--o| herbewerking : "stapregistratie_id"
    stapregistratie ||--o{ invoerconflict : "stapregistratie_id"
    stapregistratie ||--o| keuring : "stapregistratie_id"
    stapregistratie ||--o{ lot_contract_applied_scale : "source_registration_id"
    stapregistratie ||--o| lot_contract_attempt : "registration_id"
    stapregistratie |o--o| lot_contract_snapshot : "formation_registration_id"
    stapregistratie ||--o| lot_start_context_notice : "registration_id"
    stapregistratie ||--o{ measurement_correction_request : "registration_id"
    stapregistratie ||--o{ rework_order_application : "source_registration_id"
    stapregistratie |o--o{ rework_order_check : "registration_id"
    stapregistratie |o--o| start_request_outcome : "registration_id"
    stapregistratie ||--o{ waarde : "stapregistratie_id"
    start_block_report ||--o| paper_fallback : "report_id"
    stilstand_oorzaak ||--o{ stilstand : "oorzaak_id"
    unit_conversion ||--o{ unit_conversion_version : "conversion_id, quantity_kind_id"
    unit_conversion_version |o--o{ recipe_scaling_input : "conversion_version_id"
    veld |o--o{ control_recipe_parameter : "veld_id"
    veld |o--o{ invoerconflict : "veld_id"
    veld ||--o{ measurement_correction_request : "field_id"
    veld ||--o{ recipe_parameter_binding : "veld_id"
    veld ||--o{ specificatie_regel : "veld_id"
    veld ||--o{ veld_product : "veld_id"
    veld ||--o{ waarde : "veld_id"
    waarde ||--o| control_recipe_measurement : "waarde_id"
    waarde |o--o{ invoerconflict : "bestaand_waarde_id"
    waarde |o--o| measurement_correction_decision : "replacement_value_id"
    waarde ||--o{ measurement_correction_request : "value_id"
    waarde ||--o{ measurement_note : "value_id"
    waarde |o--o| waarde : "vervangt_waarde_id"
    work_release_request ||--o{ job_dispatch : "request_id"
    work_release_request ||--o{ work_release_request_item : "request_id"
    work_request |o--o{ job_order : "work_request_id"
    work_request |o--o{ job_order_lot_assignment : "from_work_request_id"
    work_request |o--o{ job_order_lot_assignment : "to_work_request_id"
    work_request ||--o| lot_contract_snapshot : "work_request_id"
    work_request ||--o| lot_control_recipe : "work_request_id"
    work_request ||--o| lot_number : "work_request_id"
    work_request ||--o| work_request_lot_activation : "work_request_id"
    work_request ||--o{ work_request_status_history : "work_request_id"
    work_schedule |o--o{ work_schedule : "supersedes_id"
    work_schedule ||--o{ work_schedule_status_history : "work_schedule_id"
    classDef structuur fill:#E7EEF6,stroke:#0B2E59,color:#0B2E59
    classDef uitvoering fill:#FDEBD9,stroke:#B45309,color:#1B2430
    classDef ondersteuning fill:#F4F7F9,stroke:#6B7785,color:#1B2430
    class activity_qualification,authorization_permission,authorization_role,authorization_role_permission,capaciteit_stap,custom_role_family,custom_role_version,equipment,equipment_asset_assignment,equipment_capability,equipment_capability_revision,equipment_capacity,equipment_class,equipment_class_assignment,equipment_hierarchy,equipment_property_definition,equipment_workstation,gebruiker,grondstof,inspection_wait_limit,instelling,master_recipe,master_recipe_version,material_class,material_definition,material_definition_version,material_property_value,measurement_unit,measurement_unit_coherent_factor,operator,pc,pc_stap,physical_asset,ploeg,processtap,product,product_lot_numbering,product_stap,qualification,quantity_dimension,quantity_kind,recipe_compatibility_rule,recipe_dependency,recipe_direct_lot,recipe_duplication_origin,recipe_equipment_requirement,recipe_execution_option,recipe_formula,recipe_instruction,recipe_instruction_adjustment,recipe_lot_formation,recipe_lot_material_scale,recipe_lot_parameter_scale,recipe_lot_rule,recipe_material_requirement,recipe_parameter,recipe_parameter_binding,recipe_parameter_limit,recipe_personnel_requirement,recipe_procedural_element,recipe_scaling_binding,recipe_scaling_expression,recipe_scaling_input,recipe_scaling_rule,recipe_specification_link,recipe_step_binding,resource_area_scope,resource_equipment_scope,rooster,rooster_ploeg,specificatie,specificatie_regel,stap_grondstof,stilstand_oorzaak,unit_conversion,unit_conversion_version,veld,veld_product structuur
    class authorization_decision,authorization_grant,authorization_personnel_link,authorization_request,authorization_revocation,batch,batch_besluit,batch_execution_hold,capaciteit_afwijking,certificaat,control_recipe,control_recipe_calculation,control_recipe_change,control_recipe_change_approval,control_recipe_execution_link,control_recipe_execution_option,control_recipe_execution_step,control_recipe_instruction_confirmation,control_recipe_material,control_recipe_measurement,control_recipe_parameter,control_recipe_parameter_limit,control_recipe_personnel_requirement,control_recipe_qualification_check,control_recipe_revision,control_recipe_step,custom_role_command,custom_role_grant_request,custom_role_state,equipment_status_history,execution_input_case,execution_occurrence_request,execution_session,geweigerde_invoer,grondstof_gebruik,herbewerking,invoerconflict,job_dispatch,job_dispatch_revocation,job_order,job_order_advance,job_order_equipment_plan,job_order_lot_assignment,job_order_personnel_plan,job_order_status_history,keuring,lot,lot_contract_application,lot_contract_applied_scale,lot_contract_attempt,lot_contract_equipment_refusal,lot_contract_equipment_report,lot_contract_equipment_use,lot_contract_instruction_confirmation,lot_contract_qualification_check,lot_contract_snapshot,lot_control_recipe,lot_execution_hold,lot_number,lot_start_context_notice,lot_voorstel,lot_voorstel_batch,measurement_correction_decision,measurement_correction_request,measurement_note,melding,melding_gelezen,overdracht,paper_fallback,personnel_qualification,production_order,production_order_status_history,qualification_issue,qualification_revocation,recipe_change_impact,recipe_change_request,recipe_release,recipe_release_withdrawal,recipe_review_decision,recipe_review_round,rework_order_application,rework_order_check,stapplanning,stapregistratie,start_block_report,start_request_outcome,stilstand,terugmelding,waarde,work_release_request,work_release_request_item,work_request,work_request_lot_activation,work_request_status_history,work_schedule,work_schedule_status_history uitvoering
    class authorization_bootstrap,authorization_channel_identity,authorization_channel_identity_revocation,authorization_legacy_snapshot,authorization_recovery,config_log,custom_role_test_channel,inlogpoging,onderhoud_log,planning_code_counter,schema_versie,start_request_test_workstation ondersteuning
```

</details>

## Tabellen

| Tabel | Kolommen | Verwijst naar | Uitleg (uit `schema.sql`) |
| --- | ---: | --- | --- |
| [`activity_qualification`](#activity_qualification) | 2 | `authorization_permission`, `qualification` | Verplichte kwalificatie voor een concrete activiteit. |
| [`authorization_bootstrap`](#authorization_bootstrap) | 7 | `gebruiker` |  |
| [`authorization_channel_identity`](#authorization_channel_identity) | 6 | `gebruiker` |  |
| [`authorization_channel_identity_revocation`](#authorization_channel_identity_revocation) | 4 | `authorization_channel_identity` |  |
| [`authorization_decision`](#authorization_decision) | 6 | `authorization_grant`, `authorization_request`, `gebruiker` | Een besluit per aanvraag; inhoud blijft in de oorspronkelijke aanvraag. |
| [`authorization_grant`](#authorization_grant) | 9 | `authorization_role`, `gebruiker`, `product` | Persoonlijke roltoekenning met geldigheid en begrensde scope. |
| [`authorization_legacy_snapshot`](#authorization_legacy_snapshot) | 3 | `gebruiker` | Momentopname van de oude rol bij migratie, zonder extra rechten. |
| [`authorization_permission`](#authorization_permission) | 2 |  | Concrete bevoegdheden binnen een domein. |
| [`authorization_personnel_link`](#authorization_personnel_link) | 6 | `gebruiker`, `operator` |  |
| [`authorization_recovery`](#authorization_recovery) | 6 | `gebruiker` |  |
| [`authorization_request`](#authorization_request) | 11 | `authorization_role`, `gebruiker`, `product` | Vastgelegde aanvraag met exacte inhoud en onafhankelijke beoordelaar. |
| [`authorization_revocation`](#authorization_revocation) | 4 | `authorization_grant`, `gebruiker` | Een intrekking bewaart de grant en de identiteit en motivatie van de beslisser. |
| [`authorization_role`](#authorization_role) | 2 |  | MES-rollen met gescheiden verantwoordelijkheidsdomeinen. |
| [`authorization_role_permission`](#authorization_role_permission) | 2 | `authorization_permission`, `authorization_role` | Koppeling tussen rollen en concrete bevoegdheden. |
| [`batch`](#batch) | 14 | `gebruiker`, `lot`, `operator`, `product` |  |
| [`batch_besluit`](#batch_besluit) | 6 | `batch`, `gebruiker` | Besluiten over een batch: in_beoordeling – ploegleider of kwaliteit; de batch kan dan niet verder vrijgegeven – keurresultaat OK, alleen kwaliteit; door… |
| [`batch_execution_hold`](#batch_execution_hold) | 10 | `batch`, `gebruiker`, `job_order` | U3: vasthouden van een gestarte batch door de ploegleider. |
| [`capaciteit_afwijking`](#capaciteit_afwijking) | 8 | `processtap`, `product` | Afwijkende capaciteit (sinds 0.48.0, D69): in een periode kan een stap en/of product minder aan. |
| [`capaciteit_stap`](#capaciteit_stap) | 5 | `processtap`, `product` | Capaciteit per stap en product (sinds migratie 0020, D55): hoeveel items een stap per dag aankan. |
| [`certificaat`](#certificaat) | 6 | `gebruiker`, `lot` |  |
| [`config_log`](#config_log) | 10 | `gebruiker` | Wijzigingslogboek voor configuratie. |
| [`control_recipe`](#control_recipe) | 5 | `batch`, `job_order` | Migratie 0175: Control Recipe bij werkvrijgave (#120.3, D124/C1 en C3). |
| [`control_recipe_calculation`](#control_recipe_calculation) | 12 | `control_recipe_revision`, `recipe_scaling_rule` | Vastlegging per resultaat (R5); start- en wijzigingsrevisies nemen de herleiding over. |
| [`control_recipe_change`](#control_recipe_change) | 26 | `batch`, `control_recipe`, `control_recipe_revision`, `gebruiker`, `job_order`, `master_recipe_version`, `processtap` |  |
| [`control_recipe_change_approval`](#control_recipe_change_approval) | 8 | `control_recipe_change`, `gebruiker` |  |
| [`control_recipe_execution_link`](#control_recipe_execution_link) | 4 | `control_recipe_revision`, `stapregistratie` | Migratie 0176: startbaseline en kwalificatiecontrole bij uitvoering (#120.4, D124/C1 en C6). |
| [`control_recipe_execution_option`](#control_recipe_execution_option) | 8 | `control_recipe_revision`, `recipe_execution_option` | Control Recipe: keuzes en aanpasbaarheid zoals bij de vrijgavebaseline; start- en wijzigingsrevisies nemen ze over. |
| [`control_recipe_execution_step`](#control_recipe_execution_step) | 3 | `control_recipe_execution_link`, `control_recipe_step` |  |
| [`control_recipe_instruction_confirmation`](#control_recipe_instruction_confirmation) | 11 | `control_recipe_revision`, `gebruiker`, `operator`, `pc`, `stapregistratie` | U1: bevestiging van een instructie, per stapregistratie, onveranderlijk. |
| [`control_recipe_material`](#control_recipe_material) | 12 | `control_recipe_revision`, `material_definition_version`, `measurement_unit`, `recipe_material_requirement` |  |
| [`control_recipe_measurement`](#control_recipe_measurement) | 15 | `control_recipe_parameter`, `control_recipe_revision`, `waarde` |  |
| [`control_recipe_parameter`](#control_recipe_parameter) | 14 | `control_recipe_revision`, `measurement_unit`, `processtap`, `recipe_parameter`, `veld` |  |
| [`control_recipe_parameter_limit`](#control_recipe_parameter_limit) | 11 | `control_recipe_parameter`, `recipe_parameter_limit` |  |
| [`control_recipe_personnel_requirement`](#control_recipe_personnel_requirement) | 8 | `control_recipe_revision`, `recipe_personnel_requirement` |  |
| [`control_recipe_qualification_check`](#control_recipe_qualification_check) | 10 | `control_recipe_personnel_requirement`, `control_recipe_revision`, `gebruiker`, `personnel_qualification`, `stapregistratie` |  |
| [`control_recipe_revision`](#control_recipe_revision) | 17 | `control_recipe`, `control_recipe_change`, `gebruiker`, `job_dispatch`, `master_recipe_version`, `measurement_unit`, `recipe_release` |  |
| [`control_recipe_step`](#control_recipe_step) | 10 | `control_recipe_revision`, `processtap`, `recipe_procedural_element` |  |
| [`custom_role_command`](#custom_role_command) | 6 | `gebruiker` |  |
| [`custom_role_family`](#custom_role_family) | 2 |  |  |
| [`custom_role_grant_request`](#custom_role_grant_request) | 3 | `authorization_grant`, `authorization_request`, `custom_role_version` |  |
| [`custom_role_state`](#custom_role_state) | 3 | `custom_role_family`, `custom_role_version` |  |
| [`custom_role_test_channel`](#custom_role_test_channel) | 1 |  |  |
| [`custom_role_version`](#custom_role_version) | 9 | `custom_role_family`, `gebruiker` |  |
| [`equipment`](#equipment) | 5 | `equipment_hierarchy` | Functionele identiteit, los van de later toegewezen fysieke asset. |
| [`equipment_asset_assignment`](#equipment_asset_assignment) | 5 | `equipment`, `physical_asset` | Een asset kan op een gegeven moment maar aan één functioneel middel gekoppeld zijn. |
| [`equipment_capability`](#equipment_capability) | 3 | `equipment`, `equipment_property_definition` |  |
| [`equipment_capability_revision`](#equipment_capability_revision) | 7 | `equipment_capability`, `gebruiker` |  |
| [`equipment_capacity`](#equipment_capacity) | 2 | `equipment_capability` | Geen tweede waarde of eenheid: beide volgen uit de capability. |
| [`equipment_class`](#equipment_class) | 4 |  | Permanente classificatie-identiteit; nog geen receptvrijgavebewijs. |
| [`equipment_class_assignment`](#equipment_class_assignment) | 3 | `equipment`, `equipment_class` | N:M classificatie; wijziging en intrekking vereisen later een lifecyclecontract. |
| [`equipment_hierarchy`](#equipment_hierarchy) | 7 |  | Stabiele functionele hiërarchieknooppunten; geen fysieke assetidentiteit. |
| [`equipment_property_definition`](#equipment_property_definition) | 5 | `measurement_unit`, `quantity_kind` |  |
| [`equipment_status_history`](#equipment_status_history) | 7 | `equipment`, `gebruiker` |  |
| [`equipment_workstation`](#equipment_workstation) | 9 | `equipment`, `gebruiker`, `pc` |  |
| [`execution_input_case`](#execution_input_case) | 20 | `gebruiker`, `operator`, `pc` | Migratie 0177: gecontroleerd conflictproces voor geweigerde offline invoer (#120.5, D124/C4). |
| [`execution_occurrence_request`](#execution_occurrence_request) | 5 | `control_recipe_revision`, `control_recipe_step`, `gebruiker`, `pc`, `stapregistratie` |  |
| [`execution_session`](#execution_session) | 6 | `gebruiker`, `pc` |  |
| [`gebruiker`](#gebruiker) | 8 |  | Persoonlijke accounts (ploegleider, beheerder, analist, planner) en het ene gedeelde operator-account. |
| [`geweigerde_invoer`](#geweigerde_invoer) | 10 | `gebruiker`, `operator`, `pc` | Geweigerde invoer van een pc (#77, D66): de server legt vast wat hij weigerde, zodat het pilotoverzicht kan laten zien wat er misging. |
| [`grondstof`](#grondstof) | 5 |  | Grondstoffen per batch (sinds migratie 0005, versie 0.11.0) Grondstoffen (configuratie, door de beheerder beheerd). |
| [`grondstof_gebruik`](#grondstof_gebruik) | 11 | `gebruiker`, `grondstof`, `operator`, `stapregistratie` | Gebruik: per registratie en grondstof één oorspronkelijke regel; correcties vervangen hem (zoals bij waarden). |
| [`herbewerking`](#herbewerking) | 12 | `batch`, `gebruiker`, `lot`, `processtap`, `stapregistratie` | Herbewerkingen (sinds migratie 0021, #61): Kwaliteit of de productiemanager besluit dat een batch of lot terug moet naar een eerdere stap. |
| [`inlogpoging`](#inlogpoging) | 5 |  |  |
| [`inspection_wait_limit`](#inspection_wait_limit) | 5 | `processtap`, `product` |  |
| [`instelling`](#instelling) | 3 |  | Certificaat per lot (sinds migratie 0010, versie 0.17.0) |
| [`invoerconflict`](#invoerconflict) | 19 | `gebruiker`, `grondstof`, `grondstof_gebruik`, `operator`, `pc`, `stapregistratie`, `veld`, `waarde` | Conflicten bij gelijktijdige invoer (sinds 0032, #85, D75): vullen twee mensen hetzelfde veld of dezelfde grondstof van een stap in, dan blijft de eerste… |
| [`job_dispatch`](#job_dispatch) | 17 | `batch`, `gebruiker`, `job_order`, `lot`, `measurement_unit`, `recipe_release`, `work_release_request` |  |
| [`job_dispatch_revocation`](#job_dispatch_revocation) | 5 | `gebruiker`, `job_dispatch` |  |
| [`job_order`](#job_order) | 18 | `batch`, `equipment_hierarchy`, `gebruiker`, `lot`, `measurement_unit`, `production_order`, `recipe_release`, `work_request` | Job order: één batch op één exacte receptvrijgave. |
| [`job_order_advance`](#job_order_advance) | 9 | `gebruiker`, `job_dispatch`, `job_order` | 1. Naar voren halen: een apart, onveranderlijk besluit. Plan, uitgifte en Control Recipe veranderen niet (D122). |
| [`job_order_equipment_plan`](#job_order_equipment_plan) | 8 | `equipment`, `gebruiker`, `job_order`, `recipe_equipment_requirement` |  |
| [`job_order_lot_assignment`](#job_order_lot_assignment) | 8 | `gebruiker`, `job_order`, `work_request` | Elke latere indeling: wie, wanneer, waarheen en waarom. |
| [`job_order_personnel_plan`](#job_order_personnel_plan) | 8 | `gebruiker`, `job_order`, `recipe_personnel_requirement` |  |
| [`job_order_status_history`](#job_order_status_history) | 8 | `gebruiker`, `job_order` |  |
| [`keuring`](#keuring) | 8 | `gebruiker`, `herbewerking`, `stapregistratie` | Keuring door Kwaliteit (sinds migratie 0022, #64): een stap met velden die Kwaliteit meet. |
| [`lot`](#lot) | 5 | `product` |  |
| [`lot_contract_application`](#lot_contract_application) | 7 | `lot_contract_snapshot`, `recipe_procedural_element`, `recipe_step_binding` |  |
| [`lot_contract_applied_scale`](#lot_contract_applied_scale) | 12 | `lot_contract_attempt`, `stapregistratie` |  |
| [`lot_contract_attempt`](#lot_contract_attempt) | 4 | `lot_contract_application`, `stapregistratie` |  |
| [`lot_contract_equipment_refusal`](#lot_contract_equipment_refusal) | 10 | `gebruiker`, `lot_contract_attempt`, `operator`, `pc` |  |
| [`lot_contract_equipment_report`](#lot_contract_equipment_report) | 17 | `equipment`, `execution_input_case`, `gebruiker`, `lot_contract_attempt`, `lot_contract_equipment_use`, `operator`, `pc` |  |
| [`lot_contract_equipment_use`](#lot_contract_equipment_use) | 9 | `equipment`, `gebruiker`, `lot_contract_attempt`, `operator`, `pc` |  |
| [`lot_contract_instruction_confirmation`](#lot_contract_instruction_confirmation) | 10 | `gebruiker`, `lot_contract_attempt`, `operator`, `pc` |  |
| [`lot_contract_qualification_check`](#lot_contract_qualification_check) | 9 | `gebruiker`, `lot_contract_attempt`, `personnel_qualification` |  |
| [`lot_contract_snapshot`](#lot_contract_snapshot) | 11 | `lot_control_recipe`, `recipe_release`, `recipe_review_round`, `recipe_step_binding`, `stapregistratie`, `work_request` |  |
| [`lot_control_recipe`](#lot_control_recipe) | 11 | `gebruiker`, `lot`, `work_request` | L2: lot-Control Recipe per work request. |
| [`lot_execution_hold`](#lot_execution_hold) | 10 | `gebruiker`, `job_order`, `lot` | Vasthouden van een rechtstreeks lot door de ploegleider, zoals bij een batch: zolang het duurt start er geen nieuwe stap. |
| [`lot_number`](#lot_number) | 4 | `product`, `work_request` | Alle uitgegeven nummers, ook die van geannuleerde lots: een nummer komt nooit terug. |
| [`lot_start_context_notice`](#lot_start_context_notice) | 6 | `gebruiker`, `stapregistratie` |  |
| [`lot_voorstel`](#lot_voorstel) | 9 | `gebruiker`, `lot` |  |
| [`lot_voorstel_batch`](#lot_voorstel_batch) | 2 | `batch`, `lot_voorstel` |  |
| [`master_recipe`](#master_recipe) | 5 | `gebruiker`, `product` | Eén product kan meerdere stabiele receptidentiteiten hebben. |
| [`master_recipe_version`](#master_recipe_version) | 9 | `gebruiker`, `master_recipe` | Conceptversie; inhoud en gecontroleerde statusovergangen volgen in fase 2. |
| [`material_class`](#material_class) | 3 |  | Stabiele materiaalclassificatie; geen automatisch afgeleide classificaties. |
| [`material_definition`](#material_definition) | 4 | `grondstof`, `product` | Materiaalidentiteit met expliciete koppelingen naar behouden PoC-identiteiten. |
| [`material_definition_version`](#material_definition_version) | 9 | `gebruiker`, `material_class`, `material_definition`, `measurement_unit` | Onveranderlijke materiaalversie; ontbrekende classificatie of eenheid blijft onbekend. |
| [`material_property_value`](#material_property_value) | 10 | `gebruiker`, `material_definition_version`, `measurement_unit` | Dichtheid en molmassa per materiaalversie (R2), met eenheid van de juiste dimensie en condities. |
| [`measurement_correction_decision`](#measurement_correction_decision) | 6 | `gebruiker`, `measurement_correction_request`, `waarde` |  |
| [`measurement_correction_request`](#measurement_correction_request) | 10 | `gebruiker`, `pc`, `stapregistratie`, `veld`, `waarde` |  |
| [`measurement_note`](#measurement_note) | 5 | `gebruiker`, `waarde` |  |
| [`measurement_unit`](#measurement_unit) | 5 | `quantity_kind` |  |
| [`measurement_unit_coherent_factor`](#measurement_unit_coherent_factor) | 8 | `gebruiker`, `measurement_unit` | Migratie 0182: gecontroleerde receptberekeningen bij de werkvrijgave (#142, D106/D127). |
| [`melding`](#melding) | 12 | `gebruiker`, `product` | Meldingen (sinds migratie 0007, versie 0.13.0) |
| [`melding_gelezen`](#melding_gelezen) | 3 | `gebruiker`, `melding` |  |
| [`onderhoud_log`](#onderhoud_log) | 10 |  |  |
| [`operator`](#operator) | 5 | `gebruiker`, `rooster_ploeg` | Namenlijst waaruit operators na het inloggen kiezen. |
| [`overdracht`](#overdracht) | 10 | `gebruiker`, `operator`, `pc`, `ploeg` |  |
| [`paper_fallback`](#paper_fallback) | 5 | `gebruiker`, `start_block_report` |  |
| [`pc`](#pc) | 4 |  |  |
| [`pc_stap`](#pc_stap) | 2 | `pc`, `processtap` | Optioneel: welke stappen in de keuzelijst van een pc staan. |
| [`personnel_qualification`](#personnel_qualification) | 6 | `gebruiker`, `qualification` | Persoonlijke kwalificatie met geldigheid en intrekking. |
| [`physical_asset`](#physical_asset) | 4 |  |  |
| [`planning_code_counter`](#planning_code_counter) | 3 |  | Codes worden door de database uitgegeven: per soort en kalenderjaar (Europe/Amsterdam) oplopend, onveranderlijk en nooit hergebruikt. |
| [`ploeg`](#ploeg) | 6 |  | Ploegoverdracht (sinds migratie 0006, versie 0.12.0) |
| [`processtap`](#processtap) | 8 |  |  |
| [`product`](#product) | 5 |  | Producten (configuratie, door de planner beheerd; sinds migratie 0003) |
| [`product_lot_numbering`](#product_lot_numbering) | 5 | `product` |  |
| [`product_stap`](#product_stap) | 3 | `processtap`, `product` | Route per product (sinds migratie 0018, D55): welke stappen een product doorloopt, in welke volgorde. |
| [`production_order`](#production_order) | 13 | `gebruiker`, `measurement_unit`, `product` | Productieorder: vraag (wat, hoeveel, wanneer gereed). |
| [`production_order_status_history`](#production_order_status_history) | 8 | `gebruiker`, `production_order` |  |
| [`qualification`](#qualification) | 2 |  | Definitie van een personeelskwalificatie. |
| [`qualification_issue`](#qualification_issue) | 5 | `gebruiker`, `personnel_qualification` |  |
| [`qualification_revocation`](#qualification_revocation) | 4 | `gebruiker`, `personnel_qualification` |  |
| [`quantity_dimension`](#quantity_dimension) | 8 |  | SI-basisdimensies: lengte, massa, tijd, stroom, temperatuur, hoeveelheid stof en lichtsterkte. |
| [`quantity_kind`](#quantity_kind) | 5 | `quantity_dimension` |  |
| [`recipe_change_impact`](#recipe_change_impact) | 5 | `recipe_change_request` |  |
| [`recipe_change_request`](#recipe_change_request) | 8 | `gebruiker`, `master_recipe_version` | Eén wijzigingsdossier per versie. |
| [`recipe_compatibility_rule`](#recipe_compatibility_rule) | 4 | `master_recipe_version` | Incompatibiliteit is een verbod vanuit één exacte MBR-revisie naar een andere. |
| [`recipe_dependency`](#recipe_dependency) | 4 | `master_recipe_version`, `recipe_procedural_element` | Expliciete voorganger/opvolger; voorlopig alleen binnen dezelfde siblinggroep. |
| [`recipe_direct_lot`](#recipe_direct_lot) | 2 | `master_recipe_version` | Recept: de engineer kiest de productiewijze (één rij = rechtstreeks een lot). |
| [`recipe_duplication_origin`](#recipe_duplication_origin) | 5 | `gebruiker`, `master_recipe_version` | Herkomst is afzonderlijk van inhoud en MOC: geen verandering van bestaande beoordelingsmomentopnamen of vrijgavebewijzen. |
| [`recipe_equipment_requirement`](#recipe_equipment_requirement) | 11 | `equipment_class`, `equipment_property_definition`, `master_recipe_version`, `measurement_unit`, `recipe_procedural_element` | Voorlopig expliciete equipmentklasse-eis; definitieve resourcecatalogus en fysieke toewijzing volgen fase 4. |
| [`recipe_execution_option`](#recipe_execution_option) | 10 | `master_recipe_version`, `recipe_parameter` |  |
| [`recipe_formula`](#recipe_formula) | 5 | `master_recipe_version`, `measurement_unit` |  |
| [`recipe_instruction`](#recipe_instruction) | 7 | `master_recipe_version`, `recipe_procedural_element` |  |
| [`recipe_instruction_adjustment`](#recipe_instruction_adjustment) | 3 | `master_recipe_version`, `recipe_instruction` |  |
| [`recipe_lot_formation`](#recipe_lot_formation) | 3 | `master_recipe_version`, `recipe_step_binding` |  |
| [`recipe_lot_material_scale`](#recipe_lot_material_scale) | 8 | `master_recipe_version`, `measurement_unit`, `recipe_material_requirement`, `recipe_parameter` |  |
| [`recipe_lot_parameter_scale`](#recipe_lot_parameter_scale) | 9 | `master_recipe_version`, `measurement_unit`, `recipe_parameter`, `recipe_parameter_limit` |  |
| [`recipe_lot_rule`](#recipe_lot_rule) | 5 | `master_recipe_version` | Geen standaard vier batches. |
| [`recipe_material_requirement`](#recipe_material_requirement) | 11 | `material_definition_version`, `measurement_unit`, `recipe_formula`, `recipe_procedural_element` |  |
| [`recipe_parameter`](#recipe_parameter) | 13 | `master_recipe_version`, `measurement_unit`, `recipe_procedural_element` |  |
| [`recipe_parameter_binding`](#recipe_parameter_binding) | 10 | `master_recipe_version`, `processtap`, `recipe_parameter`, `veld` |  |
| [`recipe_parameter_limit`](#recipe_parameter_limit) | 9 | `recipe_parameter` | Doelwaarde is een afzonderlijk getal, niet een impliciete onder-/bovengrens. |
| [`recipe_personnel_requirement`](#recipe_personnel_requirement) | 7 | `master_recipe_version`, `qualification`, `recipe_procedural_element` | Een kwalificatie-eis is geen toekenning van een kwalificatie of permission. |
| [`recipe_procedural_element`](#recipe_procedural_element) | 9 | `master_recipe_version` | Een concept mag nog onvolledig zijn; volledigheid is een latere vrijgave-eis. |
| [`recipe_release`](#recipe_release) | 8 | `gebruiker`, `master_recipe`, `master_recipe_version`, `recipe_review_round` | Formele vrijgave en ingangsdatum zijn afzonderlijke feiten. |
| [`recipe_release_withdrawal`](#recipe_release_withdrawal) | 5 | `gebruiker`, `recipe_release` |  |
| [`recipe_review_decision`](#recipe_review_decision) | 7 | `gebruiker`, `recipe_review_round` | Een besluit kan later uitsluitend aan een exacte ronde worden gekoppeld. |
| [`recipe_review_round`](#recipe_review_round) | 12 | `gebruiker`, `master_recipe_version` | Ronde is historisch bewijs; nog geen statusovergang of beslisfunctie. |
| [`recipe_scaling_binding`](#recipe_scaling_binding) | 5 | `recipe_material_requirement`, `recipe_parameter_limit`, `recipe_scaling_rule` | Voorbereide uitgaande koppeling. |
| [`recipe_scaling_expression`](#recipe_scaling_expression) | 5 | `recipe_scaling_rule` | Postfix-notatie (RPN), grammatica v1. |
| [`recipe_scaling_input`](#recipe_scaling_input) | 13 | `equipment_property_definition`, `measurement_unit`, `recipe_material_requirement`, `recipe_parameter`, `recipe_scaling_rule`, `unit_conversion_version` | Getypeerde invoerbronnen. |
| [`recipe_scaling_rule`](#recipe_scaling_rule) | 8 | `master_recipe_version`, `measurement_unit` | Een regel is een conceptdefinitie binnen één MBR-revisie. |
| [`recipe_specification_link`](#recipe_specification_link) | 5 | `master_recipe_version`, `recipe_parameter_limit` | Kwaliteitseis verwijst naar de exacte versiegebonden specificatiegrens binnen het MBR, niet naar een dynamische 'laatste' PoC-specificatie. |
| [`recipe_step_binding`](#recipe_step_binding) | 8 | `master_recipe_version`, `processtap`, `recipe_procedural_element` | Migratie 0172: koppeling receptrevisie ↔ uitvoering (#120.2, D124/C2). |
| [`resource_area_scope`](#resource_area_scope) | 4 | `equipment_hierarchy` |  |
| [`resource_equipment_scope`](#resource_equipment_scope) | 3 | `equipment` |  |
| [`rework_order_application`](#rework_order_application) | 3 | `control_recipe_step`, `herbewerking`, `stapregistratie` |  |
| [`rework_order_check`](#rework_order_check) | 4 | `rework_order_application`, `stapregistratie` |  |
| [`rooster`](#rooster) | 3 |  | Ploegen en rooster (sinds 0033, #86, D76). |
| [`rooster_ploeg`](#rooster_ploeg) | 6 |  |  |
| [`schema_versie`](#schema_versie) | 3 |  |  |
| [`specificatie`](#specificatie) | 10 | `gebruiker`, `processtap`, `product` | Specificatie per product en keuringsstap (sinds 0.51.0, #80, D73): waar het product in een tussenkeuring (TK) of de eindkeuring (EK) aan moet voldoen, met… |
| [`specificatie_regel`](#specificatie_regel) | 5 | `specificatie`, `veld` | Per veld van de keuringsstap het minimum en/of maximum. |
| [`stap_grondstof`](#stap_grondstof) | 5 | `grondstof`, `processtap` | In welke stap welke grondstof wordt ingevoerd, en of dat verplicht is. |
| [`stapplanning`](#stapplanning) | 10 | `batch`, `gebruiker`, `lot`, `lot_voorstel`, `processtap` |  |
| [`stapregistratie`](#stapregistratie) | 22 | `batch`, `control_recipe_step`, `gebruiker`, `lot`, `operator`, `pc`, `processtap`, `product`, `recipe_procedural_element` |  |
| [`start_block_report`](#start_block_report) | 9 | `batch`, `gebruiker`, `pc`, `processtap` |  |
| [`start_request_outcome`](#start_request_outcome) | 9 | `execution_input_case`, `gebruiker`, `operator`, `pc`, `stapregistratie` |  |
| [`start_request_test_workstation`](#start_request_test_workstation) | 1 | `pc` |  |
| [`stilstand`](#stilstand) | 12 | `equipment`, `gebruiker`, `operator`, `pc`, `processtap`, `stilstand_oorzaak` |  |
| [`stilstand_oorzaak`](#stilstand_oorzaak) | 5 |  | Storingen en stilstand (sinds migratie 0008, versie 0.14.0) |
| [`terugmelding`](#terugmelding) | 12 | `gebruiker`, `operator`, `pc` | "Iets melden" (sinds migratie 0026, #78, D62): gebruikers typen kort wat misgaat of beter kan. |
| [`unit_conversion`](#unit_conversion) | 4 | `measurement_unit`, `quantity_kind` |  |
| [`unit_conversion_version`](#unit_conversion_version) | 11 | `gebruiker`, `quantity_kind`, `unit_conversion` |  |
| [`veld`](#veld) | 17 | `processtap` |  |
| [`veld_product`](#veld_product) | 6 | `product`, `veld` | Grenzen en tolerantie per product (sinds migratie 0019, D55). |
| [`waarde`](#waarde) | 17 | `gebruiker`, `operator`, `specificatie`, `stapregistratie`, `veld` |  |
| [`work_release_request`](#work_release_request) | 7 | `gebruiker` | Vrijgaveverzoek (ook collectief): één persoonlijke herauthenticatie, uitkomst per batch. |
| [`work_release_request_item`](#work_release_request_item) | 5 | `job_dispatch`, `job_order`, `work_release_request` | Uitkomst per batch van ieder verzoek, ook de niet vrijgegeven batches. |
| [`work_request`](#work_request) | 15 | `equipment_hierarchy`, `gebruiker`, `lot`, `production_order`, `recipe_release` | Work request: wat samen één lot wordt. |
| [`work_request_lot_activation`](#work_request_lot_activation) | 5 | `gebruiker`, `recipe_release`, `work_request` |  |
| [`work_request_status_history`](#work_request_status_history) | 8 | `gebruiker`, `work_request` |  |
| [`work_schedule`](#work_schedule) | 13 | `equipment_hierarchy`, `gebruiker` | Work schedule: gepubliceerde planning voor een gebied en periode. |
| [`work_schedule_status_history`](#work_schedule_status_history) | 8 | `gebruiker`, `work_schedule` |  |

## Kolommen per tabel

PK = sleutel, FK = verwijst naar een andere tabel, UK = uniek. Zonder "leeg" is de kolom altijd ingevuld.

### activity_qualification

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `permission_code` | text | PK FK | `authorization_permission` |
| `qualification_code` | text | PK FK | `qualification` |

### authorization_bootstrap

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `singleton` | bool | PK |  |
| `system_user_id` | uuid | FK | `gebruiker` |
| `security_user_a` | uuid | FK | `gebruiker` |
| `security_user_b` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |
| `database_actor` | text |  |  |
| `reason` | text |  |  |

### authorization_channel_identity

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `database_role_oid` | oid | PK |  |
| `database_role_name` | name | UK |  |
| `user_id` | uuid | FK | `gebruiker` |
| `registered_at` | timestamptz |  |  |
| `registered_by` | name |  |  |
| `reason` | text |  |  |

### authorization_channel_identity_revocation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `database_role_oid` | oid | PK FK | `authorization_channel_identity` |
| `revoked_at` | timestamptz |  |  |
| `revoked_by` | name |  |  |
| `reason` | text |  |  |

### authorization_decision

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `request_id` | uuid | PK FK | `authorization_request` |
| `decided_by` | uuid | FK | `gebruiker` |
| `approved` | bool |  |  |
| `reason` | text |  |  |
| `decided_at` | timestamptz |  |  |
| `grant_id` | uuid | FK UK leeg | `authorization_grant` |

### authorization_grant

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `user_id` | uuid | FK | `gebruiker` |
| `role_code` | text | FK | `authorization_role` |
| `area_code` | text | leeg |  |
| `product_id` | uuid | FK leeg | `product` |
| `equipment_code` | text | leeg |  |
| `valid_from` | timestamptz |  |  |
| `valid_until` | timestamptz | leeg |  |
| `revoked_at` | timestamptz | leeg |  |

### authorization_legacy_snapshot

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `user_id` | uuid | PK FK | `gebruiker` |
| `legacy_role` | text |  |  |
| `captured_at` | timestamptz |  |  |

### authorization_permission

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `code` | text | PK |  |
| `domain` | text |  |  |

### authorization_personnel_link

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `personnel_id` | uuid | PK FK | `operator` |
| `user_id` | uuid | FK UK | `gebruiker` |
| `requested_by` | uuid | FK | `gebruiker` |
| `approved_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |
| `linked_at` | timestamptz |  |  |

### authorization_recovery

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `user_id` | uuid | FK | `gebruiker` |
| `requested_by` | uuid | FK | `gebruiker` |
| `approved_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |
| `recovered_at` | timestamptz |  |  |

### authorization_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `requested_by` | uuid | FK | `gebruiker` |
| `user_id` | uuid | FK | `gebruiker` |
| `role_code` | text | FK | `authorization_role` |
| `area_code` | text | leeg |  |
| `product_id` | uuid | FK leeg | `product` |
| `equipment_code` | text | leeg |  |
| `valid_from` | timestamptz |  |  |
| `valid_until` | timestamptz | leeg |  |
| `reason` | text |  |  |
| `requested_at` | timestamptz |  |  |

### authorization_revocation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `grant_id` | uuid | PK FK | `authorization_grant` |
| `revoked_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |
| `revoked_at` | timestamptz |  |  |

### authorization_role

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `code` | text | PK |  |
| `domain` | text |  |  |

### authorization_role_permission

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `role_code` | text | PK FK | `authorization_role` |
| `permission_code` | text | PK FK | `authorization_permission` |

### batch

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `batchnummer` | text | UK |  |
| `bron` | text |  |  |
| `status` | text |  |  |
| `lot_id` | uuid | FK leeg | `lot` |
| `aangemaakt_op` | timestamptz |  |  |
| `aangemaakt_door` | uuid | FK leeg | `operator` |
| `geplande_dag` | date | leeg |  |
| `volgorde` | int | leeg |  |
| `product_id` | uuid | FK leeg | `product` |
| `opmerking` | text | leeg |  |
| `gepland_door` | uuid | FK leeg | `gebruiker` |
| `gestart_op` | timestamptz | leeg |  |
| `vervallen_reden` | text | leeg |  |

### batch_besluit

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `batch_id` | uuid | FK | `batch` |
| `besluit` | text |  |  |
| `reden` | text |  |  |
| `besloten_door` | uuid | FK | `gebruiker` |
| `besloten_op` | timestamptz |  |  |

### batch_execution_hold

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `batch_id` | uuid | FK | `batch` |
| `job_order_id` | uuid | FK | `job_order` |
| `reason` | text |  |  |
| `held_by` | uuid | FK | `gebruiker` |
| `held_at` | timestamptz |  |  |
| `release_request_id` | uuid | UK leeg |  |
| `release_reason` | text | leeg |  |
| `released_by` | uuid | FK leeg | `gebruiker` |
| `released_at` | timestamptz | leeg |  |

### capaciteit_afwijking

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `van` | date |  |  |
| `tot` | date |  |  |
| `processtap_id` | uuid | FK leeg | `processtap` |
| `product_id` | uuid | FK leeg | `product` |
| `procent` | int |  |  |
| `reden` | text |  |  |
| `actief` | bool |  |  |

### capaciteit_stap

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `processtap_id` | uuid | FK | `processtap` |
| `product_id` | uuid | FK | `product` |
| `max_per_dag` | int | leeg |  |
| `kg_per_dag` | numeric | leeg |  |

### certificaat

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `nummer` | int | UK |  |
| `lot_id` | uuid | FK | `lot` |
| `inhoud` | jsonb |  |  |
| `uitgegeven_door` | uuid | FK | `gebruiker` |
| `uitgegeven_op` | timestamptz |  |  |

### config_log

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | bigint | PK |  |
| `tabel` | text |  |  |
| `record_id` | uuid |  |  |
| `actie` | text |  |  |
| `oud` | jsonb | leeg |  |
| `nieuw` | jsonb | leeg |  |
| `gewijzigd_door` | text |  |  |
| `gewijzigd_op` | timestamptz |  |  |
| `actor_user_id` | uuid | FK leeg | `gebruiker` |
| `actor_origin` | text |  |  |

### control_recipe

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `job_order_id` | uuid | FK UK | `job_order` |
| `batch_id` | uuid | FK UK | `batch` |
| `created_at` | timestamptz |  |  |

### control_recipe_calculation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `rule_id` | uuid | FK | `recipe_scaling_rule` |
| `rule_code` | text |  |  |
| `target_kind` | text |  |  |
| `target_code` | text |  |  |
| `inputs` | jsonb |  |  |
| `si_result` | text |  |  |
| `unrounded` | text |  |  |
| `result` | text |  |  |
| `output_unit` | text |  |  |
| `rounding` | text |  |  |

### control_recipe_change

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `control_recipe_id` | uuid | FK | `control_recipe` |
| `batch_id` | uuid | FK | `batch` |
| `job_order_id` | uuid | FK | `job_order` |
| `base_revision_id` | uuid | FK | `control_recipe_revision` |
| `recipe_version_id` | uuid | FK | `master_recipe_version` |
| `change_class` | int |  |  |
| `item_kind` | text |  |  |
| `item_code` | text |  |  |
| `limit_category` | text | leeg |  |
| `element_code` | text | leeg |  |
| `processtap_id` | uuid | FK leeg | `processtap` |
| `processtap_code` | text | leeg |  |
| `unit` | text | leeg |  |
| `old_value` | jsonb |  |  |
| `new_value` | jsonb |  |  |
| `reason` | text |  |  |
| `required_approvals` | text[] |  |  |
| `fingerprint` | text |  |  |
| `supersedes_id` | uuid | FK UK leeg | `control_recipe_change` |
| `requested_by` | uuid | FK | `gebruiker` |
| `requested_at` | timestamptz |  |  |
| `status` | text |  |  |
| `closed_by` | uuid | FK leeg | `gebruiker` |
| `closed_at` | timestamptz | leeg |  |
| `closed_reason` | text | leeg |  |

### control_recipe_change_approval

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `change_id` | uuid | FK | `control_recipe_change` |
| `approval_role` | text |  |  |
| `decision` | text |  |  |
| `fingerprint` | text |  |  |
| `decided_by` | uuid | FK | `gebruiker` |
| `decided_at` | timestamptz |  |  |
| `reason` | text | leeg |  |

### control_recipe_execution_link

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK UK | `stapregistratie` |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `created_at` | timestamptz |  |  |

### control_recipe_execution_option

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `recipe_execution_option_id` | uuid | FK | `recipe_execution_option` |
| `parameter_code` | text |  |  |
| `element_code` | text | leeg |  |
| `code` | text |  |  |
| `name` | text |  |  |
| `limits` | jsonb |  |  |

### control_recipe_execution_step

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `execution_link_id` | uuid | PK FK | `control_recipe_execution_link` |
| `control_recipe_step_id` | uuid | FK | `control_recipe_step` |
| `recorded_at` | timestamptz |  |  |

### control_recipe_instruction_confirmation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK | `stapregistratie` |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `instruction_code` | text |  |  |
| `element_code` | text |  |  |
| `shown_text` | text |  |  |
| `confirmed_by` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `device_at` | timestamptz | leeg |  |
| `received_at` | timestamptz |  |  |

### control_recipe_material

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `recipe_material_requirement_id` | uuid | FK | `recipe_material_requirement` |
| `code` | text |  |  |
| `material_version_id` | uuid | FK | `material_definition_version` |
| `direction` | text |  |  |
| `scaling` | text |  |  |
| `source_quantity` | numeric |  |  |
| `quantity` | numeric |  |  |
| `unit` | text |  |  |
| `measurement_unit_id` | uuid | FK leeg | `measurement_unit` |
| `element_code` | text | leeg |  |

### control_recipe_measurement

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `waarde_id` | uuid | PK FK | `waarde` |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `parameter_id` | uuid | FK | `control_recipe_parameter` |
| `parameter_code` | text |  |  |
| `unit` | text | leeg |  |
| `target_value` | numeric | leeg |  |
| `operating_lower` | numeric | leeg |  |
| `operating_upper` | numeric | leeg |  |
| `process_lower` | numeric | leeg |  |
| `process_upper` | numeric | leeg |  |
| `specification_lower` | numeric | leeg |  |
| `specification_upper` | numeric | leeg |  |
| `statistical_lower` | numeric | leeg |  |
| `statistical_upper` | numeric | leeg |  |
| `recorded_at` | timestamptz |  |  |

### control_recipe_parameter

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `recipe_parameter_id` | uuid | FK | `recipe_parameter` |
| `code` | text |  |  |
| `name` | text |  |  |
| `data_type` | text |  |  |
| `unit` | text | leeg |  |
| `measurement_unit_id` | uuid | FK leeg | `measurement_unit` |
| `required` | bool |  |  |
| `critical` | bool |  |  |
| `element_code` | text | leeg |  |
| `veld_id` | uuid | FK leeg | `veld` |
| `veld_code` | text | leeg |  |
| `veld_processtap_id` | uuid | FK leeg | `processtap` |

### control_recipe_parameter_limit

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `parameter_id` | uuid | FK | `control_recipe_parameter` |
| `recipe_parameter_limit_id` | uuid | FK | `recipe_parameter_limit` |
| `category` | text |  |  |
| `scaling` | text |  |  |
| `source_target` | numeric | leeg |  |
| `source_lower` | numeric | leeg |  |
| `source_upper` | numeric | leeg |  |
| `target_value` | numeric | leeg |  |
| `lower_value` | numeric | leeg |  |
| `upper_value` | numeric | leeg |  |

### control_recipe_personnel_requirement

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `recipe_personnel_requirement_id` | uuid | FK | `recipe_personnel_requirement` |
| `element_code` | text | leeg |  |
| `qualification_code` | text |  |  |
| `qualification_description` | text |  |  |
| `required_count` | int |  |  |
| `planned_user_ids` | uuid[] |  |  |

### control_recipe_qualification_check

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK | `stapregistratie` |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `personnel_requirement_id` | uuid | FK | `control_recipe_personnel_requirement` |
| `performer_id` | uuid | FK | `gebruiker` |
| `action` | text |  |  |
| `action_at` | timestamptz |  |  |
| `result` | text |  |  |
| `personnel_qualification_id` | uuid | FK | `personnel_qualification` |
| `recorded_at` | timestamptz |  |  |

### control_recipe_revision

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `control_recipe_id` | uuid | FK | `control_recipe` |
| `revision` | int |  |  |
| `baseline` | text |  |  |
| `job_dispatch_id` | uuid | FK UK leeg | `job_dispatch` |
| `recipe_release_id` | uuid | FK | `recipe_release` |
| `recipe_version_id` | uuid | FK | `master_recipe_version` |
| `planned_quantity` | numeric |  |  |
| `measurement_unit_id` | uuid | FK | `measurement_unit` |
| `reference_quantity` | numeric |  |  |
| `reference_unit_id` | uuid | FK | `measurement_unit` |
| `rounding` | text |  |  |
| `instructions` | jsonb |  |  |
| `equipment` | jsonb |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |
| `change_id` | uuid | FK UK leeg | `control_recipe_change` |

### control_recipe_step

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `revision_id` | uuid | FK | `control_recipe_revision` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `element_code` | text |  |  |
| `element_name` | text |  |  |
| `required` | bool |  |  |
| `processtap_id` | uuid | FK leeg | `processtap` |
| `processtap_code` | text | leeg |  |
| `processtap_naam` | text | leeg |  |
| `execution_level` | text | leeg |  |

### custom_role_command

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `actor_id` | uuid | FK | `gebruiker` |
| `operation` | text |  |  |
| `payload` | jsonb |  |  |
| `outcome` | jsonb |  |  |
| `recorded_at` | timestamptz |  |  |

### custom_role_family

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `domain` | text |  |  |

### custom_role_grant_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `request_id` | uuid | PK FK | `authorization_request` |
| `version_id` | uuid | FK | `custom_role_version` |
| `replaces` | uuid | FK leeg | `authorization_grant` |

### custom_role_state

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `version_id` | uuid | PK FK | `custom_role_version` |
| `family_id` | uuid | FK | `custom_role_family` |
| `state` | text |  |  |

### custom_role_test_channel

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `enabled` | bool | PK |  |

### custom_role_version

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `family_id` | uuid | FK | `custom_role_family` |
| `previous_id` | uuid | FK leeg | `custom_role_version` |
| `role_code` | text | UK |  |
| `label` | text |  |  |
| `permissions` | text[] |  |  |
| `submitted_by` | uuid | FK | `gebruiker` |
| `submitted_at` | timestamptz |  |  |
| `reason` | text |  |  |

### equipment

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |
| `hierarchy_id` | uuid | FK | `equipment_hierarchy` |
| `change_no` | int |  |  |

### equipment_asset_assignment

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `equipment_id` | uuid | FK | `equipment` |
| `physical_asset_id` | uuid | FK | `physical_asset` |
| `valid_from` | timestamptz |  |  |
| `valid_until` | timestamptz | leeg |  |

### equipment_capability

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `equipment_id` | uuid | FK | `equipment` |
| `property_definition_id` | uuid | FK | `equipment_property_definition` |

### equipment_capability_revision

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `capability_id` | uuid | FK | `equipment_capability` |
| `revision` | int |  |  |
| `value` | numeric |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |
| `reason` | text |  |  |

### equipment_capacity

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `capability_id` | uuid | FK UK | `equipment_capability` |

### equipment_class

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |
| `change_no` | int |  |  |

### equipment_class_assignment

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `equipment_id` | uuid | PK FK | `equipment` |
| `equipment_class_id` | uuid | PK FK | `equipment_class` |
| `id` | uuid | UK |  |

### equipment_hierarchy

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |
| `level` | text |  |  |
| `parent_id` | uuid | FK leeg | `equipment_hierarchy` |
| `parent_level` | text | FK leeg | `equipment_hierarchy` |
| `change_no` | int |  |  |

### equipment_property_definition

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |
| `quantity_kind_id` | uuid | FK | `quantity_kind` |
| `measurement_unit_id` | uuid | FK | `measurement_unit` |

### equipment_status_history

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `equipment_id` | uuid | FK | `equipment` |
| `revision` | int |  |  |
| `status` | text |  |  |
| `reason` | text |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### equipment_workstation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `pc_id` | uuid | FK | `pc` |
| `equipment_id` | uuid | FK | `equipment` |
| `opened_by` | uuid | FK | `gebruiker` |
| `opened_at` | timestamptz |  |  |
| `open_reason` | text |  |  |
| `closed_by` | uuid | FK leeg | `gebruiker` |
| `closed_at` | timestamptz | leeg |  |
| `close_reason` | text | leeg |  |

### execution_input_case

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `request_key` | text |  |  |
| `source_path` | text |  |  |
| `payload` | jsonb |  |  |
| `pc_id` | uuid | FK leeg | `pc` |
| `user_id` | uuid | FK leeg | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `batchnummer` | text | leeg |  |
| `stapcode` | text | leeg |  |
| `registered_at` | timestamptz | leeg |  |
| `received_at` | timestamptz |  |  |
| `http_status` | int |  |  |
| `reason_code` | text |  |  |
| `reason` | text | leeg |  |
| `status` | text |  |  |
| `resolved_by` | uuid | FK leeg | `gebruiker` |
| `resolved_at` | timestamptz | leeg |  |
| `resolution_note` | text | leeg |  |
| `submitted_by` | uuid | FK leeg | `gebruiker` |
| `origin_verified` | bool | leeg |  |

### execution_occurrence_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `registration_id` | uuid | PK FK | `stapregistratie` |
| `requested_revision_id` | uuid | FK | `control_recipe_revision` |
| `requested_step_id` | uuid | FK | `control_recipe_step` |
| `actor_id` | uuid | FK | `gebruiker` |
| `workstation_id` | uuid | FK | `pc` |

### execution_session

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `proof_hash` | bytea | PK |  |
| `user_id` | uuid | FK | `gebruiker` |
| `session_version` | bigint |  |  |
| `issued_at` | timestamptz |  |  |
| `expires_at` | timestamptz |  |  |
| `pc_id` | uuid | FK leeg | `pc` |

### gebruiker

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `gebruikersnaam` | text | UK |  |
| `rol` | text |  |  |
| `wachtwoord_hash` | text | leeg |  |
| `actief` | bool |  |  |
| `gedeeld` | bool |  |  |
| `wachtwoord_wijzigen` | bool |  |  |
| `session_version` | bigint |  |  |

### geweigerde_invoer

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | bigint | PK |  |
| `op` | timestamptz |  |  |
| `pc_id` | uuid | FK leeg | `pc` |
| `gebruiker_id` | uuid | FK leeg | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pad` | text |  |  |
| `status` | int |  |  |
| `fout` | text | leeg |  |
| `stapcode` | text | leeg |  |
| `batchnummer` | text | leeg |  |

### grondstof

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `eenheid` | text | leeg |  |
| `actief` | bool |  |  |

### grondstof_gebruik

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK | `stapregistratie` |
| `grondstof_id` | uuid | FK | `grondstof` |
| `partij` | text |  |  |
| `hoeveelheid` | numeric | leeg |  |
| `vervangt_id` | uuid | FK UK leeg | `grondstof_gebruik` |
| `correctie_reden` | text | leeg |  |
| `ingevoerd_door` | uuid | FK leeg | `operator` |
| `gecorrigeerd_door` | uuid | FK leeg | `gebruiker` |
| `ingevoerd_op` | timestamptz |  |  |
| `ontvangen_op` | timestamptz | leeg |  |

### herbewerking

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `batch_id` | uuid | FK leeg | `batch` |
| `lot_id` | uuid | FK leeg | `lot` |
| `processtap_id` | uuid | FK | `processtap` |
| `reden` | text |  |  |
| `status` | text |  |  |
| `aangemaakt_door` | uuid | FK leeg | `gebruiker` |
| `aangemaakt_op` | timestamptz |  |  |
| `stapregistratie_id` | uuid | FK UK leeg | `stapregistratie` |
| `ingetrokken_door` | uuid | FK leeg | `gebruiker` |
| `ingetrokken_op` | timestamptz | leeg |  |
| `ingetrokken_reden` | text | leeg |  |

### inlogpoging

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `gebruikersnaam` | text |  |  |
| `pc` | text | leeg |  |
| `uitkomst` | text |  |  |
| `op` | timestamptz |  |  |

### inspection_wait_limit

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `product_id` | uuid | FK | `product` |
| `processtap_id` | uuid | FK | `processtap` |
| `wait_minutes` | int |  |  |
| `change_no` | int |  |  |

### instelling

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `sleutel` | text | UK |  |
| `waarde` | text |  |  |

### invoerconflict

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `invoer_id` | uuid | UK leeg |  |
| `stapregistratie_id` | uuid | FK | `stapregistratie` |
| `veld_id` | uuid | FK leeg | `veld` |
| `grondstof_id` | uuid | FK leeg | `grondstof` |
| `bestaand_waarde_id` | uuid | FK leeg | `waarde` |
| `bestaand_gebruik_id` | uuid | FK leeg | `grondstof_gebruik` |
| `setting` | numeric | leeg |  |
| `gemeten` | numeric | leeg |  |
| `partij` | text | leeg |  |
| `hoeveelheid` | numeric | leeg |  |
| `ingevoerd_door` | uuid | FK | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `ingevoerd_op` | timestamptz |  |  |
| `ontvangen_op` | timestamptz |  |  |
| `status` | text |  |  |
| `opgelost_door` | uuid | FK leeg | `gebruiker` |
| `opgelost_op` | timestamptz | leeg |  |
| `reden` | text | leeg |  |

### job_dispatch

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `dispatch_no` | int |  |  |
| `request_id` | uuid | FK | `work_release_request` |
| `batch_id` | uuid | FK leeg | `batch` |
| `released_by` | uuid | FK | `gebruiker` |
| `released_at` | timestamptz |  |  |
| `valid_until` | timestamptz | leeg |  |
| `rush` | bool |  |  |
| `reason` | text | leeg |  |
| `job_change_no` | int |  |  |
| `recipe_release_id` | uuid | FK | `recipe_release` |
| `planned_quantity` | numeric |  |  |
| `measurement_unit_id` | uuid | FK | `measurement_unit` |
| `planned_start` | timestamptz |  |  |
| `planned_end` | timestamptz |  |  |
| `lot_id` | uuid | FK leeg | `lot` |

### job_dispatch_revocation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `dispatch_id` | uuid | FK UK | `job_dispatch` |
| `revoked_by` | uuid | FK | `gebruiker` |
| `revoked_at` | timestamptz |  |  |
| `reason` | text |  |  |

### job_order

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `work_request_id` | uuid | FK leeg | `work_request` |
| `recipe_release_id` | uuid | FK | `recipe_release` |
| `planned_quantity` | numeric |  |  |
| `measurement_unit_id` | uuid | FK | `measurement_unit` |
| `planned_start` | timestamptz |  |  |
| `planned_end` | timestamptz |  |  |
| `sequence` | int |  |  |
| `status` | text |  |  |
| `change_no` | int |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `batch_id` | uuid | FK UK leeg | `batch` |
| `production_order_id` | uuid | FK | `production_order` |
| `hierarchy_id` | uuid | FK | `equipment_hierarchy` |
| `hierarchy_level` | text | FK | `equipment_hierarchy` |
| `lot_id` | uuid | FK UK leeg | `lot` |

### job_order_advance

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `dispatch_id` | uuid | FK | `job_dispatch` |
| `planned_start` | timestamptz |  |  |
| `shift_name` | text |  |  |
| `advanced_by` | uuid | FK | `gebruiker` |
| `advanced_at` | timestamptz |  |  |
| `valid_until` | timestamptz |  |  |
| `reason` | text |  |  |

### job_order_equipment_plan

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `recipe_equipment_requirement_id` | uuid | FK | `recipe_equipment_requirement` |
| `equipment_id` | uuid | FK | `equipment` |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |
| `removed_by` | uuid | FK leeg | `gebruiker` |
| `removed_at` | timestamptz | leeg |  |

### job_order_lot_assignment

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `assignment_no` | int |  |  |
| `from_work_request_id` | uuid | FK leeg | `work_request` |
| `to_work_request_id` | uuid | FK leeg | `work_request` |
| `reason` | text | leeg |  |
| `assigned_by` | uuid | FK | `gebruiker` |
| `assigned_at` | timestamptz |  |  |

### job_order_personnel_plan

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `recipe_personnel_requirement_id` | uuid | FK | `recipe_personnel_requirement` |
| `user_id` | uuid | FK leeg | `gebruiker` |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |
| `removed_by` | uuid | FK leeg | `gebruiker` |
| `removed_at` | timestamptz | leeg |  |

### job_order_status_history

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `job_order_id` | uuid | FK | `job_order` |
| `change_no` | int |  |  |
| `from_status` | text | leeg |  |
| `to_status` | text |  |  |
| `changed_by` | uuid | FK | `gebruiker` |
| `changed_at` | timestamptz |  |  |
| `reason` | text | leeg |  |

### keuring

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK UK | `stapregistratie` |
| `status` | text |  |  |
| `aangemaakt_op` | timestamptz |  |  |
| `besloten_door` | uuid | FK leeg | `gebruiker` |
| `besloten_op` | timestamptz | leeg |  |
| `reden` | text | leeg |  |
| `herbewerking_id` | uuid | FK leeg | `herbewerking` |

### lot

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `lotnummer` | text | UK |  |
| `status` | text |  |  |
| `aangemaakt_op` | timestamptz |  |  |
| `direct_product_id` | uuid | FK leeg | `product` |

### lot_contract_application

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `lot_id` | uuid | FK | `lot_contract_snapshot` |
| `recipe_occurrence_id` | uuid | FK | `recipe_procedural_element` |
| `recipe_binding_id` | uuid | FK | `recipe_step_binding` |
| `position` | int |  |  |
| `application` | jsonb |  |  |
| `recorded_at` | timestamptz |  |  |

### lot_contract_applied_scale

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `registration_id` | uuid | PK FK | `lot_contract_attempt` |
| `rule_id` | uuid | PK |  |
| `kind` | text |  |  |
| `source_registration_id` | uuid | FK | `stapregistratie` |
| `source_value_id` | uuid |  |  |
| `mass` | numeric |  |  |
| `reference` | numeric |  |  |
| `target` | numeric | leeg |  |
| `lower_value` | numeric | leeg |  |
| `upper_value` | numeric | leeg |  |
| `quantity` | numeric | leeg |  |
| `recorded_at` | timestamptz |  |  |

### lot_contract_attempt

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `registration_id` | uuid | PK FK | `stapregistratie` |
| `application_id` | uuid | FK | `lot_contract_application` |
| `attempt_no` | int |  |  |
| `recorded_at` | timestamptz |  |  |

### lot_contract_equipment_refusal

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `registration_id` | uuid | FK | `lot_contract_attempt` |
| `requirement_code` | text |  |  |
| `equipment_code` | text |  |  |
| `requested_by` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `reason_code` | text |  |  |
| `reason` | text |  |  |
| `recorded_at` | timestamptz |  |  |

### lot_contract_equipment_report

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `registration_id` | uuid | FK | `lot_contract_attempt` |
| `requirement_code` | text |  |  |
| `equipment_code` | text |  |  |
| `equipment_id` | uuid | FK leeg | `equipment` |
| `reported_by` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `device_at` | timestamptz | leeg |  |
| `recorded_at` | timestamptz |  |  |
| `outcome` | text |  |  |
| `problem` | text | leeg |  |
| `case_id` | uuid | FK UK leeg | `execution_input_case` |
| `use_id` | uuid | FK leeg | `lot_contract_equipment_use` |
| `decision` | text | leeg |  |
| `decided_by` | uuid | FK leeg | `gebruiker` |
| `decided_at` | timestamptz | leeg |  |

### lot_contract_equipment_use

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `registration_id` | uuid | FK | `lot_contract_attempt` |
| `requirement_code` | text |  |  |
| `equipment_id` | uuid | FK | `equipment` |
| `selected_by` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `device_at` | timestamptz | leeg |  |
| `recorded_at` | timestamptz |  |  |

### lot_contract_instruction_confirmation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `registration_id` | uuid | FK | `lot_contract_attempt` |
| `instruction_code` | text |  |  |
| `element_code` | text |  |  |
| `shown_text` | text |  |  |
| `confirmed_by` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `device_at` | timestamptz | leeg |  |
| `received_at` | timestamptz |  |  |

### lot_contract_qualification_check

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `registration_id` | uuid | FK | `lot_contract_attempt` |
| `requirement_code` | text |  |  |
| `qualification_code` | text |  |  |
| `performer_id` | uuid | FK | `gebruiker` |
| `action` | text |  |  |
| `action_at` | timestamptz |  |  |
| `personnel_qualification_id` | uuid | FK | `personnel_qualification` |
| `recorded_at` | timestamptz |  |  |

### lot_contract_snapshot

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `lot_id` | uuid | PK FK | `lot_control_recipe` |
| `work_request_id` | uuid | FK UK | `work_request` |
| `original_release_id` | uuid | FK | `recipe_release` |
| `selected_release_id` | uuid | FK | `recipe_release` |
| `recipe_version_id` | uuid | FK | `recipe_step_binding` |
| `review_round_id` | uuid | FK | `recipe_review_round` |
| `formation_binding_id` | uuid | FK leeg | `recipe_step_binding` |
| `formation_registration_id` | uuid | FK UK leeg | `stapregistratie` |
| `measurement_cutoff` | timestamptz |  |  |
| `recorded_at` | timestamptz |  |  |
| `evidence` | jsonb |  |  |

### lot_control_recipe

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `lot_id` | uuid | PK FK | `lot` |
| `work_request_id` | uuid | FK UK | `work_request` |
| `nominal_batch_count` | int | leeg |  |
| `actual_batch_count` | int |  |  |
| `deviation_reason` | text | leeg |  |
| `approval_required` | bool |  |  |
| `approved_by` | uuid | FK leeg | `gebruiker` |
| `composition` | jsonb |  |  |
| `lot_route` | jsonb |  |  |
| `formed_by` | uuid | FK | `gebruiker` |
| `formed_at` | timestamptz |  |  |

### lot_execution_hold

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `lot_id` | uuid | FK | `lot` |
| `job_order_id` | uuid | FK | `job_order` |
| `reason` | text |  |  |
| `held_by` | uuid | FK | `gebruiker` |
| `held_at` | timestamptz |  |  |
| `release_request_id` | uuid | UK leeg |  |
| `release_reason` | text | leeg |  |
| `released_by` | uuid | FK leeg | `gebruiker` |
| `released_at` | timestamptz | leeg |  |

### lot_number

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `number` | text | PK |  |
| `product_id` | uuid | FK | `product` |
| `work_request_id` | uuid | FK UK | `work_request` |
| `issued_at` | timestamptz |  |  |

### lot_start_context_notice

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `registration_id` | uuid | PK FK | `stapregistratie` |
| `shown_basis` | uuid[] |  |  |
| `changes` | jsonb |  |  |
| `created_at` | timestamptz |  |  |
| `acknowledged_by` | uuid | FK leeg | `gebruiker` |
| `acknowledged_at` | timestamptz | leeg |  |

### lot_voorstel

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `nummer` | int | UK |  |
| `status` | text |  |  |
| `opmerking` | text | leeg |  |
| `aangemaakt_door` | uuid | FK | `gebruiker` |
| `aangemaakt_op` | timestamptz |  |  |
| `lot_id` | uuid | FK leeg | `lot` |
| `afwijking_reden` | text | leeg |  |
| `afgesloten_op` | timestamptz | leeg |  |

### lot_voorstel_batch

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `voorstel_id` | uuid | PK FK | `lot_voorstel` |
| `batch_id` | uuid | PK FK | `batch` |

### master_recipe

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `product_id` | uuid | FK | `product` |
| `code` | text |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |

### master_recipe_version

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `master_recipe_id` | uuid | FK | `master_recipe` |
| `revision` | int |  |  |
| `name` | text |  |  |
| `description` | text |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `change_no` | int |  |  |
| `lifecycle_status` | text |  |  |

### material_class

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |

### material_definition

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `product_id` | uuid | FK UK leeg | `product` |
| `raw_material_id` | uuid | FK UK leeg | `grondstof` |

### material_definition_version

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `material_definition_id` | uuid | FK | `material_definition` |
| `revision` | int |  |  |
| `name` | text |  |  |
| `material_class_id` | uuid | FK leeg | `material_class` |
| `unit` | text | leeg |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `measurement_unit_id` | uuid | FK leeg | `measurement_unit` |

### material_property_value

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `material_version_id` | uuid | FK | `material_definition_version` |
| `property_kind` | text |  |  |
| `revision` | int |  |  |
| `value` | numeric |  |  |
| `unit_id` | uuid | FK | `measurement_unit` |
| `conditions` | text |  |  |
| `source_reference` | text |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### measurement_correction_decision

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `request_id` | uuid | PK FK | `measurement_correction_request` |
| `decision` | text |  |  |
| `reason` | text | leeg |  |
| `decided_by` | uuid | FK | `gebruiker` |
| `decided_at` | timestamptz |  |  |
| `replacement_value_id` | uuid | FK UK leeg | `waarde` |

### measurement_correction_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `value_id` | uuid | FK | `waarde` |
| `registration_id` | uuid | FK | `stapregistratie` |
| `field_id` | uuid | FK | `veld` |
| `setting` | numeric | leeg |  |
| `measured` | numeric |  |  |
| `reason` | text |  |  |
| `requested_by` | uuid | FK | `gebruiker` |
| `requested_at` | timestamptz |  |  |
| `pc_id` | uuid | FK leeg | `pc` |

### measurement_note

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `value_id` | uuid | FK | `waarde` |
| `note` | text |  |  |
| `written_by` | uuid | FK | `gebruiker` |
| `written_at` | timestamptz |  |  |

### measurement_unit

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `quantity_kind_id` | uuid | FK | `quantity_kind` |
| `code` | text | UK |  |
| `symbol` | text |  |  |
| `name` | text |  |  |

### measurement_unit_coherent_factor

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `unit_id` | uuid | FK | `measurement_unit` |
| `revision` | int |  |  |
| `factor_numerator` | numeric |  |  |
| `factor_denominator` | numeric |  |  |
| `source_reference` | text |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### melding

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `soort` | text |  |  |
| `ernst` | text |  |  |
| `tekst` | text |  |  |
| `batchnummer` | text | leeg |  |
| `lotnummer` | text | leeg |  |
| `hal` | text | leeg |  |
| `voor_rollen` | text[] |  |  |
| `bron_id` | uuid | leeg |  |
| `aangemaakt_op` | timestamptz |  |  |
| `product_id` | uuid | FK leeg | `product` |
| `actor_id` | uuid | FK leeg | `gebruiker` |

### melding_gelezen

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `melding_id` | uuid | PK FK | `melding` |
| `gebruiker_id` | uuid | PK FK | `gebruiker` |
| `gelezen_op` | timestamptz |  |  |

### onderhoud_log

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | bigint | PK |  |
| `soort` | text |  |  |
| `gestart_op` | timestamptz |  |  |
| `klaar_op` | timestamptz |  |  |
| `gelukt` | bool |  |  |
| `bestand` | text | leeg |  |
| `grootte_bytes` | bigint | leeg |  |
| `versie` | text | leeg |  |
| `melding` | text | leeg |  |
| `removed_at` | timestamptz | leeg |  |

### operator

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `naam` | text | UK |  |
| `actief` | bool |  |  |
| `gebruiker_id` | uuid | FK UK leeg | `gebruiker` |
| `ploeg_id` | uuid | FK leeg | `rooster_ploeg` |

### overdracht

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `dag` | date |  |  |
| `ploeg_id` | uuid | FK | `ploeg` |
| `hal` | text | leeg |  |
| `bijzonderheden` | text | leeg |  |
| `aandachtspunten` | text | leeg |  |
| `gebruiker_id` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `geschreven_op` | timestamptz |  |  |

### paper_fallback

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `report_id` | uuid | FK UK | `start_block_report` |
| `reason` | text |  |  |
| `decided_by` | uuid | FK | `gebruiker` |
| `decided_at` | timestamptz |  |  |

### pc

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `naam` | text | UK |  |
| `locatie` | text | leeg |  |
| `actief` | bool |  |  |

### pc_stap

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `pc_id` | uuid | PK FK | `pc` |
| `processtap_id` | uuid | PK FK | `processtap` |

### personnel_qualification

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `user_id` | uuid | FK | `gebruiker` |
| `qualification_code` | text | FK | `qualification` |
| `valid_from` | timestamptz |  |  |
| `valid_until` | timestamptz | leeg |  |
| `revoked_at` | timestamptz | leeg |  |

### physical_asset

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `name` | text |  |  |
| `change_no` | int |  |  |

### planning_code_counter

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `prefix` | text | PK |  |
| `year` | int | PK |  |
| `last_no` | int |  |  |

### ploeg

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `begint` | time |  |  |
| `eindigt` | time |  |  |
| `actief` | bool |  |  |

### processtap

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `volgorde` | int | UK |  |
| `niveau` | text |  |  |
| `is_lot_stap` | bool |  |  |
| `actief` | bool |  |  |
| `soort` | text |  |  |

### product

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `actief` | bool |  |  |
| `batchgewicht_kg` | numeric | leeg |  |

### product_lot_numbering

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `product_id` | uuid | PK FK | `product` |
| `prefix` | text | UK |  |
| `digits` | int |  |  |
| `next_number` | bigint |  |  |
| `change_no` | int |  |  |

### product_stap

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `product_id` | uuid | PK FK | `product` |
| `processtap_id` | uuid | PK FK | `processtap` |
| `plek` | int |  |  |

### production_order

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `product_id` | uuid | FK | `product` |
| `requested_quantity` | numeric |  |  |
| `measurement_unit_id` | uuid | FK | `measurement_unit` |
| `due_at` | timestamptz |  |  |
| `priority` | int |  |  |
| `external_reference` | text | leeg |  |
| `description` | text |  |  |
| `status` | text |  |  |
| `change_no` | int |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |

### production_order_status_history

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `production_order_id` | uuid | FK | `production_order` |
| `change_no` | int |  |  |
| `from_status` | text | leeg |  |
| `to_status` | text |  |  |
| `changed_by` | uuid | FK | `gebruiker` |
| `changed_at` | timestamptz |  |  |
| `reason` | text | leeg |  |

### qualification

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `code` | text | PK |  |
| `description` | text |  |  |

### qualification_issue

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `qualification_id` | uuid | PK FK | `personnel_qualification` |
| `requested_by` | uuid | FK | `gebruiker` |
| `approved_by` | uuid | FK | `gebruiker` |
| `evidence` | text |  |  |
| `issued_at` | timestamptz |  |  |

### qualification_revocation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `qualification_id` | uuid | PK FK | `personnel_qualification` |
| `revoked_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |
| `revoked_at` | timestamptz |  |  |

### quantity_dimension

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `length_exp` | smallint |  |  |
| `mass_exp` | smallint |  |  |
| `time_exp` | smallint |  |  |
| `current_exp` | smallint |  |  |
| `temperature_exp` | smallint |  |  |
| `amount_exp` | smallint |  |  |
| `luminous_exp` | smallint |  |  |

### quantity_kind

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `dimension_id` | uuid | FK | `quantity_dimension` |
| `code` | text | UK |  |
| `name` | text |  |  |
| `value_semantics` | text |  |  |

### recipe_change_impact

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_change_request` |
| `request_id` | uuid | FK | `recipe_change_request` |
| `area` | text |  |  |
| `explanation` | text |  |  |

### recipe_change_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK UK | `master_recipe_version` |
| `baseline_version_id` | uuid | FK leeg | `master_recipe_version` |
| `change_kind` | text |  |  |
| `reason` | text |  |  |
| `impact_description` | text |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### recipe_compatibility_rule

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `master_recipe_version` |
| `other_recipe_version_id` | uuid | FK | `master_recipe_version` |
| `reason` | text |  |  |

### recipe_dependency

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `predecessor_id` | uuid | FK | `recipe_procedural_element` |
| `successor_id` | uuid | FK | `recipe_procedural_element` |

### recipe_direct_lot

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK UK | `master_recipe_version` |

### recipe_duplication_origin

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `recipe_version_id` | uuid | PK FK | `master_recipe_version` |
| `source_version_id` | uuid | FK | `master_recipe_version` |
| `source_change_no` | int |  |  |
| `copied_at` | timestamptz |  |  |
| `copied_by` | uuid | FK | `gebruiker` |

### recipe_equipment_requirement

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `code` | text |  |  |
| `equipment_class_code` | text | FK | `equipment_class` |
| `description` | text |  |  |
| `required_count` | int |  |  |
| `minimum_capacity` | numeric | leeg |  |
| `capacity_unit_id` | uuid | FK leeg | `measurement_unit` |
| `equipment_class_id` | uuid | FK leeg | `equipment_class` |
| `capacity_property_definition_id` | uuid | FK leeg | `equipment_property_definition` |

### recipe_execution_option

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter` |
| `parameter_id` | uuid | FK | `recipe_parameter` |
| `code` | text |  |  |
| `name` | text |  |  |
| `target_value` | numeric | leeg |  |
| `tolerance_lower` | numeric | leeg |  |
| `tolerance_upper` | numeric | leeg |  |
| `process_lower` | numeric | leeg |  |
| `process_upper` | numeric | leeg |  |

### recipe_formula

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK UK | `master_recipe_version` |
| `reference_quantity` | numeric |  |  |
| `reference_unit` | text |  |  |
| `reference_unit_id` | uuid | FK leeg | `measurement_unit` |

### recipe_instruction

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `code` | text |  |  |
| `position` | int |  |  |
| `instruction_text` | text |  |  |
| `confirmation_required` | bool |  |  |

### recipe_instruction_adjustment

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_instruction` |
| `instruction_id` | uuid | FK | `recipe_instruction` |

### recipe_lot_formation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK UK | `recipe_step_binding` |
| `step_binding_id` | uuid | FK | `recipe_step_binding` |

### recipe_lot_material_scale

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter` |
| `material_requirement_id` | uuid | FK | `recipe_material_requirement` |
| `basis` | text |  |  |
| `mass_parameter_id` | uuid | FK leeg | `recipe_parameter` |
| `mass_unit_id` | uuid | FK leeg | `measurement_unit` |
| `reference_mass` | numeric | leeg |  |
| `aggregation` | text | leeg |  |

### recipe_lot_parameter_scale

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter_limit` |
| `parameter_id` | uuid | FK | `recipe_parameter_limit` |
| `category` | text | FK | `recipe_parameter_limit` |
| `basis` | text |  |  |
| `mass_parameter_id` | uuid | FK leeg | `recipe_parameter` |
| `mass_unit_id` | uuid | FK leeg | `measurement_unit` |
| `reference_mass` | numeric | leeg |  |
| `aggregation` | text | leeg |  |

### recipe_lot_rule

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK UK | `master_recipe_version` |
| `nominal_batch_count` | int |  |  |
| `deviation_approval_required` | bool |  |  |
| `deviation_reason_required` | bool |  |  |

### recipe_material_requirement

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `formula_id` | uuid | FK | `recipe_formula` |
| `procedural_element_id` | uuid | FK leeg | `recipe_procedural_element` |
| `material_version_id` | uuid | FK | `material_definition_version` |
| `code` | text |  |  |
| `direction` | text |  |  |
| `quantity` | numeric |  |  |
| `unit` | text |  |  |
| `scaling` | text |  |  |
| `measurement_unit_id` | uuid | FK leeg | `measurement_unit` |

### recipe_parameter

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `code` | text |  |  |
| `name` | text |  |  |
| `data_type` | text |  |  |
| `unit` | text | leeg |  |
| `frequency` | text |  |  |
| `required` | bool |  |  |
| `responsible_activity` | text |  |  |
| `critical` | bool |  |  |
| `measurement_unit_id` | uuid | FK leeg | `measurement_unit` |
| `no_limit_reason` | text | leeg |  |

### recipe_parameter_binding

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter` |
| `parameter_id` | uuid | FK | `recipe_parameter` |
| `veld_id` | uuid | FK | `veld` |
| `veld_processtap_id` | uuid | FK | `processtap` |
| `veld_code` | text |  |  |
| `veld_naam` | text |  |  |
| `veld_soort` | text |  |  |
| `veld_eenheid` | text | leeg |  |
| `veld_decimalen` | smallint | leeg |  |

### recipe_parameter_limit

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter` |
| `parameter_id` | uuid | FK | `recipe_parameter` |
| `data_type` | text | FK | `recipe_parameter` |
| `category` | text |  |  |
| `target_value` | numeric | leeg |  |
| `lower_value` | numeric | leeg |  |
| `upper_value` | numeric | leeg |  |
| `scaling` | text |  |  |

### recipe_personnel_requirement

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `code` | text |  |  |
| `qualification_code` | text | FK | `qualification` |
| `qualification_description` | text |  |  |
| `required_count` | int |  |  |

### recipe_procedural_element

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `parent_id` | uuid | FK leeg | `recipe_procedural_element` |
| `parent_kind` | text | FK leeg | `recipe_procedural_element` |
| `kind` | text |  |  |
| `code` | text |  |  |
| `name` | text |  |  |
| `position` | int |  |  |
| `required` | bool |  |  |

### recipe_release

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `master_recipe_id` | uuid | FK | `master_recipe` |
| `recipe_version_id` | uuid | FK UK | `recipe_review_round` |
| `round_id` | uuid | FK UK | `recipe_review_round` |
| `effective_from` | timestamptz |  |  |
| `released_at` | timestamptz |  |  |
| `released_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |

### recipe_release_withdrawal

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `release_id` | uuid | FK UK | `recipe_release` |
| `withdrawn_at` | timestamptz |  |  |
| `withdrawn_by` | uuid | FK | `gebruiker` |
| `reason` | text |  |  |

### recipe_review_decision

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `round_id` | uuid | FK | `recipe_review_round` |
| `domain` | text |  |  |
| `decision` | text |  |  |
| `reason` | text |  |  |
| `reviewer_id` | uuid | FK | `gebruiker` |
| `decided_at` | timestamptz |  |  |

### recipe_review_round

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `master_recipe_version` |
| `round_no` | int |  |  |
| `change_no` | int |  |  |
| `baseline_version_id` | uuid | FK leeg | `master_recipe_version` |
| `baseline_change_no` | int | leeg |  |
| `matrix_version` | int |  |  |
| `snapshot` | jsonb |  |  |
| `required_reviews` | text[] |  |  |
| `contributors` | uuid[] |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### recipe_scaling_binding

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_scaling_rule` |
| `rule_id` | uuid | FK | `recipe_scaling_rule` |
| `parameter_limit_id` | uuid | FK leeg | `recipe_parameter_limit` |
| `material_requirement_id` | uuid | FK leeg | `recipe_material_requirement` |

### recipe_scaling_expression

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_scaling_rule` |
| `rule_id` | uuid | FK | `recipe_scaling_rule` |
| `grammar_version` | int |  |  |
| `tokens` | jsonb |  |  |

### recipe_scaling_input

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_scaling_rule` |
| `rule_id` | uuid | FK | `recipe_scaling_rule` |
| `code` | text |  |  |
| `source_kind` | text |  |  |
| `parameter_id` | uuid | FK leeg | `recipe_parameter` |
| `equipment_property` | text | FK leeg | `equipment_property_definition` |
| `constant_value` | numeric | leeg |  |
| `unit_id` | uuid | FK | `measurement_unit` |
| `conversion_version_id` | uuid | FK leeg | `unit_conversion_version` |
| `equipment_property_definition_id` | uuid | FK leeg | `equipment_property_definition` |
| `material_requirement_id` | uuid | FK leeg | `recipe_material_requirement` |
| `material_property_kind` | text | leeg |  |

### recipe_scaling_rule

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `master_recipe_version` |
| `code` | text |  |  |
| `description` | text |  |  |
| `rule_kind` | text |  |  |
| `output_unit_id` | uuid | FK | `measurement_unit` |
| `source_reference` | text |  |  |
| `applicability` | text |  |  |

### recipe_specification_link

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_parameter_limit` |
| `parameter_limit_id` | uuid | FK | `recipe_parameter_limit` |
| `code` | text |  |  |
| `description` | text |  |  |

### recipe_step_binding

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `recipe_version_id` | uuid | FK | `recipe_procedural_element` |
| `procedural_element_id` | uuid | FK | `recipe_procedural_element` |
| `element_kind` | text | FK | `recipe_procedural_element` |
| `processtap_id` | uuid | FK | `processtap` |
| `processtap_code` | text |  |  |
| `processtap_naam` | text |  |  |
| `execution_level` | text | leeg |  |

### resource_area_scope

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `area_code` | text | UK |  |
| `hierarchy_id` | uuid | FK UK | `equipment_hierarchy` |
| `hierarchy_level` | text | FK leeg | `equipment_hierarchy` |

### resource_equipment_scope

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `equipment_code` | text | UK |  |
| `equipment_id` | uuid | FK UK | `equipment` |

### rework_order_application

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `order_id` | uuid | PK FK | `herbewerking` |
| `requested_snapshot_id` | uuid | FK | `control_recipe_step` |
| `source_registration_id` | uuid | FK | `stapregistratie` |

### rework_order_check

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `order_id` | uuid | PK FK | `rework_order_application` |
| `boundary` | text | PK |  |
| `registration_id` | uuid | FK leeg | `stapregistratie` |
| `checked_at` | timestamptz |  |  |

### rooster

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `enkel` | bool | UK |  |
| `patroon` | text[] |  |  |

### rooster_ploeg

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `letter` | text |  |  |
| `divisie` | int |  |  |
| `code` | text | UK leeg |  |
| `cyclus_start` | date |  |  |
| `actief` | bool |  |  |

### schema_versie

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `nummer` | int | PK |  |
| `naam` | text |  |  |
| `uitgevoerd_op` | timestamptz |  |  |

### specificatie

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `product_id` | uuid | FK | `product` |
| `processtap_id` | uuid | FK | `processtap` |
| `versie` | int |  |  |
| `status` | text |  |  |
| `opmerking` | text | leeg |  |
| `aangemaakt_door` | uuid | FK leeg | `gebruiker` |
| `aangemaakt_op` | timestamptz |  |  |
| `vastgesteld_door` | uuid | FK leeg | `gebruiker` |
| `vastgesteld_op` | timestamptz | leeg |  |

### specificatie_regel

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `specificatie_id` | uuid | FK | `specificatie` |
| `veld_id` | uuid | FK | `veld` |
| `grens_min` | numeric | leeg |  |
| `grens_max` | numeric | leeg |  |

### stap_grondstof

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `processtap_id` | uuid | FK | `processtap` |
| `grondstof_id` | uuid | FK | `grondstof` |
| `verplicht` | bool |  |  |
| `actief` | bool |  |  |

### stapplanning

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `dag` | date |  |  |
| `processtap_id` | uuid | FK | `processtap` |
| `batch_id` | uuid | FK leeg | `batch` |
| `lot_id` | uuid | FK leeg | `lot` |
| `voorstel_id` | uuid | FK leeg | `lot_voorstel` |
| `volgorde` | int |  |  |
| `opmerking` | text | leeg |  |
| `aangemaakt_door` | uuid | FK | `gebruiker` |
| `aangemaakt_op` | timestamptz |  |  |

### stapregistratie

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `processtap_id` | uuid | FK | `processtap` |
| `batch_id` | uuid | FK leeg | `batch` |
| `lot_id` | uuid | FK leeg | `lot` |
| `poging` | int |  |  |
| `herbewerking_start` | bool |  |  |
| `reden` | text | leeg |  |
| `pc_id` | uuid | FK | `pc` |
| `operator_id` | uuid | FK | `operator` |
| `gestart_op` | timestamptz |  |  |
| `afgerond_op` | timestamptz | leeg |  |
| `status` | text |  |  |
| `gestart_ontvangen_op` | timestamptz | leeg |  |
| `afgerond_ontvangen_op` | timestamptz | leeg |  |
| `product_id` | uuid | FK leeg | `product` |
| `afgerond_door` | uuid | FK leeg | `operator` |
| `afgerond_pc_id` | uuid | FK leeg | `pc` |
| `nageleverd_door` | uuid | FK leeg | `gebruiker` |
| `nageleverd_reden` | text | leeg |  |
| `nageleverd_op` | timestamptz | leeg |  |
| `control_recipe_step_id` | uuid | FK leeg | `control_recipe_step` |
| `procedural_element_id` | uuid | FK leeg | `recipe_procedural_element` |

### start_block_report

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `batch_id` | uuid | FK | `batch` |
| `processtap_id` | uuid | FK | `processtap` |
| `reason_code` | text |  |  |
| `configuration_block` | bool |  |  |
| `detail` | text | leeg |  |
| `reported_by` | uuid | FK | `gebruiker` |
| `reported_at` | timestamptz |  |  |
| `pc_id` | uuid | FK leeg | `pc` |

### start_request_outcome

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `actor_id` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK | `operator` |
| `pc_id` | uuid | FK | `pc` |
| `request_payload` | jsonb |  |  |
| `registration_id` | uuid | FK UK leeg | `stapregistratie` |
| `case_id` | uuid | FK UK leeg | `execution_input_case` |
| `reason_code` | text | leeg |  |
| `recorded_at` | timestamptz |  |  |

### start_request_test_workstation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `pc_id` | uuid | PK FK | `pc` |

### stilstand

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `processtap_id` | uuid | FK | `processtap` |
| `oorzaak_id` | uuid | FK | `stilstand_oorzaak` |
| `toelichting` | text | leeg |  |
| `begin_op` | timestamptz |  |  |
| `eind_op` | timestamptz | leeg |  |
| `pc_id` | uuid | FK leeg | `pc` |
| `operator_id` | uuid | FK leeg | `operator` |
| `gemeld_door` | uuid | FK | `gebruiker` |
| `beeindigd_door` | uuid | FK leeg | `operator` |
| `eind_notitie` | text | leeg |  |
| `equipment_id` | uuid | FK leeg | `equipment` |

### stilstand_oorzaak

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `categorie` | text |  |  |
| `actief` | bool |  |  |

### terugmelding

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `gemeld_op` | timestamptz |  |  |
| `gebruiker_id` | uuid | FK | `gebruiker` |
| `operator_id` | uuid | FK leeg | `operator` |
| `pc_id` | uuid | FK leeg | `pc` |
| `stapcode` | text | leeg |  |
| `scherm` | text | leeg |  |
| `tekst` | text |  |  |
| `status` | text |  |  |
| `afgehandeld_door` | uuid | FK leeg | `gebruiker` |
| `afgehandeld_op` | timestamptz | leeg |  |
| `notitie` | text | leeg |  |

### unit_conversion

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `quantity_kind_id` | uuid | FK | `quantity_kind` |
| `from_unit_id` | uuid | FK | `measurement_unit` |
| `to_unit_id` | uuid | FK | `measurement_unit` |

### unit_conversion_version

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `conversion_id` | uuid | FK | `unit_conversion` |
| `quantity_kind_id` | uuid | FK | `unit_conversion` |
| `value_semantics` | text | FK | `quantity_kind` |
| `revision` | int |  |  |
| `factor_numerator` | numeric |  |  |
| `factor_denominator` | numeric |  |  |
| `additive_offset` | numeric |  |  |
| `source_reference` | text |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `created_at` | timestamptz |  |  |

### veld

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `processtap_id` | uuid | FK | `processtap` |
| `code` | text | UK |  |
| `naam` | text |  |  |
| `soort` | text |  |  |
| `eenheid` | text | leeg |  |
| `grens_min` | numeric | leeg |  |
| `grens_max` | numeric | leeg |  |
| `tolerantie` | numeric | leeg |  |
| `tolerantie_soort` | text |  |  |
| `volgnummer` | int |  |  |
| `verplicht` | bool |  |  |
| `actief` | bool |  |  |
| `op_certificaat` | bool |  |  |
| `decimalen` | smallint | leeg |  |
| `gemeten_door` | text |  |  |
| `measurement_purpose` | text |  |  |

### veld_product

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `veld_id` | uuid | PK FK | `veld` |
| `product_id` | uuid | PK FK | `product` |
| `grens_min` | numeric | leeg |  |
| `grens_max` | numeric | leeg |  |
| `tolerantie` | numeric | leeg |  |
| `tolerantie_soort` | text |  |  |

### waarde

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `stapregistratie_id` | uuid | FK | `stapregistratie` |
| `veld_id` | uuid | FK | `veld` |
| `setting` | numeric | leeg |  |
| `gemeten` | numeric |  |  |
| `grens_min` | numeric | leeg |  |
| `grens_max` | numeric | leeg |  |
| `tolerantie` | numeric | leeg |  |
| `tolerantie_soort` | text | leeg |  |
| `markering` | text |  |  |
| `vervangt_waarde_id` | uuid | FK UK leeg | `waarde` |
| `correctie_reden` | text | leeg |  |
| `ingevoerd_door` | uuid | FK leeg | `operator` |
| `gecorrigeerd_door` | uuid | FK leeg | `gebruiker` |
| `ingevoerd_op` | timestamptz |  |  |
| `ontvangen_op` | timestamptz | leeg |  |
| `specificatie_id` | uuid | FK leeg | `specificatie` |

### work_release_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `requested_by` | uuid | FK | `gebruiker` |
| `requested_at` | timestamptz |  |  |
| `rush` | bool |  |  |
| `reason` | text | leeg |  |
| `valid_until` | timestamptz | leeg |  |
| `job_order_ids` | uuid[] |  |  |

### work_release_request_item

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `request_id` | uuid | PK FK | `work_release_request` |
| `job_order_id` | uuid | PK FK | `job_order` |
| `outcome` | text |  |  |
| `blockers` | text[] |  |  |
| `dispatch_id` | uuid | FK UK leeg | `job_dispatch` |

### work_request

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `production_order_id` | uuid | FK | `production_order` |
| `hierarchy_id` | uuid | FK | `equipment_hierarchy` |
| `hierarchy_level` | text | FK | `equipment_hierarchy` |
| `norm_recipe_release_id` | uuid | FK | `recipe_release` |
| `nominal_batch_count` | int | leeg |  |
| `deviation_reason` | text | leeg |  |
| `description` | text |  |  |
| `status` | text |  |  |
| `lot_id` | uuid | FK UK leeg | `lot` |
| `change_no` | int |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |
| `production_mode` | text |  |  |

### work_request_lot_activation

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `work_request_id` | uuid | PK FK | `work_request` |
| `original_release_id` | uuid | FK | `recipe_release` |
| `selected_release_id` | uuid | FK | `recipe_release` |
| `activated_by` | uuid | FK | `gebruiker` |
| `activated_at` | timestamptz |  |  |

### work_request_status_history

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `work_request_id` | uuid | FK | `work_request` |
| `change_no` | int |  |  |
| `from_status` | text | leeg |  |
| `to_status` | text |  |  |
| `changed_by` | uuid | FK | `gebruiker` |
| `changed_at` | timestamptz |  |  |
| `reason` | text | leeg |  |

### work_schedule

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `code` | text | UK |  |
| `hierarchy_id` | uuid | FK | `equipment_hierarchy` |
| `hierarchy_level` | text | FK | `equipment_hierarchy` |
| `period_from` | timestamptz |  |  |
| `period_until` | timestamptz |  |  |
| `revision` | int |  |  |
| `supersedes_id` | uuid | FK leeg | `work_schedule` |
| `description` | text |  |  |
| `status` | text |  |  |
| `change_no` | int |  |  |
| `created_at` | timestamptz |  |  |
| `created_by` | uuid | FK | `gebruiker` |

### work_schedule_status_history

| Kolom | Type | | Verwijst naar |
| --- | --- | --- | --- |
| `id` | uuid | PK |  |
| `work_schedule_id` | uuid | FK | `work_schedule` |
| `change_no` | int |  |  |
| `from_status` | text | leeg |  |
| `to_status` | text |  |  |
| `changed_by` | uuid | FK | `gebruiker` |
| `changed_at` | timestamptz |  |  |
| `reason` | text | leeg |  |
