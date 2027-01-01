module correlation_cor_scenarios_a
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_json, only: corr_field, corr_canonical, corr_quote
  use praxo_correlation_transitions
  use praxo_correlation_profile
  use praxo_correlation_refs
  use praxo_correlation_context
  use praxo_correlation_observation
  use praxo_correlation_envelope
  use praxo_correlation_mapping_products
  use praxo_correlation_mapping_records
  use praxo_correlation_mapping_world
  use correlation_cor_util
  implicit none
  private
  public :: scenario_concurrent_runs, scenario_same_action, scenario_delegation_fan_in
  public :: scenario_worker_retry_resume, scenario_human_vs_policy, scenario_effect_unknown
  public :: scenario_otel_off, scenario_forged_identity
contains
  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(32) :: buffer
    write(buffer, '(i0)') value
    text = trim(buffer)
  end function

  subroutine scenario_concurrent_runs(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    integer, allocatable :: rows(:)
    integer :: i, j
    character(:), allocatable :: row_json, snap, action, attempt, out, run_id, session_id
    character(:), allocatable :: action_id, attempt_id, runs, actions, attempts, sessions
    character(len=256) :: run_vals(16), attempt_vals(16)
    type(json_document) :: doc
    logical :: distinct
    runs = '['; actions = '['; attempts = '['; sessions = '['
    distinct = .true.
    rows = json_children(input_doc, corr_field(input_doc, input_node, 'runs'))
    do i = 1, size(rows)
      row_json = corr_canonical(input_doc, rows(i))
      call corr_parse_or_stop(row_json, doc)
      run_id = field_str(doc, 1, 'id')
      session_id = field_str(doc, 1, 'session')
      action_id = field_str(doc, 1, 'action')
      attempt_id = field_str(doc, 1, 'attempt')
      call correlation_start_run('null', corr_quote(run_id), corr_quote(session_id), &
        'null', snap, error)
      if (error%failed()) error stop 11
      call correlation_start_action(snap, corr_quote(action_id), action, error)
      if (error%failed()) error stop 11
      call correlation_start_attempt(action, corr_quote(attempt_id), attempt, error)
      if (error%failed()) error stop 11
      call corr_parse_or_stop(attempt, doc)
      run_vals(i) = field_str(doc, 1, 'runId')
      attempt_vals(i) = field_str(doc, 1, 'attemptId')
      do j = 1, i - 1
        if (same_string(trim(run_vals(i)), trim(run_vals(j)))) distinct = .false.
        if (same_string(trim(attempt_vals(i)), trim(attempt_vals(j)))) distinct = .false.
      end do
    end do
    do i = 1, size(rows)
      if (i > 1) then
        runs = runs//','; actions = actions//','
        attempts = attempts//','; sessions = sessions//','
      end if
      runs = runs//corr_quote(trim(run_vals(i)))
      attempts = attempts//corr_quote(trim(attempt_vals(i)))
      row_json = corr_canonical(input_doc, rows(i))
      call corr_parse_or_stop(row_json, doc)
      actions = actions//corr_quote(field_str(doc, 1, 'action'))
      sessions = sessions//corr_quote(field_str(doc, 1, 'session'))
    end do
    runs = runs//']'; actions = actions//']'
    attempts = attempts//']'; sessions = sessions//']'
    out = '{"runIds":'//runs//',"actionIds":'//actions//',"attemptIds":'//attempts// &
      ',"sessions":'//sessions//',"distinct":'//bool_json(distinct)//'}'
    result_json = out
  end subroutine

  subroutine scenario_same_action(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: snap, action, first, second, out, tmp
    type(json_document) :: doc
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_start_action(snap, '"action-1"', action, error)
    if (error%failed()) error stop 11
    call correlation_start_attempt(action, '"att-1"', first, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(first, &
      '{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    first = tmp
    call correlation_start_attempt(first, '"att-2"', second, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(second, &
      '{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-2"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    second = tmp
    call corr_parse_or_stop(first, doc)
    out = '{"actionId":'//corr_quote(field_str(doc, 1, 'actionId'))// &
      ',"attemptIds":['//corr_quote(field_str(doc, 1, 'attemptId'))//','
    call corr_parse_or_stop(second, doc)
    out = out//corr_quote(field_str(doc, 1, 'attemptId'))//'],"evaluationIds":'// &
      link_target_ids_array(second)//'}'
    result_json = out
  end subroutine

  subroutine corr_add_link_run(snapshot, target_id, result, error)
    character(*), intent(in) :: snapshot, target_id
    character(:), allocatable, intent(out) :: result
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: link
    link = '{"type":"links-run","target":{"source":"praxo-core","type":"run","id":'// &
      corr_quote(target_id)//'}}'
    call correlation_add_causal_link(snapshot, link, .false., result, error)
  end subroutine

  subroutine scenario_delegation_fan_in(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    integer, allocatable :: children(:)
    integer :: i
    character(:), allocatable :: root, child, joined, joined2, out, child_id, parents, roots
    type(json_document) :: doc
    root = field_str(input_doc, input_node, 'root')
    call correlation_start_run('null', corr_quote(root), 'null', 'null', joined, error)
    if (error%failed()) error stop 11
    parents = '['; roots = '['
    children = json_children(input_doc, corr_field(input_doc, input_node, 'children'))
    do i = 1, size(children)
      child_id = json_text(input_doc, children(i))
      call correlation_start_run(joined, corr_quote(child_id), 'null', 'null', child, error)
      if (error%failed()) error stop 11
      call corr_parse_or_stop(child, doc)
      if (i > 1) then
        parents = parents//','; roots = roots//','
      end if
      parents = parents//corr_quote(field_str(doc, 1, 'parentRunId'))
      roots = roots//corr_quote(field_str(doc, 1, 'rootRunId'))
    end do
    parents = parents//']'; roots = roots//']'
    do i = 1, size(children)
      child_id = json_text(input_doc, children(i))
      call corr_add_link_run(joined, child_id, joined2, error)
      if (error%failed()) error stop 11
      joined = joined2
    end do
    out = '{"parentRunIds":'//parents//',"rootRunIds":'//roots// &
      ',"joinTargets":'//link_target_ids_array(joined)//'}'
    result_json = out
  end subroutine

  subroutine scenario_worker_retry_resume(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: parent, payload, adopted, action, attempt, resumed, out
    type(json_document) :: doc
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_validate(&
      '{"runId":"run-parent","rootRunId":"run-parent","sessionId":"sess-1",'// &
      '"scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},'// &
      '"attemptId":"attempt-old"}', .false., parent, error)
    if (error%failed()) error stop 11
    call correlation_encode_worker(parent, payload, error)
    if (error%failed()) error stop 11
    call correlation_adopt_worker_context(payload, '"run-worker"', 'null', 'null', &
      adopted, error)
    if (error%failed()) error stop 11
    call correlation_start_action(adopted, '"action-worker"', action, error)
    if (error%failed()) error stop 11
    call correlation_start_attempt(action, '"att-worker"', attempt, error)
    if (error%failed()) error stop 11
    call correlation_resume_run(attempt, '"run-worker-resumed"', &
      '{"source":"store","type":"checkpoint","id":"ckpt-w"}', '"resume-of"', 'null', &
      resumed, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(adopted, doc)
    out = '{"localRun":'//corr_quote(field_str(doc, 1, 'runId'))// &
      ',"localRoot":'//corr_quote(field_str(doc, 1, 'rootRunId'))// &
      ',"attemptIdPreserved":'//bool_json(field_exists(doc, 1, 'attemptId'))// &
      ',"linkTypes":'//link_types_array(adopted)
    call corr_parse_or_stop(resumed, doc)
    out = out//',"resumedRun":'//corr_quote(field_str(doc, 1, 'runId'))// &
      ',"resumedTypes":'//link_types_array(resumed)// &
      ',"oldAttemptVisible":'//bool_json(field_exists(doc, 1, 'attemptId'))//'}'
    result_json = out
  end subroutine

  function target_types_array(source_json) result(output)
    character(*), intent(in) :: source_json
    character(:), allocatable :: output
    type(json_document) :: doc
    integer :: node, i, target, field
    integer, allocatable :: children(:)
    call corr_parse_or_stop(source_json, doc)
    output = '['
    node = corr_field(doc, 1, 'causalLinks')
    if (node > 0) then
      children = json_children(doc, node)
      do i = 1, size(children)
        if (i > 1) output = output//','
        target = corr_field(doc, children(i), 'target')
        field = corr_field(doc, target, 'type')
        output = output//corr_quote(json_text(doc, field))
      end do
    end if
    output = output//']'
  end function

  subroutine scenario_human_vs_policy(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: snap, tmp
    integer :: i
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(snap, &
      '{"type":"authorized-by","target":{"source":"aegivela","type":"policyDecision","id":"dec-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_causal_link(snap, &
      '{"type":"approved-by","target":{"source":"symbivela","type":"approval","id":"appr-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    call correlation_add_causal_link(snap, &
      '{"type":"human-decided-by","target":{"source":"symbivela","type":"humanDecision","id":"hd-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    result_json = '{"linkTypes":'//link_types_array(snap)// &
      ',"targetTypes":'//target_types_array(snap)//'}'
    if (.false.) i = 0
  end subroutine

  subroutine scenario_effect_unknown(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: unknown, reconciled, committed
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_authorize_retry('{"effectCertainty":"unknown"}', unknown, error)
    if (error%failed()) error stop 11
    call correlation_authorize_retry(&
      '{"effectCertainty":"unknown","reconciled":true,"effectConfirmedAbsent":true}', &
      reconciled, error)
    if (error%failed()) error stop 11
    call correlation_authorize_retry('{"effectCertainty":"committed"}', committed, error)
    if (error%failed()) error stop 11
    result_json = '{"unknown":'//unknown//',"reconciled":'//reconciled// &
      ',"committed":'//committed//'}'
  end subroutine

  subroutine scenario_otel_off(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: missing, snap, tmp
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_decode_observation('{"baggage":"tenant=secret"}', missing, error)
    missing = error_code_text(error)
    call reset_error(error)
    call correlation_start_run('null', '"run-1"', 'null', 'null', snap, error)
    if (error%failed()) error stop 11
    call correlation_add_causal_link(snap, &
      '{"type":"observes","target":{"source":"kelivela","type":"receipt","id":"r-1"}}', &
      .false., tmp, error)
    if (error%failed()) error stop 11
    snap = tmp
    result_json = '{"missingTrace":'//corr_quote(missing)//',"linkCount":'// &
      int_text(links_count(snap))//',"observationRequired":false}'
  end subroutine

  subroutine scenario_forged_identity(input_doc, input_node, result_json)
    type(json_document), intent(in) :: input_doc
    integer, intent(in) :: input_node
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error) :: error
    character(:), allocatable :: unknown, forged, ref_result, decoded
    type(json_document) :: doc
    logical :: verified
    if (.false.) write(*,*) input_doc%nodes(1)%parent, input_node
    call correlation_validate('{"runId":"run-1","tenantId":"forged"}', .false., &
      unknown, error)
    unknown = error_code_text(error)
    call reset_error(error)
    call correlation_decode_observation(&
      '{"traceparent":"00-00000000000000000000000000000000-1111111111111111-01"}', &
      forged, error)
    forged = error_code_text(error)
    call reset_error(error)
    call correlation_validate_ref(&
      '{"source":"host","type":"scope","id":"scope-1","verified":true}', .true., &
      ref_result, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(ref_result, doc)
    verified = json_kind(doc, corr_field(doc, 1, 'verified')) == 'T'
    call correlation_decode_observation(&
      '{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",'// &
      '"baggage":"tenant=forged"}', decoded, error)
    if (error%failed()) error stop 11
    call corr_parse_or_stop(decoded, doc)
    result_json = '{"unknownField":'//corr_quote(unknown)//',"forgedTrace":'// &
      corr_quote(forged)//',"verified":'//bool_json(verified)// &
      ',"baggageDropped":'//bool_json(.not. field_exists(doc, 1, 'baggage'))//'}'
  end subroutine
end module correlation_cor_scenarios_a
