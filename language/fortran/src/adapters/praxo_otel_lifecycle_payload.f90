module praxo_otel_lifecycle_payload
  use iso_fortran_env, only: int64, real64
  use praxo_lifecycle
  use praxo_otel_w3c
  implicit none
  private
  public :: otel_active_span, otel_span_payload, otel_metric_payload
  public :: otel_json_quote, otel_integer
  type :: otel_active_span
    type(lifecycle_event) :: start
    type(otel_trace_context) :: context
    character(16) :: parent_span_id = ''
    logical :: open = .false.
  end type
contains
  function otel_json_quote(text) result(out)
    character(*), intent(in) :: text
    character(:), allocatable :: out
    character(6) :: escaped
    integer :: i
    out = '"'
    do i = 1, len_trim(text)
      select case(text(i:i))
      case('"','\'); out = out//'\'//text(i:i)
      case default
        if (iachar(text(i:i)) < 32) then
          write(escaped,'(a,z4.4)') '\u',iachar(text(i:i))
          out = out//escaped
        else
          out = out//text(i:i)
        end if
      end select
    end do
    out = out//'"'
  end function

  function otel_integer(value) result(out)
    integer(int64), intent(in) :: value
    character(:), allocatable :: out
    character(32) :: buffer
    write(buffer,'(i0)') value
    out = trim(buffer)
  end function

  function attribute(key, value) result(out)
    character(*), intent(in) :: key, value
    character(:), allocatable :: out
    out = '{"key":'//otel_json_quote(key)//',"value":{"stringValue":'//otel_json_quote(value)//'}}'
  end function

  function attributes(item, ids) result(out)
    type(lifecycle_event), intent(in) :: item
    logical, intent(in) :: ids
    character(:), allocatable :: out
    out = attribute('praxo.outcome',trim(item%outcome))
    if (len_trim(item%code) > 0) out = out//','//attribute('code',trim(item%code))//','// &
      attribute('category',trim(item%category))//','//attribute('operation',trim(item%operation))
    if (ids) then
      out = out//','//attribute('praxo.run.id',trim(item%run_id))//','// &
        attribute('praxo.root_run.id',trim(item%root_run_id))//','//attribute('praxo.session.id',trim(item%session_id))
      if (len_trim(item%parent_run_id) > 0) out = out//','//attribute('praxo.parent_run.id',trim(item%parent_run_id))
      if (len_trim(item%action_id) > 0) out = out//','//attribute('praxo.action.id',trim(item%action_id))
      if (len_trim(item%attempt_id) > 0) out = out//','//attribute('praxo.attempt.id',trim(item%attempt_id))
    end if
    out = '['//out//']'
  end function

  function span_name(kind) result(name)
    character(*), intent(in) :: kind
    character(:), allocatable :: name
    select case(kind)
    case('run'); name = 'agent.run'
    case('policy'); name = 'policy.evaluate'
    case('modelAction'); name = 'model.generate'
    case('modelAttempt'); name = 'model.attempt'
    case('toolAction'); name = 'tool.invoke'
    case('toolAttempt'); name = 'tool.attempt'
    case default; name = ''
    end select
  end function

  function otel_span_payload(span, item, service, ids, links) result(out)
    type(otel_active_span), intent(in) :: span
    type(lifecycle_event), intent(in) :: item
    character(*), intent(in) :: service
    logical, intent(in) :: ids
    type(otel_trace_context), intent(in) :: links(:)
    character(:), allocatable :: out, body, link_json
    integer :: status, i
    status = 0
    if (trim(item%outcome) == 'completed') status = 1
    if (trim(item%outcome) == 'failed' .or. trim(item%outcome) == 'timeout') status = 2
    body = '{"traceId":"'//span%context%trace_id//'","spanId":"'//span%context%span_id// &
      '","name":'//otel_json_quote(span_name(trim(item%kind)))//',"kind":1,"startTimeUnixNano":"'// &
      otel_integer(span%start%at_unix_nano)//'","endTimeUnixNano":"'// &
      otel_integer(max(span%start%at_unix_nano,item%at_unix_nano))//'","attributes":'// &
      attributes(item,ids)//',"status":{"code":'//otel_integer(int(status,int64))//'}'
    if (len_trim(span%parent_span_id) > 0) body = body//',"parentSpanId":"'//span%parent_span_id//'"'
    if (len_trim(span%context%tracestate) > 0) body = body//',"traceState":'// &
      otel_json_quote(trim(span%context%tracestate))
    link_json = ''
    do i = 1, size(links)
      if (i > 1) link_json = link_json//','
      link_json = link_json//'{"traceId":"'//links(i)%trace_id//'","spanId":"'//links(i)%span_id// &
        '","traceState":'//otel_json_quote(trim(links(i)%tracestate))// &
        ',"flags":'//otel_integer(hex_flags(links(i)%flags))//'}'
    end do
    body = body//',"links":['//link_json//']}'
    out = '{"resourceSpans":[{"resource":{"attributes":['//attribute('service.name',service)// &
      ']},"scopeSpans":[{"scope":{"name":"praxo-core.lifecycle-v1"},"spans":['//body//']}]}]}'
  end function

  function hex_flags(flags) result(value)
    character(2), intent(in) :: flags
    integer(int64) :: value
    integer :: status
    read(flags,'(z2)',iostat=status) value
    if (status /= 0) value = 0
  end function

  function otel_metric_payload(span, item, service) result(out)
    type(otel_active_span), intent(in) :: span
    type(lifecycle_event), intent(in) :: item
    character(*), intent(in) :: service
    character(:), allocatable :: out, name, metrics, labels, point, duration
    character(48) :: buffer
    real(real64) :: seconds
    out = ''
    name = ''
    if (item%kind == 'run') name = 'praxo.execution.runs'
    if (item%kind == 'modelAttempt' .or. item%kind == 'toolAttempt') name = 'praxo.execution.attempts'
    if (len(name) == 0) return
    labels = '['//attribute('code',trim(item%code))//','//attribute('category',trim(item%category))//','// &
      attribute('operation',trim(item%operation))//']'
    point = '"attributes":'//labels//',"startTimeUnixNano":"'//otel_integer(span%start%at_unix_nano)// &
      '","timeUnixNano":"'//otel_integer(max(span%start%at_unix_nano,item%at_unix_nano))//'"'
    metrics = '{"name":'//otel_json_quote(name)//',"sum":{"aggregationTemporality":1,'// &
      '"isMonotonic":true,"dataPoints":[{'//point//',"asInt":"1"}]}}'
    if (item%kind == 'run') then
      seconds = max(0.0_real64, item%monotonic_seconds-span%start%monotonic_seconds)
      write(buffer,'(es24.16e3)') seconds
      duration = trim(adjustl(buffer))
      metrics = metrics//',{"name":"praxo.execution.run.duration","unit":"s",'// &
        '"histogram":{"aggregationTemporality":1,"dataPoints":[{'//point// &
        ',"count":"1","sum":'//duration//',"bucketCounts":["1"],"explicitBounds":[]}]}}'
    end if
    out = '{"resourceMetrics":[{"resource":{"attributes":['//attribute('service.name',service)// &
      ']},"scopeMetrics":[{"scope":{"name":"praxo-core.lifecycle-v1"},"metrics":['//metrics//']}]}]}'
  end function
end module
