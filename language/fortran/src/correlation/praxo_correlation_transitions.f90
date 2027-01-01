module praxo_correlation_transitions
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile
  use praxo_correlation_snapshot_util
  implicit none
  private
  public :: correlation_start_run, correlation_start_action, correlation_start_attempt
  public :: correlation_authorize_retry, correlation_resume_run

  character(len=16), parameter :: HOST_KEYS(4) = [ &
    character(len=16) :: 'scopeRef', 'correlationRef', 'sessionRef', 'processRef']
  character(len=16), parameter :: HOST_TYPES(4) = [ &
    character(len=16) :: 'scope', 'correlation', 'session', 'process']
contains
  subroutine correlation_start_run(parent_json, run_id_json, session_id_json, &
      host_json, result_json, error)
    character(*), intent(in) :: parent_json, run_id_json, session_id_json, host_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: run_id, session_id, out, p_json, p_run, p_root
    character(:), allocatable :: p_scope, p_corr, p_proc, p_sess
    character(:), allocatable :: h_scope, h_corr, h_sess, h_proc
    logical :: session_present, host_scope, host_corr, host_sess, host_proc
    logical :: p_scope_present, p_corr_present, p_proc_present, p_sess_present
    logical :: first
    type(json_document) :: doc
    integer :: node
    result_json = ''
    call corr_required_id(run_id_json, run_id, error)
    if (error%failed()) return
    call corr_optional_value(session_id_json, session_present, session_id, error)
    if (error%failed()) return
    host_scope = .false.; host_corr = .false.; host_sess = .false.; host_proc = .false.
    h_scope = ''; h_corr = ''; h_sess = ''; h_proc = ''
    call parse_host(host_json, h_scope, h_corr, h_sess, h_proc, &
      host_scope, host_corr, host_sess, host_proc, error)
    if (error%failed()) return
    if (corr_absent_json(parent_json)) then
      out = '{'
      first = .true.
      call corr_member(out, first, 'runId', corr_quote(run_id))
      call corr_member(out, first, 'rootRunId', corr_quote(run_id))
      if (session_present) call corr_member(out, first, 'sessionId', corr_quote(session_id))
      call add_host_members(out, first, h_scope, h_corr, h_sess, h_proc, &
        host_scope, host_corr, host_sess, host_proc)
      out = out//'}'
      call correlation_validate(out, .false., result_json, error)
      return
    end if
    call correlation_validate(parent_json, .false., p_json, error)
    if (error%failed()) return
    call corr_parse_value(p_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'runId')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'parent run has no runId')
      return
    end if
    p_run = json_text(doc, node)
    if (same_string(p_run, run_id)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'spawn runId must differ from parent runId')
      return
    end if
    node = corr_field(doc, 1, 'rootRunId')
    if (node > 0 .and. json_kind(doc, node) == 'S') then
      p_root = json_text(doc, node)
    else
      p_root = p_run
    end if
    call corr_get_child(doc, 1, 'scopeRef', p_scope_present, p_scope)
    call corr_get_child(doc, 1, 'correlationRef', p_corr_present, p_corr)
    call corr_get_child(doc, 1, 'processRef', p_proc_present, p_proc)
    call corr_get_child(doc, 1, 'sessionRef', p_sess_present, p_sess)
    out = '{'
    first = .true.
    call corr_member(out, first, 'runId', corr_quote(run_id))
    call corr_member(out, first, 'rootRunId', corr_quote(p_root))
    call corr_member(out, first, 'parentRunId', corr_quote(p_run))
    if (p_scope_present .and. .not. host_scope) call corr_member(out, first, 'scopeRef', p_scope)
    if (p_corr_present .and. .not. host_corr) call corr_member(out, first, 'correlationRef', p_corr)
    if (p_proc_present .and. .not. host_proc) call corr_member(out, first, 'processRef', p_proc)
    if (p_sess_present .and. .not. host_sess) call corr_member(out, first, 'sessionRef', p_sess)
    if (session_present) then
      if (json_valid_session(session_id)) then
        call corr_member(out, first, 'sessionId', corr_quote(session_id))
      else
        call correlation_fail(error, CORRELATION_INVALID, 'sessionId invalid')
        return
      end if
    else
      call corr_get_string(doc, 1, 'sessionId', p_sess_present, p_sess)
      if (p_sess_present) then
        call corr_member(out, first, 'sessionId', corr_quote(p_sess))
      end if
    end if
    call add_host_members(out, first, h_scope, h_corr, h_sess, h_proc, &
      host_scope, host_corr, host_sess, host_proc)
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  logical function json_valid_session(value) result(ok)
    character(*), intent(in) :: value
    ok = correlation_session_valid(value)
  end function

  subroutine parse_host(host_json, h_scope, h_corr, h_sess, h_proc, &
      host_scope, host_corr, host_sess, host_proc, error)
    character(*), intent(in) :: host_json
    character(:), allocatable, intent(out) :: h_scope, h_corr, h_sess, h_proc
    logical, intent(out) :: host_scope, host_corr, host_sess, host_proc
    type(sdk_error), intent(inout) :: error
    type(json_document) :: doc
    integer, allocatable :: children(:)
    integer :: i, j
    character(:), allocatable :: key, out_ref, ref_key_value
    logical :: found
    h_scope = ''; h_corr = ''; h_sess = ''; h_proc = ''
    host_scope = .false.; host_corr = .false.; host_sess = .false.; host_proc = .false.
    if (corr_absent_json(host_json)) return
    call corr_parse_value(host_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'host context contains non-host keys')
      return
    end if
    children = json_children(doc, 1)
    do i = 1, size(children)
      key = doc%nodes(children(i))%name
      found = .false.
      do j = 1, size(HOST_KEYS)
        if (same_string(key, trim(HOST_KEYS(j)))) then
          found = .true.
          call correlation_validate_ref_full(corr_child_text(doc, children(i)), &
            trim(HOST_TYPES(j)), .false., out_ref, ref_key_value, error)
          if (error%failed()) return
          select case (j)
          case (1)
            h_scope = out_ref; host_scope = .true.
          case (2)
            h_corr = out_ref; host_corr = .true.
          case (3)
            h_sess = out_ref; host_sess = .true.
          case (4)
            h_proc = out_ref; host_proc = .true.
          end select
          exit
        end if
      end do
      if (.not. found) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'host context contains non-host keys')
        return
      end if
    end do
  end subroutine

  subroutine add_host_members(out, first, h_scope, h_corr, h_sess, h_proc, &
      host_scope, host_corr, host_sess, host_proc)
    character(:), allocatable, intent(inout) :: out
    logical, intent(inout) :: first
    character(*), intent(in) :: h_scope, h_corr, h_sess, h_proc
    logical, intent(in) :: host_scope, host_corr, host_sess, host_proc
    if (host_scope) call corr_member(out, first, 'scopeRef', h_scope)
    if (host_corr) call corr_member(out, first, 'correlationRef', h_corr)
    if (host_sess) call corr_member(out, first, 'sessionRef', h_sess)
    if (host_proc) call corr_member(out, first, 'processRef', h_proc)
  end subroutine

  subroutine correlation_start_action(snapshot_json, action_id_json, result_json, error)
    character(*), intent(in) :: snapshot_json, action_id_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: action_id, validated, out
    type(json_document) :: doc
    logical :: first
    result_json = ''
    call corr_required_id(action_id_json, action_id, error)
    if (error%failed()) return
    call correlation_validate(snapshot_json, .false., validated, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    out = '{'
    first = .true.
    call corr_copy_object(doc, 1, out, first, 'actionId', 'attemptId')
    call corr_member(out, first, 'actionId', corr_quote(action_id))
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  subroutine correlation_start_attempt(snapshot_json, attempt_id_json, result_json, error)
    character(*), intent(in) :: snapshot_json, attempt_id_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: attempt_id, validated, out, existing
    type(json_document) :: doc
    integer :: node
    logical :: first, present
    result_json = ''
    call corr_required_id(attempt_id_json, attempt_id, error)
    if (error%failed()) return
    call correlation_validate(snapshot_json, .false., validated, error)
    if (error%failed()) return
    call corr_parse_value(validated, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'actionId')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'attempt requires actionId')
      return
    end if
    call corr_get_string(doc, 1, 'attemptId', present, existing)
    if (present .and. same_string(existing, attempt_id)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'attemptId must be fresh per dispatch')
      return
    end if
    out = '{'
    first = .true.
    call corr_copy_object(doc, 1, out, first, 'attemptId', '')
    call corr_member(out, first, 'attemptId', corr_quote(attempt_id))
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine

  subroutine correlation_authorize_retry(input_json, result_json, error)
    character(*), intent(in) :: input_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: certainty
    logical :: idempotent, has_key, reconciled, absent
    integer :: node
    result_json = ''
    call corr_parse_value(input_json, doc, error)
    if (error%failed()) return
    if (json_kind(doc, 1) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, 'retry input must be an object')
      return
    end if
    node = corr_field(doc, 1, 'effectCertainty')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown effectCertainty')
      return
    end if
    certainty = json_text(doc, node)
    if (.not. (same_string(certainty, 'not-started') .or. &
        same_string(certainty, 'proven-no-effect') .or. &
        same_string(certainty, 'committed') .or. same_string(certainty, 'unknown'))) then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown effectCertainty')
      return
    end if
    call optional_bool(doc, 'idempotent', idempotent, error)
    if (error%failed()) return
    call optional_bool(doc, 'hasIdempotencyKey', has_key, error)
    if (error%failed()) return
    call optional_bool(doc, 'reconciled', reconciled, error)
    if (error%failed()) return
    call optional_bool(doc, 'effectConfirmedAbsent', absent, error)
    if (error%failed()) return
    result_json = retry_decision(certainty, idempotent, has_key, reconciled, absent)
  end subroutine

  subroutine optional_bool(doc, key, value, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    logical, intent(out) :: value
    type(sdk_error), intent(inout) :: error
    integer :: node
    logical :: ok
    value = .false.
    node = corr_field(doc, 1, key)
    if (node == 0) return
    call corr_bool(doc, node, value, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      key//' must be boolean')
  end subroutine

  function retry_decision(certainty, idempotent, has_key, reconciled, absent) result(out)
    character(*), intent(in) :: certainty
    logical, intent(in) :: idempotent, has_key, reconciled, absent
    character(:), allocatable :: out
    if (same_string(certainty, 'committed')) then
      out = '{"allowRetry":false,"reason":"committed-effect"}'
    else if (same_string(certainty, 'not-started') .or. &
        same_string(certainty, 'proven-no-effect')) then
      out = '{"allowRetry":true,"reason":"no-effect-evidence"}'
    else if (reconciled .and. absent) then
      out = '{"allowRetry":true,"reason":"reconciled-absent"}'
    else if (idempotent .and. has_key) then
      out = '{"allowRetry":true,"reason":"idempotency-key"}'
    else
      out = '{"allowRetry":false,"reason":"unknown-effect-no-idempotency"}'
    end if
  end function

  subroutine correlation_resume_run(previous_json, new_run_id_json, checkpoint_json, &
      relation_json, host_scope_json, result_json, error)
    character(*), intent(in) :: previous_json, new_run_id_json, checkpoint_json
    character(*), intent(in) :: relation_json, host_scope_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    character(:), allocatable :: new_run_id, relation, out, p_json, p_run
    character(:), allocatable :: checkpoint_ref, scope_ref, links, value
    type(json_document) :: doc
    logical :: first, present
    integer :: node
    result_json = ''
    call corr_required_id(new_run_id_json, new_run_id, error)
    if (error%failed()) return
    relation = 'resume-of'
    if (len_trim(relation_json) > 0) then
      call corr_parse_value(relation_json, doc, error)
      if (error%failed()) return
      if (json_kind(doc, 1) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'resume relation must be resume-of or retry-of')
        return
      end if
      relation = json_text(doc, 1)
    end if
    if (.not. (same_string(relation, 'resume-of') .or. &
        same_string(relation, 'retry-of'))) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'resume relation must be resume-of or retry-of')
      return
    end if
    call correlation_validate(previous_json, .false., p_json, error)
    if (error%failed()) return
    call corr_parse_value(p_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'runId')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'previous run has no runId')
      return
    end if
    p_run = json_text(doc, node)
    if (same_string(p_run, new_run_id)) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'resume must mint a new runId')
      return
    end if
    out = '{'
    first = .true.
    call corr_member(out, first, 'runId', corr_quote(new_run_id))
    call corr_member(out, first, 'rootRunId', corr_quote(new_run_id))
    links = '[{"type":'//corr_quote(relation)//',"target":{"source":'// &
      corr_quote(CORRELATION_OWN_RUN_SOURCE)//',"type":"run","id":'// &
      corr_quote(p_run)//',"verified":true}}'
    if (.not. corr_absent_json(checkpoint_json)) then
      call correlation_validate_ref_typed(checkpoint_json, 'checkpoint', .false., &
        checkpoint_ref, error)
      if (error%failed()) return
      call corr_member(out, first, 'checkpointRef', checkpoint_ref)
      links = links//',{"type":'//corr_quote(relation)//',"target":'// &
        checkpoint_ref//'}'
    end if
    links = links//']'
    call corr_member(out, first, 'causalLinks', links)
    call corr_get_string(doc, 1, 'sessionId', present, value)
    if (present) call corr_member(out, first, 'sessionId', corr_quote(value))
    call corr_get_child(doc, 1, 'correlationRef', present, value)
    if (present) call corr_member(out, first, 'correlationRef', value)
    call corr_get_child(doc, 1, 'processRef', present, value)
    if (present) call corr_member(out, first, 'processRef', value)
    if (.not. corr_absent_json(host_scope_json)) then
      call correlation_validate_ref_typed(host_scope_json, 'scope', .false., &
        scope_ref, error)
      if (error%failed()) return
      call corr_member(out, first, 'scopeRef', scope_ref)
    end if
    out = out//'}'
    call correlation_validate(out, .false., result_json, error)
  end subroutine
end module praxo_correlation_transitions
