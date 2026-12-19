module candidate_fixtures
  use praxo_types
  use praxo_interfaces
  implicit none
  private
  public :: noop_delta
contains
  subroutine noop_delta(ctx, delta, error)
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: delta
    type(sdk_error), intent(inout) :: error
    if (.false.) then
      if (associated(ctx)) error%code = delta
    end if
    if (len(delta) < 0) error%code = delta
  end subroutine
end module

program candidate_tests
  use iso_fortran_env, only: int64
  use praxo_types
  use praxo_interfaces
  use praxo_agent
  use praxo_candidate
  use praxo_candidate_errors
  use test_doubles
  use candidate_fixtures
  implicit none
  type(scripted_model), target :: provider, replacement
  type(echo_tool) :: echo, later, original_echo, replacement_echo
  type(registry), target :: tools, late_tools, binding_tools
  type(deny_policy), target :: gate_allow, gate_deny
  type(candidate_options) :: options
  type(candidate_runner) :: runner
  type(candidate_failure) :: failure
  type(session) :: state
  type(run_result) :: result
  type(sdk_error) :: error
  type(event) :: item
  character(:), allocatable :: projection
  integer, target :: echo_calls, later_calls, original_calls, replacement_calls
  integer :: failures, checks
  logical :: ok

  failures = 0
  checks = 0
  state%id = 'candidate'
  allocate(state%messages(0))
  gate_allow%denied_kind = ''
  gate_deny%denied_kind = 'model.generate'
  echo_calls = 0
  later_calls = 0
  echo%spec = tool_spec('echo', '')
  echo%calls => echo_calls
  later%spec = tool_spec('later', '')
  later%calls => later_calls
  call tools%register(echo, error)
  call check(.not. error%failed(), 'echo registered')
  call late_tools%register(echo, error)
  call check(.not. error%failed(), 'late echo registered')

  call direct_response(provider, 'done')
  options = candidate_options()
  options%base%provider => provider
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  options%scope_provided = .true.
  call candidate_run(options, state, 'go', 'gov01', result, failure)
  call check(failure%code == 'AGENT_POLICY_REQUIRED', 'GOV-01 missing policy rejected')
  call check(failure%category == 'configuration' .and. failure%operation == 'run.validate', 'GOV-01 classification')
  call check(provider%calls == 0, 'GOV-01 missing policy blocks model')

  options%allow_no_policy = .true.
  options%scope_provided = .false.
  call candidate_run(options, state, 'go', 'gov01', result, failure)
  call check(failure%code == 'AGENT_TOOL_SCOPE_REQUIRED', 'GOV-01 scope opt-out independent')
  call check(provider%calls == 0, 'GOV-01 missing scope blocks model')

  options%allow_all_tools = .true.
  options%base%tools => tools
  call candidate_run(options, state, 'go', 'gov01', result, failure)
  call check(.not. failure%failed() .and. result%output == 'done', 'GOV-01 independent opt-outs run')
  call check(provider%calls == 1, 'GOV-01 independent opt-outs access model')

  options%base%provider => null()
  call candidate_run(options, state, 'go', 'gov01', result, failure)
  call check(failure%code == 'AGENT_MODEL_REQUIRED', 'GOV-01 missing model rejected')

  call direct_response(provider, 'no tools')
  options = candidate_options()
  options%base%provider => provider
  options%base%tools => tools
  options%allow_no_policy = .true.
  options%base%require_tool_scope = .true.
  options%scope_provided = .true.
  allocate(character(len=1) :: options%scope(0))
  call candidate_run(options, state, 'go', 'gov02', result, failure)
  call check(.not. failure%failed() .and. result%output == 'no tools', 'GOV-02 explicit empty scope valid')

  call tool_then_done(provider, 'echo', 'unexpected')
  options%base%provider => provider
  call candidate_run(options, state, 'go', 'gov02', result, failure)
  call check(failure%code == 'AGENT_TOOL_NOT_ALLOWED', 'GOV-02 empty scope denies requested tool')
  call check(failure%category == 'governance' .and. failure%operation == 'tool.authorize', 'GOV-02 denial classification')
  call check(echo_calls == 0, 'GOV-02 empty scope leaves zero effects')

  options%scope_provided = .false.
  options = candidate_options()
  options%base%provider => provider
  options%base%tools => tools
  options%allow_no_policy = .true.
  call candidate_run(options, state, 'go', 'gov02', result, failure)
  call check(failure%code == 'AGENT_TOOL_SCOPE_REQUIRED', 'GOV-02 omitted scope rejected')

  call tool_then_done(provider, 'echo', 'done')
  options = candidate_options()
  options%base%provider => provider
  options%base%tools => tools
  options%base%gate => gate_deny
  options%allow_all_tools = .true.
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_POLICY_DENIED', 'GOV-05 all-tools opt-out keeps policy denial')
  call check(failure%category == 'governance' .and. failure%operation == 'policy.authorize', 'GOV-05 denial classification')
  call check(echo_calls == 0, 'GOV-05 policy denial leaves zero effects')

  options%base%gate => null()
  options%allow_no_policy = .false.
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_POLICY_REQUIRED', 'GOV-05 policy opt-out still independent')

  options%base%require_policy = .true.
  options%allow_no_policy = .true.
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_POLICY_REQUIRED', 'GOV-05 require policy defeats opt-out')
  options%base%require_policy = .false.

  options%allow_no_policy = .true.
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_INVALID_OPTIONS', 'GOV-05 scope conflicts with all-tools opt-out')

  call direct_response(provider, 'unused')
  options = candidate_options()
  options%base%provider => provider
  options%allow_no_policy = .true.
  options%scope_provided = .true.
  allocate(character(len=1) :: options%scope(1))
  options%scope(1) = ' '
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_INVALID_OPTIONS', 'GOV-05 invalid scope names rejected')

  call direct_response(provider, 'unused')
  options = candidate_options()
  options%base%provider => provider
  options%base%tools => tools
  options%base%gate => gate_allow
  options%base%require_tool_scope = .true.
  options%allow_all_tools = .true.
  call candidate_run(options, state, 'go', 'gov05', result, failure)
  call check(failure%code == 'AGENT_TOOL_SCOPE_REQUIRED', &
    'GOV-05 require tool scope defeats all-tools opt-out')
  call check(failure%category == 'configuration' .and. failure%operation == 'run.validate', &
    'GOV-05 require scope classification')
  call check(provider%calls == 0, 'GOV-05 require scope blocks model')

  call tool_then_done(provider, 'later', 'unexpected')
  options = candidate_options()
  options%base%provider => provider
  options%base%gate => gate_allow
  options%base%tools => late_tools
  options%allow_all_tools = .true.
  call runner%init(options)
  call check(size(runner%options%scope) == 1 .and. runner%options%scope(1) == 'echo', 'GOV-03 assembly snapshot names')
  call late_tools%register(later, error)
  call check(.not. error%failed(), 'late tool registered')
  call runner%run(state, 'go', 'gov03', result, failure)
  call check(failure%code == 'AGENT_TOOL_NOT_ALLOWED', 'GOV-03 late registration not permitted')
  call check(later_calls == 0, 'GOV-03 late registration leaves zero effects')

  call tool_then_done(provider, 'later', 'done')
  options%base%provider => provider
  call runner%init(options)
  call runner%run(state, 'go', 'gov03', result, failure)
  call check(.not. failure%failed() .and. result%output == 'done', 'GOV-03 new assembly sees registration')
  call check(later_calls == 1, 'GOV-03 new assembly invokes late tool')

  call direct_response(provider, 'again')
  options = candidate_options()
  options%base%provider => provider
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  call candidate_run(options, state, 'go', 'gov04', result, failure)
  call check(failure%code == 'AGENT_POLICY_REQUIRED', 'GOV-04 first entry validates')
  options%base%gate => gate_allow
  call candidate_run(options, state, 'go', 'gov04', result, failure)
  call check(.not. failure%failed() .and. result%output == 'again', 'GOV-04 second entry revalidates')

  call direct_response(provider, 'original')
  call direct_response(replacement, 'replacement')
  options = candidate_options()
  options%base%provider => provider
  options%base%gate => gate_allow
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  call runner%init(options)
  options%base%provider => replacement
  options%base%gate => null()
  options%scope(1) = 'later'
  options%allow_no_policy = .false.
  call runner%run(state, 'go', 'gov04', result, failure)
  call check(.not. failure%failed() .and. result%output == 'original', 'GOV-04 effective configuration frozen')

  original_calls = 0
  replacement_calls = 0
  original_echo%spec = tool_spec('echo', 'original')
  original_echo%calls => original_calls
  replacement_echo%spec = tool_spec('echo', 'replacement')
  replacement_echo%calls => replacement_calls
  call binding_tools%register(original_echo, error)
  call check(.not. error%failed(), 'GOV-06 original tool registered')
  call tool_then_done(provider, 'echo', 'done')
  options = candidate_options()
  options%base%provider => provider
  options%base%gate => gate_allow
  options%base%tools => binding_tools
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  call runner%init(options)
  call binding_tools%register(replacement_echo, error)
  call check(.not. error%failed(), 'GOV-06 replacement tool registered')
  call runner%run(state, 'go', 'gov06', result, failure)
  call check(.not. failure%failed() .and. result%output == 'done', &
    'GOV-06 assembly binding run completes')
  call check(size(provider%last_request%tools) == 1 .and. &
    provider%last_request%tools(1)%description == 'original', &
    'GOV-06 assembly keeps original advertised spec')
  call check(original_calls == 1 .and. replacement_calls == 0, &
    'GOV-06 assembly invokes original tool instance')

  call check(PRAXO_CANDIDATE_TARGET_SPEC_VERSION == '0.3.0', 'candidate targets 0.3.0')
  call check(PRAXO_CANDIDATE_VERSION == '0.15.0', 'candidate version metadata')

  ok = candidate_boundary('run.validate.policy', failure)
  call check(ok .and. failure%code == 'AGENT_POLICY_REQUIRED', 'ERR-01 boundary policy code')
  ok = candidate_boundary('run.validate.scope', failure)
  call check(ok .and. failure%code == 'AGENT_TOOL_SCOPE_REQUIRED', 'ERR-01 boundary scope code')
  ok = candidate_boundary('not.a.boundary', failure)
  call check(.not. ok, 'ERR-01 unknown boundary rejected')

  ok = candidate_classify('AGENT_POLICY_DENIED', 'policy.authorize', failure)
  call check(ok .and. failure%code == 'AGENT_POLICY_DENIED' .and. failure%category == 'governance', 'ERR-01 trusted identity preserved')
  call check(failure%cause == 'AGENT_POLICY_DENIED', 'ERR-02 native cause retained locally')

  ok = candidate_classify('REMOTE_SECRET_CODE', 'tool.invoke', failure)
  call check(ok .and. failure%code == 'TOOL_INVOCATION_FAILED', 'ERR-01 unknown tool failure classified')
  call check(failure%category == 'tool' .and. failure%operation == 'tool.invoke', 'ERR-01 tool boundary ownership')
  call check(failure%cause == 'REMOTE_SECRET_CODE', 'ERR-02 tool cause retained locally')

  ok = candidate_classify('REMOTE_SECRET_CODE', 'run.execute', failure)
  call check(ok .and. failure%code == 'EXECUTION_INTERNAL', 'ERR-01 unknown run fallback fails closed')
  ok = candidate_classify('REMOTE_SECRET_CODE', 'not.a.boundary', failure)
  call check(.not. ok .and. failure%code == 'EXECUTION_INTERNAL', 'ERR-01 unknown boundary fails closed')

  ok = candidate_classify('MODEL_HTTP', 'model.stream', failure)
  call check(ok .and. failure%code == 'MODEL_HTTP' .and. failure%operation == 'model.stream', 'ERR-01 multi-operation context preserved')
  ok = candidate_classify('MODEL_HTTP', 'run.execute', failure)
  call check(.not. ok .and. failure%code == 'EXECUTION_INTERNAL', 'ERR-01 missing multi-operation context rejected')
  ok = candidate_classify('AGENT_MODEL_CALL_LIMIT', 'model.generate', failure)
  call check(ok .and. failure%code == 'AGENT_MODEL_CALL_LIMIT' .and. failure%operation == 'model.generate', 'ERR-01 model limit identity preserved')
  ok = candidate_classify('AGENT_STREAM', 'model.stream', failure)
  call check(ok .and. failure%code == 'AGENT_STREAM', 'ERR-01 legacy stream identity preserved')

  ok = candidate_classify('AGENT_CANCELLED', 'run.execute', failure)
  call check(ok .and. failure%code == 'AGENT_CANCELLED', 'ERR-01 cancellation identity preserved')

  ok = candidate_classify('DELIVERY_SECRET', 'stream.deliver', failure)
  call check(ok .and. failure%code == 'STREAM_DELIVERY_FAILED', 'ERR-01 delivery failure classified')
  projection = candidate_projection(failure)
  call check(index(projection, '"code"') > 0 .and. index(projection, '"category"') > 0, 'ERR-02 projection fields')
  call check(index(projection, '"operation"') > 0 .and. index(projection, 'DELIVERY_SECRET') == 0, 'ERR-02 projection excludes cause')
  call check(index(projection, '{"code"') == 1, 'ERR-02 projection allowlist')
  item = candidate_run_failed_event(failure, 'candidate', 'run')
  call check(item%kind == 'run.failed', 'ERR-02 failure event kind')
  call check(index(item%arguments, 'STREAM_DELIVERY_FAILED') > 0, 'ERR-02 failure event projection')
  ok = candidate_classify('MODEL_OPERATION_UNSUPPORTED', 'model.unsupported', failure)
  call check(ok .and. failure%code == 'MODEL_OPERATION_UNSUPPORTED', 'ERR-01 unsupported streaming distinct')
  ok = candidate_classify('MODEL_STREAM', 'model.stream', failure)
  call check(ok .and. failure%code == 'MODEL_STREAM', 'ERR-01 provider stream distinct')

  call failed_response(provider)
  options = candidate_options()
  options%base%provider => provider
  options%base%gate => gate_allow
  options%scope_provided = .true.
  allocate(character(len=4) :: options%scope(1))
  options%scope(1) = 'echo'
  call candidate_run(options, state, 'go', 'err', result, failure)
  call check(failure%code == 'AGENT_MODEL_FAILED', 'ERR-01 model failure classified')
  call check(failure%operation == 'model.generate', 'ERR-01 model failure operation')
  call check(failure%cause == 'TEST_MODEL_FAILURE', 'ERR-02 model cause retained locally')

  call failed_response(provider)
  options%base%delta%callback => noop_delta
  call candidate_run(options, state, 'go', 'err', result, failure)
  call check(failure%code == 'MODEL_STREAM' .and. failure%operation == 'model.stream', 'ERR-01 provider stream operation')

  call direct_response(provider, 'legacy')
  options = candidate_options()
  options%base%provider => provider
  call run_agent(options%base, state, 'go', 'legacy', result, error)
  call check(.not. error%failed() .and. result%output == 'legacy', 'legacy permissive default unchanged')

  if (failures == 0) then
    print '(a,i0,a)', 'Fortran candidate: ', checks, ' checks passed'
  else
    print '(a,i0,a)', 'Fortran candidate: ', failures, ' failures'
    error stop 1
  end if
contains
  subroutine direct_response(target, text)
    type(scripted_model), intent(inout) :: target
    character(*), intent(in) :: text
    target = scripted_model()
    allocate(target%script(1))
    target%script(1)%message = text_message('assistant', text)
    target%script(1)%usage = usage(1_int64, 1_int64)
  end subroutine

  subroutine tool_then_done(target, name, text)
    type(scripted_model), intent(inout) :: target
    character(*), intent(in) :: name, text
    target = scripted_model()
    allocate(target%script(2))
    target%script(1)%message = text_message('assistant', '')
    target%script(1)%message%tool_calls = [tool_call('c1', name, '{}')]
    target%script(1)%usage = usage(1_int64, 1_int64)
    target%script(2)%message = text_message('assistant', text)
    target%script(2)%usage = usage(1_int64, 1_int64)
  end subroutine

  subroutine failed_response(target)
    type(scripted_model), intent(inout) :: target
    target = scripted_model()
    target%fail_at = 1
  end subroutine

  subroutine check(condition, label)
    logical, intent(in) :: condition
    character(*), intent(in) :: label
    checks = checks + 1
    if (condition) return
    failures = failures + 1
    print '(a)', 'FAIL: '//label
  end subroutine
end program
