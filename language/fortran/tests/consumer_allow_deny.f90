module consumer_support
  use iso_fortran_env, only: int64
  use praxo_types
  use praxo_interfaces
  implicit none
  private
  public :: consumer_model, consumer_tool, consumer_policy, tool_calls, deny_tools

  integer :: tool_calls = 0
  logical :: deny_tools = .false.

  type, extends(model) :: consumer_model
    integer :: calls = 0
  contains
    procedure :: generate => model_generate
  end type

  type, extends(tool) :: consumer_tool
  contains
    procedure :: invoke => tool_invoke
  end type

  type, extends(policy) :: consumer_policy
    logical :: enabled = .true.
  contains
    procedure :: check => policy_check
  end type
contains
  subroutine model_generate(self, req, res, error)
    class(consumer_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    if (.false.) error%code = string_value(req%messages(1)%content)
    self%calls = self%calls + 1
    if (self%calls == 1) then
      res%message = text_message('assistant', '')
      res%message%tool_calls = [tool_call('c1', 'echo', '{"text":"hi"}')]
    else
      res%message = text_message('assistant', 'done')
    end if
    res%usage = usage(1_int64, 1_int64)
  end subroutine

  subroutine tool_invoke(self, arguments, output, error)
    class(consumer_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    if (.false.) error%code = self%spec%name
    tool_calls = tool_calls + 1
    output = arguments
  end subroutine

  function policy_check(self, item) result(result)
    class(consumer_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: result
    result%allowed = self%enabled
    if (deny_tools) then
      if (trim(string_value(item%kind)) == 'tool.invoke') result%allowed = .false.
    end if
  end function
end module

program consumer_allow_deny
  use praxo_types
  use praxo_interfaces
  use praxo_candidate_errors
  use praxo_execution_run
  use consumer_support
  implicit none
  type(consumer_model), target :: provider
  type(consumer_tool), target :: echo
  type(registry), target :: tools
  type(consumer_policy), target :: gate
  type(execution_options) :: options
  type(session) :: state
  type(run_result) :: result
  type(candidate_failure) :: failure, delivery
  type(sdk_error) :: error
  character(8) :: mode
  logical :: ok

  call get_command_argument(1, mode)
  echo%spec = tool_spec('echo', '')
  call tools%register(echo, error)
  if (error%failed()) error stop 3
  state%id = 'consumer'
  allocate(state%messages(0))
  options%base%provider => provider
  options%base%tools => tools
  options%base%gate => gate
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  tool_calls = 0
  deny_tools = trim(mode) == 'deny'
  call execution_run(options, state, 'go', 'consumer', result, failure, delivery)
  if (trim(mode) == 'deny') then
    ok = failure%code == 'AGENT_POLICY_DENIED' .and. tool_calls == 0
    if (.not. ok) then
      print *, 'CONSUMER DENY FAILED', trim(failure%code), tool_calls
      error stop 1
    end if
    print *, 'CONSUMER DENY PASS'
  else
    ok = .not. failure%failed() .and. tool_calls == 1 .and. result%output == 'done'
    if (.not. ok) then
      print *, 'CONSUMER ALLOW FAILED', trim(failure%code), tool_calls, trim(result%output)
      error stop 2
    end if
    print *, 'CONSUMER ALLOW PASS'
  end if
end program

