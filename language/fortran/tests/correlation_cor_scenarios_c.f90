module correlation_cor_scenarios_c
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_json, only: corr_field, corr_canonical, corr_quote
  use praxo_correlation_transitions
  use praxo_correlation_refs
  use praxo_correlation_observation
  use praxo_correlation_mapping_products
  use praxo_correlation_mapping_world
  use praxo_correlation_mapping_records
  use correlation_cor_util
  implicit none
  private
  public :: scenario_nomivela_evidence, scenario_eidovela_profiles
  public :: scenario_ontovela_twin_agent, scenario_bitemporal_versions
  public :: scenario_approval_state_change, scenario_state_kind_effect
  public :: scenario_world_ingest, scenario_trace_vs_world
contains
  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(32) :: buffer
    write(buffer, '(i0)') value
    text = trim(buffer)
  end function

  subroutine scenario_nomivela_evidence(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: one, two, snap, tmp
    integer :: distinct, redelivery
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_nomivela_evidence(&
      '{"source":"registry-a","correlationId":"c-1"}', one, error)
    if (error%failed()) error stop 11
    call correlation_map_nomivela_evidence(&
      '{"source":"registry-b","correlationId":"c-1"}', two, error)
    if (error%failed()) error stop 11
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_domain_ref(snap, one, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, two, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    distinct = domain_refs_count(snap)
    call correlation_add_domain_ref(snap, one, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    redelivery = domain_refs_count(snap) - 1
    result_json = '{"distinctFacts":'//int_text(distinct)// &
      ',"redeliveryCount":'//int_text(redelivery)//'}'
  end subroutine

  subroutine scenario_eidovela_profiles(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: v3, v2, rejected
    type(json_document) :: doc3, doc2
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_eidovela_context(&
      '{"issuer":"idp","namespace":"ns-1","subjectRef":{"id":"user-1"}}', &
      '"v3"', v3, error)
    if (error%failed()) error stop 11
    call correlation_map_eidovela_context(&
      '{"issuer":"idp","subjectRef":{"id":"user-1"},"tenant_id":"legacy"}', &
      '"v2"', v2, error)
    if (error%failed()) error stop 11
    call correlation_map_eidovela_context(&
      '{"issuer":"idp","namespace":"ns-1","tenant_id":"legacy",'// &
      '"subjectRef":{"id":"user-1"}}', '"v3"', rejected, error)
    rejected = error_code_text(error)
    call corr_parse_or_stop(v3, doc3)
    call corr_parse_or_stop(v2, doc2)
    result_json = '{"v3Namespace":'//corr_quote(field_str(doc3, 1, 'namespace'))// &
      ',"v2Namespace":'//field_child(doc2, 1, 'namespace')// &
      ',"v2RawTenant":'//corr_quote(field_str(doc2, 1, 'rawTenantClaim'))// &
      ',"v3LegacyRejected":'//corr_quote(rejected)//'}'
  end subroutine

  subroutine scenario_ontovela_twin_agent(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: twin, agent, observed
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_ref('"ontovela"', '"twin"', '{"id":"agent-1"}', &
      .false., twin, error)
    if (error%failed()) error stop 11
    call correlation_map_ref('"nomivela"', '"registryAgent"', '{"id":"agent-1"}', &
      .false., agent, error)
    if (error%failed()) error stop 11
    call correlation_map_ontovela_assertion(&
      '{"id":"assert-1","source":"unverified","stateKind":"observed",'// &
      '"sourceVerified":false,"sourceClass":"independent-observer",'// &
      '"evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}', &
      observed, error)
    observed = error_code_text(error)
    result_json = '{"refsDistinct":'//bool_json(.not. same_string(twin, agent))// &
      ',"unauthorizedObserved":'//corr_quote(observed)//'}'
  end subroutine

  subroutine scenario_bitemporal_versions(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: snap, tmp
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_domain_ref(snap, &
      '{"source":"aegivela","type":"policyDecision","id":"dec-1","version":"1"}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, &
      '{"source":"aegivela","type":"policyDecision","id":"dec-1","version":"2"}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    if (error%failed()) error stop 11
    result_json = '{"distinctVersions":'//int_text(domain_refs_count(snap))// &
      ',"versions":'//ref_versions_array(snap)//'}'
  end subroutine

  subroutine scenario_approval_state_change(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: snap, tmp, stale
    type(json_document) :: doc
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(snap, &
      '{"type":"approved-by","target":{"source":"symbivela","type":"approval","id":"appr-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_map_ontovela_assertion(&
      '{"id":"assert-1","source":"sensor","stateKind":"observed",'// &
      '"basisStatus":"stale","sourceVerified":true,'// &
      '"sourceClass":"independent-observer",'// &
      '"evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}', stale, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(snap, &
      '{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-2"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call corr_parse_or_stop(stale, doc)
    result_json = '{"basisStatus":'//corr_quote(field_str(doc, 1, 'basisStatus'))// &
      ',"linkTypes":'//link_types_array(snap)//'}'
  end subroutine

  subroutine scenario_state_kind_effect(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: mapped, retry_json
    type(json_document) :: doc, retry_doc
    logical :: retry_allow
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_ontovela_effect(&
      '{"effectId":"effect-1","stateKind":"simulated",'// &
      '"evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}', mapped, error)
    if (error%failed()) error stop 11
    call correlation_authorize_retry('{"effectCertainty":"unknown"}', retry_json, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(mapped, doc)
    call corr_parse_or_stop(retry_json, retry_doc)
    retry_allow = json_kind(retry_doc, corr_field(retry_doc, 1, 'allowRetry')) == 'T'
    result_json = '{"stateKind":'//corr_quote(field_str(doc, 1, 'stateKind'))// &
      ',"effectType":'//corr_quote(field_str(doc, &
      corr_field(doc, 1, 'effectRef'), 'type'))// &
      ',"unknownRetryAllow":'//bool_json(retry_allow)//'}'
  end subroutine

  subroutine scenario_world_ingest(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: mapped, snap, tmp, effect_ref
    type(json_document) :: doc
    integer :: effects
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_ontovela_effect(&
      '{"effectId":"effect-1","stateKind":"reported",'// &
      '"evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}', mapped, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(mapped, doc)
    effect_ref = field_child(doc, 1, 'effectRef')
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_domain_ref(snap, effect_ref, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, effect_ref, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    effects = domain_refs_count(snap)
    call correlation_add_domain_ref(snap, &
      '{"source":"ontovela","type":"assertion","id":"effect:effect-1"}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, &
      '{"source":"ontovela","type":"assertion","id":"effect:effect-1:alt"}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    result_json = '{"sameEffectCount":'//int_text(effects)// &
      ',"assertionCount":'//int_text(domain_refs_count(snap) - effects)//'}'
  end subroutine

  subroutine scenario_trace_vs_world(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: decoded, envelope, causation_type
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_decode_observation(&
      '{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}', &
      decoded, error)
    if (error%failed()) error stop 11
    call correlation_map_harmovela_envelope(&
      '{"id":"env-1","source":"symbivela","causation_id":"env-0",'// &
      '"correlation_id":"corr-1"}', envelope, error)
    if (error%failed()) error stop 11
    causation_type = link_type_first(envelope)
    result_json = '{"traceLinks":'//int_text(links_count(decoded))// &
      ',"causationLinks":'//int_text(links_count(envelope))// &
      ',"causationType":'//corr_quote(causation_type)//'}'
  end subroutine

  function link_type_first(source_json) result(text)
    character(*), intent(in) :: source_json
    character(:), allocatable :: text
    type(json_document) :: doc
    integer :: node, field
    integer, allocatable :: children(:)
    text = ''
    call corr_parse_or_stop(source_json, doc)
    node = corr_field(doc, 1, 'causalLinks')
    if (node == 0) return
    children = json_children(doc, node)
    if (size(children) == 0) return
    field = corr_field(doc, children(1), 'type')
    text = json_text(doc, field)
  end function
end module correlation_cor_scenarios_c
