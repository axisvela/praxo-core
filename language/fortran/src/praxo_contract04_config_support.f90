module praxo_contract04_config_support
  use iso_fortran_env, only: real64
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_error
  use praxo_contract04_config_types, only: contract04_cleanup_entry
  use praxo_contract04_config_lifecycle, only: contract04_release_entries
  implicit none
  private
  public :: fail_one, fail_list, fail_with_cleanup, append_string, in_strings, append_cleanup
contains
  subroutine fail_one(error, stage, code, path, message)
    type(contract04_error), intent(out) :: error
    character(*), intent(in) :: stage, code, path, message
    error%failed = .true.
    error%primary_code = code
    allocate(error%diagnostics(1))
    error%diagnostics(1)%stage = stage
    error%diagnostics(1)%code = code
    error%diagnostics(1)%path = path
    error%diagnostics(1)%message = message
  end subroutine

  subroutine fail_list(error, diags)
    type(contract04_error), intent(out) :: error
    type(contract04_diagnostic), intent(in) :: diags(:)
    error%failed = .true.
    error%diagnostics = diags
    if (size(diags) > 0) error%primary_code = diags(1)%code
  end subroutine

  subroutine fail_with_cleanup(error, entries, timeout_ms)
    type(contract04_error), intent(inout) :: error
    type(contract04_cleanup_entry), allocatable, intent(inout) :: entries(:)
    integer, intent(in) :: timeout_ms
    type(contract04_diagnostic), allocatable :: cleanup(:), combined(:)
    integer :: before, after
    allocate(cleanup(0))
    call contract04_release_entries(entries, timeout_ms, cleanup)
    if (allocated(error%cleanup)) deallocate(error%cleanup)
    allocate(error%cleanup(size(cleanup)))
    if (size(cleanup) > 0) error%cleanup = cleanup
    before = size(error%diagnostics)
    after = size(cleanup)
    allocate(combined(before + after))
    if (before > 0) combined(:before) = error%diagnostics
    if (after > 0) combined(before + 1:) = cleanup
    call move_alloc(combined, error%diagnostics)
    error%failed = .true.
    if (len_trim(error%primary_code) == 0 .and. size(error%diagnostics) > 0) &
      error%primary_code = error%diagnostics(1)%code
  end subroutine

  subroutine append_string(items, value)
    character(:), allocatable, intent(inout) :: items(:)
    character(*), intent(in) :: value
    character(:), allocatable :: expanded(:)
    integer :: count
    count = size(items)
    allocate(character(len=len(value)) :: expanded(count + 1))
    if (count > 0) expanded(:count) = items
    expanded(count + 1) = value
    call move_alloc(expanded, items)
  end subroutine

  logical function in_strings(value, items) result(found)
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

  subroutine append_cleanup(entries, entry)
    type(contract04_cleanup_entry), allocatable, intent(inout) :: entries(:)
    type(contract04_cleanup_entry), intent(in) :: entry
    type(contract04_cleanup_entry), allocatable :: expanded(:)
    integer :: count
    count = size(entries)
    allocate(expanded(count + 1))
    if (count > 0) expanded(:count) = entries
    expanded(count + 1) = entry
    call move_alloc(expanded, entries)
  end subroutine
end module praxo_contract04_config_support
