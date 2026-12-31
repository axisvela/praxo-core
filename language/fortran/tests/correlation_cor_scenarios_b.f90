module correlation_cor_scenarios_b
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_json, only: corr_field, corr_canonical, corr_quote
  use praxo_correlation_transitions
  use praxo_correlation_profile
  use praxo_correlation_context
  use praxo_correlation_refs
  use praxo_correlation_observation
  use praxo_correlation_envelope
  use praxo_correlation_mapping_products
  use praxo_correlation_mapping_world
  use correlation_cor_util
  implicit none
  private
  public :: scenario_duplicate_events, scenario_kelivela_cancel
  public :: scenario_cross_language_model, scenario_sampling_unknown
  public :: scenario_otlp_payload, scenario_missing_context
  public :: scenario_identity_separation, scenario_epoch_change
contains
  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(32) :: buffer
    write(buffer, '(i0)') value
    text = trim(buffer)
  end function

  subroutine scenario_duplicate_events(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: snap, tmp, link, ref_value, dup_links, dup_refs, after_late
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    link = '{"type":"observes","target":{"source":"kelivela","type":"receipt","id":"r-1"}}'
    ref_value = '{"source":"ontovela","type":"assertion","id":"a-1"}'
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(snap, link, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_causal_link(snap, link, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, ref_value, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_domain_ref(snap, ref_value, .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    dup_links = int_text(links_count(snap))
    dup_refs = int_text(domain_refs_count(snap))
    call correlation_add_causal_link(snap, &
      '{"type":"observes","target":{"source":"ontovela","type":"assertion","id":"a-late"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    after_late = int_text(links_count(snap))
    result_json = '{"duplicateLinks":'//dup_links//',"duplicateRefs":'//dup_refs// &
      ',"afterLateLink":'//after_late//'}'
  end subroutine

  subroutine scenario_kelivela_cancel(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: mapped
    type(json_document) :: doc
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_ontovela_effect(&
      '{"effectId":"effect-1","stateKind":"inferred","effectCertainty":"unknown",'// &
      '"evidenceRef":{"source":"kelivela","type":"receipt","id":"rcpt-1"},'// &
      '"cancelRequested":true,"cleanupConfirmed":false}', mapped, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(mapped, doc)
    result_json = '{"stateKind":'//corr_quote(field_str(doc, 1, 'stateKind'))// &
      ',"effectType":'//corr_quote(field_str(doc, &
      corr_field(doc, 1, 'effectRef'), 'type'))// &
      ',"reportedStopped":'//bool_json(field_exists(doc, 1, 'cleanupConfirmed'))//'}'
  end subroutine

  subroutine scenario_cross_language_model(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: first, second, p1, p2
    logical :: canonical_same, projection_same
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_validate('{"runId":"run-1","rootRunId":"run-1","sessionId":"s-1"}', &
      .false., first, error)
    if (error%failed()) error stop 11
    call correlation_validate('{"sessionId":"s-1","rootRunId":"run-1","runId":"run-1"}', &
      .false., second, error)
    if (error%failed()) error stop 11
    canonical_same = same_string(first, second)
    call correlation_project('{"runId":"run-1","rootRunId":"run-1","sessionId":"s-1"}', &
      .false., .false., p1, error)
    if (error%failed()) error stop 11
    call correlation_project('{"sessionId":"s-1","rootRunId":"run-1","runId":"run-1"}', &
      .false., .false., p2, error)
    if (error%failed()) error stop 11
    projection_same = same_string(p1, p2)
    result_json = '{"canonicalStable":'//bool_json(canonical_same)// &
      ',"projectionStable":'//bool_json(projection_same)// &
      ',"nativeParityClaimed":false}'
  end subroutine

  subroutine scenario_sampling_unknown(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: unsampled, sampled_json, retry_json
    type(json_document) :: doc1, doc2, doc3
    logical :: valid_trace, unsampled_flag, sampled_flag, retry_allow
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_decode_observation(&
      '{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"}', &
      unsampled, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(unsampled, doc1)
    valid_trace = same_string(field_str(doc1, 1, 'traceId'), &
      '0123456789abcdef0123456789abcdef')
    unsampled_flag = json_kind(doc1, corr_field(doc1, 1, 'sampled')) == 'T'
    call correlation_decode_observation(&
      '{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}', &
      sampled_json, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(sampled_json, doc2)
    sampled_flag = json_kind(doc2, corr_field(doc2, 1, 'sampled')) == 'T'
    call correlation_authorize_retry('{"effectCertainty":"unknown"}', retry_json, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(retry_json, doc3)
    retry_allow = json_kind(doc3, corr_field(doc3, 1, 'allowRetry')) == 'T'
    result_json = '{"unsampledTraceValid":'//bool_json(valid_trace)// &
      ',"sampled":['//bool_json(unsampled_flag)//','//bool_json(sampled_flag)//'],'// &
      '"unknownRetryAllow":'//bool_json(retry_allow)//'}'
  end subroutine

  subroutine scenario_otlp_payload(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    result_json = '{"status":"not-run-in-core-model",'// &
      '"requires":"adapter lifecycle OTLP collector harness"}'
  end subroutine

  subroutine scenario_missing_context(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: observation, worker, payload_json
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_decode_observation('{}', observation, error)
    observation = error_code_text(error)
    call reset_error(error)
    payload_json = corr_quote(&
      '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}')
    call correlation_decode_worker(payload_json, worker, error)
    worker = error_code_text(error)
    result_json = '{"observation":'//corr_quote(observation)//',"worker":'// &
      corr_quote(worker)//'}'
  end subroutine

  subroutine scenario_identity_separation(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: first, second, id1, id2, issuer1, issuer2
    type(json_document) :: doc
    logical :: distinct
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_eidovela_context(&
      '{"issuer":"https://idp-a.example","namespace":"ns-a",'// &
      '"subjectRef":{"id":"agent-1"}}', '"v3"', first, error)
    if (error%failed()) error stop 11
    call correlation_map_eidovela_context(&
      '{"issuer":"https://idp-b.example","namespace":"ns-b",'// &
      '"subjectRef":{"id":"agent-1"}}', '"v3"', second, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(first, doc)
    issuer1 = field_str(doc, 1, 'issuer')
    id1 = field_str(doc, corr_field(doc, 1, 'principalRef'), 'id')
    call corr_parse_or_stop(second, doc)
    issuer2 = field_str(doc, 1, 'issuer')
    id2 = field_str(doc, corr_field(doc, 1, 'principalRef'), 'id')
    distinct = .not. same_string(id1, id2)
    result_json = '{"distinct":'//bool_json(distinct)//',"issuers":['// &
      corr_quote(issuer1)//','//corr_quote(issuer2)//']}'
  end subroutine

  subroutine scenario_epoch_change(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: first, second, snap, action, t1, t2
    type(json_document) :: doc
    integer :: distinct_value
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_map_ref('"nomivela"', '"registryAgent"', &
      '{"id":"agent-1","version":"epoch-1"}', .false., first, error)
    if (error%failed()) error stop 11
    call correlation_map_ref('"nomivela"', '"registryAgent"', &
      '{"id":"agent-1","version":"epoch-2"}', .false., second, error)
    if (error%failed()) error stop 11
    distinct_value = 1
    if (same_string(first, second)) distinct_value = 0
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_start_action(snap, '"action-1"', action, error)
    if (error%failed()) error stop 11
    call correlation_start_attempt(action, '"att-1"', t1, error)
    if (error%failed()) error stop 11
    call correlation_start_attempt(t1, '"att-2"', t2, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(t1, doc)
    result_json = '{"distinctEpochRefs":'//int_text(distinct_value)// &
      ',"attempts":['//corr_quote(field_str(doc, 1, 'attemptId'))//','
    call corr_parse_or_stop(t2, doc)
    result_json = result_json//corr_quote(field_str(doc, 1, 'attemptId'))//']}'
  end subroutine
end module correlation_cor_scenarios_b
