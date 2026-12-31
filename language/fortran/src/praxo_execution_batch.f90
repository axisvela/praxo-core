module praxo_execution_batch
  use praxo_types
  use praxo_agent_types
  implicit none
  private
  public :: execution_observer_hook, execution_observe_batch
  abstract interface
    subroutine execution_observer_hook(ctx, call, status, output, code)
      import :: tool_call
      class(*), pointer, intent(in) :: ctx
      type(tool_call), intent(in) :: call
      character(*), intent(in) :: status, output, code
    end subroutine
  end interface
contains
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
      if (execution_deadline_expired()) local%code = 'AGENT_DEADLINE_EXCEEDED'
      results(index)%output = output
      results(index)%error = local%code
      if (associated(observer)) then
        call observer(observer_ctx, calls(index), 'end', string_value(output), string_value(local%code))
      end if
      if (local%failed() .and. .not. primary%failed()) primary = local
    end do
  end subroutine
end module
