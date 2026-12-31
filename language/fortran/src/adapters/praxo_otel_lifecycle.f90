module praxo_otel_lifecycle
  use praxo_types, only: sdk_error
  use praxo_lifecycle
  use praxo_otel, only: otel_transport, otel_response
  use praxo_otel_w3c
  use praxo_otel_lifecycle_payload
  implicit none
  private
  public :: otel_lifecycle, otel_lifecycle_observe
  type :: queued_export
    character(:), allocatable :: traces, metrics
  end type
  type :: otel_lifecycle
    character(:), allocatable :: endpoint, service_name
    logical :: include_correlation_ids = .false.
    integer :: capacity = 128, active_capacity = 256
    integer :: dropped = 0, failures = 0
    procedure(otel_transport), pointer, nopass :: transport => null()
    type(otel_trace_context) :: upstream
    type(otel_trace_context), allocatable :: links(:)
    type(otel_active_span), allocatable :: spans(:)
    type(queued_export), allocatable :: queue(:)
  contains
    procedure :: configure => configure_lifecycle
    procedure :: propagation => configure_propagation
    procedure :: observe => observe_lifecycle
    procedure :: flush => flush_lifecycle
    procedure :: inject => inject_lifecycle
  end type
contains
  subroutine configure_lifecycle(self, transport, endpoint, service_name, capacity, include_ids, active_capacity)
    class(otel_lifecycle), intent(inout) :: self
    procedure(otel_transport) :: transport
    character(*), optional, intent(in) :: endpoint, service_name
    integer, optional, intent(in) :: capacity, active_capacity
    logical, optional, intent(in) :: include_ids
    self%transport => transport
    self%endpoint = 'http://127.0.0.1:4318'
    self%service_name = 'praxo-core'
    if (present(endpoint)) self%endpoint = endpoint
    if (present(service_name)) self%service_name = service_name
    if (present(capacity)) self%capacity = max(1,min(4096,capacity))
    if (present(active_capacity)) self%active_capacity = max(1,min(4096,active_capacity))
    self%include_correlation_ids = .false.
    if (present(include_ids)) self%include_correlation_ids = include_ids
    if (allocated(self%queue)) deallocate(self%queue)
    if (allocated(self%spans)) deallocate(self%spans)
    if (allocated(self%links)) deallocate(self%links)
    allocate(self%queue(0), self%spans(self%active_capacity), self%links(0))
    self%upstream = otel_trace_context()
    self%dropped = 0; self%failures = 0
  end subroutine

  subroutine configure_propagation(self, traceparent, tracestate, link_parents, link_states, error)
    class(otel_lifecycle), intent(inout) :: self
    character(*), intent(in) :: traceparent, tracestate
    character(*), intent(in) :: link_parents(:), link_states(:)
    type(sdk_error), intent(out) :: error
    type(otel_trace_context) :: upstream, links(16)
    logical :: valid
    integer :: i
    error%code = ''
    if (size(link_parents) /= size(link_states) .or. size(link_parents) > 16) then
      error%code = 'AGENT_CORRELATION_INVALID'
      return
    end if
    if (len(traceparent) > 0) then
      call otel_extract(traceparent,tracestate,upstream,valid)
      if (.not. valid) then
        error%code = 'AGENT_CORRELATION_INVALID'
        return
      end if
    else if (len(tracestate) > 0) then
      error%code = 'AGENT_CORRELATION_INVALID'
      return
    end if
    do i = 1, size(link_parents)
      call otel_extract(trim(link_parents(i)),trim(link_states(i)),links(i),valid)
      if (.not. valid) then
        error%code = 'AGENT_CORRELATION_INVALID'
        return
      end if
    end do
    self%upstream = upstream
    self%links = links(:size(link_parents))
  end subroutine

  recursive subroutine otel_lifecycle_observe(ctx, item, error)
    class(*), pointer, intent(in) :: ctx
    type(lifecycle_event), intent(in) :: item
    type(sdk_error), intent(out) :: error
    error%code = ''
    select type(ctx)
    type is(otel_lifecycle)
      call ctx%observe(item)
    class default
      error%code = 'OTEL_OBSERVER'
    end select
  end subroutine

  recursive subroutine observe_lifecycle(self, item)
    class(otel_lifecycle), intent(inout) :: self
    type(lifecycle_event), intent(in) :: item
    type(lifecycle_event) :: safe
    type(otel_active_span) :: span
    type(queued_export) :: exported
    character(:), allocatable :: uuid
    integer :: i, slot, parent
    if (.not. allocated(self%spans)) then
      self%dropped = self%dropped + 1
      return
    end if
    select case(trim(item%kind))
    case('run','policy','modelAction','modelAttempt','toolAction','toolAttempt')
    case default
      self%dropped = self%dropped + 1
      return
    end select
    slot = 0; parent = 0
    do i = 1, size(self%spans)
      if (.not. self%spans(i)%open) cycle
      if (self%spans(i)%start%id == item%id) slot = i
      if (self%spans(i)%start%id == item%parent_id .and. len_trim(item%parent_id) > 0) parent = i
      if (item%kind == 'run' .and. len_trim(item%parent_run_id) > 0) then
        if (self%spans(i)%start%kind == 'run' .and. &
            self%spans(i)%start%run_id == item%parent_run_id) parent = i
      end if
    end do
    if (item%phase == 'start') then
      if (slot > 0) return
      do i = 1, size(self%spans)
        if (self%spans(i)%open) cycle
        slot = i
        exit
      end do
      if (slot == 0) then
        self%dropped = self%dropped + 1
        return
      end if
      span%start = item
      uuid = compact_uuid(lifecycle_uuid())
      span%context%trace_id = uuid
      span%context%span_id = uuid(:16)
      if (parent > 0) then
        span%context = self%spans(parent)%context
        span%parent_span_id = span%context%span_id
        span%context%span_id = uuid(:16)
      else if (item%kind == 'run' .and. len_trim(self%upstream%trace_id) > 0) then
        span%context = self%upstream
        span%parent_span_id = span%context%span_id
        span%context%span_id = uuid(:16)
      else if (item%kind /= 'run') then
        self%dropped = self%dropped + 1
        return
      end if
      span%open = .true.
      self%spans(slot) = span
    else if (item%phase == 'end') then
      if (slot == 0) return
      span = self%spans(slot)
      self%spans(slot)%open = .false.
      if (size(self%queue) >= self%capacity) then
        self%dropped = self%dropped + 1
        return
      end if
      safe = item
      call lifecycle_classify(safe,trim(item%code))
      exported%traces = otel_span_payload(span,safe,self%service_name,self%include_correlation_ids,self%links)
      exported%metrics = otel_metric_payload(span,safe,self%service_name)
      self%queue = [self%queue,exported]
    end if
  end subroutine

  function compact_uuid(uuid) result(out)
    character(*), intent(in) :: uuid
    character(:), allocatable :: out
    integer :: i
    out = ''
    do i = 1, len(uuid)
      if (uuid(i:i) /= '-') out = out//uuid(i:i)
    end do
  end function

  function inject_lifecycle(self, event_id) result(traceparent)
    class(otel_lifecycle), intent(in) :: self
    character(*), intent(in) :: event_id
    character(:), allocatable :: traceparent
    integer :: i
    traceparent = ''
    if (.not. allocated(self%spans)) return
    do i = 1, size(self%spans)
      if (.not. self%spans(i)%open) cycle
      if (self%spans(i)%start%id /= event_id) cycle
      traceparent = otel_inject(self%spans(i)%context)
      return
    end do
  end function

  subroutine flush_lifecycle(self, max_exports, error)
    class(otel_lifecycle), intent(inout) :: self
    integer, intent(in) :: max_exports
    type(sdk_error), intent(out) :: error
    type(otel_response) :: response
    type(sdk_error) :: transport_error
    integer :: i, count
    error%code = ''
    if (.not. allocated(self%queue)) return
    count = min(size(self%queue),max(0,max_exports))
    do i = 1, count
      if (.not. associated(self%transport)) then
        error%code = 'OTEL_TRANSPORT'
        self%failures = self%failures + 1
        cycle
      end if
      call self%transport('POST',self%endpoint//'/v1/traces','application/json', &
        self%queue(i)%traces,response,transport_error)
      if (transport_error%failed() .or. response%status < 200 .or. response%status >= 300) then
        error%code = 'OTEL_TRANSPORT'
        self%failures = self%failures + 1
      end if
      if (len(self%queue(i)%metrics) == 0) cycle
      call self%transport('POST',self%endpoint//'/v1/metrics','application/json', &
        self%queue(i)%metrics,response,transport_error)
      if (transport_error%failed() .or. response%status < 200 .or. response%status >= 300) then
        error%code = 'OTEL_TRANSPORT'
        self%failures = self%failures + 1
      end if
    end do
    self%queue = self%queue(count+1:)
  end subroutine
end module
