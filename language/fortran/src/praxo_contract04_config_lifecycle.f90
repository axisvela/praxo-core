module praxo_contract04_config_lifecycle
  use iso_fortran_env, only: real64
  use praxo_types, only: sdk_error
  use praxo_contract04_diag, only: contract04_diagnostic, contract04_diagnostics
  use praxo_contract04_config_types, only: contract04_cleanup_entry, &
    contract04_assembly_handle, C04_CLEANUP_MCP, C04_CLEANUP_EXTENSION
  implicit none
  private
  public :: contract04_now_ms, contract04_release_entries
  public :: contract04_handle_close, contract04_handle_release, contract04_handle_dispose
contains
  function contract04_now_ms() result(now)
    real(real64) :: now
    integer :: count, rate, count_max
    call system_clock(count, rate, count_max)
    if (rate <= 0) then
      now = 0.0_real64
    else
      now = real(count, real64) * 1000.0_real64 / real(rate, real64)
    end if
  end function

  subroutine contract04_release_entries(entries, cleanup_timeout_ms, diags)
    type(contract04_cleanup_entry), allocatable, intent(inout) :: entries(:)
    integer, intent(in) :: cleanup_timeout_ms
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    type(contract04_diagnostics) :: list
    type(sdk_error) :: close_error
    real(real64) :: started, elapsed
    integer :: i
    allocate(diags(0))
    if (.not. allocated(entries)) return
    do i = size(entries), 1, -1
      if (.not. entries(i)%active) cycle
      if (entries(i)%attempted) cycle
      entries(i)%attempted = .true.
      if (.not. entries(i)%has_resource) cycle
      close_error%code = ''
      started = contract04_now_ms()
      select case (entries(i)%kind)
      case (C04_CLEANUP_MCP)
        if (associated(entries(i)%mcp%close)) then
          call entries(i)%mcp%close(entries(i)%mcp%close_ctx, entries(i)%handle, close_error)
        end if
      case (C04_CLEANUP_EXTENSION)
        if (associated(entries(i)%installer%cleanup)) then
          call entries(i)%installer%cleanup(entries(i)%installer%ctx, &
            entries(i)%handle, close_error)
        end if
      case default
      end select
      elapsed = contract04_now_ms() - started
      if (close_error%failed()) then
        call list%add('binding', 'CONFIG_CLEANUP_FAILED', entries(i)%path_label, &
          'candidate resource cleanup did not complete successfully')
      else if (elapsed > real(cleanup_timeout_ms, real64) .or. &
          entries(i)%forced_incomplete) then
        call list%add('binding', 'CONFIG_CLEANUP_INCOMPLETE', entries(i)%path_label, &
          'candidate resource cleanup did not complete successfully')
      end if
    end do
    if (allocated(list%items)) then
      call move_alloc(list%items, diags)
    end if
  end subroutine

  subroutine contract04_handle_close(handle, diags)
    type(contract04_assembly_handle), intent(inout) :: handle
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    type(contract04_diagnostic), allocatable :: released(:)
    if (handle%cleanup_done) then
      diags = handle%cleanup_cache
      return
    end if
    handle%closed = .true.
    handle%cleanup_done = .true.
    call contract04_release_entries(handle%cleanup_entries, handle%cleanup_timeout_ms, released)
    call move_alloc(released, handle%cleanup_cache)
    diags = handle%cleanup_cache
  end subroutine

  subroutine contract04_handle_release(handle, diags)
    type(contract04_assembly_handle), intent(inout) :: handle
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    call contract04_handle_close(handle, diags)
  end subroutine

  subroutine contract04_handle_dispose(handle, diags)
    type(contract04_assembly_handle), intent(inout) :: handle
    type(contract04_diagnostic), allocatable, intent(out) :: diags(:)
    call contract04_handle_close(handle, diags)
  end subroutine
end module
