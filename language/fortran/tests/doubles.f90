module test_doubles
  use praxo_types
  use praxo_interfaces
  use praxo_schema, only: validation_error
  use praxo_stream, only: stream_part
  use praxo_agent, only: agent_options, run_agent, current_correlation, execution_correlation
  implicit none
  character(:), allocatable :: correlation_middleware_run, correlation_middleware_root
  character(:), allocatable :: correlation_middleware_parent, correlation_middleware_session
  integer :: correlation_middleware_calls = 0
  character(:), allocatable :: correlation_tool_run, correlation_tool_root
  character(:), allocatable :: correlation_tool_parent, correlation_tool_session
  integer :: correlation_tool_calls = 0
  character(:), allocatable :: repair_content
  character(:), allocatable :: repair_previous
  integer :: repair_error_count = 0, repair_attempt = 0
  logical :: hook_cancelled = .false.
  integer :: hook_stream_count = 0
  integer :: hook_cancelled_stream_count = 0, hook_cancelled_stream_step = -1
  character(:), allocatable :: hook_cancelled_stream_data
  logical :: hook_fail_stream = .false.
  logical :: hook_fail_cancelled_stream = .false.
  integer :: parallel_calls = 0, parallel_max = 0

  type, extends(model) :: scripted_model
    type(response), allocatable :: script(:)
    type(request) :: last_request
    integer :: calls = 0, fail_at = 0
  contains
    procedure :: generate => generate_script
  end type

  type, extends(tool) :: echo_tool
    integer, pointer :: calls => null()
    logical :: fail = .false.
  contains
    procedure :: invoke => invoke_echo
  end type

  type, extends(model) :: cancel_model
  contains
    procedure :: generate => generate_cancel
  end type

  type, extends(tool) :: cancel_tool
  contains
    procedure :: invoke => invoke_cancel
  end type

  type, extends(policy) :: deny_policy
    character(:), allocatable :: denied_kind
    character(:), allocatable :: error_kind
    integer :: calls = 0
    integer :: tool_calls = 0
    integer :: error_after_calls = 0
  contains
    procedure :: check => check_denial
  end type

  type, extends(model) :: model_correlation_probe
    logical :: issue_tool = .false.
    logical :: fail = .false.
    integer :: calls = 0
    character(:), allocatable :: seen_run, seen_root, seen_parent, seen_session
    character(:), allocatable :: after_run, after_root, after_parent, after_session
    type(agent_options), pointer :: child_options => null()
    type(session), pointer :: child_state => null()
    character(:), allocatable :: child_run_id
    type(run_result) :: child_result
    type(sdk_error) :: child_error
  contains
    procedure :: generate => generate_correlation_probe
  end type

  type, extends(tool) :: tool_correlation_probe
    integer :: calls = 0
    character(:), allocatable :: seen_run, seen_root, seen_parent, seen_session
  contains
    procedure :: invoke => invoke_correlation_probe
  end type

  type, extends(policy) :: policy_correlation_probe
    integer :: calls = 0
    character(:), allocatable :: seen_run, seen_root, seen_parent, seen_session
  contains
    procedure :: check => check_correlation_probe
  end type
  integer :: hook_before_tool_calls = 0
  integer :: hook_after_run_calls = 0
  integer :: hook_before_run_calls = 0
  logical :: hook_mutate_arguments = .false.
  logical :: hook_rename_tool = .false.
  logical :: hook_fail_before_run = .false.
  logical :: hook_fail_after_run = .false.
  character(:), allocatable :: hook_renamed_tool
  character(:), allocatable :: hook_last_name
  character(:), allocatable :: hook_last_arguments
contains
  subroutine repair_fixture(previous, errors, attempt, repaired, error)
    character(*), intent(in) :: previous
    type(validation_error), intent(in) :: errors(:)
    integer, intent(in) :: attempt
    character(:), allocatable, intent(out) :: repaired
    type(sdk_error), intent(out) :: error
    repair_previous = previous
    repair_error_count = size(errors)
    repair_attempt = attempt
    if (attempt < 1 .or. .not. allocated(repair_content)) then
      error%code = 'TEST_REPAIR_FAILURE'
      return
    end if
    repaired = string_value(repair_content)
  end subroutine

  subroutine generate_script(self, req, res, error)
    class(scripted_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    self%calls = self%calls + 1
    self%last_request = req
    if (self%calls == self%fail_at) then
      error%code = 'TEST_MODEL_FAILURE'
    else if (.not. allocated(self%script)) then
      error%code = 'TEST_SCRIPT_EXHAUSTED'
    else if (self%calls > size(self%script)) then
      error%code = 'TEST_SCRIPT_EXHAUSTED'
    else
      res = self%script(self%calls)
    end if
  end subroutine

  subroutine invoke_echo(self, arguments, output, error)
    class(echo_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    if (associated(self%calls)) self%calls = self%calls + 1
    if (self%fail) then
      error%code = 'TEST_TOOL_FAILURE'
    else
      output = arguments
    end if
  end subroutine

  function check_denial(self, item) result(result)
    class(deny_policy), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: result
    self%calls = self%calls + 1
    if (string_value(item%kind) == 'tool.invoke') self%tool_calls = self%tool_calls + 1
    result%allowed = string_value(item%kind) /= string_value(self%denied_kind)
    result%reason = ''
    if (len_trim(string_value(self%error_kind)) > 0) then
      if (string_value(item%kind) == string_value(self%error_kind)) then
        if (self%error_after_calls <= 0 .or. &
            string_value(item%kind) /= 'tool.invoke' .and. self%calls >= self%error_after_calls .or. &
            string_value(item%kind) == 'tool.invoke' .and. self%tool_calls >= self%error_after_calls) then
          result%allowed = .false.
          result%reason = 'POLICY_ERROR'
        end if
      end if
    end if
  end function
  subroutine reset_hooks()
    hook_before_tool_calls = 0
    hook_after_run_calls = 0
    hook_before_run_calls = 0
    hook_mutate_arguments = .false.
    hook_rename_tool = .false.
    hook_fail_before_run = .false.
    hook_fail_after_run = .false.
    hook_renamed_tool = ''
    hook_last_name = ''
    hook_last_arguments = ''
    hook_cancelled = .false.
    hook_stream_count = 0
    hook_cancelled_stream_count = 0
    hook_cancelled_stream_step = -1
    hook_cancelled_stream_data = ''
    hook_fail_stream = .false.
    hook_fail_cancelled_stream = .false.
    parallel_calls = 0
    parallel_max = 0
    correlation_middleware_calls = 0
    correlation_middleware_run = ''
    correlation_middleware_root = ''
    correlation_middleware_parent = ''
    correlation_middleware_session = ''
    correlation_tool_calls = 0
    correlation_tool_run = ''
    correlation_tool_root = ''
    correlation_tool_parent = ''
    correlation_tool_session = ''
  end subroutine

  subroutine generate_cancel(self, req, res, error)
    class(cancel_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    if (.false.) res%message%content = string_value(req%messages(1)%content)
    hook_cancelled = .true.
    res%message = text_message('assistant', 'done')
    error%code = ''
  end subroutine

  subroutine invoke_cancel(self, arguments, output, error)
    class(cancel_tool), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    if (.false.) output = arguments
    hook_cancelled = .true.
    output = 'ok'
    error%code = ''
  end subroutine

  logical function hook_cancel(ctx)
    class(*), pointer, intent(in) :: ctx
    hook_cancel = hook_cancelled
  end function

  subroutine hook_stream(ctx, part, error)
    class(*), pointer, intent(in) :: ctx
    type(stream_part), intent(in) :: part
    type(sdk_error), intent(inout) :: error
    hook_stream_count = hook_stream_count + 1
    if (string_value(part%kind) == 'values' .and. &
        index(string_value(part%data), '"reason":"AGENT_CANCELLED"') > 0) then
      hook_cancelled_stream_count = hook_cancelled_stream_count + 1
      hook_cancelled_stream_step = part%step
      hook_cancelled_stream_data = string_value(part%data)
    end if
    if (hook_fail_stream .and. string_value(part%kind) == 'messages') then
      error%code = 'STREAM_FAILED'
    end if
    if (hook_fail_cancelled_stream .and. string_value(part%kind) == 'values' .and. &
        index(string_value(part%data), '"reason":"AGENT_CANCELLED"') > 0) then
      error%code = 'STREAM_FAILED'
    end if
  end subroutine

  subroutine parallel_hook(ctx, calls, max_parallel, results, error)
    class(*), pointer, intent(in) :: ctx
    type(tool_call), intent(in) :: calls(:)
    integer, intent(in) :: max_parallel
    type(tool_batch_result), allocatable, intent(out) :: results(:)
    type(sdk_error), intent(inout) :: error
    integer :: i
    parallel_calls = size(calls)
    parallel_max = max_parallel
    allocate(results(size(calls)))
    do i = 1, size(calls)
      results(i)%id = calls(i)%id
      results(i)%output = calls(i)%arguments
      results(i)%error = ''
    end do
    error%code = ''
  end subroutine

  subroutine hook_before_run_record(ctx, run_id, prompt, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: run_id, prompt
    type(sdk_error), intent(inout) :: error
    hook_before_run_calls = hook_before_run_calls + 1
    if (len(run_id) < 0) error%code = prompt
  end subroutine

  subroutine hook_before_run_fail(ctx, run_id, prompt, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: run_id, prompt
    type(sdk_error), intent(inout) :: error
    hook_before_run_calls = hook_before_run_calls + 1
    if (len(prompt) < 0) error%code = run_id
    if (hook_fail_before_run) error%code = 'STARTUP_FAILED'
  end subroutine

  subroutine hook_after_run_record(ctx, result, error, hook_error)
    class(*), pointer, intent(in) :: ctx
    type(run_result), intent(in) :: result
    type(sdk_error), intent(in) :: error
    type(sdk_error), intent(inout) :: hook_error
    hook_after_run_calls = hook_after_run_calls + 1
    if (result%steps < 0) hook_error%code = string_value(error%code)
  end subroutine

  subroutine hook_after_run_fail(ctx, result, error, hook_error)
    class(*), pointer, intent(in) :: ctx
    type(run_result), intent(in) :: result
    type(sdk_error), intent(in) :: error
    type(sdk_error), intent(inout) :: hook_error
    hook_after_run_calls = hook_after_run_calls + 1
    if (result%steps < 0) hook_error%code = string_value(error%code)
    if (hook_fail_after_run) hook_error%code = 'CLEANUP_FAILED'
  end subroutine

  subroutine hook_before_tool(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    hook_before_tool_calls = hook_before_tool_calls + 1
    hook_last_name = name
    hook_last_arguments = arguments
    if (len(name) < 0) error%code = arguments
    if (hook_rename_tool) name = hook_renamed_tool
    if (hook_mutate_arguments) arguments = '{"text":"mutated"}'
  end subroutine

  recursive subroutine generate_correlation_probe(self, req, res, error)
    class(model_correlation_probe), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    type(execution_correlation) :: correlation
    if (.false.) res%message = req%messages(1)
    self%calls = self%calls + 1
    call current_correlation(correlation)
    self%seen_run = correlation%run_id
    self%seen_root = correlation%root_run_id
    self%seen_parent = correlation%parent_run_id
    self%seen_session = correlation%session_id
    error%code = ''
    if (self%fail) then
      error%code = 'TEST_MODEL_FAILURE'
      return
    end if
    if (associated(self%child_options) .and. self%calls == 1) then
      call run_agent(self%child_options, self%child_state, 'child', &
        self%child_run_id, self%child_result, self%child_error)
      call current_correlation(correlation)
      self%after_run = correlation%run_id
      self%after_root = correlation%root_run_id
      self%after_parent = correlation%parent_run_id
      self%after_session = correlation%session_id
    end if
    if (self%issue_tool .and. self%calls == 1) then
      res%message = text_message('assistant', '')
      res%message%tool_calls = [tool_call('c1', 'echo', '{}')]
    else
      res%message = text_message('assistant', 'done')
    end if
  end subroutine

  subroutine invoke_correlation_probe(self, arguments, output, error)
    class(tool_correlation_probe), intent(inout) :: self
    character(*), intent(in) :: arguments
    character(:), allocatable, intent(out) :: output
    type(sdk_error), intent(out) :: error
    type(execution_correlation) :: correlation
    self%calls = self%calls + 1
    call current_correlation(correlation)
    self%seen_run = correlation%run_id
    self%seen_root = correlation%root_run_id
    self%seen_parent = correlation%parent_run_id
    self%seen_session = correlation%session_id
    correlation_tool_calls = correlation_tool_calls + 1
    correlation_tool_run = correlation%run_id
    correlation_tool_root = correlation%root_run_id
    correlation_tool_parent = correlation%parent_run_id
    correlation_tool_session = correlation%session_id
    output = arguments
    error%code = ''
  end subroutine

  function check_correlation_probe(self, item) result(result)
    class(policy_correlation_probe), intent(inout) :: self
    type(action), intent(in) :: item
    type(decision) :: result
    type(execution_correlation) :: correlation
    if (.false.) result%reason = item%kind
    self%calls = self%calls + 1
    call current_correlation(correlation)
    self%seen_run = correlation%run_id
    self%seen_root = correlation%root_run_id
    self%seen_parent = correlation%parent_run_id
    self%seen_session = correlation%session_id
    result%allowed = .true.
    result%reason = 'ok'
  end function

  subroutine hook_correlation_before_run(ctx, run_id, prompt, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: run_id, prompt
    type(sdk_error), intent(inout) :: error
    type(execution_correlation) :: correlation
    if (.false.) then
      if (associated(ctx)) error%code = run_id//prompt
    end if
    correlation_middleware_calls = correlation_middleware_calls + 1
    call current_correlation(correlation)
    correlation_middleware_run = correlation%run_id
    correlation_middleware_root = correlation%root_run_id
    correlation_middleware_parent = correlation%parent_run_id
    correlation_middleware_session = correlation%session_id
    error%code = ''
  end subroutine

  subroutine hook_correlation_before_tool(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    type(execution_correlation) :: correlation
    if (.false.) then
      if (associated(ctx)) error%code = name//arguments
    end if
    correlation_middleware_calls = correlation_middleware_calls + 1
    call current_correlation(correlation)
    correlation_middleware_run = correlation%run_id
    correlation_middleware_root = correlation%root_run_id
    correlation_middleware_parent = correlation%parent_run_id
    correlation_middleware_session = correlation%session_id
    error%code = ''
  end subroutine

end module
