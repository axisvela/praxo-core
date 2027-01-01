module praxo_lifecycle
  use iso_fortran_env, only: int64, real64
  use praxo_types, only: sdk_error, string_value, tool_batch_result
  implicit none
  private
  public :: lifecycle_event, lifecycle_observer, lifecycle_scope
  public :: lifecycle_enter, lifecycle_leave, lifecycle_begin, lifecycle_end
  public :: lifecycle_dispatch, lifecycle_batch_end, lifecycle_uuid, lifecycle_now
  public :: lifecycle_classify
  public :: lifecycle_target
  type :: lifecycle_event
    character(24) :: kind = '', phase = '', outcome = ''
    character(128) :: run_id = '', root_run_id = '', parent_run_id = '', session_id = ''
    character(36) :: id = '', parent_id = '', action_id = '', attempt_id = ''
    character(48) :: code = '', category = '', operation = ''
    integer(int64) :: at_unix_nano = 0
    real(real64) :: monotonic_seconds = 0
  end type
  abstract interface
    subroutine lifecycle_observer(ctx, item, error)
      import :: lifecycle_event, sdk_error
      class(*), pointer, intent(in) :: ctx
      type(lifecycle_event), intent(in) :: item
      type(sdk_error), intent(out) :: error
    end subroutine
  end interface
  type :: lifecycle_entry
    type(lifecycle_event) :: item
    character(:), allocatable :: target
    logical :: open = .false.
  end type
  type :: lifecycle_scope
    procedure(lifecycle_observer), pointer, nopass :: observer => null()
    class(*), pointer :: ctx => null()
    type(lifecycle_entry), allocatable :: entries(:)
    integer :: run_token = 0
  end type
  type(lifecycle_scope), pointer, save :: active => null()
  type :: scope_link
    type(lifecycle_scope), pointer :: previous => null()
  end type
  type(scope_link), save :: parents(128)
  integer, save :: depth = 0
contains
  subroutine lifecycle_target(token, target)
    integer, intent(in) :: token
    character(*), intent(in) :: target
    if (.not. associated(active)) return
    if (token < 1 .or. token > size(active%entries)) return
    active%entries(token)%target = target
  end subroutine

  function lifecycle_uuid() result(id)
    character(36) :: id
    character(*), parameter :: hex = '0123456789abcdef'
    real :: values(32)
    integer :: i, j
    call random_number(values)
    id = ''
    j = 0
    do i = 1, 36
      if (i == 9 .or. i == 14 .or. i == 19 .or. i == 24) then
        id(i:i) = '-'
      else
        j = j + 1
        id(i:i) = hex(1+int(values(j)*16):1+int(values(j)*16))
      end if
    end do
    id(15:15) = '4'
    id(20:20) = hex(9+int(values(17)*4):9+int(values(17)*4))
  end function

  subroutine lifecycle_now(stamp, monotonic)
    integer(int64), intent(out) :: stamp
    real(real64), intent(out) :: monotonic
    integer :: v(8)
    integer(int64) :: y, m, era, yoe, doy, days, ticks, rate
    call date_and_time(values=v)
    y = v(1); m = v(2)
    if (m <= 2) y = y - 1
    era = y / 400
    yoe = y - era*400
    if (m > 2) then
      m = m - 3
    else
      m = m + 9
    end if
    doy = (153*m+2)/5 + v(3)-1
    days = era*146097 + yoe*365 + yoe/4 - yoe/100 + doy - 719468
    stamp = ((days*86400 + int(v(5),int64)*3600 + v(6)*60 + v(7) - v(4)*60)*1000 + v(8))*1000000
    call system_clock(count=ticks, count_rate=rate)
    monotonic = 0
    if (rate > 0) monotonic = real(ticks,real64)/real(rate,real64)
  end subroutine

  recursive subroutine lifecycle_enter(scope, observer, ctx, run_id, session_id)
    type(lifecycle_scope), target, intent(inout) :: scope
    procedure(lifecycle_observer), pointer, intent(in) :: observer
    class(*), pointer, intent(in) :: ctx
    character(*), intent(in) :: run_id, session_id
    character(128) :: root, parent
    root = run_id; parent = ''
    if (depth >= size(parents)) return
    if (associated(active)) then
      if (active%run_token > 0) then
        root = active%entries(active%run_token)%item%root_run_id
        parent = active%entries(active%run_token)%item%run_id
      end if
    end if
    depth = depth + 1
    parents(depth)%previous => active
    active => scope
    scope%observer => observer
    scope%ctx => ctx
    if (allocated(scope%entries)) deallocate(scope%entries)
    allocate(scope%entries(0))
    scope%run_token = 0
    call lifecycle_begin('run', scope%run_token, run_id=run_id, session_id=session_id, &
      root_id=trim(root), parent_run=trim(parent))
  end subroutine

  recursive subroutine lifecycle_begin(kind, token, target, run_id, session_id, root_id, parent_run)
    character(*), intent(in) :: kind
    integer, intent(out) :: token
    character(*), optional, intent(in) :: target, run_id, session_id, root_id, parent_run
    type(lifecycle_entry) :: entry
    integer :: parent, i
    token = 0
    if (.not. associated(active)) return
    if (.not. associated(active%observer)) return
    parent = active%run_token
    if (kind == 'policy') then
      do i = size(active%entries), 1, -1
        if (.not. active%entries(i)%open) cycle
        if (index(trim(active%entries(i)%item%kind), 'Action') > 0) then
          parent = i
          exit
        end if
      end do
    end if
    if (parent > 0) then
      entry%item = active%entries(parent)%item
      entry%item%parent_id = entry%item%id
    end if
    if (present(run_id)) entry%item%run_id = run_id
    if (present(root_id)) entry%item%root_run_id = root_id
    if (present(parent_run)) entry%item%parent_run_id = parent_run
    if (present(session_id)) entry%item%session_id = session_id
    entry%item%id = lifecycle_uuid()
    entry%item%kind = kind
    entry%item%phase = 'start'
    entry%item%outcome = ''
    entry%item%code = ''; entry%item%category = ''; entry%item%operation = ''
    entry%item%attempt_id = ''
    if (index(kind, 'Action') > 0) entry%item%action_id = entry%item%id
    entry%target = ''
    if (present(target)) entry%target = target
    entry%open = .true.
    call lifecycle_now(entry%item%at_unix_nano, entry%item%monotonic_seconds)
    active%entries = [active%entries, entry]
    token = size(active%entries)
    call notify(entry%item)
  end subroutine

  recursive subroutine lifecycle_dispatch(kind, target, token)
    character(*), intent(in) :: kind, target
    integer, intent(out) :: token
    integer :: i
    type(lifecycle_entry) :: entry
    token = 0
    if (.not. associated(active)) return
    do i = size(active%entries), 1, -1
      if (.not. active%entries(i)%open) cycle
      if (trim(active%entries(i)%item%kind) /= kind//'Action') cycle
      if (active%entries(i)%target /= target) cycle
      entry = active%entries(i)
      entry%item%parent_id = entry%item%id
      entry%item%id = lifecycle_uuid()
      entry%item%attempt_id = entry%item%id
      entry%item%kind = kind//'Attempt'
      call lifecycle_now(entry%item%at_unix_nano, entry%item%monotonic_seconds)
      active%entries = [active%entries, entry]
      token = size(active%entries)
      call notify(entry%item)
      return
    end do
  end subroutine

  recursive subroutine lifecycle_end(token, error)
    integer, intent(in) :: token
    type(sdk_error), intent(in) :: error
    type(lifecycle_event) :: item
    if (.not. associated(active)) return
    if (token < 1 .or. token > size(active%entries)) return
    if (.not. active%entries(token)%open) return
    active%entries(token)%open = .false.
    item = active%entries(token)%item
    item%phase = 'end'
    call lifecycle_now(item%at_unix_nano, item%monotonic_seconds)
    call lifecycle_classify(item, string_value(error%code))
    call notify(item)
  end subroutine

  subroutine lifecycle_classify(item, code)
    type(lifecycle_event), intent(inout) :: item
    character(*), intent(in) :: code
    item%outcome = 'completed'
    item%operation = 'run.execute'
    item%category = ''; item%code = ''
    select case(trim(item%kind))
    case('policy'); item%operation = 'policy.authorize'
    case('modelAction','modelAttempt'); item%operation = 'model.generate'
    case('toolAction','toolAttempt'); item%operation = 'tool.invoke'
    end select
    if (len_trim(code) == 0) return
    item%outcome = 'failed'
    select case(code)
    case('AGENT_CANCELLED','AGENT_DEADLINE_EXCEEDED')
      item%code = code; item%category = 'lifecycle'
      item%outcome = 'cancelled'
      if (code == 'AGENT_DEADLINE_EXCEEDED') item%outcome = 'timeout'
    case('AGENT_POLICY_DENIED','AGENT_APPROVAL_DENIED','AGENT_TOOL_NOT_ALLOWED')
      item%code = code; item%category = 'governance'; item%outcome = 'policy-denied'
    case('AGENT_MAX_STEPS','AGENT_MAX_TOKENS','AGENT_CONTEXT_BUDGET', &
        'AGENT_MODEL_CALL_LIMIT','AGENT_TOOL_CALL_LIMIT')
      item%code = code; item%category = 'resource'
    case default
      select case(trim(item%operation))
      case('policy.authorize'); item%code = 'AGENT_POLICY_FAILED'; item%category = 'governance'
      case('model.generate'); item%code = 'AGENT_MODEL_FAILED'; item%category = 'model'
      case('tool.invoke'); item%code = 'TOOL_INVOCATION_FAILED'; item%category = 'tool'
      case default; item%code = 'EXECUTION_INTERNAL'; item%category = 'internal'
      end select
    end select
  end subroutine

  recursive subroutine lifecycle_leave(scope, error)
    type(lifecycle_scope), target, intent(inout) :: scope
    type(sdk_error), intent(in) :: error
    integer :: i
    if (.not. associated(active, scope)) return
    do i = size(scope%entries), 1, -1
      call lifecycle_end(i, error)
    end do
    active => parents(depth)%previous
    nullify(parents(depth)%previous)
    depth = depth - 1
  end subroutine

  subroutine lifecycle_batch_end(tokens, results, error)
    integer, intent(in) :: tokens(:)
    type(tool_batch_result), allocatable, intent(in) :: results(:)
    type(sdk_error), intent(in) :: error
    type(sdk_error) :: local
    integer :: i
    do i = 1, size(tokens)
      local = error
      if (allocated(results)) then
        if (size(results) == size(tokens)) local%code = string_value(results(i)%error)
      end if
      call lifecycle_end(tokens(i), local)
    end do
  end subroutine

  recursive subroutine notify(item)
    type(lifecycle_event), intent(in) :: item
    type(sdk_error) :: ignored
    if (associated(active%observer)) call active%observer(active%ctx, item, ignored)
  end subroutine
end module
