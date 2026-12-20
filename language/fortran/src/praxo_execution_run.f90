module praxo_execution_run
  use iso_fortran_env, only: int64
  use praxo_types
  use praxo_interfaces
  use praxo_agent, only: agent_options
  use praxo_candidate_errors
  use praxo_execution
  use praxo_stream, only: stream_part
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
    subroutine execution_observer_hook(ctx, call, status, output, code)
      import :: tool_call
      class(*), pointer, intent(in) :: ctx
      type(tool_call), intent(in) :: call
      character(*), intent(in) :: status, output, code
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
    type(candidate_failure), intent(out) :: failure
    type(candidate_failure), intent(out) :: delivery
    type(agent_options) :: effective
    type(registry), target :: bound_tools
    type(request) :: req
    type(response) :: res
    type(execution_terminal) :: term
    type(execution_ledger) :: ledger
    type(sdk_error) :: local, complete_error, deliver_error
    type(stream_part) :: part
    type(tool_call), allocatable :: exec_calls(:), invoke_calls(:)
    type(tool_batch_result), allocatable :: batch_results(:)
    type(string_item), allocatable :: synthetic(:)
    logical, allocatable :: skipped(:)
    character(:), allocatable :: names(:), boundary, code
    integer :: steps, step_limit, call_count, index, active, count, invoked, entered
    logical :: ok, prep_failed, cleaned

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
          ok = execution_terminal_commit(term, 'failed')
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
      if (associated(effective%cancelled)) then
        if (effective%cancelled(effective%cancel_ctx)) then
          call execution_terminal_cancel(term)
          call execution_ledger_primary(ledger, 'AGENT_CANCELLED', 'run.execute')
          exit
        end if
      end if
      if (.not. execution_authorize(effective, state%id, 'model.generate', '', '', local)) then
        call execution_ledger_primary(ledger, string_value(local%code), 'model.generate')
        exit
      end if
      call run_model(effective%provider, effective%delta, req, res, local)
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
        call execution_cleanup(effective, result, ledger, entered)
        cleaned = .true.
        if (execution_ledger_failed(ledger)) exit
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
      allocate(exec_calls(call_count), skipped(call_count), synthetic(call_count))
      prep_failed = .false.
      do index = 1, call_count
        exec_calls(index) = res%message%tool_calls(index)
        call execution_prepare_call(effective, state%id, run_id, effective%allowed_tools, &
          exec_calls(index), skipped(index), synthetic(index)%value, local)
        if (local%failed()) then
          call execution_ledger_primary(ledger, string_value(local%code), 'tool.authorize')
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
      call execution_observe_batch(effective, invoke_calls, options%observer, options%observer_ctx, &
        batch_results, local)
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
      deallocate(exec_calls, skipped, synthetic, invoke_calls, batch_results)
    end do

    if (.not. cleaned) then
      call execution_cleanup(effective, result, ledger, entered)
      cleaned = .true.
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
      call execution_emit(effective%events, 'run.completed', state%id, run_id)
    else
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

  subroutine execution_observe_batch(base, calls, observer, observer_ctx, results, primary)
    type(agent_options), intent(in) :: base
    type(tool_call), intent(in) :: calls(:)
    procedure(execution_observer_hook), pointer :: observer
    class(*), pointer, intent(in) :: observer_ctx
    type(tool_batch_result), allocatable, intent(out) :: results(:)
    type(sdk_error), intent(out) :: primary
    type(sdk_error) :: local
    character(:), allocatable :: output
    integer :: index
    primary%code = ''
    allocate(results(size(calls)))
    do index = 1, size(calls)
      results(index)%id = calls(index)%id
      if (associated(observer)) call observer(observer_ctx, calls(index), 'start', '', '')
      output = ''
      local%code = ''
      if (associated(base%tools)) then
        call base%tools%invoke(calls(index)%name, string_value(calls(index)%arguments), output, local)
      else
        local%code = 'TOOL_NOT_FOUND'
      end if
      results(index)%output = output
      results(index)%error = local%code
      if (associated(observer)) then
        call observer(observer_ctx, calls(index), 'end', string_value(output), string_value(local%code))
      end if
      if (local%failed() .and. .not. primary%failed()) primary = local
    end do
  end subroutine

  subroutine execution_prepare_call(base, session_id, run_id, names, item, skip, response, error)
    type(agent_options), intent(in) :: base
    character(*), intent(in) :: session_id, run_id
    character(*), intent(in) :: names(:)
    type(tool_call), intent(inout) :: item
    logical, intent(out) :: skip
    character(:), allocatable, intent(out) :: response
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: original_name, original_arguments
    character(:), allocatable :: active_name, active_arguments
    character(:), allocatable :: decision_action, new_arguments
    integer :: index
    skip = .false.
    response = ''
    if (len_trim(string_value(item%name)) == 0) then
      error%code = 'INVALID_REQUEST'
      return
    end if
    if (associated(base%selection)) then
      call base%selection%check(item%name, error)
      if (error%failed()) return
    end if
    if (.not. execution_allowed(names, item%name)) then
      error%code = 'AGENT_TOOL_NOT_ALLOWED'
      return
    end if
    if (.not. execution_authorize(base, session_id, 'tool.invoke', item%name, &
      string_value(item%arguments), error)) return
    original_name = item%name
    original_arguments = item%arguments
    if (allocated(base%middleware)) then
      do index = 1, size(base%middleware)
        if (.not. associated(base%middleware(index)%before_tool)) cycle
        active_name = item%name
        active_arguments = item%arguments
        call base%middleware(index)%before_tool(base%middleware(index)%ctx, active_name, &
          active_arguments, error)
        if (error%failed()) return
        item%name = active_name
        item%arguments = active_arguments
      end do
    end if
    if (.not. execution_allowed(names, item%name)) then
      error%code = 'AGENT_TOOL_NOT_ALLOWED'
      return
    end if
    if (allocated(base%interrupt_on)) then
      if (any(base%interrupt_on == item%name)) then
        if (.not. associated(base%on_interrupt)) then
          error%code = 'AGENT_INTERRUPT_UNHANDLED'
          return
        end if
        call execution_emit(base%events, 'tool.interrupt', session_id, run_id)
        call base%on_interrupt(base%interrupt_ctx, item%name, string_value(item%arguments), &
          decision_action, new_arguments, response, error)
        if (error%failed()) return
        select case (trim(decision_action))
        case ('approve')
        case ('edit')
          if (.not. allocated(new_arguments)) then
            error%code = 'AGENT_INTERRUPT_DECISION_INVALID'
            return
          end if
          item%arguments = new_arguments
        case ('reject')
          error%code = 'AGENT_APPROVAL_DENIED'
          return
        case ('respond')
          skip = .true.
          return
        case default
          error%code = 'AGENT_INTERRUPT_DECISION_INVALID'
          return
        end select
      end if
    end if
    if (associated(base%selection)) then
      call base%selection%check(item%name, error)
      if (error%failed()) return
    end if
    if (item%name /= original_name .or. item%arguments /= original_arguments) then
      if (.not. execution_authorize(base, session_id, 'tool.invoke', item%name, &
        string_value(item%arguments), error)) return
    end if
    if (.not. associated(base%tools)) then
      error%code = 'TOOL_NOT_FOUND'
      return
    end if
    if (.not. base%tools%has(item%name)) then
      error%code = 'TOOL_NOT_FOUND'
      return
    end if
    if (associated(base%limits)) then
      call base%limits%check(run_id, 'tool', error)
      if (error%failed()) return
    end if
    call execution_emit(base%events, 'tool.call', session_id, run_id)
  end subroutine

  logical function execution_authorize(base, session_id, kind, name, arguments, error) result(ok)
    type(agent_options), intent(in) :: base
    character(*), intent(in) :: session_id, kind, name, arguments
    type(sdk_error), intent(inout) :: error
    type(decision) :: verdict
    ok = .true.
    if (.not. associated(base%gate)) return
    verdict = base%gate%check(action(kind, session_id, name, arguments))
    ok = verdict%allowed
    if (.not. ok) error%code = 'AGENT_POLICY_DENIED'
  end function

  logical function execution_allowed(names, name) result(matches)
    character(*), intent(in) :: names(:), name
    integer :: index
    matches = .true.
    do index = 1, size(names)
      if (trim(names(index)) == trim(name)) return
    end do
    matches = .false.
  end function

  subroutine execution_emit(sink, kind, session_id, run_id)
    class(event_sink), pointer, intent(in) :: sink
    character(*), intent(in) :: kind, session_id, run_id
    if (.not. associated(sink)) return
    call sink%emit(event(kind, session_id, run_id, '', ''))
  end subroutine

  subroutine execution_append_message(messages, item)
    type(message), allocatable, intent(inout) :: messages(:)
    type(message), intent(in) :: item
    type(message), allocatable :: expanded(:)
    integer :: count
    count = size(messages)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = messages
    expanded(count + 1) = item
    call move_alloc(expanded, messages)
  end subroutine
end module
