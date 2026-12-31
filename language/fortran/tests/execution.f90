module execution_fixtures
  use iso_fortran_env, only: int64, real64
  use praxo_types
  use praxo_interfaces
  use praxo_execution
  implicit none
  private
  public :: noop_delta, edit_echo, edit_arguments
  public :: exec_observer, exec_complete, exec_deliver
  public :: set_complete_failure, set_deliver_failure
  public :: reset_observation, observed_start, observed_end, saw_fail, saw_ok, ok_value
  public :: recording_wrapper, outer_wrapper
  public :: after_run_cleanup, set_cleanup_failure, cleanup_saw
  public :: timed_model, failing_outcome_ledger

  type, extends(model) :: recording_wrapper
    class(model), pointer :: inner => null()
    character(:), allocatable :: log
  contains
    procedure :: generate => wrapper_generate
    procedure :: generate_stream => wrapper_stream
  end type

  type, extends(model) :: outer_wrapper
    class(model), pointer :: target => null()
    character(:), allocatable :: log
  contains
    procedure :: generate => outer_generate
    procedure :: generate_stream => outer_stream
  end type

  type, extends(model) :: timed_model
    character(:), allocatable :: content
    real(real64) :: delay = 0.0_real64
    real(real64) :: seen_remaining = -1.0_real64
    logical :: seen_owned = .false.
    integer :: calls = 0
  contains
    procedure :: generate => timed_generate
  end type

  type, extends(outcome_ledger) :: failing_outcome_ledger
    character(:), allocatable :: code
    integer :: calls = 0
  contains
    procedure :: record_outcome => failing_outcome_record
  end type

  character(:), allocatable :: complete_failure_code, deliver_failure_code
  character(:), allocatable :: cleanup_saw
  logical :: cleanup_failure = .false.
  integer :: observed_start = 0, observed_end = 0
  logical :: saw_fail = .false., saw_ok = .false.
  character(:), allocatable :: ok_value
contains
  subroutine timed_generate(self, req, res, error)
    class(timed_model), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    if (.false.) res = response_of(req)
    self%calls = self%calls + 1
    self%seen_remaining = execution_deadline_remaining()
    self%seen_owned = execution_deadline_owned()
    if (self%delay > 0.0_real64) call busy_wait(self%delay)
    res%message = text_message('assistant', string_value(self%content))
    res%usage = usage(1_int64, 1_int64)
    error%code = ''
  end subroutine

  function response_of(req) result(res)
    type(request), intent(in) :: req
    type(response) :: res
    if (size(req%messages) < 0) res%message = text_message('assistant', '')
  end function

  subroutine busy_wait(seconds)
    real(real64), intent(in) :: seconds
    integer(int64) :: count, rate, count_max, start_count, elapsed
    call system_clock(count, rate, count_max)
    if (rate <= 0_int64) return
    start_count = count
    do
      call system_clock(count)
      elapsed = count - start_count
      if (elapsed < 0_int64) elapsed = count_max - start_count + count + 1_int64
      if (real(elapsed, real64) / real(rate, real64) >= seconds) exit
    end do
  end subroutine

  subroutine failing_outcome_record(self, record, error)
    class(failing_outcome_ledger), intent(inout) :: self
    type(outcome_record), intent(in) :: record
    type(sdk_error), intent(inout) :: error
    if (len_trim(string_value(record%run_id)) < 0) error%code = string_value(record%reason)
    self%calls = self%calls + 1
    if (allocated(self%code)) then
      if (len_trim(self%code) > 0) error%code = string_value(self%code)
    end if
  end subroutine
  subroutine noop_delta(ctx, delta, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: delta
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = delta
    end if
    if (len(delta) < 0) error%code = delta
  end subroutine

  subroutine edit_arguments(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = name
    end if
    if (trim(name) == 'echo') arguments = '{"text":"edited"}'
    error%code = ''
  end subroutine

  subroutine edit_echo(ctx, name, arguments, error)
    class(*), pointer, intent(in) :: ctx
    character(:), allocatable, intent(inout) :: name, arguments
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = name
    end if
    if (trim(name) == 'echo') then
      name = 'replacement'
      arguments = '{"text":"edited"}'
    end if
  end subroutine

  subroutine reset_observation()
    observed_start = 0
    observed_end = 0
    saw_fail = .false.
    saw_ok = .false.
    ok_value = ''
  end subroutine

  subroutine exec_observer(ctx, call, status, output, code)
    class(*), pointer, intent(in) :: ctx
    type(tool_call), intent(in) :: call
    character(*), intent(in) :: status, output, code
    if (.false.) then
      if (associated(ctx)) ok_value = code
    end if
    if (trim(status) == 'start') observed_start = observed_start + 1
    if (trim(status) /= 'end') return
    observed_end = observed_end + 1
    if (trim(call%name) == 'fail') saw_fail = .true.
    if (trim(call%name) == 'ok') then
      saw_ok = .true.
      ok_value = output
    end if
  end subroutine

  subroutine set_complete_failure(code)
    character(*), intent(in) :: code
    complete_failure_code = code
  end subroutine

  subroutine set_deliver_failure(code)
    character(*), intent(in) :: code
    deliver_failure_code = code
  end subroutine

  subroutine set_cleanup_failure(value)
    logical, intent(in) :: value
    cleanup_failure = value
  end subroutine

  subroutine after_run_cleanup(ctx, result, error, hook_error)
    class(*), pointer, intent(in) :: ctx
    type(run_result), intent(in) :: result
    type(sdk_error), intent(in) :: error
    type(sdk_error), intent(inout) :: hook_error
    if (.false.) then
      if (associated(ctx)) hook_error%code = result%output
    end if
    cleanup_saw = string_value(error%code)
    if (cleanup_failure) hook_error%code = 'TEST_CLEANUP_FAILURE'
  end subroutine

  subroutine exec_complete(ctx, result, error)
    class(*), pointer, intent(in) :: ctx
    type(run_result), intent(in) :: result
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = result%output
    end if
    if (allocated(complete_failure_code)) then
      if (len_trim(complete_failure_code) > 0) error%code = complete_failure_code
    end if
  end subroutine

  subroutine exec_deliver(ctx, result, error)
    class(*), pointer, intent(in) :: ctx
    type(run_result), intent(in) :: result
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = result%output
    end if
    if (allocated(deliver_failure_code)) then
      if (len_trim(deliver_failure_code) > 0) error%code = deliver_failure_code
    end if
  end subroutine

  subroutine wrapper_generate(self, req, res, error)
    class(recording_wrapper), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    self%log = string_value(self%log)//'G'
    if (associated(self%inner)) then
      call self%inner%generate(req, res, error)
    else
      error%code = 'INVALID_REQUEST'
    end if
  end subroutine

  subroutine wrapper_stream(self, req, on_delta, ctx, res, error)
    class(recording_wrapper), intent(inout) :: self
    type(request), intent(in) :: req
    procedure(delta_interface) :: on_delta
    class(*), pointer, intent(in) :: ctx
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    self%log = string_value(self%log)//'S'
    if (associated(self%inner)) then
      call self%inner%generate_stream(req, on_delta, ctx, res, error)
    else
      error%code = 'INVALID_REQUEST'
    end if
  end subroutine

  subroutine outer_generate(self, req, res, error)
    class(outer_wrapper), intent(inout) :: self
    type(request), intent(in) :: req
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    self%log = string_value(self%log)//'G'
    if (associated(self%target)) then
      call self%target%generate(req, res, error)
    else
      error%code = 'INVALID_REQUEST'
    end if
  end subroutine

  subroutine outer_stream(self, req, on_delta, ctx, res, error)
    class(outer_wrapper), intent(inout) :: self
    type(request), intent(in) :: req
    procedure(delta_interface) :: on_delta
    class(*), pointer, intent(in) :: ctx
    type(response), intent(out) :: res
    type(sdk_error), intent(out) :: error
    self%log = string_value(self%log)//'S'
    if (associated(self%target)) then
      call self%target%generate_stream(req, on_delta, ctx, res, error)
    else
      error%code = 'INVALID_REQUEST'
    end if
  end subroutine
end module

program execution_tests
  use iso_fortran_env, only: int64, real64
  use praxo_types
  use praxo_interfaces
  use praxo_candidate_errors
  use praxo_execution
  use praxo_execution_run
  use praxo_runtime, only: recording_sink
  use test_doubles
  use execution_fixtures
  implicit none
  type(scripted_model), target :: providers(6)
  type(registry), target :: regs(4)
  type(echo_tool), target :: samples(5)
  type(recording_wrapper), target :: mid1, mid2
  type(outer_wrapper), target :: top1, top2
  type(recording_sink), target :: sink
  type(deny_policy), target :: gate_allow
  type(execution_options) :: options
  type(execution_terminal) :: term
  type(execution_ledger) :: ledger
  type(execution_outcome) :: outcome
  type(execution_metric) :: metric
  type(timed_model), target :: timed
  type(memory_outcome_ledger), target :: outcomes
  type(failing_outcome_ledger), target :: bad_outcomes
  type(outcome_record) :: record
  type(outcome_record), allocatable :: stored(:)
  logical :: found
  type(candidate_failure) :: failure, delivery
  type(session) :: state
  type(run_result) :: result
  type(sdk_error) :: reg_error, local
  character(:), allocatable :: labels(:)
  integer, target :: calls(5)
  integer :: failures, checks, index
  logical :: ok

  failures = 0
  checks = 0
  state%id = 'exec'
  allocate(state%messages(0))
  calls = 0

  call direct_response(providers(1), 'done')
  samples(1)%spec = tool_spec('echo', '')
  samples(1)%calls => calls(1)
  samples(2)%spec = tool_spec('replacement', '')
  samples(2)%calls => calls(2)
  samples(3)%spec = tool_spec('untouched', '')
  samples(3)%calls => calls(3)
  call regs(1)%register(samples(1), reg_error)
  call regs(1)%register(samples(2), reg_error)
  call regs(1)%register(samples(3), reg_error)
  providers(1) = scripted_model()
  allocate(providers(1)%script(2))
  providers(1)%script(1)%message = text_message('assistant', 'proposal')
  providers(1)%script(1)%message%tool_calls = [ &
    tool_call('original-id', 'echo', '{"text":"original"}'), &
    tool_call('untouched-id', 'untouched', '{"value":"untouched"}')]
  providers(1)%script(1)%usage = usage(1_int64, 1_int64)
  providers(1)%script(2)%message = text_message('assistant', 'done')
  providers(1)%script(2)%usage = usage(1_int64, 1_int64)
  call prepare(options, providers(1), regs(1), [character(len=11) :: 'echo', 'replacement', 'untouched'])
  allocate(options%base%middleware(1))
  options%base%middleware(1)%before_tool => edit_echo
  call execution_run(options, state, 'go', 'exec01', result, failure, delivery)
  call check(.not. failure%failed() .and. result%output == 'done', 'EXEC-01 run completes')
  call check(calls(2) == 1 .and. calls(1) == 0, 'EXEC-01 effective tool invoked')
  call check(calls(3) == 1, 'EXEC-01 untouched tool invoked')
  index = size(providers(1)%last_request%messages)
  call check(index == 4, 'EXEC-01 four history messages')
  if (index == 4) then
    call check(providers(1)%last_request%messages(2)%content == 'proposal', 'EXEC-01 proposal content kept')
    call check(providers(1)%last_request%messages(2)%tool_calls(1)%name == 'replacement', &
      'EXEC-01 final name in history')
    call check(providers(1)%last_request%messages(2)%tool_calls(1)%arguments == '{"text":"edited"}', &
      'EXEC-01 final arguments in history')
    call check(providers(1)%last_request%messages(3)%tool_call_id == 'original-id', &
      'EXEC-01 result id matches final call')
    call check(providers(1)%last_request%messages(3)%content == '{"text":"edited"}', &
      'EXEC-01 result content matches final call')
    call check(providers(1)%last_request%messages(4)%tool_call_id == 'untouched-id', &
      'EXEC-01 untouched result id')
  end if
  call check(providers(1)%script(1)%message%tool_calls(1)%name == 'echo', &
    'EXEC-01 original proposal not mutated')

  call direct_response(providers(2), 'shared')
  mid1%inner => providers(2)
  top1%target => mid1
  top1%log = ''
  mid1%log = ''
  call prepare(options, top1, regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  call execution_run(options, state, 'go', 'exec02a', result, failure, delivery)
  call check(.not. failure%failed() .and. result%output == 'shared', 'EXEC-02 non-stream completes')
  call check(top1%log == 'G' .and. mid1%log == 'G', 'EXEC-02 non-stream wrapper order')
  call direct_response(providers(3), 'shared')
  mid2%inner => providers(3)
  top2%target => mid2
  top2%log = ''
  mid2%log = ''
  call prepare(options, top2, regs(1), [character(len=1) ::])
  options%base%delta%callback => noop_delta
  call execution_run(options, state, 'go', 'exec02b', result, failure, delivery)
  call check(.not. failure%failed() .and. result%output == 'shared', 'EXEC-02 stream completes')
  call check(top2%log == 'S' .and. mid2%log == 'S', 'EXEC-02 stream wrapper order preserved')

  samples(4)%spec = tool_spec('fail', '')
  samples(4)%calls => calls(4)
  samples(4)%fail = .true.
  samples(5)%spec = tool_spec('ok', '')
  samples(5)%calls => calls(5)
  samples(5)%fail = .false.
  call regs(2)%register(samples(4), reg_error)
  call regs(2)%register(samples(5), reg_error)
  providers(4) = scripted_model()
  allocate(providers(4)%script(1))
  providers(4)%script(1)%message = text_message('assistant', '')
  providers(4)%script(1)%message%tool_calls = [ &
    tool_call('one', 'fail', '{}'), tool_call('two', 'ok', '{"value":"ok"}')]
  providers(4)%script(1)%usage = usage(1_int64, 1_int64)
  call reset_observation()
  call prepare(options, providers(4), regs(2), [character(len=4) :: 'fail', 'ok'])
  options%observer => exec_observer
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec03', result, failure, delivery)
  call check(failure%code == 'TOOL_INVOCATION_FAILED', 'EXEC-03 first tool failure primary')
  call check(calls(4) == 1 .and. calls(5) == 1, 'EXEC-03 every batch outcome executed')
  call check(observed_start == 2 .and. observed_end == 2, 'EXEC-03 every batch outcome observed')
  call check(saw_fail .and. saw_ok .and. ok_value == '{"value":"ok"}', 'EXEC-03 later outcome value observed')
  call check(count_events(sink, 'run.failed') == 1 .and. count_events(sink, 'run.completed') == 0, &
    'EXEC-03 one terminal failure event')

  call reset_hooks()
  call direct_response(providers(5), 'cancel')
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  hook_cancelled = .true.
  options%base%cancelled => hook_cancel
  options%base%on_stream => hook_stream
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec04', result, failure, delivery)
  call check(failure%code == 'AGENT_CANCELLED', 'EXEC-04 accepted cancellation reported')
  call check(providers(5)%calls == 0, 'EXEC-04 pre-commit cancellation blocks model')
  call check(count_events(sink, 'run.started') == 1 .and. count_events(sink, 'run.failed') == 1, &
    'EXEC-04 single terminal event after cancellation')
  call check(count_events(sink, 'run.completed') == 0, 'EXEC-04 cancellation not lost to completion')
  call check(hook_cancelled_stream_count == 1 .and. hook_cancelled_stream_step == 0, &
    'EXEC-04 cancellation stream projection')
  call check(hook_cancelled_stream_data == '{"status":"cancelled","reason":"AGENT_CANCELLED"}', &
    'EXEC-04 cancellation projection data')

  call reset_hooks()
  call direct_response(providers(5), 'cancel')
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  hook_cancelled = .true.
  hook_fail_cancelled_stream = .true.
  options%base%cancelled => hook_cancel
  options%base%on_stream => hook_stream
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec04b', result, failure, delivery)
  call check(failure%code == 'AGENT_CANCELLED', 'EXEC-04 stream failure preserves cancellation')
  call check(hook_cancelled_stream_count == 1, 'EXEC-04 cancellation projection attempted once')
  call check(count_events(sink, 'run.failed') == 1, 'EXEC-04 stream failure terminal event')
  call execution_terminal_init(term)
  call execution_terminal_begin(term)
  call execution_terminal_cancel(term)
  ok = execution_terminal_commit(term, 'completed')
  call check(.not. ok .and. execution_terminal_state(term) == 'failed', &
    'EXEC-04 pre-commit cancellation wins')
  call check(.not. execution_terminal_commit(term, 'failed'), 'EXEC-04 terminal commits once')
  call execution_terminal_init(term)
  call execution_terminal_begin(term)
  ok = execution_terminal_commit(term, 'completed')
  call execution_terminal_cancel(term)
  call check(ok .and. execution_terminal_state(term) == 'completed', &
    'EXEC-04 committed completion cannot be cancelled')

  call execution_ledger_init(ledger)
  call execution_ledger_primary(ledger, 'TOOL_INVOCATION_FAILED', 'tool.invoke')
  call execution_ledger_secondary(ledger, 'EXECUTION_CLEANUP_FAILED')
  call execution_ledger_secondary(ledger, 'HOOK_FAILED')
  call check(execution_ledger_failed(ledger), 'EXEC-05 ledger reports failure')
  call check(ledger%primary == 'TOOL_INVOCATION_FAILED', 'EXEC-05 primary error preserved')
  call check(execution_ledger_reported(ledger) == 'TOOL_INVOCATION_FAILED', &
    'EXEC-05 cleanup failure is secondary')
  call execution_ledger_init(ledger)
  call execution_ledger_secondary(ledger, 'EXECUTION_CLEANUP_FAILED')
  call check(execution_ledger_reported(ledger) == 'EXECUTION_CLEANUP_FAILED', &
    'EXEC-05 boundary reported without primary')

  providers(5) = scripted_model()
  providers(5)%fail_at = 1
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  allocate(options%base%middleware(1))
  options%base%middleware(1)%after_run => after_run_cleanup
  call set_cleanup_failure(.true.)
  cleanup_saw = ''
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec05a', result, failure, delivery)
  call check(failure%code == 'AGENT_MODEL_FAILED', 'EXEC-05 loop keeps primary tool/model error')
  call check(cleanup_saw == 'TEST_MODEL_FAILURE', 'EXEC-05 cleanup sees primary error')
  call check(size(failure%secondary) >= 1, 'EXEC-05 cleanup failure retained as secondary')
  if (size(failure%secondary) >= 1) then
    call check(any(failure%secondary == 'TEST_CLEANUP_FAILURE'), &
      'EXEC-05 cleanup secondary code preserved')
  end if
  call check(count_events(sink, 'run.failed') == 1 .and. count_events(sink, 'run.completed') == 0, &
    'EXEC-05 cleanup failure does not replace terminal')
  call direct_response(providers(5), 'clean')
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  allocate(options%base%middleware(1))
  options%base%middleware(1)%after_run => after_run_cleanup
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec05b', result, failure, delivery)
  call check(failure%code == 'HOOK_FAILED', 'EXEC-05 cleanup boundary reported without primary')
  call check(count_events(sink, 'run.failed') == 1, 'EXEC-05 cleanup-only failure is terminal')
  call set_cleanup_failure(.false.)

  call direct_response(providers(2), 'done')
  call prepare(options, providers(2), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  call set_complete_failure('TEST_COMPLETION_FAILURE')
  options%on_complete => exec_complete
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec06a', result, failure, delivery)
  call check(failure%code == 'SINK_DELIVERY_FAILED', 'EXEC-06 pre-accept delivery classified')
  call check(count_events(sink, 'run.failed') == 1 .and. count_events(sink, 'run.completed') == 0, &
    'EXEC-06 pre-accept delivery fails run once')

  call direct_response(providers(3), 'kept')
  call prepare(options, providers(3), regs(1), [character(len=1) ::])
  options%scope_provided = .true.
  call set_complete_failure('')
  call set_deliver_failure('TEST_DELIVERY_FAILURE')
  options%on_complete => exec_complete
  options%on_deliver => exec_deliver
  call prepare_sink(sink)
  options%base%events => sink
  call execution_run(options, state, 'go', 'exec06b', result, failure, delivery)
  call check(.not. failure%failed(), 'EXEC-06 post-accept delivery keeps run valid')
  call check(result%output == 'kept', 'EXEC-06 post-accept result preserved')
  call check(delivery%code == 'SINK_DELIVERY_FAILED', 'EXEC-06 delivery failure reported separately')
  call check(count_events(sink, 'run.completed') == 1 .and. count_events(sink, 'run.failed') == 0, &
    'EXEC-06 no opposite terminal event')

  call direct_response(providers(2), 'unused')
  gate_allow%denied_kind = ''
  options = execution_options()
  options%base%provider => providers(2)
  options%base%tools => regs(1)
  options%base%gate => gate_allow
  options%base%require_tool_scope = .true.
  options%allow_all_tools = .true.
  call execution_run(options, state, 'go', 'gov05', result, failure, delivery)
  call check(failure%code == 'AGENT_TOOL_SCOPE_REQUIRED', &
    'GOV-05 require tool scope defeats all-tools opt-out')
  call check(failure%category == 'configuration' .and. failure%operation == 'run.validate', &
    'GOV-05 require scope classification')
  call check(providers(2)%calls == 0, 'GOV-05 require scope blocks model')

  options%base%gate => null()
  options%base%require_tool_scope = .false.
  options%base%require_policy = .true.
  options%allow_no_policy = .true.
  call execution_run(options, state, 'go', 'gov05', result, failure, delivery)
  call check(failure%code == 'AGENT_POLICY_REQUIRED', 'GOV-05 require policy defeats opt-out')
  call check(providers(2)%calls == 0, 'GOV-05 require policy blocks model')

  call direct_response(providers(6), 'unused')
  gate_allow%denied_kind = ''
  gate_allow%error_kind = 'model.generate'
  gate_allow%error_after_calls = 1
  options = execution_options()
  options%base%provider => providers(6)
  options%base%tools => regs(1)
  options%base%gate => gate_allow
  options%scope_provided = .true.
  allocate(character(len=1) :: options%scope(0))
  call execution_run(options, state, 'go', 'gov05-policy-error', result, failure, delivery)
  call check(failure%code == 'POLICY_ERROR' .and. failure%category == 'governance' .and. &
    failure%operation == 'policy.authorize', 'GOV-05 model policy backend error classified')
  call check(providers(6)%calls == 0, 'GOV-05 model policy backend error zero model calls')
  gate_allow%error_kind = ''
  gate_allow%error_after_calls = 0

  providers(6) = scripted_model()
  allocate(providers(6)%script(2))
  providers(6)%script(1)%message = text_message('assistant', '')
  if (allocated(providers(6)%script(1)%message%tool_calls)) &
    deallocate(providers(6)%script(1)%message%tool_calls)
  allocate(providers(6)%script(1)%message%tool_calls(1))
  providers(6)%script(1)%message%tool_calls(1) = &
    tool_call('c1', 'echo', '{"text":"original"}')
  providers(6)%script(1)%usage = usage(1_int64, 1_int64)
  providers(6)%script(2)%message = text_message('assistant', 'done')
  providers(6)%script(2)%usage = usage(1_int64, 1_int64)
  call prepare(options, providers(6), regs(1), [character(len=4) :: 'echo'])
  options%base%gate => gate_allow
  gate_allow%denied_kind = ''
  gate_allow%error_kind = 'tool.invoke'
  gate_allow%error_after_calls = 2
  allocate(options%base%middleware(1))
  options%base%middleware(1)%before_tool => edit_arguments
  index = calls(1)
  call execution_run(options, state, 'go', 'gov05-final-policy-error', result, failure, delivery)
  call check(failure%code == 'POLICY_ERROR' .and. failure%category == 'governance' .and. &
    failure%operation == 'policy.authorize', 'GOV-05 final policy backend error classified')
  call check(calls(1) == index .and. providers(6)%calls == 1 .and. gate_allow%tool_calls == 2, &
    'GOV-05 final policy backend error zero tool effects')
  gate_allow%error_kind = ''
  gate_allow%error_after_calls = 0

  call direct_response(providers(2), 'no tools')
  options = execution_options()
  options%base%provider => providers(2)
  options%base%tools => regs(1)
  options%base%gate => gate_allow
  options%base%require_tool_scope = .true.
  options%scope_provided = .true.
  allocate(character(len=1) :: options%scope(0))
  call execution_run(options, state, 'go', 'gov02', result, failure, delivery)
  call check(.not. failure%failed() .and. result%output == 'no tools', &
    'GOV-02 explicit empty scope allows zero tools with required scope')

  timed = timed_model()
  timed%content = 'timed'
  timed%delay = 0.0_real64
  call memory_outcome_ledger_init(outcomes)
  call prepare(options, timed, regs(1), [character(len=1) ::])
  options%base%deadline = 1.0_real64
  options%base%outcome_ledger => outcomes
  call execution_run(options, state, 'go', 'exec07', result, failure, delivery)
  call check(.not. failure%failed() .and. result%output == 'timed', &
    'EXEC-07 deadline success run completes')
  call check(timed%seen_remaining > 0.0_real64 .and. timed%seen_owned, &
    'EXEC-07 deadline context propagated to model')
  call check(.not. execution_deadline_expired() .and. .not. execution_deadline_owned(), &
    'EXEC-07 deadline context cleared after run')
  call check(.not. execution_deadline_active(), 'EXEC-07 deadline context inactive after run')
  call memory_outcome_ledger_records(outcomes, stored)
  call check(size(stored) == 1, 'EXEC-07 ledger records one outcome')
  if (size(stored) == 1) then
    call check(stored(1)%state == 'succeeded' .and. stored(1)%reason == 'OK', &
      'EXEC-07 success outcome state and reason')
    call check(stored(1)%effect_certainty == EFFECT_UNKNOWN .and. &
      .not. stored(1)%retry_authorized, 'EXEC-07 outcome defaults unknown and not retryable')
  end if
  call memory_outcome_ledger_load(outcomes, 'exec07', record, found)
  call check(found .and. record%session_id == 'exec', 'EXEC-07 ledger loads recorded outcome')

  timed = timed_model()
  timed%content = 'late'
  timed%delay = 0.08_real64
  call memory_outcome_ledger_init(outcomes)
  call prepare(options, timed, regs(1), [character(len=1) ::])
  options%base%deadline = 0.02_real64
  options%base%outcome_ledger => outcomes
  call execution_run(options, state, 'go', 'exec08', result, failure, delivery)
  call check(failure%code == 'AGENT_DEADLINE_EXCEEDED' .and. &
    failure%category == 'lifecycle' .and. failure%operation == 'run.execute', &
    'EXEC-08 expired deadline classified')
  call check(timed%calls == 1, 'EXEC-08 model invoked before deadline expiry')
  call check(.not. execution_deadline_expired() .and. .not. execution_deadline_active(), &
    'EXEC-08 expired deadline context cleared')
  call memory_outcome_ledger_records(outcomes, stored)
  call check(size(stored) == 1, 'EXEC-08 ledger records deadline failure')
  if (size(stored) == 1) then
    call check(stored(1)%state == 'failed' .and. &
      stored(1)%reason == 'AGENT_DEADLINE_EXCEEDED', 'EXEC-08 deadline ledger outcome')
  end if

  call direct_response(providers(2), 'unused')
  call memory_outcome_ledger_init(outcomes)
  call prepare(options, providers(2), regs(1), [character(len=1) ::])
  options%base%deadline = 0.0_real64
  options%base%outcome_ledger => outcomes
  call execution_run(options, state, 'go', 'exec08z', result, failure, delivery)
  call check(failure%code == 'AGENT_DEADLINE_EXCEEDED', &
    'EXEC-08 nonpositive deadline rejected immediately')
  call check(providers(2)%calls == 0, 'EXEC-08 nonpositive deadline blocks model')
  call memory_outcome_ledger_records(outcomes, stored)
  call check(size(stored) == 0, 'EXEC-08 nonpositive deadline records no outcome')

  call direct_response(providers(5), 'cancel')
  call memory_outcome_ledger_init(outcomes)
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%base%deadline = -1.0_real64
  options%base%outcome_ledger => outcomes
  hook_cancelled = .true.
  options%base%cancelled => hook_cancel
  call execution_run(options, state, 'go', 'exec09', result, failure, delivery)
  call check(failure%code == 'AGENT_CANCELLED', 'EXEC-09 cancellation reported')
  call memory_outcome_ledger_records(outcomes, stored)
  call check(size(stored) == 1, 'EXEC-09 ledger records cancellation')
  if (size(stored) == 1) then
    call check(stored(1)%state == 'cancelled' .and. stored(1)%reason == 'AGENT_CANCELLED', &
      'EXEC-09 cancelled ledger outcome')
  end if
  options%base%cancelled => null()

  providers(5) = scripted_model()
  providers(5)%fail_at = 1
  bad_outcomes%code = 'OUTCOME_LEDGER_FAILED'
  bad_outcomes%calls = 0
  call prepare(options, providers(5), regs(1), [character(len=1) ::])
  options%base%deadline = -1.0_real64
  options%base%outcome_ledger => bad_outcomes
  call execution_run(options, state, 'go', 'exec10', result, failure, delivery)
  call check(failure%code == 'AGENT_MODEL_FAILED', &
    'EXEC-10 ledger failure preserves primary error')
  call check(bad_outcomes%calls == 1, 'EXEC-10 ledger invoked once')
  call check(size(failure%secondary) >= 1, 'EXEC-10 ledger failure retained as secondary')
  if (size(failure%secondary) >= 1) then
    call check(any(failure%secondary == 'OUTCOME_LEDGER_FAILED'), &
      'EXEC-10 ledger secondary code preserved')
  end if
  options%base%outcome_ledger => null()

  call execution_ledger_init(ledger)
  call execution_ledger_primary(ledger, 'TOOL_INVOCATION_FAILED', 'tool.invoke')
  call execution_ledger_secondary(ledger, 'EXECUTION_CLEANUP_FAILED')
  call execution_ledger_secondary(ledger, 'EXECUTION_CLEANUP_FAILED')
  call check(size(ledger%secondary) == 1, 'EXEC-10 duplicate secondary code deduplicated')

  record%run_id = 'run-1'
  record%session_id = 's1'
  record%state = 'failed'
  record%reason = 'AGENT_CANCELLED'
  record%effect_certainty = EFFECT_UNKNOWN
  record%retry_authorized = .false.
  call check(execution_outcome_valid(record), 'OUT-01 valid outcome record accepted')
  record%retry_authorized = .true.
  call check(.not. execution_outcome_valid(record), 'OUT-01 retry requires known effect')
  call memory_outcome_ledger_init(outcomes)
  local%code = ''
  call memory_outcome_ledger_record(outcomes, record, local)
  call check(local%failed(), 'OUT-01 invalid retry rejected by memory ledger')
  record%effect_certainty = EFFECT_COMMITTED
  call check(execution_outcome_valid(record), 'OUT-01 committed retryable outcome valid')
  record%state = 'bogus'
  call check(.not. execution_outcome_valid(record), 'OUT-01 invalid state rejected')
  record%state = 'succeeded'
  record%reason = ''
  call check(.not. execution_outcome_valid(record), 'OUT-01 empty reason rejected')
  record%reason = 'OK'
  record%effect_certainty = 'maybe'
  call check(.not. execution_outcome_valid(record), 'OUT-01 invalid effect certainty rejected')
  record%effect_certainty = EFFECT_NO_EFFECT
  record%run_id = ''
  call check(.not. execution_outcome_valid(record), 'OUT-01 empty run id rejected')

  call execution_outcome_from_evidence('cancelled', 'AGENT_CANCELLED', '', outcome)
  call check(outcome%effect == EFFECT_UNKNOWN .and. outcome%state == 'cancelled', &
    'ERR-03 cancellation does not prove effects')
  call execution_outcome_from_evidence('failed', 'AGENT_DEADLINE_EXCEEDED', '', outcome)
  call check(outcome%effect == EFFECT_UNKNOWN, 'ERR-03 deadline does not prove zero effects')
  call execution_outcome_from_evidence('completed', '', EFFECT_COMMITTED, outcome)
  call check(outcome%effect == EFFECT_COMMITTED, 'ERR-03 explicit committed evidence')
  call execution_outcome_from_evidence('failed', 'AGENT_CANCELLED', EFFECT_NO_EFFECT, outcome)
  call check(outcome%effect == EFFECT_NO_EFFECT .and. outcome%reason == 'AGENT_CANCELLED', &
    'ERR-03 explicit no-effect evidence overrides code')

  labels = [character(len=16) :: 'code', 'category', 'operation']
  call check(execution_metric_labels_valid(labels), 'OBS-01 bounded labels accepted')
  labels = [character(len=16) :: 'code', 'run_id']
  call check(.not. execution_metric_labels_valid(labels), 'OBS-01 run id rejected')
  labels = [character(len=16) :: 'message']
  call check(.not. execution_metric_labels_valid(labels), 'OBS-01 message rejected')
  labels = [character(len=16) :: 'tool']
  call check(.not. execution_metric_labels_valid(labels), 'OBS-01 tool name rejected')
  labels = [character(len=16) :: 'url']
  call check(.not. execution_metric_labels_valid(labels), 'OBS-01 url rejected')
  labels = [character(len=16) :: 'arguments']
  call check(.not. execution_metric_labels_valid(labels), 'OBS-01 arguments rejected')
  metric = execution_metric_for('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke')
  call check(metric%code == 'TOOL_INVOCATION_FAILED' .and. metric%category == 'tool' .and. &
    metric%operation == 'tool.invoke', 'OBS-01 metric carries bounded fields')
  call check(PRAXO_EXECUTION_SPEC_VERSION == '0.4.0', 'EXEC spec version declared')
  call check(PRAXO_SPEC_VERSION == '0.5.0', 'primary SPEC_VERSION declared')

  if (failures == 0) then
    print '(a,i0,a)', 'Fortran execution: ', checks, ' checks passed'
  else
    print '(a,i0,a)', 'Fortran execution: ', failures, ' failures'
    error stop 1
  end if
contains
  subroutine prepare(target, provider, tools_ptr, scope)
    type(execution_options), intent(out) :: target
    class(model), pointer, intent(in) :: provider
    type(registry), pointer, intent(in) :: tools_ptr
    character(*), intent(in) :: scope(:)
    target%base%provider => provider
    target%base%tools => tools_ptr
    target%allow_no_policy = .true.
    target%scope_provided = .true.
    target%scope = execution_copy_names(scope)
  end subroutine

  subroutine prepare_sink(target)
    type(recording_sink), intent(out) :: target
    if (allocated(target%items)) deallocate(target%items)
  end subroutine

  subroutine direct_response(target, text)
    type(scripted_model), intent(inout) :: target
    character(*), intent(in) :: text
    target = scripted_model()
    allocate(target%script(1))
    target%script(1)%message = text_message('assistant', text)
    target%script(1)%usage = usage(1_int64, 1_int64)
  end subroutine

  integer function count_events(target, kind) result(total)
    type(recording_sink), intent(in) :: target
    character(*), intent(in) :: kind
    total = 0
    if (.not. allocated(target%items)) return
    do index = 1, size(target%items)
      if (target%items(index)%kind == kind) total = total + 1
    end do
  end function

  subroutine check(condition, label)
    logical, intent(in) :: condition
    character(*), intent(in) :: label
    checks = checks + 1
    if (condition) return
    failures = failures + 1
    print '(a)', 'FAIL: '//label
  end subroutine
end program




