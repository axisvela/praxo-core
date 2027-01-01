module praxo_agent
  use iso_fortran_env, only: int64, real64
  use praxo_types
  use praxo_interfaces
  use praxo_context, only: context_budget
  use praxo_json
  use praxo_stream, only: stream_part
  use praxo_middleware
  use praxo_agent_types
  use praxo_agent_hooks
  use praxo_lifecycle
  implicit none
  private
  public :: agent_options, run_agent
  public :: execution_correlation, current_correlation
contains
  recursive subroutine run_agent(options, state, prompt, run_id, result, error)
    type(agent_options), intent(in) :: options
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(sdk_error), intent(out) :: error
    type(lifecycle_scope), target :: observation
    call lifecycle_enter(observation, options%observe_lifecycle, options%lifecycle_ctx, run_id, string_value(state%id))
    call run_agent_body(options, state, prompt, run_id, result, error)
    call lifecycle_leave(observation, error)
  end subroutine

  recursive subroutine run_agent_body(options, state, prompt, run_id, result, error)
    type(agent_options), intent(in) :: options
    type(session), intent(in) :: state
    character(*), intent(in) :: prompt, run_id
    type(run_result), intent(out) :: result
    type(sdk_error), intent(out) :: error
    type(request) :: req
    type(response) :: res
    type(tool_call) :: call
    type(message), allocatable :: compacted(:)
    type(json_document) :: arguments
    type(sdk_error) :: redaction_error
    character(:), allocatable :: output, redacted, interrupt_response, original_name, original_arguments, active_name, active_arguments
    integer :: steps, i, j, step_limit, call_count, entered, model_token, tool_token
    integer, allocatable :: tool_tokens(:)
    logical :: context_ok, skip_call, use_parallel, empty_scope
    type(tool_call), allocatable :: prepared_calls(:)
    type(tool_batch_result), allocatable :: batch_results(:)
    type(execution_deadline_scope) :: deadline_scope
    type(execution_correlation_scope) :: correlation_scope
    logical :: deadline_entered, outcome_recorded
    result%run_id = run_id
    result%output = ''
    outcome_recorded = .false.
    deadline_entered = .false.
    if (options%deadline >= 0.0_real64 .and. options%deadline <= 0.0_real64) then
      error%code = 'AGENT_DEADLINE_EXCEEDED'
      return
    end if
    if (options%require_policy .and. .not. associated(options%gate)) then
      error%code = 'AGENT_INVALID_OPTIONS'
      return
    end if
    if (options%require_tool_scope) then
      empty_scope = .not. allocated(options%allowed_tools)
      if (.not. empty_scope) empty_scope = size(options%allowed_tools) == 0
      if (empty_scope) then
        error%code = 'AGENT_INVALID_OPTIONS'
        return
      end if
    end if
    if (.not. associated(options%provider) .or. len_trim(run_id) == 0) then
      error%code = 'INVALID_REQUEST'
      return
    end if
    if (.not. allocated(state%id)) then
      error%code = 'INVALID_REQUEST'
      return
    end if
    call execution_correlation_enter(run_id, state%id, correlation_scope)
    if (options%deadline > 0.0_real64) then
      call execution_deadline_enter(options%deadline, deadline_scope)
      deadline_entered = .true.
    end if
    use_parallel = associated(options%parallel)
    if (use_parallel) then
      if (allocated(options%interrupt_on)) then
        use_parallel = size(options%interrupt_on) == 0
      end if
    end if
    entered = 0
    if (allocated(options%middleware)) then
      do i = 1, size(options%middleware)
        entered = entered + 1
        if (associated(options%middleware(i)%before_run)) then
          call options%middleware(i)%before_run(options%middleware(i)%ctx, run_id, prompt, error)
          if (error%failed()) then
            call run_after(entered, result, error)
            call finalize_outcome()
            call leave_deadline()
            return
          end if
        end if
      end do
    end if
    allocate(req%messages(0), req%tools(0))
    if (len(string_value(options%system_prompt)) > 0) then
      call append_message(req%messages, text_message('system', options%system_prompt))
    end if
    if (allocated(state%messages)) then
      do i = 1, size(state%messages)
        call append_message(req%messages, state%messages(i))
      end do
    end if
    call append_message(req%messages, text_message('user', prompt))
    if (associated(options%tools)) req%tools = options%tools%specs()
    if (associated(options%selection)) req%tools = options%selection%advertised(req%tools)
    step_limit = options%max_steps
    if (step_limit <= 0) step_limit = 8
    call emit('run.started')
    call emit_stream('values', 0, prompt)
    if (error%failed()) then
      call run_after(entered, result, error)
      call finalize_outcome()
      call emit('run.failed')
      call leave_deadline()
      return
    end if
    do steps = 1, step_limit
      call check_cancelled()
      if (error%failed()) exit
      call lifecycle_begin('modelAction', model_token)
      if (.not. authorize('model.generate', '', '')) exit
      if (associated(options%limits)) then
        call options%limits%check(run_id, 'model', error)
        if (error%failed()) exit
      end if
      if (options%redact_emails .or. options%redact_pii) then
        do i = 1, size(req%messages)
          req%messages(i)%content = redact_pii(string_value(req%messages(i)%content))
          if (.not. allocated(req%messages(i)%tool_calls)) cycle
          do j = 1, size(req%messages(i)%tool_calls)
            output = '{}'
            if (allocated(req%messages(i)%tool_calls(j)%arguments)) output = req%messages(i)%tool_calls(j)%arguments
            redacted = redact_json_pii(output, error)
            if (error%failed()) exit
            req%messages(i)%tool_calls(j)%arguments = redacted
          end do
          if (error%failed()) exit
        end do
        if (error%failed()) exit
      end if
      call options%context%compact(req%messages, compacted, context_ok)
      if (.not. context_ok) then
        error%code = 'AGENT_CONTEXT_BUDGET'
        exit
      end if
      call move_alloc(compacted, req%messages)
      call run_model(options%provider, options%delta, req, res, error)
      call check_deadline()
      call lifecycle_end(model_token, error)
      if (error%failed()) exit
      call check_cancelled()
      if (error%failed()) exit
      result%steps = steps
      if (res%usage%input_tokens < 0 .or. res%usage%output_tokens < 0) then
        error%code = 'INVALID_REQUEST'
        exit
      end if
      if (res%usage%input_tokens > huge(0_int64) - result%usage%input_tokens .or. &
          res%usage%output_tokens > huge(0_int64) - result%usage%output_tokens) then
        error%code = 'AGENT_MAX_TOKENS'
        exit
      end if
      result%usage%input_tokens = result%usage%input_tokens + res%usage%input_tokens
      result%usage%output_tokens = result%usage%output_tokens + res%usage%output_tokens
      if (options%max_tokens > 0) then
        if (result%usage%input_tokens > options%max_tokens) then
          error%code = 'AGENT_MAX_TOKENS'
          exit
        end if
        if (result%usage%output_tokens > options%max_tokens - result%usage%input_tokens) then
          error%code = 'AGENT_MAX_TOKENS'
          exit
        end if
      end if
      call_count = 0
      if (allocated(res%message%tool_calls)) call_count = size(res%message%tool_calls)
      do i = 1, call_count
        output = '{}'
        if (allocated(res%message%tool_calls(i)%arguments)) output = res%message%tool_calls(i)%arguments
        call parse_json(output, arguments, error)
        if (error%failed()) exit
        if (json_kind(arguments, 1) /= 'O') then
          error%code = 'INVALID_REQUEST'
          exit
        end if
        res%message%tool_calls(i)%arguments = encode_json(arguments, 1, error)
        if (error%failed()) exit
      end do
      if (error%failed()) exit
      call append_message(req%messages, res%message)
      if (call_count == 0) then
        result%output = string_value(res%message%content)
        call emit_stream('messages', steps, result%output)
        if (error%failed()) then
          call run_after(entered, result, error)
          call check_deadline()
          call finalize_outcome()
          call emit('run.failed')
          call leave_deadline()
          return
        end if
        call run_after(entered, result, error)
        call check_deadline()
        call finalize_outcome()
        if (error%failed()) then
          call emit('run.failed')
        else
          call emit('run.completed')
        end if
        call leave_deadline()
        return
      end if
      if (use_parallel) then
        allocate(prepared_calls(call_count), tool_tokens(call_count))
        tool_tokens = 0
        do i = 1, call_count
          prepared_calls(i) = res%message%tool_calls(i)
          call lifecycle_begin('toolAction', tool_tokens(i), target=string_value(prepared_calls(i)%name))
          call prepare_call(prepared_calls(i), skip_call, interrupt_response)
          call lifecycle_target(tool_tokens(i), string_value(prepared_calls(i)%name))
          if (error%failed()) exit
          call agent_sync_tool_call(req%messages, i, prepared_calls(i))
        end do
        if (.not. error%failed()) then
          call options%parallel(options%parallel_ctx, prepared_calls, &
            options%max_parallel_tools, batch_results, error)
        end if
        call check_deadline()
        call lifecycle_batch_end(tool_tokens, batch_results, error)
        deallocate(prepared_calls, tool_tokens)
        if (.not. error%failed()) then
          if (.not. allocated(batch_results)) then
            error%code = 'INVALID_REQUEST'
          else if (size(batch_results) /= call_count) then
            error%code = 'INVALID_REQUEST'
          else
            do i = 1, call_count
              if (len_trim(string_value(batch_results(i)%error)) > 0) then
                error%code = batch_results(i)%error
                exit
              end if
              call append_message(req%messages, text_message( &
                'tool', string_value(batch_results(i)%output), &
                string_value(batch_results(i)%id)))
            end do
          end if
        end if
      else
        do i = 1, call_count
          call = res%message%tool_calls(i)
          call check_cancelled()
          if (error%failed()) exit
          call lifecycle_begin('toolAction', tool_token, target=string_value(call%name))
          call prepare_call(call, skip_call, interrupt_response)
          call lifecycle_target(tool_token, string_value(call%name))
          if (error%failed()) exit
          call agent_sync_tool_call(req%messages, i, call)
          if (skip_call) then
            call lifecycle_end(tool_token, error)
            call append_message(req%messages, text_message( &
              'tool', interrupt_response, string_value(call%id)))
            cycle
          end if
          call options%tools%invoke(call%name, string_value(call%arguments), output, error)
          call check_deadline()
          call lifecycle_end(tool_token, error)
          if (error%failed()) exit
          if (.not. allocated(output)) output = ''
          if (options%redact_emails .or. options%redact_pii) then
            redacted = ''
            redaction_error%code = ''
            redacted = redact_json_pii(output, redaction_error)
            if (redaction_error%failed()) redacted = redact_pii(output)
            output = redacted
          end if
          call append_message(req%messages, text_message('tool', output, string_value(call%id)))
          call check_cancelled()
          if (error%failed()) exit
        end do
      end if
      if (error%failed()) exit
    end do
    if (.not. error%failed()) error%code = 'AGENT_MAX_STEPS'
    call run_after(entered, result, error)
    call check_deadline()
    call finalize_outcome()
    if (string_value(error%code) == 'AGENT_CANCELLED') then
      output = string_value(error%code)
      call emit_stream('values', 0, '{"status":"cancelled","reason":"AGENT_CANCELLED"}')
      error%code = output
    end if
    call emit('run.failed')
    call leave_deadline()
  contains
    logical function allowed(name)
      character(*), intent(in) :: name
      allowed = .true.
      if (.not. allocated(options%allowed_tools)) return
      allowed = any(options%allowed_tools == name)
    end function
    subroutine run_after(count, current, current_error)
      integer, intent(in) :: count
      type(run_result), intent(in) :: current
      type(sdk_error), intent(in) :: current_error
      type(sdk_error) :: updated
      updated = current_error
      call agent_run_after(options, count, current, updated)
      error = updated
    end subroutine

    subroutine finalize_outcome()
      type(outcome_record) :: record
      type(sdk_error) :: ledger_error
      character(:), allocatable :: run_state, run_reason
      if (outcome_recorded) return
      outcome_recorded = .true.
      if (.not. associated(options%outcome_ledger)) return
      if (.not. error%failed()) then
        run_state = 'succeeded'
        run_reason = 'OK'
      else
        run_reason = string_value(error%code)
        if (trim(run_reason) == 'AGENT_CANCELLED') then
          run_state = 'cancelled'
          run_reason = 'AGENT_CANCELLED'
        else
          run_state = 'failed'
          if (len_trim(run_reason) == 0) run_reason = 'EXECUTION_INTERNAL'
        end if
      end if
      record%run_id = run_id
      record%session_id = state%id
      record%state = run_state
      record%reason = run_reason
      record%effect_certainty = 'unknown'
      record%retry_authorized = .false.
      ledger_error%code = ''
      call options%outcome_ledger%record_outcome(record, ledger_error)
      if (ledger_error%failed() .and. error%failed()) then
        call sdk_error_attach_secondary(error, string_value(ledger_error%code))
      end if
    end subroutine

    subroutine leave_deadline()
      call execution_correlation_leave(correlation_scope)
      if (.not. deadline_entered) return
      call execution_deadline_leave(deadline_scope)
      deadline_entered = .false.
    end subroutine

    logical function authorize(kind, name, arguments)
      character(*), intent(in) :: kind, name, arguments
      type(decision) :: verdict
      integer :: policy_token
      authorize = .true.
      if (.not. associated(options%gate)) return
      call lifecycle_begin('policy', policy_token)
      verdict = options%gate%check(action(kind, state%id, name, arguments))
      authorize = verdict%allowed
      if (.not. authorize) then
        error%code = 'AGENT_POLICY_DENIED'
        error%message = string_value(verdict%reason)
        if (len_trim(error%message) == 0) error%message = 'denied'
        if (string_value(verdict%reason) == 'POLICY_ERROR') then
          error%code = 'POLICY_ERROR'
          error%message = 'policy backend unavailable'
        end if
      end if
      call lifecycle_end(policy_token, error)
    end function

    subroutine emit(kind, name, arguments)
      character(*), intent(in) :: kind
      character(*), optional, intent(in) :: name, arguments
      type(event) :: item
      if (.not. associated(options%events)) return
      item = event(kind, state%id, run_id, '', '')
      if (present(name)) item%tool_name = name
      if (present(arguments)) item%arguments = arguments
      call options%events%emit(item)
    end subroutine

    subroutine check_deadline()
      if (execution_deadline_expired()) error%code = 'AGENT_DEADLINE_EXCEEDED'
    end subroutine

    subroutine check_cancelled()
      call check_deadline()
      if (error%failed()) return
      if (.not. associated(options%cancelled)) return
      if (options%cancelled(options%cancel_ctx)) error%code = 'AGENT_CANCELLED'
    end subroutine

    subroutine emit_stream(kind, step_number, data)
      character(*), intent(in) :: kind, data
      integer, intent(in) :: step_number
      type(stream_part) :: part
      type(sdk_error) :: hook_error
      if (.not. associated(options%on_stream)) return
      part%run_id = run_id
      part%session_id = state%id
      part%kind = kind
      part%step = step_number
      part%data = data
      part%at = ''
      hook_error%code = ''
      call options%on_stream(options%stream_ctx, part, hook_error)
      if (hook_error%failed()) error%code = 'STREAM_ERROR'
    end subroutine

    subroutine prepare_call(item, skip, response)
      type(tool_call), intent(inout) :: item
      logical, intent(out) :: skip
      character(:), allocatable, intent(out) :: response
      character(:), allocatable :: decision_action, new_arguments, approved_name, approved_arguments
      skip = .false.
      response = ''
      if (len_trim(string_value(item%name)) == 0) then
        error%code = 'INVALID_REQUEST'
        return
      end if
      if (associated(options%selection)) then
        call options%selection%check(item%name, error)
        if (error%failed()) return
      end if
      if (.not. allowed(item%name)) then
        error%code = 'AGENT_TOOL_NOT_ALLOWED'
        return
      end if
      if (.not. authorize('tool.invoke', item%name, string_value(item%arguments))) return
      original_name = item%name
      original_arguments = item%arguments
      if (allocated(options%middleware)) then
        do j = 1, size(options%middleware)
          if (.not. associated(options%middleware(j)%before_tool)) cycle
          active_name = item%name
          active_arguments = item%arguments
          call options%middleware(j)%before_tool(options%middleware(j)%ctx, &
            active_name, active_arguments, error)
          if (error%failed()) return
          item%name = active_name
          item%arguments = active_arguments
        end do
      end if
      if (.not. allowed(item%name)) then
        error%code = 'AGENT_TOOL_NOT_ALLOWED'
        return
      end if
      if (allocated(options%interrupt_on)) then
        if (any(options%interrupt_on == item%name)) then
          if (.not. associated(options%on_interrupt)) then
            error%code = 'AGENT_INTERRUPT_UNHANDLED'
            return
          end if
          approved_name = item%name
          approved_arguments = string_value(item%arguments)
          call emit('tool.interrupt', item%name, string_value(item%arguments))
          call options%on_interrupt(options%interrupt_ctx, item%name, item%arguments, &
            decision_action, new_arguments, response, error)
          if (error%failed()) return
          call agent_apply_hitl_choice(decision_action, item, approved_name, &
            approved_arguments, new_arguments, skip, error)
          if (skip .or. error%failed()) return
        end if
      end if
      if (associated(options%selection)) then
        call options%selection%check(item%name, error)
        if (error%failed()) return
      end if
      if (item%name /= original_name .or. item%arguments /= original_arguments) then
        if (.not. authorize('tool.invoke', item%name, string_value(item%arguments))) return
      end if
      if (.not. associated(options%tools)) then
        error%code = 'TOOL_NOT_FOUND'
        return
      end if
      if (.not. options%tools%has(item%name)) then
        error%code = 'TOOL_NOT_FOUND'
        return
      end if
      if (associated(options%limits)) then
        call options%limits%check(run_id, 'tool', error)
        if (error%failed()) return
      end if
      call emit('tool.call', item%name, string_value(item%arguments))
    end subroutine
  end subroutine
end module
