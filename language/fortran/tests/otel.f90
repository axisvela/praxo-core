module fake_otel
  use praxo_types, only: sdk_error
  use praxo_otel, only: otel_response
  implicit none
  character(:), allocatable :: otel_body
  character(:), allocatable :: otel_metrics_body
  character(:), allocatable :: otel_metrics_url
contains
  subroutine otel_capture(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    otel_body = body
    if (len(method) == 0 .or. len(url) == 0 .or. len(content_type) == 0) response%status = 500
    response%status = 200
    response%body = ''
    error%code = ''
  end subroutine

  subroutine otel_fail(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    if (len(method) == 0 .or. len(url) == 0 .or. len(content_type) == 0) response%status = 500
    if (len(body) == 0) response%status = 500
    response%status = 503
    response%body = 'down'
    error%code = ''
  end subroutine

  subroutine otel_metrics_capture(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    if (method /= 'POST' .or. content_type /= 'application/json') response%status = 500
    otel_metrics_url = url
    otel_metrics_body = body
    response%status = 200
    response%body = ''
    error%code = ''
  end subroutine

  subroutine otel_metrics_reject(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    if (len(method) < 0 .or. len(url) < 0 .or. len(content_type) < 0 .or. &
        len(body) < 0) error stop 89
    error stop 90
    response%status = 200
    response%body = ''
    error%code = ''
  end subroutine

  subroutine otel_metrics_fail(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    if (len(method) == 0 .or. len(url) == 0 .or. len(content_type) == 0 .or. &
        len(body) == 0) then
      response%status = 0
      response%body = ''
      error%code = 'INVALID_REQUEST'
      return
    end if
    response%status = 503
    response%body = 'down'
    error%code = ''
  end subroutine

  subroutine otel_metrics_long_fail(method, url, content_type, body, response, error)
    character(*), intent(in) :: method, url, content_type, body
    type(otel_response), intent(out) :: response
    type(sdk_error), intent(out) :: error
    if (len(method) == 0 .or. len(url) == 0 .or. len(content_type) == 0 .or. &
        len(body) == 0) then
      response%status = 0
      response%body = ''
      error%code = 'INVALID_REQUEST'
      return
    end if
    response%status = 500
    response%body = repeat('x', 600)
    error%code = ''
  end subroutine
end module

program otel_tests
  use praxo_types, only: event, sdk_error
  use praxo_otel
  use fake_otel
  implicit none
  type(otel_sink) :: sink
  type(otel_metrics) :: metrics
  type(sdk_error) :: error
  type(event) :: item
  character(:), allocatable :: labels

  sink = otel_sink_new('http://otel.test/v1/traces', 'praxo-test', otel_capture)
  if (allocated(sink%allowed_data_keys)) deallocate(sink%allowed_data_keys)
  allocate(character(4) :: sink%allowed_data_keys(1))
  sink%allowed_data_keys(1) = 'tool'
  item%kind = 'tool.call'
  item%session_id = 's1'
  item%run_id = 'run-123'
  item%tool_name = 'echo'
  item%arguments = '{}'
  call sink%emit(item)
  if (sink%failed()) error stop 1
  if (index(otel_body, '"name":"praxo.tool.call"') == 0) error stop 2
  if (index(otel_body, 'praxo.event.data.tool') == 0) error stop 3
  if (index(otel_body, '"traceId":"') == 0) error stop 4
  if (index(otel_body, '"service.name"') == 0) error stop 5
  if (index(otel_body, 'praxo.session.id') > 0) error stop 6
  if (index(otel_body, 'praxo.run.id') > 0) error stop 7

  sink = otel_sink_new('http://otel.test/v1/traces', 'praxo-test', otel_capture, .true.)
  if (allocated(sink%allowed_data_keys)) deallocate(sink%allowed_data_keys)
  allocate(character(4) :: sink%allowed_data_keys(1))
  sink%allowed_data_keys(1) = 'tool'
  call sink%emit(item)
  if (index(otel_body, 'praxo.session.id') == 0) error stop 8
  if (index(otel_body, 'praxo.run.id') == 0) error stop 9

  sink = otel_sink_new('http://otel.test/v1/traces', 'praxo-test', otel_fail)
  call sink%emit(item)
  if (.not. sink%failed()) error stop 10
  if (sink%error_code /= 'OTEL_HTTP') error stop 11

  metrics = otel_metrics_new(transport=otel_metrics_capture)
  if (metrics%endpoint /= 'http://127.0.0.1:4318/v1/metrics') error stop 12
  metrics = otel_metrics_new('http://otel.test/v1/metrics', 'praxo-test', &
    otel_metrics_capture)
  labels = '{"code":"AGENT_MAX_STEPS","category":"resource","operation":"run.execute"}'
  call metrics%record_failure(labels, error)
  if (error%failed() .or. metrics%failed()) error stop 13
  if (otel_metrics_url /= 'http://otel.test/v1/metrics') error stop 14
  if (index(otel_metrics_body, '"name":"praxo.execution.failures"') == 0) error stop 15
  if (index(otel_metrics_body, '"unit":"{failure}"') == 0) error stop 16
  if (index(otel_metrics_body, '"aggregationTemporality":2') == 0) error stop 17
  if (index(otel_metrics_body, '"isMonotonic":true') == 0) error stop 18
  if (index(otel_metrics_body, '"asInt":"1"') == 0) error stop 19
  if (index(otel_metrics_body, &
      '"key":"code","value":{"stringValue":"AGENT_MAX_STEPS"}') == 0) error stop 20
  if (index(otel_metrics_body, &
      '"key":"category","value":{"stringValue":"resource"}') == 0) error stop 21
  if (index(otel_metrics_body, &
      '"key":"operation","value":{"stringValue":"run.execute"}') == 0) error stop 22
  if (index(otel_metrics_body, '"startTimeUnixNano":"') == 0) error stop 23
  if (index(otel_metrics_body, '"timeUnixNano":"') == 0) error stop 24
  if (index(otel_metrics_body, '"service.name"') == 0) error stop 25

  metrics = otel_metrics_new('http://otel.test/v1/metrics', 'praxo-test', &
    otel_metrics_reject)
  labels = '{"code":"AGENT_MAX_STEPS","category":"resource",'// &
    '"operation":"run.execute","run_id":"run-123"}'
  call metrics%record_failure(labels, error)
  if (.not. error%failed()) error stop 26
  if (error%code /= 'INVALID_REQUEST') error stop 27
  if (metrics%error_code /= 'INVALID_REQUEST') error stop 28
  labels = '{"code":"AGENT_MAX_STEPS","category":"resource"}'
  call metrics%record_failure(labels, error)
  if (error%code /= 'INVALID_REQUEST') error stop 29
  labels = '{"code":"","category":"resource","operation":"run.execute"}'
  call metrics%record_failure(labels, error)
  if (error%code /= 'INVALID_REQUEST') error stop 30
  labels = '{"code":"AGENT_MAX_STEPS","category":"resource",'// &
    '"operation":"run.execute","message":"raw"}'
  call metrics%record_failure(labels, error)
  if (error%code /= 'INVALID_REQUEST') error stop 31

  metrics = otel_metrics_new('http://otel.test/v1/metrics', 'praxo-test', &
    otel_metrics_fail)
  labels = '{"code":"AGENT_MAX_STEPS","category":"resource","operation":"run.execute"}'
  call metrics%record_failure(labels, error)
  if (error%code /= 'OTEL_HTTP' .or. metrics%error_code /= 'OTEL_HTTP') error stop 32
  if (index(metrics%error_message, '503') == 0) error stop 33
  if (index(metrics%error_message, 'down') == 0) error stop 34
  metrics = otel_metrics_new('http://otel.test/v1/metrics', 'praxo-test', &
    otel_metrics_long_fail)
  call metrics%record_failure(labels, error)
  if (error%code /= 'OTEL_HTTP') error stop 35
  if (len(metrics%error_message) > 600) error stop 36
end program
