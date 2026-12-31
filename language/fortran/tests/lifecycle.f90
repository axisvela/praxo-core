program lifecycle_tests
  use praxo_types
  use praxo_interfaces
  use praxo_agent
  use praxo_lifecycle
  use praxo_otel, only: otel_response
  use praxo_otel_w3c
  use praxo_otel_lifecycle
  use test_doubles
  implicit none
  type :: capture
    type(lifecycle_event) :: events(256)
    integer :: count = 0
    integer :: requests = 0
    logical :: private_found = .false.
    character(:), allocatable :: body
  end type
  type(scripted_model), target :: test_model
  type(echo_tool) :: test_tool
  type(deny_policy), target :: gate
  type(registry), target :: tools
  type(agent_options) :: options
  type(session) :: test_session
  type(run_result) :: result
  type(sdk_error) :: error
  type(capture), target :: capture_ctx
  type(otel_lifecycle), target :: adapter
  type(lifecycle_scope), target :: scope
  integer :: failures = 0, checks = 0, i, starts, ends
  integer, target :: tools_calls = 0
  character(64), allocatable :: no_links(:), link_parents(:), link_states(:)
  type(lifecycle_event) :: first_event, second_event

  call reset()
  options%provider => test_model
  options%gate => gate
  options%tools => tools
  allocate(character(4) :: options%allowed_tools(1))
  options%allowed_tools(1) = 'echo'
  options%lifecycle_ctx => capture_ctx
  options%observe_lifecycle => capture_observer
  call run_agent(options, test_session, 'private-prompt', 'run-123456781234', result, error)
  call check(.not. error%failed(), 'native run succeeds')
  call check(result%output == 'private-output' .and. tools_calls == 1, 'agent result and tool effect')
  call check(capture_ctx%count > 0, 'observer events captured')
  starts = 0; ends = 0
  do i = 1, capture_ctx%count
    if (trim(capture_ctx%events(i)%phase) == 'start') starts = starts + 1
    if (trim(capture_ctx%events(i)%phase) == 'end') ends = ends + 1
  end do
  call check(starts == ends, 'balanced lifecycle')
  call check(has_end('run', 'completed'), 'run end')
  call check(has_end('modelAction', 'completed'), 'model action end')
  call check(has_end('modelAttempt', 'completed'), 'model attempt end')
  call check(has_end('toolAction', 'completed'), 'tool action end')
  call check(has_end('toolAttempt', 'completed'), 'tool attempt end')
  call check(has_end('policy', 'completed'), 'policy end')
  call check(parent_kind('modelAction', 'run'), 'model parent')
  call check(parent_kind('modelAttempt', 'modelAction'), 'model attempt parent')
  call check(parent_kind('policy', 'modelAction'), 'policy parent')
  call check(parent_kind('toolAction', 'run'), 'tool action parent')
  call check(parent_kind('toolAttempt', 'toolAction'), 'tool attempt parent')

  call reset()
  call adapter%configure(fake_transport, endpoint='http://127.0.0.1:4318', &
    service_name='praxo-core', capacity=64, include_ids=.true.)
  allocate(no_links(0))
  allocate(link_parents(1), link_states(1))
  link_parents(1) = '00-abcdefabcdefabcdefabcdefabcdefab-abcdefabcdefabcd-01'
  link_states(1) = ''
  link_parents(1) = trim(link_parents(1))
  call adapter%propagation('00-12345678901234567890123456789012-1234567890123456-00', &
    'vendor=value', no_links, no_links, error)
  call check(.not. error%failed(), 'strict W3C propagation accepted')
  call check(trim(adapter%upstream%trace_id) == '12345678901234567890123456789012' .and. &
    trim(adapter%upstream%flags) == '00' .and. trim(adapter%upstream%tracestate) == 'vendor=value', &
    'upstream trace context parsed')
  call adapter%propagation('00-12345678901234567890123456789012-1234567890123456-01', &
    'vendor=1,vendor=2', no_links, no_links, error)
  call check(error%code == 'AGENT_CORRELATION_INVALID', 'duplicate tracestate rejected')
  call adapter%propagation('00-12345678901234567890123456789012-1234567890123456-01', &
    '', no_links, no_links, error)
  call check(.not. error%failed(), 'valid propagation restored')
  call adapter%propagation('00-12345678901234567890123456789012-1234567890123456-01', &
    'vendor=value', link_parents, link_states, error)
  call check(.not. error%failed(), 'link context accepted')

  capture_ctx = capture()
  options%lifecycle_ctx => adapter
  options%observe_lifecycle => otel_lifecycle_observe
  options%provider => test_model
  options%gate => gate
  options%tools => tools
  test_session%id = 'session-1'
  if (allocated(test_session%messages)) deallocate(test_session%messages)
  allocate(test_session%messages(0))
  call reset_model()
  call run_agent(options, test_session, 'private-prompt', 'run-123456781234', result, error)
  call check(.not. error%failed(), 'adapter observed run succeeds')
  call adapter%flush(100, error)
  call check(.not. error%failed(), 'adapter flush succeeds')
  call check(capture_ctx%requests > 0, 'explicit flush exported requests')
  call check(.not. capture_ctx%private_found, 'privacy default/opt-in stays bounded')
  call check(index(capture_ctx%body, 'praxo.run.id') > 0, 'correlation identifier opt-in')
  call check(index(capture_ctx%body, 'agent.run') > 0, 'lifecycle span name exported')
  call check(index(capture_ctx%body, '12345678901234567890123456789012') > 0, &
    'upstream trace propagated')
  call check(index(capture_ctx%body, 'abcdefabcdefabcd') > 0, 'link exported')
  call check(adapter%failures == 0, 'no adapter transport failures')

  call reset()
  gate%denied_kind = 'model.generate'
  options%provider => test_model
  options%gate => gate
  options%tools => tools
  options%lifecycle_ctx => capture_ctx
  options%observe_lifecycle => capture_observer
  call run_agent(options, test_session, 'private-prompt', 'run-123456781234', result, error)
  call check(error%code == 'AGENT_POLICY_DENIED', 'policy denial returned')
  call check(has_end('policy', 'policy-denied'), 'policy denial event')
  call check(.not. has_end('modelAttempt', 'failed') .and. &
    .not. has_end('modelAttempt', 'completed'), 'denied model has no attempt')

  call reset()
  test_model%fail_at = 1
  options%provider => test_model
  options%gate => gate
  options%tools => tools
  options%lifecycle_ctx => capture_ctx
  options%observe_lifecycle => capture_observer
  call run_agent(options, test_session, 'private-prompt', 'run-123456781234', result, error)
  call check(error%failed(), 'model failure returned')
  call check(has_end('run', 'failed'), 'failed run terminal')
  call check(has_end('modelAttempt', 'failed'), 'failed model attempt terminal')

  call reset()
  call adapter%configure(fake_transport, endpoint='http://127.0.0.1:4318', &
    service_name='praxo-core', capacity=1, include_ids=.false.)
  first_event = lifecycle_event()
  first_event%kind = 'run'; first_event%phase = 'start'; first_event%id = &
    '10000000-0000-4000-8000-000000000001'; first_event%run_id = 'run-1'
  first_event%root_run_id = 'run-1'; first_event%session_id = 's'
  call lifecycle_now(first_event%at_unix_nano, first_event%monotonic_seconds)
  call adapter%observe(first_event)
  first_event%phase = 'end'
  call adapter%observe(first_event)
  second_event = first_event
  second_event%id = '20000000-0000-4000-8000-000000000002'
  second_event%phase = 'start'; second_event%run_id = 'run-2'
  second_event%root_run_id = 'run-2'
  call adapter%observe(second_event)
  second_event%phase = 'end'
  call adapter%observe(second_event)
  call check(adapter%dropped >= 1, 'bounded adapter queue drops')

  call check(uuid_valid(lifecycle_uuid()), 'uuid shape')
  options%lifecycle_ctx => capture_ctx
  call lifecycle_enter(scope, capture_observer, options%lifecycle_ctx, 'run-x', 'session-x')
  call lifecycle_begin('modelAction', i)
  call lifecycle_end(i, error)
  call lifecycle_leave(scope, error)
  if (failures > 0) error stop 1
  print '(a,i0,a)', 'PASS: ', checks, ' lifecycle assertions'
contains
  subroutine reset()
    tools_calls = 0
    capture_ctx = capture()
    test_session%id = 's1'
    if (allocated(test_session%messages)) deallocate(test_session%messages)
    allocate(test_session%messages(0))
    tools = registry()
    error%code = ''
    call reset_model()
    test_tool%spec = tool_spec('echo', 'Echo arguments')
    test_tool%calls => tools_calls
    test_tool%fail = .false.
    call tools%register(test_tool, error)
    error%code = ''
    gate%denied_kind = ''
    gate%error_kind = ''
    gate%calls = 0
    gate%tool_calls = 0
    gate%error_after_calls = 0
  end subroutine
  subroutine reset_model()
    test_model%calls = 0
    test_model%fail_at = 0
    if (allocated(test_model%script)) deallocate(test_model%script)
    allocate(test_model%script(2))
    test_model%script(1)%message = text_message('assistant', '')
    test_model%script(1)%message%tool_calls = [tool_call('c1', 'echo', '{"text":"hi"}')]
    test_model%script(2)%message = text_message('assistant', 'private-output')
  end subroutine
  subroutine capture_observer(ctx, item, error)
    class(*), pointer, intent(in) :: ctx
    type(lifecycle_event), intent(in) :: item
    type(sdk_error), intent(out) :: error
    error%code = ''
    select type(ctx)
    type is(capture)
      if (ctx%count < size(ctx%events)) then
        ctx%count = ctx%count + 1
        ctx%events(ctx%count) = item
      end if
    class default
      error%code = 'CAPTURE'
    end select
  end subroutine
  subroutine fake_transport(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    error%code = ''
    response%status = 200
    response%body = ''
    if (method /= 'POST' .or. content_type /= 'application/json') error%code = 'TEST_TRANSPORT'
    if (url == '') error%code = 'TEST_TRANSPORT'
    capture_ctx%requests = capture_ctx%requests + 1
    if (index(body, 'private') > 0) capture_ctx%private_found = .true.
    if (allocated(capture_ctx%body)) then
      capture_ctx%body = capture_ctx%body//body
    else
      capture_ctx%body = body
    end if
  end subroutine
  logical function has_end(kind, outcome)
    character(*), intent(in) :: kind, outcome
    integer :: index_value
    has_end = .false.
    do index_value = 1, capture_ctx%count
      if (trim(capture_ctx%events(index_value)%phase) == 'end' .and. &
          trim(capture_ctx%events(index_value)%kind) == kind .and. &
          trim(capture_ctx%events(index_value)%outcome) == outcome) then
        has_end = .true.
        return
      end if
    end do
  end function
  logical function parent_kind(kind, parent)
    character(*), intent(in) :: kind, parent
    integer :: index_value, parent_value
    logical :: found_parent
    parent_kind = .false.
    do index_value = 1, capture_ctx%count
      if (trim(capture_ctx%events(index_value)%phase) /= 'start') cycle
      if (trim(capture_ctx%events(index_value)%kind) /= kind) cycle
      found_parent = .false.
      do parent_value = 1, capture_ctx%count
        if (trim(capture_ctx%events(parent_value)%phase) /= 'start') cycle
        if (trim(capture_ctx%events(parent_value)%kind) /= parent) cycle
        if (trim(capture_ctx%events(parent_value)%id) == &
            trim(capture_ctx%events(index_value)%parent_id)) found_parent = .true.
      end do
      if (found_parent) then
        parent_kind = .true.
        return
      end if
    end do
  end function
  logical function uuid_valid(text)
    character(*), intent(in) :: text
    integer :: i
    uuid_valid = len_trim(text) == 36
    if (.not. uuid_valid) return
    do i = 1, 36
      if (i == 9 .or. i == 14 .or. i == 19 .or. i == 24) then
        if (text(i:i) /= '-') uuid_valid = .false.
      else if (index('0123456789abcdef', text(i:i)) == 0) then
        uuid_valid = .false.
      end if
    end do
  end function
  subroutine check(ok, label)
    logical, intent(in) :: ok
    character(*), intent(in) :: label
    checks = checks + 1
    if (ok) return
    failures = failures + 1
    print '(a)', 'FAIL: '//label
  end subroutine
end program
