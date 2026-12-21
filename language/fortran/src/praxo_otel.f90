module praxo_otel
  use iso_fortran_env, only: int32, int64
  use praxo_types, only: sdk_error, event, string_value
  use praxo_json, only: json_document, parse_json, json_children, json_get, &
    json_kind, json_text
  use praxo_execution, only: execution_metric, execution_metric_for, &
    execution_metric_labels_valid
  implicit none
  private
  public :: otel_response, otel_transport, otel_sink, otel_sink_new
  public :: otel_metrics, otel_metrics_new

  type :: otel_response
    integer :: status = 0
    character(:), allocatable :: body
  end type

  abstract interface
    subroutine otel_transport(method, url, content_type, body, response, error)
      import otel_response, sdk_error
      character(*), intent(in) :: method, url, content_type, body
      type(otel_response), intent(out) :: response
      type(sdk_error), intent(out) :: error
    end subroutine
  end interface

  type :: otel_sink
    character(:), allocatable :: endpoint
    character(:), allocatable :: service_name
    character(:), allocatable :: allowed_data_keys(:)
    character(:), allocatable :: error_code
    character(:), allocatable :: error_message
    logical :: include_correlation_ids = .false.
    procedure(otel_transport), pointer, nopass :: transport => null()
  contains
    procedure :: emit => emit_otel
    procedure :: failed => failed_otel
  end type

  type :: otel_metrics
    character(:), allocatable :: endpoint
    character(:), allocatable :: service_name
    character(:), allocatable :: error_code
    character(:), allocatable :: error_message
    procedure(otel_transport), pointer, nopass :: transport => null()
  contains
    procedure :: record_failure => record_otel_metric_failure
    procedure :: failed => failed_otel_metrics
  end type
contains
  function otel_sink_new(endpoint, service_name, transport, include_correlation_ids) result(sink)
    character(*), intent(in), optional :: endpoint, service_name
    procedure(otel_transport) :: transport
    logical, intent(in), optional :: include_correlation_ids
    type(otel_sink) :: sink
    if (present(endpoint)) then
      sink%endpoint = endpoint
    else
      sink%endpoint = 'http://127.0.0.1:4318/v1/traces'
    end if
    if (present(service_name)) then
      sink%service_name = service_name
    else
      sink%service_name = 'praxo-core'
    end if
    sink%include_correlation_ids = .false.
    if (present(include_correlation_ids)) then
      sink%include_correlation_ids = include_correlation_ids
    end if
    allocate(character(0) :: sink%allowed_data_keys(0))
    sink%transport => transport
  end function

  function otel_metrics_new(endpoint, service_name, transport) result(metrics)
    character(*), intent(in), optional :: endpoint, service_name
    procedure(otel_transport) :: transport
    type(otel_metrics) :: metrics
    if (present(endpoint)) then
      if (len_trim(endpoint) > 0) then
        metrics%endpoint = endpoint
      else
        metrics%endpoint = 'http://127.0.0.1:4318/v1/metrics'
      end if
    else
      metrics%endpoint = 'http://127.0.0.1:4318/v1/metrics'
    end if
    if (present(service_name)) then
      if (len_trim(service_name) > 0) then
        metrics%service_name = service_name
      else
        metrics%service_name = 'praxo-core'
      end if
    else
      metrics%service_name = 'praxo-core'
    end if
    metrics%error_code = ''
    metrics%error_message = ''
    metrics%transport => transport
  end function

  subroutine emit_otel(self, item)
    class(otel_sink), intent(inout) :: self
    type(event), intent(in) :: item
    type(otel_response) :: response
    type(sdk_error) :: error
    character(:), allocatable :: payload
    self%error_code = ''
    self%error_message = ''
    if (.not. associated(self%transport)) then
      call set_error(self, 'OTEL_TRANSPORT', 'otel: transport is required')
      return
    end if
    payload = build_payload(self, item)
    call self%transport('POST', self%endpoint, 'application/json', payload, &
      response, error)
    if (error%failed()) then
      call set_error(self, 'OTEL_TRANSPORT', 'otel: transport failed')
      return
    end if
    if (response%status < 200 .or. response%status >= 300) then
      call set_error(self, 'OTEL_HTTP', 'otel: HTTP '// &
        int_text(response%status)//': '//bounded(string_value(response%body)))
    end if
  end subroutine

  function build_payload(self, item) result(payload)
    class(otel_sink), intent(in) :: self
    type(event), intent(in) :: item
    character(:), allocatable :: payload, stamp, key
    character(:), allocatable :: attributes, trace_text, span_text
    character(8) :: date_value
    character(10) :: time_value
    integer :: i
    call date_and_time(date=date_value, time=time_value)
    stamp = date_value(1:4)//'-'//date_value(5:6)//'-'//date_value(7:8)//'T'// &
      time_value(1:2)//':'//time_value(3:4)//':'//time_value(5:6)//'Z'
    key = string_value(item%session_id)//'|'//string_value(item%run_id)//'|'// &
      string_value(item%kind)//'|'//stamp
    trace_text = hex32(fnv32(key, 2166136261_int64))// &
      hex32(fnv32(key, 3307539480_int64))
    span_text = hex32(fnv32(key//'|span', 2166136261_int64))// &
      hex32(fnv32(key//'|span', 3307539480_int64))
    attributes = '[{"key":"praxo.event.type","value":{"stringValue":'// &
      quote(string_value(item%kind))//'}}'
    if (self%include_correlation_ids) then
      if (len_trim(string_value(item%session_id)) > 0) then
        attributes = attributes//',{"key":"praxo.session.id",'// &
          '"value":{"stringValue":'//quote(item%session_id)//'}}'
      end if
      if (len_trim(string_value(item%run_id)) > 0) then
        attributes = attributes//',{"key":"praxo.run.id",'// &
          '"value":{"stringValue":'//quote(item%run_id)//'}}'
      end if
    end if
    attributes = attributes//',{"key":"praxo.event.at","value":'// &
      '{"stringValue":'//quote(stamp)//'}}'
    do i = 1, size(self%allowed_data_keys)
      if (self%allowed_data_keys(i) == 'tool' .and. &
          len_trim(string_value(item%tool_name)) > 0) then
        attributes = attributes//',{"key":"praxo.event.data.tool",'// &
          '"value":{"stringValue":'//quote(item%tool_name)//'}}'
      else if (self%allowed_data_keys(i) == 'arguments' .and. &
          len_trim(string_value(item%arguments)) > 0) then
        attributes = attributes//',{"key":"praxo.event.data.arguments",'// &
          '"value":{"stringValue":'//quote(item%arguments)//'}}'
      end if
    end do
    attributes = attributes//']'
    payload = '{"resourceSpans":[{"resource":{"attributes":[{"key":'// &
      '"service.name","value":{"stringValue":'//quote(self%service_name)// &
      '}}]},"scopeSpans":[{"scope":{"name":"praxo-core"},"spans":[{"traceId":"'// &
      trace_text//'","spanId":"'//span_text//'","name":'// &
      quote('praxo.'//string_value(item%kind))//',"kind":1,'// &
      '"startTimeUnixNano":"0","endTimeUnixNano":"0","attributes":'// &
      attributes//'}]}]}]}'
  end function

  subroutine record_otel_metric_failure(self, labels, error)
    class(otel_metrics), intent(inout) :: self
    character(*), intent(in) :: labels
    type(sdk_error), intent(out) :: error
    type(otel_response) :: response
    type(sdk_error) :: transport_error, parse_error
    type(json_document) :: doc
    type(execution_metric) :: metric
    integer, allocatable :: children(:)
    character(:), allocatable :: payload, stamp, attributes
    character(:), allocatable :: names(:)
    character(:), allocatable :: code_text, category_text, operation_text
    integer :: i, width, code_node, category_node, operation_node
    error%code = ''
    self%error_code = ''
    self%error_message = ''
    call parse_json(labels, doc, parse_error)
    if (parse_error%failed()) then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: metric labels must be a JSON object')
      return
    end if
    if (json_kind(doc, 1) /= 'O') then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: metric labels must be a JSON object')
      return
    end if
    children = json_children(doc, 1)
    if (size(children) /= 3) then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: metric labels must be code/category/operation')
      return
    end if
    width = 1
    do i = 1, size(children)
      width = max(width, len_trim(string_value(doc%nodes(children(i))%name)))
    end do
    allocate(character(len=width) :: names(size(children)))
    do i = 1, size(children)
      names(i) = string_value(doc%nodes(children(i))%name)
    end do
    if (.not. execution_metric_labels_valid(names)) then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: unbounded metric label')
      return
    end if
    code_node = json_get(doc, 1, 'code')
    category_node = json_get(doc, 1, 'category')
    operation_node = json_get(doc, 1, 'operation')
    if (code_node <= 0 .or. category_node <= 0 .or. operation_node <= 0) then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: missing metric label')
      return
    end if
    if (json_kind(doc, code_node) /= 'S' .or. &
        json_kind(doc, category_node) /= 'S' .or. &
        json_kind(doc, operation_node) /= 'S') then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: metric label values must be strings')
      return
    end if
    code_text = json_text(doc, code_node)
    category_text = json_text(doc, category_node)
    operation_text = json_text(doc, operation_node)
    if (len_trim(code_text) == 0 .or. len_trim(category_text) == 0 .or. &
        len_trim(operation_text) == 0) then
      call set_metrics_error(self, error, 'INVALID_REQUEST', &
        'otel: metric label values must be non-empty')
      return
    end if
    metric = execution_metric_for(trim(code_text), trim(category_text), &
      trim(operation_text))
    stamp = unix_nanos_text()
    attributes = '[{"key":"code","value":{"stringValue":'// &
      quote(metric%code)//'}}'// &
      ',{"key":"category","value":{"stringValue":'// &
      quote(metric%category)//'}}'// &
      ',{"key":"operation","value":{"stringValue":'// &
      quote(metric%operation)//'}}]'
    payload = '{"resourceMetrics":[{"resource":{"attributes":[{"key":'// &
      '"service.name","value":{"stringValue":'//quote(self%service_name)// &
      '}}]},"scopeMetrics":[{"scope":{"name":"praxo-core"},"metrics":[{'// &
      '"name":"praxo.execution.failures","description":'// &
      '"Execution failures with bounded classification labels",'// &
      '"unit":"{failure}","sum":{"dataPoints":[{"attributes":'// &
      attributes//',"startTimeUnixNano":"'//stamp//'","timeUnixNano":"'// &
      stamp//'","asInt":"1"}],"aggregationTemporality":2,'// &
      '"isMonotonic":true}}]}]}]}'
    if (.not. associated(self%transport)) then
      call set_metrics_error(self, error, 'OTEL_TRANSPORT', &
        'otel: transport is required')
      return
    end if
    call self%transport('POST', self%endpoint, 'application/json', payload, &
      response, transport_error)
    if (transport_error%failed()) then
      call set_metrics_error(self, error, 'OTEL_TRANSPORT', &
        'otel: transport failed')
      return
    end if
    if (response%status < 200 .or. response%status >= 300) then
      call set_metrics_error(self, error, 'OTEL_HTTP', 'otel: HTTP '// &
        int_text(response%status)//': '//bounded(string_value(response%body)))
    end if
  end subroutine

  subroutine set_metrics_error(self, error, code, message)
    class(otel_metrics), intent(inout) :: self
    type(sdk_error), intent(inout) :: error
    character(*), intent(in) :: code, message
    self%error_code = code
    self%error_message = message
    error%code = code
  end subroutine

  logical function failed_otel_metrics(self) result(failed)
    class(otel_metrics), intent(in) :: self
    failed = len_trim(self%error_code) > 0
  end function

  function unix_nanos_text() result(text)
    character(:), allocatable :: text
    character(32) :: buffer
    integer :: values(8)
    integer(int64) :: days, seconds, nanos
    call date_and_time(values=values)
    days = days_from_civil(values(1), values(2), values(3))
    seconds = days * 86400_int64 + int(values(5), int64) * 3600_int64 + &
      int(values(6), int64) * 60_int64 + int(values(7), int64)
    nanos = seconds * 1000000000_int64 + int(values(8), int64) * 1000000_int64
    write(buffer, '(i0)') nanos
    text = trim(buffer)
  end function

  function days_from_civil(year, month, day) result(days)
    integer, intent(in) :: year, month, day
    integer(int64) :: days
    integer(int64) :: y, era, yoe, doy, doe, m
    y = int(year, int64)
    m = int(month, int64)
    if (month <= 2) y = y - 1
    era = y / 400_int64
    yoe = y - era * 400_int64
    if (month > 2) then
      doy = (153_int64 * (m - 3_int64) + 2_int64) / 5_int64 + &
        int(day, int64) - 1_int64
    else
      doy = (153_int64 * (m + 9_int64) + 2_int64) / 5_int64 + &
        int(day, int64) - 1_int64
    end if
    doe = yoe * 365_int64 + yoe / 4_int64 - yoe / 100_int64 + doy
    days = era * 146097_int64 + doe - 719468_int64
  end function

  logical function failed_otel(self) result(failed)
    class(otel_sink), intent(in) :: self
    failed = len_trim(self%error_code) > 0
  end function

  subroutine set_error(self, code, message)
    class(otel_sink), intent(inout) :: self
    character(*), intent(in) :: code, message
    self%error_code = code
    self%error_message = message
  end subroutine

  function fnv32(text, seed) result(value)
    character(*), intent(in) :: text
    integer(int64), intent(in) :: seed
    integer(int64) :: value
    integer :: i
    value = seed
    do i = 1, len(text)
      value = ieor(value, int(iachar(text(i:i)), int64))
      value = mod(value * 16777619_int64, 4294967296_int64)
    end do
  end function

  function hex32(value) result(text)
    integer(int64), intent(in) :: value
    character(8) :: text
    write(text, '(z8.8)') int(value, int32)
  end function

  function quote(value) result(text)
    character(*), intent(in) :: value
    character(:), allocatable :: text
    integer :: i
    text = '"'
    do i = 1, len(value)
      select case (value(i:i))
      case ('"')
        text = text//'\"'
      case ('\')
        text = text//'\\'
      case default
        text = text//value(i:i)
      end select
    end do
    text = text//'"'
  end function

  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(16) :: buffer
    write(buffer, '(i0)') value
    text = trim(buffer)
  end function

  function bounded(value) result(text)
    character(*), intent(in) :: value
    character(:), allocatable :: text
    text = value(1:min(len(value), 512))
  end function
end module
