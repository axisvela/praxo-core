module praxo_contract04_diag
  implicit none
  private
  public :: contract04_diagnostic, contract04_diagnostics, contract04_error
  public :: contract04_stage_rank, contract04_sort_diagnostics
  public :: contract04_add_diagnostic, contract04_has_diagnostic

  type :: contract04_diagnostic
    character(:), allocatable :: stage
    character(:), allocatable :: code
    character(:), allocatable :: path
    character(:), allocatable :: message
  end type

  type :: contract04_diagnostics
    type(contract04_diagnostic), allocatable :: items(:)
  contains
    procedure :: add => add_diagnostic_method
    procedure :: count => count_method
    procedure :: has => has_method
    procedure :: primary_code => primary_code_method
    procedure :: clear => clear_method
  end type

  type :: contract04_error
    logical :: failed = .false.
    character(:), allocatable :: primary_code
    type(contract04_diagnostic), allocatable :: diagnostics(:)
    type(contract04_diagnostic), allocatable :: cleanup(:)
  end type
contains
  subroutine add_diagnostic_method(self, stage, code, path, message)
    class(contract04_diagnostics), intent(inout) :: self
    character(*), intent(in) :: stage, code, path, message
    call contract04_add_diagnostic(self%items, stage, code, path, message)
  end subroutine

  integer function count_method(self) result(count)
    class(contract04_diagnostics), intent(in) :: self
    count = 0
    if (allocated(self%items)) count = size(self%items)
  end function

  logical function has_method(self, stage, code) result(found)
    class(contract04_diagnostics), intent(in) :: self
    character(*), intent(in) :: stage, code
    found = contract04_has_diagnostic(self%items, stage, code)
  end function

  function primary_code_method(self) result(code)
    class(contract04_diagnostics), intent(in) :: self
    character(:), allocatable :: code
    code = ''
    if (allocated(self%items)) then
      if (size(self%items) > 0) code = self%items(1)%code
    end if
  end function

  subroutine clear_method(self)
    class(contract04_diagnostics), intent(inout) :: self
    if (allocated(self%items)) deallocate(self%items)
  end subroutine

  subroutine contract04_add_diagnostic(items, stage, code, path, message)
    type(contract04_diagnostic), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: stage, code, path, message
    type(contract04_diagnostic), allocatable :: expanded(:)
    integer :: count
    count = 0
    if (allocated(items)) count = size(items)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1)%stage = stage
    expanded(count + 1)%code = code
    expanded(count + 1)%path = path
    expanded(count + 1)%message = message
    call move_alloc(expanded, items)
  end subroutine

  logical function contract04_has_diagnostic(items, stage, code) result(found)
    type(contract04_diagnostic), intent(in) :: items(:)
    character(*), intent(in) :: stage, code
    integer :: i
    found = .false.
    do i = 1, size(items)
      if (items(i)%stage == stage .and. items(i)%code == code) then
        found = .true.
        return
      end if
    end do
  end function

  integer function contract04_stage_rank(stage) result(rank)
    character(*), intent(in) :: stage
    select case (stage)
    case ('parse')
      rank = 0
    case ('schema')
      rank = 1
    case ('semantics')
      rank = 2
    case ('binding')
      rank = 3
    case ('run')
      rank = 4
    case default
      rank = 9
    end select
  end function

  subroutine contract04_sort_diagnostics(items)
    type(contract04_diagnostic), allocatable, intent(inout) :: items(:)
    type(contract04_diagnostic) :: temporary
    integer :: i, j
    if (.not. allocated(items)) return
    do i = 2, size(items)
      temporary = items(i)
      j = i - 1
      do while (j >= 1)
        if (.not. diag_after(items(j), temporary)) exit
        items(j + 1) = items(j)
        j = j - 1
      end do
      items(j + 1) = temporary
    end do
  end subroutine

  logical function diag_after(left, right) result(after)
    type(contract04_diagnostic), intent(in) :: left, right
    integer :: lr, rr, cmp
    lr = contract04_stage_rank(left%stage)
    rr = contract04_stage_rank(right%stage)
    if (lr /= rr) then
      after = lr > rr
      return
    end if
    cmp = path_compare(left%path, right%path)
    if (cmp /= 0) then
      after = cmp > 0
      return
    end if
    after = left%code > right%code
  end function

  integer function path_compare(left, right) result(cmp)
    character(*), intent(in) :: left, right
    if (len(left) == 0 .and. len(right) == 0) then
      cmp = 0
    else if (len(left) == 0) then
      cmp = -1
    else if (len(right) == 0) then
      cmp = 1
    else if (llt(left, right)) then
      cmp = -1
    else if (left == right) then
      cmp = 0
    else
      cmp = 1
    end if
  end function
end module
