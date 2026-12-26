module praxo_contract04_delegation_util
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error
  use praxo_json, only: json_document, json_get, json_children, json_kind, json_text
  use praxo_contract04_json, only: contract04_json_int
  implicit none
  private
  public :: contract04_unit_index, contract04_delegation_reject_code, append_text, in_list
  public :: intersect_names, delegation_error, node_is_int, parse_string_array
  public :: parse_root_limits, int_text, unique_names, string_val, UNIT_NAMES

  character(*), parameter :: UNIT_NAMES(3) = [character(10) :: 'childRuns', 'modelCalls', 'toolCalls']
contains
  integer function contract04_unit_index(unit) result(index)
    character(*), intent(in) :: unit
    select case (unit)
    case ('childRuns')
      index = 1
    case ('modelCalls')
      index = 2
    case ('toolCalls')
      index = 3
    case default
      index = 0
    end select
  end function

  function contract04_delegation_reject_code(outcome, unit) result(code)
    character(*), intent(in) :: outcome, unit
    character(:), allocatable :: code
    select case (outcome)
    case ('scope-denied')
      if (unit == 'childRuns') then
        code = 'AGENT_INVALID_OPTIONS'
      else
        code = 'AGENT_TOOL_NOT_ALLOWED'
      end if
    case ('policy-denied')
      code = 'AGENT_POLICY_DENIED'
    case ('policy-error')
      code = 'POLICY_ERROR'
    case ('cancelled')
      code = 'AGENT_CANCELLED'
    case ('budget-denied')
      if (unit == 'modelCalls') then
        code = 'AGENT_MODEL_CALL_LIMIT'
      else if (unit == 'toolCalls') then
        code = 'AGENT_TOOL_CALL_LIMIT'
      else
        code = 'AGENT_INVALID_OPTIONS'
      end if
    case default
      code = 'AGENT_INVALID_OPTIONS'
    end select
  end function

  subroutine append_text(items, value, unique)
    character(:), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: value
    logical, intent(in), optional :: unique
    character(:), allocatable :: expanded(:)
    integer :: count, i
    count = size(items)
    if (present(unique)) then
      if (unique) then
        do i = 1, count
          if (items(i) == value) return
        end do
      end if
    end if
    block
      integer :: mlen, k
      mlen = max(1, len_trim(value))
      do k = 1, count
        mlen = max(mlen, len_trim(items(k)))
      end do
      allocate(character(len=mlen) :: expanded(count + 1))
      do k = 1, count
        expanded(k) = trim(items(k))
      end do
      expanded(count + 1) = trim(value)
    end block
    call move_alloc(expanded, items)
  end subroutine

  logical function in_list(value, items) result(found)
    character(*), intent(in) :: value
    character(:), allocatable, intent(in) :: items(:)
    integer :: i
    found = .false.
    if (.not. allocated(items)) return
    do i = 1, size(items)
      if (items(i) == value) then
        found = .true.
        return
      end if
    end do
  end function

  function intersect_names(a, b) result(output)
    character(:), allocatable, intent(in) :: a(:), b(:)
    character(:), allocatable :: output(:), temp(:)
    integer :: i
    allocate(character(len=1) :: temp(0))
    if (allocated(a)) then
      do i = 1, size(a)
        if (in_list(a(i), b)) call append_text(temp, a(i), .true.)
      end do
    end if
    output = temp
  end function

  subroutine delegation_error(error, message)
    type(sdk_error), intent(out) :: error
    character(*), intent(in) :: message
    error%code = 'AGENT_INVALID_OPTIONS'
    error%message = message
  end subroutine

  logical function node_is_int(doc, node, minimum, maximum, value) result(ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer(int64), intent(in) :: minimum, maximum
    integer(int64), intent(out) :: value
    call contract04_json_int(doc, node, minimum, maximum, value, ok)
  end function

  subroutine parse_string_array(doc, node, output, ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(:), allocatable, intent(out) :: output(:)
    logical, intent(out) :: ok
    integer, allocatable :: children(:)
    integer :: i
    ok = .false.
    allocate(character(len=1) :: output(0))
    if (json_kind(doc, node) /= 'A') return
    children = json_children(doc, node)
    do i = 1, size(children)
      if (json_kind(doc, children(i)) /= 'S') return
      call append_text(output, json_text(doc, children(i)), .true.)
    end do
    ok = .true.
  end subroutine

  subroutine parse_root_limits(doc, node, limits, ok)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    integer(int64), intent(out) :: limits(3)
    logical, intent(out) :: ok
    integer, allocatable :: children(:)
    integer :: i, idx, child
    integer(int64) :: value
    ok = .false.
    limits = 0_int64
    if (json_kind(doc, node) /= 'O') return
    children = json_children(doc, node)
    if (size(children) /= 3) return
    do i = 1, 3
      idx = contract04_unit_index(UNIT_NAMES(i))
      child = json_get(doc, node, trim(UNIT_NAMES(i)))
      if (child <= 0) return
      if (.not. node_is_int(doc, child, 0_int64, 2147483647_int64, value)) return
      limits(idx) = value
    end do
    ok = .true.
  end subroutine

  function int_text(value) result(text)
    integer, intent(in) :: value
    character(:), allocatable :: text
    character(32) :: buffer
    write(buffer, '(i0)') value
    text = trim(adjustl(buffer))
  end function

  function unique_names(values) result(output)
    character(:), allocatable, intent(in) :: values(:)
    character(:), allocatable :: output(:)
    integer :: i
    allocate(character(len=1) :: output(0))
    if (.not. allocated(values)) return
    do i = 1, size(values)
      call append_text(output, values(i), .true.)
    end do
  end function

  function string_val(value) result(text)
    character(:), allocatable, intent(in) :: value
    character(:), allocatable :: text
    text = ''
    if (allocated(value)) text = value
  end function
end module praxo_contract04_delegation_util
