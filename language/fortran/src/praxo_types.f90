module praxo_types
  use iso_fortran_env, only: int64, real64
  implicit none
  private
  public :: sdk_error, usage, tool_call, message, tool_spec, request, response
  public :: session, event, action, decision, run_result, text_message, string_value
  public :: string_item, same_string, tool_batch_result, tool_parameters_json
  public :: sdk_error_attach_secondary
  public :: outcome_record, outcome_ledger, memory_outcome_ledger
  public :: memory_outcome_ledger_init, memory_outcome_ledger_record
  public :: memory_outcome_ledger_load, memory_outcome_ledger_records
  public :: execution_deadline_scope, execution_deadline_enter, execution_deadline_leave
  public :: execution_deadline_active, execution_deadline_current
  public :: execution_deadline_remaining, execution_deadline_expired
  public :: execution_deadline_owned
  public :: execution_correlation, current_correlation
  public :: execution_correlation_scope, execution_correlation_enter, execution_correlation_leave
  public :: append_message
  public :: PRAXO_SPEC_VERSION, PRAXO_SDK_VERSION

  character(*), parameter :: PRAXO_SPEC_VERSION = '0.4.0'
  character(*), parameter :: PRAXO_SDK_VERSION = '0.24.0'

  type :: string_item
    character(:), allocatable :: value
  end type

  type :: sdk_error
    character(:), allocatable :: code
    character(:), allocatable :: message
    character(:), allocatable :: secondary(:)
  contains
    procedure :: failed
  end type

  type :: usage
    integer(int64) :: input_tokens = 0, output_tokens = 0
  end type

  type :: tool_call
    character(:), allocatable :: id, name, arguments
  end type

  type :: message
    character(:), allocatable :: role, content, tool_call_id
    type(tool_call), allocatable :: tool_calls(:)
  end type

  type :: tool_spec
    character(:), allocatable :: name, description
    character(:), allocatable :: parameters, risk
  end type

  type :: request
    type(message), allocatable :: messages(:)
    type(tool_spec), allocatable :: tools(:)
  end type

  type :: response
    type(message) :: message
    type(usage) :: usage
  end type

  type :: session
    character(:), allocatable :: id
    type(message), allocatable :: messages(:)
  end type

  type :: event
    character(:), allocatable :: kind, session_id, run_id, tool_name, arguments
  end type

  type :: action
    character(:), allocatable :: kind, session_id, tool_name, arguments
  end type

  type :: decision
    logical :: allowed = .false.
    character(:), allocatable :: reason
  end type

  type :: run_result
    character(:), allocatable :: run_id, output
    integer :: steps = 0
    type(usage) :: usage
  end type

  type :: tool_batch_result
    character(:), allocatable :: id, output, error
  end type

  type :: outcome_record
    character(:), allocatable :: run_id, session_id, state, reason, effect_certainty
    logical :: retry_authorized = .false.
  end type

  type, abstract :: outcome_ledger
  contains
    procedure(outcome_ledger_record_interface), deferred :: record_outcome
  end type

  abstract interface
    subroutine outcome_ledger_record_interface(self, record, error)
      import :: outcome_ledger, outcome_record, sdk_error
      class(outcome_ledger), intent(inout) :: self
      type(outcome_record), intent(in) :: record
      type(sdk_error), intent(inout) :: error
    end subroutine
  end interface

  type, extends(outcome_ledger) :: memory_outcome_ledger
    type(outcome_record), allocatable :: items(:)
  contains
    procedure :: record_outcome => memory_outcome_record
  end type

  type :: execution_deadline_scope
    logical :: previous_active = .false.
    logical :: previous_owned = .false.
    real(real64) :: previous_at = 0.0_real64
  end type

  type :: execution_correlation
    character(:), allocatable :: run_id, root_run_id, parent_run_id, session_id
  end type

  type :: execution_correlation_scope
    logical :: active = .false.
    type(execution_correlation) :: previous
  end type

  logical :: execution_correlation_active_state = .false.
  type(execution_correlation) :: execution_correlation_current_state
  logical :: execution_deadline_active_state = .false.
  logical :: execution_deadline_owned_state = .false.
  real(real64) :: execution_deadline_at_state = 0.0_real64
contains
  logical function same_string(a, b) result(equal)
    character(*), intent(in) :: a, b
    equal = len(a) == len(b) .and. a == b
  end function

  logical function failed(self)
    class(sdk_error), intent(in) :: self
    failed = .false.
    if (allocated(self%code)) failed = len(self%code) > 0
  end function

  subroutine sdk_error_attach_secondary(self, code)
    class(sdk_error), intent(inout) :: self
    character(*), intent(in) :: code
    character(:), allocatable :: expanded(:)
    integer :: count, width, index
    if (len_trim(code) == 0) return
    if (allocated(self%code)) then
      if (trim(self%code) == trim(code)) return
    end if
    count = 0
    width = 1
    if (allocated(self%secondary)) then
      count = size(self%secondary)
      if (count > 0) width = maxval(len_trim(self%secondary))
      do index = 1, count
        if (trim(self%secondary(index)) == trim(code)) return
      end do
    end if
    width = max(width, len_trim(code))
    if (width < 1) width = 1
    allocate(character(len=width) :: expanded(count + 1))
    do index = 1, count
      expanded(index) = self%secondary(index)
    end do
    expanded(count + 1) = code
    call move_alloc(expanded, self%secondary)
  end subroutine

  subroutine memory_outcome_ledger_init(self)
    type(memory_outcome_ledger), intent(out) :: self
    allocate(self%items(0))
  end subroutine

  subroutine memory_outcome_record(self, record, error)
    class(memory_outcome_ledger), intent(inout) :: self
    type(outcome_record), intent(in) :: record
    type(sdk_error), intent(inout) :: error
    type(outcome_record), allocatable :: expanded(:)
    integer :: count, index
    logical :: replaced
    if (.not. outcome_record_valid(record)) then
      if (.not. allocated(error%code)) error%code = ''
      if (len_trim(error%code) == 0) error%code = 'AGENT_INVALID_OPTIONS'
      return
    end if
    count = 0
    replaced = .false.
    if (allocated(self%items)) count = size(self%items)
    do index = 1, count
      if (allocated(self%items(index)%run_id)) then
        if (trim(self%items(index)%run_id) == trim(record%run_id)) then
          self%items(index) = record
          replaced = .true.
          exit
        end if
      end if
    end do
    if (replaced) return
    allocate(expanded(count + 1))
    do index = 1, count
      expanded(index) = self%items(index)
    end do
    expanded(count + 1) = record
    call move_alloc(expanded, self%items)
  end subroutine

  subroutine memory_outcome_ledger_record(self, record, error)
    type(memory_outcome_ledger), intent(inout) :: self
    type(outcome_record), intent(in) :: record
    type(sdk_error), intent(inout) :: error
    call memory_outcome_record(self, record, error)
  end subroutine

  subroutine memory_outcome_ledger_load(self, run_id, record, found)
    type(memory_outcome_ledger), intent(in) :: self
    character(*), intent(in) :: run_id
    type(outcome_record), intent(out) :: record
    logical, intent(out) :: found
    integer :: index
    found = .false.
    if (.not. allocated(self%items)) return
    do index = size(self%items), 1, -1
      if (.not. allocated(self%items(index)%run_id)) cycle
      if (trim(self%items(index)%run_id) == trim(run_id)) then
        record = self%items(index)
        found = .true.
        return
      end if
    end do
  end subroutine

  subroutine memory_outcome_ledger_records(self, items)
    type(memory_outcome_ledger), intent(in) :: self
    type(outcome_record), allocatable, intent(out) :: items(:)
    if (allocated(self%items)) then
      items = self%items
    else
      allocate(items(0))
    end if
  end subroutine

  logical function outcome_record_valid(record) result(valid)
    type(outcome_record), intent(in) :: record
    valid = .true.
    if (.not. allocated(record%run_id)) then
      valid = .false.
      return
    end if
    if (len_trim(record%run_id) == 0) then
      valid = .false.
      return
    end if
    if (.not. allocated(record%state)) then
      valid = .false.
      return
    end if
    select case (trim(record%state))
    case ('succeeded', 'failed', 'cancelled')
    case default
      valid = .false.
      return
    end select
    if (.not. allocated(record%reason)) then
      valid = .false.
      return
    end if
    if (len_trim(record%reason) == 0) then
      valid = .false.
      return
    end if
    if (.not. allocated(record%effect_certainty)) then
      valid = .false.
      return
    end if
    select case (trim(record%effect_certainty))
    case ('committed', 'no-effect', 'unknown')
    case default
      valid = .false.
      return
    end select
    if (record%retry_authorized) then
      if (trim(record%effect_certainty) == 'unknown') then
        valid = .false.
        return
      end if
    end if
  end function

  subroutine execution_deadline_enter(timeout, scope)
    real(real64), intent(in) :: timeout
    type(execution_deadline_scope), intent(out) :: scope
    real(real64) :: candidate
    scope%previous_active = execution_deadline_active_state
    scope%previous_owned = execution_deadline_owned_state
    scope%previous_at = execution_deadline_at_state
    if (timeout <= 0.0_real64) return
    candidate = execution_now_seconds() + timeout
    if (execution_deadline_active_state) then
      if (execution_deadline_at_state < candidate) candidate = execution_deadline_at_state
    end if
    execution_deadline_active_state = .true.
    execution_deadline_owned_state = .true.
    execution_deadline_at_state = candidate
  end subroutine

  subroutine execution_deadline_leave(scope)
    type(execution_deadline_scope), intent(in) :: scope
    execution_deadline_active_state = scope%previous_active
    execution_deadline_owned_state = scope%previous_owned
    execution_deadline_at_state = scope%previous_at
  end subroutine

  logical function execution_deadline_active()
    execution_deadline_active = execution_deadline_active_state
  end function

  function execution_deadline_current() result(at)
    real(real64) :: at
    if (execution_deadline_active_state) then
      at = execution_deadline_at_state
    else
      at = -1.0_real64
    end if
  end function

  function execution_deadline_remaining() result(seconds)
    real(real64) :: seconds
    if (.not. execution_deadline_active_state) then
      seconds = -1.0_real64
      return
    end if
    seconds = execution_deadline_at_state - execution_now_seconds()
    if (seconds < 0.0_real64) seconds = 0.0_real64
  end function

  logical function execution_deadline_expired()
    execution_deadline_expired = .false.
    if (.not. execution_deadline_active_state) return
    execution_deadline_expired = execution_now_seconds() >= execution_deadline_at_state
  end function

  logical function execution_deadline_owned()
    execution_deadline_owned = execution_deadline_active_state .and. execution_deadline_owned_state
  end function

  subroutine current_correlation(correlation)
    type(execution_correlation), intent(out) :: correlation
    if (execution_correlation_active_state) then
      correlation = execution_correlation_current_state
    else
      correlation%run_id = ''
      correlation%root_run_id = ''
      correlation%parent_run_id = ''
      correlation%session_id = ''
    end if
  end subroutine

  subroutine execution_correlation_enter(run_id, session_id, scope)
    character(*), intent(in) :: run_id, session_id
    type(execution_correlation_scope), intent(out) :: scope
    type(execution_correlation) :: parent
    scope%active = execution_correlation_active_state
    if (execution_correlation_active_state) then
      scope%previous = execution_correlation_current_state
      parent = execution_correlation_current_state
      if (allocated(parent%root_run_id)) then
        if (len_trim(parent%root_run_id) > 0) then
          execution_correlation_current_state%root_run_id = parent%root_run_id
        else
          execution_correlation_current_state%root_run_id = run_id
        end if
      else
        execution_correlation_current_state%root_run_id = run_id
      end if
      if (allocated(parent%run_id)) then
        execution_correlation_current_state%parent_run_id = parent%run_id
      else
        execution_correlation_current_state%parent_run_id = ''
      end if
    else
      execution_correlation_current_state%root_run_id = run_id
      execution_correlation_current_state%parent_run_id = ''
    end if
    execution_correlation_current_state%run_id = run_id
    execution_correlation_current_state%session_id = session_id
    execution_correlation_active_state = .true.
  end subroutine

  subroutine execution_correlation_leave(scope)
    type(execution_correlation_scope), intent(in) :: scope
    if (scope%active) then
      execution_correlation_current_state = scope%previous
      execution_correlation_active_state = .true.
    else
      execution_correlation_active_state = .false.
      execution_correlation_current_state%run_id = ''
      execution_correlation_current_state%root_run_id = ''
      execution_correlation_current_state%parent_run_id = ''
      execution_correlation_current_state%session_id = ''
    end if
  end subroutine

  function execution_now_seconds() result(now)
    real(real64) :: now
    integer(int64) :: count, rate, count_max
    real :: fallback
    call system_clock(count, rate, count_max)
    if (rate <= 0_int64) then
      call cpu_time(fallback)
      now = real(fallback, real64)
    else
      now = real(count, real64) / real(rate, real64)
    end if
  end function

  function string_value(value) result(text)
    character(:), allocatable, intent(in) :: value
    character(:), allocatable :: text
    text = ''
    if (allocated(value)) text = value
  end function

  function tool_parameters_json(spec) result(text)
    type(tool_spec), intent(in) :: spec
    character(:), allocatable :: text
    text = string_value(spec%parameters)
    if (len_trim(text) == 0) text = '{"type":"object"}'
  end function

  function text_message(role, content, call_id) result(item)
    character(*), intent(in) :: role, content
    character(*), optional, intent(in) :: call_id
    type(message) :: item
    item%role = role
    item%content = content
    item%tool_call_id = ''
    if (present(call_id)) item%tool_call_id = call_id
    allocate(item%tool_calls(0))
  end function
  subroutine append_message(messages, item)
    type(message), allocatable, intent(inout) :: messages(:)
    type(message), intent(in) :: item
    type(message), allocatable :: expanded(:)
    integer :: count
    count = size(messages)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = messages
    expanded(count + 1) = item
    call move_alloc(expanded, messages)
  end subroutine
end module
