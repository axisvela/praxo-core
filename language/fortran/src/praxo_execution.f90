module praxo_execution
  use praxo_types
  use praxo_interfaces, only: registry
  implicit none
  private
  public :: PRAXO_EXECUTION_SPEC_VERSION
  public :: EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN
  public :: execution_outcome, execution_outcome_from_evidence
  public :: execution_outcome_valid, execution_outcome_validate
  public :: outcome_record, outcome_ledger, memory_outcome_ledger
  public :: memory_outcome_ledger_init, memory_outcome_ledger_record
  public :: memory_outcome_ledger_load, memory_outcome_ledger_records
  public :: execution_ledger, execution_ledger_init, execution_ledger_primary
  public :: execution_ledger_secondary, execution_ledger_failed, execution_ledger_reported
  public :: execution_terminal, execution_terminal_init, execution_terminal_begin
  public :: execution_terminal_cancel, execution_terminal_commit
  public :: execution_terminal_committed, execution_terminal_state
  public :: execution_deadline_scope, execution_deadline_enter, execution_deadline_leave
  public :: execution_deadline_active, execution_deadline_current
  public :: execution_deadline_remaining, execution_deadline_expired
  public :: execution_deadline_owned
  public :: execution_metric, execution_metric_labels_valid, execution_metric_for
  public :: execution_effective_message
  public :: execution_snapshot_names, execution_copy_names, execution_valid_scope
  public :: execution_restrict_scope

  character(*), parameter :: PRAXO_EXECUTION_SPEC_VERSION = '0.4.0'
  character(*), parameter :: EFFECT_COMMITTED = 'committed'
  character(*), parameter :: EFFECT_NO_EFFECT = 'no-effect'
  character(*), parameter :: EFFECT_UNKNOWN = 'unknown'

  type :: execution_outcome
    character(:), allocatable :: state, reason, effect
  end type

  type :: execution_ledger
    character(:), allocatable :: primary, primary_boundary
    character(:), allocatable :: secondary(:)
  end type

  type :: execution_terminal
    character(:), allocatable :: state
    logical :: cancel_requested = .false.
    logical :: committed = .false.
  end type

  type :: execution_metric
    character(:), allocatable :: code, category, operation
  end type
contains
  subroutine execution_outcome_from_evidence(state, reason, evidence, outcome)
    character(*), intent(in) :: state, reason, evidence
    type(execution_outcome), intent(out) :: outcome
    outcome%state = state
    outcome%reason = reason
    select case (trim(evidence))
    case (EFFECT_COMMITTED)
      outcome%effect = EFFECT_COMMITTED
    case (EFFECT_NO_EFFECT)
      outcome%effect = EFFECT_NO_EFFECT
    case default
      outcome%effect = EFFECT_UNKNOWN
    end select
  end subroutine

  logical function execution_outcome_valid(record) result(valid)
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
    case (EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN)
    case default
      valid = .false.
      return
    end select
    if (record%retry_authorized) then
      if (trim(record%effect_certainty) == EFFECT_UNKNOWN) then
        valid = .false.
        return
      end if
    end if
  end function

  subroutine execution_outcome_validate(record, error)
    type(outcome_record), intent(in) :: record
    type(sdk_error), intent(inout) :: error
    if (execution_outcome_valid(record)) return
    if (.not. allocated(error%code)) then
      error%code = ''
    end if
    if (len_trim(error%code) == 0) error%code = 'AGENT_INVALID_OPTIONS'
  end subroutine

  subroutine execution_ledger_init(self)
    class(execution_ledger), intent(out) :: self
    self%primary = ''
    self%primary_boundary = ''
    allocate(character(len=1) :: self%secondary(0))
  end subroutine

  subroutine execution_ledger_primary(self, code, boundary)
    class(execution_ledger), intent(inout) :: self
    character(*), intent(in) :: code
    character(*), intent(in), optional :: boundary
    if (.not. allocated(self%primary)) then
      self%primary = ''
      self%primary_boundary = ''
    end if
    if (len_trim(self%primary) > 0) return
    self%primary = code
    self%primary_boundary = ''
    if (present(boundary)) self%primary_boundary = boundary
  end subroutine

  subroutine execution_ledger_secondary(self, code)
    class(execution_ledger), intent(inout) :: self
    character(*), intent(in) :: code
    character(:), allocatable :: expanded(:)
    integer :: count, width, index
    if (len_trim(code) == 0) return
    if (allocated(self%primary)) then
      if (trim(self%primary) == trim(code)) return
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

  logical function execution_ledger_failed(self)
    class(execution_ledger), intent(in) :: self
    execution_ledger_failed = .false.
    if (.not. allocated(self%primary)) return
    execution_ledger_failed = len_trim(self%primary) > 0
  end function

  function execution_ledger_reported(self) result(code)
    class(execution_ledger), intent(in) :: self
    character(:), allocatable :: code
    code = ''
    if (execution_ledger_failed(self)) then
      code = self%primary
      return
    end if
    if (allocated(self%secondary)) then
      if (size(self%secondary) > 0) code = self%secondary(1)
    end if
  end function

  subroutine execution_terminal_init(self)
    class(execution_terminal), intent(out) :: self
    self%state = ''
    self%cancel_requested = .false.
    self%committed = .false.
  end subroutine

  subroutine execution_terminal_begin(self)
    class(execution_terminal), intent(inout) :: self
    if (self%committed) return
    self%state = 'started'
  end subroutine

  subroutine execution_terminal_cancel(self)
    class(execution_terminal), intent(inout) :: self
    if (self%committed) return
    self%cancel_requested = .true.
  end subroutine

  logical function execution_terminal_commit(self, kind) result(accepted)
    class(execution_terminal), intent(inout) :: self
    character(*), intent(in) :: kind
    accepted = .false.
    if (self%committed) return
    select case (trim(kind))
    case ('completed')
      if (self%cancel_requested) then
        self%state = 'failed'
        self%committed = .true.
        return
      end if
      self%state = 'completed'
      self%committed = .true.
      accepted = .true.
    case ('failed')
      self%state = 'failed'
      self%committed = .true.
      accepted = .true.
    end select
  end function

  logical function execution_terminal_committed(self)
    class(execution_terminal), intent(in) :: self
    execution_terminal_committed = self%committed
  end function

  function execution_terminal_state(self) result(state)
    class(execution_terminal), intent(in) :: self
    character(:), allocatable :: state
    state = ''
    if (allocated(self%state)) state = self%state
  end function

  logical function execution_metric_labels_valid(names) result(valid)
    character(*), intent(in) :: names(:)
    integer :: index
    valid = .true.
    do index = 1, size(names)
      select case (trim(names(index)))
      case ('code', 'category', 'operation')
      case default
        valid = .false.
        return
      end select
    end do
  end function

  function execution_metric_for(code, category, operation) result(metric)
    character(*), intent(in) :: code, category, operation
    type(execution_metric) :: metric
    metric%code = code
    metric%category = category
    metric%operation = operation
  end function

  function execution_effective_message(proposal, calls) result(item)
    type(message), intent(in) :: proposal
    type(tool_call), intent(in) :: calls(:)
    type(message) :: item
    item%role = proposal%role
    item%content = proposal%content
    item%tool_call_id = proposal%tool_call_id
    item%tool_calls = calls
  end function

  function execution_snapshot_names(registry_ptr) result(names)
    type(registry), pointer, intent(in) :: registry_ptr
    character(:), allocatable :: names(:)
    type(tool_spec), allocatable :: specs(:)
    integer :: index, width
    if (.not. associated(registry_ptr)) then
      allocate(character(len=1) :: names(0))
      return
    end if
    specs = registry_ptr%specs()
    width = 1
    do index = 1, size(specs)
      width = max(width, len_trim(specs(index)%name))
    end do
    if (width < 1) width = 1
    allocate(character(len=width) :: names(size(specs)))
    do index = 1, size(specs)
      names(index) = specs(index)%name
    end do
  end function

  function execution_copy_names(source) result(names)
    character(*), intent(in) :: source(:)
    character(:), allocatable :: names(:)
    integer :: width
    width = 1
    if (size(source) > 0) width = maxval(len_trim(source))
    if (width < 1) width = 1
    allocate(character(len=width) :: names(size(source)))
    names = source
  end function

  logical function execution_valid_scope(names) result(valid)
    character(*), intent(in) :: names(:)
    integer :: index
    valid = .true.
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) then
        valid = .false.
        return
      end if
    end do
  end function

  function execution_restrict_scope(names, legacy) result(out)
    character(*), intent(in) :: names(:)
    character(:), allocatable, intent(in), optional :: legacy(:)
    character(:), allocatable :: out(:)
    integer :: index, count, width
    logical :: restrict
    restrict = .false.
    if (present(legacy)) then
      if (allocated(legacy)) restrict = size(legacy) > 0
    end if
    count = 0
    width = 1
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) cycle
      if (restrict) then
        if (.not. name_in(legacy, names(index))) cycle
      end if
      count = count + 1
      width = max(width, len_trim(names(index)))
    end do
    allocate(character(len=width) :: out(count))
    count = 0
    do index = 1, size(names)
      if (len_trim(names(index)) == 0) cycle
      if (restrict) then
        if (.not. name_in(legacy, names(index))) cycle
      end if
      count = count + 1
      out(count) = names(index)
    end do
  end function

  logical function name_in(names, name) result(matches)
    character(*), intent(in) :: names(:), name
    integer :: index
    matches = .false.
    do index = 1, size(names)
      if (trim(names(index)) == trim(name)) then
        matches = .true.
        return
      end if
    end do
  end function
end module
