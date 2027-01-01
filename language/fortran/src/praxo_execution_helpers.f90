module praxo_execution_helpers
  use praxo_types
  use praxo_interfaces
  use praxo_agent, only: agent_options
  use praxo_lifecycle
  implicit none
  private
  public :: execution_prepare_call, execution_authorize
  public :: execution_allowed, execution_emit, execution_append_message
contains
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
    character(:), allocatable :: approved_name, approved_arguments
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
        approved_name = item%name
        approved_arguments = string_value(item%arguments)
        call execution_emit(base%events, 'tool.interrupt', session_id, run_id)
        call base%on_interrupt(base%interrupt_ctx, item%name, item%arguments, &
          decision_action, new_arguments, response, error)
        if (error%failed()) return
        select case (trim(decision_action))
        case ('approve')
          if (item%name /= approved_name .or. &
              string_value(item%arguments) /= approved_arguments) then
            error%code = 'AGENT_APPROVAL_DENIED'
            error%message = 'arguments changed after approval'
            return
          end if
        case ('edit')
          if (.not. allocated(new_arguments)) then
            error%code = 'AGENT_INTERRUPT_DECISION_INVALID'
            return
          end if
          item%arguments = new_arguments
        case ('reject')
          error%code = 'AGENT_APPROVAL_DENIED'
          error%message = 'denied by approval'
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
    integer :: policy_token
    ok = .true.
    if (.not. associated(base%gate)) return
    call lifecycle_begin('policy', policy_token)
    verdict = base%gate%check(action(kind, session_id, name, arguments))
    ok = verdict%allowed
    if (.not. ok) then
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
end module praxo_execution_helpers
