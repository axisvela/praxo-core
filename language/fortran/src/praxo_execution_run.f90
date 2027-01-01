module praxo_execution_run
  use iso_fortran_env, only: int64, real64
  use praxo_types
  use praxo_interfaces
  use praxo_agent, only: agent_options
  use praxo_candidate_errors
  use praxo_execution
  use praxo_execution_helpers
  use praxo_stream, only: stream_part
  use praxo_lifecycle
  use praxo_execution_batch
  implicit none
  private
  public :: execution_options, execution_run

  abstract interface
    subroutine execution_complete_hook(ctx, result, error)
      import :: sdk_error, run_result
      class(*), pointer, intent(in) :: ctx
      type(run_result), intent(in) :: result
      type(sdk_error), intent(inout) :: error
    end subroutine
    subroutine execution_deliver_hook(ctx, result, error)
      import :: sdk_error, run_result
      class(*), pointer, intent(in) :: ctx
      type(run_result), intent(in) :: result
      type(sdk_error), intent(inout) :: error
    end subroutine
  end interface

  type :: execution_options
    type(agent_options) :: base
    logical :: allow_no_policy = .false.
    logical :: allow_all_tools = .false.
    logical :: scope_provided = .false.
    character(:), allocatable :: scope(:)
    procedure(execution_complete_hook), pointer, nopass :: on_complete => null()
    class(*), pointer :: complete_ctx => null()
    procedure(execution_deliver_hook), pointer, nopass :: on_deliver => null()
    class(*), pointer :: deliver_ctx => null()
    procedure(execution_observer_hook), pointer, nopass :: observer => null()
    class(*), pointer :: observer_ctx => null()
  end type
contains
  subroutine execution_run(options, state, prompt, run_id, result, failure, delivery)
    type(execution_options), intent(in) :: options
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(candidate_failure), intent(out) :: failure, delivery
    type(lifecycle_scope), target :: observation
    type(sdk_error) :: error
    call lifecycle_enter(observation, options%base%observe_lifecycle, options%base%lifecycle_ctx, &
      run_id, string_value(state%id))
    call execution_run_body(options, state, prompt, run_id, result, failure, delivery)
    error%code = string_value(failure%code)
    call lifecycle_leave(observation, error)
  end subroutine

  subroutine execution_run_body(options, state, prompt, run_id, result, failure, delivery)
    type(execution_options), intent(in) :: options
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(candidate_failure), intent(out) :: failure
    type(candidate_failure), intent(out) :: delivery
    type(agent_options) :: effective
    type(registry), target :: bound_tools
    type(request) :: req
    type(response) :: res
    type(execution_terminal) :: term
    type(execution_ledger) :: ledger
    type(execution_deadline_scope) :: deadline_scope
    type(sdk_error) :: local, complete_error, deliver_error
    type(stream_part) :: part
    type(tool_call), allocatable :: exec_calls(:), invoke_calls(:)
    type(tool_batch_result), allocatable :: batch_results(:)
    type(string_item), allocatable :: synthetic(:)
    logical, allocatable :: skipped(:)
    character(:), allocatable :: names(:), boundary, code
    integer :: steps, step_limit, call_count, index, active, count, invoked, entered
    logical :: ok, prep_failed, cleaned, deadline_entered
    integer :: model_token
    integer, allocatable :: tool_tokens(:)

    call candidate_failure_init(failure)
    call candidate_failure_init(delivery)
    result%run_id = run_id
    result%output = ''
    result%steps = 0
    result%usage%input_tokens = 0
    result%usage%output_tokens = 0
    call execution_terminal_init(term)
    call execution_ledger_init(ledger)
    call execution_terminal_begin(term)
    cleaned = .false.
    deadline_entered = .false.

    if (options%base%deadline >= 0.0_real64) then
      if (options%base%deadline <= 0.0_real64) then
        ok = candidate_classify('AGENT_DEADLINE_EXCEEDED', 'run.execute', failure)
        return
      end if
    end if
    if (.not. associated(options%base%provider)) then
      ok = candidate_boundary('run.validate.model', failure)
      return
    end if
    if (.not. associated(options%base%gate)) then
      if (.not. options%allow_no_policy .or. options%base%require_policy) then
        ok = candidate_boundary('run.validate.policy', failure)
        return
      end if
    end if
    if (options%allow_all_tools .and. options%scope_provided) then
      ok = candidate_boundary('run.validate', failure)
      return
    end if
    if (.not. options%scope_provided) then
      if (.not. options%allow_all_tools .or. options%base%require_tool_scope) then
        ok = candidate_boundary('run.validate.scope', failure)
        return
      end if
    end if
    if (options%scope_provided) then
      if (allocated(options%scope)) then
        if (.not. execution_valid_scope(options%scope)) then
          ok = candidate_boundary('run.validate', failure)
          return
        end if
        names = execution_copy_names(options%scope)
      else
        allocate(character(len=1) :: names(0))
      end if
    else
      names = execution_snapshot_names(options%base%tools)
      if (.not. execution_valid_scope(names)) then
        ok = candidate_boundary('run.validate', failure)
        return
      end if
    end if

    effective = options%base
    if (associated(options%base%tools)) then
      bound_tools = options%base%tools
      effective%tools => bound_tools
    end if
    effective%allowed_tools = execution_restrict_scope(names, options%base%allowed_tools)
    effective%require_policy = .false.
    effective%require_tool_scope = .false.

    if (effective%deadline > 0.0_real64) then
      call execution_deadline_enter(effective%deadline, deadline_scope)
      deadline_entered = .true.
    end if
    entered = 0
    if (allocated(effective%middleware)) then
      do index = 1, size(effective%middleware)
        entered = entered + 1
        if (.not. associated(effective%middleware(index)%before_run)) cycle
        call effective%middleware(index)%before_run(effective%middleware(index)%ctx, run_id, prompt, local)
        if (local%failed()) then
          call execution_ledger_primary(ledger, string_value(local%code), 'hook.invoke')
          call execution_cleanup(effective, result, ledger, entered)
          boundary = ledger%primary_boundary
          if (len_trim(boundary) == 0) boundary = 'hook.invoke'
          code = execution_ledger_reported(ledger)
          ok = candidate_classify(code, boundary, failure)
          call execution_record_terminal(effective, run_id, state%id, 'failed', &
            string_value(failure%code), ledger)
          call execution_copy_secondary(ledger, failure)
          ok = execution_terminal_commit(term, 'failed')
          if (deadline_entered) call execution_deadline_leave(deadline_scope)
          return
        end if
      end do
    end if

    allocate(req%messages(0), req%tools(0))
    if (len(string_value(effective%system_prompt)) > 0) then
      call execution_append_message(req%messages, text_message('system', effective%system_prompt))
    end if
    if (allocated(state%messages)) then
      do index = 1, size(state%messages)
        call execution_append_message(req%messages, state%messages(index))
      end do
    end if
    call execution_append_message(req%messages, text_message('user', prompt))
    if (associated(effective%tools)) req%tools = effective%tools%specs()
    if (associated(effective%selection)) req%tools = effective%selection%advertised(req%tools)

    call execution_emit(effective%events, 'run.started', state%id, run_id)
    step_limit = effective%max_steps
    if (step_limit <= 0) step_limit = 8

    do steps = 1, step_limit
      if (execution_deadline_expired()) then
        call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
        exit
      end if
      if (associated(effective%cancelled)) then
        if (effective%cancelled(effective%cancel_ctx)) then
          call execution_terminal_cancel(term)
          call execution_ledger_primary(ledger, 'AGENT_CANCELLED', 'run.execute')
          exit
        end if
      end if
      call lifecycle_begin('modelAction', model_token)
      if (.not. execution_authorize(effective, state%id, 'model.generate', '', '', local)) then
        call execution_ledger_primary(ledger, string_value(local%code), &
          authorization_boundary(string_value(local%code), 'model.generate'))
        exit
      end if
      call run_model(effective%provider, effective%delta, req, res, local)
      if (execution_deadline_expired()) local%code = 'AGENT_DEADLINE_EXCEEDED'
      call lifecycle_end(model_token, local)
      if (execution_deadline_expired()) then
        call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
        exit
      end if
      if (local%failed()) then
        boundary = 'model.generate'
        if (associated(effective%delta%callback)) boundary = 'model.stream'
        call execution_ledger_primary(ledger, string_value(local%code), boundary)
        exit
      end if
      result%steps = steps
      result%usage%input_tokens = result%usage%input_tokens + res%usage%input_tokens
      result%usage%output_tokens = result%usage%output_tokens + res%usage%output_tokens
      if (effective%max_tokens > 0) then
        if (result%usage%input_tokens + result%usage%output_tokens > effective%max_tokens) then
          call execution_ledger_primary(ledger, 'AGENT_MAX_TOKENS', 'run.execute')
          exit
        end if
      end if
      call_count = 0
      if (allocated(res%message%tool_calls)) call_count = size(res%message%tool_calls)
      if (call_count == 0) then
        result%output = string_value(res%message%content)
        complete_error%code = ''
        if (associated(options%on_complete)) then
          call options%on_complete(options%complete_ctx, result, complete_error)
        end if
        if (complete_error%failed()) then
          call execution_ledger_primary(ledger, string_value(complete_error%code), 'sink.emit')
          exit
        end if
        if (execution_deadline_expired()) then
          call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
          exit
        end if
        call execution_cleanup(effective, result, ledger, entered)
        cleaned = .true.
        if (execution_ledger_failed(ledger)) exit
        if (execution_deadline_expired()) then
          call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
          exit
        end if
        ok = execution_terminal_commit(term, 'completed')
        if (.not. ok) then
          call execution_ledger_primary(ledger, 'AGENT_CANCELLED', 'run.execute')
          exit
        end if
        deliver_error%code = ''
        if (associated(options%on_deliver)) then
          call options%on_deliver(options%deliver_ctx, result, deliver_error)
        end if
        if (deliver_error%failed()) then
          ok = candidate_classify(string_value(deliver_error%code), 'sink.emit', delivery)
          if (.not. delivery%failed()) ok = candidate_boundary('sink.emit', delivery)
        end if
        exit
      end if
      allocate(exec_calls(call_count), skipped(call_count), synthetic(call_count), tool_tokens(call_count))
      tool_tokens = 0
      prep_failed = .false.
      do index = 1, call_count
        if (execution_deadline_expired()) then
          call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
          prep_failed = .true.
          exit
        end if
        exec_calls(index) = res%message%tool_calls(index)
        call lifecycle_begin('toolAction', tool_tokens(index), target=string_value(exec_calls(index)%name))
        call execution_prepare_call(effective, state%id, run_id, effective%allowed_tools, &
          exec_calls(index), skipped(index), synthetic(index)%value, local)
        call lifecycle_target(tool_tokens(index), string_value(exec_calls(index)%name))
        if (execution_deadline_expired()) then
          call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
          prep_failed = .true.
          exit
        end if
        if (local%failed()) then
          call execution_ledger_primary(ledger, string_value(local%code), &
            authorization_boundary(string_value(local%code), 'tool.authorize'))
          prep_failed = .true.
          exit
        end if
      end do
      if (prep_failed) exit
      call execution_append_message(req%messages, execution_effective_message(res%message, exec_calls))
      active = 0
      do index = 1, call_count
        if (skipped(index)) cycle
        active = active + 1
      end do
      allocate(invoke_calls(active))
      invoked = 0
      do index = 1, call_count
        if (skipped(index)) cycle
        invoked = invoked + 1
        invoke_calls(invoked) = exec_calls(index)
      end do
      if (execution_deadline_expired()) then
        call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
        exit
      end if
      call execution_observe_batch(effective, invoke_calls, options%observer, options%observer_ctx, &
        batch_results, local)
      count = 0
      do index = 1, call_count
        complete_error%code = ''
        if (.not. skipped(index)) then
          count = count + 1
          complete_error%code = string_value(batch_results(count)%error)
        end if
        call lifecycle_end(tool_tokens(index), complete_error)
      end do
      if (execution_deadline_expired()) then
        call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
        exit
      end if
      count = 0
      do index = 1, call_count
        if (skipped(index)) then
          call execution_append_message(req%messages, text_message('tool', &
            string_value(synthetic(index)%value), string_value(exec_calls(index)%id)))
        else
          count = count + 1
          call execution_append_message(req%messages, text_message('tool', &
            string_value(batch_results(count)%output), string_value(exec_calls(index)%id)))
        end if
      end do
      if (local%failed()) then
        call execution_ledger_primary(ledger, string_value(local%code), 'tool.invoke')
        exit
      end if
      deallocate(exec_calls, skipped, synthetic, invoke_calls, batch_results, tool_tokens)
    end do

    if (.not. cleaned) then
      call execution_cleanup(effective, result, ledger, entered)
      cleaned = .true.
    end if
    if (.not. execution_terminal_committed(term)) then
      if (execution_deadline_expired()) then
        call execution_ledger_primary(ledger, 'AGENT_DEADLINE_EXCEEDED', 'run.execute')
      end if
    end if
    if (execution_ledger_failed(ledger)) then
      boundary = 'run.execute'
      if (allocated(ledger%primary_boundary)) then
        if (len_trim(ledger%primary_boundary) > 0) boundary = ledger%primary_boundary
      end if
      code = execution_ledger_reported(ledger)
      ok = candidate_classify(code, boundary, failure)
      ok = execution_terminal_commit(term, 'failed')
    else if (.not. execution_terminal_committed(term)) then
      ok = candidate_classify('AGENT_MAX_STEPS', 'run.execute', failure)
      ok = execution_terminal_commit(term, 'failed')
    end if
    if (execution_terminal_state(term) == 'completed') then
      call execution_record_terminal(effective, run_id, state%id, 'succeeded', 'OK', ledger)
      call execution_copy_secondary(ledger, failure)
      call execution_emit(effective%events, 'run.completed', state%id, run_id)
    else
      if (string_value(failure%code) == 'AGENT_CANCELLED') then
        call execution_record_terminal(effective, run_id, state%id, 'cancelled', &
          'AGENT_CANCELLED', ledger)
      else
        call execution_record_terminal(effective, run_id, state%id, 'failed', &
          string_value(failure%code), ledger)
      end if
      call execution_copy_secondary(ledger, failure)
      if (string_value(failure%code) == 'AGENT_CANCELLED' .and. associated(effective%on_stream)) then
        part%run_id = run_id
        part%session_id = state%id
        part%kind = 'values'
        part%step = 0
        part%data = '{"status":"cancelled","reason":"AGENT_CANCELLED"}'
        part%at = ''
        local%code = ''
        call effective%on_stream(effective%stream_ctx, part, local)
      end if
      call execution_emit(effective%events, 'run.failed', state%id, run_id)
    end if
    if (deadline_entered) call execution_deadline_leave(deadline_scope)
  end subroutine

  function authorization_boundary(code, fallback) result(boundary)
    character(*), intent(in) :: code, fallback
    character(:), allocatable :: boundary
    boundary = fallback
    select case (trim(code))
    case ('POLICY_ERROR', 'AGENT_POLICY_DENIED', 'AGENT_POLICY_FAILED')
      boundary = 'policy.authorize'
    end select
  end function authorization_boundary

  subroutine execution_record_terminal(base, run_id, session_id, state, reason, errors)
    type(agent_options), intent(in) :: base
    character(*), intent(in) :: run_id, session_id, state, reason
    type(execution_ledger), intent(inout) :: errors
    type(outcome_record) :: record
    type(sdk_error) :: ledger_error
    if (.not. associated(base%outcome_ledger)) return
    record%run_id = run_id
    record%session_id = session_id
    record%state = state
    record%reason = reason
    record%effect_certainty = EFFECT_UNKNOWN
    record%retry_authorized = .false.
    ledger_error%code = ''
    call base%outcome_ledger%record_outcome(record, ledger_error)
    if (ledger_error%failed()) then
      call execution_ledger_secondary(errors, string_value(ledger_error%code))
    end if
  end subroutine

  subroutine execution_copy_secondary(errors, failure)
    type(execution_ledger), intent(in) :: errors
    type(candidate_failure), intent(inout) :: failure
    integer :: index
    if (.not. allocated(errors%secondary)) return
    do index = 1, size(errors%secondary)
      call candidate_failure_add_secondary(failure, errors%secondary(index))
    end do
  end subroutine

  subroutine execution_cleanup(base, result, ledger, count)
    type(agent_options), intent(in) :: base
    type(run_result), intent(in) :: result
    type(execution_ledger), intent(inout) :: ledger
    integer, intent(in) :: count
    type(sdk_error) :: current, hook_error
    integer :: index
    if (.not. allocated(base%middleware)) return
    do index = 1, min(count, size(base%middleware))
      if (.not. associated(base%middleware(index)%after_run)) cycle
      current%code = ''
      if (execution_ledger_failed(ledger)) current%code = ledger%primary
      hook_error = current
      call base%middleware(index)%after_run(base%middleware(index)%ctx, result, current, hook_error)
      if (hook_error%failed()) then
        if (execution_ledger_failed(ledger)) then
          call execution_ledger_secondary(ledger, string_value(hook_error%code))
        else
          call execution_ledger_primary(ledger, string_value(hook_error%code), 'hook.invoke')
        end if
      end if
    end do
  end subroutine

end module
